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
  4. starts it once more on a longer clip with AQUARIUM_TEST_SEQUENCE handing
     the picture over to a second player five times, and reads from the app's
     own log how far apart the two were and how long any frame was held;
  5. writes tests/e2e/latest-report.md and exits non-zero on any failure.

It plays local files only: nothing is sent to a Jellyfin server and no
playback progress is written. The app runs in a throwaway HOME with its own
D-Bus session, so your own profile, downloads and keyring are not touched. It
opens a window on the desktop for about two minutes. Build first (`npx tauri build --no-bundle`); a plain `cargo build` has
no custom-protocol feature and the page never loads.

    python3 -I tests/e2e/playback.py [--binary PATH] [--keep] [--only controls|handover]
                                         [--backend gl|x11]

--backend runs it on the GtkGLArea path, on this desktop's Wayland (gl) or
through Xwayland (x11), in place of the video thread's subsurface.
"""
from __future__ import annotations

import argparse
import http.server
import json
import os
import re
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

# What puts the app on each video backend, and what it then says it is on.
BACKENDS = {
    None: ({}, None),
    "gl": ({"AQUARIUM_VIDEO_BACKEND": "gl"}, "video backend: GtkGLArea (AQUARIUM_VIDEO_BACKEND=gl)"),
    "x11": ({"GDK_BACKEND": "x11"}, "video backend: GtkGLArea (GdkX11Display session)"),
}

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

  // On a first run the page can still be starting when the hook plays the clip
  // (2 s in), and miss the track list. A change of track says it again.
  await inv("player_set_track", { kind: "sub", track: "no" });
  await sleep(300);
  await inv("player_set_track", { kind: "sub", track: 1 });
  await sleep(300);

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


# The page side of the hand-over run: watches while the test sequence swaps.
HANDOVERS = 5
HANDOVER_JS = r"""
(async () => {
  const send = (o) => { new Image().src = "http://127.0.0.1:__PORT__/?m=" + encodeURIComponent(JSON.stringify(o)); };
  const T = window.__TAURI_INTERNALS__;
  const events = [];
  await T.invoke("plugin:event|listen", {
    event: "player-handover", target: { kind: "Any" },
    handler: T.transformCallback((e) => events.push(e.payload)),
  });
  const made = () => events.filter((e) => e.phase === "made");
  const seen = [];
  const end = Date.now() + 80000;
  let after = 0;
  // Two seconds past the last swap, so that one is watched too.
  while (Date.now() < end && !(after && Date.now() > after)) {
    const s = await T.invoke("player_status");
    if (s.active) {
      const core = await T.invoke("player_get_properties", { names: ["mute"] });
      seen.push({ t: Date.now(), pos: s.position, paused: s.paused, mute: core.mute });
    }
    if (!after && made().length >= __WANT__) after = Date.now() + 2000;
    await new Promise((r) => setTimeout(r, 200));
  }
  let stood = 0, back = 0, from = seen[0];
  for (const s of seen) {
    back = Math.max(back, from.pos - s.pos);
    if (s.pos > from.pos) from = s;
    stood = Math.max(stood, s.t - from.t);
  }
  const first = seen[0], last = seen[seen.length - 1];
  const drift = (last.pos - first.pos) - (last.t - first.t) / 1000;
  send({ kind: "check", name: `hand-over: ${made().length} of __WANT__ swaps announced to the page`,
    ok: made().length === __WANT__ && events.filter((e) => e.phase === "lined-up").length === __WANT__,
    detail: JSON.stringify(events) });
  send({ kind: "check", name: "hand-over: the bar's position kept advancing",
    ok: stood < 700 && back < 0.2 && Math.abs(drift) < 1 && !seen.some((s) => s.paused),
    detail: `${first.pos.toFixed(2)} -> ${last.pos.toFixed(2)} over ${((last.t - first.t) / 1000).toFixed(1)} s, longest without moving ${stood} ms, furthest back ${back.toFixed(3)} s` });
  // The config mutes every core here, so a swap that lost the mute would show.
  const loud = seen.filter((s) => s.mute !== "yes").length;
  send({ kind: "check", name: "hand-over: the mute was carried across", ok: loud === 0,
    detail: `${seen.length - loud} of ${seen.length} looks muted` });
  setTimeout(() => send({ kind: "done" }), 500);
})().catch((e) => { new Image().src = "http://127.0.0.1:__PORT__/?m=" + encodeURIComponent(JSON.stringify({ kind: "fatal", detail: String(e && e.stack || e) })); });
"""


def handover_checks(debug_log: str, app_log: str) -> list[dict]:
    """The swaps as the app logged them.

    The compositor stops releasing buffers for some 100 ms every 10 s on GNOME,
    hand-over or not (the app logs "swap took"; on the GLArea, where it stops
    GTK's frame clock, "GTK took"). A long frame within a second of one of those
    is not held against the swap, but is named."""
    apart = [int(m) for m in re.findall(r"hand-over: changed with .*?\((-?\d+) ms apart\)", debug_log)]
    gaps = [tuple(map(float, m)) for m in re.findall(
        r"swap gaps: longest in the second before ([\d.]+) ms, across the change ([\d.]+) ms, in the second after ([\d.]+) ms",
        debug_log)]
    swaps = [int(m) for m in re.findall(r"swapped to the standby.*\(at (\d+)\)", app_log)]
    stalls = [int(m) for m in re.findall(
        r"(?:video thread: swap took|GLArea: GTK took) \d+ ms.*?\(at (\d+)\)", app_log)]
    said, held = [], len(gaps) != HANDOVERS or len(swaps) != HANDOVERS
    for g, at in zip(gaps, swaps):
        stalled = any(abs(t - at) <= 1100 for t in stalls)
        held = held or (max(g) > 100 and not stalled)
        said.append("/".join(f"{x:.0f}" for x in g) + (" (the compositor stalled)" if stalled else ""))
    return [
        {"name": "hand-over: the two streams were on the same moment (under 120 ms apart)",
         "ok": len(apart) == HANDOVERS and all(abs(a) < 120 for a in apart),
         "detail": f"{apart} ms apart"},
        {"name": "hand-over: no frame was held over 100 ms within a second of a swap",
         "ok": not held,
         "detail": "before/across/after, ms: " + ", ".join(said)},
    ]


def make_clip(d: Path, name: str = "clip.mkv", seconds: int = 60) -> Path:
    srt = d / "subs.srt"
    srt.write_text("".join(
        f"{i + 1}\n00:00:{i * 5:02d},000 --> 00:00:{i * 5 + 4:02d},000\nSubtitle line {i + 1}\n\n"
        for i in range(11)))
    meta = d / "chapters.txt"
    meta.write_text(";FFMETADATA1\n" + "".join(
        f"[CHAPTER]\nTIMEBASE=1/1000\nSTART={s * 1000}\nEND={e * 1000}\ntitle={t}\n"
        for s, e, t in [(0, 20, "Opening"), (20, 40, "Middle"), (40, 60, "Ending")]))
    out = d / name
    subprocess.run([
        "ffmpeg", "-loglevel", "error", "-y",
        "-f", "lavfi", "-i", f"testsrc2=size=1280x720:rate=30:duration={seconds}",
        "-f", "lavfi", "-i", f"sine=frequency=440:duration={seconds}",
        "-f", "lavfi", "-i", f"sine=frequency=880:duration={seconds}",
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
    # First, not last: the file ends inside a [profile] section, where the line
    # would belong to a profile that is hardly ever on.
    conf = cfg / "mpv.conf"
    conf.write_text("mute=yes\n" + conf.read_text())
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


# A session bus that starts nothing by itself. With the desktop's own service
# files, the first question to the settings portal or the keyring starts one in
# the empty session and waits seconds for it, and the page, held up by that, is
# not yet listening when the clip's tracks are announced.
BUS_CONFIG = """<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <type>session</type>
  <listen>unix:tmpdir=/tmp</listen>
  <auth>EXTERNAL</auth>
  <policy context="default">
    <allow send_destination="*" eavesdrop="true"/>
    <allow eavesdrop="true"/>
    <allow own="*"/>
  </policy>
</busconfig>
"""


def run_app(binary: Path, tmp: Path, name: str, extra: dict, backend: str | None = None) -> dict:
    """Start the app in a home of its own, wait for its page to say it is done,
    and end it. What it said, printed and logged."""
    Receiver.messages = []
    Receiver.done.clear()
    home = tmp / f"home-{name}"
    for sub in (".config", ".local/share", ".cache"):
        (home / sub).mkdir(parents=True)
    env = {k: v for k, v in os.environ.items() if not k.startswith(("AQUARIUM_", "DBUS_SESSION"))}
    env.update({
        "HOME": str(home),
        "XDG_CONFIG_HOME": str(home / ".config"),
        "XDG_DATA_HOME": str(home / ".local/share"),
        "XDG_CACHE_HOME": str(home / ".cache"),
        "AQUARIUM_MPV_CONFIG": str(tmp / "mpv-config"),
        "AQUARIUM_SURFACE_TEST": "1",
        **BACKENDS[backend][0],
        **extra,
    })
    bus = tmp / "bus.conf"
    bus.write_text(BUS_CONFIG)
    log_path = tmp / f"app-{name}.log"
    print(f"starting {binary} ({name})", flush=True)
    with open(log_path, "w") as log:
        # A group of its own, so that the bus and the app end together.
        proc = subprocess.Popen(["dbus-run-session", f"--config-file={bus}", "--", str(binary)], env=env, stdout=log,
                                stderr=subprocess.STDOUT, start_new_session=True)
    try:
        finished = Receiver.done.wait(TIMEOUT_S)
        crashed = proc.poll()
    finally:
        if proc.poll() is None:
            os.killpg(proc.pid, signal.SIGTERM)
            try:
                proc.wait(10)
            except subprocess.TimeoutExpired:
                os.killpg(proc.pid, signal.SIGKILL)
    log_text = log_path.read_text(errors="replace")
    debug = home / ".local/share/aquarium/debug.log"
    fatal = [m for m in Receiver.messages if m.get("kind") == "fatal"]
    panics = [l for l in log_text.splitlines() if "panicked" in l]
    problems = []
    says = BACKENDS[backend][1]
    if says and says not in log_text:
        problems.append(f"{name}: the app did not say \"{says}\"")
    if not finished:
        problems.append(f"{name}: the page never reported done within {TIMEOUT_S} s"
                        + (f" (the app exited with {crashed})" if crashed is not None else ""))
    if fatal:
        problems.append(f"{name}: the check script threw: " + fatal[0].get("detail", ""))
    if panics:
        problems.append(f"{name}: Rust panics: " + " / ".join(panics[:3]))
    return {
        "checks": [m for m in Receiver.messages if m.get("kind") == "check"],
        "problems": problems,
        "log": log_text,
        "debug": debug.read_text(errors="replace") if debug.exists() else "",
    }


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--binary", default=str(LINUX / "src-tauri/target/release/aquarium"))
    ap.add_argument("--keep", action="store_true", help="keep the temp folder")
    ap.add_argument("--only", choices=("controls", "handover"), help="one of the two runs")
    ap.add_argument("--backend", choices=("gl", "x11"), help="the GtkGLArea path, on Wayland or through Xwayland")
    ap.add_argument("--report", default=str(HERE / "latest-report.md"))
    args = ap.parse_args()

    binary = Path(args.binary)
    if not binary.exists():
        print(f"no binary at {binary}; run `npx tauri build --no-bundle` first", file=sys.stderr)
        return 2
    for tool in ("ffmpeg", "dbus-run-session"):
        if not shutil.which(tool):
            print(f"{tool} is required", file=sys.stderr)
            return 2
    if not (os.environ.get("WAYLAND_DISPLAY") or os.environ.get("DISPLAY")):
        print("needs a desktop session (WAYLAND_DISPLAY or DISPLAY)", file=sys.stderr)
        return 2

    tmp = Path(tempfile.mkdtemp(prefix="aquarium-e2e-"))
    muted_config(tmp)
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Receiver)
    threading.Thread(target=srv.serve_forever, daemon=True).start()

    started = time.time()
    runs = []
    try:
        if args.only != "handover":
            print(f"making the test clip in {tmp}", flush=True)
            runs.append(run_app(binary, tmp, "controls", {
                "AQUARIUM_TEST_PLAY": str(make_clip(tmp)),
                "AQUARIUM_TEST_EVAL": CHECKS_JS.replace("__PORT__", str(PORT)),
                "AQUARIUM_TEST_POINTER": "1",
                "AQUARIUM_TEST_RESIZE": "1",
            }, args.backend))
        if args.only != "controls":
            # Each swap is made 8 s after it is asked for; the clip leaves the
            # last one room to hold what a climb has to.
            steps = ",".join(f"{8 + 11 * i}:handover" for i in range(HANDOVERS))
            run = run_app(binary, tmp, "handover", {
                "AQUARIUM_TEST_PLAY": str(make_clip(tmp, "long.mkv", 100)),
                "AQUARIUM_TEST_SEQUENCE": steps,
                "AQUARIUM_TEST_EVAL": HANDOVER_JS.replace("__PORT__", str(PORT)).replace("__WANT__", str(HANDOVERS)),
            }, args.backend)
            for c in handover_checks(run["debug"], run["log"]):
                print(f"  {'PASS' if c['ok'] else 'FAIL'}  {c['name']}  ({c['detail']})", flush=True)
                run["checks"].append(c)
            runs.append(run)
    finally:
        srv.shutdown()

    elapsed = time.time() - started
    checks = [c for run in runs for c in run["checks"]]
    problems = [p for run in runs for p in run["problems"]]
    log_text = "\n".join(run["log"] for run in runs)
    failed = [c for c in checks if not c["ok"]]

    lines = [
        "# Linux playback end-to-end",
        "",
        f"Run {time.strftime('%Y-%m-%d %H:%M')}, {elapsed:.0f} s, backend {args.backend or 'as the app chooses'}, binary `{binary}` "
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
