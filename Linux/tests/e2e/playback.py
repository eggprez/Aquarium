#!/usr/bin/env python3
"""End-to-end playback test: the real app, the real libmpv, the real buttons.

Everything under tests/unit and tests/dom runs against an in-memory bridge, so
none of it can show that pressing a button in the player bar does anything to
mpv. This does. It:

  1. makes a 60 s clip with ffmpeg (two audio tracks, one subtitle track, three
     chapters) and a copy of src-tauri/mpv-config with mute=yes, so the run is
     silent;
  2. starts the release binary with AQUARIUM_TEST_PLAY on that clip and
     AQUARIUM_TEST_EVAL running the checks below inside the page;
  3. the checks press the bar's real controls and read the answer back from the
     backend (`player_status`, `player_get_properties`), and post each result
     as an image beacon to a receiver on 127.0.0.1:8765;
  4. writes tests/e2e/latest-report.md and exits non-zero on any failure.

It plays a local file only: nothing is sent to the Jellyfin server and no
playback progress is written. It opens a window on the desktop for about a
minute. Build first (`npx tauri build --no-bundle`); a plain `cargo build` has
no custom-protocol feature and the page never loads.

    python3 -I tests/e2e/playback.py [--binary PATH] [--keep]
"""
from __future__ import annotations

import argparse
import http.server
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
from pathlib import Path

HERE = Path(__file__).resolve().parent
LINUX = HERE.parent.parent
PORT = 8765
TIMEOUT_S = 150

