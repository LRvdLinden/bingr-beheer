// BingrTV (build 226, functie admin): invoer valideren, lijst en statistiek. Pure hulpjes zonder netwerk of database, getest in
// bingrtv_test.ts. Contract: de acties bingrtv_list, bingrtv_save, bingrtv_delete, bingrtv_check en bingrtv_stats (zie index.ts).
// Paden en ondertekenen: ../_shared/bingrtv.ts (gelijk aan de kopie in iptv-ios-appletv, functie bingrtv).
import { type MediaKind, parseMediaUrl, plainUrl } from "../_shared/bingrtv.ts";

export const SORT_MIN = -100000, SORT_MAX = 100000, SORT_DEFAULT = 100;
export const TITLE_MAX = 120, DESC_MAX = 2000;
export const STATS_DAYS = [7, 30, 90, 365, 0] as const;
/** Hoogstens zoveel afspeelsessies per statistiekverzoek (daarboven: truncated = true). */
export const MAX_EVENT_ROWS = 50000;
export const TZ = "Europe/Amsterdam";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const isId = (v: unknown): v is string => typeof v === "string" && UUID.test(v);

export const SEASON_MAX = 99, EPISODE_MAX = 9999;
export type SaveValue = {
  id: string | null; title: string; description: string | null; video_path: string; cover_path: string;
  video_hd_path: string | null; poster_path: string | null; visible: boolean; sort: number;
  /** null = losse video */
  series_id: string | null; season: number;
  /** null = volgende vrije nummer in dat seizoen (bepaalt index.ts met nextEpisode) */
  episode: number | null; show_live: boolean; show_series: boolean;
};
export type SaveError = { error: "bad_id" | "bad_title" | "bad_description" | "bad_visible" | "bad_sort" | "bad_video" | "bad_cover" | "bad_poster" | "bad_video_hd" | "bad_series" | "bad_season" | "bad_episode" | "bad_placement"; reason?: string };

/** Geheel getal uit een getal of cijferreeks, anders NaN. */
const wholeNum = (v: unknown): number => typeof v === "number" ? v : typeof v === "string" && /^\d{1,7}$/.test(v.trim()) ? Number(v) : NaN;

