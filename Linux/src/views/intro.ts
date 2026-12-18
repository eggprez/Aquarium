/**
 * The first-run intro: the Apple app's `Core/Intro.swift` and
 * `Views/IntroView.swift`, laid out as the Mac's (no audio-sync screen).
 *
 * Once per computer after sign-in (`intro_done`), it asks basic or advanced,
 * then the few settings worth making, and every control writes straight to
 * the same settings the Settings page shows. A newcomer starts on Basic;
 * someone updating starts on the mode they have. Skipping before choosing
 * leaves a newcomer in basic and changes nothing for anyone else. Settings ›
 * General › Run Setup Again opens it with the current values filled in.
 */
import * as api from "../api";
import * as iptv from "../iptv";
import * as settingsMode from "../settingsMode";
import {
  defaultBitrate,
  getDownloadConcurrency,
  holdQuality,
  isAdaptiveEnabled,
  MAX_DOWNLOAD_CONCURRENCY,
  QUALITY_CHOICES,
  setAdaptiveEnabled,
  setDownloadConcurrency,
} from "../playback";
import { getThemePref, setThemePref, type ThemePref } from "../theme";
import { el, clear, toast } from "../ui";
import { choice, LANGUAGES, row, segmented, toggle } from "./settings";
import { seerrSettingsBlock } from "./seerrSettings";

export type Step = "mode" | "quality" | "downloads" | "languages" | "appearance" | "livetv" | "seerr";

/** The screens in order, for each mode (the Mac's; Linux has no audio sync). */
export function stepsFor(advanced: boolean): Step[] {
  return advanced
    ? ["mode", "quality", "downloads", "languages", "appearance", "livetv", "seerr"]
    : ["mode", "quality", "languages", "seerr", "downloads"];
}

/** Whether to open the intro now: not yet done on this computer. */
export function shouldShowIntro(cfg: any = api.getConfig()): boolean {
  return cfg?.intro_done !== true;
}

/** What a skip leaves: a newcomer who never chose goes basic; anyone else as they were. */
export function modeAfterSkip(newcomer: boolean, chose: boolean, advanced: boolean): boolean {
  return newcomer && !chose ? false : advanced;
}

/** What the account may transcode, from `/Users/Me` (null when it can't be read). */
export async function transcodeRights(): Promise<boolean | null> {
  try {
    const me = await api.api("/Users/Me");
    const p = me?.Policy;
    if (!p) return null;
    return p.EnableVideoPlaybackTranscoding !== false;
  } catch {
    return null;
  }
}

const TRANSCODING_DOCS = "https://jellyfin.org/docs/general/post-install/transcoding/";

function title(step: Step, newcomer: boolean, advanced: boolean): string {
  switch (step) {
    case "mode":
      return newcomer ? "Welcome to Aquarium" : "Set up Aquarium your way";
    case "quality":
      return "Streaming quality";
    case "downloads":
      return "Downloads";
    case "languages":
      return advanced ? "Languages" : "Your language";
    case "appearance":
      return "Appearance";
    case "livetv":
      return "Live TV";
    case "seerr":
      return "Requests with Seerr";
  }
}

function para(text: string): HTMLElement {
  return el("p", { class: "intro-text" }, [text]);
}

/**
 * Open the intro over the shell. Resolves when it is done or skipped (and
 * `intro_done` is saved either way).
 */
