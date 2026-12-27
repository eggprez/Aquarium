#!/usr/bin/env python3
"""End-to-end downloads: the real app, the real server, the real files.

The queue's own rules are covered by tests/unit against an in-memory bridge
and the transfer's by the Rust tests; none of them can show that a film asked
for on its page ends up on the disk and plays from there. This does, in two
launches of the release binary sharing one throwaway home:

  1. sign in, ask for a film's original on its page, watch its row on the
     Downloads page move, Pause all, Resume all (from where it was, not from
     the start), and quit with the transfer under way;
  2. open the app again: the transfer goes on by itself from what it had,
     finishes at the size the server gives, and the film played from its card
     is mpv reading the file on this computer.

It signs in through ../Aquarium/Tools/qa-switch-proxy.py (started and stopped
here, on ports of its own), which caps the transfer so that there is a middle
to pause and quit in. The QA server itself is never slowed. Everything else
is as in server.py, whose sign-in checks and helpers it uses: its own HOME,
XDG folders and D-Bus session, the suite-linux account, a muted mpv.

Build first (`npx tauri build --no-bundle`), start the server
(`~/.local/share/AquariumQA/build/qa-server.sh start`), then:

    python3 -I tests/e2e/downloads.py [--binary PATH] [--keep]

It opens a window twice, for about two minutes in all. The report is
tests/e2e/latest-downloads-report.md (not committed); the exit code is
non-zero on any failure, and 2 when it can't run here.
"""
from __future__ import annotations

import argparse
import http.server
import importlib.util
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
LINUX = HERE.parent.parent
PROXY = LINUX.parent / "Aquarium/Tools/qa-switch-proxy.py"
PORT = 8767
PROXY_PORT = 8187
CONTROL_PORT = 8188
TIMEOUT_S = 240
FILM = "film.long_direct"  # 20 minutes, 148 MB, an MP4 sent as it is
RATE = 24_000_000  # bits a second: about 50 s for the whole film


def load_server_module():
    """server.py beside this file; `python3 -I` keeps it off the import path."""
    spec = importlib.util.spec_from_file_location("aquarium_e2e_server", HERE / "server.py")
    module = importlib.util.module_from_spec(spec)
    sys.dont_write_bytecode = True
    spec.loader.exec_module(module)
    return module


base = load_server_module()


def between(text: str, start: str, end: str) -> str:
    a = text.index(start)
    return text[a:text.index(end, a)]


# server.py's page helpers (check, until, go, inv…), and its sign-in and intro checks.
HELPERS_JS = between(base.CHECKS_JS, "\n(async () => {", '  send({ kind: "hello"')
SIGN_IN_JS = between(base.CHECKS_JS, "  // ------------------------------------------------------------ sign in",
                     "  // ------------------------------------------------------------ browsing")

ROW_JS = r"""
  const id = CFG.film;
  const record = async () => (await inv("downloads_list")).find((d) => d.item_id === id);
  const line = () => text(document.querySelector(`[data-sub="${id}"]`));
  // What the running row says it has, in percent; null with no such row, or
  // before its first report.
  const share = () => { const m = line().match(/^(\d+)%/); return m ? Number(m[1]) : null; };
  const downloads = () => go("#/downloads", () => document.querySelector(".dl-page"), 15000);
  // The proxy's switch: an image that never loads, and the GET is made.
  const proxy = (q) => { new Image().src = `http://127.0.0.1:${CFG.control}/${q}&t=${Date.now()}`; };
"""

