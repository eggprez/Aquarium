// src/playback.ts, the download queue when something goes wrong around it: the
// disk-space question turned down, the account going, the server away for a
// long time, the app closed mid-transfer, storage full, and a file that won't
// open.
import { afterEach, describe, expect, it, vi } from "vitest";
import { emitEvent, invokeCalls, mockJellyfin, onInvoke } from "../helpers/tauri";
import {
  SERVER,
  boot,
  clickDialog,
  dialog,
  dialogButtons,
  download,
  errorToasts,
  lastPlay,
  mockServer,
  movie,
  plays,
  recordEvents,
  settle,
  status,
  teardown,
  toasts,
} from "../helpers/playback";

afterEach(teardown);

const film = (id: string, extra: Record<string, any> = {}): any => ({
  Id: id,
  Type: "Movie",
  Name: `Film ${id}`,
  RunTimeTicks: 36_000_000_000,
  MediaSources: [{ Size: 20e9, Container: "mkv" }],
  ...extra,
});
const starts = (): string[] => invokeCalls("download_start").map((c) => c.args.req.item_id);
const retries = (): any[] => invokeCalls("download_retry").map((c) => c.args);
const progress = (item_id: string, state: string, extra: Record<string, any> = {}): void =>
  emitEvent("download-progress", { item_id, state, ...extra });
const queued = (pb: any): string[] => pb.getQueuedDownloads().map((p: any) => p.id);
const save = (entries: any[]) => localStorage.setItem("aquarium-dl-queue", JSON.stringify(entries));
const saved = (): any[] => JSON.parse(localStorage.getItem("aquarium-dl-queue") ?? "[]");
/** An entry another account left waiting. */
const anns = { owner: "ann", ownerName: "Ann" };

async function booted(opts: Parameters<typeof boot>[0] = {}) {
  const b = await boot(opts);
  mockServer();
  const Q = Object.fromEntries(b.api.DOWNLOAD_QUALITIES.map((q) => [q.name ?? "original", q]));
  return { ...b, Q };
}

describe("the disk-space question turned down", () => {
  it("for one entry frees its slot, and the queue goes on to the next (regression: it stopped)", async () => {
    const { pb, Q } = await booted();
    onInvoke("disk_free", 1 << 30);
    // Saved by a version that asked about each as its turn came.
    save([{ item: film("a"), q: Q["720p"] }, { item: film("b", { RunTimeTicks: 600_000_000 }), q: Q["720p"] }]);
    await pb.restoreDownloadQueue();
    await settle();
    expect(dialog()).not.toBeNull();
    onInvoke("disk_free", null);
    clickDialog("Cancel");
    await settle();
    expect(starts()).toEqual(["b"]);
    expect(pb.isDownloadArriving("a")).toBe(false);
  });

  it("is asked once for a season, not again for each episode", async () => {
    const { pb, Q } = await booted();
    onInvoke("disk_free", 1 << 30);
    const p = pb.downloadSeason([film("a"), film("b")], Q["720p"]);
    await settle();
    clickDialog(/anyway/i);
    await p;
    await settle();
    expect(starts()).toEqual(["a"]);
    progress("a", "complete");
    await settle();
    expect(dialog()).toBeNull();
    expect(starts()).toEqual(["a", "b"]);
  });
});