# The page side. Runs 4 s after start; the clip starts playing at 2 s.
CHECKS_JS = r"""
(async () => {
  const PORT = __PORT__;
  const send = (o) => { new Image().src = `http://127.0.0.1:${PORT}/?m=` + encodeURIComponent(JSON.stringify(o)); };
  const errors = [];
  window.addEventListener("error", (e) => errors.push("error: " + (e.message || e)));
  window.addEventListener("unhandledrejection", (e) => errors.push("rejection: " + String(e.reason)));
  // Error toasts are the app telling the user something failed.
  const toasts = [];
  const tr = document.getElementById("toasts");
  if (tr) new MutationObserver((ms) => ms.forEach((m) => m.addedNodes.forEach((n) => {
    if (n.nodeType === 1) toasts.push((n.className || "") + ": " + n.textContent);
  }))).observe(tr, { childList: true });

  const inv = (cmd, args) => window.__TAURI_INTERNALS__.invoke(cmd, args || {});
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const $ = (id) => document.getElementById(id);
  const status = () => inv("player_status");
  const props = (names) => inv("player_get_properties", { names });
  const click = (elOrId) => {
    const e = typeof elOrId === "string" ? $(elOrId) : elOrId;
    if (!e) throw new Error("no element " + elOrId);
    e.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, detail: 1 }));
  };
  const until = async (fn, ms = 4000, step = 150) => {
    const end = Date.now() + ms;
    let last;
    while (Date.now() < end) {
      try { last = await fn(); if (last) return last; } catch (e) { last = undefined; }
      await sleep(step);
    }
    return last;
  };
  const card = (name) => document.querySelector(`#player-cards [data-card~="${name}"]`);
  let n = 0;
  const check = async (name, fn) => {
    const t0 = Date.now();
    let ok = false, detail = "";
    try {
      const r = await fn();
      ok = r === true || (r && r.ok === true);
      detail = typeof r === "object" && r ? (r.detail ?? JSON.stringify(r)) : String(r);
    } catch (e) {
      detail = "threw: " + (e && e.stack ? e.stack.split("\n")[0] : String(e));
    }
    send({ kind: "check", i: n++, name, ok, detail: String(detail).slice(0, 600), ms: Date.now() - t0 });
    // Let the bar settle between checks, and close any card left open.
    if (document.querySelector("#player-cards .pb-card")) {
      document.querySelector("#player-cards .pb-card-close")?.dispatchEvent(new MouseEvent("click", { bubbles: true }));
    }
    await sleep(300);
  };

  send({ kind: "hello", hash: location.hash, ua: navigator.userAgent });

  // The app reopens at the size it was last left, and in a tile the volume
  // slider is hidden: the checks below want the whole bar.
  await inv("test_resize_window", { width: 1320, height: 840 }).catch(() => {});
  await until(() => innerWidth > 1180, 3000);

  await check("bar appears when playback starts", async () => {
    const shown = await until(() => $("player-bar") && !$("player-bar").classList.contains("hidden"), 15000);
    const s = await status();
    return { ok: !!shown && s.active, detail: `bar shown=${!!shown} active=${s.active} title="${$("pb-title")?.textContent}"` };
  });

  await check("bar shows a title", async () => {
    const t = ($("pb-title")?.textContent || "").trim();
    return { ok: t !== "" && t !== "–", detail: `title="${t}" subtitle="${$("pb-subtitle")?.textContent}"` };
  });

  await check("duration reported (60 s clip)", async () => {
    const s = await until(async () => { const s = await status(); return s.duration > 0 && s; }, 6000);
    return { ok: !!s && Math.abs(s.duration - 60) < 1.5, detail: `duration=${s && s.duration} #pb-dur="${$("pb-dur")?.textContent}"` };
  });

  await check("position advances while playing", async () => {
    const a = await status(); const ta = $("pb-pos")?.textContent;
    await sleep(2500);
    const b = await status(); const tb = $("pb-pos")?.textContent;
    return { ok: b.position - a.position > 1.5 && !b.paused, detail: `${a.position.toFixed(2)} -> ${b.position.toFixed(2)}, paused=${b.paused}, #pb-pos "${ta}" -> "${tb}"` };
  });

  await check("bar clock follows the position", async () => {
    await sleep(1200);
    const s = await status();
    const txt = $("pb-pos")?.textContent || "";
    const m = txt.match(/(\d+):(\d\d)/);
    const shown = m ? (+m[1]) * 60 + (+m[2]) : NaN;
    return { ok: Math.abs(shown - s.position) <= 2, detail: `#pb-pos="${txt}" position=${s.position.toFixed(1)}` };
  });

  await check("Play/Pause button pauses", async () => {
    click("pb-playpause");
    const s = await until(async () => { const s = await status(); return s.paused && s; }, 2500);
    if (!s) return { ok: false, detail: "status.paused never became true" };
    const p1 = s.position; await sleep(1500); const p2 = (await status()).position;
    return { ok: Math.abs(p2 - p1) < 0.2, detail: `paused, position ${p1.toFixed(2)} -> ${p2.toFixed(2)}, #pb-state="${$("pb-state")?.textContent}"` };
  });

  await check("Play/Pause button resumes", async () => {
    click("pb-playpause");
    const s = await until(async () => { const s = await status(); return !s.paused && s; }, 2500);
    if (!s) return { ok: false, detail: "status.paused stayed true" };
    const p1 = s.position; await sleep(1500); const p2 = (await status()).position;
    return { ok: p2 - p1 > 0.8, detail: `position ${p1.toFixed(2)} -> ${p2.toFixed(2)}` };
  });

  await check("Space pauses and resumes", async () => {
    document.activeElement?.blur?.();
    const key = () => document.dispatchEvent(new KeyboardEvent("keydown", { key: " ", code: "Space", bubbles: true }));
    key();
    const a = await until(async () => (await status()).paused, 2500);
    key();
    const b = await until(async () => !(await status()).paused, 2500);
    return { ok: !!a && !!b, detail: `paused after first Space=${!!a}, playing after second=${!!b}` };
  });

  await check("Forward button skips ahead", async () => {
    const a = (await status()).position;
    click("pb-fwd");
    const s = await until(async () => { const s = await status(); return s.position - a > 4 && s; }, 3000);
    return { ok: !!s, detail: `${a.toFixed(2)} -> ${s ? s.position.toFixed(2) : (await status()).position.toFixed(2)} (${$("pb-fwd")?.title})` };
  });

  await check("Back button skips back", async () => {
    const a = (await status()).position;
    click("pb-back");
    const s = await until(async () => { const s = await status(); return a - s.position > 4 && s; }, 3000);
    return { ok: !!s, detail: `${a.toFixed(2)} -> ${s ? s.position.toFixed(2) : (await status()).position.toFixed(2)} (${$("pb-back")?.title})` };
  });

  await check("scrubber seeks to the middle", async () => {
    const r = $("pb-range");
    r.value = "500";
    r.dispatchEvent(new Event("input", { bubbles: true }));
    r.dispatchEvent(new Event("change", { bubbles: true }));
    const s = await until(async () => { const s = await status(); return Math.abs(s.position - 30) < 3 && s; }, 3000);
    return { ok: !!s, detail: `position after seek=${(s || await status()).position.toFixed(2)} (want ~30)` };
  });

  await check("chapter marks drawn on the scrubber", async () => {
    const s = await status();
    const marks = $("pb-chapters")?.children.length ?? 0;
    // Three chapters in the file; the one at 0:00 is the start, not a mark (player.rs).
    return { ok: s.chapters.length === 2 && marks === 2, detail: `status.chapters=${s.chapters.length} (want 2) marks drawn=${marks}` };
  });

  await check("Audio card lists both tracks", async () => {
    click("pb-audio");
    const c = await until(() => card("audio"), 2000);
    const rows = c ? [...c.querySelectorAll(".pb-card-row")].map((r) => r.textContent.trim()) : [];
    return { ok: rows.length === 2, detail: `card open=${!!c} rows=${JSON.stringify(rows)}` };
  });

  await check("choosing the second audio track switches mpv to it", async () => {
    click("pb-audio");
    const c = await until(() => card("audio"), 2000);
    const rows = c ? [...c.querySelectorAll(".pb-card-row")] : [];
    const other = rows.find((r) => !r.classList.contains("selected"));
    if (!other) return { ok: false, detail: `no unselected row among ${rows.length}` };
    const before = await props(["aid"]);
    click(other);
    const after = await until(async () => { const p = await props(["aid"]); return String(p.aid) !== String(before.aid) && p; }, 3000);
    return { ok: !!after, detail: `aid ${JSON.stringify(before.aid)} -> ${JSON.stringify((after || await props(["aid"])).aid)}` };
  });

  await check("Subtitles card lists Off and the track", async () => {
    click("pb-subs");
    const c = await until(() => card("subs"), 2000);
    const rows = c ? [...c.querySelectorAll(".pb-card-row")].map((r) => r.textContent.trim()) : [];
    return { ok: rows.length === 2 && /off/i.test(rows[0]), detail: `rows=${JSON.stringify(rows)}` };
  });

  await check("turning subtitles on and off reaches mpv", async () => {
    const pick = async (i) => {
      click("pb-subs");
      const c = await until(() => card("subs"), 2000);
      const rows = c ? [...c.querySelectorAll(".pb-card-row")] : [];
      if (!rows[i]) throw new Error("no row " + i);
      click(rows[i]);
    };
    await pick(1);
    const on = await until(async () => { const p = await props(["sid"]); return p.sid !== false && p.sid !== "no" && p.sid != null && p; }, 3000);
    await pick(0);
    const off = await until(async () => { const p = await props(["sid"]); return (p.sid === false || p.sid === "no") && p; }, 3000);
    return { ok: !!on && !!off, detail: `sid on=${JSON.stringify(on && on.sid)} off=${JSON.stringify(off && off.sid)}` };
  });

  await check("Info card opens with details", async () => {
    click("pb-info");
    const c = await until(() => card("info"), 2000);
    const txt = c ? c.textContent.replace(/\s+/g, " ").trim() : "";
    return { ok: !!c && txt.length > 20, detail: txt.slice(0, 300) || "no card" };
  });

  await check("More card sets the speed to 1.5×", async () => {
    click("pb-more");
    const c = await until(() => card("more"), 2000);
    if (!c) return { ok: false, detail: "More card did not open" };
    const chip = [...c.querySelectorAll(".pb-chip")].find((b) => /^1[.,]5/.test(b.textContent.trim()));
    if (!chip) return { ok: false, detail: "no 1.5 chip: " + [...c.querySelectorAll(".pb-chip")].map((b) => b.textContent).join("|") };
    click(chip);
    const s = await until(async () => { const s = await status(); return Math.abs(s.speed - 1.5) < 0.01 && s; }, 2500);
    // Put it back so later timing checks hold.
    await inv("player_mpv_command", { cmd: ["set_property", "speed", 1] }).catch(() => {});
    return { ok: !!s, detail: `speed=${(s || await status()).speed}` };
  });

  await check("Mute button mutes and unmutes", async () => {
    const a = (await status()).mute;
    click("pb-mute");
    const b = await until(async () => { const s = await status(); return s.mute !== a && s; }, 2500);
    // A person's second press, well inside the 1 s status tick (regression:
    // the bar still thought it was unmuted and sent "mute" again).
    await sleep(250);
    const icon = $("pb-mute")?.title;
    click("pb-mute");
    const c = await until(async () => { const s = await status(); return s.mute === a && s; }, 2500);
    return { ok: !!b && !!c, detail: `mute ${a} -> ${b ? b.mute : "unchanged"} -> ${c ? c.mute : "unchanged"}; button said "${icon}" before the second press` };
  });

  await check("volume slider sets mpv's volume", async () => {
    const v = $("pb-volume");
    const before = (await status()).volume;
    v.value = "42";
    v.dispatchEvent(new Event("input", { bubbles: true }));
    v.dispatchEvent(new Event("change", { bubbles: true }));
    const s = await until(async () => { const s = await status(); return Math.abs(s.volume - 42) < 1 && s; }, 2500);
    v.value = String(Math.round(before));
    v.dispatchEvent(new Event("input", { bubbles: true }));
    v.dispatchEvent(new Event("change", { bubbles: true }));
    return { ok: !!s, detail: `volume ${before} -> ${(s || await status()).volume} (want 42)` };
  });

  // A real press and release from GTK (test_pointer_click), not a script
  // event: a slider the pointer can't reach passed the check above.
  const realClick = async (el, frac) => {
    const r = el.getBoundingClientRect();
    const x = r.left + r.width * frac, y = r.top + r.height / 2;
    const hit = document.elementFromPoint(x, y);
    await inv("test_pointer_click", { x, y });
    return { r, hit: hit ? (hit.id || hit.className || hit.tagName) : "nothing" };
  };

  await check("a real click on the seek bar seeks (proves the click hook)", async () => {
    const { hit } = await realClick($("pb-range"), 0.75);
    const s = await until(async () => { const s = await status(); return Math.abs(s.position - 45) < 4 && s; }, 3000);
    return { ok: !!s, detail: `hit=${hit} position=${(s || await status()).position.toFixed(1)} (want ~45)` };
  });

  const clickVolume = async (label) => {
    const v = $("pb-volume");
    const before = (await status()).volume;
    const { r, hit } = await realClick(v, 0.25);
    const want = 0.25 * Number(v.max);
    const s = await until(async () => { const s = await status(); return Math.abs(s.volume - want) < 12 && s; }, 3000);
    const after = (s || await status()).volume;
    return { ok: !!s, detail: `${label}: slider ${Math.round(r.width)}x${Math.round(r.height)} at ${Math.round(r.left)},${Math.round(r.top)}, hit=${hit}, pointer-events=${getComputedStyle(v).pointerEvents}, volume ${before} -> ${after} (want ~${Math.round(want)})` };
  };

  await check("a real click on the volume slider sets the volume", () => clickVolume("film"));

  // The bar as it is for a Live TV channel with a programme guide.
  await check("a real click on the volume slider works on a live channel with a guide", async () => {
    await inv("player_mpv_command", { cmd: ["set_property", "volume", 100] });
    await sleep(1200);
    const bar = $("player-bar");
    const had = bar.className;
    bar.classList.add("live", "live-prog");
    try { return await clickVolume("live-prog"); } finally { bar.className = had; }
  });

  await check("Fullscreen button enters and Esc leaves", async () => {
    const h0 = window.innerHeight;
    click("pb-fullscreen");
    const on = await until(() => document.body.classList.contains("video-fs"), 3000);
    await sleep(800);
    const h1 = window.innerHeight;
    document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", code: "Escape", bubbles: true }));
    const off = await until(() => !document.body.classList.contains("video-fs"), 3000);
    await sleep(800);
    return { ok: !!on && !!off && h1 >= h0, detail: `video-fs on=${!!on} off=${!!off} innerHeight ${h0} -> ${h1} -> ${window.innerHeight}` };
  });

  await check("Picture in picture turns on and off", async () => {
    click("pb-pip");
    const on = await until(() => $("pb-pip")?.getAttribute("aria-pressed") === "true", 3000);
    await sleep(1200);
    const s = await status();
    click("pb-pip");
    const off = await until(() => $("pb-pip")?.getAttribute("aria-pressed") === "false", 3000);
    await sleep(800);
    return { ok: !!on && !!off && s.active, detail: `pip on=${!!on} off=${!!off} still playing in pip=${s.active && !s.paused}` };
  });

  await check("still playing after all that", async () => {
    const a = await status(); await sleep(1500); const b = await status();
    return { ok: b.active && b.position > a.position, detail: `${a.position.toFixed(2)} -> ${b.position.toFixed(2)} paused=${b.paused}` };
  });

  await check("Stop button ends playback and hides the bar", async () => {
    click("pb-stop");
    const gone = await until(async () => { const s = await status(); return !s.active && $("player-bar").classList.contains("hidden"); }, 4000);
    return { ok: !!gone, detail: `active=${(await status()).active} bar hidden=${$("player-bar").classList.contains("hidden")}` };
  });

  await check("no page errors or error toasts", async () => {
    const bad = errors.concat(toasts.filter((t) => /error/.test(t)));
    return { ok: bad.length === 0, detail: bad.length ? bad.join(" | ") : `none (${toasts.length} toasts: ${toasts.join(" | ")})` };
  });

  send({ kind: "done", n });
})().catch((e) => { new Image().src = "http://127.0.0.1:__PORT__/?m=" + encodeURIComponent(JSON.stringify({ kind: "fatal", detail: String(e && e.stack || e) })); });
"""