FIRST_JS = r"""
  await check("download: Original quality from a film's Download menu", async () => {
    const ready = await go(`#/item/${id}`, () => $("item-download"), 15000);
    if (!ready) return { ok: false, detail: "the film's page never drew" };
    await sleep(1500);
    click($("item-download"));
    const row = await until(() => $$(".menu button").find((b) => text(b).startsWith("Original quality")), 5000);
    if (!row) return { ok: false, detail: "no Original quality in the menu: " + $$(".menu button").map(text).join(", ") };
    click(row);
    const d = await until(async () => { const d = await record(); return d && d.status === "downloading" && d; }, 20000);
    return { ok: !!d, detail: `status=${d && d.status} quality=${d && d.quality}` };
  });

  await check("download: its row on Downloads says how far it is, and that moves", async () => {
    await downloads();
    const first = await until(() => share() !== null && { at: share(), line: line() }, 20000);
    if (!first) return { ok: false, detail: `no share in the row: "${line()}"` };
    const later = await until(() => share() > first.at && line(), 20000);
    return { ok: !!later && / of /.test(first.line), detail: `"${first.line}" -> "${later}"` };
  });

  await check("download: Pause all stops it and keeps what came", async () => {
    await until(() => share() >= 8, 30000);
    const at = share();
    click(await until(() => button("Pause all"), 5000));
    const paused = await until(async () => { const d = await record(); return d && d.status === "paused"; }, 10000);
    await sleep(3000);
    const still = await record();
    window.__pausedAt = at;
    return { ok: !!paused && at >= 8 && still.status === "paused" && !!button("Resume all"),
             detail: `paused at ${at}%, 3 s later status=${still && still.status}, Resume all=${!!button("Resume all")}` };
  });

  await check("download: Resume all carries on from there, not from the start", async () => {
    const at = window.__pausedAt;
    click(button("Resume all"));
    const running = await until(async () => { const d = await record(); return d && d.status === "downloading"; }, 20000);
    // The row keeps its last figure until the next report: the first one that differs.
    const first = await until(() => share() !== null && share() !== at && { at: share() }, 20000);
    return { ok: !!running && !!first && first.at > at, detail: `paused at ${at}%, next said ${first && first.at}%` };
  });

  await check("download: well under way, not finished, when the app is about to be quit", async () => {
    const far = await until(() => share() >= 30, 40000);
    const d = await record();
    return { ok: !!far && d.status === "downloading", detail: `${line()} status=${d && d.status}` };
  });
"""

SECOND_JS = r"""
  await check("next launch: signed in still, and the transfer goes on by itself", async () => {
    await downloads();
    const first = await until(() => share() !== null && { at: share() }, 30000);
    if (!first) { const d = await record(); return { ok: false, detail: `no running row; status=${d && d.status} error=${d && d.error}` }; }
    const later = await until(() => share() > first.at && { at: share() }, 20000);
    return { ok: first.at >= CFG.leftAt - 1 && !!later, detail: `left at ${CFG.leftAt}%, found at ${first.at}%, then ${later && later.at}%` };
  });

  await check("next launch: it finishes, whole", async () => {
    proxy("set?rate=0");
    const d = await until(async () => { const d = await record(); return d && d.status === "complete" && d; }, 90000, 500);
    if (!d) { const r = await record(); return { ok: false, detail: `status=${r && r.status} error=${r && r.error} "${line()}"` }; }
    window.__file = d.path;
    return { ok: d.size_bytes === CFG.size, detail: `size=${d.size_bytes} (the server's file ${CFG.size})` };
  });

  await check("next launch: its card plays the file on this computer", async () => {
    await downloads();
    const card = await until(() => document.querySelector(`.dl-tiles [data-item-id="${id}"], .dl-page .card[data-item-id="${id}"]`), 10000);
    if (!card) return { ok: false, detail: "no card for the film" };
    click(card);
    const a = await until(async () => { const s = await inv("player_status"); return s.active && s.duration > 0 && s; }, 20000);
    if (!a) return { ok: false, detail: "nothing played" };
    await sleep(3000);
    const b = await inv("player_status");
    const p = (await inv("player_get_properties", { names: ["path"] })).path;
    const stopped = await playerStopped();
    return { ok: !!window.__file && p === window.__file && b.position > a.position + 1 && !!stopped,
             detail: `mpv path is the download=${p === window.__file}, position ${a.position.toFixed(1)} -> ${b.position.toFixed(1)}` };
  });
"""

TAIL_JS = r"""
  await check("no page errors", async () => ({ ok: errors.length === 0, detail: errors.slice(0, 5).join(" / ") || "none" }));
  send({ kind: "done" });
})().catch((e) => { new Image().src = "http://127.0.0.1:__PORT__/?m=" + encodeURIComponent(JSON.stringify({ kind: "fatal", detail: String(e && e.stack || e) })); });
"""


def proxy_control(path: str) -> dict | None:
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{CONTROL_PORT}{path}", timeout=4) as r:
            return json.load(r)
    except Exception:
        return None


