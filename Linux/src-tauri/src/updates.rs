//! Updating the app from its GitHub releases (Settings › General › About).
//!
//! `linux-release.yml` publishes `aquarium.deb` and `SHA256SUMS` with every
//! release. Checking asks GitHub which release is the latest. Installing
//! downloads that release's package, compares it with the release's checksum
//! and hands it to apt through `pkexec`, so the desktop asks for the password
//! and this app never sees it. The new version runs from the next start.
//!
//! - The page never names an address, a file or a version: both commands look
//!   the release up themselves.
//! - Only packages under this repository's own release address are fetched.
//! - Nothing here runs by itself. The page asks when the button is pressed, or
//!   once a day if the user turned that on: it is the one request the app
//!   makes to somewhere the user didn't set up.
//! - An app that isn't the installed package (a build run from its folder) is
//!   told about a release and not offered the install.

use crate::{config, jellyfin};
use futures_util::StreamExt;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;

const API: &str = "https://api.github.com/repos/eggprez/Aquarium";
const DOWNLOADS: &str = "https://github.com/eggprez/Aquarium/releases/download/";
const PAGE: &str = "https://github.com/eggprez/Aquarium/releases/latest";
const PACKAGE: &str = "aquarium.deb";
const SUMS: &str = "SHA256SUMS";
const INSTALLED: &str = "/usr/bin/aquarium";
const PKEXEC: &str = "/usr/bin/pkexec";
/// The package is about 20 MB; anything far beyond that isn't it.
const MAX_BYTES: u64 = 300 * 1024 * 1024;

type Version = (u64, u64, u64);

/// `v1.5.10` or `1.5.10`, and nothing else: it is compared, shown, and used in
/// a file name.
fn version(s: &str) -> Option<Version> {
    let mut parts = s.strip_prefix('v').unwrap_or(s).split('.').map(|p| {
        (!p.is_empty() && p.bytes().all(|b| b.is_ascii_digit())).then(|| p.parse().ok()).flatten()
    });
    let v = (parts.next()??, parts.next()??, parts.next()??);
    parts.next().is_none().then_some(v)
}

struct Release {
    version: Version,
    /// Address and size of the package.
    package: (String, u64),
    sums: String,
}

impl Release {
    fn name(&self) -> String {
        let (a, b, c) = self.version;
        format!("{a}.{b}.{c}")
    }
}

async fn latest(api: &str, downloads: &str) -> Result<Release, String> {
    let resp = jellyfin::http()
        .get(format!("{api}/releases/latest"))
        .header("Accept", "application/vnd.github+json")
        .timeout(Duration::from_secs(20))
        .send()
        .await
        .map_err(|_| "Couldn't reach GitHub".to_string())?;
    match resp.status().as_u16() {
        200 => {}
        403 | 429 => return Err("GitHub is limiting requests from this network. Try again in an hour.".into()),
        s => return Err(format!("GitHub answered with an error ({s})")),
    }
    let r: Value = resp.json().await.map_err(|_| "GitHub's answer couldn't be read".to_string())?;
    let unusable = || "The latest release has no package for this app".to_string();
    let asset = |name: &str| {
        let a = r["assets"].as_array()?.iter().find(|a| a["name"] == name)?;
        let url = a["browser_download_url"].as_str()?;
        url.starts_with(downloads).then(|| (url.to_string(), a["size"].as_u64().unwrap_or(0)))
    };
    Ok(Release {
        version: r["tag_name"].as_str().and_then(version).ok_or_else(unusable)?,
        package: asset(PACKAGE).ok_or_else(unusable)?,
        sums: asset(SUMS).ok_or_else(unusable)?.0,
    })
}

fn newer(r: &Release) -> bool {
    version(jellyfin::CLIENT_VERSION).is_some_and(|mine| r.version > mine)
}

/// Whether this process is the installed package, on a desktop that can ask
/// for the password.
fn installable() -> bool {
    // Once dpkg has replaced the file, the link reads "… (deleted)".
    let exe = std::env::current_exe().unwrap_or_default();
    cfg!(all(target_os = "linux", target_arch = "x86_64"))
        && exe.to_string_lossy().trim_end_matches(" (deleted)") == INSTALLED
        && Path::new(PKEXEC).exists()
}

async fn check_at(api: &str, downloads: &str) -> Result<Value, String> {
    let r = latest(api, downloads).await?;
    Ok(json!({
        "current": jellyfin::CLIENT_VERSION,
        "latest": r.name(),
        "available": newer(&r),
        "size": r.package.1,
        "installable": installable(),
        "page": PAGE,
    }))
}

pub async fn check() -> Result<Value, String> {
    check_at(API, DOWNLOADS).await
}

