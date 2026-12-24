use crate::{config, jellyfin};
use serde_json::{json, Value};
use std::path::PathBuf;
use std::sync::Mutex;

/// Held while the queue file is read, changed and written back. Never across
/// an await: a sync sends without it and takes it again at the end.
static QUEUE: Mutex<()> = Mutex::new(());

/// How much newer the server's date has to be before its word is taken over
/// ours: the two clocks are never quite the same. The Apple app's allowance.
const CLOCK_SLACK: u64 = 5;

fn queue_path() -> PathBuf {
    config::data_dir().join("progress-queue.json")
}

fn read_queue() -> Vec<Value> {
    std::fs::read_to_string(queue_path())
        .ok()
        .and_then(|s| serde_json::from_str::<Vec<Value>>(&s).ok())
        .unwrap_or_default()
}

fn write_queue(q: &[Value]) {
    let _ = std::fs::create_dir_all(config::data_dir());
    if let Ok(s) = serde_json::to_string_pretty(q) {
        let _ = config::write_atomic(&queue_path(), s.as_bytes());
    }
}

/// Who is signed in, as the `owner` a queue entry carries.
pub fn current_owner() -> Option<String> {
    let cfg = config::load();
    owner_of(cfg.get("server")?.as_str(), cfg.get("user_id")?.as_str())
}

/// The `owner` for a server and a user, when both are known.
pub fn owner_of(server: Option<&str>, user: Option<&str>) -> Option<String> {
    let server = server?.trim_end_matches('/');
    let user = user?;
    if server.is_empty() || user.is_empty() {
        return None;
    }
    Some(format!("{server}|{user}"))
}

/// Whether an entry can go to the server under this owner. The server files it
/// under whoever's token it arrives with, so another account's entry waits for
/// that account. Entries from before owners were recorded have none, and go.
fn is_owned(entry: &Value, owner: &str) -> bool {
    match entry.get("owner").and_then(|v| v.as_str()) {
        Some(o) => o == owner,
        None => true,
    }
}

/// Record playback progress of a downloaded item locally. Upserts the sync
/// queue entry and mirrors position into the download's meta.json so the
/// Downloads UI can offer resume. Played signed out, it stays local: nobody's
/// history is the right place for it.
pub fn store_local(item_id: &str, position_ticks: u64, played: bool) {
    store(current_owner(), item_id, position_ticks, played, false);
}

/// The same for something that played under `server` and `user`, which may
/// not be who is signed in by the time its last position arrives: a switch of
/// account stops the player after the switch. Played with neither known, it
/// goes to whoever is signed in.
pub fn store_local_for(server: Option<&str>, user: Option<&str>, item_id: &str, position_ticks: u64, played: bool) {
    let owner = owner_of(server, user).or_else(current_owner);
    store(owner, item_id, position_ticks, played, false);
}

/// Mark watched or unwatched, from a menu. Unwatched has to be said to the
/// server outright: a report of position 0 leaves its watched mark standing,
/// and the next refresh brought it back here.
pub fn mark_local(item_id: &str, position_ticks: u64, played: bool) {
    store(current_owner(), item_id, position_ticks, played, !played && position_ticks == 0);
}