def make_clip(d: Path) -> Path:
    srt = d / "subs.srt"
    srt.write_text("".join(
        f"{i + 1}\n00:00:{i * 5:02d},000 --> 00:00:{i * 5 + 4:02d},000\nSubtitle line {i + 1}\n\n"
        for i in range(11)))
    meta = d / "chapters.txt"
    meta.write_text(";FFMETADATA1\n" + "".join(
        f"[CHAPTER]\nTIMEBASE=1/1000\nSTART={s * 1000}\nEND={e * 1000}\ntitle={t}\n"
        for s, e, t in [(0, 20, "Opening"), (20, 40, "Middle"), (40, 60, "Ending")]))
    out = d / "clip.mkv"
    subprocess.run([
        "ffmpeg", "-loglevel", "error", "-y",
        "-f", "lavfi", "-i", "testsrc2=size=1280x720:rate=30:duration=60",
        "-f", "lavfi", "-i", "sine=frequency=440:duration=60",
        "-f", "lavfi", "-i", "sine=frequency=880:duration=60",
        "-i", str(srt), "-i", str(meta),
        "-map", "0:v", "-map", "1:a", "-map", "2:a", "-map", "3:s", "-map_metadata", "4", "-map_chapters", "4",
        "-c:v", "libx264", "-preset", "veryfast", "-pix_fmt", "yuv420p",
        "-c:a", "aac", "-c:s", "srt",
        "-metadata:s:a:0", "language=eng", "-metadata:s:a:0", "title=English 440",
        "-metadata:s:a:1", "language=fra", "-metadata:s:a:1", "title=French 880",
        "-metadata:s:s:0", "language=eng",
        str(out),
    ], check=True)
    return out