/** bingrtv_save: invoer -> waarden voor de database, of een fout (400) met eventueel de reden (bad_host, bad_path, bad_extension, …). */
export function cleanSave(b: Record<string, unknown>): { ok: true; value: SaveValue } | ({ ok: false } & SaveError) {
  const fail = (error: SaveError["error"], reason?: string) => ({ ok: false as const, error, reason });
  let id: string | null = null;
  if (b.id !== undefined && b.id !== null && b.id !== "") { if (!isId(b.id)) return fail("bad_id"); id = b.id.toLowerCase(); }
  const title = typeof b.title === "string" ? b.title.replace(/\s+/g, " ").trim() : "";
  if (!title || title.length > TITLE_MAX || /[\u0000-\u001f\u007f]/.test(title)) return fail("bad_title");
  let description: string | null = null;
  if (b.description !== undefined && b.description !== null) {
    if (typeof b.description !== "string") return fail("bad_description");
    const d = b.description.replace(/\r\n?/g, "\n").trim();
    if (d.length > DESC_MAX || /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/.test(d)) return fail("bad_description");
    description = d || null;
  }
  const visible = b.visible === undefined ? true : b.visible;
  if (typeof visible !== "boolean") return fail("bad_visible");
  let sort = SORT_DEFAULT;
  if (b.sort !== undefined && b.sort !== null && b.sort !== "") {
    const n = typeof b.sort === "number" ? b.sort : typeof b.sort === "string" && /^-?\d{1,7}$/.test(b.sort.trim()) ? Number(b.sort) : NaN;
    if (!Number.isInteger(n) || n < SORT_MIN || n > SORT_MAX) return fail("bad_sort");
    sort = n;
  }
  const video = parseMediaUrl(b.video, "video");
  if (!video.ok) return fail("bad_video", video.error);
  const cover = parseMediaUrl(b.cover, "cover");
  if (!cover.ok) return fail("bad_cover", cover.error);
  let poster: string | null = null;
  if (b.poster !== undefined && b.poster !== null && !(typeof b.poster === "string" && b.poster.trim() === "")) {
    const r = parseMediaUrl(b.poster, "cover");
    if (!r.ok) return fail("bad_poster", r.error);
    poster = r.path;
  }
  let hd: string | null = null;
  if (b.videoHd !== undefined && b.videoHd !== null && !(typeof b.videoHd === "string" && b.videoHd.trim() === "")) {
    const r = parseMediaUrl(b.videoHd, "video");
    if (!r.ok) return fail("bad_video_hd", r.error);
    if (r.path === video.path) return fail("bad_video_hd", "same_file");
    hd = r.path;
  }
  let seriesId: string | null = null;
  if (b.seriesId !== undefined && b.seriesId !== null && b.seriesId !== "") { if (!isId(b.seriesId)) return fail("bad_series"); seriesId = b.seriesId.toLowerCase(); }
  let season = 1;
  if (b.season !== undefined && b.season !== null && b.season !== "") {
    const n = wholeNum(b.season);
    if (!Number.isInteger(n) || n < 1 || n > SEASON_MAX) return fail("bad_season");
    season = n;
  }
  let episode: number | null = null;
  if (b.episode !== undefined && b.episode !== null && b.episode !== "") {
    const n = wholeNum(b.episode);
    if (!Number.isInteger(n) || n < 1 || n > EPISODE_MAX) return fail("bad_episode");
    episode = n;
  }
  const showLive = b.showLive === undefined || b.showLive === null ? true : b.showLive;
  const showSeries = b.showSeries === undefined || b.showSeries === null ? true : b.showSeries;
  if (typeof showLive !== "boolean" || typeof showSeries !== "boolean" || (!showLive && !showSeries)) return fail("bad_placement");
  // een losse video heeft altijd aflevering 1 van seizoen 1 (zoals in 227)
  if (!seriesId) { season = 1; episode = 1; }
  return { ok: true, value: { id, title, description, video_path: video.path, cover_path: cover.path, video_hd_path: hd, poster_path: poster, visible, sort,
    series_id: seriesId, season, episode, show_live: showLive, show_series: showSeries } };
}

/** Volgende vrije afleveringsnummer in een seizoen van een serie (max + 1, anders 1); `excludeId` = de video die je zelf bewerkt. */
export function nextEpisode(rows: { id: string; series_id?: string | null; season?: number | null; episode?: number | null }[], seriesId: string, season: number, excludeId: string | null = null): number {
  let max = 0;
  for (const r of rows) {
    if (r.series_id !== seriesId || (r.season ?? 1) !== season || (excludeId && r.id === excludeId)) continue;
    const e = Number(r.episode);
    if (Number.isInteger(e) && e > max) max = e;
  }
  return Math.min(max + 1, EPISODE_MAX);
}

// ---- Series (build 228): bingrtv_series_save / bingrtv_series_delete ----
export type SeriesSaveValue = { id: string | null; title: string; description: string | null; cover_path: string; poster_path: string | null; visible: boolean; sort: number };
export type SeriesSaveError = { error: "bad_id" | "bad_title" | "bad_description" | "bad_visible" | "bad_sort" | "bad_cover" | "bad_poster"; reason?: string };