fn store(owner: Option<String>, item_id: &str, position_ticks: u64, played: bool, unplayed: bool) {
    // The id becomes a path under the downloads folder below and a server
    // path at sync time, so it gets the same check a download's folder does.
    let dir = match crate::downloads::item_dir(item_id) {
        Ok(dir) => dir,
        Err(e) => {
            crate::debug_log_line(&format!("progress: not stored: {e}"));
            return;
        }
    };
    if let Some(owner) = &owner {
        let _held = QUEUE.lock().unwrap();
        let mut q = read_queue();
        let now = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_secs())
            .unwrap_or(0);
        let mut entry = json!({
            "item_id": item_id,
            "owner": owner,
            "position_ticks": if played { 0 } else { position_ticks },
            "played": played,
            "updated_at": now,
        });
        if let Some(e) = q.iter_mut().find(|e| {
            e.get("item_id").and_then(|v| v.as_str()) == Some(item_id) && is_owned(e, owner)
        }) {
            // Marked unwatched and then started again, both unsent: the
            // server still has to hear the first.
            if unplayed || (!played && e["unplayed"] == true) {
                entry["unplayed"] = json!(true);
            }
            *e = entry;
        } else {
            if unplayed {
                entry["unplayed"] = json!(true);
            }
            q.push(entry);
        }
        write_queue(&q);
    }

    // Mirror into download metadata for the Downloads view, which shows the
    // account signed in: another's last position stays in the queue.
    let now = current_owner();
    if owner.is_some() && now.is_some() && owner != now {
        return;
    }
    crate::downloads::edit_meta(&dir, |meta| {
        meta["position_ticks"] = json!(if played { 0 } else { position_ticks });
        meta["played"] = json!(played);
        if let Some(o) = &owner {
            meta["watch_owner"] = json!(o);
        }
    });
}

/// The queue entries that belong to whoever is signed in.
pub fn owned_entries() -> Vec<Value> {
    let Some(owner) = current_owner() else {
        return Vec::new();
    };
    read_queue().into_iter().filter(|e| is_owned(e, &owner)).collect()
}

pub fn pending_count() -> usize {
    owned_entries().len()
}

/// Item ids with offline progress not yet pushed to the server. The Downloads
/// view skips these when refreshing local watch state *from* the server, so an
/// unsynced local watch isn't clobbered by stale server data.
pub fn pending_item_ids() -> Vec<String> {
    owned_entries()
        .iter()
        .filter_map(|e| e.get("item_id").and_then(|v| v.as_str()).map(String::from))
        .collect()
}

/// Push queued offline progress to the server. Resume positions are reported
/// via a playback-stopped report (which Jellyfin uses to set the resume
/// point); fully-watched items are marked played. An item played somewhere
/// else since is left as the server has it.
pub async fn sync(server: &str, token: &str, device_id: &str, user_id: &str) -> Value {
    let mut settled: Vec<Value> = Vec::new();
    let mut synced = 0usize;
    let mut failed = 0usize;
    // The token is whoever's is signed in. A caller still holding the last
    // account's details has nothing to send with it.
    let owner = match current_owner() {
        Some(o) if owner_of(Some(server), Some(user_id)).as_ref() == Some(&o) => o,
        _ => return json!({ "synced": 0, "failed": 0 }),
    };

    for entry in read_queue() {
        if !is_owned(&entry, &owner) {
            continue;
        }
        let item_id = entry
            .get("item_id")
            .and_then(|v| v.as_str())
            .unwrap_or_default()
            .to_string();
        let played = entry.get("played").and_then(|v| v.as_bool()).unwrap_or(false);
        let ticks = entry
            .get("position_ticks")
            .and_then(|v| v.as_u64())
            .unwrap_or(0);
        if item_id.is_empty() {
            settled.push(entry);
            continue;
        }

        let path = format!("/Items/{item_id}?userId={user_id}");
        let Ok((_, item)) = jellyfin::get_json(server, token, device_id, &path).await else {
            // No answer: nothing sent now would arrive either.
            failed += 1;
            continue;
        };
        let last_played = item["UserData"]["LastPlayedDate"].as_str();
        if server_is_newer(entry["updated_at"].as_u64(), last_played) {
            settled.push(entry);
            continue;
        }

        // A position after an unwatched mark goes once the mark has landed.
        let unplayed = entry["unplayed"] == true;
        let ok = if played {
            mark_played(server, token, device_id, user_id, &item_id).await
        } else if unplayed && !mark_unplayed(server, token, device_id, user_id, &item_id).await {
            false
        } else if unplayed && ticks == 0 {
            true
        } else {
            let body = json!({
                "ItemId": item_id,
                "PositionTicks": ticks,
                "PlaySessionId": format!("aquarium-offline-{}", item_id),
            });
            matches!(
                jellyfin::post(server, token, device_id, "/Sessions/Playing/Stopped", &body).await,
                Ok(s) if s.is_success()
            )
        };

        if ok {
            synced += 1;
            settled.push(entry);
        } else {
            failed += 1;
        }
    }

    // Against the queue as it is now, not as it was read above: what was
    // noted while these were on their way stays, and goes next time.
    if !settled.is_empty() {
        let _held = QUEUE.lock().unwrap();
        let mut q = read_queue();
        q.retain(|e| !settled.contains(e));
        write_queue(&q);
    }
    json!({ "synced": synced, "failed": failed })
}

