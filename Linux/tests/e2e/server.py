#!/usr/bin/env python3
"""End-to-end against the QA server: the real app, signed in, clicking through.

playback.py plays a local file and so can't reach anything that needs a
server item. This drives the release binary against the local QA Jellyfin
(127.0.0.1:8196, see Linux/TESTING.md "The QA server") the way a person
would, and reads each answer back from the page or the backend:

  sign in through the login screen, the first-run intro and Skip Setup, Home,
  a library from the sidebar, a film's page, search, playing a film from its
  page (bar, Quality card, the play reported to the server), a series' page,
  a Live TV channel, the music Listen Now and Library pages and a song
  playing in the mini player, Settings' modes, the audio sync test, the pages
  and the player at half and quarter tile sizes, and a library opened in a
  second window.

The fixture libraries are generated test patterns. The "Open Movies" library
is real content: Blender's open movies (Big Buck Bunny, Elephants Dream,
Sintel), the films the Jellyfin demo server carries, with their real TMDB
details, posters and backdrops (`build/get-open-movies.sh` in the QA folder
fetches them from the Internet Archive). Those checks open the library, a
film's page, search for one, and play Big Buck Bunny's real picture and
sound, seeking through it; then have Auto step it down a rung and up again,
each by a swap between two players (`test_auto_move`).

It runs in a throwaway home: its own HOME and XDG folders and its own D-Bus
session (`dbus-run-session`), so the token goes to a file there rather than
the desktop keyring, and none of your own config, cache, downloads or window
positions are read or written. The account is `suite-linux` from the QA
folder's suite-accounts.txt (or AQUARIUM_QA_USER / AQUARIUM_QA_PASSWORD); it
writes play history to that account on the QA server only. mpv is muted.

Build first (`npx tauri build --no-bundle`), start the server
(`~/.local/share/AquariumQA/build/qa-server.sh start`), then:

    python3 -I tests/e2e/server.py [--binary PATH] [--keep] [--only NAME,...]

It opens a window (and a second one) on the desktop for about two minutes.
The report is tests/e2e/latest-server-report.md (not committed); the exit
code is non-zero on any failure, and 2 when it can't run here.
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
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
LINUX = HERE.parent.parent
PORT = 8766
TIMEOUT_S = 300
SERVER = os.environ.get("AQUARIUM_QA_SERVER", "http://127.0.0.1:8196")


def qa_dir() -> Path:
    if os.environ.get("AQUARIUM_QA_DIR"):
        return Path(os.environ["AQUARIUM_QA_DIR"])
    data = os.environ.get("XDG_DATA_HOME") or str(Path.home() / ".local/share")
    return Path(data) / "AquariumQA"


def account() -> tuple[str, str] | None:
    if os.environ.get("AQUARIUM_QA_USER"):
        return os.environ["AQUARIUM_QA_USER"], os.environ.get("AQUARIUM_QA_PASSWORD", "")
    f = qa_dir() / "suite-accounts.txt"
    if not f.exists():
        return None
    for line in f.read_text().splitlines():
        name, sep, pw = line.strip().partition("=")
        if sep and name == "suite-linux":
            return name, pw
    return None


# The page side. Runs 4 s after start, on the login screen of a fresh home.
CHECKS_JS = r"""
(async () => {
  const PORT = __PORT__;
  const CFG = __CFG__;
  const send = (o) => { new Image().src = `http://127.0.0.1:${PORT}/?m=` + encodeURIComponent(JSON.stringify(o)); };
  const errors = [];
  window.addEventListener("error", (e) => errors.push("error: " + (e.message || e)));
  window.addEventListener("unhandledrejection", (e) => errors.push("rejection: " + String(e.reason && (e.reason.message || e.reason))));
  const toasts = [];
  const watchToasts = () => {
    const tr = document.getElementById("toasts");
    if (tr && !tr.__watched) {
      tr.__watched = true;
      new MutationObserver((ms) => ms.forEach((m) => m.addedNodes.forEach((n) => {
        if (n.nodeType === 1) toasts.push((n.className || "") + ": " + n.textContent);
      }))).observe(tr, { childList: true, subtree: true });
    }
  };
  watchToasts();

  const inv = (cmd, args) => window.__TAURI_INTERNALS__.invoke(cmd, args || {});
  // jf_request answers {status, body}.
  const jf = async (path) => (await inv("jf_request", { path })).body;
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const $ = (id) => document.getElementById(id);
  const $$ = (sel, root) => [...(root || document).querySelectorAll(sel)];
  const text = (e) => (e && e.textContent || "").replace(/\s+/g, " ").trim();
  const click = (e) => {
    if (!e) throw new Error("nothing to click");
    e.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, detail: 1 }));
  };
  const type = (input, value) => {
    input.focus();
    input.value = value;
    input.dispatchEvent(new Event("input", { bubbles: true }));
    input.dispatchEvent(new Event("change", { bubbles: true }));
  };
  const until = async (fn, ms = 8000, step = 150) => {
    const end = Date.now() + ms;
    let last;
    while (Date.now() < end) {
      try { last = await fn(); if (last) return last; } catch (e) { last = undefined; }
      await sleep(step);
    }
    return last;
  };
  const button = (label, root) => $$("button", root).find((b) => text(b) === label || b.getAttribute("aria-label") === label);
  const go = async (hash, ready, ms = 10000) => {
    location.hash = hash;
    return until(ready, ms);
  };
  const cards = () => $$("#content .card:not(.skeleton)");
  const errorToasts = () => toasts.filter((t) => /error/.test(t));
  // Whether the receiver has had a message of this kind (from another window):
  // an image that loads when it has, and fails when it hasn't.
  const seen = (kind) => new Promise((resolve) => {
    const img = new Image();
    img.onload = () => resolve(true);
    img.onerror = () => resolve(false);
    img.src = `http://127.0.0.1:${PORT}/seen?kind=${kind}&t=${Date.now()}`;
  });
  const want = new Set(CFG.only || []);
  let n = 0;
  const check = async (name, fn) => {
    if (want.size && ![...want].some((w) => name.toLowerCase().includes(w.toLowerCase()))) return;
    const t0 = Date.now();
    let ok = false, detail = "";
    const toastsBefore = errorToasts().length;
    try {
      const r = await fn();
      ok = r === true || (r && r.ok === true);
      detail = typeof r === "object" && r ? (r.detail ?? JSON.stringify(r)) : String(r);
    } catch (e) {
      detail = "threw: " + (e && e.stack ? e.stack.split("\n").slice(0, 2).join(" ") : String(e));
    }
    const newToasts = errorToasts().slice(toastsBefore);
    if (newToasts.length) { ok = false; detail += " | error toast: " + newToasts.join(" / "); }
    send({ kind: "check", i: n++, name, ok, detail: String(detail).slice(0, 700), ms: Date.now() - t0 });
    (document.activeElement || document.body).dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
    await sleep(250);
  };
  const playerStopped = async () => {
    await inv("player_stop").catch(() => {});
    return until(async () => !(await inv("player_status")).active, 8000);
  };

  send({ kind: "hello", hash: location.hash });

  // ------------------------------------------------------------ sign in
  await check("login: the server address step takes the QA server, after the unencrypted warning", async () => {
    const input = await until(() => $$("input").find((i) => i.placeholder === "jellyfin.example.com"), 15000);
    if (!input) return { ok: false, detail: "no address field; hash=" + location.hash + " body=" + text(document.body).slice(0, 200) };
    type(input, CFG.server);
    click(button("Connect"));
    const warn = await until(() => button("Connect anyway"), 10000);
    if (!warn) return { ok: false, detail: "no unencrypted warning: " + text(document.querySelector(".login-card, form")).slice(0, 200) };
    click(warn);
    const user = await until(() => $$("input").find((i) => i.placeholder === "Username"), 10000);
    return { ok: !!user, detail: `warning="${text(document.querySelector(".login-warning")).slice(0, 60)}…" username field=${!!user}` };
  });

  await check("login: signing in as the suite account opens the app", async () => {
    const user = $$("input").find((i) => i.placeholder === "Username");
    const pass = $$("input").find((i) => i.placeholder === "Password");
    type(user, CFG.user);
    type(pass, CFG.password);
    click(button("Sign in"));
    const nav = await until(() => $$("#nav .nav-item").length > 2, 20000);
    watchToasts();
    return { ok: !!nav, detail: `sidebar rows=${$$("#nav .nav-item").length} hash=${location.hash}` };
  });

  // ------------------------------------------------------------ first run
  await check("intro: a newcomer gets the first-run intro, and Skip Setup closes it", async () => {
    const intro = await until(() => $("intro"), 8000);
    if (!intro) return { ok: false, detail: "no #intro" };
    const title = text(intro.querySelector("h2, h1"));
    const step = text(intro.querySelector(".intro-step, .intro-count"));
    click(button("Skip Setup", intro));
    const gone = await until(() => !$("intro"), 4000);
    const cfg = await inv("config_load").catch(() => null);
    return { ok: !!gone && /Aquarium/.test(title), detail: `title="${title}" step="${step}" closed=${!!gone} intro_done=${cfg && cfg.intro_done}` };
  });

  // ------------------------------------------------------------ browsing
  await check("home: shelves fill with the server's items", async () => {
    const ok = await go("#/home", () => cards().length >= 4, 15000);
    const shelves = $$("#content h2, #content .shelf-title").map(text).slice(0, 6);
    return { ok: !!ok, detail: `cards=${cards().length} shelves=${JSON.stringify(shelves)}` };
  });

  await check("sidebar: lists the QA libraries", async () => {
    const labels = $$("#nav .nav-item").map(text);
    const has = ["Fixture Films", "Fixture Shows", "Movies"].filter((l) => labels.includes(l));
    // The music library's own row is named for it, beside Listen Now.
    const music = labels.includes("Music") && !labels.includes("Library");
    return { ok: has.length === 3 && music, detail: JSON.stringify(labels) };
  });

  await check("library: Fixture Films from the sidebar shows its films", async () => {
    const row = $$("#nav .nav-item").find((b) => text(b) === "Fixture Films");
    click(row);
    const ok = await until(() => cards().some((c) => (c.getAttribute("aria-label") || "").startsWith("FX Rated G")), 15000);
    return { ok: !!ok && location.hash.startsWith("#/lib/"), detail: `hash=${location.hash} cards=${cards().length}` };
  });

  await check("detail: a film's page has its title, year and Play", async () => {
    const id = CFG.fixtures["film.rated_g"];
    const ok = await go(`#/item/${id}`, () => /FX Rated G/.test(text($("content"))) && button("Play"), 15000);
    const h = text(document.querySelector("#content h1"));
    return { ok: !!ok && h.includes("FX Rated G") && text($("content")).includes("2020"), detail: `h1="${h}" play=${!!button("Play")}` };
  });

  await check("search: a term finds the matching films", async () => {
    const ok = await go("#/search/" + encodeURIComponent("FX Rated"), () => cards().filter((c) => /FX Rated/.test(c.getAttribute("aria-label") || "")).length >= 3, 15000);
    return { ok: !!ok, detail: `cards=${cards().map((c) => c.getAttribute("aria-label")).slice(0, 6).join(" ; ")}` };
  });

  await check("series: a show's page lists its episodes", async () => {
    const id = CFG.fixtures["show.short"];
    const ok = await go(`#/item/${id}`, () => /FX Short Show/.test(text($("content"))) && $$("#content .episode, #content .ep-row, #content [data-item-id]").length > 0, 15000);
    return { ok: !!ok, detail: `h1="${text(document.querySelector("#content h1"))}" episode rows=${$$("#content .episode, #content .ep-row, #content [data-item-id]").length}` };
  });

  // ------------------------------------------------------------ playback
  await check("play: Play on a film's page starts it in the bar, and the server hears of it", async () => {
    const id = CFG.fixtures["film.rated_g"];
    const before = await jf(`/Items/${id}?userId=${CFG.userId}`).catch(() => null);
    // The page before (a series) has a Play of its own: wait for this film's.
    const ready = await go(`#/item/${id}`, () => text(document.querySelector("#content h1")) === "FX Rated G" && button("Play"), 15000);
    if (!ready) return { ok: false, detail: "the film's page never drew: h1=" + text(document.querySelector("#content h1")) };
    click(button("Play"));
    const st = await until(async () => { const s = await inv("player_status"); return s.active && s.duration > 0 && s; }, 20000);
    const title = text($("pb-title"));
    await sleep(3000);
    const sessions = await jf("/Sessions").catch(() => []);
    const mine = (Array.isArray(sessions) ? sessions : []).find((s) => s.NowPlayingItem && s.NowPlayingItem.Id === id);
    const quality = $("pb-quality");
    click(quality);
    const qcard = await until(() => document.querySelector('#player-cards [data-card~="quality"]'), 4000);
    const qrows = qcard ? $$(".pb-card-row", qcard).map(text).slice(0, 5) : [];
    await playerStopped();
    const after = await until(async () => {
      const a = await jf(`/Items/${id}?userId=${CFG.userId}`);
      const was = before && before.UserData && before.UserData.LastPlayedDate;
      return a.UserData && a.UserData.LastPlayedDate && a.UserData.LastPlayedDate !== was && a;
    }, 8000);
    return {
      ok: !!st && Math.abs(st.duration - 20) < 2 && /FX Rated G/.test(title) && !!mine && qrows.length > 0 && !!after,
      detail: `duration=${st && st.duration} title="${title}" server session=${!!mine} quality rows=${JSON.stringify(qrows)} last played=${after && after.UserData.LastPlayedDate}`,
    };
  });

  await check("live tv: a channel plays live", async () => {
    // With guide data the page is a grid whose channel cells are buttons; with
    // none, a list whose rows have a Watch button. Either will do.
    const pick = () => {
      const cell = $$("#content .guide-ch").find((b) => /QA Channel 1$/.test(text(b.querySelector(".guide-ch-name")) || text(b)));
      if (cell) return { el: cell, layout: "guide" };
      const row = $$("#content .channel-row").find((r) => /QA Channel 1$/.test(text(r.querySelector("h4"))));
      if (row && row.querySelector("button")) return { el: row.querySelector("button"), layout: "list" };
      return null;
    };
    const found = await go("#/livetv", pick, 20000);
    if (!found) return { ok: false, detail: "no QA Channel 1 on the page: " + text($("content")).slice(0, 200) };
    click(found.el);
    const st = await until(async () => { const s = await inv("player_status"); return s.active && s; }, 30000);
    const title = (await until(() => /QA Channel 1/.test(text($("pb-title"))) && text($("pb-title")), 10000)) || text($("pb-title"));
    await playerStopped();
    return { ok: !!st && /QA Channel 1/.test(title), detail: `active=${!!(st && st.active)} title="${title}" layout=${found.layout}` };
  });

  // ------------------------------------------------------------ music
  await check("music: Listen Now and the Library's doors draw", async () => {
    const now = await go("#/music", () => $$("#content .mu-shelf, #content .mu-shelf-row, #content .card").length > 0, 15000);
    const lib = await go("#/music/library", () => document.querySelector("#content .mu-doors"), 15000);
    const doors = lib ? $$("#content .mu-doors a, #content .mu-doors button").map(text) : [];
    return { ok: !!now && !!lib, detail: `listen now=${!!now} doors=${JSON.stringify(doors)}` };
  });

  await check("music: a playlist's song plays in the mini player", async () => {
    const id = CFG.musicPlaylist;
    const ok = await go(`#/music/playlist/${id}`, () => $$("#content .mu-song").length >= 3, 15000);
    if (!ok) return { ok: false, detail: "songs=" + $$("#content .mu-song").length + " " + text($("content")).slice(0, 160) };
    click($$("#content .mu-song-play")[0]);
    const bar = await until(() => $("music-bar") && !$("music-bar").classList.contains("hidden") && text($("music-bar")), 15000);
    const st = await until(async () => { const s = await inv("audio_status"); return s && (s.playing || s.active || s.position > 0) && s; }, 10000);
    const shown = text($("music-bar")).slice(0, 80);
    await inv("audio_stop").catch(() => {});
    return { ok: !!bar && !!st, detail: `bar="${shown}" status=${JSON.stringify(st).slice(0, 120)}` };
  });

  // ------------------------------------------------------------ real films
  const OPEN = CFG.openMovies || {};
  const haveOpen = () => (Object.keys(OPEN).length === 3 ? null :
    { ok: false, detail: "no Open Movies library on the QA server; run build/get-open-movies.sh and build/setup.py in the QA folder" });
  // A film played before has Resume and Play from start instead of Play.
  const playFromStart = () => button("Play from start") || button("Play");
  const loadedImages = (root) => $$("img", root).filter((i) => i.complete && i.naturalWidth > 0);

  await check("open movies: the library shows the three films with their posters", async () => {
    const missing = haveOpen(); if (missing) return missing;
    const row = $$("#nav .nav-item").find((b) => text(b) === "Open Movies");
    if (!row) return { ok: false, detail: "no Open Movies row in the sidebar" };
    click(row);
    const names = ["Big Buck Bunny", "Elephants Dream", "Sintel"];
    const filmCards = () => names.map((n) => cards().find((c) => (c.getAttribute("aria-label") || "").startsWith(n)));
    const all = await until(() => filmCards().every((c) => c), 15000);
    const posters = await until(() => { const p = filmCards().map((c) => c && loadedImages(c).length > 0); return p.every(Boolean) && p; }, 15000);
    return { ok: !!all && !!posters, detail: `cards=${filmCards().map((c) => c && c.getAttribute("aria-label")).join(" ; ")} posters loaded=${JSON.stringify(posters)}` };
  });

  await check("open movies: Big Buck Bunny's page has its real details, poster and backdrop", async () => {
    const missing = haveOpen(); if (missing) return missing;
    const ok = await go(`#/item/${OPEN["Big Buck Bunny"]}`, () => text(document.querySelector("#content h1")) === "Big Buck Bunny" && playFromStart(), 15000);
    const page = text($("content"));
    const imgs = await until(() => loadedImages($("content")).length >= 2 && loadedImages($("content")), 15000);
    const facts = {
      year: page.includes("2008"),
      rating: $$("#content .chip").map(text).includes("G"),
      plot: /Big Buck Bunny/.test(page.replace(text(document.querySelector("#content h1")), "")) && /bunn|rodent|squirrel/i.test(page),
      genre: page.includes("Animation"),
      images: imgs ? imgs.length : 0,
    };
    return { ok: !!ok && facts.year && facts.rating && facts.plot && facts.genre && facts.images >= 2, detail: JSON.stringify(facts) };
  });

  await check("open movies: search finds Elephants Dream", async () => {
    const missing = haveOpen(); if (missing) return missing;
    const ok = await go("#/search/" + encodeURIComponent("Elephants"), () => cards().find((c) => (c.getAttribute("aria-label") || "").startsWith("Elephants Dream")), 15000);
    return { ok: !!ok, detail: `cards=${cards().map((c) => c.getAttribute("aria-label")).slice(0, 4).join(" ; ")}` };
  });

  await check("open movies: Big Buck Bunny plays its real picture and sound, and seeks", async () => {
    const missing = haveOpen(); if (missing) return missing;
    const id = OPEN["Big Buck Bunny"];
    const before = await jf(`/Items/${id}?userId=${CFG.userId}`).catch(() => null);
    const ready = await go(`#/item/${id}`, () => text(document.querySelector("#content h1")) === "Big Buck Bunny" && playFromStart(), 15000);
    if (!ready) return { ok: false, detail: "the film's page never drew" };
    click(playFromStart());
    const st = await until(async () => { const s = await inv("player_status"); return s.active && s.duration > 0 && s.position < 30 && s; }, 20000);
    // Auto may start lower than the file's 720p, so the picture is checked for its shape.
    const p = await until(async () => { const p = await inv("player_get_properties", { names: ["width", "height", "video-codec", "audio-codec-name", "audio-params/channel-count"] }); return p.width > 0 && p; }, 8000);
    const a = await inv("player_status"); await sleep(2500); const b = await inv("player_status");
    await inv("player_seek", { seconds: 300, absolute: true });
    const seeked = await until(async () => { const s = await inv("player_status"); return s.position > 295 && s; }, 8000);
    await playerStopped();
    const after = await until(async () => {
      const x = await jf(`/Items/${id}?userId=${CFG.userId}`);
      const was = before && before.UserData && before.UserData.LastPlayedDate;
      // The stop report, with where it stopped, lands a moment after the start's.
      return x.UserData && x.UserData.LastPlayedDate !== was && x.UserData.PlaybackPositionTicks > 290e7 && x;
    }, 10000);
    const pos = after && after.UserData ? Math.round(after.UserData.PlaybackPositionTicks / 1e7) : null;
    // The page offers to carry on from there.
    location.hash = "#/home"; await sleep(500);
    const resume = await go(`#/item/${id}`, () => $$("#content button").find((x) => /^Resume/.test(text(x))), 15000);
    return {
      ok: !!resume && !!st && Math.abs(st.duration - 596) < 3 && !!p && Math.abs(p.width / p.height - 16 / 9) < 0.02 && b.position > a.position + 1 && !!seeked && !!after && pos > 290,
      detail: `duration=${st && st.duration} picture=${p && p.width}x${p && p.height} ${p && p["video-codec"]} sound=${p && p["audio-codec-name"]} ${p && p["audio-params/channel-count"]}ch advanced ${a.position.toFixed(1)}→${b.position.toFixed(1)} seek→${seeked && seeked.position.toFixed(1)} server resume=${pos}s page="${resume ? text(resume) : "no Resume"}"`,
    };
  });

  // Auto's own step down and climb (`test_auto_move`), on a real transcode.
  // debug.log's hand-over lines are copied into the report.
  await check("handover: a step down and a climb by Auto each swap players with no stop, subtitle kept", async () => {
    // 720p, so there is a rung under its top (Big Buck Bunny here is 360p).
    const id = CFG.fixtures["film.long_multitrack"];
    const T = window.__TAURI_INTERNALS__;
    const events = [];
    await T.invoke("plugin:event|listen", {
      event: "player-handover", target: { kind: "Any" },
      handler: T.transformCallback((e) => events.push(e.payload.phase)),
    });
    const ready = await go(`#/item/${id}`, () => /FX Long Remux/.test(text(document.querySelector("#content h1"))) && playFromStart(), 15000);
    if (!ready) return { ok: false, detail: "the film's page never drew" };
    click(playFromStart());
    const settled = async (from) => until(async () => { const s = await inv("player_status"); return s.active && !s.buffering && s.position > from && s.buffered - s.position > 8 && s; }, 30000);
    if (!await settled(3)) return { ok: false, detail: "never settled after opening: " + JSON.stringify(await inv("player_status")).slice(0, 300) };
    // Into the middle, where the encode of a new stream isn't at the top.
    await inv("player_seek", { seconds: 120, absolute: true });
    if (!await settled(123)) return { ok: false, detail: "never settled after the seek" };
    const track = async () => { const p = await inv("player_get_properties", { names: ["current-tracks/sub/lang", "current-tracks/sub/title"] }); return `${p["current-tracks/sub/lang"]}/${p["current-tracks/sub/title"]}`; };
    // The third, so not one mpv would have picked by itself.
    await inv("player_set_track", { kind: "sub", track: 3 });
    await sleep(500);
    const chosen = await track();
    const size = async () => (await inv("player_get_properties", { names: ["height"] })).height;
    const server = async () => { const s = (await jf("/Sessions")).find((s) => s.NowPlayingItem && s.NowPlayingItem.Id === id); return s ? `${s.PlayState && s.PlayState.PlayMethod} ${s.TranscodingInfo && s.TranscodingInfo.Height}p` : "no session"; };
    const said = [];
    let ok = true;
    for (const up of [false, true]) {
      const before = await size();
      const n = events.filter((p) => p === "made").length;
      await inv("test_auto_move", { up });
      let from = { t: Date.now(), pos: (await inv("player_status")).position };
      const first = from;
      let stood = 0, back = 0, odd = 0, after = 0;
      const end = Date.now() + 45000;
      while (Date.now() < end && !(after && Date.now() > after)) {
        const s = await inv("player_status");
        const t = Date.now();
        if (!s.active || s.paused) odd++;
        back = Math.max(back, from.pos - s.position);
        if (s.position > from.pos) from = { t, pos: s.position };
        stood = Math.max(stood, t - from.t);
        if (!after && events.filter((p) => p === "made").length > n) after = t + 4000;
        await sleep(100);
      }
      // Ahead of the clock: something was skipped.
      const drift = (from.pos - first.pos) - (from.t - first.t) / 1000;
      const now = await size();
      // Every core here is muted by its config: a swap that lost it would sound.
      const { mute } = await inv("player_get_properties", { names: ["mute"] });
      const made = !!after && (up ? now > before : now < before);
      ok = ok && made && stood < 700 && back < 0.3 && Math.abs(drift) < 0.5 && odd === 0 && (await track()) === chosen && mute === "yes";
      said.push(`${up ? "climb" : "step down"} ${before}p→${now}p swapped=${!!after} longest without moving ${stood} ms, back ${back.toFixed(2)} s, ahead of the clock ${drift.toFixed(2)} s, not playing ${odd}×, subtitle ${chosen}→${await track()}, muted ${mute}, server ${await server()}`);
      if (!await settled(0)) { ok = false; said.push("never settled after it"); }
    }
    await playerStopped();
    return { ok, detail: said.join(" ; ") };
  });

  // With no second player the readied stream is loaded into the one there is:
  // a stop, but the film must go on from where it was (mpv opens an HLS stream
  // at the keyframe after the place unless told to read back, `reach_back`).
  await check("handover: with one player, a move's reload carries on from where the picture was", async () => {
    const id = CFG.fixtures["film.long_multitrack"];
    await inv("config_save", { cfg: { auto_two_players: false } });
    try {
      const ready = await go(`#/item/${id}`, () => /FX Long Remux/.test(text(document.querySelector("#content h1"))) && playFromStart(), 15000);
      if (!ready) return { ok: false, detail: "the film's page never drew" };
      click(playFromStart());
      const settled = async (from) => until(async () => { const s = await inv("player_status"); return s.active && !s.buffering && s.position > from && s.buffered - s.position > 8 && s; }, 30000);
      if (!await settled(3)) return { ok: false, detail: "never settled after opening" };
      await inv("player_seek", { seconds: 300, absolute: true });
      if (!await settled(301)) return { ok: false, detail: "never settled after the seek" };
      const look = async () => { const p = await inv("player_get_properties", { names: ["time-pos", "core-idle", "height"] }); return { t: Date.now(), pos: p["time-pos"] == null ? null : +p["time-pos"], still: p["core-idle"] !== "no", height: +p.height }; };
      const said = [];
      let ok = true;
      for (const up of [false, true]) {
        const before = await look();
        let was = before, now = null;
        await inv("test_auto_move", { up });
        const end = Date.now() + 45000;
        // The last place the old picture was at, and the first the new one moves from.
        while (Date.now() < end && !now) {
          const s = await look();
          if (s.pos != null && !s.still) { if (s.height === before.height) was = s; else if (s.height) now = s; }
          await sleep(20);
        }
        const skipped = now ? now.pos - was.pos : NaN;
        ok = ok && Math.abs(skipped) < 1;
        said.push(`${up ? "climb" : "step down"} ${before.height}p→${now && now.height}p from ${was.pos.toFixed(2)} to ${now && now.pos.toFixed(2)} (${skipped.toFixed(2)} s), stopped for ${now && now.t - was.t} ms`);
        if (!await settled(0)) { ok = false; said.push("never settled after it"); }
      }
      return { ok, detail: said.join(" ; ") };
    } finally {
      await playerStopped();
      await inv("config_save", { cfg: { auto_two_players: true } });
    }
  });

  // ------------------------------------------------------------ settings
  const openPane = async (pane) => {
    await go("#/settings", () => $(`settings-tab-${pane}`), 10000);
    click($(`settings-tab-${pane}`));
    await sleep(300);
  };
  const rowNamed = (label) => $$("#content .settings-row").find((r) => text(r.querySelector(".lbl")) === label);

  await check("settings: Advanced mode off holds the advanced rows, and on brings them back", async () => {
    await openPane("general");
    const sw = await until(() => rowNamed("Advanced mode") && rowNamed("Advanced mode").querySelector("input[role=switch]"), 6000);
    if (!sw) return { ok: false, detail: "no Advanced mode switch" };
    const was = sw.checked;
    if (!was) { sw.click(); await sleep(800); }
    const on = $$("#content details.settings-advanced").length;
    rowNamed("Advanced mode").querySelector("input[role=switch]").click();
    const held = await until(() => $$("#content details.settings-advanced").length > 0, 6000);
    const heldRows = $$("#content details.settings-advanced .settings-row.held").length;
    rowNamed("Advanced mode").querySelector("input[role=switch]").click();
    const back = await until(() => $$("#content details.settings-advanced").length === 0, 6000);
    return { ok: on === 0 && !!held && heldRows > 0 && !!back, detail: `advanced to start=${was} held rows=${heldRows} restored=${!!back}` };
  });

  await check("settings: Check for Updates asks GitHub and shows its answer", async () => {
    await openPane("general");
    const r = await until(() => rowNamed("Updates"), 6000);
    const b = r && button("Check for Updates", r);
    if (!b) return { ok: false, detail: "no Check for Updates button" };
    click(b);
    // This binary isn't the installed package, so a newer release is only told
    // of. Offline is an answer too: what's checked is that one arrives.
    const said = () => text(r.querySelector(".sub"));
    const ok = await until(() => /latest version|is available|Couldn't reach GitHub/.test(said()), 25000);
    return { ok: !!ok && !button("Install", r), detail: said() };
  });

  await check("settings: Test audio sync plays the 24 fps clip with its card, and Stop Test ends it", async () => {
    await openPane("audio");
    const r = await until(() => rowNamed("Test audio sync"), 6000);
    if (!r) return { ok: false, detail: "no Test audio sync row" };
    click(r.querySelector('.sync-rates button[aria-label="Test audio sync at 24 fps"]'));
    const st = await until(async () => { const s = await inv("player_status"); return s.active && s.duration > 0 && s; }, 15000);
    const card = await until(() => document.querySelector('#player-cards [data-card~="synctest"]'), 6000);
    const said = text(card);
    const stop = card && $$(".pb-card-row", card).find((b) => text(b) === "Stop Test");
    click(stop);
    const stopped = await until(async () => !(await inv("player_status")).active, 8000);
    return { ok: !!st && /AQSYNC:1:24:/.test(said) && !!stopped, detail: `duration=${st && st.duration} card="${said.slice(0, 160)}" stopped=${!!stopped}` };
  });

  // ------------------------------------------------------------ tiled windows
  // Half and quarter tiles of a 1440x960 desktop, and the widths either side
  // of each breakpoint in styles.css.
  const resize = async (w, h) => {
    await inv("test_resize_window", { width: w, height: h });
    const ok = await until(() => Math.abs(innerWidth - w) < 2, 3000, 40);
    await sleep(60);
    return !!ok;
  };
  const box = (e) => e.getBoundingClientRect();
  const drawn = (e) => !!e && e.getClientRects().length > 0;
  const sizeBefore = [innerWidth, innerHeight];

  await check("tiled: pages fit half and quarter tiles, posters keep their shape and Play is in view", async () => {
    const bad = [];
    const id = Object.values(OPEN)[0] || CFG.fixtures["film.rated_g"];
    for (const [w, h] of [[720, 890], [720, 430], [1440, 430], [480, 430]]) {
      if (!await resize(w, h)) { bad.push(`${w}x${h}: the window stayed ${innerWidth}x${innerHeight}`); continue; }
      for (const [hash, ready] of [
        ["#/home", () => cards().length > 0],
        [`#/item/${id}`, () => document.querySelector("#content .detail-poster") && playFromStart()],
        ["#/settings", () => $("settings-tab-general")],
        ["#/music/library", () => document.querySelector("#content .mu-tabs")],
      ]) {
        if (!await go(hash, ready)) { bad.push(`${w}x${h} ${hash}: never drew`); continue; }
        const c = $("content");
        c.scrollTop = 0;
        if (c.scrollWidth > c.clientWidth + 1) bad.push(`${w}x${h} ${hash}: ${c.scrollWidth - c.clientWidth}px too wide`);
        const poster = hash.startsWith("#/item") && document.querySelector("#content .detail-poster");
        if (poster) {
          const r = box(poster);
          if (Math.abs(r.height / r.width - 1.5) > 0.02) bad.push(`${w}x${h}: poster ${Math.round(r.width)}x${Math.round(r.height)}`);
          if (box(playFromStart()).bottom > innerHeight) bad.push(`${w}x${h}: Play is below the window`);
        }
        const tabs = document.querySelector("#content .mu-tabs");
        if (tabs && tabs.offsetWidth - tabs.clientWidth > 1) bad.push(`${w}x${h}: a scrollbar in the music tabs`);
      }
    }
    // Rail: every row names itself, inside the rail.
    await resize(720, 890);
    const rail = box($("sidebar")).width;
    for (const row of $$("#nav .nav-item")) {
      const l = row.querySelector(".nav-label");
      if (!drawn(l) || box(l).right > rail + 0.5) bad.push(`rail: "${text(l)}" isn't shown inside it`);
    }
    return { ok: bad.length === 0, detail: bad.slice(0, 6).join(" ; ") || `rail=${rail}px` };
  });

  await check("tiled: no two controls in the player bar overlap at any width, in any state", async () => {
    const id = CFG.fixtures["film.long_direct"];
    if (!await go(`#/item/${id}`, () => /FX Long Direct/.test(text(document.querySelector("#content h1"))) && playFromStart())) return { ok: false, detail: "the film's page never drew" };
    click(playFromStart());
    if (!await until(async () => (await inv("player_status")).duration > 0, 20000)) return { ok: false, detail: "never played" };
    const bar = $("player-bar"), ep = $("pb-episodes"), skip = $("pb-skip");
    const faults = () => {
      const v = $$("#player-bar button, #player-bar input, #player-bar .pb-seek span")
        .filter(drawn)
        .map((e) => ({ n: e.id || text(e).slice(0, 12) || e.className, r: box(e) }));
      const out = v.filter((a) => a.r.left < 0 || a.r.right > innerWidth).map((a) => a.n + " is off the window");
      v.forEach((a, i) => v.slice(i + 1).forEach((b) => {
        if (a.r.left < b.r.right - 1 && b.r.left < a.r.right - 1 && a.r.top < b.r.bottom - 1 && b.r.top < a.r.bottom - 1) out.push(`${a.n} over ${b.n}`);
      }));
      return out;
    };
    // The states are put on by hand, all in one task, so the bar's own
    // twice-a-second update can't undo one before it is measured.
    const states = {
      film: () => ep.classList.add("hidden"),
      episode: () => ep.classList.remove("hidden"),
      skip: () => { ep.classList.remove("hidden"); skip.textContent = "Skip credits"; skip.classList.add("on"); },
      upnext: () => { ep.classList.remove("hidden"); skip.classList.remove("on"); bar.classList.add("upnext"); },
    };
    const bad = [];
    const widths = [480, 600, 680, 681, 720, 760, 761, 860, 861, 960, 1020, 1021, 1100, 1101, 1180, 1181, 1300, 1301, 1440];
    for (const w of widths) {
      if (!await resize(w, 430)) { bad.push(`${w}: the window stayed ${innerWidth}`); continue; }
      const was = [bar, ep, skip].map((e) => e.className);
      for (const [name, set] of Object.entries(states)) {
        set();
        const f = faults();
        if (f.length) bad.push(`${w} ${name}: ${f.slice(0, 2).join(", ")}`);
      }
      [bar, ep, skip].forEach((e, i) => { e.className = was[i]; });
    }
    // What floats over the picture sits above the bar, inside the window,
    // clear of the scrubber it belongs to.
    for (const w of [480, 720, 1440]) {
      await resize(w, 430);
      const scrub = document.querySelector("#player-bar .pb-scrub");
      if (!drawn(scrub)) continue;
      const s = box(scrub);
      for (const at of [0.01, 0.5, 0.99]) {
        for (let i = 0; i < 2; i++) {
          scrub.dispatchEvent(new MouseEvent("mousemove", { bubbles: true, clientX: s.left + s.width * at + i, clientY: s.top + 2 }));
          await sleep(150);
        }
        const p = $("pb-preview");
        if (!await until(() => drawn(p), 5000)) { bad.push(`${w}: no scrub image at ${at}`); continue; }
        const r = box(p);
        if (r.left < 0 || r.right > innerWidth || r.top < 0) bad.push(`${w}: scrub image off the window at ${at}`);
        if (r.bottom > box(bar).top) bad.push(`${w}: scrub image reaches into the bar at ${at}`);
      }
      scrub.dispatchEvent(new MouseEvent("mouseleave"));
      if (!await until(() => !drawn($("pb-preview")), 3000)) bad.push(`${w}: the scrub image stays`);
    }
    // A card opened wide follows its pill when the window is tiled.
    await resize(1440, 890);
    click($("pb-more"));
    const card = await until(() => document.querySelector("#player-cards .pb-card"), 4000);
    await resize(720, 430);
    await sleep(200);
    const r = card ? box(card) : { left: -1, right: 0, top: 0 };
    if (r.left < 0 || r.right > innerWidth) bad.push(`card ${Math.round(r.left)}-${Math.round(r.right)} in a ${innerWidth}px window`);
    // Only the card shows: its own width, on a strip with no look of its own.
    if (card && r.right - r.left > 342) bad.push(`card is ${Math.round(r.right - r.left)}px wide`);
    const strip = getComputedStyle($("player-cards"));
    if (strip.backgroundColor !== "rgba(0, 0, 0, 0)" || strip.borderTopWidth !== "0px" || strip.pointerEvents !== "none")
      bad.push(`strip shows: ${strip.backgroundColor} border ${strip.borderTopWidth} pointer ${strip.pointerEvents}`);
    if (r.top < 120) bad.push(`card leaves ${Math.round(r.top)}px of picture`);
    await playerStopped();
    return { ok: bad.length === 0, detail: bad.slice(0, 6).join(" ; ") || `${widths.length} widths x ${Object.keys(states).length} states clear; card ${Math.round(r.left)}-${Math.round(r.right)}` };
  });
  await resize(...sizeBefore).catch(() => {});

  // ------------------------------------------------------------ windows
  await check("windows: Open in New Window on a library row opens a browsing window on it", async () => {
    await go("#/home", () => cards().length > 0, 10000);
    const row = $$("#nav .nav-item").find((b) => text(b) === "Fixture Films");
    row.dispatchEvent(new MouseEvent("contextmenu", { bubbles: true, cancelable: true, clientX: 60, clientY: 200 }));
    const item = await until(() => $$(".menu button, .menu [role=menuitem]").find((b) => text(b) === "Open in New Window"), 4000);
    if (!item) return { ok: false, detail: "no Open in New Window in the row menu: " + $$(".menu button, .menu [role=menuitem]").map(text).join(", ") };
    click(item);
    const opened = await until(() => seen("browse-check"), 25000, 1000);
    await inv("close_route_windows").catch(() => {});
    return { ok: !!opened, detail: `second window reported=${!!opened} (its own result follows)` };
  });

  await check("no page errors", async () => ({ ok: errors.length === 0, detail: errors.slice(0, 5).join(" / ") || "none" }));

  send({ kind: "done" });
})().catch((e) => { new Image().src = "http://127.0.0.1:__PORT__/?m=" + encodeURIComponent(JSON.stringify({ kind: "fatal", detail: String(e && e.stack || e) })); });
"""

# Each "Open in New Window" window, 4 s after it opens.
BROWSE_JS = r"""
(async () => {
  const PORT = __PORT__;
  const send = (o) => { new Image().src = `http://127.0.0.1:${PORT}/?m=` + encodeURIComponent(JSON.stringify(o)); };
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  let cards = 0;
  for (let i = 0; i < 40; i++) {
    cards = document.querySelectorAll("#content .card:not(.skeleton)").length;
    if (cards > 0) break;
    await sleep(250);
  }
  const shown = (e) => !!e && getComputedStyle(e).display !== "none" && e.getClientRects().length > 0;
  const sidebar = shown(document.getElementById("sidebar"));
  const barEl = document.getElementById("player-bar");
  const ok = cards > 0 && !sidebar && !shown(barEl) && location.hash.startsWith("#/lib/") && document.body.classList.contains("browse-window");
  send({ kind: "browse-check" });
  send({ kind: "check", i: 1000, name: "windows: the second window browses the library, with no sidebar or player bar", ok,
         detail: `hash=${location.hash} cards=${cards} sidebar=${sidebar} player bar=${shown(barEl)} title="${document.title}"` });
})();
"""


class Receiver(http.server.BaseHTTPRequestHandler):
    messages: list = []
    kinds: set = set()
    done = threading.Event()

    def do_GET(self):
        url = urllib.parse.urlparse(self.path)
        q = urllib.parse.parse_qs(url.query)
        if url.path == "/seen":
            hit = q.get("kind", [""])[0] in Receiver.kinds
            self.send_response(200 if hit else 404)
            if hit:
                gif = b"GIF89a\x01\x00\x01\x00\x80\x00\x00\x00\x00\x00\xff\xff\xff!\xf9\x04\x01\x00\x00\x00\x00,\x00\x00\x00\x00\x01\x00\x01\x00\x00\x02\x02D\x01\x00;"
                self.send_header("Content-Type", "image/gif")
                self.send_header("Content-Length", str(len(gif)))
                self.end_headers()
                self.wfile.write(gif)
            else:
                self.end_headers()
            return
        for m in q.get("m", []):
            try:
                msg = json.loads(m)
            except ValueError:
                continue
            Receiver.messages.append(msg)
            Receiver.kinds.add(msg.get("kind"))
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


def server_ready() -> dict | None:
    try:
        with urllib.request.urlopen(SERVER + "/System/Info/Public", timeout=4) as r:
            return json.load(r)
    except Exception:
        return None


def sign_in_id(user: str, password: str) -> str | None:
    """The account's user id, for the checks that read its play history."""
    req = urllib.request.Request(
        SERVER + "/Users/AuthenticateByName",
        data=json.dumps({"Username": user, "Pw": password}).encode(),
        headers={
            "Content-Type": "application/json",
            "Authorization": 'MediaBrowser Client="Aquarium e2e", Device="Linux", DeviceId="aquarium-e2e-server", Version="0.0.0"',
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            return json.load(r)["User"]["Id"]
    except Exception:
        return None


def open_movies(user: str, password: str) -> dict:
    """The Open Movies library's films by name, or {} when it isn't there."""
    auth = 'MediaBrowser Client="Aquarium e2e", Device="Linux", DeviceId="aquarium-e2e-server", Version="0.0.0"'
    try:
        req = urllib.request.Request(SERVER + "/Users/AuthenticateByName",
                                     data=json.dumps({"Username": user, "Pw": password}).encode(),
                                     headers={"Content-Type": "application/json", "Authorization": auth})
        with urllib.request.urlopen(req, timeout=10) as r:
            me = json.load(r)
        h = {"Authorization": f'{auth}, Token="{me["AccessToken"]}"'}
        uid = me["User"]["Id"]
        get = lambda p: json.load(urllib.request.urlopen(urllib.request.Request(SERVER + p, headers=h), timeout=10))
        lib = next((v for v in get(f"/UserViews?userId={uid}")["Items"] if v["Name"] == "Open Movies"), None)
        films = {}
        if lib:
            q = f"/Items?userId={uid}&ParentId={lib['Id']}&Recursive=true&IncludeItemTypes=Movie"
            films = {i["Name"]: i["Id"] for i in get(q)["Items"]}
        urllib.request.urlopen(urllib.request.Request(SERVER + "/Sessions/Logout", method="POST", headers=h), timeout=10)
        return films
    except Exception:
        return {}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--binary", default=str(LINUX / "src-tauri/target/release/aquarium"))
    ap.add_argument("--keep", action="store_true", help="keep the throwaway home")
    ap.add_argument("--only", default="", help="comma-separated words; runs the checks whose names contain one (sign-in always runs)")
    ap.add_argument("--report", default=str(HERE / "latest-server-report.md"))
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
    info = server_ready()
    if not info:
        print(f"the QA server isn't answering at {SERVER}; start it with qa-server.sh start", file=sys.stderr)
        return 2
    acct = account()
    if not acct:
        print(f"no suite-linux account in {qa_dir() / 'suite-accounts.txt'} (or set AQUARIUM_QA_USER)", file=sys.stderr)
        return 2
    user_id = sign_in_id(*acct)
    if not user_id:
        print(f"the QA server refused {acct[0]}", file=sys.stderr)
        return 2
    fixtures = json.loads((qa_dir() / "fixtures.json").read_text())

    tmp = Path(tempfile.mkdtemp(prefix="aquarium-e2e-server-"))
    home = tmp / "home"
    for sub in (".config", ".local/share", ".cache"):
        (home / sub).mkdir(parents=True)
    cfg = tmp / "mpv-config"
    shutil.copytree(LINUX / "src-tauri" / "mpv-config", cfg)
    # First, not last: the file ends inside a [profile] section, where the line
    # would do nothing.
    conf = cfg / "mpv.conf"
    conf.write_text("mute=yes\n" + conf.read_text())

    only = [w.strip() for w in args.only.split(",") if w.strip()]
    page_cfg = {
        "server": SERVER,
        "user": acct[0],
        "password": acct[1],
        "userId": user_id,
        "fixtures": {k: v.get("id") for k, v in fixtures.get("fixtures", {}).items()},
        "musicPlaylist": fixtures.get("sets", {}).get("FX Music Playlist", {}).get("id"),
        "openMovies": open_movies(*acct),
        "only": only + (["login", "intro"] if only else []),
    }

    srv = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Receiver)
    threading.Thread(target=srv.serve_forever, daemon=True).start()

    env = {k: v for k, v in os.environ.items() if not k.startswith(("AQUARIUM_", "DBUS_SESSION"))}
    env.update({
        "HOME": str(home),
        "XDG_CONFIG_HOME": str(home / ".config"),
        "XDG_DATA_HOME": str(home / ".local/share"),
        "XDG_CACHE_HOME": str(home / ".cache"),
        "AQUARIUM_MPV_CONFIG": str(cfg),
        "AQUARIUM_TEST_RESIZE": "1",
        "AQUARIUM_TEST_AUTO": "1",
        "AQUARIUM_TEST_EVAL": CHECKS_JS.replace("__PORT__", str(PORT)).replace("__CFG__", json.dumps(page_cfg)),
        "AQUARIUM_TEST_EVAL_BROWSE": BROWSE_JS.replace("__PORT__", str(PORT)),
    })
    log_path = tmp / "app-stderr.log"
    print(f"QA server {SERVER} ({info.get('Version')}), account {acct[0]}, home {home}", flush=True)
    print(f"starting {binary}", flush=True)
    started = time.time()
    with open(log_path, "w") as log:
        proc = subprocess.Popen(["dbus-run-session", "--", str(binary)], env=env, stdout=log, stderr=subprocess.STDOUT,
                                start_new_session=True)
    try:
        finished = Receiver.done.wait(TIMEOUT_S)
        # The second window's result may still be on its way.
        time.sleep(1)
        crashed = proc.poll()
    finally:
        if proc.poll() is None:
            os.killpg(proc.pid, signal.SIGTERM)
            try:
                proc.wait(10)
            except subprocess.TimeoutExpired:
                os.killpg(proc.pid, signal.SIGKILL)
        srv.shutdown()

    elapsed = time.time() - started
    log_text = log_path.read_text(errors="replace")
    checks = sorted((m for m in Receiver.messages if m.get("kind") == "check"), key=lambda m: m["i"])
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
    if not only and not any(c["name"].startswith("windows: the second window") for c in checks):
        problems.append("the second window never reported")

    lines = [
        "# Linux end-to-end against the QA server",
        "",
        f"Run {time.strftime('%Y-%m-%d %H:%M')}, {elapsed:.0f} s, binary `{binary}` "
        f"(built {time.strftime('%Y-%m-%d %H:%M', time.localtime(binary.stat().st_mtime))}), "
        f"server {SERVER} ({info.get('Version')}), account `{acct[0]}`.",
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
    debug_log = home / ".local/share/aquarium/debug.log"
    swaps = [l for l in debug_log.read_text(errors="replace").splitlines()
             if "hand-over:" in l or "adaptive:" in l] if debug_log.exists() else []
    if swaps:
        lines += ["", "## Quality moves (debug.log)", "", "```", *swaps, "```"]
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