/** bingrtv_series_save: invoer -> waarden voor de database, of een fout (400). Zelfde regels en URL-validatie als bij video's. */
export function cleanSeriesSave(b: Record<string, unknown>): { ok: true; value: SeriesSaveValue } | ({ ok: false } & SeriesSaveError) {
  const fail = (error: SeriesSaveError["error"], reason?: string) => ({ ok: false as const, error, reason });
  let id: string | null = null;
  if (b.id !== undefined && b.id !== null && b.id !== "") { if (!isId(b.id)) return fail("bad_id"); id = b.id.toLowerCase(); }
  const title = typeof b.title === "string" ? b.title.replace(/\s+/g, " ").trim() : "";
  if (!title || title.length > TITLE_MAX || /[\u0000-\u001f\u007f]/.test(title)) return fail("bad_title");
  let description: string | null = null;
  if (b.description !== undefined && b.description !== null) {
    if (typeof b.description !== "string") return fail("bad_description");
    const d = b.description.replace(/\r\n?/g, "\n").trim();
    if (d.length > DESC_MAX || /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/.test(d)) return fail("bad_description");
    description = d || null;
  }
  const visible = b.visible === undefined ? true : b.visible;
  if (typeof visible !== "boolean") return fail("bad_visible");
  let sort = SORT_DEFAULT;
  if (b.sort !== undefined && b.sort !== null && b.sort !== "") {
    const n = typeof b.sort === "number" ? b.sort : typeof b.sort === "string" && /^-?\d{1,7}$/.test(b.sort.trim()) ? Number(b.sort) : NaN;
    if (!Number.isInteger(n) || n < SORT_MIN || n > SORT_MAX) return fail("bad_sort");
    sort = n;
  }
  const cover = parseMediaUrl(b.cover, "cover");
  if (!cover.ok) return fail("bad_cover", cover.error);
  let poster: string | null = null;
  if (b.poster !== undefined && b.poster !== null && !(typeof b.poster === "string" && b.poster.trim() === "")) {
    const r = parseMediaUrl(b.poster, "cover");
    if (!r.ok) return fail("bad_poster", r.error);
    poster = r.path;
  }
  return { ok: true, value: { id, title, description, cover_path: cover.path, poster_path: poster, visible, sort } };
}

export type ItemDbRow = {
  id: string; title: string; description: string | null; video_path: string; cover_path: string; video_hd_path: string | null; poster_path?: string | null;
  visible: boolean; sort: number; created_at: string;
  series_id?: string | null; season?: number | null; episode?: number | null; show_live?: boolean | null; show_series?: boolean | null;
};
export type SeriesDbRow = { id: string; title: string; description: string | null; cover_path: string; poster_path: string | null; visible: boolean; sort: number; created_at: string };
export type Totals = Record<string, { plays: number; seconds: number }>;

const int = (v: unknown) => { const n = Number(v); return Number.isFinite(n) && n > 0 ? Math.floor(n) : 0; };
/** Totalen uit bingr_admin_bingrtv_totals() -> per item-id. */
export function totalsMap(rows: unknown): Totals {
  const out: Totals = {};
  if (!Array.isArray(rows)) return out;
  for (const r of rows as Record<string, unknown>[]) if (r && typeof r.item_id === "string") out[r.item_id] = { plays: int(r.plays), seconds: int(r.seconds) };
  return out;
}

/** bingrtv_list: alle video's en series (ook verborgen), links zonder handtekening. */
export function listView(rows: ItemDbRow[], totals: Totals, seriesRows: SeriesDbRow[] = []) {
  const episodes: Record<string, number> = {};
  for (const r of rows) if (r.series_id) episodes[r.series_id] = (episodes[r.series_id] ?? 0) + 1;
  return {
    series: seriesRows.map((s) => ({
      id: s.id, title: s.title, description: s.description ?? "", cover: plainUrl(s.cover_path), poster: s.poster_path ? plainUrl(s.poster_path) : null,
      visible: s.visible === true, sort: s.sort, episodes: episodes[s.id] ?? 0, createdAt: s.created_at,
    })),
    items: rows.map((r) => ({
      id: r.id, title: r.title, description: r.description ?? "", video: plainUrl(r.video_path), cover: plainUrl(r.cover_path),
      videoHd: r.video_hd_path ? plainUrl(r.video_hd_path) : null, poster: r.poster_path ? plainUrl(r.poster_path) : null, visible: r.visible === true, sort: r.sort,
      plays: totals[r.id]?.plays ?? 0, seconds: totals[r.id]?.seconds ?? 0, createdAt: r.created_at,
      seriesId: r.series_id ?? null, season: r.season ?? 1, episode: r.episode ?? 1, showLive: r.show_live !== false, showSeries: r.show_series !== false,
    })),
  };
}

/** bingrtv_stats: invoer. */
export function parseStats(b: Record<string, unknown>): { days: number } | { error: "bad_days" } {
  if (b.days === undefined || b.days === null) return { days: 30 };
  const d = typeof b.days === "number" ? b.days : typeof b.days === "string" && /^\d+$/.test(b.days) ? Number(b.days) : NaN;
  return (STATS_DAYS as readonly number[]).includes(d) ? { days: d } : { error: "bad_days" };
}

