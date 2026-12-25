use crate::{config, jellyfin};
use futures_util::StreamExt;
use serde::Deserialize;
use serde_json::{json, Value};
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, AtomicU8, Ordering};
use std::sync::{Arc, Mutex};
use tauri::{AppHandle, Emitter, Manager, Runtime};
use tokio::io::AsyncWriteExt;

#[derive(Deserialize)]
pub struct DownloadRequest {
    pub item_id: String,
    pub url: String,
    pub file_name: String,
    #[serde(default)]
    pub image_url: Option<String>,
    /// Portrait series poster for episodes (the episode's own image is a still).
    #[serde(default)]
    pub series_image_url: Option<String>,
    /// Portrait season poster for episodes (used on season cards).
    #[serde(default)]
    pub season_image_url: Option<String>,
    /// Frontend estimate for transcoded downloads, where the server streams
    /// chunked with no Content-Length.
    #[serde(default)]
    pub estimated_bytes: Option<u64>,
    /// Opaque item metadata from the frontend (name, series, runtime, quality label…).
    pub meta: Value,
}

/// What a running transfer has been asked to do, read on every chunk.
const RUN: u8 = 0;
/// Stop and throw away what arrived.
const CANCEL: u8 = 1;
/// Stop and keep the `.part` file, so the queue can carry on from it later.
const PAUSE: u8 = 2;

#[derive(Default)]
pub struct DlManager {
    cancels: Mutex<HashMap<String, Arc<AtomicU8>>>,
    /// Held while anything is transferring and Settings' "Keep the laptop
    /// awake" is on, so an idle suspend doesn't cut a season off half way.
    /// Separate from the player's screen inhibitor: a download needs the
    /// machine running, not the screen lit.
    awake: Mutex<Option<crate::idle::SuspendInhibitor>>,
}

/// How many times a failed transfer is put back in the queue on its own before
/// it is left in Failed for someone to look at, and how long each wait is.
/// The count goes back to zero whenever an attempt gets somewhere, so a long
/// download over a link that keeps dropping isn't bounded by it: only one that
/// fails the same way from the same place is. Apple's numbers.
const MAX_AUTO_RETRIES: u64 = 5;
const RETRY_DELAYS: [u64; 5] = [5, 15, 45, 120, 300];
/// What an attempt has to fetch before it counts as having got somewhere.
const PROGRESS_WORTH_RESETTING: u64 = 4 << 20;

/// How long to wait on a single poll of the server, for its answer or its
/// next bytes, before looking at whether the transfer was told to stop.
const STALL_POLL: std::time::Duration = std::time::Duration::from_millis(500);
/// Total silence from the server before the download is declared stalled.
const STALL_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(90);
/// The same before a conversion's first byte: the server answers only once its
/// encoder has something to send, which on a busy machine takes minutes.
const FIRST_BYTE_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(300);
/// A poster is worth this long and no longer.
const IMAGE_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(30);

/// What follows the item id in the name of the folder a finished download is
/// being fetched again into, and of the old copy while the new one takes its
/// place. Neither can be an item id, which has no dot.
const STAGED: &str = ".new";
const REPLACED: &str = ".old";

/// The folder a download lives in, for an id that is safe to use as one.
///
/// The id arrives over IPC and is joined straight onto the downloads folder,
/// so `..` (or anything with a slash, or an absolute path, which `join` would
/// take in place of the base) would point `delete` at the data folder or
/// beyond. Jellyfin item ids are GUIDs, so anything that isn't a short run of
/// letters, digits, `-` and `_` is refused rather than cleaned up.
pub(crate) fn item_dir(item_id: &str) -> Result<PathBuf, String> {
    let ok = !item_id.is_empty()
        && item_id.len() <= 64
        && item_id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_');
    if !ok {
        return Err(format!("not a valid item id: {:?}", item_id.chars().take(70).collect::<String>()));
    }
    Ok(config::downloads_dir().join(item_id))
}

fn sibling_dir(item_id: &str, suffix: &str) -> Result<PathBuf, String> {
    item_dir(item_id)?;
    Ok(config::downloads_dir().join(format!("{item_id}{suffix}")))
}

/// Where an item's unfinished transfer is: beside the finished copy it is to
/// replace, or in the item's own folder.
fn work_dir(item_id: &str) -> Result<PathBuf, String> {
    let staged = sibling_dir(item_id, STAGED)?;
    if staged.exists() {
        return Ok(staged);
    }
    item_dir(item_id)
}

/// Files in an item's folder that the app owns. A title called "meta" in a
/// "json" container would otherwise replace the record with the server's bytes.
const RESERVED_FILE_NAMES: [&str; 5] =
    ["meta.json", "poster.jpg", "series_poster.jpg", "season_poster.jpg", crate::download_extras::LYRICS_FILE];

/// Fields of a record that `list` works out from the folder each time. Whatever
/// is stored under these names is ignored: `path` goes straight to mpv.
const COMPUTED_PATHS: [&str; 4] =
    ["path", "poster_path", "series_poster_path", "season_poster_path"];

/// The same guard for the file name a download is saved under, which is
/// joined onto the item's folder. The frontend already replaces anything
/// unusual in it; this stops it leaving the folder or replacing the app's files.
fn check_file_name(name: &str) -> Result<(), String> {
    if name.is_empty()
        || name == "."
        || name == ".."
        || name.contains('/')
        || name.contains('\0')
        || RESERVED_FILE_NAMES.contains(&name)
    {
        return Err(format!("not a valid file name: {name:?}"));
    }
    Ok(())
}

/// Read an item's record. Anything but a JSON object counts as no record:
/// assigning a field on any other JSON value panics.
fn read_meta(path: &std::path::Path) -> Option<Value> {
    let text = std::fs::read_to_string(path).ok()?;
    serde_json::from_str::<Value>(&text)
        .ok()
        .filter(Value::is_object)
}

/// Replace a record's paths with what is actually in its folder.
fn refresh_paths(meta: &mut Value, dir: &std::path::Path) {
    let Some(fields) = meta.as_object_mut() else {
        return;
    };
    for key in COMPUTED_PATHS {
        fields.remove(key);
    }
    let file = meta.get("file").and_then(|v| v.as_str()).unwrap_or("");
    if check_file_name(file).is_ok() {
        let fpath = dir.join(file);
        if fpath.is_file() {
            meta["path"] = json!(fpath.to_string_lossy());
            meta["size_bytes"] = json!(fpath.metadata().map(|m| m.len()).unwrap_or(0));
        }
    }
    for (name, key) in [
        ("poster.jpg", "poster_path"),
        ("series_poster.jpg", "series_poster_path"),
        ("season_poster.jpg", "season_poster_path"),
    ] {
        let poster = dir.join(name);
        if poster.exists() {
            meta[key] = json!(poster.to_string_lossy());
        }
    }
}

/// Bytes an unprivileged process can still write to the filesystem holding the
/// downloads directory, or `None` when the platform won't say.
///
/// Queueing a season used to be unconditional: forty episodes at original
/// quality went onto a disk with fifteen gigabytes free and the user found out
/// four episodes in, as a row that had turned red.
pub fn free_space() -> Option<u64> {
    use std::os::unix::ffi::OsStrExt;

    // On a fresh install nothing under the data directory exists yet, and
    // statvfs on a missing path just fails — walk up to something real.
    let mut dir = config::downloads_dir();
    while !dir.exists() {
        if !dir.pop() {
            return None;
        }
    }

    let path = std::ffi::CString::new(dir.as_os_str().as_bytes()).ok()?;
    let mut st: libc::statvfs = unsafe { std::mem::zeroed() };
    // SAFETY: `path` is a valid NUL-terminated string and `st` is a live
    // statvfs the call is allowed to fill in.
    if unsafe { libc::statvfs(path.as_ptr(), &mut st) } != 0 {
        return None;
    }
    // f_bavail, not f_bfree: the difference is the root reserve, which this
    // process can't touch.
    (st.f_bavail as u64).checked_mul(st.f_frsize as u64)
}

fn write_meta(dir: &std::path::Path, meta: &Value) -> Result<(), String> {
    let s = serde_json::to_string_pretty(meta).map_err(|e| e.to_string())?;
    config::write_atomic(&dir.join("meta.json"), s.as_bytes())
}

/// Change some fields of a record that is there and readable. One change at a
/// time, so two of them can't each write back what the other had replaced.
/// False when there was no record, or it couldn't be written.
pub(crate) fn edit_meta(dir: &std::path::Path, change: impl FnOnce(&mut Value)) -> bool {
    static EDITING: Mutex<()> = Mutex::new(());
    let _held = EDITING.lock().unwrap();
    let Some(mut meta) = read_meta(&dir.join("meta.json")) else {
        return false;
    };
    change(&mut meta);
    write_meta(dir, &meta).is_ok()
}

/// Whether a file in an item's folder is one of the app's own small ones
/// (record, artwork, subtitles, lyrics) rather than the download itself.
fn is_side_file(name: &str) -> bool {
    RESERVED_FILE_NAMES.contains(&name)
        || name == "subtitles.json"
        || name.ends_with(config::TEMP_SUFFIX)
        || name.ends_with(".jpg.new")
        || (name.starts_with("sub.") && (name.ends_with(".srt") || name.ends_with(".ass")))
}

/// Everything in a folder that isn't a side file, with its size. None when the
/// folder can't be read, which is no reason to take it for empty.
fn main_files(dir: &std::path::Path) -> Option<Vec<(String, u64)>> {
    let mut out = Vec::new();
    for entry in std::fs::read_dir(dir).ok()? {
        let entry = entry.ok()?;
        let name = entry.file_name().to_string_lossy().into_owned();
        let path = entry.path();
        if !path.is_file() || !is_side_file(&name) {
            out.push((name, path.metadata().map(|m| m.len()).unwrap_or(0)));
        }
    }
    Some(out)
}

/// Whether a folder holds a finished download, or may: its record says so and
/// the file is there, or the record can't be read and there is a file.
fn holds_finished(dir: &std::path::Path) -> bool {
    match read_meta(&dir.join("meta.json")) {
        Some(mut meta) => {
            refresh_paths(&mut meta, dir);
            meta["status"] == "complete" && meta.get("path").is_some()
        }
        None => dir.exists() && main_files(dir).map_or(true, |f| f.iter().any(|(n, _)| !n.ends_with(".part"))),
    }
}

/// How a folder whose record can't be read is listed: as a failed download
/// that can only be deleted. None when there is nothing in it but side files.
fn unreadable_record(name: &str, dir: &std::path::Path) -> Option<Value> {
    item_dir(name).ok()?;
    let files = main_files(dir)?;
    let (title, _) = files.iter().max_by_key(|(_, size)| *size)?;
    Some(json!({
        "item_id": name,
        "title": title,
        "status": "error",
        "error": "the record of this download can't be read",
        "unreadable": true,
        "size_bytes": files.iter().map(|(_, size)| size).sum::<u64>(),
    }))
}

/// Put a download fetched again in the place of the copy it was to replace.
/// Two renames: `sweep` finishes the job if the app stops between them.
fn promote(item_id: &str) -> Result<(), String> {
    let home = item_dir(item_id)?;
    let staged = sibling_dir(item_id, STAGED)?;
    let old = sibling_dir(item_id, REPLACED)?;
    if home.exists() {
        if old.exists() {
            std::fs::remove_dir_all(&old).map_err(|e| e.to_string())?;
        }
        std::fs::rename(&home, &old).map_err(|e| e.to_string())?;
    }
    if let Err(e) = std::fs::rename(&staged, &home) {
        let _ = std::fs::rename(&old, &home);
        return Err(e.to_string());
    }
    let _ = std::fs::remove_dir_all(&old);
    Ok(())
}

/// Called once at startup, before any transfer: finish a replacement the last
/// run left half way, and clear folders that hold no download at all. Anything
/// with a file in it that isn't the app's own is left for `list` to show.
pub fn sweep() {
    let Ok(entries) = std::fs::read_dir(config::downloads_dir()) else {
        return;
    };
    let names: Vec<String> = entries
        .flatten()
        .filter(|e| e.path().is_dir())
        .filter_map(|e| e.file_name().into_string().ok())
        .collect();
    for name in &names {
        if let Some(id) = name.strip_suffix(STAGED).or_else(|| name.strip_suffix(REPLACED)) {
            settle_replacement(id);
        } else if let Ok(dir) = item_dir(name) {
            clear_leftovers(&dir);
        }
    }
}

fn settle_replacement(item_id: &str) {
    let (Ok(home), Ok(staged), Ok(old)) =
        (item_dir(item_id), sibling_dir(item_id, STAGED), sibling_dir(item_id, REPLACED))
    else {
        return;
    };
    let readable = read_meta(&staged.join("meta.json")).is_some();
    if staged.exists() && !readable {
        // Not known to be whole. Beside a good copy it can go; with none it is
        // shown in the item's place, like any other folder without a record.
        if holds_finished(&home) {
            let _ = std::fs::remove_dir_all(&staged);
        } else if !home.exists() && !old.exists() {
            let _ = std::fs::rename(&staged, &home);
        }
    }
    if readable && holds_finished(&staged) {
        // It arrived whole, and the app stopped before it took its place.
        if let Err(e) = promote(item_id) {
            crate::debug_log_line(&format!("downloads: {item_id} not replaced: {e}"));
        }
    } else if old.exists() && !home.exists() {
        let _ = std::fs::rename(&old, &home);
    } else if old.exists() && holds_finished(&home) {
        let _ = std::fs::remove_dir_all(&old);
    }
}

fn clear_leftovers(dir: &std::path::Path) {
    let no_record = read_meta(&dir.join("meta.json")).is_none();
    let nothing_else = main_files(dir).is_some_and(|f| f.is_empty());
    let Ok(entries) = std::fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let scrap = entry.file_name().to_string_lossy().ends_with(config::TEMP_SUFFIX);
        if scrap || (no_record && nothing_else) {
            let _ = std::fs::remove_file(entry.path());
        }
    }
    if no_record && nothing_else {
        // Not `remove_dir_all`: refuses if anything is in there after all.
        let _ = std::fs::remove_dir(dir);
    }
}

/// The watch state on a record is one account's (`watch_owner`). Shown to
/// another it is that account's own, if it has some waiting to be sent, or
/// none, which the next refresh from the server fills in.
fn show_watch_state_of(meta: &mut Value, owner: Option<&str>, waiting: &[Value]) {
    let theirs = match (meta["watch_owner"].as_str(), owner) {
        (Some(whose), Some(me)) => whose != me,
        _ => false,
    };
    if !theirs {
        return;
    }
    let id = meta["item_id"].clone();
    let mine = waiting.iter().find(|e| e["item_id"] == id);
    meta["position_ticks"] = mine.map_or(json!(0), |e| e["position_ticks"].clone());
    meta["played"] = mine.map_or(json!(false), |e| e["played"].clone());
}

