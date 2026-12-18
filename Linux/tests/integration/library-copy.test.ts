// src/libraryCopy.ts against the QA Jellyfin: the first sync, a second one
// that only asks what changed (MinDateLastSaved and the lean user-data sweep
// the server must accept), and the answers it gives.
import { afterAll, beforeEach, describe, expect, it, vi } from "vitest";
import { qa } from "../helpers/qa";
import { fxLibrary } from "../helpers/api-qa";

beforeEach(() => vi.resetModules());
afterAll(() => localStorage.removeItem("aquarium.library-copy"));

async function fetchQa(path: string): Promise<any> {
  const r = await qa!.request(path);
  if (r.status !== 200) throw new Error(`${r.status} on ${path}`);
  return r.body;
}

describe.skipIf(!qa)("QA server: the Library Copy", () => {
  it("syncs the video libraries in full, then again by what changed, and answers like the server", async () => {
    localStorage.clear();
    const copy = await import("../../src/libraryCopy");
    const api = await import("../../src/api");
    const calls: string[] = [];
    const f = (p: string) => {
      calls.push(p);
      return fetchQa(p);
    };
    await copy.setEnabled(true, f, qa!.userId, api.VIDEO_COLLECTION_TYPES);
    const st = copy.status();
    expect(st.error).toBeNull();
    expect(st.ready).toBe(true);
    expect(st.items).toBeGreaterThan(0);
    const films = fxLibrary("Fixture Films");
    const local = copy.libraryItems(films, { includeTypes: "Movie", sortBy: "SortName", limit: 500 })!;
    const server = await fetchQa(
      `/Items?userId=${qa!.userId}&ParentId=${films}&Recursive=true&IncludeItemTypes=Movie&SortBy=SortName&SortOrder=Ascending&Limit=500`
    );
    expect(local.TotalRecordCount).toBe(server.TotalRecordCount);
    expect(local.Items.map((i) => i.Id).sort()).toEqual(server.Items.map((i: any) => i.Id).sort());
    // No music in the copy.
    expect(calls.some((c) => c.includes(fxLibrary("Fixture Music")))).toBe(false);

    // The second sync: the server accepts the delta queries, nothing is lost.
    calls.length = 0;
    await copy.sync(f, qa!.userId, api.VIDEO_COLLECTION_TYPES);
    expect(copy.status().error).toBeNull();
    expect(calls.some((c) => c.includes("MinDateLastSaved="))).toBe(true);
    expect(calls.some((c) => c.includes("Fields=&EnableImages=false"))).toBe(true);
    expect(copy.status().items).toBe(st.items);
  });
});
