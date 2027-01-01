/**
 * A stream playing sound with no picture: the Apple app's `onNoPicture`.
 *
 * mpv reports `vo-configured` once a video output is up. A video that has
 * played for a while with it still false has nothing this machine can show:
 * either no video track at all (a channel sending sound only), or one the
 * decoder couldn't take. Nothing has failed, so this is not the error card;
 * the first answer is to ask the server for a version that plays, and failing
 * that to say what the stream holds.
 */

/** Seconds of playback with no picture before it counts. */
export const NO_PICTURE_AFTER_S = 8;

/** Whether `item` is meant to have a picture at all. */
export function expectsPicture(item: any): boolean {
  if (!item) return false;
  const type = item.Type ?? item.type;
  if (type === "Audio" || type === "AudioBook" || type === "MusicAlbum") return false;
  if (item.MediaType === "Audio") return false;
  // A radio channel, from Jellyfin's guide or an M3U list.
  if (item.ChannelType === "Radio" || item.radio === true) return false;
  return true;
}

/**
 * What to tell someone about a stream with no picture, from mpv's track list.
 * Names the video codec when there is a track, since that is what the server
 * needs changing.
 */
export function noPictureDetail(tracks: any[], canTranscode = true): string {
  const video = (tracks ?? []).find((t) => t?.type === "video" && !t.albumart && !t.image);
  if (!video) {
    return "There is no video track in it: the source is sending sound only.";
  }
  const codec = String(video.codec ?? "").toUpperCase() || "its codec";
  return `Its video (${codec}) couldn't be decoded on this computer. ${
    canTranscode
      ? "A transcode to H.264 from the server would play."
      : "The server could convert it, but your account can't use transcoding there."
  }`;
}

/**
 * Watches one playback for a missing picture. Fed every player status; says
 * yes once, when the stream has played `NO_PICTURE_AFTER_S` seconds (not
 * paused, not buffering) without a video output.
 */
export class NoPictureWatch {
  private played = 0;
  private lastPos: number | null = null;
  private fired = false;

  constructor(private readonly expects: boolean) {}

  /** True the one time the picture is found to be missing. */
  feed(st: { position?: number; paused?: boolean; buffering?: boolean; vo_configured?: boolean }): boolean {
    if (!this.expects || this.fired) return false;
    if (st.vo_configured) {
      // A picture came up; nothing to watch for in this playback.
      this.fired = true;
      return false;
    }
    const pos = typeof st.position === "number" ? st.position : null;
    if (pos !== null && this.lastPos !== null && !st.paused && !st.buffering) {
      const step = pos - this.lastPos;
      // A seek is not playing time.
      if (step > 0 && step < 2) this.played += step;
    }
    this.lastPos = pos;
    if (this.played >= NO_PICTURE_AFTER_S) {
      this.fired = true;
      return true;
    }
    return false;
  }
}