def film_size(user: str, password: str, user_id: str, item: str) -> int | None:
    """The size the server gives for the film's file."""
    auth = 'MediaBrowser Client="Aquarium e2e", Device="Linux", DeviceId="aquarium-e2e-downloads", Version="0.0.0"'
    try:
        req = urllib.request.Request(base.SERVER + "/Users/AuthenticateByName",
                                     data=json.dumps({"Username": user, "Pw": password}).encode(),
                                     headers={"Content-Type": "application/json", "Authorization": auth})
        with urllib.request.urlopen(req, timeout=10) as r:
            token = json.load(r)["AccessToken"]
        h = {"Authorization": f'{auth}, Token="{token}"'}
        with urllib.request.urlopen(urllib.request.Request(f"{base.SERVER}/Items/{item}?userId={user_id}", headers=h),
                                    timeout=10) as r:
            size = json.load(r)["MediaSources"][0]["Size"]
        urllib.request.urlopen(urllib.request.Request(base.SERVER + "/Sessions/Logout", method="POST", headers=h), timeout=10)
        return size
    except Exception:
        return None


def launch(binary: Path, env: dict, script: str, log_path: Path) -> list[str]:
    """One run of the app with `script` in its page, ended as a quit from
    outside ends it. Returns what went wrong with the run itself."""
    base.Receiver.done.clear()
    before = len(base.Receiver.messages)
    with open(log_path, "w") as log:
        proc = subprocess.Popen(["dbus-run-session", "--", str(binary)], env={**env, "AQUARIUM_TEST_EVAL": script},
                                stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
    try:
        finished = base.Receiver.done.wait(TIMEOUT_S)
        crashed = proc.poll()
    finally:
        if proc.poll() is None:
            os.killpg(proc.pid, signal.SIGTERM)
            try:
                proc.wait(10)
            except subprocess.TimeoutExpired:
                os.killpg(proc.pid, signal.SIGKILL)
                proc.wait(10)
    problems = []
    if not finished:
        problems.append(f"{log_path.stem}: the page never reported done within {TIMEOUT_S} s"
                        + (f" (the app exited with {crashed})" if crashed is not None else ""))
    problems += [f"{log_path.stem}: the check script threw: {m.get('detail', '')}"
                 for m in base.Receiver.messages[before:] if m.get("kind") == "fatal"]
    panics = [l for l in log_path.read_text(errors="replace").splitlines() if "panicked" in l]
    if panics:
        problems.append(f"{log_path.stem}: Rust panics: " + " / ".join(panics[:3]))
    return problems


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--binary", default=str(LINUX / "src-tauri/target/release/aquarium"))
    ap.add_argument("--keep", action="store_true", help="keep the throwaway home")
    ap.add_argument("--report", default=str(HERE / "latest-downloads-report.md"))
    args = ap.parse_args()

    binary = Path(args.binary)
    if not binary.exists():
        print(f"no binary at {binary}; run `npx tauri build --no-bundle` first", file=sys.stderr)
        return 2
    if not shutil.which("dbus-run-session"):
        print("dbus-run-session is required (package dbus)", file=sys.stderr)
        return 2
    if not (os.environ.get("WAYLAND_DISPLAY") or os.environ.get("DISPLAY")):
        print("needs a desktop session (WAYLAND_DISPLAY or DISPLAY)", file=sys.stderr)
        return 2
    info = base.server_ready()
    if not info:
        print(f"the QA server isn't answering at {base.SERVER}; start it with qa-server.sh start", file=sys.stderr)
        return 2
    acct = base.account()
    user_id = base.sign_in_id(*acct) if acct else None
    if not user_id:
        print(f"no suite-linux account the server takes, in {base.qa_dir() / 'suite-accounts.txt'} (or set AQUARIUM_QA_USER)",
              file=sys.stderr)
        return 2
    film = json.loads((base.qa_dir() / "fixtures.json").read_text())["fixtures"][FILM]["id"]
    size = film_size(*acct, user_id, film)
    if not size:
        print("the server gives no size for the film", file=sys.stderr)
        return 2
    if proxy_control("/state"):
        print(f"something already answers on {CONTROL_PORT}; stop it first", file=sys.stderr)
        return 2

    tmp = Path(tempfile.mkdtemp(prefix="aquarium-e2e-downloads-"))
    home = tmp / "home"
    for sub in (".config", ".local/share", ".cache"):
        (home / sub).mkdir(parents=True)
    cfg = tmp / "mpv-config"
    shutil.copytree(LINUX / "src-tauri" / "mpv-config", cfg)
    # First, not last: the file ends inside a [profile] section, where the line
    # would do nothing.
    conf = cfg / "mpv.conf"
    conf.write_text("mute=yes\n" + conf.read_text())
    env = {k: v for k, v in os.environ.items() if not k.startswith(("AQUARIUM_", "DBUS_SESSION"))}
    env.update({
        "HOME": str(home),
        "XDG_CONFIG_HOME": str(home / ".config"),
        "XDG_DATA_HOME": str(home / ".local/share"),
        "XDG_CACHE_HOME": str(home / ".cache"),
        "AQUARIUM_MPV_CONFIG": str(cfg),
    })
    page_cfg = {"server": f"http://127.0.0.1:{PROXY_PORT}", "user": acct[0], "password": acct[1], "userId": user_id,
                "film": film, "size": size, "control": CONTROL_PORT, "leftAt": 0, "only": []}

    def script(body: str) -> str:
        return (HELPERS_JS + ROW_JS + body + TAIL_JS).replace("__PORT__", str(PORT)).replace("__CFG__", json.dumps(page_cfg))

    upstream = base.SERVER.rsplit(":", 1)[-1].strip("/")
    proxy = subprocess.Popen([sys.executable, "-I", str(PROXY), "--port", str(PROXY_PORT), "--control", str(CONTROL_PORT),
                              "--upstream", upstream], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), base.Receiver)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    started = time.time()
    problems: list[str] = []
    try:
        end = time.time() + 10
        while not proxy_control("/state") and time.time() < end:
            time.sleep(0.3)
        if not proxy_control(f"/set?rate={RATE}&throttle=/Download"):
            print("the switch proxy did not start", file=sys.stderr)
            return 2
        print(f"QA server {base.SERVER} ({info.get('Version')}) through {PROXY_PORT}, account {acct[0]}, home {home}", flush=True)
        problems += launch(binary, env, script(SIGN_IN_JS + FIRST_JS), tmp / "first-launch.log")

        # What the quit left on the disk is what the next launch has to go on from.
        parts = list((home / ".local/share").glob(f"*/downloads/{film}*/*.part"))
        left = sum(p.stat().st_size for p in parts)
        page_cfg["leftAt"] = int(left * 100 / size)
        base.Receiver.messages.append({"kind": "check", "i": 0, "name": "quit: part of the film is on the disk",
                                       "ok": 0 < left < size, "detail": f"{left} of {size} bytes in {len(parts)} .part file(s)"})
        problems += launch(binary, env, script(SECOND_JS), tmp / "second-launch.log")
    finally:
        srv.shutdown()
        proxy.terminate()
        proxy.wait(10)

    checks = [m for m in base.Receiver.messages if m.get("kind") == "check"]
    failed = [c for c in checks if not c["ok"]]
    lines = [
        "# Linux end-to-end downloads",
        "",
        f"Run {time.strftime('%Y-%m-%d %H:%M')}, {time.time() - started:.0f} s, binary `{binary}` "
        f"(built {time.strftime('%Y-%m-%d %H:%M', time.localtime(binary.stat().st_mtime))}), "
        f"server {base.SERVER} ({info.get('Version')}), account `{acct[0]}`.",
        "",
        f"**{len(checks) - len(failed)} passed, {len(failed)} failed**"
        + (f", {len(problems)} run problems" if problems else "") + ".",
        "",
        "| | Check | Detail |",
        "|---|---|---|",
    ]
    for c in checks:
        d = c["detail"].replace("|", "\\|").replace("\n", " ")
        lines.append(f"| {'✅' if c['ok'] else '❌'} | {c['name']} | {d} |")
    if problems:
        lines += ["", "## Run problems", ""] + [f"- {p}" for p in problems]
    Path(args.report).write_text("\n".join(lines) + "\n")
    print(f"\n{len(checks) - len(failed)} passed, {len(failed)} failed; report in {args.report}")
    for p in problems:
        print("problem:", p)

    if args.keep:
        print(f"kept {tmp}")
    else:
        shutil.rmtree(tmp, ignore_errors=True)
    return 1 if failed or problems or not checks else 0


if __name__ == "__main__":
    sys.exit(main())