/// Starting again in a folder that has a record already: what is there of the
/// same file is carried on from, and a part of any other file goes.
fn adopt_part(previous: &Value, meta: &mut Value, dir: &std::path::Path) {
    let url = |m: &Value| m["request"]["url"].as_str().map(strip_api_key);
    if previous["file"] == meta["file"] && url(previous) == url(meta) {
        if previous["validator"].is_string() {
            meta["validator"] = previous["validator"].clone();
        }
        return;
    }
    if let Some(o) = meta.as_object_mut() {
        o.remove("validator");
    }
    if let Some(file) = previous["file"].as_str().filter(|f| check_file_name(f).is_ok()) {
        let _ = std::fs::remove_file(dir.join(format!("{file}.part")));
    }
}

/// The record of a transfer that arrived, and its place: a copy fetched again
/// takes over from the one it replaces, with where that one was left.
fn keep_finished(item_id: &str, dir: &std::path::Path, meta: &mut Value) -> Result<(), String> {
    let home = item_dir(item_id)?;
    meta["status"] = json!("complete");
    if let Some(o) = meta.as_object_mut() {
        for done_with in ["error", "auto_retries", "verify_failures", "validator"] {
            o.remove(done_with);
        }
    }
    if dir == home.as_path() {
        return write_meta(dir, meta);
    }
    if let Some(earlier) = read_meta(&home.join("meta.json")) {
        for key in ["position_ticks", "played", "watch_owner"] {
            if let Some(v) = earlier.get(key) {
                meta[key] = v.clone();
            }
        }
    }
    write_meta(dir, meta)?;
    promote(item_id)
}

/// Settle a transfer that has ended in its folder, and say what to announce.
fn finish(req: &DownloadRequest, dir: &std::path::Path, result: Result<(), String>, fetched: u64) -> Value {
    let mut meta = read_meta(&dir.join("meta.json")).unwrap_or_else(|| req.meta.clone());
    match result.and_then(|_| keep_finished(&req.item_id, dir, &mut meta)) {
        Ok(()) => json!({ "item_id": req.item_id, "state": "complete" }),
        Err(e) if e == "canceled" => {
            let _ = std::fs::remove_dir_all(dir);
            json!({ "item_id": req.item_id, "state": "canceled" })
        }
        Err(e) if e == "paused" => {
            meta["status"] = json!("paused");
            let _ = write_meta(dir, &meta);
            json!({ "item_id": req.item_id, "state": "paused" })
        }
        Err(e) => {
            let (message, retry_in) = after_failure(&mut meta, &e, fetched);
            if e.starts_with("incomplete") {
                // Nothing of the short copy is worth resuming from.
                let _ = std::fs::remove_file(dir.join(format!("{}.part", req.file_name)));
                let _ = std::fs::remove_file(dir.join(&req.file_name));
            }
            meta["status"] = json!("error");
            meta["error"] = json!(message);
            let _ = write_meta(dir, &meta);
            json!({
                "item_id": req.item_id,
                "state": "error",
                "message": message,
                "retry_in": retry_in,
            })
        }
    }
}

// Generic over the runtime only so the tests can drive it with tauri's
// MockRuntime; the app always passes its Wry handle.
fn emit<R: Runtime>(app: &AppHandle<R>, payload: Value) {
    let _ = app.emit("download-progress", payload);
}

impl DlManager {
    pub fn cancel(&self, item_id: &str) {
        if let Some(flag) = self.cancels.lock().unwrap().get(item_id) {
            flag.store(CANCEL, Ordering::SeqCst);
        }
    }

    /// Stop a transfer but keep what it fetched. It ends with a `paused`
    /// event and `status: "paused"` in meta.json; the frontend queue, which
    /// asked, has already put it back in line to carry on from the `.part`.
    pub fn pause(&self, item_id: &str) {
        if let Some(flag) = self.cancels.lock().unwrap().get(item_id) {
            // Only a running one: a cancel already asked for stands.
            let _ = flag.compare_exchange(RUN, PAUSE, Ordering::SeqCst, Ordering::SeqCst);
        }
    }

    /// Delete a download, finished or not, and anything on its way to replace
    /// it. A running transfer is told to stop and clears its own folder when
    /// it does: taken from under it, it failed and left a row behind.
    pub fn delete(&self, item_id: &str) -> Result<(), String> {
        let home = item_dir(item_id)?;
        let running = self.cancels.lock().unwrap();
        if let Some(flag) = running.get(item_id) {
            flag.store(CANCEL, Ordering::SeqCst);
            if sibling_dir(item_id, STAGED)?.exists() && home.exists() {
                std::fs::remove_dir_all(&home).map_err(|e| e.to_string())?;
            }
            return Ok(());
        }
        delete(item_id)
    }

    /// Throw away an unfinished download: a failed or paused one, or one that
    /// was to replace a finished copy, which stays.
    pub fn discard(&self, item_id: &str) -> Result<(), String> {
        item_dir(item_id)?;
        let running = self.cancels.lock().unwrap();
        if let Some(flag) = running.get(item_id) {
            flag.store(CANCEL, Ordering::SeqCst);
            return Ok(());
        }
        let dir = work_dir(item_id)?;
        if dir.exists() && !holds_finished(&dir) {
            std::fs::remove_dir_all(&dir).map_err(|e| e.to_string())?;
        }
        Ok(())
    }

    /// Take or drop the suspend inhibitor to match what is running now.
    /// Read from config each time, so flipping the setting mid-season only
    /// needs a call here.
    pub fn sync_keep_awake(&self) {
        let want = self.active_count() > 0
            && config::load().get("downloads_keep_awake").and_then(|v| v.as_bool()) != Some(false);
        let mut held = self.awake.lock().unwrap();
        if want == held.is_some() {
            return;
        }
        if want {
            match crate::idle::SuspendInhibitor::new("Downloading") {
                Ok(i) => *held = Some(i),
                Err(e) => crate::debug_log_line(&format!("downloads: suspend inhibit failed: {e}")),
            }
        } else {
            *held = None;
        }
    }

    pub fn is_active(&self, item_id: &str) -> bool {
        self.cancels.lock().unwrap().contains_key(item_id)
    }

    /// Transfers currently running. Read at quit time: closing the window
    /// silently kills them mid-file, so the user gets asked first.
    pub fn active_count(&self) -> usize {
        self.cancels.lock().unwrap().len()
    }

    pub fn start<R: Runtime>(&self, app: AppHandle<R>, mut req: DownloadRequest) -> Result<(), String> {
        {
            let cancels = self.cancels.lock().unwrap();
            if cancels.contains_key(&req.item_id) {
                return Err("download already in progress for this item".into());
            }
        }

        // A finished copy stays, and plays, until the new one has arrived
        // whole: that is fetched into a folder beside it (see `promote`).
        let mut dir = work_dir(&req.item_id)?;
        check_file_name(&req.file_name)?;
        if holds_finished(&dir) {
            dir = sibling_dir(&req.item_id, STAGED)?;
        }
        std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;

        let mut meta = if req.meta.is_object() { req.meta.clone() } else { json!({}) };
        if let Some(o) = meta.as_object_mut() {
            o.remove("error"); // stale from a failed run being retried
        }
        meta["item_id"] = json!(req.item_id);
        meta["file"] = json!(req.file_name);
        meta["status"] = json!("downloading");
        if let Some(est) = req.estimated_bytes {
            meta["estimated_bytes"] = json!(est);
        }
        // Everything needed to restart this download after an interruption
        // (app closed mid-transfer, network drop).
        meta["request"] = json!({
            "url": strip_api_key(&req.url),
            "image_url": req.image_url,
            "series_image_url": req.series_image_url,
            "season_image_url": req.season_image_url,
            "estimated_bytes": req.estimated_bytes,
        });
        if let Some(previous) = read_meta(&dir.join("meta.json")) {
            adopt_part(&previous, &mut meta, &dir);
        }
        if meta.get("watch_owner").is_none() {
            if let Some(owner) = crate::progress::current_owner() {
                meta["watch_owner"] = json!(owner);
            }
        }
        write_meta(&dir, &meta)?;
        req.meta = meta.clone();

        let flag = Arc::new(AtomicU8::new(RUN));
        self.cancels
            .lock()
            .unwrap()
            .insert(req.item_id.clone(), flag.clone());
        self.sync_keep_awake();

        crate::debug_log_line(&format!(
            "download start {} ({})",
            req.item_id,
            meta.get("title").and_then(|v| v.as_str()).unwrap_or("")
        ));

        let app2 = app.clone();
        tauri::async_runtime::spawn(async move {
            let fetched = AtomicU64::new(0);
            let result = run_download(&app2, &req, &dir, flag.clone(), &fetched).await;

            crate::debug_log_line(&format!(
                "download {} -> {}",
                req.item_id,
                match &result {
                    Ok(()) => "complete".to_string(),
                    Err(e) => e.clone(),
                }
            ));

            // Settled under the lock cancel and delete take, so either one
            // comes before this and is heard, or after and finds the
            // transfer gone. Off the map before anything is announced: the
            // frontend queue reacts to the event by starting the next one,
            // and a retry of this same item would otherwise be refused as
            // still running.
            let event = {
                let mgr = app2.try_state::<DlManager>();
                let mut running = mgr.as_ref().map(|m| m.cancels.lock().unwrap());
                // Cancelled after its last byte: still cancelled.
                let result = if flag.load(Ordering::SeqCst) == CANCEL {
                    Err("canceled".to_string())
                } else {
                    result
                };
                let event = finish(&req, &dir, result, fetched.load(Ordering::SeqCst));
                if let Some(map) = running.as_mut() {
                    map.remove(&req.item_id);
                }
                event
            };
            if let Some(mgr) = app2.try_state::<DlManager>() {
                mgr.sync_keep_awake();
            }

            let complete = event["state"] == "complete";
            emit(&app2, event);
            if complete {
                // Best effort and after the fact: a download without its
                // subtitles is still a download, and what is missing is
                // asked for again at the next launch.
                crate::download_extras::fetch_missing(&req.item_id).await;
            }
        });

        Ok(())
    }
}

/// The original file (`/Items/{id}/Download`) rather than a transcode.
pub(crate) fn is_original_url(url: &str) -> bool {
    url.split('?').next().unwrap_or("").ends_with("/Download")
}

/// Whether a transcode that reached `got` seconds stopped short of an item
/// `runtime` seconds long. Generous on purpose: the encoder's last cluster
/// starts a few seconds before the end, and runtimes are rounded. Short items
/// (trailers, extras) aren't judged at all.
fn is_short(got: f64, runtime: f64) -> bool {
    runtime >= 120.0 && got < runtime - (runtime * 0.05).max(60.0)
}

/// Whether a failure is worth trying again unasked. The network and the
/// server's own troubles are; a 404, a refused token or a full disk are not
/// going to change in five seconds.
fn is_retryable(e: &str) -> bool {
    if let Some(code) = e.strip_prefix("server returned ") {
        let n: u16 = code.split_whitespace().next().and_then(|c| c.parse().ok()).unwrap_or(0);
        return n >= 500 || n == 408 || n == 429;
    }
    e.starts_with("request failed") || e.starts_with("stream error") || e.starts_with("stalled")
}

/// Book-keep a failed attempt in its meta and decide what happens next:
/// the message for the row, and how many seconds until the frontend queue
/// tries it again by itself (`None` leaves it in Failed).
fn after_failure(meta: &mut Value, e: &str, fetched: u64) -> (String, Option<u64>) {
    if e.starts_with("incomplete") {
        let n = meta.get("verify_failures").and_then(|v| v.as_u64()).unwrap_or(0) + 1;
        meta["verify_failures"] = json!(n);
        return if n <= 1 {
            ("The first copy arrived incomplete — fetching it again".into(), Some(2))
        } else {
            ("The file arrived incomplete twice".into(), None)
        };
    }
    if !is_retryable(e) {
        return (e.to_string(), None);
    }
    let mut n = meta.get("auto_retries").and_then(|v| v.as_u64()).unwrap_or(0);
    if fetched >= PROGRESS_WORTH_RESETTING {
        n = 0;
    }
    n += 1;
    meta["auto_retries"] = json!(n);
    if n > MAX_AUTO_RETRIES {
        return (format!("{e} — stopped after {MAX_AUTO_RETRIES} attempts"), None);
    }
    let delay = RETRY_DELAYS[(n as usize - 1).min(RETRY_DELAYS.len() - 1)];
    (format!("{e} — trying again"), Some(delay))
}

/// How far into the picture a Matroska file gets, from the timestamp of its
/// last cluster. Jellyfin's transcode is muxed live, so the header carries no
/// duration to read; the clusters are the only record of how much arrived.
/// `None` for anything that isn't Matroska or can't be read.
pub(crate) fn mkv_duration_secs(path: &std::path::Path) -> Option<f64> {
    use std::io::{Read, Seek, SeekFrom};
    let mut f = std::fs::File::open(path).ok()?;
    let len = f.metadata().ok()?.len();
    let mut head = vec![0u8; len.min(64 << 10) as usize];
    f.read_exact(&mut head).ok()?;
    if head.get(..4)? != [0x1A, 0x45, 0xDF, 0xA3] {
        return None;
    }
    let tail_len = len.min(16 << 20);
    f.seek(SeekFrom::Start(len - tail_len)).ok()?;
    let mut tail = vec![0u8; tail_len as usize];
    f.read_exact(&mut tail).ok()?;
    mkv_duration_from(&head, &tail)
}

/// The arithmetic behind `mkv_duration_secs`, over the first and last bytes of
/// the file.
fn mkv_duration_from(head: &[u8], tail: &[u8]) -> Option<f64> {
    // TimestampScale (0x2AD7B1) in Info, nanoseconds per tick; 1 ms if absent.
    let scale = find_all(head, &[0x2A, 0xD7, 0xB1])
        .find_map(|i| read_uint_element(head, i + 3))
        .unwrap_or(1_000_000);
    // The last Cluster (0x1F43B675) whose first child is its Timestamp (0xE7).
    let ts = find_all(tail, &[0x1F, 0x43, 0xB6, 0x75])
        .collect::<Vec<_>>()
        .into_iter()
        .rev()
        .find_map(|i| {
            let (_, n) = read_vint(tail, i + 4)?;
            let mut at = i + 4 + n;
            // ffmpeg puts a CRC-32 (0xBF) ahead of the timestamp.
            if *tail.get(at)? == 0xBF {
                let (len, m) = read_vint(tail, at + 1)?;
                at += 1 + m + len as usize;
            }
            (*tail.get(at)? == 0xE7).then_some(())?;
            read_uint_element(tail, at + 1)
        })?;
    Some(ts as f64 * scale as f64 / 1e9)
}

fn find_all<'a>(hay: &'a [u8], needle: &'a [u8]) -> impl Iterator<Item = usize> + 'a {
    hay.windows(needle.len()).enumerate().filter(move |(_, w)| *w == needle).map(|(i, _)| i)
}

/// An EBML variable-length size at `at`: (value, bytes used).
fn read_vint(buf: &[u8], at: usize) -> Option<(u64, usize)> {
    let first = *buf.get(at)?;
    let n = first.leading_zeros() as usize + 1;
    if n > 8 {
        return None;
    }
    let mut v = (first as u64) & (0xFF >> n);
    for k in 1..n {
        v = (v << 8) | *buf.get(at + k)? as u64;
    }
    Some((v, n))
}

