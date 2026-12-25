// Jellyfin API client.
//
// Nothing here talks to the network. Every request is handed to the Rust side
// (`server.rs`), which adds the access token, checks the server is still the
// one we signed in to, and hands back a status and a body. The token has never
// been in this file since; a script that gets into the webview has no
// credential to steal and no way to reach an outside host anyway — the window
// holds no HTTP permission and the CSP forbids it.
import { invoke } from "@tauri-apps/api/core";
import * as libraryCopy from "./libraryCopy";
import { versionsOf } from "./downloadVersions";

export interface Session {
  server: string;
  userId: string;
  userName: string;
  deviceId: string;
  /** Whether the connection to the server is encrypted. */
  secure: boolean;
}

/** What a server said about itself when probed, before any sign-in. */
export interface ServerProbe {
  server: string;
  secure: boolean;
  server_id: string | null;
  server_name: string | null;
  version: string | null;
}

let session: Session | null = null;
let appConfig: any = {};
let offline = false;

export function getSession(): Session | null {
  return session;
}

// Errors from Rust arrive as "<kind>|<message>" so the difference between "the
// network is down" and "that is not the server you signed in to" survives the
// trip across the IPC boundary.
interface ApiError {
  kind: "offline" | "identity" | "auth" | "config" | "server";
  message: string;
}

function splitError(e: any): ApiError {
  const raw = typeof e === "string" ? e : e?.message ?? String(e);
  const i = raw.indexOf("|");
  const kind = i > 0 ? raw.slice(0, i) : "";
  if (["offline", "identity", "auth", "config", "server"].includes(kind)) {
    return { kind: kind as ApiError["kind"], message: raw.slice(i + 1) };
  }
  return { kind: "server", message: raw };
}

/**
 * The address we have saved is answering as a different Jellyfin install than
 * the one the session belongs to. That is either a moved server or someone
 * editing config.json to point the client — and its token — somewhere else, so
 * it stops the app rather than degrading to offline mode.
 */
function announceIdentityChange(message: string): void {
  document.dispatchEvent(
    new CustomEvent("aquarium-server-identity", { detail: { message } })
  );
}

// ---------- Connectivity ----------
// A saved session with an unreachable server is "offline", not "logged out".
// State flips are broadcast as `aquarium-connectivity` so the shell can react.

export function isOffline(): boolean {
  return offline;
}

function setOffline(v: boolean): void {
  if (offline === v) return;
  offline = v;
  document.dispatchEvent(new CustomEvent("aquarium-connectivity", { detail: { offline: v } }));
}

/** Probe the saved server. Updates the offline flag; true when reachable. */
export async function checkOnline(): Promise<boolean> {
  if (!session) return false;
  try {
    const ok = await invoke<boolean>("jf_ping");
    setOffline(!ok);
    return ok;
  } catch (e) {
    const { kind, message } = splitError(e);
    if (kind === "identity") {
      announceIdentityChange(message);
      return false;
    }
    setOffline(true);
    return false;
  }
}

/**
 * A failed request says the server *may* be unreachable; one probe decides.
 * The request itself is not enough: a resolver with no network under it yet —
 * the seconds after a wake, a Wi-Fi hand-off — fails instantly, and taking
 * that as the verdict put the app in offline mode on the strength of a single
 * failure it never re-checked. The probe (`ping` in server.rs) retries a fast
 * failure before answering, and the burst of requests a page makes shares one
 * probe rather than each starting its own.
 */
let offlineProbe: Promise<boolean> | null = null;

async function confirmOffline(): Promise<void> {
  if (offline || !session) return;
  if (!offlineProbe) {
    offlineProbe = checkOnline().finally(() => {
      offlineProbe = null;
    });
  }
  await offlineProbe;
}

export function getConfig(): any {
  return appConfig;
}

export async function loadConfig(): Promise<any> {
  appConfig = await invoke("config_load");
  // `has_token` rather than the token itself: the config the frontend sees no
  // longer carries the credential, only the fact that one is stored.
  if (appConfig.server && appConfig.has_token && appConfig.user_id) {
    session = {
      server: appConfig.server,
      userId: appConfig.user_id,
      userName: appConfig.user_name ?? "",
      deviceId: appConfig.device_id,
      secure: String(appConfig.server).startsWith("https://"),
    };
  } else {
    session = null;
  }
  return appConfig;
}

export async function saveConfig(patch: Record<string, any>): Promise<void> {
  appConfig = { ...appConfig, ...patch };
  // Only the keys that changed: the backend merges, and a whole copy sent from
  // here could carry stale values for keys it owns (the server, the signed-in
  // user, the saved accounts) back over newer ones.
  await invoke("config_save", { cfg: patch });
}

export async function api(
  path: string,
  opts: { method?: string; body?: any } = {}
): Promise<any> {
  let res: { status: number; body: any };
  try {
    res = await invoke("jf_request", {
      path,
      method: opts.method ?? "GET",
      body: opts.body ?? null,
    });
  } catch (e) {
    const { kind, message } = splitError(e);
    if (kind === "offline") {
      void confirmOffline();
      throw new Error(message);
    }
    if (kind === "identity") {
      announceIdentityChange(message);
      throw new Error(message);
    }
    throw new Error(message);
  }
  setOffline(false);
  // A revoked or expired token answers 401 on every endpoint, so without this
  // branch the whole app reads as broken — each page failing with its own
  // "Server error 401" and no route back to the sign-in screen.
  if (res.status === 401 && session) {
    await expireSession();
    throw new Error("Your session has expired — please sign in again");
  }
  if (res.status < 200 || res.status >= 300) {
    throw new Error(`Server error ${res.status} on ${path.split("?")[0]}`);
  }
  return res.body;
}

// ---------- Auth ----------

/**
 * Find out what is at an address, before any credential is sent to it. A bare
 * hostname is tried over https first — see `server.rs`. The returned `secure`
 * flag is what the sign-in screen warns on.
 */
export async function probeServer(server: string): Promise<ServerProbe> {
  try {
    return await invoke<ServerProbe>("jf_probe", { server });
  } catch (e) {
    throw new Error(splitError(e).message);
  }
}

/**
 * Sign in. The password goes straight to Rust and the access token never comes
 * back out — it is written to the keyring there, and every later request is
 * made on this session's behalf by the backend.
 */
export async function login(
  server: string,
  username: string,
  password: string
): Promise<Session> {
  let res: any;
  try {
    res = await invoke("jf_login", { server, username, password });
  } catch (e) {
    throw new Error(splitError(e).message);
  }
  await loadConfig();
  session = {
    server: res.server,
    userId: res.user_id,
    userName: res.user_name ?? "",
    deviceId: res.device_id,
    secure: !!res.secure,
  };
  setOffline(false);
  return session;
}

/**
 * Sign out. Resolves to whether the server actually confirmed the token was
 * revoked; when it didn't, the backend keeps retrying and the caller should
 * say so rather than let the user believe the session is dead.
 */
export async function logout(): Promise<{ revoked: boolean; pending: boolean }> {
  let res: any = { revoked: false, pending: false };
  try {
    res = await invoke("jf_logout");
  } catch (e) {
    throw new Error(splitError(e).message);
  } finally {
    session = null;
    await loadConfig().catch(() => {});
  }
  return { revoked: !!res.revoked, pending: !!res.pending };
}

// ---------- What the account may convert ----------
// Whoever runs a Jellyfin server can stop an account converting video. Auto,
// every rung below Direct and every download but Original are the server
// converting video, so those choices are shown blurred and dead while it
// won't, and come back the moment it will: the Apple app's
// `TranscodeAccess`. What a person chose is never rewritten; only what is
// used changes.

const TRANSCODE_KEY = "aquarium.transcode-rights";
/** The least time between two questions. */
const TRANSCODE_GAP_MS = 15_000;
let transcodeAsked = { account: "", at: 0 };

export const TRANSCODE_UNAVAILABLE = "Transcode Not Available";
export const TRANSCODE_NOTE =
  "Your account can't use transcoding on this server, so everything plays and downloads at its original quality. Whoever runs the server can turn it on.";

function transcodeAnswers(): Record<string, boolean> {
  try {
    const v = JSON.parse(localStorage.getItem(TRANSCODE_KEY) ?? "{}");
    return v && typeof v === "object" ? v : {};
  } catch {
    return {};
  }
}

/** May the server convert video for the signed-in account? Its last answer,
 *  kept across launches; yes until it has said otherwise, Jellyfin's default. */
export function canTranscode(): boolean {
  return !session || transcodeAnswers()[`${session.server}|${session.userId}`] !== false;
}

/** Ask the server again. Resolves to its answer, or null when it couldn't be
 *  asked. `aquarium-transcode-changed` says the answer is a new one. */
export async function refreshTranscodeRights(force = false): Promise<boolean | null> {
  const s = session;
  if (!s) return null;
  const account = `${s.server}|${s.userId}`;
  if (!force && (offline || (transcodeAsked.account === account && Date.now() - transcodeAsked.at < TRANSCODE_GAP_MS))) {
    return transcodeAnswers()[account] ?? null;
  }
  transcodeAsked = { account, at: Date.now() };
  try {
    const policy = (await api("/Users/Me"))?.Policy;
    // Signed out or switched while it was asked: nobody's answer.
    if (!policy || session?.server !== s.server || session?.userId !== s.userId) return null;
    const may = policy.EnableVideoPlaybackTranscoding !== false;
    const before = canTranscode();
    localStorage.setItem(TRANSCODE_KEY, JSON.stringify({ ...transcodeAnswers(), [account]: may }));
    if (may !== before) document.dispatchEvent(new CustomEvent("aquarium-transcode-changed"));
    return may;
  } catch {
    return null;
  }
}

// ---------- Before sign-in: discovery, public users, Quick Connect ----------

/** A Jellyfin server that answered the LAN broadcast. */
export interface DiscoveredServer {
  id: string;
  name: string;
  address: string;
}

/** Ask the local network who is a Jellyfin server; about 1.6 s. */
export async function discoverServers(): Promise<DiscoveredServer[]> {
  try {
    return await invoke<DiscoveredServer[]>("jf_discover");
  } catch {
    return [];
  }
}

async function publicCall(server: string, path: string, method = "GET"): Promise<{ status: number; body: any }> {
  try {
    return await invoke("jf_public", { server, path, method });
  } catch (e) {
    throw new Error(splitError(e).message);
  }
}

/**
 * A user the server will name to somebody who hasn't signed in: the faces on
 * Jellyfin's own sign-in page. An administrator can hide any or all of them,
 * so the list is an offer and the username field stays.
 */
export interface PublicUser {
  Id: string;
  Name: string;
  HasPassword?: boolean;
}

export async function publicUsers(server: string): Promise<PublicUser[]> {
  try {
    const r = await publicCall(server, "/Users/Public");
    if (r.status !== 200 || !Array.isArray(r.body)) return [];
    return (r.body as PublicUser[])
      .filter((u) => u?.Id && u.Name)
      .sort((a, b) => a.Name.localeCompare(b.Name, undefined, { sensitivity: "base" }));
  } catch {
    return [];
  }
}