/** Begin van de periode (ISO) of null = alles. De periode loopt tot en met vandaag (Amsterdam): `days` kalenderdagen. */
export function statsSince(days: number, now: number): string | null {
  if (days <= 0) return null;
  const [y, m, d] = dayKey(now).split("-").map(Number);
  // lokale middernacht van de eerste dag; een uur marge voor de zomer-/wintertijd is niet nodig: de aggregatie filtert per dagsleutel
  return new Date(Date.UTC(y, m - 1, d - (days - 1)) - 14 * 3600_000).toISOString();
}

const fmt = new Intl.DateTimeFormat("en-CA", { timeZone: TZ, year: "numeric", month: "2-digit", day: "2-digit" });
/** Kalenderdag (YYYY-MM-DD) in Amsterdam. */
export function dayKey(ms: number): string { return fmt.format(new Date(ms)); }

export type EventRow = { item_id: string | null; surface: string | null; platform: string | null; device: string | null; seconds: number | null; created_at: string };
type Agg = { sessions: number; seconds: number };
const add = (m: Map<string, Agg>, k: string, s: number) => { const a = m.get(k) ?? { sessions: 0, seconds: 0 }; a.sessions++; a.seconds += s; m.set(k, a); };
const top = (m: Map<string, Agg>) => [...m].map(([k, a]) => ({ k, ...a })).sort((a, b) => b.sessions - a.sessions || b.seconds - a.seconds || a.k.localeCompare(b.k));

/** Kalenderdagen (YYYY-MM-DD, oplopend) van `days` dagen eindigend op dayKey. */
export function dayRange(endKey: string, days: number): string[] {
  const [y, m, d] = endKey.split("-").map(Number);
  const out: string[] = [];
  for (let i = days - 1; i >= 0; i--) out.push(new Date(Date.UTC(y, m - 1, d - i)).toISOString().slice(0, 10));
  return out;
}

/** Sessies -> de statistiek van bingrtv_stats. days 0 = alles (dan alleen dagen met sessies); anders alle dagen van de periode (ook met 0). */
export function aggregateStats(rows: EventRow[], titles: Record<string, string>, days: number, now: number, truncated = false, seriesOf: Record<string, { id: string; title: string }> = {}) {
  const today = dayKey(now), keys = days > 0 ? dayRange(today, days) : null, inRange = keys ? new Set(keys) : null;
  const surface = new Map<string, Agg>([["live", { sessions: 0, seconds: 0 }], ["series", { sessions: 0, seconds: 0 }]]);
  const platform = new Map<string, Agg>(), device = new Map<string, Agg>(), day = new Map<string, Agg>();
  const item = new Map<string, { sessions: number; seconds: number; live: number; series: number }>();
  const devices = new Set<string>();
  let sessions = 0, seconds = 0;
  for (const r of rows) {
    const t = Date.parse(r.created_at);
    if (!Number.isFinite(t)) continue;
    const dk = dayKey(t);
    if (inRange && !inRange.has(dk)) continue;
    const s = int(r.seconds);
    sessions++; seconds += s;
    add(day, dk, s);
    if (r.surface === "live" || r.surface === "series") add(surface, r.surface, s);
    add(platform, r.platform || "onbekend", s);
    const dev = (r.device ?? "").trim();
    if (dev) devices.add(dev);
    add(device, dev || "Onbekend", s);
    if (r.item_id) {
      const a = item.get(r.item_id) ?? { sessions: 0, seconds: 0, live: 0, series: 0 };
      a.sessions++; a.seconds += s;
      if (r.surface === "live") a.live++; else if (r.surface === "series") a.series++;
      item.set(r.item_id, a);
    }
  }
  const dayRows = keys ? keys.map((k) => ({ day: k, ...(day.get(k) ?? { sessions: 0, seconds: 0 }) }))
    : [...day].map(([k, a]) => ({ day: k, ...a })).sort((a, b) => a.day.localeCompare(b.day));
  return {
    totals: { sessions, seconds, items: item.size, devices: devices.size },
    bySurface: ["live", "series"].map((k) => ({ surface: k, ...surface.get(k)! })),
    byPlatform: top(platform).map(({ k, sessions, seconds }) => ({ platform: k, sessions, seconds })),
    byDevice: top(device).slice(0, 25).map(({ k, sessions, seconds }) => ({ device: k, sessions, seconds })),
    byItem: [...item].map(([id, a]) => ({ id, title: titles[id] ?? "", sessions: a.sessions, seconds: a.seconds, live: a.live, series: a.series, seriesId: seriesOf[id]?.id ?? null, seriesTitle: seriesOf[id]?.title ?? null }))
      .sort((a, b) => b.sessions - a.sessions || b.seconds - a.seconds || a.id.localeCompare(b.id)),
    byDay: dayRows.map(({ day, sessions, seconds }) => ({ day, sessions, seconds })),
    truncated,
  };
}