export function openIntro(opts: { newcomer: boolean }): Promise<void> {
  document.getElementById("intro")?.remove();
  let advanced = opts.newcomer ? false : settingsMode.isAdvanced();
  let chose = false;
  let index = 0;
  let rights: boolean | null | undefined;
  let repaint = (): void => {};
  void transcodeRights().then((r) => {
    rights = r;
    if (stepsFor(advanced)[index] === "quality") repaint();
  });

  const top = el("div", { class: "intro-top" });
  const body = el("div", { class: "intro-body" });
  const foot = el("div", { class: "intro-foot" });
  const overlay = el("div", { id: "intro", class: "intro", role: "dialog", "aria-modal": "true", "aria-label": "Setup" }, [
    el("div", { class: "intro-card" }, [top, body, foot]),
  ]);

  return new Promise<void>((resolve) => {
    const finish = async (skipped: boolean): Promise<void> => {
      const want = skipped ? modeAfterSkip(opts.newcomer, chose, advanced) : advanced;
      await settingsMode.setAdvancedMode(want).catch(() => {});
      await api.saveConfig({ intro_done: true }).catch(() => toast("Couldn't save that setting", "error"));
      overlay.remove();
      resolve();
    };

    function screen(step: Step): (Node | null)[] {
      const cfg = api.getConfig() ?? {};
      switch (step) {
        case "mode": {
          const pick = (v: "basic" | "advanced"): void => {
            chose = true;
            advanced = v === "advanced";
            paint();
          };
          return [
            segmented<"basic" | "advanced">(
              [
                ["basic", "Basic"],
                ["advanced", "Advanced"],
              ],
              advanced ? "advanced" : "basic",
              pick
            ),
            para(
              advanced
                ? "For someone who understands Jellyfin and how it works, or who runs the server. Every setting is yours to change."
                : "Aquarium makes the technical choices for you. Best for most people."
            ),
          ];
        }
        case "quality": {
          const rightsLine =
            rights === undefined
              ? null
              : rights === false
                ? el("p", { class: "intro-text warn" }, [
                    "Your account can't use transcoding on this server, so everything plays as the original file. The server's administrator can turn it on: ",
                    el("a", { href: TRANSCODING_DOCS, target: "_blank", rel: "noreferrer" }, ["Jellyfin's transcoding guide"]),
                    ".",
                  ])
                : rights
                  ? para("Your account can use transcoding on this server.")
                  : null;
          if (!advanced) {
            return [
              para("Aquarium starts each stream at what your connection can carry, and steps down or back up as it changes."),
              row("Quality", "", el("span", { class: "intro-value" }, ["Auto"])),
              rightsLine,
            ];
          }
          const q = el("select", {
            class: "control md",
            onChange: () => {
              if (q.value === "auto") setAdaptiveEnabled(true);
              else holdQuality(q.value === "direct" ? undefined : parseInt(q.value, 10));
            },
          }, [
            el("option", { value: "auto" }, ["Auto"]),
            ...QUALITY_CHOICES.map((c) =>
              el("option", { value: c.maxBitrate === undefined ? "direct" : String(c.maxBitrate) }, [
                c.maxBitrate === undefined ? "Direct (original)" : c.label,
              ])
            ),
          ]) as HTMLSelectElement;
          q.value = isAdaptiveEnabled() ? "auto" : defaultBitrate() === undefined ? "direct" : String(defaultBitrate());
          return [
            row("Streaming quality", "Auto adjusts to the connection; a rung holds every stream there.", q),
            row(
              "Test connection speed before playing",
              "Starts at the quality your connection can carry. The speed test may use more data.",
              toggle({ speed_check: cfg.speed_check !== false }, "speed_check")
            ),
            rightsLine,
          ];
        }
        case "downloads": {
          if (!advanced) {
            return [
              para(
                "Download a film, an episode, a season or a show from its page, and it plays here without the server. Aquarium picks a size that fits; Settings › Storage has the rest."
              ),
            ];
          }
          const quality = el("select", {
            class: "control md",
            onChange: () => void api.saveConfig({ download_quality: quality.value }).catch(() => {}),
          }, api.DOWNLOAD_QUALITIES.map((d) => el("option", { value: d.label }, [d.label]))) as HTMLSelectElement;
          quality.value = api.defaultDownloadQuality().label;
          const parallel = el("select", {
            class: "control md",
            onChange: () => setDownloadConcurrency(parseInt(parallel.value, 10)),
          }, Array.from({ length: MAX_DOWNLOAD_CONCURRENCY }, (_, i) =>
            el("option", { value: String(i + 1) }, [i === 0 ? "1 at a time" : `${i + 1} at a time`])
          )) as HTMLSelectElement;
          parallel.value = String(getDownloadConcurrency());
          return [
            row("Download quality", "Every Download menu offers this first.", quality),
            row("Downloads at once", "", parallel),
            row(
              "Only download on unmetered connections",
              "Downloads pause on a hotspot or any network marked metered.",
              toggle(cfg, "downloads_unmetered_only")
            ),
          ];
        }
        case "languages": {
          const langs: [string, string][] = LANGUAGES.map(([c, n]) => [c, n]);
          if (!advanced) {
            // One language for soundtracks and subtitles (forced-only is basic).
            const one = el("select", {
              class: "control md",
              onChange: () =>
                void api.saveConfig({ audio_lang: one.value || null, sub_lang: one.value || null }).catch(() => {}),
            }, [el("option", { value: "" }, ["File's choice"]), ...langs.map(([c, n]) => el("option", { value: c }, [n]))]) as HTMLSelectElement;
            one.value = cfg.audio_lang ?? "";
            return [
              row("Language", "Soundtracks in it when a file has one, and its subtitles for signs and foreign dialogue.", one),
            ];
          }
          return [
            row("Audio language", "", choice(cfg, "audio_lang", [["", "File's choice"], ...langs])),
            row(
              "Subtitles",
              "",
              choice(cfg, "sub_lang", [["", "File's choice"], ["off", "Never"], ["forced", "Forced only"], ...langs])
            ),
            row(
              "Download audio language",
              "",
              choice(cfg, "download_audio_lang", [["", "Same as playback"], ...langs])
            ),
          ];
        }
        case "appearance":
          return [
            row(
              "Theme",
              "The player's controls are always dark.",
              segmented<ThemePref>(
                [
                  ["auto", "Match system"],
                  ["light", "Light"],
                  ["dark", "Dark"],
                ],
                getThemePref(),
                (v) => void setThemePref(v).catch(() => {})
              )
            ),
          ];
        case "livetv": {
          const custom = cfg.livetv_source === "custom";
          const input = (key: string, placeholder: string): HTMLInputElement => {
            const i = el("input", { class: "control", type: "url", placeholder, value: cfg[key] ?? "" }) as HTMLInputElement;
            i.addEventListener("change", () => {
              void api.saveConfig({ [key]: i.value.trim() || null }).then(() => iptv.invalidate()).catch(() => {});
            });
            return i;
          };
          return [
            row(
              "Source",
              "Jellyfin's own tuners and guide, or an M3U playlist with an XMLTV guide read straight from its provider.",
              segmented<"jellyfin" | "custom">(
                [
                  ["jellyfin", "Jellyfin"],
                  ["custom", "M3U playlist"],
                ],
                custom ? "custom" : "jellyfin",
                (v) =>
                  void api
                    .saveConfig({ livetv_source: v === "custom" ? "custom" : null })
                    .then(() => {
                      iptv.invalidate();
                      paint();
                    })
                    .catch(() => {})
              )
            ),
            custom ? row("Playlist (M3U)", "", input("livetv_m3u", "https://…/playlist.m3u")) : null,
            custom ? row("Guide (XMLTV)", "", input("livetv_xmltv", "https://…/guide.xml")) : null,
          ];
        }
        case "seerr":
          return [
            para("Seerr lets you ask for films and shows that aren't on the server yet. Connect one here, or later in Settings › Account."),
            seerrSettingsBlock(),
          ];
      }
    }

    function paint(): void {
      const steps = stepsFor(advanced);
      index = Math.min(index, steps.length - 1);
      const step = steps[index]!;
      clear(top);
      top.append(
        el("span", { class: "intro-count" }, [`${index + 1} of ${steps.length}`]),
        el("button", { class: "btn small", onClick: () => void finish(true) }, ["Skip Setup"])
      );
      clear(body);
      body.append(el("h1", {}, [title(step, opts.newcomer, advanced)]), ...screen(step).filter((n): n is Node => n != null));
      clear(foot);
      const last = index === steps.length - 1;
      foot.append(
        index > 0
          ? el("button", {
              class: "btn",
              onClick: () => {
                index--;
                paint();
              },
            }, ["Back"])
          : el("span"),
        el("button", {
          class: "btn primary",
          onClick: () => {
            if (step === "mode") chose = true;
            if (last) void finish(false);
            else {
              index++;
              paint();
            }
          },
        }, [last ? "Done" : "Continue"])
      );
    }

    repaint = paint;
    paint();
    document.body.append(overlay);
    (foot.querySelector(".btn.primary") as HTMLElement | null)?.focus();
  });
}