export async function quickConnectEnabled(server: string): Promise<boolean> {
  try {
    const r = await publicCall(server, "/QuickConnect/Enabled");
    return r.status === 200 && r.body === true;
  } catch {
    return false;
  }
}

export interface QuickConnectStart {
  secret: string;
  code: string;
}

/**
 * Ask for a code. The server files the request under this device's name and
 * id, and the code is what the user types into a client that is already
 * signed in. Jellyfin 10.9 made this a POST; the GET is kept for an older
 * server, which answers 405 to the POST.
 */
export async function quickConnectInitiate(server: string): Promise<QuickConnectStart> {
  let r = await publicCall(server, "/QuickConnect/Initiate", "POST");
  if (r.status === 405 || r.status === 404) r = await publicCall(server, "/QuickConnect/Initiate", "GET");
  if (r.status === 401) throw new Error("Quick Connect is turned off on this server");
  if (r.status < 200 || r.status >= 300) throw new Error(`Quick Connect failed (${r.status})`);
  const secret = r.body?.Secret;
  const code = r.body?.Code;
  if (!secret || !code) throw new Error("The server didn't hand out a Quick Connect code");
  return { secret, code };
}

/**
 * Has someone approved this code yet? `null` means the request has expired
 * on the server — Jellyfin forgets a code after ten minutes.
 */
export async function quickConnectState(server: string, secret: string): Promise<boolean | null> {
  const r = await publicCall(server, `/QuickConnect/Connect?secret=${encodeURIComponent(secret)}`);
  if (r.status === 404) return null;
  if (r.status < 200 || r.status >= 300) throw new Error(`Quick Connect failed (${r.status})`);
  return !!r.body?.Authenticated;
}

/** Turn an approved code into a session, the same way `login` does. */
export async function loginWithQuickConnect(server: string, secret: string): Promise<Session> {
  let res: any;
  try {
    res = await invoke("jf_login_quick_connect", { server, secret });
  } catch (e) {
    throw new Error(splitError(e).message);
  }
  await loadConfig();
  session = {
    server: res.server,
    userId: res.user_id,
    userName: res.user_name ?? "",
    deviceId: res.device_id,
    secure: !!res.secure,
  };
  setOffline(false);
  return session;
}

/**
 * The other side of the exchange: this signed-in device approving a code
 * shown on another. True when the server recognised the code; false when it
 * didn't (mistyped, or already expired).
 */
export async function authorizeQuickConnect(code: string): Promise<boolean> {
  const digits = code.replace(/\D/g, "");
  if (!digits) return false;
  let res: { status: number; body: any };
  try {
    res = await invoke("jf_request", { path: `/QuickConnect/Authorize?code=${digits}`, method: "POST", body: null });
  } catch (e) {
    throw new Error(splitError(e).message);
  }
  if (res.status === 403) throw new Error("This account isn't allowed to approve Quick Connect requests");
  if (res.status === 404 || res.status === 400) return false;
  if (res.status === 401) throw new Error("Quick Connect is turned off on this server");
  if (res.status < 200 || res.status >= 300) throw new Error(`Server error ${res.status}`);
  return res.body === true;
}

// ---------- More than one account ----------

/** One account this device can become without a password. */
export interface SavedAccount {
  key: string;
  server: string;
  server_id?: string | null;
  server_name?: string | null;
  server_secure?: boolean;
  user_id: string;
  user_name: string;
  current: boolean;
}

export async function listAccounts(): Promise<SavedAccount[]> {
  try {
    return await invoke<SavedAccount[]>("accounts_list");
  } catch {
    return [];
  }
}

/** Servers signed in to before, newest first. */
export function knownServers(): { server: string; name?: string | null }[] {
  const list = appConfig.known_servers;
  return Array.isArray(list) ? list.filter((s: any) => typeof s?.server === "string") : [];
}

/**
 * Become another saved account. The one being left keeps its token, so coming
 * back to it is the same click. The caller redraws the shell for the new
 * account; the persistent cache is keyed per account already.
 */
export async function switchAccount(key: string): Promise<Session> {
  try {
    await invoke("account_switch", { key });
  } catch (e) {
    throw new Error(splitError(e).message);
  }
  await loadConfig();
  if (!session) throw new Error("That account couldn't be opened");
  setOffline(false);
  return session;
}

/** Sign an account that isn't the one in use out of this device. */
export async function forgetAccount(key: string): Promise<{ revoked: boolean }> {
  try {
    const r: any = await invoke("account_forget", { key });
    return { revoked: !!r?.revoked };
  } catch (e) {
    throw new Error(splitError(e).message);
  }
}

/** A user's picture, served without a token. */
export function avatarUrl(server: string, userId: string, width = 96): string {
  return `${server}/UserImage?userId=${userId}&maxWidth=${width}&quality=90`;
}

/**
 * Drop a session the server has stopped honouring. Same teardown as `logout`
 * minus the Logout call (the token it would authenticate with is exactly the
 * one that just failed), plus a broadcast so the shell can show the login
 * screen instead of leaving the user on a page that can no longer load.
 *
 * Guarded against re-entry: a page load fires several requests at once and they
 * would otherwise each announce the expiry.
 */
let expiring = false;

async function expireSession(): Promise<void> {
  if (expiring || !session) return;
  expiring = true;
  session = null;
  try {
    // Same teardown as a sign-out, which also clears the stored token. The
    // revocation call it makes answers 401 for an already-dead token, which
    // the backend counts as revoked — so nothing is left behind or retried.
    await invoke("jf_logout");
    await loadConfig();
  } catch {
    /* the sign-in screen is the important part */
  }
  document.dispatchEvent(new CustomEvent("aquarium-auth-expired"));
  expiring = false;
}

// ---------- Browse ----------
//
// Every user-scoped request names the user with a `userId=` query parameter
// on the plain route (`/Items?userId=…`, `/UserViews?userId=…`) rather than
// the older `/Users/{userId}/…` form. Jellyfin marked the old routes obsolete
// in 10.9 and still answers them in 12.0, but only "for backwards
// compatibility", and 12.0 is the release that dropped the rest of its legacy
// API surface — so these are the routes with a future. Nothing here works on a
// server older than 10.9.

const ITEM_FIELDS =
  "PrimaryImageAspectRatio,Overview,Genres,MediaSources,UserData,SeriesPrimaryImage,ChildCount,RecursiveItemCount,ProductionYear,RunTimeTicks,OfficialRating,CommunityRating,ParentId,CanDelete";

/** `ITEM_FIELDS` plus the ones only the detail page draws. `People` is a long
 *  list on a feature film, so it isn't asked for on every grid query.
 *  `ProviderIds` carries the TMDB id, which is how a Seerr server names the
 *  same title (see `views/requests.ts`). */
const DETAIL_FIELDS = `${ITEM_FIELDS},People,Studios,Taglines,ProviderIds`;

/**
 * This client is for watching things. Libraries of these collection types get
 * a sidebar entry and a Latest row on Home; Books (Jellyfin's type for
 * audiobooks too), Music, Photos and the rest don't. Untyped means a mixed
 * library, which is kept and has its non-video items filtered out instead.
 */
/** Bring the Library Copy up to date (when it is on). */
export function syncLibraryCopy(): Promise<void> {
  if (!session || offline) return Promise.resolve();
  return libraryCopy.sync((path) => api(path), session.userId, VIDEO_COLLECTION_TYPES);
}

/** Turn the Library Copy on (and fill it) or off (and delete it). */
export function setLibraryCopy(on: boolean): Promise<void> {
  if (!session) return Promise.resolve();
  return libraryCopy.setEnabled(on, (path) => api(path), session.userId, VIDEO_COLLECTION_TYPES);
}

export const VIDEO_COLLECTION_TYPES: (string | null | undefined)[] = [
  "movies", "tvshows", "homevideos", "musicvideos", "folders", null, undefined,
];

/** Item types that never play as video, excluded from mixed libraries. */
const NON_VIDEO_ITEM_TYPES = "AudioBook,Audio,Book,MusicAlbum,MusicArtist,Photo,PhotoAlbum,Playlist";

/** False for an audiobook, song, e-book or photo that slipped into a row. */
export function isVideoItem(item: any): boolean {
  if (!item) return false;
  if (item.MediaType === "Audio" || item.MediaType === "Book" || item.MediaType === "Photo") return false;
  return !NON_VIDEO_ITEM_TYPES.split(",").includes(item.Type);
}

export async function getViews(): Promise<any[]> {
  const s = session!;
  const r = await api(`/UserViews?userId=${s.userId}`);
  return r.Items ?? [];
}

export async function getResume(): Promise<any[]> {
  const s = session!;
  const r = await api(
    `/UserItems/Resume?userId=${s.userId}&Limit=16&Fields=${ITEM_FIELDS}&MediaTypes=Video&EnableImageTypes=Primary,Backdrop,Thumb,Logo`
  );
  return r.Items ?? [];
}

// ---------- Next Up ----------
//
// Shaped by the account's Next Up settings (Settings → Home): how long a show
// stays, whether episodes in progress count, whether rewatches do. The day
// limit is the app's to enforce: Next Up is asked for twice, cut at the limit
// and not, and a show only the wider answer has is taken off Next Up *on the
// server* (`removeFromNextUp`), so Jellyfin's other apps stop offering it
// too. A server that ignores the cutoff, or two answers both at their length
// limit, removes nothing — the same rule as the Apple app.

/** Choices for "Keep shows on Next Up", in days; 0 is Forever. */
export const NEXT_UP_DAY_CHOICES = [0, 7, 14, 30, 90, 180, 365];

export function nextUpDaysLabel(days: number): string {
  switch (days) {
    case 0: return "Forever";
    case 7: return "1 week";
    case 14: return "2 weeks";
    case 30: return "1 month";
    case 365: return "1 year";
    default: return `${days / 30} months`;
  }
}

function nextUpDays(): number {
  const v = Number(appConfig.next_up_days ?? 0);
  return NEXT_UP_DAY_CHOICES.includes(v) ? v : 0;
}

/** On unless turned off, which is what the server does when it isn't told. */
function nextUpInProgress(): boolean {
  return appConfig.next_up_in_progress !== false;
}

function nextUpRewatching(): boolean {
  return appConfig.next_up_rewatching === true;
}

async function nextUpQuery(limit: number, cutoff: Date | null, light = false): Promise<any[]> {
  const s = session!;
  const p = new URLSearchParams({
    userId: s.userId,
    Limit: String(limit),
    enableResumable: String(nextUpInProgress()),
    enableRewatching: String(nextUpRewatching()),
  });
  if (light) {
    p.set("enableImages", "false");
    p.set("enableUserData", "false");
  } else {
    p.set("Fields", ITEM_FIELDS);
    p.set("EnableImageTypes", "Primary,Backdrop,Thumb,Logo");
  }
  if (cutoff) p.set("nextUpDateCutoff", cutoff.toISOString());
  const r = await api(`/Shows/NextUp?${p}`);
  return r.Items ?? [];
}

