// Which version of a title to download, when the server has several: the
// choices, and an item put in the version chosen. The Apple app's
// `DownloadVersions`. The person is asked every time; nothing is remembered.
//
// A version is a media source ("2160p HEVC", "1080p H264"), each a file of its
// own. The choice travels as the item with that source first and its name in
// `DownloadVersion`: address, size, tracks and length are all read from the
// first source, and so from the chosen one.

export interface VersionChoice {
  label: string;
  /** One title's file by its id; for a batch, the version of that name, or
   *  with a picture of that size, in every episode that has one. */
  by: "id" | "name" | "picture";
  value: string;
}

/** The server's name for a version, else its container. */
export function versionLabel(ms: any): string {
  return ms?.Name || String(ms?.Container ?? "").toUpperCase() || "Version";
}

/** The versions there is a choice between: none for one file, none for music
 *  and audiobooks, which the server gives one file each. */
export function versionsOf(item: any): any[] {
  if (item?.Type === "Audio" || item?.Type === "AudioBook") return [];
  const all = (item?.MediaSources ?? []).filter((m: any) => m?.Id);
  return all.length > 1 ? all : [];
}

/** "4K", "1080p": the picture size of a version. */
function pictureOf(ms: any): string | null {
  const v = (ms?.MediaStreams ?? []).find((s: any) => s?.Type === "Video");
  const h = v?.Height ?? 0;
  const w = v?.Width ?? 0;
  if (!h) return null;
  if (h >= 2000 || w >= 3800) return "4K";
  if (h >= 1000 || w >= 1800) return "1080p";
  if (h >= 700 || w >= 1200) return "720p";
  if (h >= 550) return "576p";
  if (h >= 400) return "480p";
  return `${h}p`;
}

function inSource(item: any, ms: any): any {
  return {
    ...item,
    RunTimeTicks: ms.RunTimeTicks || item.RunTimeTicks,
    MediaSources: [ms, ...item.MediaSources.filter((m: any) => m !== ms)],
    DownloadVersion: versionLabel(ms),
  };
}

const unique = (list: string[]): string[] => [...new Set(list)];

/**
 * What to ask before downloading these; empty when none has several versions.
 * One title: its versions. A batch: the names found, once each, when at least
 * two episodes share one; when no two do (names made of file names), the
 * picture sizes; the names after all where the sizes say nothing either.
 */
export function versionChoices(items: any[]): VersionChoice[] {
  const several = items.map(versionsOf).filter((v) => v.length);
  if (!several.length) return [];
  if (items.length === 1) return several[0]!.map((m) => ({ label: versionLabel(m), by: "id", value: m.Id }));
  const names = several.map((v) => unique(v.map(versionLabel)));
  const all = unique(names.flat());
  const shared = several.length === 1 || all.some((n) => names.filter((l) => l.includes(n)).length > 1);
  if (!shared) {
    const sizes = unique(several.flatMap((v) => v.map(pictureOf).filter((p): p is string => !!p)));
    if (sizes.length > 1) return sizes.map((s) => ({ label: s, by: "picture", value: s }));
  }
  return all.map((n) => ({ label: n, by: "name", value: n }));
}

/** `item` in the version chosen; one without it keeps its first. */
export function inVersion(item: any, choice: VersionChoice): any {
  const all = versionsOf(item);
  if (!all.length) return item;
  const found = all.find((m) =>
    choice.by === "id" ? m.Id === choice.value
    : choice.by === "name" ? versionLabel(m) === choice.value
    : pictureOf(m) === choice.value
  );
  return inSource(item, found ?? all[0]);
}

/** Whether something here has several versions and none has been chosen. */
export function versionUnasked(items: any[]): boolean {
  return items.some((i) => !i?.DownloadVersion && versionsOf(i).length > 0);
}

/**
 * An item asked for again, in the version noted for a download of it: by id,
 * else by name (a file scanned again has a new id). With no name noted the
 * title had one version and the first stands. Null when the version is not on
 * the server any more.
 */
export function inNotedVersion(item: any, id?: string | null, name?: string | null): any | null {
  if (!name) return item;
  const all = (item?.MediaSources ?? []).filter((m: any) => m?.Id);
  const found = all.find((m: any) => m.Id === id) ?? all.find((m: any) => versionLabel(m) === name);
  return found ? { ...inSource(item, found), DownloadVersion: name } : null;
}

/** What a row says of a download: its version, when the title had several,
 *  and its quality. */
export function versionedQuality(version?: string | null, quality?: string | null): string {
  return [version, quality].filter(Boolean).join(" · ");
}