/// The size and then the big-endian unsigned value of an element whose id
/// ends just before `at`.
fn read_uint_element(buf: &[u8], at: usize) -> Option<u64> {
    let (size, n) = read_vint(buf, at)?;
    if size == 0 || size > 8 {
        return None;
    }
    let bytes = buf.get(at + n..at + n + size as usize)?;
    Some(bytes.iter().fold(0u64, |v, &b| (v << 8) | b as u64))
}

/// Remove an `api_key=` parameter from a URL. Applied to every URL on its way
/// into meta.json, which is a plain file in the downloads folder and outlives
/// the transfer that created it.
fn strip_api_key(url: &str) -> String {
    let Some((base, query)) = url.split_once('?') else {
        return url.to_string();
    };
    let kept: Vec<&str> = query
        .split('&')
        .filter(|p| !p.starts_with("api_key=") && !p.starts_with("ApiKey="))
        .collect();
    if kept.is_empty() {
        base.to_string()
    } else {
        format!("{}?{}", base, kept.join("&"))
    }
}

/// Current credentials as an `Authorization` header value. Rebuilt per request
/// from the keyring rather than stored alongside the download, so a resumed
/// transfer picks up the token in force today and no copy of it is written to
/// meta.json.
fn auth_header_now() -> Option<String> {
    let token = crate::secret::token()?;
    let cfg = config::load();
    let device = cfg
        .get("device_id")
        .and_then(|v| v.as_str())
        .unwrap_or("aquarium");
    Some(jellyfin::auth_header(&token, device))
}

/// Await the server while still hearing Cancel and Pause, and give up after
/// `limit` without an answer. The limit is on the silence, not the transfer.
async fn answer<F: std::future::Future>(
    asked: F,
    stop: &AtomicU8,
    limit: std::time::Duration,
) -> Result<F::Output, String> {
    tokio::pin!(asked);
    let started = std::time::Instant::now();
    loop {
        match stop.load(Ordering::SeqCst) {
            CANCEL => return Err("canceled".into()),
            PAUSE => return Err("paused".into()),
            _ => {}
        }
        if let Ok(out) = tokio::time::timeout(STALL_POLL.min(limit), &mut asked).await {
            return Ok(out);
        }
        if started.elapsed() >= limit {
            return Err(format!("stalled: no answer from the server for {}s", limit.as_secs()));
        }
    }
}

/// Best-effort image fetch, skipped if already on disk from a previous run.
async fn fetch_image(url: &Option<String>, path: PathBuf, stop: &AtomicU8) {
    let Some(img) = url.as_ref().filter(|_| !path.exists()) else {
        return;
    };
    let fetch = async {
        let resp = jellyfin::http().get(img).send().await.ok()?;
        if !resp.status().is_success() {
            return None;
        }
        resp.bytes().await.ok()
    };
    if let Ok(Some(bytes)) = answer(fetch, stop, IMAGE_TIMEOUT).await {
        let _ = config::write_atomic(&path, &bytes);
    }
}

/// `bytes 1000-1999/2000`: where the piece starts, and the whole length when
/// the server says it.
fn parse_content_range(v: &str) -> Option<(u64, Option<u64>)> {
    let (range, total) = v.trim().strip_prefix("bytes ")?.split_once('/')?;
    let (from, _) = range.split_once('-')?;
    Some((from.trim().parse().ok()?, total.trim().parse().ok()))
}

/// What tells this version of the file from another, for `If-Range`: a strong
/// ETag, or failing that the date it was changed. A weak ETag doesn't promise
/// the same bytes, and a server must not honour one there.
fn validator_from(etag: Option<&str>, modified: Option<&str>) -> Option<String> {
    etag.map(str::trim).filter(|e| e.starts_with('"')).or(modified).map(String::from)
}

fn header_text<'a>(resp: &'a reqwest::Response, name: &str) -> Option<&'a str> {
    resp.headers().get(name)?.to_str().ok()
}

/// Give a whole `.part` its real name, once its bytes are on the disk: a power
/// cut after the rename must not leave a finished download full of zeros.
async fn keep_part(part: &std::path::Path, name: &std::path::Path) -> Result<(), String> {
    let file = tokio::fs::File::open(part).await.map_err(|e| e.to_string())?;
    file.sync_all().await.map_err(|e| e.to_string())?;
    drop(file);
    tokio::fs::rename(part, name).await.map_err(|e| e.to_string())
}

async fn run_download<R: Runtime>(
    app: &AppHandle<R>,
    req: &DownloadRequest,
    dir: &PathBuf,
    stop: Arc<AtomicU8>,
    fetched: &AtomicU64,
) -> Result<(), String> {
    // A stored download can outlive the sign-in it was started under, and the
    // header below is today's token. Sending it to the address in an old record
    // would hand this server's credential to the previous one.
    if !crate::server::is_session_origin(&req.url) {
        return Err("This download is from a different server. Delete it, or sign in to that server to finish it.".into());
    }

    // Posters first (best effort, small): the item's own image, plus the
    // portrait series/season posters for episodes (used on show/season cards).
    fetch_image(&req.image_url, dir.join("poster.jpg"), &stop).await;
    fetch_image(&req.series_image_url, dir.join("series_poster.jpg"), &stop).await;
    fetch_image(&req.season_image_url, dir.join("season_poster.jpg"), &stop).await;

    let final_path = dir.join(&req.file_name);
    let part_path = dir.join(format!("{}.part", req.file_name));

    // Leftover partial file from an interrupted run: ask the server to resume
    // where it stopped. Only static downloads honor Range; transcodes return
    // 200 and we start over.
    let mut part_len = std::fs::metadata(&part_path).map(|m| m.len()).unwrap_or(0);
    let validator = req.meta.get("validator").and_then(|v| v.as_str()).map(String::from);
    let patience = if is_original_url(&req.url) { STALL_TIMEOUT } else { FIRST_BYTE_TIMEOUT };
    let ask = |from: u64| {
        let mut request = jellyfin::http().get(&req.url);
        // Authenticate by header. The URL is persisted in meta.json so an
        // interrupted transfer can be resumed, and an `api_key=` in it would
        // leave a live credential lying in the downloads folder (as well as in
        // the server's access log).
        if let Some(auth) = auth_header_now() {
            request = request.header("Authorization", auth);
        }
        if from > 0 {
            request = request.header("Range", format!("bytes={}-", from));
            // Changed on the server since: it sends the new file whole.
            if let Some(v) = &validator {
                request = request.header("If-Range", v.as_str());
            }
        }
        request.send()
    };
    let mut resp = answer(ask(part_len), &stop, patience).await?.map_err(|e| format!("request failed: {}", e))?;
    // 416: the .part reaches the end of the file or past it. An earlier run
    // stopped between its last byte and the rename leaves the whole file
    // there (the server answers `bytes */<its length>`), and that copy is
    // finished as it is; anything else is not this file, and starts over. So
    // does a 206 that isn't the piece asked for: added on, it would be a hole.
    let status = resp.status().as_u16();
    let piece = header_text(&resp, "content-range").and_then(parse_content_range);
    let wrong_piece = status == 206 && piece.map(|(from, _)| from) != Some(part_len);
    if part_len > 0 && (status == 416 || wrong_piece) {
        let whole = header_text(&resp, "content-range")
            .and_then(|v| v.strip_prefix("bytes */"))
            .and_then(|n| n.trim().parse::<u64>().ok());
        if status == 416 && whole == Some(part_len) {
            return keep_part(&part_path, &final_path).await;
        }
        let _ = tokio::fs::remove_file(&part_path).await;
        part_len = 0;
        resp = answer(ask(0), &stop, patience).await?.map_err(|e| format!("request failed: {}", e))?;
    }
    if !resp.status().is_success() {
        return Err(format!("server returned {}", resp.status()));
    }
    let resumed = part_len > 0 && resp.status().as_u16() == 206;
    let of_whole = header_text(&resp, "content-range")
        .and_then(parse_content_range)
        .and_then(|(_, total)| total)
        .filter(|_| resumed);
    let exact_total = of_whole.or_else(|| {
        resp.content_length().map(|l| if resumed { l + part_len } else { l })
    });
    if !resumed {
        // Which version the bytes to come are of, for a later resume.
        let now = validator_from(header_text(&resp, "etag"), header_text(&resp, "last-modified"));
        if now != validator {
            edit_meta(dir, |meta| match (&now, meta.as_object_mut()) {
                (Some(v), Some(o)) => {
                    o.insert("validator".into(), json!(v));
                }
                (None, Some(o)) => {
                    o.remove("validator");
                }
                _ => {}
            });
        }
    }
    let total = exact_total.or(req.estimated_bytes);
    let estimated = exact_total.is_none();

    let mut file = if resumed {
        tokio::fs::OpenOptions::new()
            .append(true)
            .open(&part_path)
            .await
            .map_err(|e| e.to_string())?
    } else {
        tokio::fs::File::create(&part_path)
            .await
            .map_err(|e| e.to_string())?
    };
    let mut stream = resp.bytes_stream();
    let mut received: u64 = if resumed { part_len } else { 0 };
    let mut last_emit = std::time::Instant::now();
    let mut last_emit_bytes: u64 = received;
    let mut speed_bps: f64 = 0.0;
    let mut idle = std::time::Duration::ZERO;

    loop {
        match stop.load(Ordering::SeqCst) {
            CANCEL => {
                drop(file);
                let _ = tokio::fs::remove_file(&part_path).await;
                return Err("canceled".into());
            }
            PAUSE => {
                // The .part stays: the next go asks for the rest with Range.
                let _ = file.flush().await;
                return Err("paused".into());
            }
            _ => {}
        }
        // A Jellyfin transcode that dies (or is throttled into oblivion) leaves
        // the connection open and simply stops sending. Without this the task
        // would await forever, never emit a terminal state, and the frontend
        // queue would sit behind it for good. Poll in short ticks so cancel
        // still responds promptly.
        let chunk = match tokio::time::timeout(STALL_POLL, stream.next()).await {
            Ok(Some(c)) => {
                idle = std::time::Duration::ZERO;
                c
            }
            Ok(None) => break,
            Err(_) => {
                idle += STALL_POLL;
                // A conversion may have answered before it has any picture.
                let limit = if fetched.load(Ordering::SeqCst) > 0 { STALL_TIMEOUT } else { patience };
                if idle >= limit {
                    // The .part file is left in place: retry resumes from it
                    // for static downloads and restarts cleanly otherwise.
                    return Err(format!(
                        "stalled: no data from the server for {}s",
                        limit.as_secs()
                    ));
                }
                continue;
            }
        };
        let chunk = chunk.map_err(|e| format!("stream error: {}", e))?;
        file.write_all(&chunk).await.map_err(|e| e.to_string())?;
        received += chunk.len() as u64;
        fetched.fetch_add(chunk.len() as u64, Ordering::SeqCst);
        let dt = last_emit.elapsed().as_secs_f64();
        if dt >= 0.4 {
            let inst = (received - last_emit_bytes) as f64 / dt;
            // Smooth the rate so the ETA doesn't jitter.
            speed_bps = if speed_bps == 0.0 { inst } else { 0.3 * inst + 0.7 * speed_bps };
            emit(
                app,
                json!({
                    "item_id": req.item_id,
                    "state": "downloading",
                    "received": received,
                    "total": total,
                    "estimated": estimated,
                    "speed_bps": speed_bps as u64,
                }),
            );
            last_emit = std::time::Instant::now();
            last_emit_bytes = received;
        }
    }
    file.flush().await.map_err(|e| e.to_string())?;
    drop(file);

    // The stream ended cleanly, which on its own proves little. A static file
    // has a length to hold it to. A transcode is chunked and has none, and a
    // server-side encoder that dies part way closes the response as tidily as
    // one that finished, so the copy is held to the item's runtime instead.
    if let Some(t) = exact_total.filter(|&t| received < t) {
        return Err(format!("incomplete: {received} of {t} bytes"));
    }
    if exact_total.is_none() {
        let runtime = req
            .meta
            .get("run_time_ticks")
            .and_then(|v| v.as_u64())
            .map(|t| t as f64 / 10_000_000.0);
        let part = part_path.clone();
        let reached = tokio::task::spawn_blocking(move || mkv_duration_secs(&part))
            .await
            .ok()
            .flatten();
        if let (Some(rt), Some(got)) = (runtime, reached) {
            if is_short(got, rt) {
                return Err(format!("incomplete: {:.0}s of {:.0}s", got, rt));
            }
        }
    }

    keep_part(&part_path, &final_path).await
}

/// Rebuild a DownloadRequest from an item's on-disk meta.json (the "request"
/// block written by `start`) and start it again. Any existing .part file is
/// picked up by the Range-resume logic in `run_download`.
///
/// `manual` is a Retry someone pressed: it starts the automatic attempts and
/// the incomplete-copy count over, where the queue's own retries carry on
/// counting.
pub fn restart<R: Runtime>(app: AppHandle<R>, mgr: &DlManager, item_id: &str, manual: bool) -> Result<(), String> {
    let dir = work_dir(item_id)?;
    let mut meta: Value = std::fs::read_to_string(dir.join("meta.json"))
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .ok_or("no download metadata for this item")?;
    if manual {
        if let Some(o) = meta.as_object_mut() {
            o.remove("auto_retries");
            o.remove("verify_failures");
        }
    }
    let request = meta
        .get("request")
        .ok_or("download predates resume support; delete and re-download")?;
    let str_of = |v: &Value, k: &str| v.get(k).and_then(|x| x.as_str()).map(String::from);
    let req = DownloadRequest {
        item_id: item_id.to_string(),
        // Downloads queued by an older build stored the token in the URL; drop
        // it on the way back out so resuming one also stops carrying it.
        url: strip_api_key(&str_of(request, "url").ok_or("stored request has no url")?),
        file_name: str_of(&meta, "file").ok_or("stored meta has no file name")?,
        image_url: str_of(request, "image_url"),
        series_image_url: str_of(request, "series_image_url"),
        season_image_url: str_of(request, "season_image_url"),
        estimated_bytes: request.get("estimated_bytes").and_then(|v| v.as_u64()),
        meta: meta.clone(),
    };
    mgr.start(app, req)
}

pub fn list(mgr: &DlManager) -> Vec<Value> {
    let dir = config::downloads_dir();
    let mut out = Vec::new();
    let Ok(entries) = std::fs::read_dir(&dir) else {
        return out;
    };
    let owner = crate::progress::current_owner();
    let waiting = crate::progress::owned_entries();
    for entry in entries.flatten() {
        let p = entry.path();
        if !p.is_dir() {
            continue;
        }
        let name = entry.file_name().to_string_lossy().into_owned();
        if name.ends_with(REPLACED) {
            continue;
        }
        let Some(mut meta) = read_meta(&p.join("meta.json")) else {
            out.extend(unreadable_record(&name, &p));
            continue;
        };
        refresh_paths(&mut meta, &p);
        show_watch_state_of(&mut meta, owner.as_deref(), &waiting);
        if name.strip_suffix(STAGED).and_then(|id| item_dir(id).ok()).is_some_and(|home| home.exists()) {
            // On its way to replace a finished copy, listed beside it.
            meta["replacing"] = json!(true);
        }
        let subs = crate::download_extras::local_subtitles(&p);
        if !subs.is_empty() {
            meta["subtitles"] = json!(subs);
        }
        if meta.get("status").and_then(|v| v.as_str()) == Some("complete") {
            meta["subtitles_settled"] = json!(if meta["type"] == "Audio" {
                p.join(crate::download_extras::LYRICS_FILE).exists()
            } else {
                crate::download_extras::subtitles_settled(&p)
            });
        }
        let item_id = meta
            .get("item_id")
            .and_then(|v| v.as_str())
            .unwrap_or_default();
        if meta.get("status").and_then(|v| v.as_str()) == Some("downloading")
            && !mgr.is_active(item_id)
        {
            // Stale from a previous run that died mid-download.
            meta["status"] = json!("error");
            meta["error"] = json!("interrupted");
        }
        out.push(meta);
    }
    out
}

