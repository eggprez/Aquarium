// What a browse window (windows.ts) may ask the main window to do: the calls
// that start playback, fill a queue or start a download. Each name is the one
// the guard at the top of that function sends (`callMain("playItem", …)` in
// playback.ts, `callMain("audio.play", …)` in audio.ts, …), and the function
// here is the same one, now running where the player and the queues live.
//
// Picture-bearing starts bring the main window forward, since that is where
// the picture is; music and queueing leave it where it is.
import * as audio from "./audio";
import {
  downloadSeason,
  playChannelUrl,
  playItem,
  playLocal,
  playQueued,
  playSyncTest,
  queueLater,
  queueNext,
  redownload,
  startDownload,
  startLocalShuffle,
} from "./playback";
import { startStation } from "./views/musicCommon";
import type { Handler } from "./windows";

export function browseCalls(raise: () => void): Record<string, Handler> {
  const shown =
    <A extends any[], R>(fn: (...a: A) => R) =>
    (...a: A): R => {
      raise();
      return fn(...a);
    };
  return {
    playItem: shown(playItem),
    playChannelUrl: shown(playChannelUrl),
    playLocal: shown(playLocal),
    startLocalShuffle: shown(startLocalShuffle),
    playQueued: shown(playQueued),
    playSyncTest: shown(playSyncTest),
    queueNext,
    queueLater,
    startDownload,
    downloadSeason,
    redownload,
    "audio.play": audio.play,
    "audio.replaceUpNext": audio.replaceUpNext,
    "audio.playNext": audio.playNext,
    "audio.playLater": audio.playLater,
    "music.startStation": startStation,
  };
}