describe("whose downloads they are", () => {
  it("the account going sets the running one aside; what waits is kept for it", async () => {
    const { pb, Q } = await booted();
    await pb.downloadSeason([film("a"), film("b")], Q["720p"]);
    await settle();
    pb.holdDownloadsForAccount();
    expect(invokeCalls("download_pause").map((c) => c.args.itemId)).toEqual(["a"]);
    expect(saved().map((e) => [e.id ?? e.item.Id, e.owner, e.ownerName])).toEqual([
      ["a", "user-1", "tester"],
      ["b", "user-1", "tester"],
    ]);
  });

  it("another account's wait, name whose they are, and don't hold up this one's", async () => {
    const { pb, Q } = await booted();
    save([
      { kind: "retry", id: "r", title: "R", transcode: true, ...anns },
      { item: film("a"), q: Q["720p"], ...anns },
      { item: film("mine"), q: Q["720p"], owner: "user-1" },
    ]);
    await pb.restoreDownloadQueue();
    await settle();
    expect(starts()).toEqual(["mine"]);
    expect(retries()).toEqual([]);
    expect(pb.getQueuedDownloads()).toMatchObject([
      { id: "r", held: true, reason: "Waiting for Ann, who asked for it" },
      { id: "a", held: true, reason: "Waiting for Ann, who asked for it" },
    ]);
    // This account's menus offer it as if it weren't there, and asking takes it over.
    expect(pb.isDownloadArriving("a")).toBe(false);
    await pb.startDownload(film("a"), Q["720p"]);
    expect(queued(pb)).toEqual(["r", "a"]);
    expect(pb.getQueuedDownloads()[1]!.held).toBeUndefined();
  });

  it("they start when their account is back", async () => {
    const { pb, Q } = await booted();
    save([{ item: film("a"), q: Q["720p"], owner: "user-1" }]);
    await pb.restoreDownloadQueue();
    await settle();
    expect(starts()).toEqual(["a"]);
  });

  it("Start asks the server for it afresh, as this account, at the quality it was to have", async () => {
    const { pb } = await booted({ downloads: [download("r", { status: "paused", quality: "720p · 4.5 Mbps" })] });
    mockServer({ items: { r: film("r", { UserData: { PlaybackPositionTicks: 9, Played: false } }) } });
    save([{ kind: "retry", id: "r", title: "R", ...anns }]);
    await pb.restoreDownloadQueue();
    await pb.startHeldDownload("r");
    await settle();
    const req = invokeCalls("download_start")[0]!.args.req;
    expect(req.item_id).toBe("r");
    expect(req.meta).toMatchObject({ quality: "720p · 4.5 Mbps", position_ticks: 9, owner: "user-1", owner_name: "tester" });
    expect(retries()).toEqual([]);
  });

  it("Start on something this account can't see says so and leaves it waiting", async () => {
    const { pb, Q } = await booted();
    save([{ item: film("a"), q: Q["720p"], ...anns }]);
    await pb.restoreDownloadQueue();
    await pb.startHeldDownload("a");
    expect(errorToasts()[0]).toMatch(/^Couldn't start that download/);
    expect(queued(pb)).toEqual(["a"]);
  });

  it("a refused sign-in keeps the download and starts nothing else when the session is over", async () => {
    const { pb, Q } = await booted();
    mockJellyfin([[/^\/Items/, { __status: 401 }]]);
    await pb.downloadSeason([film("a"), film("b"), film("c")], Q["720p"]);
    await settle();
    progress("a", "error", { message: "server returned 401 Unauthorized", retry_in: null });
    await settle();
    expect(starts()).toEqual(["a"]);
    expect(queued(pb)).toEqual(["a", "b", "c"]);
  });

  it("a refusal of the one download is a failure like any other", async () => {
    const { pb, Q } = await booted();
    mockJellyfin([[/^\/Items/, { Items: [] }]]);
    await pb.downloadSeason([film("a"), film("b")], Q["720p"]);
    await settle();
    progress("a", "error", { message: "server returned 401 Unauthorized", retry_in: null });
    await settle();
    expect(queued(pb)).toEqual([]);
    expect(starts()).toEqual(["a", "b"]);
  });
});

describe("the server away for a long time", () => {
  it("everything waits for it, attempts used up or not, and carries on when it is back", async () => {
    const { pb, api, Q } = await booted();
    await pb.downloadSeason([film("a"), film("b")], Q["720p"]);
    await settle();
    onInvoke("jf_ping", false);
    progress("a", "error", { message: "request failed: connection refused", retry_in: null });
    await settle();
    expect(pb.getQueuedDownloads()).toMatchObject([{ id: "a", reason: "Waiting for the server" }, { id: "b" }]);
    expect(pb.getQueuedDownloads()[0]!.retryAt).toBeUndefined();
    await vi.advanceTimersByTimeAsync(60 * 60_000);
    expect(retries()).toEqual([]);
    onInvoke("jf_ping", true);
    await api.checkOnline();
    await settle();
    // By hand, which counts its attempts from the start again.
    expect(retries()).toEqual([{ itemId: "a", manual: true }]);
  });

  it("a scheduled retry becomes the wait, unless it was taken out meanwhile", async () => {
    const { pb, Q } = await booted();
    await pb.startDownload(film("a"), Q["720p"]);
    onInvoke("jf_ping", false);
    progress("a", "error", { message: "stalled", retry_in: 5 });
    await settle();
    expect(pb.getQueuedDownloads()).toMatchObject([{ id: "a", reason: "Waiting for the server" }]);

    const c = await booted();
    await c.pb.startDownload(film("a"), c.Q["720p"]);
    let answer!: (v: boolean) => void;
    onInvoke("jf_ping", () => new Promise<boolean>((r) => (answer = r)));
    progress("a", "error", { message: "stalled", retry_in: 5 });
    c.pb.cancelQueuedDownload("a");
    answer(false);
    await settle();
    expect(queued(c.pb)).toEqual([]);
  });

  it("with the server there, or a reason of its own, a failure is still a failure", async () => {
    const { pb, Q } = await booted();
    await pb.startDownload(film("a"), Q["720p"]);
    progress("a", "error", { message: "request failed: x", retry_in: null });
    await settle();
    expect(queued(pb)).toEqual([]);
    await pb.startDownload(film("b"), Q["720p"]);
    onInvoke("jf_ping", false);
    progress("b", "error", { message: "server returned 404 Not Found", retry_in: null });
    await settle();
    expect(queued(pb)).toEqual([]);
  });
});

describe("picking up after a restart", () => {
  const interrupted = (id: string, extra: Record<string, any> = {}) =>
    download(id, { status: "error", error: "interrupted", request: { url: `${SERVER}/Items/${id}/Download` }, ...extra });

  it("what was mid-transfer goes first, through the queue", async () => {
    const { pb, Q } = await booted({ downloads: [interrupted("x"), interrupted("anns", anns && { owner: "ann", owner_name: "Ann" })] });
    save([{ item: film("a"), q: Q["720p"] }]);
    await pb.restoreDownloadQueue();
    await settle();
    expect(retries()).toEqual([{ itemId: "x", manual: false }]);
    expect(pb.getQueuedDownloads()).toMatchObject([{ id: "anns", held: true }, { id: "a" }]);
  });

  it("stays put while downloads are paused", async () => {
    const { pb } = await booted({ config: { downloads_paused: true }, downloads: [interrupted("x")] });
    await pb.restoreDownloadQueue();
    await settle();
    expect(retries()).toEqual([]);
    expect(queued(pb)).toEqual(["x"]);
  });

  it("nothing starts before its failure could be heard", async () => {
    const { pb } = await booted({ downloads: [interrupted("x")] });
    onInvoke("download_retry", ({ itemId }: any) => {
      progress(itemId, "error", { message: "stream error", retry_in: 5 });
      return null;
    });
    await pb.restoreDownloadQueue();
    await settle();
    expect(pb.getQueuedDownloads()).toMatchObject([{ id: "x", retry: true }]);
  });

  it("a replacement for a finished download is still wanted", async () => {
    const { pb, Q } = await booted({ downloads: [download("a"), interrupted("a", { replacing: true })] });
    save([{ item: film("a"), q: Q["1080p"] }]);
    await pb.restoreDownloadQueue();
    await settle();
    expect(starts()).toEqual(["a"]);
  });

  it("subtitles a finished download is without are fetched, and again when the server is back", async () => {
    const own = { request: { url: `${SERVER}/Items/a/Download` }, subtitles_settled: false };
    const { pb, api } = await booted({
      downloads: [
        download("a", own),
        download("settled", { ...own, subtitles_settled: true }),
        download("elsewhere", { ...own, request: { url: "http://other:8096/Items/x/Download" } }),
      ],
    });
    onInvoke("download_fetch_subtitles", null);
    const fetched = () => invokeCalls("download_fetch_subtitles").map((c) => c.args.itemId);
    await pb.restoreDownloadQueue();
    await settle();
    expect(fetched()).toEqual(["a"]);
    onInvoke("jf_ping", false);
    await api.checkOnline();
    onInvoke("jf_ping", true);
    await api.checkOnline();
    await settle();
    expect(fetched()).toEqual(["a", "a"]);
  });
});

describe("the queue itself", () => {
  it("a download that completes as it is paused is not fetched again", async () => {
    const { pb, Q } = await booted();
    await pb.startDownload(film("a"), Q["720p"]);
    await pb.setDownloadsPaused(true);
    expect(queued(pb)).toEqual(["a"]);
    progress("a", "complete");
    expect(queued(pb)).toEqual([]);
    await pb.setDownloadsPaused(false);
    await settle();
    expect(retries()).toEqual([]);
  });

  it("is saved without the parts of an item nothing reads", async () => {
    const { pb, Q } = await booted({ config: { downloads_paused: true } });
    await pb.startDownload(film("a", { People: Array(500).fill({ Name: "Someone" }) }), Q["720p"]);
    expect(saved()[0].item.People).toBeUndefined();
    expect(saved()[0].item.MediaSources[0].Size).toBe(20e9);
  });

  it("says once that it couldn't be saved", async () => {
    const { pb, Q } = await booted({ config: { downloads_paused: true } });
    const set = vi.spyOn(Storage.prototype, "setItem").mockImplementation(() => {
      throw new DOMException("full", "QuotaExceededError");
    });
    await pb.startDownload(film("a"), Q["720p"]);
    await pb.startDownload(film("b"), Q["720p"]);
    set.mockRestore();
    expect(errorToasts()).toEqual(["The download queue couldn't be saved, so it won't be here after a restart"]);
  });

  it("a failed download asked for again with its season is queued; one that is here is not", async () => {
    const { pb, Q } = await booted({ downloads: [download("bad", { status: "error" }), download("good")] });
    expect(await pb.downloadSeason([film("bad"), film("good")], Q["720p"])).toEqual({ queued: 1, skipped: 1 });
    expect(starts()).toEqual(["bad"]);
  });
});

describe("a downloaded file that won't open", () => {
  it("plays from the server instead, from where it was", async () => {
    const { pb } = await booted();
    mockServer({ items: { d1: movie("d1", { Name: "Reef" }) } });
    await pb.playLocal(download("d1"));
    status({ position: 75, duration: 1000 });
    status({ active: false, ended: true, error: "read error", position: 75, duration: 1000 });
    await settle();
    expect(dialog()).toBeNull();
    expect(plays()).toHaveLength(2);
    expect(lastPlay()).toMatchObject({ start_seconds: 75, ctx: { item_id: "d1" } });
    expect(lastPlay().url).toMatch(/^http:/);
    expect(toasts()).toContain("The download of “Reef” wouldn't open. Playing it from the server");
    expect(pb.isAutoplayPending()).toBe(false);
  });

  it("also when it never started", async () => {
    const { pb } = await booted();
    mockServer({ items: { d1: movie("d1") } });
    onInvoke("player_play", ({ req }: any) => {
      if (req.url.startsWith("/downloads")) throw "no such file";
      return null;
    });
    await pb.playLocal(download("d1", { position_ticks: 0 }));
    await settle();
    expect(dialog()).toBeNull();
    expect(lastPlay().url).toMatch(/^http:/);
  });

  it("with no server to turn to, the card says what was wrong and the player is let go", async () => {
    const { pb } = await booted();
    const gone = recordEvents("aquarium-autoplay-none");
    await pb.playLocal(download("d1"));
    status({ active: false, ended: true, error: "read error", position: 0, duration: 1000 });
    await settle();
    expect(dialog()?.textContent).toContain("read error");
    expect(gone).toHaveLength(1);
    expect(plays()).toHaveLength(1);
  });

  it("offline there is only the card", async () => {
    const { pb, api } = await booted();
    onInvoke("jf_ping", false);
    await api.checkOnline();
    await pb.playLocal(download("d1"));
    status({ active: false, ended: true, error: "read error", position: 5, duration: 1000 });
    expect(dialog()).not.toBeNull();
  });
});

describe("a title with several versions", () => {
  const HOUR = 36_000_000_000;
  const two = (id: string, extra: Record<string, any> = {}): any =>
    film(id, {
      RunTimeTicks: HOUR,
      MediaSources: [
        { Id: id, Name: "4K", Size: 20e9, Container: "mkv", RunTimeTicks: HOUR },
        { Id: `${id}-hd`, Name: "1080p", Size: 9e9, Container: "mp4", RunTimeTicks: HOUR - 1 },
      ],
      ...extra,
    });
  const reqs = (): any[] => invokeCalls("download_start").map((c) => c.args.req);
  const QUESTION = "Which version do you want to download?";
  const original = (api: any) => api.DOWNLOAD_QUALITIES[0];

  it("is asked about, and everything about the download is the chosen version's", async () => {
    const { pb, api } = await booted();
    const done = pb.startDownload(two("a"), original(api));
    await settle();
    expect(dialog()!.textContent).toContain(QUESTION);
    expect(dialogButtons()).toEqual(["4K", "1080p", "Cancel"]);
    expect(starts()).toEqual([]);
    clickDialog("1080p");
    await done;
    await settle();
    expect(reqs()[0]).toMatchObject({ item_id: "a", url: `${SERVER}/Items/a-hd/Download`, estimated_bytes: 9e9 });
    expect(reqs()[0].meta).toMatchObject({ media_source_id: "a-hd", version: "1080p", run_time_ticks: HOUR - 1 });
  });

  it("is asked about every time, and Cancel downloads nothing", async () => {
    const { pb, api } = await booted();
    for (let i = 0; i < 2; i++) {
      const done = pb.startDownload(two("a"), original(api));
      await settle();
      expect(dialog()!.textContent).toContain(QUESTION);
      clickDialog("Cancel");
      await done;
    }
    expect(starts()).toEqual([]);
    expect(pb.getQueuedDownloads()).toEqual([]);
  });

  it("is not asked about when a menu settled it, and one version is never asked about", async () => {
    const { pb, api } = await booted();
    await pb.startDownload({ ...two("a"), DownloadVersion: "4K" }, original(api));
    await settle();
    expect(dialog()).toBeNull();
    expect(reqs()[0].meta.version).toBe("4K");
    progress("a", "complete");
    await settle();
    await pb.startDownload(film("b"), original(api));
    await settle();
    expect(dialog()).toBeNull();
    expect(starts()).toEqual(["a", "b"]);
    expect(reqs()[1].meta).not.toHaveProperty("version");
    expect(reqs()[1].meta).not.toHaveProperty("media_source_id");
  });

  it("a batch asks once, and an episode without that version takes its first", async () => {
    const { pb, api } = await booted();
    const done = pb.downloadSeason([two("a"), film("b"), two("c")], original(api));
    await settle();
    expect(dialogButtons()).toEqual(["4K", "1080p", "Cancel"]);
    clickDialog("1080p");
    expect(await done).toEqual({ queued: 3, skipped: 0 });
    await settle();
    expect(dialog()).toBeNull();
    expect(reqs()[0].meta.version).toBe("1080p");
    expect(pb.getQueuedDownloads().map((p) => p.quality)).toEqual([
      original(api).label,
      `1080p · ${original(api).label}`,
    ]);
  });

  it("a batch turned down queues nothing", async () => {
    const { pb, api } = await booted();
    const done = pb.downloadSeason([two("a"), two("b")], original(api));
    await settle();
    clickDialog("Cancel");
    expect(await done).toMatchObject({ queued: 0, cancelled: true });
    expect(starts()).toEqual([]);
  });

  it("starting one over asks too, before anything is stopped", async () => {
    const { pb, api, Q } = await booted();
    await pb.startDownload({ ...two("a"), DownloadVersion: "4K" }, original(api));
    await settle();
    const done = pb.redownload([two("a")], Q["720p"]);
    await settle();
    expect(dialog()!.textContent).toContain(QUESTION);
    clickDialog("Cancel");
    expect(await done).toMatchObject({ cancelled: true });
    expect(invokeCalls("download_cancel")).toEqual([]);
  });

  it("keeps its version across a relaunch", async () => {
    const { pb, api } = await booted();
    save([{ item: { ...film("a"), DownloadVersion: "1080p", MediaSources: [{ Id: "a-hd", Size: 9e9, Container: "mp4" }] }, q: original(api), owner: "user-1" }]);
    await pb.restoreDownloadQueue();
    await settle();
    expect(reqs()[0].url).toBe(`${SERVER}/Items/a-hd/Download`);
    expect(reqs()[0].meta).toMatchObject({ media_source_id: "a-hd", version: "1080p" });
  });

  it("keeps its version when another account's is started here", async () => {
    const { pb } = await booted({
      downloads: [download("r", { status: "paused", quality: "Original quality", media_source_id: "r-hd", version: "1080p" })],
    });
    mockServer({ items: { r: two("r") } });
    save([{ kind: "retry", id: "r", title: "R", ...anns }]);
    await pb.restoreDownloadQueue();
    await pb.startHeldDownload("r");
    await settle();
    expect(dialog()).toBeNull();
    expect(reqs()[0].url).toBe(`${SERVER}/Items/r-hd/Download`);
    expect(reqs()[0].meta.version).toBe("1080p");
  });

  it("says so when the version it was to be has gone, and takes no other", async () => {
    const { pb, api } = await booted();
    mockServer({ items: { a: film("a", { MediaSources: [{ Id: "a", Name: "4K", Container: "mkv" }] }) } });
    save([{ item: { ...film("a"), DownloadVersion: "1080p", MediaSources: [{ Id: "a-hd" }] }, q: original(api), ...anns }]);
    await pb.restoreDownloadQueue();
    await pb.startHeldDownload("a");
    expect(errorToasts()[0]).toContain("the 1080p version is no longer on the server");
    expect(starts()).toEqual([]);
  });
});