// ---- bingrtv_check: een bestand op de hosting controleren (HEAD/Range 0-0 op een korte ondertekende link) ----
export type FileStatus = "ok" | "not_found" | "forbidden" | "bad_type" | "empty" | "error" | "unreachable" | "invalid";
export type FileCheck = { status: FileStatus; bytes?: number; type?: string; reason?: string };

/** Antwoord van de hosting (status, Content-Range, Content-Length, Content-Type) -> uitslag. `kind` bepaalt het verwachte type. */
export function fileCheck(kind: MediaKind, http: number, h: { contentRange?: string | null; contentLength?: string | null; contentType?: string | null }): FileCheck {
  const type = (h.contentType ?? "").split(";")[0].trim().toLowerCase().slice(0, 40) || undefined;
  if (http === 404) return { status: "not_found" };
  if (http === 403) return { status: "forbidden" };   // handtekening afgewezen: sleutel op de server wijkt af, of het pad ligt buiten de root
  if (http === 416) return { status: "empty" };
  if (http !== 200 && http !== 206) return { status: "error" };
  const m = /^bytes \d+-\d+\/(\d+)$/.exec((h.contentRange ?? "").trim());
  const bytes = m ? Number(m[1]) : http === 200 && /^\d+$/.test(h.contentLength ?? "") ? Number(h.contentLength) : undefined;
  if (bytes === 0) return { status: "empty", bytes, type };
  const okType = kind === "video" ? type === "video/mp4" : !!type && /^image\/(jpeg|png|webp)$/.test(type);
  if (!okType) return { status: "bad_type", bytes, type };
  return { status: "ok", bytes, type };
}

export type CheckField = "video" | "cover" | "poster" | "videoHd" | "seriesCover" | "seriesPoster";
export type CheckBody = { video: string; cover: string; videoHd: string | null };
/** bingrtv_check: invoer -> paden per veld (of de reden van afkeuren per veld, die dan als `invalid` in het antwoord komt). */
export function parseCheck(b: Record<string, unknown>): { paths: Partial<Record<CheckField, string>>; invalid: Partial<Record<CheckField, string>> } {
  const paths: Partial<Record<CheckField, string>> = {}, invalid: Partial<Record<CheckField, string>> = {};
  for (const [f, kind] of [["video", "video"], ["cover", "cover"], ["poster", "cover"], ["videoHd", "video"], ["seriesCover", "cover"], ["seriesPoster", "cover"]] as const) {
    const v = b[f];
    // video en cover zijn verplicht, tenzij alleen een serie gecontroleerd wordt (alleen seriesCover/seriesPoster meegegeven)
    const seriesOnly = b.video === undefined && b.cover === undefined && (b.seriesCover !== undefined || b.seriesPoster !== undefined);
    if ((f === "videoHd" || f === "poster" || f === "seriesCover" || f === "seriesPoster" || (seriesOnly && (f === "video" || f === "cover"))) && (v === undefined || v === null || (typeof v === "string" && v.trim() === ""))) continue;
    const r = parseMediaUrl(v, kind);
    if (r.ok) paths[f] = r.path; else invalid[f] = r.error;
  }
  return { paths, invalid };
}