/** The last-played date Jellyfin reads as never: its earliest. */
export const NOT_PLAYED_DATE = "0001-01-01T00:00:00Z";

/** Whether the server has a real last-played date for an item. */
/** The trailer files that sit beside a film or show on the server. */
export async function localTrailers(itemId: string): Promise<any[]> {
  const s = session!;
  const r = await api(`/Items/${itemId}/LocalTrailers?userId=${s.userId}`);
  return Array.isArray(r) ? r : r?.Items ?? [];
}

/**
 * Have the server forget where an item was stopped, leaving it unwatched: what
 * takes it out of Continue Watching. The Apple app's `clearProgress`; the
 * `/UserItems` route is there on every server this app supports (10.9 on).
 */
export async function clearProgress(itemId: string): Promise<void> {
  const s = session!;
  await api(`/UserItems/${itemId}/UserData?userId=${s.userId}`, {
    method: "POST",
    body: { PlaybackPositionTicks: 0 },
  });
}

export function hasPlayedDate(item: any): boolean {
  const raw = item?.UserData?.LastPlayedDate;
  if (!raw) return false;
  const t = Date.parse(raw);
  return isFinite(t) && new Date(t).getUTCFullYear() > 1;
}

/**
 * Shows added from their first episode go to the front, newest first.
 * Jellyfin orders Next Up by when each show's last watched episode was
 * played; a show with nothing watched has none and goes last — past the
 * row's 16 on a busy account. They are recognised by the episode offered
 * carrying a last-played date while unwatched and not started, which only
 * Add to Next Up writes.
 */
export function newStartsFirst(row: any[]): any[] {
  const addedAt = (item: any): number | null => {
    if (item.Type !== "Episode" || item.UserData?.Played || (item.UserData?.PlaybackPositionTicks ?? 0) > 0) return null;
    if (!hasPlayedDate(item)) return null;
    return Date.parse(item.UserData.LastPlayedDate);
  };
  const added = row.map((i) => [i, addedAt(i)] as const).filter(([, t]) => t !== null) as [any, number][];
  if (!added.length) return row;
  const ids = new Set(added.map(([i]) => i.Id));
  return [...added.sort((a, b) => b[1] - a[1]).map(([i]) => i), ...row.filter((i) => !ids.has(i.Id))];
}

/** The shows the wider answer has that the cut one doesn't. */
export function expiredFromNextUp(everything: any[], kept: any[]): string[] {
  if (kept.length >= everything.length) return [];
  const keptSeries = new Set(kept.map((i) => i.SeriesId).filter(Boolean));
  const out: string[] = [];
  for (const i of everything) {
    if (i.SeriesId && !keptSeries.has(i.SeriesId) && !out.includes(i.SeriesId)) out.push(i.SeriesId);
  }
  return out;
}

/** Shows being taken off for the day limit, so two loads don't race. */
const nextUpExpiring = new Set<string>();

function reportExpired(seriesIds: string[]): void {
  const fresh = seriesIds.filter((id) => !nextUpExpiring.has(id));
  if (!fresh.length) return;
  fresh.forEach((id) => nextUpExpiring.add(id));
  void (async () => {
    for (const id of fresh) {
      try {
        await removeFromNextUp(id);
      } catch (e) {
        void invoke("ui_log", { msg: `next up: couldn't take ${id} off: ${e}` }).catch(() => {});
      }
      nextUpExpiring.delete(id);
    }
  })();
}

export async function getNextUp(): Promise<any[]> {
  const days = nextUpDays();
  // At the server's most rather than the row's 16: a show started over from
  // its first episode is at the end of the server's answer.
  if (days <= 0) return newStartsFirst(await nextUpQuery(100, null)).slice(0, 16);
  const cutoff = new Date(Date.now() - days * 86_400_000);
  const [kept, everything] = await Promise.all([
    nextUpQuery(100, cutoff),
    nextUpQuery(100, null, true).catch(() => null),
  ]);
  if (everything) reportExpired(expiredFromNextUp(everything, kept));
  return newStartsFirst(kept).slice(0, 16);
}

async function seriesEpisodesWithUserData(seriesId: string): Promise<any[]> {
  const s = session!;
  const r = await api(`/Shows/${seriesId}/Episodes?userId=${s.userId}&Fields=${ITEM_FIELDS}`);
  return r.Items ?? [];
}

/** Specials are season zero and sit outside Next Up's order, unless a show
 *  is nothing but. */
function walked(all: any[]): any[] {
  const regular = all.filter((e) => (e.ParentIndexNumber ?? 1) !== 0);
  return regular.length ? regular : all;
}

/** The episode Next Up will offer: the first unwatched one after the last
 *  watched, or the first unwatched when nothing is. */
export function nextUpTarget(all: any[]): any | null {
  const eps = walked(all);
  let last = -1;
  eps.forEach((e, i) => {
    if (e.UserData?.Played) last = i;
  });
  return eps.slice(last + 1).find((e) => !e.UserData?.Played) ?? null;
}

/**
 * Take a show off Next Up on the server without touching what has been
 * watched: each of its dated episodes gets Jellyfin's earliest date as its
 * last-played date, which the server reads as never. It comes back when an
 * episode is played or the show is added again. A server before 10.9 can't
 * write the date alone and answers 404.
 */
export async function removeFromNextUp(seriesId: string): Promise<void> {
  const s = session!;
  const episodes = await seriesEpisodesWithUserData(seriesId);
  for (const ep of episodes) {
    if (!hasPlayedDate(ep)) continue;
    await api(`/UserItems/${ep.Id}/UserData?userId=${s.userId}`, {
      method: "POST",
      body: { LastPlayedDate: NOT_PLAYED_DATE },
    });
  }
}

/**
 * Put a show on Next Up, on the server, so every app on the account shows it.
 * Jellyfin has no call for this: it builds Next Up from episodes with a
 * last-played date and orders the row by the last watched one's date.
 *
 * - "last": today's date on the last watched episode, so the show goes to the
 *   front everywhere and back inside the day limit.
 * - "first": every other episode marked unwatched (play counts, positions and
 *   dates go), then today's date and a clean state on its first episode.
 *
 * The episode's whole state goes with the date; sent alone, the date is
 * written over what the server last cached of it. Returns the episode the
 * show will be offered at, or null when there is nothing to offer.
 */
export async function addToNextUp(seriesId: string, from: "last" | "first"): Promise<any | null> {
  const s = session!;
  const all = await seriesEpisodesWithUserData(seriesId);
  let target: any;
  let dated: any;
  if (from === "last") {
    target = nextUpTarget(all);
    if (!target) return null;
    dated = [...walked(all)].reverse().find((e) => e.UserData?.Played) ?? target;
  } else {
    target = walked(all)[0];
    if (!target) return null;
    // Episode by episode: `DELETE /UserPlayedItems/<series>` answers 200 and
    // changes nothing on Jellyfin 12.2. Each one with anything to clear gets
    // the whole clean state, its date included, as the series call used to give.
    for (const ep of all) {
      if (ep.Id === target.Id) continue;
      const u = ep.UserData ?? {};
      if (!u.Played && !u.PlayCount && !u.PlaybackPositionTicks && !hasPlayedDate(ep)) continue;
      await api(`/UserItems/${ep.Id}/UserData?userId=${s.userId}`, {
        method: "POST",
        body: { LastPlayedDate: NOT_PLAYED_DATE, Played: false, PlayCount: 0, PlaybackPositionTicks: 0 },
      });
    }
    dated = target;
  }
  const started = from === "last";
  await api(`/UserItems/${dated.Id}/UserData?userId=${s.userId}`, {
    method: "POST",
    body: {
      LastPlayedDate: new Date().toISOString(),
      Played: started && !!dated.UserData?.Played,
      PlayCount: started ? dated.UserData?.PlayCount ?? 0 : 0,
      PlaybackPositionTicks: started ? dated.UserData?.PlaybackPositionTicks ?? 0 : 0,
    },
  });
  return target;
}

// ---------- Home layout ----------

/** A kind of row Home can draw. */
export type HomeSection = "libraries" | "resume" | "nextUp" | "latest" | "liveTv";

function homeSectionFor(name: string): HomeSection | null {
  switch (name.toLowerCase()) {
    case "librarybuttons":
    case "smalllibrarytiles":
    case "librarytiles":
      return "libraries";
    case "resume":
    case "resumevideo":
      return "resume";
    case "nextup":
      return "nextUp";
    case "latestmedia":
      return "latest";
    case "livetv":
      return "liveTv";
    default:
      // "none", and rows this client has nothing for (music, books, recordings).
      return null;
  }
}

/** What Jellyfin itself puts in a slot the account has never set, copied
 *  from the web client so an untouched account looks the same in both. */
function jellyfinDefaultSection(slot: number): string {
  return ["smalllibrarytiles", "resume", "resumeaudio", "livetv", "nextup", "latestmedia"][slot] ?? "none";
}

export const HOME_FALLBACK: HomeSection[] = [0, 1, 2, 3, 4, 5, 6]
  .map((i) => homeSectionFor(jellyfinDefaultSection(i)))
  .filter((x): x is HomeSection => !!x);

/**
 * The home screen the account has arranged, from its display preferences
 * (`usersettings`, client `emby`): seven numbered slots, each naming a kind of
 * row, read the same way by every Jellyfin client. Anything unreadable comes
 * back as Jellyfin's own default order.
 */
export async function getHomeSections(): Promise<HomeSection[]> {
  const s = session!;
  let prefs: any;
  try {
    prefs = await api(`/DisplayPreferences/usersettings?userId=${s.userId}&client=emby`);
  } catch {
    return HOME_FALLBACK;
  }
  const custom: Record<string, any> = prefs?.CustomPrefs ?? {};
  // Lower-cased by the web client, camel-cased by some others.
  const byLower = new Map<string, string>();
  for (const [k, v] of Object.entries(custom)) if (typeof v === "string") byLower.set(k.toLowerCase(), v);
  const out: HomeSection[] = [];
  for (let slot = 0; slot < 7; slot++) {
    const section = homeSectionFor(byLower.get(`homesection${slot}`) ?? jellyfinDefaultSection(slot));
    if (section && !out.includes(section)) out.push(section);
  }
  return out.length ? out : HOME_FALLBACK;
}

/**
 * The one episode the user should watch next in a series — the in-progress
 * one, else the first unwatched. Null when the server has nothing queued (a
 * finished show, or one that was never started). Used by the series page's
 * play button.
 *
 * The in-progress episode is asked of Resume, not left to Next Up, as the
 * Apple app does (`seriesNextUp`). Next Up works forward from the last
 * episode marked *watched*, so someone who joined a show at its latest
 * season — halfway through S29E3, nothing before it played — was offered
 * S1E1, and Play started the show over.
 */