/// The checksum a `sha256sum` listing gives for the package.
fn checksum_in(listing: &str) -> Option<String> {
    listing.lines().find_map(|l| {
        let (sum, name) = l.split_once(char::is_whitespace)?;
        let ok = name.trim_start().trim_start_matches('*') == PACKAGE
            && sum.len() == 64
            && sum.bytes().all(|b| b.is_ascii_hexdigit());
        ok.then(|| sum.to_ascii_lowercase())
    })
}

fn folder() -> PathBuf {
    config::data_dir().join("updates")
}

/// Download the package and check it. What comes back is what the release's
/// checksum describes; anything else is deleted.
async fn fetch(r: &Release, progress: impl Fn(u64, u64)) -> Result<PathBuf, String> {
    let failed = |_| "The download didn't finish. Try again.".to_string();
    let listing = async {
        jellyfin::http().get(&r.sums).timeout(Duration::from_secs(20)).send().await?.error_for_status()?.text().await
    }
    .await
    .map_err(failed)?;
    let want = checksum_in(&listing).ok_or("The release has no checksum for its package")?;

    // Whatever an earlier attempt left goes first.
    let dir = folder();
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).map_err(|e| format!("Couldn't save the update: {e}"))?;
    let path = dir.join(format!("aquarium-{}.deb", r.name()));
    let got = async {
        use tokio::io::AsyncWriteExt;
        let resp = jellyfin::http().get(&r.package.0).send().await.and_then(|x| x.error_for_status()).map_err(failed)?;
        let total = resp.content_length().unwrap_or(r.package.1);
        let disk = |e: std::io::Error| format!("Couldn't save the update: {e}");
        let mut file = tokio::fs::File::create(&path).await.map_err(disk)?;
        let (mut hash, mut done, mut shown) = (Sha256::new(), 0u64, 0u64);
        let mut body = resp.bytes_stream();
        // A connection that goes quiet is given up on, however long the whole takes.
        while let Some(piece) = tokio::time::timeout(Duration::from_secs(30), body.next())
            .await
            .map_err(|_| "The download stopped. Try again.".to_string())?
        {
            let piece = piece.map_err(failed)?;
            done += piece.len() as u64;
            if done > MAX_BYTES {
                return Err("The download is far too big to be Aquarium".to_string());
            }
            hash.update(&piece);
            file.write_all(&piece).await.map_err(disk)?;
            // About a hundred steps, not one per network packet.
            if done - shown > total / 100 {
                shown = done;
                progress(done, total);
            }
        }
        file.flush().await.map_err(disk)?;
        Ok(hash.finalize().iter().map(|b| format!("{b:02x}")).collect::<String>())
    }
    .await;
    match got {
        Ok(sum) if sum == want => Ok(path),
        other => {
            let _ = std::fs::remove_dir_all(&dir);
            Err(other.err().unwrap_or_else(|| "The download doesn't match the release's checksum, so it wasn't installed".into()))
        }
    }
}

/// What apt under pkexec came back with. 126 and 127 are pkexec's own: the
/// prompt was dismissed, or the password was refused.
fn outcome(code: Option<i32>, stderr: &str) -> Result<(), String> {
    match code {
        Some(0) => Ok(()),
        Some(126) => Err("The update wasn't installed: the password prompt was closed".into()),
        Some(127) => Err("The update wasn't installed: permission wasn't given".into()),
        _ => {
            let why = stderr.lines().rev().find_map(|l| l.trim().strip_prefix("E: "));
            Err(format!("The update couldn't be installed: {}", why.unwrap_or("the package manager reported an error")))
        }
    }
}

async fn output(cmd: &str, args: &[&str]) -> Result<std::process::Output, String> {
    tokio::process::Command::new(cmd)
        .args(args)
        .stdin(std::process::Stdio::null())
        .output()
        .await
        .map_err(|e| format!("Couldn't run {cmd}: {e}"))
}

static BUSY: AtomicBool = AtomicBool::new(false);

struct Busy;
impl Busy {
    fn take() -> Result<Self, String> {
        if BUSY.swap(true, Ordering::SeqCst) {
            return Err("An update is already being installed".into());
        }
        Ok(Busy)
    }
}
impl Drop for Busy {
    fn drop(&mut self) {
        BUSY.store(false, Ordering::SeqCst);
    }
}

/// Download the latest release and install it; answers with its version.
/// `progress` gets bytes done and in all while it downloads.
pub async fn install(progress: impl Fn(u64, u64)) -> Result<String, String> {
    let _busy = Busy::take()?;
    if !installable() {
        return Err("This copy of Aquarium wasn't installed from the package, so it can't update itself".into());
    }
    let r = latest(API, DOWNLOADS).await?;
    if !newer(&r) {
        return Err("This is already the latest version".into());
    }
    let path = fetch(&r, progress).await?;
    let done = hand_to_apt(&path, &r.name()).await;
    let _ = std::fs::remove_dir_all(folder());
    match &done {
        Ok(()) => crate::debug_log_line(&format!("update: installed {}", r.name())),
        Err(e) => crate::debug_log_line(&format!("update: {e}")),
    }
    done.map(|()| r.name())
}