/// Mirror server-side watch state into a download's meta.json (display only —
/// unlike progress::store_local this does NOT enqueue anything for sync).
pub fn set_watch_state(item_id: &str, position_ticks: u64, played: bool) {
    let Ok(dir) = item_dir(item_id) else {
        return;
    };
    let owner = crate::progress::current_owner();
    edit_meta(&dir, |meta| {
        meta["position_ticks"] = json!(position_ticks);
        meta["played"] = json!(played);
        if let Some(o) = owner {
            meta["watch_owner"] = json!(o);
        }
    });
}

/// Remove everything kept for an item. `DlManager::delete` is what the app
/// calls: it knows what is running.
pub fn delete(item_id: &str) -> Result<(), String> {
    for dir in [sibling_dir(item_id, STAGED)?, sibling_dir(item_id, REPLACED)?, item_dir(item_id)?] {
        if dir.exists() {
            std::fs::remove_dir_all(&dir).map_err(|e| e.to_string())?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_item_dir() -> PathBuf {
        let dir = std::env::temp_dir().join(format!("aquarium-test-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn file_names_cannot_replace_the_apps_own_files() {
        assert!(check_file_name("Some Film (2024).mkv").is_ok());
        for name in ["meta.json", "poster.jpg", "series_poster.jpg", "season_poster.jpg"] {
            assert!(check_file_name(name).is_err(), "{name}");
        }
        for name in ["", ".", "..", "../x.mkv", "/etc/x"] {
            assert!(check_file_name(name).is_err(), "{name}");
        }
    }

    #[test]
    fn stored_paths_are_ignored() {
        let dir = temp_item_dir();
        let mut meta = json!({
            "file": "missing.mkv",
            "path": "av://lavfi:testsrc",
            "poster_path": "/etc/passwd",
        });
        refresh_paths(&mut meta, &dir);
        assert!(meta.get("path").is_none());
        assert!(meta.get("poster_path").is_none());

        std::fs::write(dir.join("film.mkv"), b"x").unwrap();
        let mut meta = json!({ "file": "film.mkv", "path": "/elsewhere" });
        refresh_paths(&mut meta, &dir);
        assert_eq!(meta["path"], json!(dir.join("film.mkv").to_string_lossy()));
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_record_with_no_usable_file_has_no_path() {
        let dir = temp_item_dir();
        // An empty name would join to the folder itself.
        for file in [json!(""), json!("meta.json"), json!("../../etc/passwd"), json!(7)] {
            let mut meta = json!({ "file": file });
            refresh_paths(&mut meta, &dir);
            assert!(meta.get("path").is_none());
        }
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_record_that_is_not_an_object_is_no_record() {
        let dir = temp_item_dir();
        let path = dir.join("meta.json");
        std::fs::write(&path, "[1, 2, 3]").unwrap();
        assert!(read_meta(&path).is_none());
        std::fs::write(&path, r#"{"status":"complete"}"#).unwrap();
        assert!(read_meta(&path).is_some());
        std::fs::remove_dir_all(&dir).unwrap();
    }

    /// A Matroska head with a TimestampScale, and a tail whose clusters
    /// stop at `last_ms`.
    fn mkv(scale: Option<u32>, clusters_ms: &[u32]) -> (Vec<u8>, Vec<u8>) {
        let mut head = vec![0x1A, 0x45, 0xDF, 0xA3, 0x80];
        if let Some(sc) = scale {
            head.extend([0x2A, 0xD7, 0xB1, 0x84]);
            head.extend(sc.to_be_bytes());
        }
        let mut tail = vec![0u8; 7];
        for &ms in clusters_ms {
            // Unknown-size cluster, as a live mux writes it.
            tail.extend([0x1F, 0x43, 0xB6, 0x75, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]);
            // CRC-32, as ffmpeg writes it.
            tail.extend([0xBF, 0x84, 0x12, 0x34, 0x56, 0x78]);
            tail.extend([0xE7, 0x84]);
            tail.extend(ms.to_be_bytes());
            tail.extend([0xA3, 0x81, 0x00, 0x42, 0x1F, 0x43]);
        }
        (head, tail)
    }

    #[test]
    fn reads_the_last_cluster_timestamp() {
        let (h, t) = mkv(None, &[0, 5_000, 2_580_000]);
        assert_eq!(mkv_duration_from(&h, &t), Some(2580.0));
        let (h, t) = mkv(Some(100_000), &[0, 30_000]);
        assert_eq!(mkv_duration_from(&h, &t), Some(3.0));
        let (h, t) = mkv(None, &[]);
        assert_eq!(mkv_duration_from(&h, &t), None);
    }

    #[test]
    fn short_transcodes_are_caught_and_whole_ones_kept() {
        assert!(is_short(1200.0, 2640.0));
        assert!(!is_short(2600.0, 2640.0));
        // Short items aren't judged.
        assert!(!is_short(10.0, 90.0));
    }

    #[test]
    fn failures_back_off_then_stop() {
        let mut meta = json!({});
        let delays: Vec<Option<u64>> = (0..6)
            .map(|_| after_failure(&mut meta, "stalled: no data from the server for 90s", 0).1)
            .collect();
        assert_eq!(delays, vec![Some(5), Some(15), Some(45), Some(120), Some(300), None]);
        // An attempt that got somewhere starts the count again.
        assert_eq!(after_failure(&mut meta, "stream error: reset", 8 << 20).1, Some(5));
        // Not worth retrying unasked.
        assert_eq!(after_failure(&mut json!({}), "server returned 404 Not Found", 0).1, None);
        assert_eq!(after_failure(&mut json!({}), "server returned 503 Service Unavailable", 0).1, Some(5));
    }

    #[test]
    fn an_incomplete_copy_is_fetched_once_more() {
        let mut meta = json!({});
        let (msg, retry) = after_failure(&mut meta, "incomplete: 10 of 20 bytes", 0);
        assert_eq!(msg, "The first copy arrived incomplete — fetching it again");
        assert_eq!(retry, Some(2));
        assert_eq!(after_failure(&mut meta, "incomplete: 10 of 20 bytes", 0).1, None);
    }

    #[test]
    fn original_urls_are_told_from_transcodes() {
        assert!(is_original_url("http://s/Items/abc/Download"));
        assert!(!is_original_url("http://s/Videos/abc/stream.mkv?static=false"));
        assert!(is_original_url("http://s/Items/abc/Download?api_key=x"));
        assert!(!is_original_url("http://s/Items/abc/Download/x"));
    }

    // ---------- Pure helpers ----------

    #[test]
    fn item_ids_that_could_leave_the_downloads_folder_are_refused() {
        let ok = item_dir("9cd94f95847de72cdbda166c37504227").unwrap();
        assert_eq!(ok, config::downloads_dir().join("9cd94f95847de72cdbda166c37504227"));
        assert!(item_dir("a-b_C9").is_ok());
        assert!(item_dir(&"a".repeat(64)).is_ok());
        for bad in ["", ".", "..", "../config", "a/b", "/etc", "a\\b", "a b", "é", "a\0b"] {
            assert!(item_dir(bad).is_err(), "{bad:?}");
        }
        assert!(item_dir(&"a".repeat(65)).is_err());
        // The message quotes the id, cut short.
        let e = item_dir(&"/".repeat(200)).unwrap_err();
        assert!(e.starts_with("not a valid item id:") && e.len() < 100, "{e}");
    }

    #[test]
    fn a_nul_or_a_slash_anywhere_in_a_file_name_is_refused() {
        assert!(check_file_name("a\0.mkv").is_err());
        assert!(check_file_name("dir/a.mkv").is_err());
        // Only the exact reserved names: a film called "meta.json.mkv" is fine.
        assert!(check_file_name("meta.json.mkv").is_ok());
        assert!(check_file_name("lyrics.json").is_err());
        assert!(check_file_name("..mkv").is_ok());
    }

    #[test]
    fn api_keys_are_taken_out_of_stored_urls() {
        assert_eq!(strip_api_key("http://s/Items/1/Download"), "http://s/Items/1/Download");
        assert_eq!(strip_api_key("http://s/Items/1/Download?api_key=T"), "http://s/Items/1/Download");
        assert_eq!(strip_api_key("http://s/v?static=false&api_key=T&MaxWidth=1"), "http://s/v?static=false&MaxWidth=1");
        assert_eq!(strip_api_key("http://s/v?ApiKey=T&a=1"), "http://s/v?a=1");
        // Only the parameter itself, not one whose name merely contains it.
        assert_eq!(strip_api_key("http://s/v?my_api_key=1"), "http://s/v?my_api_key=1");
    }

    #[test]
    fn only_trouble_that_can_pass_is_retried_unasked() {
        for yes in [
            "server returned 500 Internal Server Error",
            "server returned 503 Service Unavailable",
            "server returned 408 Request Timeout",
            "server returned 429 Too Many Requests",
            "request failed: connection refused",
            "stream error: reset",
            "stalled: no data from the server for 90s",
        ] {
            assert!(is_retryable(yes), "{yes}");
        }
        for no in [
            "server returned 404 Not Found",
            "server returned 401 Unauthorized",
            "server returned 416 Range Not Satisfiable",
            "server returned junk",
            "No space left on device (os error 28)",
            "This download is from a different server. Delete it, or sign in to that server to finish it.",
        ] {
            assert!(!is_retryable(no), "{no}");
        }
    }

    #[test]
    fn a_failure_says_whether_and_when_it_will_be_tried_again() {
        let mut meta = json!({});
        let (msg, retry) = after_failure(&mut meta, "stream error: reset", 0);
        assert_eq!(msg, "stream error: reset — trying again");
        assert_eq!(retry, Some(5));
        assert_eq!(meta["auto_retries"], json!(1));
        let mut meta = json!({ "auto_retries": 5 });
        let (msg, retry) = after_failure(&mut meta, "stream error: reset", 0);
        assert_eq!(msg, "stream error: reset — stopped after 5 attempts");
        assert_eq!(retry, None);
        // Not retried: the message is passed on as it is, and nothing is counted.
        let mut meta = json!({});
        let (msg, retry) = after_failure(&mut meta, "No space left on device (os error 28)", 0);
        assert_eq!((msg.as_str(), retry), ("No space left on device (os error 28)", None));
        assert!(meta.get("auto_retries").is_none());
        // Just under the 4 MB that counts as getting somewhere.
        let mut meta = json!({ "auto_retries": 2 });
        assert_eq!(after_failure(&mut meta, "stream error: x", (4 << 20) - 1).1, Some(45));
        assert_eq!(after_failure(&mut meta, "stream error: x", 4 << 20).1, Some(5));
    }

    #[test]
    fn ebml_numbers_are_read_by_their_length_marker() {
        assert_eq!(read_vint(&[0x81], 0), Some((1, 1)));
        assert_eq!(read_vint(&[0x40, 0x02], 0), Some((2, 2)));
        assert_eq!(read_vint(&[0x01, 0, 0, 0, 0, 0, 0, 0x05], 0), Some((5, 8)));
        // A zero first byte would be a nine-byte length: not EBML.
        assert_eq!(read_vint(&[0x00, 1, 2, 3, 4, 5, 6, 7, 8], 0), None);
        assert_eq!(read_vint(&[0x40], 0), None, "runs off the end");
        assert_eq!(read_vint(&[], 0), None);
        assert_eq!(read_uint_element(&[0x82, 0x01, 0x00], 0), Some(256));
        assert_eq!(read_uint_element(&[0x80], 0), None, "empty");
        assert_eq!(read_uint_element(&[0x89, 0, 0, 0, 0, 0, 0, 0, 0, 0], 0), None, "wider than a u64");
        assert_eq!(read_uint_element(&[0x84, 0x01], 0), None, "runs off the end");
        assert_eq!(find_all(b"abcabc", b"bc").collect::<Vec<_>>(), vec![1, 4]);
    }

    #[test]
    fn a_cluster_without_a_timestamp_first_is_skipped_for_an_earlier_one() {
        let (h, mut t) = mkv(None, &[7_000]);
        // A last cluster whose first child is something else.
        t.extend([0x1F, 0x43, 0xB6, 0x75, 0x81, 0xA3, 0x81, 0x00]);
        assert_eq!(mkv_duration_from(&h, &t), Some(7.0));
    }

    #[test]
    fn mkv_duration_reads_real_files_and_refuses_anything_else() {
        let dir = temp_item_dir();
        let (h, t) = mkv(Some(1_000_000), &[0, 61_500]);
        let file = dir.join("a.mkv");
        std::fs::write(&file, [h, t].concat()).unwrap();
        assert_eq!(mkv_duration_secs(&file), Some(61.5));
        std::fs::write(dir.join("b.mp4"), b"\0\0\0\x18ftypmp42 not matroska").unwrap();
        assert_eq!(mkv_duration_secs(&dir.join("b.mp4")), None);
        std::fs::write(dir.join("c.mkv"), b"").unwrap();
        assert_eq!(mkv_duration_secs(&dir.join("c.mkv")), None);
        assert_eq!(mkv_duration_secs(&dir.join("missing.mkv")), None);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn free_space_is_known_even_before_the_downloads_folder_exists() {
        let _s = crate::test_support::sandbox();
        assert!(!config::downloads_dir().exists());
        assert!(free_space().is_some_and(|n| n > 0));
        std::fs::create_dir_all(config::downloads_dir()).unwrap();
        assert!(free_space().is_some_and(|n| n > 0));
    }

    // ---------- Records on disk ----------

    fn write_record(id: &str, meta: Value) -> PathBuf {
        let dir = item_dir(id).unwrap();
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("meta.json"), meta.to_string()).unwrap();
        dir
    }

    fn record(id: &str) -> Value {
        read_meta(&item_dir(id).unwrap().join("meta.json")).unwrap_or(Value::Null)
    }

    #[test]
    fn list_works_out_paths_from_the_folder_and_flags_stale_downloads() {
        let _s = crate::test_support::sandbox();
        let done = write_record("done", json!({ "item_id": "done", "file": "Film.mkv", "status": "complete", "path": "/elsewhere" }));
        std::fs::write(done.join("Film.mkv"), vec![0u8; 1234]).unwrap();
        std::fs::write(done.join("poster.jpg"), b"jpg").unwrap();
        std::fs::write(done.join("season_poster.jpg"), b"jpg").unwrap();
        std::fs::write(done.join("sub.2.eng.srt"), b"1\n").unwrap();
        std::fs::write(
            done.join("subtitles.json"),
            json!({ "complete": true, "entries": [
                { "index": 2, "file": "sub.2.eng.srt", "lang": "eng" },
                { "index": 3, "file": "sub.3.fre.srt", "lang": "fre" },
            ] })
            .to_string(),
        )
        .unwrap();
        write_record("stale", json!({ "item_id": "stale", "file": "S.mkv", "status": "downloading" }));
        write_record("paused", json!({ "item_id": "paused", "file": "P.mkv", "status": "paused" }));
        write_record("junk", json!([1, 2]));
        std::fs::create_dir_all(item_dir("empty").unwrap()).unwrap();
        std::fs::write(config::downloads_dir().join("stray.txt"), b"x").unwrap();

        let app = crate::test_support::mock_app();
        let mgr = app.state::<DlManager>();
        let mut all = list(&mgr);
        all.sort_by_key(|m| m["item_id"].as_str().unwrap_or("").to_string());
        let ids: Vec<&str> = all.iter().map(|m| m["item_id"].as_str().unwrap()).collect();
        assert_eq!(ids, ["done", "paused", "stale"]);

        let d = &all[0];
        assert_eq!(d["path"], json!(done.join("Film.mkv").to_string_lossy()));
        assert_eq!(d["size_bytes"], json!(1234));
        assert_eq!(d["poster_path"], json!(done.join("poster.jpg").to_string_lossy()));
        assert_eq!(d["season_poster_path"], json!(done.join("season_poster.jpg").to_string_lossy()));
        assert!(d.get("series_poster_path").is_none());
        // Only the subtitle files that are really there.
        let subs = d["subtitles"].as_array().unwrap();
        assert_eq!(subs.len(), 1);
        assert_eq!(subs[0]["path"], json!(done.join("sub.2.eng.srt").to_string_lossy()));
        assert_eq!(d["subtitles_settled"], json!(true));

        assert_eq!(all[1]["status"], json!("paused"));
        assert!(all[1].get("subtitles_settled").is_none());
        // Died mid-transfer in an earlier run: shown as failed.
        assert_eq!(all[2]["status"], json!("error"));
        assert_eq!(all[2]["error"], json!("interrupted"));
        assert!(all[2].get("path").is_none());
        // list only reports; the record on disk is unchanged.
        assert_eq!(record("stale")["status"], json!("downloading"));
    }

    #[test]
    fn an_empty_downloads_folder_lists_nothing() {
        let _s = crate::test_support::sandbox();
        let app = crate::test_support::mock_app();
        assert!(list(&app.state::<DlManager>()).is_empty());
    }

    #[test]
    fn watch_state_is_mirrored_into_the_record_only() {
        let _s = crate::test_support::sandbox();
        write_record("w1", json!({ "item_id": "w1", "status": "complete", "file": "f.mkv" }));
        set_watch_state("w1", 12_340_000, true);
        let m = record("w1");
        assert_eq!(m["position_ticks"], json!(12_340_000));
        assert_eq!(m["played"], json!(true));
        assert_eq!(m["status"], json!("complete"));
        // No record, or no usable id: nothing is created.
        set_watch_state("w2", 1, false);
        assert!(!item_dir("w2").unwrap().exists());
        set_watch_state("../w3", 1, false);
        write_record("w4", json!("text"));
        set_watch_state("w4", 1, false);
        assert_eq!(std::fs::read_to_string(item_dir("w4").unwrap().join("meta.json")).unwrap(), "\"text\"");
    }

    fn folder(name: &str, files: &[(&str, &str)]) -> PathBuf {
        let dir = config::downloads_dir().join(name);
        std::fs::create_dir_all(&dir).unwrap();
        for (file, text) in files {
            std::fs::write(dir.join(file), text).unwrap();
        }
        dir
    }

    const WHOLE: &str = r#"{"status":"complete","file":"f.mkv"}"#;

    #[test]
    fn a_folder_with_no_readable_record_is_listed_so_it_can_be_deleted() {
        let _s = crate::test_support::sandbox();
        folder("lost1", &[("meta.json", "{ cut sho"), ("A Film.mkv", "picture"), ("poster.jpg", "p"), ("sub.2.eng.srt", "s")]);
        folder("lost2", &[("B Film.mkv.part", "pic")]);
        let app = crate::test_support::mock_app();
        let mgr = app.state::<DlManager>();
        sweep();
        let mut all = list(&mgr);
        all.sort_by_key(|m| m["item_id"].as_str().unwrap_or("").to_string());
        assert_eq!(all.len(), 2, "nothing with a file in it is cleared away");
        assert_eq!(all[0]["title"], json!("A Film.mkv"));
        assert_eq!(all[0]["size_bytes"], json!(7));
        assert_eq!(all[0]["unreadable"], json!(true));
        assert_eq!(all[0]["status"], json!("error"));
        assert_eq!(all[1]["title"], json!("B Film.mkv.part"));
        mgr.delete("lost1").unwrap();
        assert_eq!(list(&mgr).len(), 1);
    }

    #[test]
    fn the_launch_sweep_clears_only_folders_with_no_download_in_them() {
        let _s = crate::test_support::sandbox();
        let scrap = format!("meta.json.7{}", config::TEMP_SUFFIX);
        let empty = folder("empty", &[]);
        let art = folder("art", &[("poster.jpg", "p"), ("meta.json", ""), (scrap.as_str(), "{")]);
        let done = folder("done", &[("meta.json", WHOLE), ("f.mkv", "x"), (scrap.as_str(), "{")]);
        let failed = folder("failed", &[("meta.json", r#"{"status":"error","file":"f.mkv"}"#)]);
        let stranger = folder("not an id", &[]);
        sweep();
        assert!(!empty.exists() && !art.exists());
        assert!(done.join("f.mkv").exists() && !done.join(&scrap).exists());
        assert!(failed.exists(), "a failed download can still be retried");
        assert!(stranger.exists(), "not one of ours");
    }

    #[test]
    fn the_launch_sweep_finishes_a_replacement_cut_short() {
        let _s = crate::test_support::sandbox();
        let text = |id: &str| std::fs::read_to_string(item_dir(id).unwrap().join("f.mkv")).unwrap_or_default();
        // Between the two renames.
        folder("a1.old", &[("meta.json", WHOLE), ("f.mkv", "old")]);
        folder("a1.new", &[("meta.json", WHOLE), ("f.mkv", "new")]);
        // Whole, and not yet moved.
        folder("a2", &[("meta.json", WHOLE), ("f.mkv", "old")]);
        folder("a2.new", &[("meta.json", WHOLE), ("f.mkv", "new")]);
        // Moved, and the old one not yet removed.
        folder("a3", &[("meta.json", WHOLE), ("f.mkv", "new")]);
        folder("a3.old", &[("meta.json", WHOLE), ("f.mkv", "old")]);
        // Still arriving: the good copy stays, and so does the part.
        folder("a4", &[("meta.json", WHOLE), ("f.mkv", "old")]);
        folder("a4.new", &[("meta.json", r#"{"status":"downloading","file":"g.mkv"}"#), ("g.mkv.part", "ne")]);
        // Only the old one left.
        folder("a5.old", &[("meta.json", WHOLE), ("f.mkv", "old")]);
        sweep();
        assert_eq!(["a1", "a2", "a3", "a4", "a5"].map(text), ["new", "new", "new", "old", "old"]);
        let mut left: Vec<String> = std::fs::read_dir(config::downloads_dir())
            .unwrap()
            .flatten()
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .collect();
        left.sort();
        assert_eq!(left, ["a1", "a2", "a3", "a4", "a4.new", "a5"]);
    }

    #[test]
    fn another_accounts_place_in_a_download_is_not_shown_as_yours() {
        let _s = crate::test_support::sandbox();
        crate::test_support::sign_in("http://jf");
        write_record("w1", json!({ "item_id": "w1", "status": "complete", "position_ticks": 9, "played": true, "watch_owner": "http://jf|other" }));
        write_record("w2", json!({ "item_id": "w2", "status": "complete", "position_ticks": 9, "played": true }));
        let app = crate::test_support::mock_app();
        let mgr = app.state::<DlManager>();
        let shown = |id: &str| {
            let m = list(&mgr).into_iter().find(|m| m["item_id"] == id).unwrap();
            (m["position_ticks"].as_u64(), m["played"].as_bool())
        };
        assert_eq!(shown("w1"), (Some(0), Some(false)));
        assert_eq!(shown("w2"), (Some(9), Some(true)), "a record from before owners");
        // This account's own place, not yet sent, once it has one.
        set_watch_state("w1", 5, false);
        assert_eq!(shown("w1"), (Some(5), Some(false)));
        assert_eq!(record("w1")["watch_owner"], json!(crate::progress::current_owner()));
    }

    #[test]
    fn content_range_and_validators_are_read() {
        assert_eq!(parse_content_range("bytes 100-199/200"), Some((100, Some(200))));
        assert_eq!(parse_content_range("bytes 0-1/*"), Some((0, None)));
        for bad in ["", "bytes */200", "bytes x-1/2", "items 1-2/3", "bytes 12"] {
            assert_eq!(parse_content_range(bad), None, "{bad}");
        }
        let v = |e, m| validator_from(e, m);
        assert_eq!(v(Some("\"a\""), Some("Mon")).as_deref(), Some("\"a\""));
        assert_eq!(v(Some("W/\"a\""), Some("Mon")).as_deref(), Some("Mon"));
        assert_eq!(v(Some("W/\"a\""), None), None);
        assert_eq!(v(None, None), None);
    }

    #[tokio::test]
    async fn an_answer_is_waited_for_only_so_long_and_a_stop_is_heard_meanwhile() {
        let soon = std::time::Duration::from_millis(20);
        let long = std::time::Duration::from_secs(60);
        assert_eq!(answer(async { 7 }, &AtomicU8::new(RUN), long).await, Ok(7));
        let silent = answer(std::future::pending::<()>(), &AtomicU8::new(RUN), soon).await.unwrap_err();
        assert!(is_retryable(&silent), "{silent}");
        for (flag, says) in [(CANCEL, "canceled"), (PAUSE, "paused")] {
            let e = answer(std::future::pending::<()>(), &AtomicU8::new(flag), long).await;
            assert_eq!(e, Err(says.to_string()));
        }
    }

    #[test]
    fn delete_removes_the_folder_and_is_fine_when_it_is_gone() {
        let _s = crate::test_support::sandbox();
        let dir = write_record("del", json!({}));
        std::fs::write(dir.join("x.mkv.part"), b"x").unwrap();
        delete("del").unwrap();
        assert!(!dir.exists());
        delete("del").unwrap();
    }

    /// Regression: 6210523 (an item id from IPC was joined straight onto the
    /// downloads folder, so ".." deleted the data folder).
    #[test]
    fn delete_with_an_id_that_leaves_the_folder_touches_nothing() {
        let _s = crate::test_support::sandbox();
        write_record("keep", json!({}));
        std::fs::write(config::data_dir().join("precious"), b"x").unwrap();
        for bad in ["..", "../..", "/", "keep/..", ""] {
            assert!(delete(bad).is_err(), "{bad:?}");
        }
        assert!(config::data_dir().join("precious").exists());
        assert!(item_dir("keep").unwrap().exists());
    }

    #[test]
    fn cancel_and_pause_of_something_not_running_do_nothing() {
        let _s = crate::test_support::sandbox();
        let app = crate::test_support::mock_app();
        let mgr = app.state::<DlManager>();
        mgr.cancel("nothing");
        mgr.pause("nothing");
        assert!(!mgr.is_active("nothing"));
        assert_eq!(mgr.active_count(), 0);
        mgr.sync_keep_awake();
        assert!(!crate::test_support::debug_log().contains("suspend inhibit"));
    }

    // ---------- Transfers, against a stand-in server ----------

    use crate::test_support::{capture_events, mock_app, sandbox, sign_in, wait_until, Body, Events, FakeServer, Gate, Req, Resp, TEST_TOKEN};
    use tauri::Listener;

    const ID: &str = "0123abcd";
    const DL: &str = "/Items/0123abcd/Download";
    const TRANSCODE: &str = "/Videos/0123abcd/stream.mkv";
    const ENDS: [&str; 4] = ["complete", "error", "canceled", "paused"];

    fn film(n: usize) -> Vec<u8> {
        (0..n).map(|i| (i % 251) as u8).collect()
    }

    /// A Jellyfin that also answers the item lookup the subtitle step makes
    /// once a download completes (an item with no subtitles), and hands
    /// everything else to `handler`.
    fn dl_server(handler: impl Fn(&Req) -> Resp + Send + Sync + 'static) -> FakeServer {
        FakeServer::jellyfin(move |req| {
            let p = req.path();
            if p.starts_with("/Items/") && p.matches('/').count() == 2 {
                return Resp::json(200, json!({ "MediaSources": [{ "Id": "src", "MediaStreams": [] }] }));
            }
            handler(req)
        })
    }

    /// Serves `body` at `path`, honouring `Range: bytes=N-` with a 206.
    fn ranged(path: &'static str, body: Vec<u8>) -> impl Fn(&Req) -> Resp + Send + Sync + 'static {
        move |req| {
            if req.path() != path {
                return Resp::status(404);
            }
            let from = req
                .header("range")
                .and_then(|r| r.strip_prefix("bytes="))
                .and_then(|r| r.trim_end_matches('-').parse::<usize>().ok());
            match from {
                Some(n) if n < body.len() => Resp::bytes(206, "video/mp4", body[n..].to_vec())
                    .header("Content-Range", &format!("bytes {}-{}/{}", n, body.len() - 1, body.len())),
                // As Jellyfin answers it (checked on the QA server, 12.2).
                Some(_) => Resp::status(416).header("Content-Range", &format!("bytes */{}", body.len())),
                None => Resp::bytes(200, "video/mp4", body.clone()),
            }
        }
    }

    fn dl_request(server: &FakeServer, path_and_query: &str, file: &str) -> DownloadRequest {
        DownloadRequest {
            item_id: ID.into(),
            url: format!("{}{}", server.url, path_and_query),
            file_name: file.into(),
            image_url: None,
            series_image_url: None,
            season_image_url: None,
            estimated_bytes: None,
            meta: json!({ "title": "A Film" }),
        }
    }

    fn terminals(events: &Events) -> Vec<Value> {
        events
            .all()
            .into_iter()
            .filter(|e| ENDS.contains(&e["state"].as_str().unwrap_or("")))
            .collect()
    }

    /// The `n`th (1-based) terminal event of the run.
    async fn nth_end(events: &Events, n: usize) -> Value {
        wait_until("the download to end", || terminals(events).len() >= n).await;
        terminals(events)[n - 1].clone()
    }

    /// Wait for the subtitle step a completed download starts on its own, so
    /// it never runs on into the next test's sandbox.
    async fn subtitles_done(id: &str) {
        let index = item_dir(id).unwrap().join("subtitles.json");
        wait_until("the subtitle step", || index.exists()).await;
    }

    fn part_len(file: &str) -> u64 {
        std::fs::metadata(item_dir(ID).unwrap().join(format!("{file}.part"))).map(|m| m.len()).unwrap_or(0)
    }

    fn token_in(req: &Req) -> Option<String> {
        let h = req.header("authorization")?;
        let start = h.find("Token=\"")? + 7;
        Some(h[start..].split('"').next()?.to_string())
    }

    #[tokio::test]
    async fn a_static_download_is_fetched_whole_with_the_header_and_its_posters() {
        let _s = sandbox();
        let server = dl_server(|req| match req.path() {
            DL => Resp::bytes(200, "video/mp4", film(3000)),
            p if p.starts_with("/img/") => Resp::bytes(200, "image/jpeg", p.as_bytes().to_vec()),
            _ => Resp::status(404),
        });
        sign_in(&server.url);
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        let mgr = app.state::<DlManager>();
        let mut req = dl_request(&server, &format!("{DL}?api_key=leaked-token&static=true"), "A Film.mp4");
        req.image_url = Some(format!("{}/img/primary", server.url));
        req.series_image_url = Some(format!("{}/img/series", server.url));
        req.season_image_url = Some(format!("{}/img/season", server.url));
        mgr.start(app.handle().clone(), req).unwrap();

        // The record is written before anything is fetched, without the key.
        let m = record(ID);
        assert_eq!(m["status"], json!("downloading"));
        assert_eq!(m["item_id"], json!(ID));
        assert_eq!(m["file"], json!("A Film.mp4"));
        assert_eq!(m["title"], json!("A Film"));
        assert_eq!(m["request"]["url"], json!(format!("{}{DL}?static=true", server.url)));
        assert_eq!(m["request"]["image_url"], json!(format!("{}/img/primary", server.url)));
        assert!(!std::fs::read_to_string(item_dir(ID).unwrap().join("meta.json")).unwrap().contains("leaked-token"));

        assert_eq!(nth_end(&events, 1).await, json!({ "item_id": ID, "state": "complete" }));
        subtitles_done(ID).await;
        let dir = item_dir(ID).unwrap();
        assert_eq!(std::fs::read(dir.join("A Film.mp4")).unwrap(), film(3000));
        assert!(!dir.join("A Film.mp4.part").exists());
        assert_eq!(std::fs::read(dir.join("poster.jpg")).unwrap(), b"/img/primary");
        assert_eq!(std::fs::read(dir.join("series_poster.jpg")).unwrap(), b"/img/series");
        assert_eq!(std::fs::read(dir.join("season_poster.jpg")).unwrap(), b"/img/season");
        assert_eq!(record(ID)["status"], json!("complete"));

        let fetch = server.requests_to(DL).pop().unwrap();
        assert_eq!(token_in(&fetch).as_deref(), Some(TEST_TOKEN));
        assert!(fetch.header("authorization").unwrap().starts_with("MediaBrowser "));
        assert!(fetch.header("x-emby-token").is_none());
        assert!(fetch.header("range").is_none());

        assert!(!mgr.is_active(ID));
        assert_eq!(mgr.active_count(), 0);
        let listed = list(&mgr);
        assert_eq!(listed.len(), 1);
        assert_eq!(listed[0]["size_bytes"], json!(3000));
        assert_eq!(listed[0]["subtitles_settled"], json!(true));
        assert!(listed[0]["series_poster_path"].is_string());
        assert!(crate::test_support::debug_log().contains(&format!("download {ID} -> complete")));
    }

    #[tokio::test]
    async fn progress_reports_bytes_against_the_files_length() {
        let _s = sandbox();
        let gate = Gate::new();
        let g = gate.clone();
        let server = dl_server(move |_| {
            Resp::body(200, Body::Gated { first: film(1000), rest: film(1000), gate: g.clone(), sized: true })
        });
        sign_in(&server.url);
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        app.state::<DlManager>().start(app.handle().clone(), dl_request(&server, DL, "f.mp4")).unwrap();
        wait_until("the first half", || part_len("f.mp4") >= 1000).await;
        // Progress goes out at most every 0.4 s; let that pass before the rest.
        tokio::time::sleep(std::time::Duration::from_millis(500)).await;
        gate.open();
        assert_eq!(nth_end(&events, 1).await["state"], json!("complete"));
        subtitles_done(ID).await;
        let progress: Vec<Value> = events.all().into_iter().filter(|e| e["state"] == "downloading").collect();
        let p = progress.last().expect("a progress event");
        assert_eq!(p["item_id"], json!(ID));
        assert_eq!(p["received"], json!(2000));
        assert_eq!(p["total"], json!(2000));
        assert_eq!(p["estimated"], json!(false));
        assert!(p["speed_bps"].as_u64().is_some_and(|s| s > 0));
        assert_eq!(events.states(), ["downloading", "complete"]);
    }

    #[tokio::test]
    async fn a_transcode_with_no_length_reports_the_estimate_as_its_total() {
        let _s = sandbox();
        let gate = Gate::new();
        let g = gate.clone();
        let server = dl_server(move |_| {
            Resp::body(200, Body::Gated { first: film(1000), rest: film(500), gate: g.clone(), sized: false })
        });
        sign_in(&server.url);
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        let mut req = dl_request(&server, &format!("{TRANSCODE}?static=false"), "f (720p).mkv");
        req.estimated_bytes = Some(5000);
        // A runtime, but no Matroska clusters to read: not judged.
        req.meta = json!({ "run_time_ticks": 26_400_000_000u64 });
        app.state::<DlManager>().start(app.handle().clone(), req).unwrap();
        assert_eq!(record(ID)["estimated_bytes"], json!(5000));
        assert_eq!(record(ID)["request"]["estimated_bytes"], json!(5000));
        wait_until("the first part", || part_len("f (720p).mkv") >= 1000).await;
        tokio::time::sleep(std::time::Duration::from_millis(500)).await;
        gate.open();
        assert_eq!(nth_end(&events, 1).await["state"], json!("complete"));
        subtitles_done(ID).await;
        let p = events.all().into_iter().filter(|e| e["state"] == "downloading").last().expect("progress");
        assert_eq!(p["received"], json!(1500));
        assert_eq!(p["total"], json!(5000));
        assert_eq!(p["estimated"], json!(true));
        assert_eq!(std::fs::read(item_dir(ID).unwrap().join("f (720p).mkv")).unwrap().len(), 1500);
    }

    #[tokio::test]
    async fn pausing_keeps_the_part_and_carrying_on_asks_for_the_rest_with_range() {
        let _s = sandbox();
        let whole = film(2000);
        let gate = Gate::new();
        let g = gate.clone();
        let serve_rest = ranged(DL, whole.clone());
        let first = whole[..1000].to_vec();
        let server = dl_server(move |req| {
            if req.header("range").is_some() {
                return serve_rest(req);
            }
            Resp::body(200, Body::Gated { first: first.clone(), rest: vec![9; 1000], gate: g.clone(), sized: true })
        });
        sign_in(&server.url);
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        let mgr = app.state::<DlManager>();
        mgr.start(app.handle().clone(), dl_request(&server, DL, "f.mp4")).unwrap();
        wait_until("the first half", || part_len("f.mp4") >= 1000).await;
        mgr.pause(ID);
        // Noticed on the next poll of a stream that has gone quiet.
        assert_eq!(nth_end(&events, 1).await, json!({ "item_id": ID, "state": "paused" }));
        assert_eq!(record(ID)["status"], json!("paused"));
        assert_eq!(part_len("f.mp4"), 1000);
        assert!(!mgr.is_active(ID));

        restart(app.handle().clone(), &mgr, ID, false).unwrap();
        assert_eq!(nth_end(&events, 2).await["state"], json!("complete"));
        subtitles_done(ID).await;
        let resumed = server.requests_to(DL).pop().unwrap();
        assert_eq!(resumed.header("range"), Some("bytes=1000-"));
        assert_eq!(token_in(&resumed).as_deref(), Some(TEST_TOKEN));
        assert_eq!(std::fs::read(item_dir(ID).unwrap().join("f.mp4")).unwrap(), whole);
        gate.open();
    }

    #[tokio::test]
    async fn cancelling_throws_away_what_arrived() {
        let _s = sandbox();
        let gate = Gate::new();
        let g = gate.clone();
        let server = dl_server(move |_| {
            Resp::body(200, Body::Gated { first: film(1000), rest: film(1000), gate: g.clone(), sized: true })
        });
        sign_in(&server.url);
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        let mgr = app.state::<DlManager>();
        mgr.start(app.handle().clone(), dl_request(&server, DL, "f.mp4")).unwrap();
        assert!(mgr.is_active(ID));
        wait_until("the first half", || part_len("f.mp4") >= 1000).await;
        mgr.cancel(ID);
        // The next piece arriving is when the flag is read.
        gate.open();
        assert_eq!(nth_end(&events, 1).await, json!({ "item_id": ID, "state": "canceled" }));
        assert!(!item_dir(ID).unwrap().exists());
        assert!(!mgr.is_active(ID));
        assert!(list(&mgr).is_empty());
    }

    /// The frontend queue does the asking at launch (`restoreDownloadQueue`),
    /// for the records listed as interrupted.
    #[tokio::test]
    async fn an_interrupted_file_is_listed_and_resumes_from_its_part() {
        let _s = sandbox();
        let whole = film(3000);
        let server = dl_server(ranged(DL, whole.clone()));
        sign_in(&server.url);
        let request = json!({ "url": format!("{}{DL}", server.url) });
        let dir = write_record(ID, json!({ "item_id": ID, "file": "f.mp4", "status": "downloading", "request": request }));
        std::fs::write(dir.join("f.mp4.part"), &whole[..1200]).unwrap();
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        let mgr = app.state::<DlManager>();
        sweep();
        assert_eq!(mgr.active_count(), 0, "nothing starts before the frontend is listening");
        let listed = list(&mgr);
        assert_eq!((&listed[0]["status"], &listed[0]["error"]), (&json!("error"), &json!("interrupted")));
        restart(app.handle().clone(), &mgr, ID, false).unwrap();
        assert_eq!(nth_end(&events, 1).await, json!({ "item_id": ID, "state": "complete" }));
        subtitles_done(ID).await;
        let asked = server.requests_to(DL);
        assert_eq!(asked.len(), 1);
        assert_eq!(asked[0].header("range"), Some("bytes=1200-"));
        assert_eq!(std::fs::read(dir.join("f.mp4")).unwrap(), whole);
    }

    #[tokio::test]
    async fn a_part_that_already_holds_the_whole_file_is_finished_not_failed_with_416() {
        let _s = sandbox();
        let whole = film(3000);
        let server = dl_server(ranged(DL, whole.clone()));
        sign_in(&server.url);
        let dir = write_record(ID, json!({ "item_id": ID, "file": "f.mp4", "status": "error", "request": { "url": format!("{}{DL}", server.url) } }));
        std::fs::write(dir.join("f.mp4.part"), &whole).unwrap();
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        restart(app.handle().clone(), &app.state::<DlManager>(), ID, true).unwrap();
        assert_eq!(nth_end(&events, 1).await["state"], json!("complete"));
        subtitles_done(ID).await;
        assert_eq!(server.requests_to(DL).len(), 1);
        assert_eq!(std::fs::read(dir.join("f.mp4")).unwrap(), whole);
        assert!(!dir.join("f.mp4.part").exists());
    }

    #[tokio::test]
    async fn a_part_longer_than_the_file_is_dropped_and_the_file_fetched_again() {
        let _s = sandbox();
        let whole = film(3000);
        let server = dl_server(ranged(DL, whole.clone()));
        sign_in(&server.url);
        let dir = write_record(ID, json!({ "item_id": ID, "file": "f.mp4", "status": "error", "request": { "url": format!("{}{DL}", server.url) } }));
        std::fs::write(dir.join("f.mp4.part"), vec![0u8; 4000]).unwrap();
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        restart(app.handle().clone(), &app.state::<DlManager>(), ID, true).unwrap();
        assert_eq!(nth_end(&events, 1).await["state"], json!("complete"));
        subtitles_done(ID).await;
        let asked = server.requests_to(DL);
        assert_eq!(asked.iter().map(|r| r.header("range").map(str::to_string)).collect::<Vec<_>>(), vec![Some("bytes=4000-".to_string()), None]);
        assert_eq!(std::fs::read(dir.join("f.mp4")).unwrap(), whole);
    }

    #[tokio::test]
    async fn a_server_that_ignores_range_starts_the_file_over() {
        // A transcode answers a Range with a fresh 200: the old part goes.
        let _s = sandbox();
        let server = dl_server(|_| Resp::body(200, Body::Chunked(vec![b"new ".to_vec(), b"bytes".to_vec()])));
        sign_in(&server.url);
        let url = format!("{}{TRANSCODE}?static=false", server.url);
        let dir = write_record(ID, json!({ "item_id": ID, "file": "t.mkv", "status": "error", "request": { "url": url } }));
        std::fs::write(dir.join("t.mkv.part"), b"OLD PARTIAL CONTENT").unwrap();
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        restart(app.handle().clone(), &app.state::<DlManager>(), ID, true).unwrap();
        assert_eq!(nth_end(&events, 1).await["state"], json!("complete"));
        subtitles_done(ID).await;
        assert_eq!(server.requests_to(TRANSCODE)[0].header("range"), Some("bytes=19-"));
        assert_eq!(std::fs::read(dir.join("t.mkv")).unwrap(), b"new bytes");
    }

    /// The server holds its whole answer back, as it does while a conversion
    /// starts.
    #[tokio::test]
    async fn cancel_and_pause_are_heard_before_the_server_has_answered() {
        let _s = sandbox();
        let answer_now = Arc::new(std::sync::atomic::AtomicBool::new(false));
        let g = answer_now.clone();
        let server = dl_server(move |_| {
            while !g.load(Ordering::SeqCst) {
                std::thread::sleep(std::time::Duration::from_millis(10));
            }
            Resp::status(500)
        });
        sign_in(&server.url);
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        let mgr = app.state::<DlManager>();
        mgr.start(app.handle().clone(), dl_request(&server, TRANSCODE, "t.mkv")).unwrap();
        wait_until("the request", || !server.requests_to(TRANSCODE).is_empty()).await;
        mgr.pause(ID);
        assert_eq!(nth_end(&events, 1).await["state"], json!("paused"));
        restart(app.handle().clone(), &mgr, ID, false).unwrap();
        mgr.cancel(ID);
        mgr.pause(ID); // too late: the cancel stands
        assert_eq!(nth_end(&events, 2).await["state"], json!("canceled"));
        assert!(!item_dir(ID).unwrap().exists());
        answer_now.store(true, Ordering::SeqCst);
    }

    #[tokio::test]
    async fn a_file_that_changed_on_the_server_is_fetched_whole_not_joined_to_the_old_half() {
        let _s = sandbox();
        let server = dl_server(|req| match req.header("if-range") {
            // The version the part is of is gone: all of the new one.
            Some("\"v1\"") => Resp::bytes(200, "video/mp4", b"NEW FILE".to_vec()).header("ETag", "\"v2\""),
            _ => Resp::status(400),
        });
        sign_in(&server.url);
        let dir = write_record(ID, json!({ "item_id": ID, "file": "f.mp4", "status": "error", "validator": "\"v1\"",
            "request": { "url": format!("{}{DL}", server.url) } }));
        std::fs::write(dir.join("f.mp4.part"), b"OLD").unwrap();
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        restart(app.handle().clone(), &app.state::<DlManager>(), ID, false).unwrap();
        assert_eq!(nth_end(&events, 1).await["state"], json!("complete"));
        subtitles_done(ID).await;
        assert_eq!(server.requests_to(DL)[0].header("range"), Some("bytes=3-"));
        assert_eq!(std::fs::read(dir.join("f.mp4")).unwrap(), b"NEW FILE");
        assert!(record(ID).get("validator").is_none(), "of no use once finished");
    }

    #[tokio::test]
    async fn a_piece_that_is_not_the_one_asked_for_is_not_added_on() {
        let _s = sandbox();
        let server = dl_server(|req| match req.header("range") {
            Some(_) => Resp::bytes(206, "video/mp4", b"wrong".to_vec()).header("Content-Range", "bytes 0-4/8"),
            None => Resp::bytes(200, "video/mp4", b"complete".to_vec()),
        });
        sign_in(&server.url);
        let dir = write_record(ID, json!({ "item_id": ID, "file": "f.mp4", "status": "error",
            "request": { "url": format!("{}{DL}", server.url) } }));
        std::fs::write(dir.join("f.mp4.part"), b"com").unwrap();
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        restart(app.handle().clone(), &app.state::<DlManager>(), ID, false).unwrap();
        assert_eq!(nth_end(&events, 1).await["state"], json!("complete"));
        subtitles_done(ID).await;
        assert_eq!(std::fs::read(dir.join("f.mp4")).unwrap(), b"complete");
    }

    #[tokio::test]
    async fn the_validator_of_a_part_is_kept_for_its_resume() {
        let _s = sandbox();
        let server = dl_server(|req| {
            let short = Resp::body(200, Body::Short { declared: 5000, sent: film(700) });
            if req.path() == DL { short.header("ETag", "\"v1\"") } else { short }
        });
        sign_in(&server.url);
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        let mgr = app.state::<DlManager>();
        mgr.start(app.handle().clone(), dl_request(&server, DL, "f.mp4")).unwrap();
        nth_end(&events, 1).await;
        assert_eq!(record(ID)["validator"], json!("\"v1\""));
        // Asked for again from its page rather than by Retry: the same part.
        mgr.start(app.handle().clone(), dl_request(&server, DL, "f.mp4")).unwrap();
        assert_eq!(record(ID)["validator"], json!("\"v1\""));
        nth_end(&events, 2).await;
        // As another file: that part is of no use to it.
        mgr.start(app.handle().clone(), dl_request(&server, TRANSCODE, "t.mkv")).unwrap();
        assert!(record(ID).get("validator").is_none());
        assert!(!item_dir(ID).unwrap().join("f.mp4.part").exists());
        nth_end(&events, 3).await;
    }

    #[tokio::test]
    async fn the_good_copy_stays_until_its_replacement_has_landed_whole() {
        let _s = sandbox();
        let gate = Gate::new();
        let g = gate.clone();
        let server = dl_server(move |_| {
            Resp::body(200, Body::Gated { first: film(100), rest: film(100), gate: g.clone(), sized: true })
        });
        sign_in(&server.url);
        let home = write_record(ID, json!({ "item_id": ID, "file": "old.mkv", "status": "complete", "position_ticks": 7, "played": false }));
        std::fs::write(home.join("old.mkv"), b"good").unwrap();
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        let mgr = app.state::<DlManager>();
        let part = config::downloads_dir().join(format!("{ID}.new")).join("new.mkv.part");
        let arrived = || std::fs::metadata(&part).is_ok_and(|m| m.len() >= 100);

        mgr.start(app.handle().clone(), dl_request(&server, DL, "new.mkv")).unwrap();
        wait_until("the first half", &arrived).await;
        let listed = list(&mgr);
        assert_eq!(listed.len(), 2);
        let (new, old): (Vec<&Value>, Vec<&Value>) = listed.iter().partition(|m| m["replacing"] == true);
        assert_eq!((new[0]["status"].as_str(), old[0]["status"].as_str()), (Some("downloading"), Some("complete")));
        // Cancelled: the good copy is as it was.
        mgr.cancel(ID);
        assert_eq!(nth_end(&events, 1).await["state"], json!("canceled"));
        assert!(!part.parent().unwrap().exists());
        assert_eq!(record(ID)["status"], json!("complete"));
        assert_eq!(std::fs::read(home.join("old.mkv")).unwrap(), b"good");
        // `discard` has nothing unfinished to throw away.
        mgr.discard(ID).unwrap();
        assert!(home.join("old.mkv").exists());

        // Arrived whole: it takes the other's place, and its position.
        mgr.start(app.handle().clone(), dl_request(&server, DL, "new.mkv")).unwrap();
        wait_until("the first half", &arrived).await;
        gate.open();
        assert_eq!(nth_end(&events, 2).await["state"], json!("complete"));
        subtitles_done(ID).await;
        assert!(home.join("new.mkv").exists() && !home.join("old.mkv").exists());
        assert_eq!(record(ID)["position_ticks"], json!(7));
        assert_eq!(list(&mgr).len(), 1);
    }

    #[tokio::test]
    async fn a_running_download_that_is_deleted_leaves_no_failed_row_behind() {
        let _s = sandbox();
        let gate = Gate::new();
        let g = gate.clone();
        let server = dl_server(move |_| {
            Resp::body(200, Body::Gated { first: film(100), rest: film(100), gate: g.clone(), sized: true })
        });
        sign_in(&server.url);
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        let mgr = app.state::<DlManager>();
        mgr.start(app.handle().clone(), dl_request(&server, DL, "f.mkv")).unwrap();
        wait_until("the first half", || part_len("f.mkv") >= 100).await;
        mgr.delete(ID).unwrap();
        gate.open();
        assert_eq!(nth_end(&events, 1).await["state"], json!("canceled"));
        assert!(list(&mgr).is_empty());
        assert!(!item_dir(ID).unwrap().exists());
    }

    /// Regression: 251c55d (the running entry has to be gone by the time the
    /// terminal event goes out: the frontend queue retries on that event, and
    /// the retry was refused as "already in progress").
    #[tokio::test]
    async fn a_retry_started_from_the_failure_event_is_not_refused() {
        let _s = sandbox();
        let server = dl_server(|_| Resp::status(404));
        sign_in(&server.url);
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        let handle = app.handle().clone();
        let seen: Arc<Mutex<Vec<(bool, Result<(), String>)>>> = Arc::default();
        let sink = seen.clone();
        app.listen_any("download-progress", move |e| {
            let v: Value = serde_json::from_str(e.payload()).unwrap_or(Value::Null);
            if v["state"] != "error" || !sink.lock().unwrap().is_empty() {
                return;
            }
            let mgr = handle.state::<DlManager>();
            let active = mgr.is_active(ID);
            let retried = restart(handle.clone(), &mgr, ID, true);
            sink.lock().unwrap().push((active, retried));
        });
        app.state::<DlManager>().start(app.handle().clone(), dl_request(&server, DL, "f.mp4")).unwrap();
        let first = nth_end(&events, 1).await;
        assert_eq!(first["message"], json!("server returned 404 Not Found"));
        assert_eq!(first["retry_in"], Value::Null);
        nth_end(&events, 2).await;
        let seen = seen.lock().unwrap();
        assert_eq!(seen.len(), 1);
        assert!(!seen[0].0, "still marked running when the event went out");
        assert_eq!(seen[0].1, Ok(()));
        assert_eq!(server.requests_to(DL).len(), 2);
        let m = record(ID);
        assert_eq!(m["status"], json!("error"));
        assert_eq!(m["error"], json!("server returned 404 Not Found"));
    }

    #[tokio::test]
    async fn a_server_error_is_retried_with_a_growing_wait_and_a_manual_retry_starts_over() {
        let _s = sandbox();
        let server = dl_server(|_| Resp::status(503));
        sign_in(&server.url);
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        let mgr = app.state::<DlManager>();
        mgr.start(app.handle().clone(), dl_request(&server, DL, "f.mp4")).unwrap();
        let e = nth_end(&events, 1).await;
        assert_eq!(e["state"], json!("error"));
        assert_eq!(e["message"], json!("server returned 503 Service Unavailable — trying again"));
        assert_eq!(e["retry_in"], json!(5));
        assert_eq!(record(ID)["auto_retries"], json!(1));
        // The queue's own retry carries on counting.
        restart(app.handle().clone(), &mgr, ID, false).unwrap();
        assert_eq!(nth_end(&events, 2).await["retry_in"], json!(15));
        assert_eq!(record(ID)["auto_retries"], json!(2));
        // Retry pressed by someone: from the top.
        restart(app.handle().clone(), &mgr, ID, true).unwrap();
        assert_eq!(nth_end(&events, 3).await["retry_in"], json!(5));
        assert_eq!(record(ID)["auto_retries"], json!(1));
    }

    #[tokio::test]
    async fn a_connection_that_drops_mid_file_is_retried_and_keeps_its_part() {
        let _s = sandbox();
        let server = dl_server(|_| Resp::body(200, Body::Short { declared: 5000, sent: film(700) }));
        sign_in(&server.url);
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        app.state::<DlManager>().start(app.handle().clone(), dl_request(&server, DL, "f.mp4")).unwrap();
        let e = nth_end(&events, 1).await;
        let msg = e["message"].as_str().unwrap();
        assert!(msg.starts_with("stream error") && msg.ends_with(" — trying again"), "{msg}");
        assert_eq!(e["retry_in"], json!(5));
        let dir = item_dir(ID).unwrap();
        assert!(dir.join("f.mp4.part").exists(), "the part is kept to resume from");
        assert!(!dir.join("f.mp4").exists());
    }

    #[tokio::test]
    async fn a_transcode_cut_off_without_its_terminator_is_retried() {
        let _s = sandbox();
        let server = dl_server(|_| Resp::body(200, Body::Cut(film(300))));
        sign_in(&server.url);
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        app.state::<DlManager>().start(app.handle().clone(), dl_request(&server, TRANSCODE, "t.mkv")).unwrap();
        let e = nth_end(&events, 1).await;
        assert!(e["message"].as_str().unwrap().starts_with("stream error"), "{e}");
        assert_eq!(e["retry_in"], json!(5));
    }

    #[tokio::test]
    async fn an_unreachable_server_is_retried() {
        let _s = sandbox();
        let dead = FakeServer::dead_url();
        sign_in(&dead);
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        let mut req = dl_request(&FakeServer::bare(), DL, "f.mp4");
        req.url = format!("{dead}{DL}");
        app.state::<DlManager>().start(app.handle().clone(), req).unwrap();
        let e = nth_end(&events, 1).await;
        assert!(e["message"].as_str().unwrap().starts_with("request failed"), "{e}");
        assert_eq!(e["retry_in"], json!(5));
    }

    /// Regression: f1e01de (a stored download can outlive its sign-in, and
    /// today's token went to the address in the old record).
    #[tokio::test]
    async fn a_download_from_another_server_is_refused_and_gets_no_token() {
        let _s = sandbox();
        let ours = dl_server(|_| Resp::status(404));
        let theirs = FakeServer::jellyfin(|_| Resp::bytes(200, "video/mp4", film(10)));
        sign_in(&ours.url);
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        let mut req = dl_request(&theirs, DL, "f.mp4");
        req.image_url = Some(format!("{}/img", theirs.url));
        app.state::<DlManager>().start(app.handle().clone(), req).unwrap();
        let e = nth_end(&events, 1).await;
        assert_eq!(
            e["message"],
            json!("This download is from a different server. Delete it, or sign in to that server to finish it.")
        );
        assert_eq!(e["retry_in"], Value::Null);
        assert!(theirs.requests().is_empty(), "the other server was contacted");
    }

    #[tokio::test]
    async fn without_a_token_the_request_goes_out_with_no_credentials() {
        let _s = sandbox();
        let server = dl_server(|_| Resp::bytes(200, "video/mp4", film(10)));
        config::merge(json!({ "server": server.url })).unwrap();
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        app.state::<DlManager>().start(app.handle().clone(), dl_request(&server, DL, "f.mp4")).unwrap();
        assert_eq!(nth_end(&events, 1).await["state"], json!("complete"));
        assert!(server.requests_to(DL)[0].header("authorization").is_none());
        // The subtitle step stops at "not signed in", before any file is written.
        wait_until("the subtitle step to give up", || {
            crate::test_support::debug_log().contains(&format!("download {ID} -> complete"))
        })
        .await;
    }

    /// The integrity check from 251c55d: a transcode is chunked with no length,
    /// and an encoder that dies part way ends the response as tidily as one
    /// that finished, so the copy is held to the item's runtime.
    #[tokio::test]
    async fn a_short_transcode_is_fetched_once_more_then_left_in_failed() {
        let _s = sandbox();
        let (h, t) = mkv(None, &[0, 600_000, 1_200_000]);
        let body = [h, t].concat();
        let server = dl_server(move |_| Resp::body(200, Body::Chunked(vec![body.clone()])));
        sign_in(&server.url);
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        let mgr = app.state::<DlManager>();
        let mut req = dl_request(&server, &format!("{TRANSCODE}?static=false"), "t.mkv");
        req.meta = json!({ "run_time_ticks": 26_400_000_000u64 });
        mgr.start(app.handle().clone(), req).unwrap();
        let e = nth_end(&events, 1).await;
        assert_eq!(e["message"], json!("The first copy arrived incomplete — fetching it again"));
        assert_eq!(e["retry_in"], json!(2));
        let dir = item_dir(ID).unwrap();
        assert!(!dir.join("t.mkv").exists() && !dir.join("t.mkv.part").exists(), "the short copy is not kept");
        assert_eq!(record(ID)["verify_failures"], json!(1));
        assert!(crate::test_support::debug_log().contains("incomplete: 1200s of 2640s"));

        restart(app.handle().clone(), &mgr, ID, false).unwrap();
        let e = nth_end(&events, 2).await;
        assert_eq!(e["message"], json!("The file arrived incomplete twice"));
        assert_eq!(e["retry_in"], Value::Null);
        assert_eq!(record(ID)["status"], json!("error"));

        restart(app.handle().clone(), &mgr, ID, true).unwrap();
        assert_eq!(nth_end(&events, 3).await["retry_in"], json!(2));
    }

    #[tokio::test]
    async fn a_whole_transcode_is_kept_and_its_counters_cleared() {
        let _s = sandbox();
        let (h, t) = mkv(None, &[0, 2_600_000]);
        let body = [h, t].concat();
        let len = body.len();
        let server = dl_server(move |_| Resp::body(200, Body::Chunked(vec![body.clone()])));
        sign_in(&server.url);
        let dir = write_record(
            ID,
            json!({
                "item_id": ID, "file": "t.mkv", "status": "error", "error": "old",
                "auto_retries": 3, "verify_failures": 1, "run_time_ticks": 26_400_000_000u64,
                "request": { "url": format!("{}{TRANSCODE}", server.url) },
            }),
        );
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        restart(app.handle().clone(), &app.state::<DlManager>(), ID, false).unwrap();
        assert_eq!(nth_end(&events, 1).await["state"], json!("complete"));
        subtitles_done(ID).await;
        assert_eq!(std::fs::metadata(dir.join("t.mkv")).unwrap().len(), len as u64);
        let m = record(ID);
        assert_eq!(m["status"], json!("complete"));
        for gone in ["error", "auto_retries", "verify_failures"] {
            assert!(m.get(gone).is_none(), "{gone} kept");
        }
    }

    #[tokio::test]
    async fn starting_again_while_running_is_refused_and_the_list_shows_it_running() {
        let _s = sandbox();
        let gate = Gate::new();
        let g = gate.clone();
        let server = dl_server(move |_| {
            Resp::body(200, Body::Gated { first: film(100), rest: film(100), gate: g.clone(), sized: true })
        });
        sign_in(&server.url);
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        let mgr = app.state::<DlManager>();
        mgr.start(app.handle().clone(), dl_request(&server, DL, "f.mp4")).unwrap();
        assert_eq!(
            mgr.start(app.handle().clone(), dl_request(&server, DL, "f.mp4")),
            Err("download already in progress for this item".to_string())
        );
        assert_eq!(restart(app.handle().clone(), &mgr, ID, true), Err("download already in progress for this item".to_string()));
        assert_eq!(mgr.active_count(), 1);
        let listed = list(&mgr);
        assert_eq!(listed[0]["status"], json!("downloading"), "a running download isn't stale");
        // Keep-awake is on by default; the inhibitor can't be had here, and says so.
        assert!(crate::test_support::debug_log().contains("downloads: suspend inhibit failed"));
        wait_until("the first piece", || part_len("f.mp4") >= 100).await;
        mgr.cancel(ID);
        gate.open();
        assert_eq!(nth_end(&events, 1).await["state"], json!("canceled"));
        assert_eq!(server.requests_to(DL).len(), 1);
    }

    #[tokio::test]
    async fn with_keep_awake_off_no_inhibitor_is_asked_for() {
        let _s = sandbox();
        let gate = Gate::new();
        let g = gate.clone();
        let server = dl_server(move |_| {
            Resp::body(200, Body::Gated { first: film(100), rest: film(100), gate: g.clone(), sized: true })
        });
        sign_in(&server.url);
        config::merge(json!({ "downloads_keep_awake": false })).unwrap();
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        let mgr = app.state::<DlManager>();
        mgr.start(app.handle().clone(), dl_request(&server, DL, "f.mp4")).unwrap();
        assert!(!crate::test_support::debug_log().contains("suspend inhibit"));
        // Flipping the setting mid-download only needs a sync.
        config::merge(json!({ "downloads_keep_awake": true })).unwrap();
        mgr.sync_keep_awake();
        assert!(crate::test_support::debug_log().contains("downloads: suspend inhibit failed"));
        wait_until("the first piece", || part_len("f.mp4") >= 100).await;
        mgr.cancel(ID);
        gate.open();
        nth_end(&events, 1).await;
    }

    #[tokio::test]
    async fn start_refuses_bad_ids_and_reserved_file_names_and_creates_nothing() {
        let _s = sandbox();
        let server = FakeServer::bare();
        sign_in(&server.url);
        let app = mock_app();
        let mgr = app.state::<DlManager>();
        let mut req = dl_request(&server, DL, "f.mp4");
        req.item_id = "../escape".into();
        assert!(mgr.start(app.handle().clone(), req).unwrap_err().starts_with("not a valid item id"));
        for name in ["meta.json", "poster.jpg", "..", "a/b.mkv", ""] {
            let e = mgr.start(app.handle().clone(), dl_request(&server, DL, name)).unwrap_err();
            assert!(e.starts_with("not a valid file name"), "{name}: {e}");
        }
        assert!(!config::downloads_dir().join("escape").exists());
        assert!(!item_dir(ID).unwrap().exists());
        assert_eq!(mgr.active_count(), 0);
        assert!(server.requests().is_empty());
    }

    #[tokio::test]
    async fn a_retried_download_starts_from_a_clean_record() {
        let _s = sandbox();
        let ours = FakeServer::bare();
        let elsewhere = FakeServer::bare();
        sign_in(&ours.url);
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        let mgr = app.state::<DlManager>();
        let mut req = dl_request(&elsewhere, DL, "f.mp4");
        req.meta = json!({ "error": "stale from last time", "name": "N", "status": "error" });
        mgr.start(app.handle().clone(), req).unwrap();
        let m = record(ID);
        assert!(m.get("error").is_none());
        assert_eq!(m["status"], json!("downloading"));
        assert_eq!(m["name"], json!("N"));
        nth_end(&events, 1).await;

        // Metadata that isn't an object is replaced, not indexed into.
        let mut req = dl_request(&elsewhere, DL, "g.mp4");
        req.meta = json!("not an object");
        mgr.start(app.handle().clone(), req).unwrap();
        let m = record(ID);
        assert_eq!(m["file"], json!("g.mp4"));
        assert_eq!(m["item_id"], json!(ID));
        nth_end(&events, 2).await;
    }

    #[tokio::test]
    async fn posters_already_on_disk_are_not_fetched_again_and_a_missing_one_is_no_failure() {
        let _s = sandbox();
        let server = dl_server(|req| match req.path() {
            DL => Resp::bytes(200, "video/mp4", film(10)),
            "/img/season" => Resp::bytes(200, "image/jpeg", b"S".to_vec()),
            _ => Resp::status(404),
        });
        sign_in(&server.url);
        let dir = item_dir(ID).unwrap();
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("poster.jpg"), b"kept").unwrap();
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        let mut req = dl_request(&server, DL, "f.mp4");
        req.image_url = Some(format!("{}/img/primary", server.url));
        req.series_image_url = Some(format!("{}/img/series", server.url));
        req.season_image_url = Some(format!("{}/img/season", server.url));
        app.state::<DlManager>().start(app.handle().clone(), req).unwrap();
        assert_eq!(nth_end(&events, 1).await["state"], json!("complete"));
        subtitles_done(ID).await;
        assert!(server.requests_to("/img/primary").is_empty());
        assert_eq!(std::fs::read(dir.join("poster.jpg")).unwrap(), b"kept");
        assert!(!dir.join("series_poster.jpg").exists());
        assert_eq!(std::fs::read(dir.join("season_poster.jpg")).unwrap(), b"S");
    }

    #[test]
    fn restart_needs_a_record_it_can_rebuild_the_request_from() {
        let _s = sandbox();
        let app = mock_app();
        let mgr = app.state::<DlManager>();
        let go = |id: &str| restart(app.handle().clone(), &mgr, id, false).unwrap_err();
        assert!(go("..").starts_with("not a valid item id"));
        assert_eq!(go("none"), "no download metadata for this item");
        write_record("old", json!({ "file": "f.mp4" }));
        assert_eq!(go("old"), "download predates resume support; delete and re-download");
        write_record("nourl", json!({ "file": "f.mp4", "request": {} }));
        assert_eq!(go("nourl"), "stored request has no url");
        write_record("nofile", json!({ "request": { "url": "http://s/Items/1/Download" } }));
        assert_eq!(go("nofile"), "stored meta has no file name");
        assert_eq!(mgr.active_count(), 0);
    }

    /// Downloads queued by an older build stored the token in the URL.
    #[tokio::test]
    async fn restarting_an_old_record_drops_the_api_key_it_stored() {
        let _s = sandbox();
        let server = dl_server(|_| Resp::bytes(200, "video/mp4", film(10)));
        sign_in(&server.url);
        let dir = write_record(
            ID,
            json!({ "item_id": ID, "file": "f.mp4", "status": "error",
                    "request": { "url": format!("{}{DL}?api_key=OLDTOKEN", server.url), "estimated_bytes": 10 } }),
        );
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        restart(app.handle().clone(), &app.state::<DlManager>(), ID, true).unwrap();
        assert_eq!(nth_end(&events, 1).await["state"], json!("complete"));
        subtitles_done(ID).await;
        let sent = &server.requests_to(DL)[0];
        assert_eq!(sent.query(), "");
        assert_eq!(token_in(sent).as_deref(), Some(TEST_TOKEN));
        assert!(!std::fs::read_to_string(dir.join("meta.json")).unwrap().contains("OLDTOKEN"));
    }

    /// The subtitles step is wired to the kind of download: an original file
    /// keeps its embedded tracks, so only the server's external ones are fetched.
    #[tokio::test]
    async fn a_finished_download_fetches_the_subtitles_its_kind_lacks() {
        let _s = sandbox();
        let server = FakeServer::jellyfin(|req| match req.path() {
            DL | TRANSCODE => Resp::bytes(200, "video/x-matroska", film(10)),
            "/Items/0123abcd" => Resp::json(200, json!({ "MediaSources": [{ "Id": "src", "MediaStreams": [
                { "Type": "Subtitle", "Index": 2, "Codec": "subrip", "Language": "eng", "IsTextSubtitleStream": true, "IsExternal": false },
                { "Type": "Subtitle", "Index": 3, "Codec": "subrip", "Language": "fre", "IsTextSubtitleStream": true, "IsExternal": true },
            ] }] })),
            p if p.contains("/Subtitles/") => Resp::bytes(200, "text/plain", b"1\n00:00:00,000 --> 00:00:01,000\nx\n".to_vec()),
            _ => Resp::status(404),
        });
        sign_in(&server.url);
        let app = mock_app();
        let events = capture_events(app.handle(), "download-progress");
        let mgr = app.state::<DlManager>();
        mgr.start(app.handle().clone(), dl_request(&server, DL, "f.mkv")).unwrap();
        nth_end(&events, 1).await;
        subtitles_done(ID).await;
        let asked: Vec<String> = server.requests().iter().filter(|r| r.path().contains("/Subtitles/")).map(|r| r.path().to_string()).collect();
        assert_eq!(asked, ["/Videos/0123abcd/src/Subtitles/3/0/Stream.srt"]);

        delete(ID).unwrap();
        server.forget_requests();
        mgr.start(app.handle().clone(), dl_request(&server, TRANSCODE, "t.mkv")).unwrap();
        nth_end(&events, 2).await;
        subtitles_done(ID).await;
        let mut asked: Vec<String> = server.requests().iter().filter(|r| r.path().contains("/Subtitles/")).map(|r| r.path().to_string()).collect();
        asked.sort();
        assert_eq!(asked, ["/Videos/0123abcd/src/Subtitles/2/0/Stream.srt", "/Videos/0123abcd/src/Subtitles/3/0/Stream.srt"]);
        assert_eq!(list(&mgr)[0]["subtitles"].as_array().unwrap().len(), 2);
    }
}

/// Real downloads from the live QA Jellyfin (see `test_support::qa`), into the
/// sandbox, deleted afterwards. Skip, saying why, when the server isn't there.
#[cfg(test)]
mod qa_tests {
    use super::*;
    use crate::test_support::{capture_events, mock_app, qa_find_item, with_qa_session, Events};

    /// A twenty-second film, small enough to fetch whole on every run.
    const SHORT_FILM: &str = "FX Rated G";

    async fn finish(events: &Events, id: &str) -> Value {
        let started = std::time::Instant::now();
        loop {
            let last = events.last();
            if ["complete", "error", "canceled", "paused"].contains(&last["state"].as_str().unwrap_or("")) {
                if last["state"] == "complete" {
                    // Let the subtitle step finish before the sandbox goes.
                    let index = item_dir(id).unwrap().join("subtitles.json");
                    while !index.exists() && started.elapsed().as_secs() < 120 {
                        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
                    }
                }
                return last;
            }
            assert!(started.elapsed().as_secs() < 180, "the QA download did not finish");
            tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        }
    }

    fn request_for(item: &Value, url: String, file: &str) -> DownloadRequest {
        DownloadRequest {
            item_id: item["Id"].as_str().unwrap().into(),
            url,
            file_name: file.into(),
            image_url: None,
            series_image_url: None,
            season_image_url: None,
            estimated_bytes: None,
            meta: json!({ "name": item["Name"], "run_time_ticks": item["RunTimeTicks"] }),
        }
    }

    #[tokio::test]
    async fn the_original_file_of_a_short_film_downloads_whole() {
        with_qa_session(|qa, _who| async move {
            let item = qa_find_item("Movie", SHORT_FILM, "MediaSources").await.expect("the short QA film");
            let id = item["Id"].as_str().unwrap().to_string();
            let size = item["MediaSources"][0]["Size"].as_u64().expect("source size");
            let app = mock_app();
            let events = capture_events(app.handle(), "download-progress");
            let mgr = app.state::<DlManager>();
            let req = request_for(&item, format!("{}/Items/{id}/Download", qa.server), "short.mp4");
            mgr.start(app.handle().clone(), req).unwrap();
            let end = finish(&events, &id).await;
            assert_eq!(end["state"], json!("complete"), "{end}");
            let file = item_dir(&id).unwrap().join("short.mp4");
            assert_eq!(std::fs::metadata(&file).unwrap().len(), size);
            let listed = list(&mgr);
            assert_eq!(listed[0]["status"], json!("complete"));
            assert_eq!(listed[0]["size_bytes"], json!(size));
            delete(&id).unwrap();
            assert!(!item_dir(&id).unwrap().exists());
        })
        .await;
    }

    #[tokio::test]
    async fn a_transcode_of_a_short_film_downloads_and_reads_as_matroska() {
        with_qa_session(|qa, _who| async move {
            let item = qa_find_item("Movie", SHORT_FILM, "MediaSources").await.expect("the short QA film");
            let id = item["Id"].as_str().unwrap().to_string();
            let runtime = item["RunTimeTicks"].as_u64().unwrap() as f64 / 1e7;
            let device = config::device_id();
            // As `buildDownload` in src/api.ts asks for it.
            let url = format!(
                "{}/Videos/{id}/stream.mkv?static=false&VideoCodec=h264&AudioCodec=aac&VideoBitrate=1500000&AudioBitrate=128000&MaxWidth=640&deviceId={device}&Context=Static",
                qa.server
            );
            let app = mock_app();
            let events = capture_events(app.handle(), "download-progress");
            let mut req = request_for(&item, url, "short (640w).mkv");
            req.estimated_bytes = Some(4_000_000);
            app.state::<DlManager>().start(app.handle().clone(), req).unwrap();
            let end = finish(&events, &id).await;
            assert_eq!(end["state"], json!("complete"), "{end}");
            let file = item_dir(&id).unwrap().join("short (640w).mkv");
            let reached = mkv_duration_secs(&file).expect("a Matroska file with clusters");
            assert!(reached > runtime - 10.0 && reached <= runtime + 1.0, "{reached} of {runtime}");
            delete(&id).unwrap();
        })
        .await;
    }
}

#[cfg(test)]
mod real_files {
    /// Read the duration of real downloads, each "path<TAB>runtime-seconds" on
    /// a line of the file named by AQUARIUM_MKV_CHECK. Opt-in:
    ///   AQUARIUM_MKV_CHECK=list.tsv cargo test --lib real_files -- --ignored --nocapture
    #[test]
    #[ignore]
    fn durations_match_runtime() {
        let list = std::env::var("AQUARIUM_MKV_CHECK").expect("AQUARIUM_MKV_CHECK");
        for line in std::fs::read_to_string(list).unwrap().lines() {
            let (path, rt) = line.split_once('\t').unwrap();
            let rt: f64 = rt.parse().unwrap();
            let got = super::mkv_duration_secs(std::path::Path::new(path));
            println!("{got:?} of {rt} — {path}");
            let got = got.expect("no duration read");
            assert!(!super::is_short(got, rt), "whole file judged short: {path}");
        }
    }
}