export async function getSeriesNextUp(seriesId: string): Promise<any | null> {
  const s = session!;
  const art = `Fields=${ITEM_FIELDS}&EnableImageTypes=Primary,Backdrop,Thumb,Logo`;
  const [resumed, next] = await Promise.all([
    api(`/UserItems/Resume?userId=${s.userId}&parentId=${seriesId}&Limit=1&MediaTypes=Video&${art}`).catch(() => null),
    api(`/Shows/NextUp?userId=${s.userId}&seriesId=${seriesId}&Limit=1&${art}`),
  ]);
  // Only an episode of this series: an older server ignoring parentId would
  // hand back whatever was last left partway, film or show.
  const inProgress = (resumed?.Items ?? []).find((i: any) => i?.Type === "Episode" && i.SeriesId === seriesId);
  return inProgress ?? next?.Items?.[0] ?? null;
}

/**
 * Newest additions to a library.
 *
 * The server's own grouping is half-hearted: several new episodes of a show
 * collapse into the series, but a show with exactly one new episode comes back
 * as the bare episode — so a TV row ends up mixing shows with single episodes.
 * Every episode is folded into its series here, so the row reads as "shows
 * with something new" throughout.
 */
export async function getLatest(parentId: string, limit = 16): Promise<any[]> {
  const s = session!;
  const items: any[] = await api(
    `/Items/Latest?userId=${s.userId}&parentId=${parentId}&Limit=${limit}&Fields=${ITEM_FIELDS}`
  );
  return foldEpisodesIntoSeries(items.filter(isVideoItem));
}

/** Replace every episode with its series, keeping the row's order and dropping
 *  the duplicates that leaves behind. */
async function foldEpisodesIntoSeries(items: any[]): Promise<any[]> {
  const episodes = items.filter((i) => i?.Type === "Episode" && i.SeriesId);
  if (!episodes.length) return items;

  // Series already in the row cost nothing; the rest are fetched in one go,
  // deduplicated so two new episodes of the same show are a single lookup.
  const series = new Map<string, any>();
  for (const i of items) if (i?.Type === "Series" && i.Id) series.set(i.Id, i);
  const missing = [...new Set(episodes.map((e) => e.SeriesId))].filter((id) => !series.has(id));
  if (missing.length) {
    // A failed lookup leaves the episode where it was: a row with one odd card
    // is better than a row that quietly lost a title.
    const fetched = await getItemsByIds(missing, ITEM_FIELDS).catch(() => []);
    for (const s of fetched) if (s?.Id) series.set(s.Id, s);
  }

  const seen = new Set<string>();
  const out: any[] = [];
  for (const item of items) {
    const card = (item?.Type === "Episode" ? series.get(item.SeriesId) : null) ?? item;
    if (card?.Id) {
      if (seen.has(card.Id)) continue;
      seen.add(card.Id);
    }
    out.push(card);
  }
  return out;
}

export interface LibraryQuery {
  startIndex?: number;
  limit?: number;
  includeTypes?: string;
  sortBy?: string;
  sortOrder?: string;
  /** Only items with something left to watch. */
  unwatched?: boolean;
  favorites?: boolean;
  genre?: string;
  /** Only titles containing this. */
  searchTerm?: string;
}

export async function getLibraryItems(
  parentId: string,
  opts: LibraryQuery = {}
): Promise<{ Items: any[]; TotalRecordCount: number }> {
  const s = session!;
  const p = new URLSearchParams({
    userId: s.userId,
    ParentId: parentId,
    Recursive: "true",
    SortBy: opts.sortBy ?? "SortName",
    SortOrder: opts.sortOrder ?? "Ascending",
    Fields: ITEM_FIELDS,
    StartIndex: String(opts.startIndex ?? 0),
    Limit: String(opts.limit ?? 60),
  });
  if (opts.includeTypes) p.set("IncludeItemTypes", opts.includeTypes);
  else p.set("ExcludeItemTypes", NON_VIDEO_ITEM_TYPES);
  if (opts.unwatched) p.set("Filters", "IsUnplayed");
  if (opts.favorites) p.set("IsFavorite", "true");
  if (opts.genre) p.set("Genres", opts.genre);
  if (opts.searchTerm) p.set("SearchTerm", opts.searchTerm);
  return api(`/Items?${p}`).catch((e) => {
    const kept = libraryCopy.libraryItems(parentId, opts);
    if (kept) return kept;
    throw e;
  });
}

/**
 * A random handful of films and shows that have a backdrop: the draw Home's
 * spotlight is dealt from, as in the Apple app.
 */
export async function getFeatured(limit = 6): Promise<any[]> {
  const s = session!;
  const p = new URLSearchParams({
    userId: s.userId,
    Recursive: "true",
    IncludeItemTypes: "Movie,Series",
    SortBy: "Random",
    ImageTypes: "Backdrop",
    Fields: ITEM_FIELDS,
    Limit: String(limit),
  });
  const r = await api(`/Items?${p}`);
  return (r.Items ?? []).filter(isVideoItem);
}

/** The films and shows someone from a cast list is in, newest first. */
export async function getPersonItems(personId: string): Promise<any[]> {
  const s = session!;
  const p = new URLSearchParams({
    userId: s.userId,
    Recursive: "true",
    PersonIds: personId,
    IncludeItemTypes: "Movie,Series",
    SortBy: "PremiereDate,SortName",
    SortOrder: "Descending",
    Fields: ITEM_FIELDS,
    Limit: "300",
  });
  const r = await api(`/Items?${p}`);
  return r.Items ?? [];
}

/**
 * Everything the user has starred, across every library. `Filters=IsFavorite`
 * with no ParentId is the server-side equivalent of the per-library favorites
 * toggle, so this and the library filter agree on what counts.
 */
export async function getFavorites(
  opts: { startIndex?: number; limit?: number; includeTypes?: string; sortBy?: string; sortOrder?: string } = {}
): Promise<{ Items: any[]; TotalRecordCount: number }> {
  const s = session!;
  const p = new URLSearchParams({
    userId: s.userId,
    Recursive: "true",
    Filters: "IsFavorite",
    IncludeItemTypes: opts.includeTypes || "Movie,Series,Episode",
    SortBy: opts.sortBy ?? "SortName",
    SortOrder: opts.sortOrder ?? "Ascending",
    Fields: ITEM_FIELDS,
    StartIndex: String(opts.startIndex ?? 0),
    Limit: String(opts.limit ?? 60),
  });
  const r = await api(`/Items?${p}`);
  return { Items: r.Items ?? [], TotalRecordCount: r.TotalRecordCount ?? (r.Items?.length ?? 0) };
}

/** Genre names present in one library, for the filter bar. Empty on servers
 *  that don't answer the filters endpoint — the control is then hidden. */
export async function getGenres(parentId: string, includeTypes: string): Promise<string[]> {
  const s = session!;
  const p = new URLSearchParams({ userId: s.userId, parentId });
  if (includeTypes) p.set("IncludeItemTypes", includeTypes);
  const r = await api(`/Items/Filters?${p}`);
  const names: string[] = (r?.Genres ?? []).filter((g: any) => typeof g === "string" && g);
  return names.sort((a, b) => a.localeCompare(b));
}

export async function getItem(itemId: string): Promise<any> {
  const s = session!;
  return api(`/Items/${itemId}?userId=${s.userId}&Fields=${DETAIL_FIELDS}`).catch((e) => {
    const kept = libraryCopy.item(itemId);
    if (kept) return kept;
    throw e;
  });
}

/**
 * "More like this" — the server's own recommendation for an item. Purely
 * additive to the detail page, so callers treat a failure as an empty list.
 */
export async function getSimilar(itemId: string, limit = 12): Promise<any[]> {
  const s = session!;
  const r = await api(
    `/Items/${itemId}/Similar?userId=${s.userId}&limit=${limit}&Fields=${ITEM_FIELDS}`
  );
  return (r.Items ?? []).filter(isVideoItem);
}

export async function getSeasons(seriesId: string): Promise<any[]> {
  const s = session!;
  const r = await api(`/Shows/${seriesId}/Seasons?userId=${s.userId}&Fields=${ITEM_FIELDS}`).catch((e) => {
    const kept = libraryCopy.seasons(seriesId);
    if (kept) return { Items: kept };
    throw e;
  });
  return r.Items ?? [];
}

export async function getEpisodes(seriesId: string, seasonId: string): Promise<any[]> {
  const s = session!;
  const r = await api(
    `/Shows/${seriesId}/Episodes?userId=${s.userId}&seasonId=${seasonId}&Fields=${ITEM_FIELDS}`
  ).catch((e) => {
    const kept = libraryCopy.episodes(seriesId, seasonId);
    if (kept) return { Items: kept };
    throw e;
  });
  return r.Items ?? [];
}

// ---------- Trickplay (scrubber previews) ----------

/** One resolution of trickplay tiles, as the server describes them. */
export interface TrickplayInfo {
  /** Item the tiles belong to — not always the item being played. */
  itemId: string;
  /** The version (media source) the tiles were made from, when the server
   *  said; the tile request names it so a multi-version item's sheets come
   *  from the version that is playing. */
  mediaSourceId?: string;
  /** Pixel size of a single thumbnail. */
  width: number;
  height: number;
  /** Thumbnails per tile sheet. */
  tileWidth: number;
  tileHeight: number;
  /** Milliseconds between thumbnails. */
  interval: number;
  thumbnailCount: number;
}

/**
 * Trickplay metadata for an item, or null when the server has none — which is
 * the common case: tiles are generated by a scheduled task that many installs
 * never run, and by default only for larger libraries. Callers fall back to a
 * plain time readout.
 *
 * `Trickplay` is only populated when it's asked for by name, so this is its own
 * request rather than a field on the item every list already fetches.
 */
export async function getTrickplay(itemId: string, versionId?: string): Promise<TrickplayInfo | null> {
  const s = session;
  if (!s) return null;
  // `Trickplay` is keyed by media source, and an item with several versions
  // has tiles for each. MediaSources has to be asked for as well, or there is
  // no way to tell which entry is the version being played — playback takes
  // the first source the server offers, so that is the one to match, unless a
  // download of another version (`versionId`) is what plays.
  const item = await api(`/Items/${itemId}?userId=${s.userId}&Fields=Trickplay,MediaSources`).catch(() => null);
  const playedSource: string | undefined = versionId ?? item?.MediaSources?.[0]?.Id;
  const sources: [string, any][] = Object.entries(item?.Trickplay ?? {});
  const entry = sources.find(([id]) => id === playedSource) ?? (versionId ? undefined : sources[0]);
  const sourceId: string | undefined = entry?.[0];
  const byWidth: any = entry?.[1];
  if (!byWidth || typeof byWidth !== "object") return null;
  // Several resolutions may exist; the widest still fits in a scrubber bubble.
  const widths = Object.keys(byWidth as object)
    .map(Number)
    .filter((n) => n > 0)
    .sort((a, b) => b - a);
  const info: any = widths.length ? (byWidth as any)[widths[0]!] : null;
  if (!info?.Width || !info?.Interval) return null;
  return {
    itemId,
    mediaSourceId: sourceId,
    width: info.Width,
    height: info.Height ?? Math.round(info.Width * 0.5625),
    tileWidth: info.TileWidth ?? 1,
    tileHeight: info.TileHeight ?? 1,
    interval: info.Interval,
    thumbnailCount: info.ThumbnailCount ?? 0,
  };
}