def muted_config(d: Path) -> Path:
    cfg = d / "mpv-config"
    shutil.copytree(LINUX / "src-tauri" / "mpv-config", cfg)
    with open(cfg / "mpv.conf", "a") as f:
        f.write("\nmute=yes\n")
    return cfg


class Receiver(http.server.BaseHTTPRequestHandler):
    messages: list = []
    done = threading.Event()

    def do_GET(self):
        q = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
        for m in q.get("m", []):
            try:
                msg = json.loads(m)
            except ValueError:
                continue
            Receiver.messages.append(msg)
            if msg.get("kind") == "check":
                mark = "PASS" if msg["ok"] else "FAIL"
                print(f"  {mark}  {msg['name']}  ({msg['detail']})", flush=True)
            elif msg.get("kind") in ("done", "fatal"):
                if msg.get("kind") == "fatal":
                    print("  FATAL", msg.get("detail"), flush=True)
                Receiver.done.set()
        self.send_response(204)
        self.end_headers()

    def log_message(self, *a):
        pass


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--binary", default=str(LINUX / "src-tauri/target/release/aquarium"))
    ap.add_argument("--keep", action="store_true", help="keep the temp folder")
    ap.add_argument("--report", default=str(HERE / "latest-report.md"))
    args = ap.parse_args()

    binary = Path(args.binary)
    if not binary.exists():
        print(f"no binary at {binary}; run `npx tauri build --no-bundle` first", file=sys.stderr)
        return 2
    for tool in ("ffmpeg",):
        if not shutil.which(tool):
            print(f"{tool} is required", file=sys.stderr)
            return 2
    if not (os.environ.get("WAYLAND_DISPLAY") or os.environ.get("DISPLAY")):
        print("needs a desktop session (WAYLAND_DISPLAY or DISPLAY)", file=sys.stderr)
        return 2

    tmp = Path(tempfile.mkdtemp(prefix="aquarium-e2e-"))
    print(f"making the test clip in {tmp}", flush=True)
    clip = make_clip(tmp)
    cfg = muted_config(tmp)

    srv = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Receiver)
    threading.Thread(target=srv.serve_forever, daemon=True).start()

    env = dict(os.environ)
    env.update({
        "AQUARIUM_TEST_PLAY": str(clip),
        "AQUARIUM_MPV_CONFIG": str(cfg),
        "AQUARIUM_TEST_EVAL": CHECKS_JS.replace("__PORT__", str(PORT)),
        "AQUARIUM_SURFACE_TEST": "1",
        "AQUARIUM_TEST_POINTER": "1",
        "AQUARIUM_TEST_RESIZE": "1",
    })
    log_path = tmp / "app-stderr.log"
    print(f"starting {binary}", flush=True)
    started = time.time()
    with open(log_path, "w") as log:
        proc = subprocess.Popen([str(binary)], env=env, stdout=log, stderr=subprocess.STDOUT)
    try:
        finished = Receiver.done.wait(TIMEOUT_S)
        crashed = proc.poll()
    finally:
        if proc.poll() is None:
            proc.send_signal(signal.SIGTERM)
            try:
                proc.wait(10)
            except subprocess.TimeoutExpired:
                proc.kill()
        srv.shutdown()

    elapsed = time.time() - started
    log_text = log_path.read_text(errors="replace")
    checks = [m for m in Receiver.messages if m.get("kind") == "check"]
    fatal = [m for m in Receiver.messages if m.get("kind") == "fatal"]
    panics = [l for l in log_text.splitlines() if "panicked" in l]
    failed = [c for c in checks if not c["ok"]]
    problems = []
    if not finished:
        problems.append(f"the page never reported done within {TIMEOUT_S} s"
                        + (f" (the app exited with {crashed})" if crashed is not None else ""))
    if fatal:
        problems.append("the check script threw: " + fatal[0].get("detail", ""))
    if panics:
        problems.append("Rust panics: " + " / ".join(panics[:3]))

    lines = [
        "# Linux playback end-to-end",
        "",
        f"Run {time.strftime('%Y-%m-%d %H:%M')}, {elapsed:.0f} s, binary `{binary}` "
        f"(built {time.strftime('%Y-%m-%d %H:%M', time.localtime(binary.stat().st_mtime))}).",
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
    tail = [l for l in log_text.splitlines() if "aquarium" in l.lower() or "error" in l.lower()][-40:]
    lines += ["", "## App output (last lines mentioning aquarium or error)", "", "```", *tail, "```", ""]
    Path(args.report).write_text("\n".join(lines))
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