/// Whether the server's record of an item is newer than an entry noted at
/// `noted`. With either date missing or unreadable the entry goes.
fn server_is_newer(noted: Option<u64>, last_played: Option<&str>) -> bool {
    match (noted, last_played.and_then(utc_seconds)) {
        (Some(noted), Some(theirs)) => theirs > noted + CLOCK_SLACK,
        _ => false,
    }
}

/// Seconds since the epoch of a date as Jellyfin writes it,
/// `2026-12-21T10:11:12.1234567Z`. None for anything else.
fn utc_seconds(date: &str) -> Option<u64> {
    let (day, time) = date.strip_suffix('Z')?.split_once('T')?;
    let mut d = day.split('-').map(|p| p.parse::<i64>().ok());
    let (year, month, day) = (d.next()??, d.next()??, d.next()??);
    let whole = time.split('.').next()?;
    let mut t = whole.split(':').map(|p| p.parse::<i64>().ok());
    let (h, m, s) = (t.next()??, t.next()??, t.next()??);
    if !(1..=12).contains(&month) || !(1..=31).contains(&day) || year < 1970 {
        return None;
    }
    // Days since 1970, counting years from March so a leap day comes last.
    let y = if month <= 2 { year - 1 } else { year };
    let from_march = (month + 9) % 12;
    let days = y * 365 + y / 4 - y / 100 + y / 400 + (from_march * 306 + 5) / 10 + day - 1 - 719_468;
    u64::try_from(days * 86_400 + h * 3600 + m * 60 + s).ok()
}

async fn mark_unplayed(server: &str, token: &str, device_id: &str, user_id: &str, item_id: &str) -> bool {
    let path = format!("/UserPlayedItems/{item_id}?userId={user_id}");
    matches!(jellyfin::delete(server, token, device_id, &path).await, Ok(s) if s.is_success())
}

