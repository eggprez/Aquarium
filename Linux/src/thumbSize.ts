// The size grids draw their posters at: the Mac app's View ▸ Bigger, Smaller
// and Actual Size (`MacViewOptions`), with the same range and steps. One value
// for every grid (libraries, search, favourites, a person's titles,
// downloads), kept on this machine, applied as `--thumb-scale` on the root so
// a change reaches every grid on screen at once.

/** 0.6 is the smallest the titles still fit at, 1.6 about two posters
 *  across a laptop window; 1 is the size the app was designed at. */
export const THUMB_MIN = 0.6;
export const THUMB_MAX = 1.6;
/** One press: seven steps from smallest to largest. */
export const THUMB_STEP = 0.15;

const KEY = "aquarium.thumb-size";
export const THUMB_EVENT = "aquarium-thumb-size";

const clamp = (v: number): number => Math.min(THUMB_MAX, Math.max(THUMB_MIN, v));
/** Snapped so seven presses each way land back on exactly 1. */
const snap = (v: number): number => Math.round((v - 1) / THUMB_STEP) * THUMB_STEP + 1;
const tidy = (v: number): number => Math.round(clamp(v) * 1000) / 1000;

export function thumbSize(): number {
  const raw = Number(localStorage.getItem(KEY));
  return Number.isFinite(raw) && raw > 0 ? tidy(raw) : 1;
}

/** Set the size (clamped), save it and apply it. Returns what was set. */
export function setThumbSize(v: number): number {
  const next = tidy(v);
  try {
    localStorage.setItem(KEY, String(next));
  } catch {
    // Quota: the size lasts until the app closes.
  }
  applyThumbSize(next);
  document.dispatchEvent(new CustomEvent(THUMB_EVENT, { detail: next }));
  return next;
}

export function applyThumbSize(v: number = thumbSize()): void {
  document.documentElement.style.setProperty("--thumb-scale", String(v));
}

export const canGrow = (v: number = thumbSize()): boolean => v < THUMB_MAX - 0.001;
export const canShrink = (v: number = thumbSize()): boolean => v > THUMB_MIN + 0.001;

export const bigger = (): number => setThumbSize(snap(thumbSize() + THUMB_STEP));
export const smaller = (): number => setThumbSize(snap(thumbSize() - THUMB_STEP));
export const actualSize = (): number => setThumbSize(1);