/**
 * One tile sheet as a data URL. Trickplay images need the access token, which
 * lives in the backend, so unlike every other image in the app these come
 * across the IPC boundary rather than being fetched by the webview.
 */
export async function trickplayTile(info: TrickplayInfo, tileIndex: number): Promise<string> {
  const version =
    info.mediaSourceId && info.mediaSourceId !== info.itemId
      ? `?mediaSourceId=${encodeURIComponent(info.mediaSourceId)}`
      : "";
  return invoke<string>("jf_image", {
    path: `/Videos/${info.itemId}/Trickplay/${info.width}/${tileIndex}.jpg${version}`,
  });
}

// ---------- Media segments (intros, credits) ----------

export interface MediaSegment {
  type: string;
  start: number;
  end: number;
}

/**
 * Skippable stretches of an item — an opening title sequence, closing credits.
 * Jellyfin 10.10 and up, and only for items some plugin has actually analysed;
 * everything else answers 404 or an empty list, and the skip button never
 * appears.
 */
export async function getMediaSegments(itemId: string, versionId?: string): Promise<MediaSegment[]> {
  const fetched = await fetchMediaSegments(versionId ?? itemId);
  if (fetched.length) {
    // A download's kept copy follows the server: a plugin may have analysed
    // the episode since the file was saved.
    if (readStoredSegments(itemId)) writeStoredSegments(itemId, fetched);
    return fetched;
  }
  // Nothing from the server, or no server at all: a download plays with the
  // markers that were kept with it.
  return readStoredSegments(itemId) ?? [];
}

/** Requests in flight, so playing a download (which asks once to keep the
 *  markers and once for the player bar) makes one call. */
const segmentFetches = new Map<string, Promise<MediaSegment[]>>();

function fetchMediaSegments(itemId: string): Promise<MediaSegment[]> {
  const running = segmentFetches.get(itemId);
  if (running) return running;
  const p = (async () => {
    // Two values, not "Intro,Outro": Jellyfin reads a comma list as its first type only.
    const r = await api(`/MediaSegments/${itemId}?includeSegmentTypes=Intro&includeSegmentTypes=Outro`).catch(
      () => null
    );
    const items: any[] = r?.Items ?? [];
    return items
      .map((s) => ({
        type: String(s.Type ?? ""),
        start: (s.StartTicks ?? 0) / 10_000_000,
        end: (s.EndTicks ?? 0) / 10_000_000,
      }))
      .filter((s) => s.end > s.start);
  })().finally(() => segmentFetches.delete(itemId));
  segmentFetches.set(itemId, p);
  return p;
}

// Intro and credits markers kept with a download, so Skip works with no
// server to ask. One small localStorage entry per downloaded item: written
// when the download starts and again whenever it is played online, read when
// the server has nothing to say, removed with the download.
const SEGMENTS_PREFIX = "aquarium-dl-segments:";

function readStoredSegments(itemId: string): MediaSegment[] | null {
  try {
    const raw = localStorage.getItem(SEGMENTS_PREFIX + itemId);
    const list = raw ? JSON.parse(raw) : null;
    return Array.isArray(list) ? list.filter((s) => s && s.end > s.start) : null;
  } catch {
    return null;
  }
}

function writeStoredSegments(itemId: string, list: MediaSegment[]): void {
  try {
    localStorage.setItem(SEGMENTS_PREFIX + itemId, JSON.stringify(list));
  } catch {
    // Quota exceeded: the download still plays, without Skip offline.
  }
}

/**
 * Ask the server for a download's markers and keep what it says. A failure
 * reads as an empty list, so an empty answer never replaces markers already
 * kept. A version of a title with several (`versionId`) has its own.
 */
export async function keepMediaSegments(itemId: string, versionId?: string): Promise<void> {
  const fetched = await fetchMediaSegments(versionId ?? itemId).catch(() => [] as MediaSegment[]);
  if (fetched.length) writeStoredSegments(itemId, fetched);
}

/** Drop the markers kept for a download that has been deleted. */
export function forgetMediaSegments(itemId: string): void {
  try {
    localStorage.removeItem(SEGMENTS_PREFIX + itemId);
  } catch {
    // Nothing to remove from.
  }
}

/** Drop kept markers for anything no longer downloaded or queued — a delete
 *  made from a menu elsewhere in the app, or a download that never started. */
export function pruneMediaSegments(keepIds: Set<string>): void {
  try {
    const stale: string[] = [];
    for (let i = 0; i < localStorage.length; i++) {
      const k = localStorage.key(i);
      if (k?.startsWith(SEGMENTS_PREFIX) && !keepIds.has(k.slice(SEGMENTS_PREFIX.length))) stale.push(k);
    }
    for (const k of stale) localStorage.removeItem(k);
  } catch {
    // Unreadable storage: leave it.
  }
}

export async function search(
  term: string,
  opts: { startIndex?: number; limit?: number } = {}
): Promise<{ Items: any[]; TotalRecordCount: number }> {
  const s = session!;
  const p = new URLSearchParams({
    userId: s.userId,
    searchTerm: term,
    Recursive: "true",
    IncludeItemTypes: "Movie,Series,Episode",
    Fields: ITEM_FIELDS,
    StartIndex: String(opts.startIndex ?? 0),
    Limit: String(opts.limit ?? 48),
  });
  const r = await api(`/Items?${p}`);
  return { Items: r.Items ?? [], TotalRecordCount: r.TotalRecordCount ?? (r.Items?.length ?? 0) };
}

export async function getChannels(): Promise<any[]> {
  const s = session!;
  const r = await api(
    `/LiveTv/Channels?userId=${s.userId}&AddCurrentProgram=true&EnableImageTypes=Primary&Limit=500`
  );
  return r.Items ?? [];
}

/**
 * Guide entries overlapping [from, to) for a set of channels — everything the
 * TV Guide draws. `minEndDate`/`maxStartDate` (rather than a start-date range)
 * is what catches the programme already half-finished when the window opens,
 * which is the one every viewer is actually looking at.
 *
 * Channels go out in batches because the ids are carried in the query string
 * and a 500-channel tuner would otherwise build a URL no server will accept.
 */
export async function getPrograms(
  channelIds: string[],
  from: Date,
  to: Date
): Promise<any[]> {
  const s = session!;
  const out: any[] = [];
  for (let i = 0; i < channelIds.length; i += 80) {
    const p = new URLSearchParams({
      userId: s.userId,
      channelIds: channelIds.slice(i, i + 80).join(","),
      minEndDate: from.toISOString(),
      maxStartDate: to.toISOString(),
      sortBy: "StartDate",
      fields: "Overview,Genres",
      enableImages: "false",
      enableUserData: "false",
      enableTotalRecordCount: "false",
      limit: "20000",
    });
    const r = await api(`/LiveTv/Programs?${p}`);
    out.push(...(r.Items ?? []));
  }
  return out;
}

/** Items for a batch of ids, 50 per request. `fields` is left empty by callers
 *  that only want the lean default shape. */
export async function getItemsByIds(ids: string[], fields = ""): Promise<any[]> {
  const s = session!;
  const out: any[] = [];
  for (let i = 0; i < ids.length; i += 50) {
    const r = await api(
      `/Items?userId=${s.userId}&Ids=${ids.slice(i, i + 50).join(",")}` +
        (fields ? `&Fields=${fields}` : "")
    );
    out.push(...(r.Items ?? []));
  }
  return out;
}

/** Server UserData (watched state, resume position) for a batch of item ids. */
export async function getUserDataByIds(ids: string[]): Promise<Map<string, any>> {
  const out = new Map<string, any>();
  for (const it of await getItemsByIds(ids)) out.set(it.Id, it.UserData ?? {});
  return out;
}

export async function markPlayed(itemId: string, played: boolean): Promise<void> {
  const s = session!;
  await api(`/UserPlayedItems/${itemId}?userId=${s.userId}`, {
    method: played ? "POST" : "DELETE",
  });
}

export async function setFavorite(itemId: string, favorite: boolean): Promise<void> {
  const s = session!;
  await api(`/UserFavoriteItems/${itemId}?userId=${s.userId}`, {
    method: favorite ? "POST" : "DELETE",
  });
}

/**
 * Delete an item from the server: its files off the disk and its entry out of
 * the library. A show or a season takes every episode under it. The server
 * refuses an account without the right, and there is no undo.
 */
export async function deleteItem(itemId: string): Promise<void> {
  await api(`/Items/${itemId}`, { method: "DELETE" });
}

// ---------- Images ----------

/**
 * Which item and which image tag a request for `type` actually resolves to.
 * Split out of `imageUrl` because the BlurHash for an image is filed under the
 * same tag: a placeholder that resolved the tag differently would be the blur
 * of some other artwork.
 */
function resolveImage(item: any, type: string): { id: string; tag: string } | null {
  let id = item.Id;
  let tag = item.ImageTags?.[type];
  if (!tag && type === "Primary") {
    if (item.SeriesPrimaryImageTag && item.SeriesId) {
      id = item.SeriesId;
      tag = item.SeriesPrimaryImageTag;
    } else if (item.PrimaryImageTag) {
      tag = item.PrimaryImageTag;
    }
  }
  if (!tag && type === "Backdrop" && item.BackdropImageTags?.length) {
    tag = item.BackdropImageTags[0];
  }
  return tag ? { id, tag } : null;
}

export function imageUrl(
  item: any,
  type = "Primary",
  width = 400
): string | null {
  const s = session;
  if (!s) return null;
  const found = resolveImage(item, type);
  if (!found) return null;
  return `${s.server}/Items/${found.id}/Images/${type}?maxWidth=${width}&tag=${found.tag}&quality=90`;
}

/**
 * The BlurHash for the same image `imageUrl` would return — a placeholder to
 * paint while the real artwork is still in flight. Null whenever the server
 * hasn't computed one (older Jellyfin, or an image added since the last scan).
 *
 * Jellyfin files these by image type and then by tag, so an item with several
 * backdrops has a hash per backdrop; matching on the resolved tag is what keeps
 * the placeholder and the picture in step.
 */
export function imageHash(item: any, type = "Primary"): string | null {
  const found = resolveImage(item, type);
  if (!found) return null;
  const byTag = item.ImageBlurHashes?.[type];
  const hash = byTag?.[found.tag];
  return typeof hash === "string" && hash.length > 5 ? hash : null;
}

/**
 * The item's title art — the transparent PNG wordmark studios ship with a film
 * or show ("logo" in Jellyfin's vocabulary). Heroes use it in place of typeset
 * text, which is what Apple TV, Infuse and Netflix all do: the title reads as
 * part of the artwork rather than as a caption on top of it.
 *
 * Episodes and seasons carry their series' logo through the Parent* tags, so a
 * hero for "S2:E4" still gets the show's wordmark. Returns null when the server
 * has no logo for the item, which is common — callers fall back to text.
 */