async fn mark_played(
    server: &str,
    token: &str,
    device_id: &str,
    user_id: &str,
    item_id: &str,
) -> bool {
    // The 10.9+ route, which is also the only one the rest of the app uses;
    // the `/Users/{userId}/PlayedItems/{itemId}` fallback that used to sit
    // behind it served servers no other request here can talk to any more.
    let path = format!("/UserPlayedItems/{}?userId={}", item_id, user_id);
    matches!(
        jellyfin::post(server, token, device_id, &path, &json!({})).await,
        Ok(s) if s.is_success()
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn entries_go_only_to_their_own_account() {
        let parent = json!({ "item_id": "a", "owner": "https://jf|parent" });
        assert!(is_owned(&parent, "https://jf|parent"));
        assert!(!is_owned(&parent, "https://jf|child"));
        assert!(!is_owned(&parent, "https://other|parent"));
    }

    #[test]
    fn entries_from_before_owners_were_recorded_still_go() {
        assert!(is_owned(&json!({ "item_id": "a" }), "https://jf|parent"));
    }

    use crate::test_support::{debug_log, sandbox, sign_in, FakeServer, Resp, TEST_TOKEN, TEST_USER};

    fn queue_on_disk() -> Value {
        std::fs::read_to_string(queue_path())
            .ok()
            .and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or(Value::Null)
    }

    fn sign_in_as(server: &str, user: &str) {
        config::merge(json!({ "server": server, "user_id": user })).unwrap();
    }

    fn download_with_meta(item: &str, meta: &str) -> PathBuf {
        let dir = config::downloads_dir().join(item);
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("meta.json"), meta).unwrap();
        dir
    }

    fn meta(dir: &std::path::Path) -> Value {
        serde_json::from_str(&std::fs::read_to_string(dir.join("meta.json")).unwrap()).unwrap()
    }

    #[test]
    fn the_owner_is_server_and_user() {
        let _s = sandbox();
        assert_eq!(current_owner(), None);
        sign_in_as("https://jf.example/", "u1");
        assert_eq!(current_owner().as_deref(), Some("https://jf.example|u1"));
        sign_in_as("https://jf.example", "");
        assert_eq!(current_owner(), None);
        config::merge(json!({ "server": "", "user_id": "u1" })).unwrap();
        assert_eq!(current_owner(), None);
    }

    #[test]
    fn progress_is_queued_under_the_signed_in_account_and_mirrored_into_the_download() {
        let _s = sandbox();
        sign_in_as("http://jf", "u1");
        let dir = download_with_meta("item1", r#"{"name":"Ep 1","status":"done"}"#);

        store_local("item1", 12_345, false);
        let q = queue_on_disk();
        assert_eq!(q.as_array().unwrap().len(), 1);
        assert_eq!(q[0]["item_id"], json!("item1"));
        assert_eq!(q[0]["owner"], json!("http://jf|u1"));
        assert_eq!(q[0]["position_ticks"], json!(12_345));
        assert_eq!(q[0]["played"], json!(false));
        assert!(q[0]["updated_at"].as_u64().unwrap() > 0);
        let m = meta(&dir);
        assert_eq!(m["position_ticks"], json!(12_345));
        assert_eq!(m["played"], json!(false));
        assert_eq!(m["name"], json!("Ep 1"), "other details are kept");
        assert_eq!(m["status"], json!("done"));

        // The same item again replaces its entry; played resets the position.
        store_local("item1", 99_999, true);
        let q = queue_on_disk();
        assert_eq!(q.as_array().unwrap().len(), 1);
        assert_eq!(q[0]["played"], json!(true));
        assert_eq!(q[0]["position_ticks"], json!(0));
        assert_eq!(meta(&dir)["position_ticks"], json!(0));
        assert_eq!(meta(&dir)["played"], json!(true));

        assert_eq!(pending_count(), 1);
        assert_eq!(pending_item_ids(), vec!["item1".to_string()]);
    }

    #[test]
    fn played_signed_out_it_stays_local() {
        // Regression: e929365. Signed out there is nobody to file it under.
        let _s = sandbox();
        let dir = download_with_meta("item1", r#"{"name":"Ep 1"}"#);
        store_local("item1", 500, false);
        assert_eq!(queue_on_disk(), Value::Null, "nothing should be queued");
        assert_eq!(meta(&dir)["position_ticks"], json!(500), "the download still remembers it");
        assert_eq!(pending_count(), 0);
        assert!(pending_item_ids().is_empty());
    }

    #[test]
    fn an_item_id_that_is_not_an_id_is_refused() {
        // Regression: 6210523. The id is joined onto the downloads folder.
        let _s = sandbox();
        sign_in_as("http://jf", "u1");
        std::fs::create_dir_all(config::data_dir()).unwrap();
        std::fs::write(config::data_dir().join("meta.json"), r#"{"keep":true}"#).unwrap();
        for bad in ["..", "../..", "a/b", "", "x y"] {
            store_local(bad, 1, false);
        }
        assert_eq!(queue_on_disk(), Value::Null);
        assert_eq!(
            std::fs::read_to_string(config::data_dir().join("meta.json")).unwrap(),
            r#"{"keep":true}"#
        );
        assert!(debug_log().contains("progress: not stored"), "{}", debug_log());
    }

    #[test]
    fn a_download_record_that_is_not_an_object_is_left_alone() {
        // Regression: f1e01de. Indexing into a non-object Value panics.
        let _s = sandbox();
        sign_in_as("http://jf", "u1");
        let dir = download_with_meta("item1", "[1,2]");
        store_local("item1", 7, false);
        assert_eq!(std::fs::read_to_string(dir.join("meta.json")).unwrap(), "[1,2]");
        let bad_json = download_with_meta("item2", "{oops");
        store_local("item2", 7, false);
        assert_eq!(std::fs::read_to_string(bad_json.join("meta.json")).unwrap(), "{oops");
        // No download at all: only the queue.
        store_local("item3", 7, false);
        assert!(!config::downloads_dir().join("item3").exists());
        assert_eq!(pending_count(), 3);
    }

    #[test]
    fn another_accounts_entry_for_the_same_item_is_kept_apart() {
        // Regression: e929365. One account's watch must not overwrite, or be
        // reported as, another's.
        let _s = sandbox();
        sign_in_as("http://jf", "parent");
        store_local("item1", 100, false);
        sign_in_as("http://jf", "child");
        store_local("item1", 200, false);
        let q = queue_on_disk();
        assert_eq!(q.as_array().unwrap().len(), 2);
        assert_eq!(pending_count(), 1);
        sign_in_as("http://jf", "parent");
        assert_eq!(pending_count(), 1);
        let mine: Vec<Value> = read_queue().into_iter().filter(|e| e["owner"] == "http://jf|parent").collect();
        assert_eq!(mine[0]["position_ticks"], json!(100));
    }

    #[test]
    fn entries_without_an_owner_belong_to_whoever_is_signed_in() {
        let _s = sandbox();
        write_queue(&[
            json!({ "item_id": "old", "position_ticks": 5, "played": false }),
            json!({ "item_id": "theirs", "owner": "http://jf|other", "position_ticks": 5, "played": false }),
        ]);
        assert_eq!(pending_count(), 0, "signed out, nothing is pending");
        sign_in_as("http://jf", "u1");
        assert_eq!(pending_item_ids(), vec!["old".to_string()]);
        // Played now, the old entry is replaced by an owned one.
        store_local("old", 9, false);
        let q = read_queue();
        assert_eq!(q.len(), 2);
        assert!(q.iter().any(|e| e["item_id"] == "old" && e["owner"] == "http://jf|u1"));
    }

    #[test]
    fn an_unreadable_queue_reads_as_empty() {
        let _s = sandbox();
        sign_in_as("http://jf", "u1");
        std::fs::create_dir_all(config::data_dir()).unwrap();
        std::fs::write(queue_path(), "not json").unwrap();
        assert_eq!(pending_count(), 0);
        assert!(read_queue().is_empty());
    }

    // ---------- sync ----------

    #[tokio::test]
    async fn sync_reports_positions_and_marks_played_items() {
        let _s = sandbox();
        let server = FakeServer::start(|_| Resp::status(204));
        sign_in(&server.url);
        store_local("partial", 42_000_000, false);
        store_local("done", 1, true);

        let out = sync(&server.url, TEST_TOKEN, "dev-1", TEST_USER).await;
        assert_eq!(out, json!({ "synced": 2, "failed": 0 }));
        assert!(read_queue().is_empty(), "synced entries leave the queue");

        let stopped = server.requests_to("/Sessions/Playing/Stopped");
        assert_eq!(stopped.len(), 1);
        assert_eq!(
            stopped[0].json(),
            json!({ "ItemId": "partial", "PositionTicks": 42_000_000u64, "PlaySessionId": "aquarium-offline-partial" })
        );
        assert_eq!(
            stopped[0].header("authorization"),
            Some(crate::jellyfin::auth_header(TEST_TOKEN, "dev-1").as_str())
        );
        // The 10.9+ route, with the user as a query parameter.
        let played = server.requests_to("/UserPlayedItems/done");
        assert_eq!(played.len(), 1);
        assert_eq!(played[0].method, "POST");
        assert_eq!(played[0].query(), format!("userId={TEST_USER}"));
        assert!(server.requests_to(&format!("/Users/{TEST_USER}/PlayedItems/done")).is_empty());
    }

    #[tokio::test]
    async fn entries_the_server_refuses_stay_queued() {
        let _s = sandbox();
        let server = FakeServer::start(|req| {
            if req.path().contains("bad") || req.json()["ItemId"] == "bad" {
                Resp::status(500)
            } else {
                Resp::status(204)
            }
        });
        sign_in(&server.url);
        store_local("good", 10, false);
        store_local("bad", 10, false);
        store_local("badplayed", 0, true);
        let out = sync(&server.url, TEST_TOKEN, "dev-1", TEST_USER).await;
        assert_eq!(out, json!({ "synced": 1, "failed": 2 }));
        let mut left = pending_item_ids();
        left.sort();
        assert_eq!(left, vec!["bad".to_string(), "badplayed".to_string()]);
    }

    #[tokio::test]
    async fn an_unreachable_server_keeps_everything() {
        let _s = sandbox();
        let dead = FakeServer::dead_url();
        sign_in(&dead);
        store_local("a", 10, false);
        store_local("b", 0, true);
        let out = sync(&dead, TEST_TOKEN, "dev-1", TEST_USER).await;
        assert_eq!(out, json!({ "synced": 0, "failed": 2 }));
        assert_eq!(pending_count(), 2);
    }

    #[tokio::test]
    async fn other_accounts_entries_wait_for_their_account() {
        // Regression: e929365. The server files a report under whoever's
        // token it arrives with.
        let _s = sandbox();
        let server = FakeServer::start(|_| Resp::status(204));
        sign_in(&server.url);
        write_queue(&[
            json!({ "item_id": "theirs", "owner": format!("{}|someone-else", server.url), "position_ticks": 5, "played": false }),
            json!({ "item_id": "legacy", "position_ticks": 6, "played": false }),
            json!({ "item_id": "", "position_ticks": 6, "played": false }),
        ]);
        let out = sync(&server.url, TEST_TOKEN, "dev-1", TEST_USER).await;
        assert_eq!(out, json!({ "synced": 1, "failed": 0 }));
        let left = read_queue();
        assert_eq!(left.len(), 1, "the other account's entry is held; the id-less one is dropped");
        assert_eq!(left[0]["item_id"], json!("theirs"));
        let sent = server.requests_to("/Sessions/Playing/Stopped");
        assert_eq!(sent.len(), 1);
        assert_eq!(sent[0].json()["ItemId"], json!("legacy"));
    }

    /// Against the live QA server (Jellyfin 12), as the suite's own account:
    /// a queued position and a queued "played" each land in the item's user
    /// data, and the item is put back as it was. Skips (with a reason on
    /// stderr) when the server isn't there.
    #[tokio::test]
    async fn qa_server_takes_offline_progress() {
        crate::test_support::with_qa_session(|qa, _who| async move {
            assert!(qa.account.writable, "only the suite's own account may be written with");
            // Over 5 minutes long: the server sets short titles back to unplayed at 0 on stop.
            let item = crate::test_support::qa_find_item("Movie", "FX Long Direct Play", "UserData")
                .await
                .expect("the QA library has FX Long Direct Play");
            let id = item["Id"].as_str().unwrap().to_string();
            let before = item["UserData"].clone();
            let cfg = config::load();
            let user = cfg["user_id"].as_str().unwrap().to_string();
            let server = cfg["server"].as_str().unwrap().to_string();
            let token = crate::secret::token().expect("token");
            let device = config::device_id();
            let user_data = || async {
                crate::test_support::qa_find_item("Movie", "FX Long Direct Play", "UserData").await.unwrap()["UserData"].clone()
            };

            let outcome = std::panic::AssertUnwindSafe(async {
                // 7 minutes in, played offline.
                store_local(&id, 4_200_000_000, false);
                assert_eq!(sync(&server, &token, &device, &user).await, json!({ "synced": 1, "failed": 0 }));
                let ud = user_data().await;
                assert_eq!(ud["PlaybackPositionTicks"], json!(4_200_000_000u64), "{ud}");
                // Finished offline.
                store_local(&id, 0, true);
                assert_eq!(sync(&server, &token, &device, &user).await, json!({ "synced": 1, "failed": 0 }));
                assert_eq!(user_data().await["Played"], json!(true));
                assert_eq!(pending_count(), 0);
            });
            let result = futures_util::FutureExt::catch_unwind(outcome).await;

            // Put it back: played state, then position.
            let path = format!("/UserPlayedItems/{id}?userId={user}");
            if before["Played"] == json!(true) {
                let _ = crate::server::request(&path, Some("POST".into()), None).await;
            } else {
                let _ = crate::server::request(&path, Some("DELETE".into()), None).await;
            }
            let ticks = before["PlaybackPositionTicks"].as_u64().unwrap_or(0);
            let body = json!({ "ItemId": id, "PositionTicks": ticks, "PlaySessionId": "aquarium-cargo-test-restore" });
            let _ = crate::jellyfin::post(&server, &token, &device, "/Sessions/Playing/Stopped", &body).await;
            let after = user_data().await;
            assert_eq!(after["Played"], before["Played"], "played state not restored");
            assert_eq!(after["PlaybackPositionTicks"], before["PlaybackPositionTicks"], "position not restored");
            if let Err(p) = result {
                std::panic::resume_unwind(p);
            }
        })
        .await;
    }

    // ---------- Dates, unwatched, and changes while a sync runs ----------

    #[test]
    fn jellyfin_dates_are_read_as_utc_seconds() {
        assert_eq!(utc_seconds("1970-01-01T00:00:00Z"), Some(0));
        assert_eq!(utc_seconds("2000-02-29T12:00:00.0000000Z"), Some(951_825_600));
        assert_eq!(utc_seconds("2026-12-21T10:11:12.1234567Z"), Some(1_797_847_872));
        for bad in ["", "yesterday", "2026-12-21", "2026-13-01T00:00:00Z", "2026-12-21T10:11Z", "2026-12-21T10:11:12+02:00"] {
            assert_eq!(utc_seconds(bad), None, "{bad}");
        }
    }

    #[test]
    fn the_server_wins_only_with_a_date_clearly_after_ours() {
        let theirs = Some("2000-02-29T12:00:00Z");
        assert!(server_is_newer(Some(951_825_600 - CLOCK_SLACK - 1), theirs));
        assert!(!server_is_newer(Some(951_825_600 - CLOCK_SLACK), theirs));
        assert!(!server_is_newer(None, theirs));
        assert!(!server_is_newer(Some(0), None));
        assert!(!server_is_newer(Some(0), Some("junk")));
    }

    /// A server that says every item was last played at `date`.
    fn last_played_server(date: &'static str) -> FakeServer {
        FakeServer::start(move |req| {
            if req.method == "GET" {
                return Resp::json(200, json!({ "UserData": { "LastPlayedDate": date } }));
            }
            Resp::status(204)
        })
    }

    #[tokio::test]
    async fn a_place_older_than_the_servers_is_dropped_not_sent() {
        let _s = sandbox();
        let server = last_played_server("2999-01-01T00:00:00.0000000Z");
        sign_in(&server.url);
        store_local("ep", 10, false);
        assert_eq!(sync(&server.url, TEST_TOKEN, "d", TEST_USER).await, json!({ "synced": 0, "failed": 0 }));
        assert!(server.requests_to("/Sessions/Playing/Stopped").is_empty());
        assert_eq!(pending_count(), 0);

        let server = last_played_server("2001-01-01T00:00:00.0000000Z");
        sign_in(&server.url);
        store_local("ep", 10, false);
        assert_eq!(sync(&server.url, TEST_TOKEN, "d", TEST_USER).await["synced"], json!(1));
        assert_eq!(server.requests_to("/Sessions/Playing/Stopped").len(), 1);
    }

    #[tokio::test]
    async fn unwatched_is_said_outright_and_a_later_place_follows_it() {
        let _s = sandbox();
        let server = FakeServer::start(|_| Resp::status(204));
        sign_in(&server.url);
        let sent = |method: &str| {
            server.requests_to("/UserPlayedItems/ep").iter().filter(|r| r.method == method).count()
        };
        mark_local("ep", 0, false);
        sync(&server.url, TEST_TOKEN, "d", TEST_USER).await;
        assert_eq!((sent("DELETE"), sent("POST")), (1, 0));
        assert!(server.requests_to("/Sessions/Playing/Stopped").is_empty());
        assert_eq!(pending_count(), 0);

        // Started again before the mark was sent: both go.
        mark_local("ep", 0, false);
        store_local("ep", 77, false);
        sync(&server.url, TEST_TOKEN, "d", TEST_USER).await;
        assert_eq!(sent("DELETE"), 2);
        assert_eq!(server.requests_to("/Sessions/Playing/Stopped")[0].json()["PositionTicks"], json!(77));

        // Watched to the end after it: only that.
        mark_local("ep", 0, false);
        store_local("ep", 0, true);
        sync(&server.url, TEST_TOKEN, "d", TEST_USER).await;
        assert_eq!((sent("DELETE"), sent("POST")), (2, 1));
    }

    #[tokio::test]
    async fn progress_noted_during_a_sync_is_not_lost_with_it() {
        let _s = sandbox();
        let server = FakeServer::start(|req| {
            if req.path() == "/Sessions/Playing/Stopped" {
                // While the report is on its way, playback moves on.
                store_local("ep", 20, false);
                store_local("other", 5, false);
            }
            Resp::status(204)
        });
        sign_in(&server.url);
        store_local("ep", 10, false);
        assert_eq!(sync(&server.url, TEST_TOKEN, "d", TEST_USER).await["synced"], json!(1));
        let q = read_queue();
        assert_eq!(q.len(), 2, "{q:?}");
        assert_eq!(q[0]["position_ticks"], json!(20));
    }

    #[tokio::test]
    async fn a_place_kept_after_a_switch_stays_with_who_watched() {
        let _s = sandbox();
        let server = FakeServer::start(|_| Resp::status(204));
        sign_in(&server.url);
        let dir = download_with_meta("ep", r#"{"position_ticks":3}"#);
        // The player of the account just left reports its last position.
        store_local_for(Some(&server.url), Some("before"), "ep", 900, false);
        assert_eq!(pending_count(), 0);
        assert_eq!(read_queue()[0]["owner"], json!(format!("{}|before", server.url)));
        assert_eq!(meta(&dir)["position_ticks"], json!(3), "not shown as this account's");
        // And its own sync, with this account's token, sends nothing.
        assert_eq!(sync(&server.url, TEST_TOKEN, "d", "before").await, json!({ "synced": 0, "failed": 0 }));
        assert!(server.requests().is_empty());
        assert_eq!(read_queue().len(), 1);
    }

    #[tokio::test]
    async fn signed_out_sync_sends_nothing() {
        let _s = sandbox();
        let server = FakeServer::start(|_| Resp::status(204));
        write_queue(&[json!({ "item_id": "legacy", "position_ticks": 6, "played": false })]);
        let out = sync(&server.url, "t", "d", "u").await;
        assert_eq!(out, json!({ "synced": 0, "failed": 0 }));
        assert!(server.requests().is_empty());
        assert_eq!(read_queue().len(), 1);
    }
}