async fn hand_to_apt(path: &Path, version: &str) -> Result<(), String> {
    let file = path.to_string_lossy();
    // The right checksum on the wrong package would be a mistake in the
    // release; ask before root is involved.
    for (field, want) in [("Package", "aquarium"), ("Version", version)] {
        let out = output("/usr/bin/dpkg-deb", &["-f", &file, field]).await?;
        if String::from_utf8_lossy(&out.stdout).trim() != want {
            return Err("The release's package isn't the version it says it is".into());
        }
    }
    let out = output(
        PKEXEC,
        &["/usr/bin/apt-get", "install", "-y", "-o", "DPkg::Lock::Timeout=60", &file],
    )
    .await?;
    outcome(out.status.code(), &String::from_utf8_lossy(&out.stderr))
}

static RESTART: AtomicBool = AtomicBool::new(false);

/// Start the app again once this one has wound down.
pub fn restart_on_exit() {
    RESTART.store(true, Ordering::SeqCst);
}

/// Called last, when the app is exiting. Without the arguments this run had: a
/// launcher action (`--action=…`) was for that run.
pub fn exiting() {
    if RESTART.swap(false, Ordering::SeqCst) {
        if let Err(e) = std::process::Command::new(INSTALLED).spawn() {
            crate::debug_log_line(&format!("update: couldn't restart: {e}"));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::test_support::{sandbox, Body, FakeServer, Resp};

    const DEB: &[u8] = b"not really a package";

    fn sum(b: &[u8]) -> String {
        Sha256::digest(b).iter().map(|b| format!("{b:02x}")).collect()
    }

    fn run<T>(f: impl std::future::Future<Output = T>) -> T {
        tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap().block_on(f)
    }

    /// A stand-in for GitHub: the latest release is `tag`, its package is
    /// `deb` and its checksum listing `sums`.
    fn github(tag: &'static str, deb: fn() -> Resp, sums: String) -> FakeServer {
        FakeServer::start(move |req| {
            let base = format!("http://{}/dl", req.header("host").unwrap_or_default());
            match req.path() {
                "/releases/latest" => Resp::json(200, json!({
                    "tag_name": tag,
                    "assets": [
                        { "name": "aquarium.deb", "size": DEB.len(), "browser_download_url": format!("{base}/aquarium.deb") },
                        { "name": "SHA256SUMS", "size": 79, "browser_download_url": format!("{base}/SHA256SUMS") },
                    ],
                })),
                "/dl/aquarium.deb" => deb(),
                "/dl/SHA256SUMS" => Resp::bytes(200, "text/plain", sums.clone().into_bytes()),
                _ => Resp::status(404),
            }
        })
    }

    fn whole() -> Resp {
        Resp::bytes(200, "application/octet-stream", DEB.to_vec())
    }

    fn listing() -> String {
        format!("{}  aquarium.deb\n", sum(DEB))
    }

    fn dl(s: &FakeServer) -> String {
        format!("{}/dl/", s.url)
    }

    #[test]
    fn versions_are_three_numbers_compared_as_numbers() {
        assert_eq!(version("v1.5.10"), Some((1, 5, 10)));
        assert!(version("1.5.10") > version("v1.5.9"));
        assert!(version("2.0.0") > version("1.99.99"));
        for bad in ["", "v", "1.5", "1.5.1.2", "1.5.x", "1.5.1-beta", "../1.2.3", "1..3", "+1.2.3", "vv1.2.3"] {
            assert_eq!(version(bad), None, "{bad}");
        }
        assert!(version(jellyfin::CLIENT_VERSION).is_some());
    }

    #[test]
    fn a_newer_release_is_offered_and_an_older_or_equal_one_is_not() {
        let _s = sandbox();
        let s = github("v999.0.0", whole, listing());
        let r = run(check_at(&s.url, &dl(&s))).unwrap();
        assert_eq!((&r["available"], &r["latest"]), (&json!(true), &json!("999.0.0")));
        assert_eq!(r["current"], json!(jellyfin::CLIENT_VERSION));
        // A test binary isn't /usr/bin/aquarium.
        assert_eq!(r["installable"], json!(false));
        let s = github("v0.0.1", whole, listing());
        assert_eq!(run(check_at(&s.url, &dl(&s))).unwrap()["available"], json!(false));
        let same: &'static str = Box::leak(format!("v{}", jellyfin::CLIENT_VERSION).into_boxed_str());
        let s = github(same, whole, listing());
        assert_eq!(run(check_at(&s.url, &dl(&s))).unwrap()["available"], json!(false));
    }

    #[test]
    fn what_github_cant_answer_is_said_in_words() {
        let _s = sandbox();
        for (status, words) in [(403, "limiting"), (429, "limiting"), (500, "(500)"), (404, "(404)")] {
            let s = FakeServer::start(move |_| Resp::status(status));
            let e = run(check_at(&s.url, &dl(&s))).unwrap_err();
            assert!(e.contains(words), "{status}: {e}");
        }
        assert_eq!(run(check_at(&FakeServer::dead_url(), "x")).unwrap_err(), "Couldn't reach GitHub");
        let s = FakeServer::start(|_| Resp::json(200, json!({ "tag_name": "v9.9.9", "assets": [] })));
        assert!(run(check_at(&s.url, &dl(&s))).unwrap_err().contains("no package"));
    }

    #[test]
    fn a_package_from_anywhere_else_is_refused() {
        let _s = sandbox();
        let s = github("v999.0.0", whole, listing());
        assert!(run(check_at(&s.url, DOWNLOADS)).unwrap_err().contains("no package"));
        assert!(s.requests_to("/dl/aquarium.deb").is_empty());
    }

    #[test]
    fn a_download_that_matches_its_checksum_is_kept() {
        let _s = sandbox();
        let s = github("v999.0.0", whole, listing());
        let seen = std::cell::RefCell::new(Vec::new());
        let path = run(async {
            let r = latest(&s.url, &dl(&s)).await.unwrap();
            fetch(&r, |d, t| seen.borrow_mut().push((d, t))).await.unwrap()
        });
        assert_eq!(path, folder().join("aquarium-999.0.0.deb"));
        assert_eq!(std::fs::read(&path).unwrap(), DEB);
        assert_eq!(seen.borrow().last(), Some(&(DEB.len() as u64, DEB.len() as u64)));
        let _ = std::fs::remove_dir_all(folder());
    }

    #[test]
    fn a_download_that_is_wrong_or_cut_short_is_thrown_away() {
        let _s = sandbox();
        let cut: fn() -> Resp = || Resp {
            status: 200,
            headers: Vec::new(),
            body: Body::Short { declared: DEB.len() as u64, sent: DEB[..5].to_vec() },
        };
        let other = format!("{}  aquarium.deb\n", sum(b"another file"));
        let unlisted = format!("{}  something-else.deb\n", sum(DEB));
        for (deb, sums, words) in [
            (whole as fn() -> Resp, other, "checksum"),
            (cut, listing(), "didn't finish"),
            (whole, unlisted, "no checksum"),
        ] {
            let s = github("v999.0.0", deb, sums);
            let e = run(async {
                let r = latest(&s.url, &dl(&s)).await.unwrap();
                fetch(&r, |_, _| {}).await.unwrap_err()
            });
            assert!(e.contains(words), "{e}");
            assert!(!folder().exists(), "left behind after: {e}");
        }
    }

    /// The release that is really up there: its answer, its listing and its
    /// package, as `linux-release.yml` made them. Downloads about 20 MB.
    #[test]
    #[ignore]
    fn the_real_latest_release_downloads_and_matches() {
        let _s = sandbox();
        let path = run(async { fetch(&latest(API, DOWNLOADS).await.unwrap(), |_, _| {}).await.unwrap() });
        assert!(std::fs::read(&path).unwrap().starts_with(b"!<arch>"));
        let _ = std::fs::remove_dir_all(folder());
    }

    #[test]
    fn only_the_packages_own_line_of_the_listing_counts() {
        let good = sum(DEB);
        assert_eq!(checksum_in(&format!("{}  x.deb\n{good} *aquarium.deb\n", sum(b"x"))), Some(good));
        assert_eq!(checksum_in("abc  aquarium.deb"), None);
        assert_eq!(checksum_in(""), None);
    }

    #[test]
    fn a_closed_prompt_and_apts_own_error_are_told_apart() {
        assert!(outcome(Some(0), "W: a warning").is_ok());
        assert!(outcome(Some(126), "").unwrap_err().contains("prompt was closed"));
        assert!(outcome(Some(127), "").unwrap_err().contains("permission"));
        assert!(outcome(Some(100), "W: x\nE: Unmet dependencies\n").unwrap_err().ends_with("Unmet dependencies"));
        assert!(outcome(None, "").is_err());
    }

    #[test]
    fn a_copy_that_isnt_the_package_never_installs_and_one_install_runs_at_a_time() {
        let _s = sandbox();
        assert!(run(install(|_, _| {})).unwrap_err().contains("wasn't installed from the package"));
        let held = Busy::take().unwrap();
        assert!(run(install(|_, _| {})).unwrap_err().contains("already being installed"));
        drop(held);
        assert!(Busy::take().is_ok());
    }
}