export function logoUrl(item: any, width = 1080): string | null {
  const s = session;
  if (!s) return null;
  let id = item.Id;
  let tag = item.ImageTags?.Logo;
  if (!tag && item.ParentLogoItemId && item.ParentLogoImageTag) {
    id = item.ParentLogoItemId;
    tag = item.ParentLogoImageTag;
  }
  if (!tag || !id) return null;
  return `${s.server}/Items/${id}/Images/Logo?maxWidth=${width}&tag=${tag}&quality=90`;
}

/**
 * The portrait series poster for an episode (its own Primary image is the
 * 16:9 episode still, which looks wrong on a show card). Returns null when the
 * item isn't an episode or the series poster tag is unavailable.
 */
export function seriesPosterUrl(item: any, width = 400): string | null {
  const s = session;
  if (!s || !item.SeriesId || !item.SeriesPrimaryImageTag) return null;
  return `${s.server}/Items/${item.SeriesId}/Images/Primary?maxWidth=${width}&tag=${item.SeriesPrimaryImageTag}&quality=90`;
}

/**
 * The portrait season poster for an episode. Episode DTOs carry no season
 * image tag, so this is untagged — the server 404s when the season has no
 * poster and the fetch is simply skipped.
 */
export function seasonPosterUrl(item: any, width = 400): string | null {
  const s = session;
  if (!s || !item.SeasonId) return null;
  return `${s.server}/Items/${item.SeasonId}/Images/Primary?maxWidth=${width}&quality=90`;
}

// ---------- Bandwidth ----------

/** How long the backend reads a test download for on a line that isn't slow
 *  (server.rs `SHORT_READ`), in seconds. */
export const PROBE_SHORT_READ = 1.5;
/** The bigger download asked for when the first one came in whole before that
 *  read was up. Read for the same second and a half, it can show 267 Mbps,
 *  which covers the heaviest top Auto may climb to (a 120 Mbps copy, with its
 *  headroom and climb share); Jellyfin serves up to 100 MB. */
export const PROBE_LONGER_BYTES = 50_000_000;

/** Whether a first reading of `bps` from a download of `size` bytes is at the
 *  cap of what that download can show: all of it arrived before the short
 *  read was up, so the figure is one burst on a line that may carry far more.
 *  8 MB shows 42.7 Mbps at most, and Auto's top can need more than that. */
export function probeAtCap(bps: number, size: number): boolean {
  return bps >= (size * 8) / PROBE_SHORT_READ;
}

/**
 * Time a download of `size` bytes from the server's own bandwidth-test
 * endpoint, for a starting-bitrate estimate before a stream begins. Runs
 * through Rust, like every other request — the payload itself needs no
 * decoding here, only its timing, which is measured on the other side of the
 * IPC boundary so a slow link's round trip isn't inflated by carrying the
 * bytes across it twice.
 *
 * A line fast enough to bring the whole download in early (`probeAtCap`) is
 * read once more with `PROBE_LONGER_BYTES`, and that figure is the answer:
 * the first read took under a second and a half and the second takes no more,
 * so the whole check stays at about three seconds. A slow or ordinary line is
 * read once, as before. A longer read that fails leaves the first figure.
 *
 * Returns null on any failure — offline, a server too old to have the
 * endpoint, the probe's own timeout — which the caller treats as "couldn't
 * measure it" rather than an error worth surfacing.
 */
export async function probeBandwidth(size = 1_000_000): Promise<number | null> {
  let first: number;
  try {
    first = await invoke<number>("jf_bitrate_test", { size });
  } catch {
    return null;
  }
  if (typeof first !== "number" || !probeAtCap(first, size) || size >= PROBE_LONGER_BYTES) return first;
  try {
    const longer = await invoke<number>("jf_bitrate_test", { size: PROBE_LONGER_BYTES });
    return typeof longer === "number" && longer > 0 ? longer : first;
  } catch {
    return first;
  }
}

/**
 * Whether a server at `host` is on the home network: a private, loopback or
 * link-local address, or a `.local` name. The carrier-grade range (100.64/10)
 * is left out on purpose — it is where Tailscale puts a server that is far
 * from home. The Apple app's `SpeedCheck.isHomeAddress`.
 */
export function isHomeAddress(host: string): boolean {
  const h = host.toLowerCase().replace(/^\[|\]$/g, "").replace(/%.*$/, "");
  if (h === "localhost" || h.endsWith(".local")) return true;
  const v4 = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(h);
  if (v4) {
    const [a, b] = [Number(v4[1]), Number(v4[2])];
    if (v4.slice(1).some((part) => Number(part) > 255)) return false;
    return a === 10 || a === 127 || (a === 192 && b === 168) || (a === 169 && b === 254) || (a === 172 && b >= 16 && b <= 31);
  }
  if (!h.includes(":") || !/^[0-9a-f:.]+$/.test(h)) return false;
  if (h === "::1") return true;
  // The first sixteen bits say which range an IPv6 address is in.
  const first = h.startsWith("::") ? 0 : parseInt(h.split(":")[0], 16);
  if (!Number.isFinite(first)) return false;
  return (first & 0xffc0) === 0xfe80 || (first & 0xfe00) === 0xfc00; // fe80::/10, fc00::/7
}

/** Whether `host` is an address written out rather than a name to look up. */
function isAddressLiteral(host: string): boolean {
  const h = host.replace(/^\[|\]$/g, "");
  return /^\d{1,3}(\.\d{1,3}){3}$/.test(h) || (h.includes(":") && /^[0-9a-fA-F:.%a-z]+$/.test(h));
}

/**
 * Whether the signed-in server is reached on the home network right now, for
 * skipping the opening speed check (the Apple app's `SpeedCheck.serverIsHome`).
 * A name is looked up (`jf_server_addresses`), and counts as home only when
 * every address it gives is one; a name that can't be looked up is not home,
 * so the check runs. `speed_check_at_home: true` in config.json (no control
 * for it; for testing against a server on this machine or network) makes
 * every server count as away.
 */
export async function serverIsHome(): Promise<boolean> {
  if (appConfig?.speed_check_at_home === true) return false;
  let host = "";
  try {
    host = new URL(session?.server ?? "").hostname;
  } catch {
    return false;
  }
  if (!host) return false;
  if (isHomeAddress(host)) return true;
  if (isAddressLiteral(host)) return false;
  try {
    const addresses = await invoke<string[]>("jf_server_addresses");
    return Array.isArray(addresses) && addresses.length > 0 && addresses.every((a) => typeof a === "string" && isHomeAddress(a));
  } catch {
    return false;
  }
}

// ---------- Playback source resolution ----------

export interface PlaybackSource {
  url: string;
  playMethod: "DirectStream" | "Transcode";
  mediaSourceId: string;
  playSessionId: string;
  live: boolean;
  /** The server's MediaSource for it: container, bitrate, streams. */
  mediaSource?: any;
  /** Subtitles the server sends as files of their own, for the player to add
   *  beside the stream. Absent when there are none. */
  subtitles?: StreamSubtitle[];
}

/** One subtitle file the player fetches from the server beside a stream. */
export interface StreamSubtitle {
  url: string;
  lang: string;
  title: string;
  default: boolean;
  forced: boolean;
}

/** The source's subtitles the server delivers as separate files. */
function externalSubtitles(server: string, ms: any): StreamSubtitle[] | undefined {
  const subs = (ms.MediaStreams ?? [])
    .filter((st: any) => st?.Type === "Subtitle" && st.DeliveryMethod === "External" && st.DeliveryUrl)
    .map((st: any) => ({
      url: /^https?:/i.test(st.DeliveryUrl) ? st.DeliveryUrl : server + st.DeliveryUrl,
      lang: st.Language ?? "",
      title: st.DisplayTitle ?? st.Title ?? "",
      default: !!st.IsDefault,
      forced: !!st.IsForced,
    }));
  return subs.length ? subs : undefined;
}

function deviceProfile(forceTranscode: boolean, maxBitrate?: number, sizeCap?: { width: number; height: number } | null): any {
  // The picture size that goes with the rung, as conditions on the codec the
  // server encodes to: the only way to ask Jellyfin for a resolution, since
  // `MaxStreamingBitrate` caps bits alone. Not required: they are a wish
  // about scale, not a statement about what mpv can decode. The Apple app's
  // `DeviceProfile.buildMPV` asks the same way.
  const sizeConditions = sizeCap
    ? [
        { Condition: "LessThanEqual", Property: "Width", Value: String(sizeCap.width), IsRequired: false },
        { Condition: "LessThanEqual", Property: "Height", Value: String(sizeCap.height), IsRequired: false },
      ]
    : [];
  return {
    Name: "Aquarium mpv",
    MaxStreamingBitrate: maxBitrate ?? 200_000_000,
    DirectPlayProfiles: forceTranscode
      ? []
      : [
          {
            Container: "mp4,mkv,avi,mov,wmv,asf,ts,m2ts,webm,flv,ogv,mpg,mpeg,3gp,m4v",
            Type: "Video",
          },
          { Container: "mp3,flac,aac,ogg,wav,m4a,opus", Type: "Audio" },
        ],
    TranscodingProfiles: [
      {
        // No BreakOnNonKeyFrames: mpv needs every HLS segment to start on a
        // keyframe, or video can stay black after seeks while audio plays.
        Container: "ts",
        Type: "Video",
        Protocol: "hls",
        VideoCodec: "h264",
        AudioCodec: "aac,mp3,ac3",
        Context: "Streaming",
        MaxAudioChannels: "6",
        MinSegments: 1,
      },
      { Container: "mp3", Type: "Audio", Protocol: "http", AudioCodec: "mp3", Context: "Streaming" },
    ],
    CodecProfiles: sizeConditions.length ? [{ Type: "Video", Codec: "h264", Conditions: sizeConditions }] : [],
    // Text formats can also come as a file of their own, which the player adds
    // beside the stream (`subtitles` below). Without that the server burns the
    // default track into every transcode, where it can be neither turned off
    // nor changed, and transcodes a file just for the subtitle files beside it.
    SubtitleProfiles: [
      { Format: "srt", Method: "Embed" },
      { Format: "ass", Method: "Embed" },
      { Format: "ssa", Method: "Embed" },
      { Format: "vtt", Method: "Embed" },
      { Format: "sub", Method: "Embed" },
      { Format: "pgssub", Method: "Embed" },
      { Format: "dvdsub", Method: "Embed" },
      { Format: "srt", Method: "External" },
      { Format: "ass", Method: "External" },
      { Format: "ssa", Method: "External" },
      { Format: "vtt", Method: "External" },
      { Format: "sub", Method: "External" },
    ],
  };
}

