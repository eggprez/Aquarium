/**
 * Settings' basic and advanced modes: the Apple app's `SettingsMode.swift`
 * and `Preferences.advancedMode`.
 *
 * Advanced shows every setting. Basic shows each pane's basics, and the rest
 * sit greyed under "Advanced" at the pane's foot, set for you. Turning basic
 * on keeps the person's own values (`settings_own_advanced`) and sets each
 * advanced setting to its basic value; turning advanced back on restores them.
 *
 * On Linux almost every basic value is the app's own default, so basic mostly
 * removes the key (a null in a config patch deletes it); the few where Apple's
 * basic choice differs from Linux's default are given here.
 */
import * as api from "./api";
import * as libraryCopy from "./libraryCopy";
import { isAdaptiveEnabled, setAdaptiveEnabled } from "./playback";

export const MODE_KEY = "settings_advanced_mode";
export const OWN_KEY = "settings_own_advanced";

/** Each advanced config key and its basic value (null: the app's default). */
export const ADVANCED_CONFIG: Record<string, unknown> = {
  // Video
  speed_check: null,
  hwdec: null,
  smooth_motion: null,
  battery_render: null,
  player_hide_after: null,
  player_show_remaining: true,
  // Subtitles
  subs_forced_only: true,
  sub_font_size: null,
  sub_bg: null,
  // Audio
  stereo_downmix: null,
  audio_delay: null,
  night_mode: null,
  // Music
  music_mix_source: "jellyfin",
  music_romanize: null,
  // Live TV
  livetv_source: null,
  livetv_m3u: null,
  livetv_xmltv: null,
  livetv_user_agent: null,
  livetv_refresh_min: null,
  // Downloads and Home
  downloads_transcode_serial: true,
  download_audio_lang: null,
  home_clear_abandoned: null,
};

/** The rows that are advanced, by their label, wherever they are drawn. */
export const ADVANCED_ROWS = [
  "Streaming quality",
  "Test connection speed before playing",
  "Hardware decoding",
  "Smooth motion",
  "Battery saver",
  "Hide player controls after",
  "Show time remaining",
  "Forced subtitles only",
  "Text size",
  "Background",
  "Convert surround to stereo",
  "Audio delay",
  "Test audio sync",
  "Night mode",
  "Mixes made by",
  "Station names in Latin letters",
  "Source",
  "One conversion at a time",
  "Download audio language",
  "Clear old unfinished episodes",
  "Keep a copy of my library",
  "Kept on this computer",
];

/** What the greyed Advanced section says in basic mode. */
export const BASIC_NOTE =
  "Aquarium sets these for you in basic mode. To change them, turn on Advanced mode at the bottom of Settings › General.";

/** Advanced until someone (or the intro) turns it off, as on the Apple app. */
export function isAdvanced(cfg: any = api.getConfig()): boolean {
  return cfg?.[MODE_KEY] !== false;
}

/**
 * Switch modes. Basic: keep the person's own values, then set the basic ones
 * (Auto on, the Library Copy on). Advanced: put the kept values back.
 */
export async function setAdvancedMode(on: boolean): Promise<void> {
  const cfg = api.getConfig() ?? {};
  if (on === isAdvanced(cfg)) return;
  if (!on) {
    const own: Record<string, unknown> = {};
    for (const k of Object.keys(ADVANCED_CONFIG)) own[k] = cfg[k] ?? null;
    own.__adaptive = isAdaptiveEnabled();
    own.__library_copy = libraryCopy.isEnabled();
    await api.saveConfig({ ...ADVANCED_CONFIG, [OWN_KEY]: own, [MODE_KEY]: false });
    setAdaptiveEnabled(true);
    if (!libraryCopy.isEnabled()) void api.setLibraryCopy(true);
    return;
  }
  const own: Record<string, unknown> = cfg[OWN_KEY] ?? {};
  const patch: Record<string, unknown> = { [OWN_KEY]: null, [MODE_KEY]: true };
  for (const k of Object.keys(ADVANCED_CONFIG)) patch[k] = own[k] ?? null;
  await api.saveConfig(patch);
  setAdaptiveEnabled(own.__adaptive !== false);
  if (own.__library_copy === false && libraryCopy.isEnabled()) void api.setLibraryCopy(false);
}
