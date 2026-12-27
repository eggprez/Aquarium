/**
 * The short note in the player bar's state badge ("Subtitles off", "+10 s",
 * "Buffering — switching to 5 Mbps · 720p").
 *
 * Most notes are flashed for a moment. A quality move made by Auto is held
 * instead: it goes up as the move starts and stays until the new stream's
 * picture is moving, and for at least three seconds. Flashed like the others,
 * it was gone long before the reopened stream showed anything, and the change
 * it announced arrived unannounced (the Apple app's 2026-12-09 fix). The
 * notice goes up as the move is decided, here, rather than three seconds
 * before the swap as on Apple: a move handed over (handover.ts) is then
 * announced some seconds before the picture changes, by a swap between two
 * players or by a reload, and one that comes to nothing has its notice
 * replaced by a flashed "Staying at …" (adaptive.ts).
 */

/** How long a flashed note stays. */
export const FLASH_MS = 1800;
/** The least a held note stays up, for a stream that shows at once. */
export const MOVE_MIN_MS = 3000;
/** The most it waits for a stream that never shows. */
export const MOVE_MAX_MS = 60_000;

export class BarNote {
  text = "";
  private until = 0;
  /** Held for a move whose stream has not shown yet. */
  private holding = false;
  private shownAt = 0;
  /** The move's stream has started; `from` is where its first tick was. */
  private started = false;
  private from: number | null = null;

  constructor(private clock: () => number = () => Date.now()) {}

  /** Whether the badge should show the note now. */
  get showing(): boolean {
    return this.clock() < this.until;
  }

  /** Whether a move's note is waiting for its stream. */
  get held(): boolean {
    return this.holding && this.showing;
  }

  flash(text: string): void {
    this.text = text;
    this.until = this.clock() + FLASH_MS;
    this.holding = false;
  }

  /** A quality move's note, held until the stream it announces shows. */
  holdForMove(text: string): void {
    const now = this.clock();
    this.text = text;
    this.holding = true;
    this.shownAt = now;
    this.until = now + MOVE_MAX_MS;
    this.started = false;
    this.from = null;
  }

  /** A stream started (`aquarium-player-started`): the move's, if one is held. */
  streamStarted(): void {
    if (!this.holding) return;
    this.started = true;
    this.from = null;
  }

  /** A status tick. Returns true when it let a held note go. */
  status(st: { active?: boolean; position?: number; buffering?: boolean; paused?: boolean }): boolean {
    if (!this.holding || !this.started || !st.active) return false;
    const pos = st.position ?? 0;
    if (this.from === null) {
      this.from = pos;
      return false;
    }
    // The picture moving, or the stream open and paused by the viewer.
    const shown = !st.buffering && (pos > this.from + 0.5 || !!st.paused);
    if (!shown) return false;
    this.holding = false;
    this.until = Math.max(this.clock(), this.shownAt + MOVE_MIN_MS);
    return true;
  }

  clear(): void {
    this.text = "";
    this.until = 0;
    this.holding = false;
    this.started = false;
    this.from = null;
  }
}