/**
 * An address the server built, without the `ApiKey`/`api_key` parameter
 * Jellyfin puts in it (a transcode's `TranscodingUrl`, a subtitle's
 * `DeliveryUrl`). mpv sends the token as an Authorization header instead (see
 * player.rs), so it stays out of the webview, mpv's command and log, and the
 * server's access log. server.rs takes it out of replies before they get here;
 * this is for anything that still carries one.
 */
export function withoutApiKey(address: string): string {
  const q = address.indexOf("?");
  if (q < 0) return address;
  const kept = address
    .slice(q + 1)
    .split("&")
    .filter((p) => !/^(api_?key)=/i.test(p));
  return kept.length ? `${address.slice(0, q)}?${kept.join("&")}` : address.slice(0, q);
}

/** The server's media source with every address in it cleaned by `withoutApiKey`. */
function sourceWithoutApiKey(ms: any): any {
  const out = { ...ms };
  if (typeof out.TranscodingUrl === "string") out.TranscodingUrl = withoutApiKey(out.TranscodingUrl);
  if (Array.isArray(out.MediaStreams)) {
    out.MediaStreams = out.MediaStreams.map((st: any) =>
      typeof st?.DeliveryUrl === "string" ? { ...st, DeliveryUrl: withoutApiKey(st.DeliveryUrl) } : st
    );
  }
  return out;
}

/**
 * The server writes `VideoBitrate` (the ceiling less the audio) into every
 * stream address and, starting the encode, copies the picture only if its own
 * bitrate is known and under that figure. A Matroska file often states none,
 * so its H.264 was re-encoded instead. Where nothing about the picture needs
 * work (no video reason in `TranscodeReasons`, no subtitle burnt in), the
 * figure is dropped and the copy goes ahead. For Auto's top only: under any
 * other rung the cap is the point. The Apple app's function of the same name.
 */
export function copyingVideoOfUnknownBitrate(url: string, ms: any): string {
  const video = (ms?.MediaStreams ?? []).find((st: any) => st?.Type === "Video");
  if (!video || video.BitRate) return url;
  const q = url.indexOf("?");
  if (q < 0) return url;
  const params = new URLSearchParams(url.slice(q + 1));
  const get = (name: string): string | null => {
    for (const [k, v] of params) if (k.toLowerCase() === name.toLowerCase()) return v;
    return null;
  };
  const reasons = (get("TranscodeReasons") ?? "").split(",").filter(Boolean);
  if (!reasons.length) return url;
  const picture = ["RefFramesNotSupported", "AnamorphicVideoNotSupported", "InterlacedVideoNotSupported"];
  if (reasons.some((r) => r.startsWith("Video") || picture.includes(r))) return url;
  if (get("SubtitleMethod")?.toLowerCase() === "encode" && Number(get("SubtitleStreamIndex") ?? -1) >= 0) return url;
  const kept = url
    .slice(q + 1)
    .split("&")
    .filter((part) => part.split("=")[0].toLowerCase() !== "videobitrate");
  return `${url.slice(0, q)}?${kept.join("&")}`;
}

export async function resolvePlayback(
  itemId: string,
  opts: {
    maxBitrate?: number;
    forceTranscode?: boolean;
    /** Auto's top: the ceiling is raised to carry the file's own picture, and
     *  a picture with no stated bitrate is copied rather than re-encoded. */
    copiesUpTo?: number;
    /** The picture size that goes with the rung asked for (playback.ts
     *  `sizeCapFor`); none for Direct Play. */
    sizeCap?: { width: number; height: number } | null;
    live?: boolean;
    startTicks?: number;
    /** The audio track a transcode carries (it holds only the one). */
    audio?: { mediaSourceId: string; index: number };
  } = {}
): Promise<PlaybackSource> {
  const s = session!;
  const force = !!opts.forceTranscode;
  const ceiling = opts.copiesUpTo ? Math.max(opts.copiesUpTo, opts.maxBitrate ?? 0) : opts.maxBitrate;
  const body: any = {
    UserId: s.userId,
    StartTimeTicks: opts.startTicks ?? 0,
    IsPlayback: true,
    AutoOpenLiveStream: true,
    DeviceProfile: deviceProfile(force, ceiling, ceiling ? opts.sizeCap : null),
    EnableDirectPlay: !force,
    EnableDirectStream: !force,
    EnableTranscoding: true,
  };
  if (ceiling) body.MaxStreamingBitrate = ceiling;
  // Only for a transcode: direct play delivers every track and mpv picks. The
  // server ignores the index without the source it belongs to.
  if (force && opts.audio) {
    body.MediaSourceId = opts.audio.mediaSourceId;
    body.AudioStreamIndex = opts.audio.index;
  }

  const info = await api(`/Items/${itemId}/PlaybackInfo`, { method: "POST", body });
  if (!info.MediaSources?.[0]) throw new Error("No playable media source returned by the server");
  const ms = sourceWithoutApiKey(info.MediaSources[0]);
  const playSessionId = info.PlaySessionId;
  const subtitles = externalSubtitles(s.server, ms);

  if (ms.TranscodingUrl && (force || (!ms.SupportsDirectPlay && !ms.SupportsDirectStream))) {
    const transcode = s.server + ms.TranscodingUrl;
    return {
      url: opts.copiesUpTo && !opts.live ? copyingVideoOfUnknownBitrate(transcode, ms) : transcode,
      playMethod: "Transcode",
      mediaSourceId: ms.Id,
      playSessionId,
      live: !!opts.live,
      mediaSource: ms,
      subtitles,
    };
  }

  // Direct stream of the original media. No `api_key` here: mpv is given the
  // token as an Authorization header instead (see player.rs), which keeps it
  // out of Jellyfin's access log and out of our own mpv log.
  const container = ms.Container || "mkv";
  const p = new URLSearchParams({
    static: "true",
    mediaSourceId: ms.Id,
    playSessionId,
    deviceId: s.deviceId,
  });
  if (ms.LiveStreamId) p.set("liveStreamId", ms.LiveStreamId);
  if (ms.ETag) p.set("Tag", ms.ETag);
  let url = `${s.server}/Videos/${itemId}/stream.${container}?${p}`;

  // Live channels that direct-play expose an open stream path instead.
  if (opts.live && ms.TranscodingUrl) {
    url = s.server + ms.TranscodingUrl;
    return { url, playMethod: "Transcode", mediaSourceId: ms.Id, playSessionId, live: true, mediaSource: ms, subtitles };
  }
  return {
    url,
    playMethod: "DirectStream",
    mediaSourceId: ms.Id,
    playSessionId,
    live: !!opts.live,
    mediaSource: ms,
    subtitles,
  };
}

/**
 * Stop the server's encode for a play session nobody is going to play: a
 * stream readied for a quality move that was then dropped (playback.ts
 * `moveQuality`). Jellyfin stops an unread encode on its own after about a
 * minute; this is so one isn't left running beside the stream playing for
 * that minute. Never fails: there may be no encode to stop.
 */
export async function stopEncode(playSessionId: string): Promise<void> {
  const s = session;
  if (!s || !playSessionId) return;
  const p = new URLSearchParams({ deviceId: s.deviceId, playSessionId });
  await api(`/Videos/ActiveEncodings?${p}`, { method: "DELETE" }).catch(() => {});
}

// ---------- Download URL builders ----------

export interface DownloadQuality {
  label: string;
  original?: boolean;
  videoBitrate?: number;
  audioBitrate?: number;
  maxWidth?: number;
  /** Resolution as people say it ("1080p"), for filenames. `maxWidth` is the
   *  wrong number to put there: nobody calls a 1080p file "1920p". */
  name?: string;
}

/**
 * Download rungs, largest-first. Unlike the streaming ladder these are
 * *video-only* rates — audio is requested separately and added to the estimate —
 * and the resolution is pinned with MaxWidth rather than inferred by the server.
 *
 * Sized for the h264 the download URL asks for, at the point where the re-encode
 * stops being distinguishable from its source on that size of picture. Grain and
 * gradients are what break first if you go lower.
 */
export const DOWNLOAD_QUALITIES: DownloadQuality[] = [
  { label: "Original quality", original: true },
  { label: "4K · 32 Mbps", name: "4K", videoBitrate: 32_000_000, audioBitrate: 384_000, maxWidth: 3840 },
  { label: "1440p · 16 Mbps", name: "1440p", videoBitrate: 16_000_000, audioBitrate: 256_000, maxWidth: 2560 },
  { label: "1080p · 9 Mbps", name: "1080p", videoBitrate: 9_000_000, audioBitrate: 256_000, maxWidth: 1920 },
  { label: "720p · 4.5 Mbps", name: "720p", videoBitrate: 4_500_000, audioBitrate: 192_000, maxWidth: 1280 },
  { label: "480p · 2 Mbps", name: "480p", videoBitrate: 2_000_000, audioBitrate: 192_000, maxWidth: 854 },
];

/** The rung Settings → Storage names as the default: the one every download
 *  menu offers first. Kept by its label, the key the Apple app uses too. */
export function defaultDownloadQuality(): DownloadQuality {
  if (!canTranscode()) return DOWNLOAD_QUALITIES[0]!;
  const label = appConfig.download_quality;
  return DOWNLOAD_QUALITIES.find((q) => q.label === label) ?? DOWNLOAD_QUALITIES[0]!;
}

/** The download rungs as a menu lists them: the default first, the rest in
 *  their own order. */
export function downloadQualityChoices(): DownloadQuality[] {
  const first = defaultDownloadQuality();
  return [first, ...DOWNLOAD_QUALITIES.filter((q) => q !== first)];
}

/**
 * A commentary or described-video soundtrack: one to pick on purpose, never
 * one to land on because it shares a language with the film's own. Read off
 * the track's title, from the server (`Title`, `DisplayTitle`) or mpv
 * (`title`), since neither flags it.
 */
export function isCommentaryTrack(st: any): boolean {
  const text = [st?.Title, st?.DisplayTitle, st?.title].filter((v) => typeof v === "string").join(" ");
  return /commentary|audio description|descriptive|described video/i.test(text);
}

/**
 * The server index of the soundtrack to play or convert, from mpv language
 * lists ("fre,fra") tried in order. Within a language the film's own track
 * wins over a commentary, even when the commentary comes first in the file.
 * With no list matching it is the source's default, or, when that default is
 * a commentary, the first other track in the same language. Null when the
 * source has no audio.
 */
export function preferredAudioIndex(ms: any, lists: string[]): number | null {
  const tracks: any[] = (ms?.MediaStreams ?? []).filter((st: any) => st?.Type === "Audio" && Number.isInteger(st.Index));
  if (!tracks.length) return null;
  const inLang = (lang: string): any =>
    tracks.find((st) => String(st.Language ?? "").toLowerCase() === lang && !isCommentaryTrack(st)) ??
    tracks.find((st) => String(st.Language ?? "").toLowerCase() === lang);
  for (const list of lists) {
    for (const lang of list.split(",").map((l) => l.trim().toLowerCase()).filter(Boolean)) {
      const hit = inLang(lang);
      if (hit) return hit.Index;
    }
  }
  const def = tracks.find((st) => st.Index === ms.DefaultAudioStreamIndex) ?? tracks[0];
  if (!isCommentaryTrack(def)) return def.Index;
  const lang = String(def.Language ?? "").toLowerCase();
  const other = tracks.find((st) => !isCommentaryTrack(st) && String(st.Language ?? "").toLowerCase() === lang) ?? tracks.find((st) => !isCommentaryTrack(st));
  return (other ?? def).Index;
}

