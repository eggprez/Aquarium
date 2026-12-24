// What the download queue (playback.ts) needs to decide things with, kept
// apart from the running of it: what a failure means, whose an entry is, and
// how an entry is written down.

import { versionLabel, versionsOf } from "./downloadVersions";

/** Whose download it is: the account that asked for it. */
export interface Owned {
  /** User id. Absent on entries from before it was kept, which are anyone's. */
  owner?: string;
  ownerName?: string;
}

/** Waiting for its account rather than its turn. */
export function isHeldFor(e: Owned, userId: string | undefined): boolean {
  return !!e.owner && e.owner !== userId;
}

/** Why a held entry waits, in the Apple app's words. */
export function heldReason(e: Owned): string {
  return e.ownerName ? `Waiting for ${e.ownerName}, who asked for it` : "Waiting for the account that asked for it";
}

/**
 * Whether a failure is one a server that is away also causes, as against one
 * about this download (missing, not allowed, disk full). The backend's words:
 * `is_retryable` in downloads.rs.
 */
export function mayBeOutage(message: unknown): boolean {
  const m = String(message ?? "");
  if (/^(request failed|stream error|stalled)/.test(m)) return true;
  const status = /^server returned (\d+)/.exec(m);
  return !!status && Number(status[1]) >= 500;
}

/** The server turned the sign-in down rather than the download. */
export function isSignInRefused(message: unknown): boolean {
  return /^server returned 401\b/.test(String(message ?? ""));
}

const ITEM_FIELDS = [
  "Id", "Name", "Type", "SeriesId", "SeriesName", "SeasonId", "ParentIndexNumber", "IndexNumber",
  "ProductionYear", "RunTimeTicks", "Overview", "ImageTags", "PrimaryImageTag", "SeriesPrimaryImageTag",
  "Container", "Size",
];

/**
 * An item cut down to what starting its download reads (`beginDownload` and
 * the api.ts functions it calls). Items arrive with their cast, chapters and
 * every stream described, several kilobytes each, and a long queue of them
 * was more than localStorage holds: nothing of it was saved.
 */
export function itemForQueue(item: any): any {
  const out: any = {};
  for (const k of ITEM_FIELDS) if (item?.[k] != null) out[k] = item[k];
  // The version chosen, which the one source kept below is. A title with
  // several that got here unasked is having its first.
  const version = item?.DownloadVersion ?? (versionsOf(item).length ? versionLabel(item.MediaSources[0]) : null);
  if (version) out.DownloadVersion = version;
  const ud = item?.UserData;
  if (ud) out.UserData = { PlaybackPositionTicks: ud.PlaybackPositionTicks, Played: ud.Played };
  const ms = item?.MediaSources?.[0];
  if (ms) {
    const audio = (ms.MediaStreams ?? []).filter((s: any) => s?.Type === "Audio");
    out.MediaSources = [
      {
        Id: ms.Id,
        Size: ms.Size,
        Container: ms.Container,
        DefaultAudioStreamIndex: ms.DefaultAudioStreamIndex,
        // One track is no choice to make.
        MediaStreams: audio.length > 1 ? audio : [],
      },
    ];
  }
  return out;
}