/** The language last chosen while watching this item's series ("" if none). */
export function savedSeriesAudio(item: any): string {
  try {
    const raw = item?.SeriesId ? localStorage.getItem(`aquarium.tracks.${item.SeriesId}`) : null;
    return raw ? String(JSON.parse(raw)?.audio ?? "") : "";
  } catch {
    // No memory of a choice; the setting decides.
    return "";
  }
}

const configText = (v: unknown): string => (typeof v === "string" ? v : "");

/**
 * The soundtrack a stream of this item should carry, as the server numbers
 * it: the language last chosen for its series, else the Audio language
 * setting, skipping a commentary (`preferredAudioIndex`). What a transcode is
 * asked for, since it holds only the one track and the server, left to
 * itself, takes the first track in the user's language, commentary or not.
 */
export function streamAudioIndex(item: any): number | null {
  return preferredAudioIndex(item?.MediaSources?.[0], [savedSeriesAudio(item), configText(appConfig.audio_lang)]);
}

/**
 * The soundtrack a transcoded download should carry, as the server numbers
 * it, or null to leave it to the server's default. A converted download holds
 * one soundtrack, so it goes by the Download audio language setting when one
 * is set; otherwise it is the one the player would have picked: the language
 * last chosen for this series while watching it, else the Audio language
 * setting. All are mpv language lists ("fre,fra"), tried in order, and a
 * commentary is passed over for the film's own track in the same language.
 */
export function downloadAudioIndex(item: any): number | null {
  const ms = item?.MediaSources?.[0];
  const tracks: any[] = (ms?.MediaStreams ?? []).filter((st: any) => st?.Type === "Audio" && Number.isInteger(st.Index));
  if (tracks.length < 2) return null;
  const index = preferredAudioIndex(ms, [configText(appConfig.download_audio_lang), savedSeriesAudio(item), configText(appConfig.audio_lang)]);
  return index == null || index === ms.DefaultAudioStreamIndex ? null : index;
}

/** Audio rate for a rung. Defaulted rather than required so a download queued
 *  by an older version, restored from localStorage, still builds a valid URL. */
function audioRate(q: DownloadQuality): number {
  return q.audioBitrate ?? 192_000;
}

// ---------- Source media description ----------

/** Height → the name people actually use for it. */
function resolutionLabel(stream: any): string | null {
  const h = stream?.Height;
  const w = stream?.Width;
  if (!h) return null;
  if (h >= 2000 || w >= 3800) return "4K";
  if (h >= 1000) return "1080p";
  if (h >= 700) return "720p";
  if (h >= 550) return "576p";
  if (h >= 400) return "480p";
  return `${h}p`;
}

function channelLabel(stream: any): string | null {
  const layout = stream?.ChannelLayout;
  // Jellyfin names the plain layouts in lower case ("mono", "stereo").
  if (typeof layout === "string" && layout) return layout.charAt(0).toUpperCase() + layout.slice(1);
  switch (stream?.Channels) {
    case 8: return "7.1";
    case 6: return "5.1";
    case 2: return "Stereo";
    case 1: return "Mono";
    default: return null;
  }
}

/**
 * What the file on the server actually is: "1080p · HEVC · 5.1 · 8.4 GB".
 *
 * `MediaSources` was already being fetched for every item — only the download
 * size estimator read it — so the detail page could tell you the choices it was
 * offering but not what it was choosing between. Returns an empty list for
 * anything with no usable media source (a series, a stub).
 */
export function mediaSummary(item: any): string[] {
  const ms = item?.MediaSources?.[0];
  if (!ms) return [];
  const streams: any[] = ms.MediaStreams ?? [];
  const video = streams.find((s) => s.Type === "Video");
  const audio = streams.find((s) => s.Type === "Audio");
  const subs = streams.filter((s) => s.Type === "Subtitle").length;

  const upper = (v: unknown): string | null =>
    typeof v === "string" && v ? v.toUpperCase() : null;

  return [
    resolutionLabel(video),
    upper(video?.Codec),
    upper(audio?.Codec),
    channelLabel(audio),
    subs ? `${subs} subtitle track${subs === 1 ? "" : "s"}` : null,
    typeof ms.Size === "number" && ms.Size > 0 ? bytesToText(ms.Size) : null,
  ].filter((x): x is string => !!x);
}

/// Estimated on-disk size for a download choice. Exact for originals (server
/// reports file size), bitrate × runtime for transcodes.
export function estimateDownloadSize(item: any, q: DownloadQuality): number | null {
  if (q.original) {
    const size = item.MediaSources?.[0]?.Size ?? item.Size;
    return typeof size === "number" && size > 0 ? size : null;
  }
  const ticks = item.RunTimeTicks;
  if (!ticks || !q.videoBitrate) return null;
  const seconds = ticks / 10_000_000;
  // Video + audio, ~2% container overhead.
  return Math.round(((q.videoBitrate + audioRate(q)) / 8) * seconds * 1.02);
}

/**
 * The rung a download will actually use, which is not always the one asked for.
 *
 * A transcode that lands bigger than the file it came from is the worst of both
 * outcomes: more bytes on disk *and* a generation of quality thrown away
 * re-encoding. It is not a corner case — an efficiently encoded source (HEVC,
 * AV1, anything from a careful encoder) routinely sits well under the h264 rate
 * it takes to match it, so "4K · 32 Mbps" against a 12 Mbps HEVC remux is the
 * normal case rather than the odd one. Whenever the original is the smaller
 * file, take the original.
 *
 * Substitutes only downwards in size, and only when both numbers are real: with
 * no size reported by the server there is nothing to compare and the transcode
 * stands. The estimate it is compared against is bitrate x runtime, so a VBR
 * encode that comes in under its cap can still lose this bet — but only by the
 * margin between the cap and the average, and always in the safe direction.
 */
export function effectiveDownloadQuality(item: any, q: DownloadQuality): DownloadQuality {
  if (q.original) return q;
  const original = DOWNLOAD_QUALITIES.find((x) => x.original);
  if (!original) return q;
  if (!canTranscode()) return original;
  const originalSize = estimateDownloadSize(item, original);
  const transcoded = estimateDownloadSize(item, q);
  if (originalSize == null || transcoded == null) return q;
  return originalSize <= transcoded ? original : q;
}

/**
 * Download URLs carry no `api_key`. The Rust downloader authenticates with an
 * Authorization header, which matters more here than for playback: the URL is
 * written into the download's meta.json so an interrupted transfer can resume,
 * and a token embedded in it would sit in the downloads folder indefinitely.
 */
export function buildDownload(item: any, q: DownloadQuality): { url: string; fileName: string } {
  const s = session!;
  const safe = (item.Name ?? item.Id).replace(/[^\w\s.\-()\[\]']/g, "_").slice(0, 120);
  /** The version's id, where the title has several. */
  const version: string | undefined =
    item.DownloadVersion || versionsOf(item).length ? item.MediaSources?.[0]?.Id : undefined;
  if (q.original) {
    // Server text that becomes part of a file name. Jellyfin can report a list
    // ("mov,mp4,m4a"); the first entry is the extension.
    const reported = String(item.MediaSources?.[0]?.Container ?? item.Container ?? "")
      .split(",")[0]
      .trim()
      .toLowerCase();
    const container = /^[a-z0-9]{1,8}$/.test(reported) ? reported : "mkv";
    // `Download` sends the file of the id in its path, which for the title's
    // own id is always the first version. Each version is an item too, under
    // its source's id.
    return {
      url: `${s.server}/Items/${version ?? item.Id}/Download`,
      fileName: `${safe}.${container}`,
    };
  }
  const p = new URLSearchParams({
    static: "false",
    VideoCodec: "h264",
    AudioCodec: "aac",
    VideoBitrate: String(q.videoBitrate),
    AudioBitrate: String(audioRate(q)),
    MaxWidth: String(q.maxWidth),
    deviceId: s.deviceId,
    Context: "Static",
  });
  const audio = downloadAudioIndex(item);
  if (audio != null) p.set("AudioStreamIndex", String(audio));
  if (version) p.set("mediaSourceId", version);
  return {
    url: `${s.server}/Videos/${item.Id}/stream.mkv?${p}`,
    fileName: `${safe} (${q.name ?? `${q.maxWidth}w`}).mkv`,
  };
}

// ---------- Formatting helpers ----------

export function ticksToText(ticks?: number): string {
  if (!ticks) return "";
  const totalMin = Math.round(ticks / 600_000_000);
  const h = Math.floor(totalMin / 60);
  const m = totalMin % 60;
  return h > 0 ? `${h}h ${m}m` : `${m}m`;
}

/**
 * The year an item came out, for every kind of item: its production year, or
 * — where the server has none, as it often doesn't for an episode, a season
 * or a song — the year of its premiere date. Read off the date's text rather
 * than through `Date`: a New Year's Day premiere stored at midnight UTC would
 * otherwise read as the year before anywhere west of Greenwich. The Apple
 * app's `BaseItem.releaseYear`.
 */
export function releaseYear(item: any): number | null {
  const produced = Number(item?.ProductionYear);
  if (Number.isInteger(produced) && produced > 0) return produced;
  const year = Number(String(item?.PremiereDate ?? "").slice(0, 4));
  return Number.isInteger(year) && year > 0 ? year : null;
}

/**
 * Time still to watch ("24m"), or "" when it can't be said: plenty of items
 * (home videos, some live recordings) carry no RunTimeTicks, and the plain
 * subtraction then made "Resume ( left)" out of NaN.
 */
export function remainingText(runTimeTicks?: number, positionTicks?: number): string {
  if (!runTimeTicks || !isFinite(runTimeTicks)) return "";
  const left = runTimeTicks - (positionTicks ?? 0);
  return left > 0 ? ticksToText(left) : "";
}

export function secondsToClock(sec: number): string {
  if (!isFinite(sec) || sec < 0) sec = 0;
  const s = Math.floor(sec % 60);
  const m = Math.floor((sec / 60) % 60);
  const h = Math.floor(sec / 3600);
  const mm = String(m).padStart(2, "0");
  const ss = String(s).padStart(2, "0");
  return h > 0 ? `${h}:${mm}:${ss}` : `${m}:${ss}`;
}

export function bytesToText(n: number): string {
  if (n >= 1 << 30) return (n / (1 << 30)).toFixed(2) + " GiB";
  if (n >= 1 << 20) return (n / (1 << 20)).toFixed(1) + " MiB";
  if (n >= 1 << 10) return (n / (1 << 10)).toFixed(0) + " KiB";
  return n + " B";
}
