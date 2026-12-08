// deno test supabase/functions/admin/bingrtv_test.ts — BingrTV (build 226), zonder netwerk of database.
import { aggregateStats, cleanSave, dayKey, dayRange, fileCheck, isId, listView, parseCheck, parseStats, statsSince, totalsMap } from "./bingrtv.ts";
function eq(a: unknown, b: unknown, msg = "") {
  const x = JSON.stringify(a), y = JSON.stringify(b);
  if (x !== y) throw new Error(`${msg} verwacht ${y}, kreeg ${x}`);
}
const H = "https://bingrtv.bingr.online/";
const good = { title: "  Noorse   Kerst Lodge ", description: "Drie uur gezellig.", video: H + "noorse/film_4K.mp4", cover: H + "noorse/cover.jpg", poster: H + "noorse/poster.png",
  videoHd: H + "noorse/film_1080.mp4", visible: true, sort: 10 };
const err = (b: Record<string, unknown>) => { const r = cleanSave(b); return r.ok ? null : { error: r.error, reason: r.reason }; };

Deno.test("save: geldig, opgeschoond en paden uit de URL's", () => {
  const r = cleanSave(good);
  eq(r.ok && r.value, { id: null, title: "Noorse Kerst Lodge", description: "Drie uur gezellig.", video_path: "noorse/film_4K.mp4", cover_path: "noorse/cover.jpg",
    video_hd_path: "noorse/film_1080.mp4", poster_path: "noorse/poster.png", visible: true, sort: 10 });
  const m = cleanSave({ title: "A", video: H + "a.mp4", cover: H + "a.webp" });
  eq(m.ok && m.value, { id: null, title: "A", description: null, video_path: "a.mp4", cover_path: "a.webp", video_hd_path: null, poster_path: null, visible: true, sort: 100 });
  const w = cleanSave({ ...good, id: "AAAAAAAA-1111-4111-8111-111111111111", videoHd: "  ", description: "  ", sort: "-5" });
  eq(w.ok && [w.value.id, w.value.video_hd_path, w.value.description, w.value.sort], ["aaaaaaaa-1111-4111-8111-111111111111", null, null, -5]);
});

Deno.test("save: URL -> pad weigert andere hosts en trucs, met reden", () => {
  eq(err({ ...good, video: "https://evil.example/a.mp4" }), { error: "bad_video", reason: "bad_host" });
  eq(err({ ...good, video: "http://bingrtv.bingr.online/a.mp4" }), { error: "bad_video", reason: "bad_url" });
  eq(err({ ...good, video: H + "a/../b.mp4" }), { error: "bad_video", reason: "bad_url" });
  eq(err({ ...good, video: H + "a/%2e%2e/b.mp4" }), { error: "bad_video", reason: "bad_path" });
  eq(err({ ...good, video: H + "a\\b.mp4" }), { error: "bad_video", reason: "bad_url" });
  eq(err({ ...good, video: H + "a.mp4?x=1" }), { error: "bad_video", reason: "bad_path" });
  eq(err({ ...good, video: H + "a.php" }), { error: "bad_video", reason: "bad_extension" });
  eq(err({ ...good, video: H + "a.jpg" }), { error: "bad_video", reason: "bad_extension" });
  eq(err({ ...good, cover: H + "a.mp4" }), { error: "bad_cover", reason: "bad_extension" });
  eq(err({ ...good, cover: undefined }), { error: "bad_cover", reason: "bad_url" });
  eq(err({ ...good, poster: "https://evil.example/p.jpg" }), { error: "bad_poster", reason: "bad_host" });
  eq(err({ ...good, poster: H + "p.mp4" }), { error: "bad_poster", reason: "bad_extension" });
  eq(err({ ...good, poster: H + "a/../p.jpg" }), { error: "bad_poster", reason: "bad_url" });
  eq(err({ ...good, poster: 5 }), { error: "bad_poster", reason: "bad_url" });
  eq(cleanSave({ ...good, poster: "  " }).ok && (cleanSave({ ...good, poster: null }) as { value: { poster_path: unknown } }).value.poster_path, null);
  eq(err({ ...good, videoHd: "https://bingr.online/a.mp4" }), { error: "bad_video_hd", reason: "bad_host" });
  eq(err({ ...good, videoHd: good.video }), { error: "bad_video_hd", reason: "same_file" });
});

Deno.test("save: titel, beschrijving, zichtbaar, volgorde en id", () => {
  eq(err({ ...good, title: "" })?.error, "bad_title");
  eq(err({ ...good, title: "   " })?.error, "bad_title");
  eq(err({ ...good, title: "x".repeat(121) })?.error, "bad_title");
  eq(err({ ...good, title: undefined })?.error, "bad_title");
  eq(err({ ...good, title: "a\u0007b" })?.error, "bad_title");
  eq(cleanSave({ ...good, title: "x".repeat(120) }).ok, true);
  eq(err({ ...good, description: 5 })?.error, "bad_description");
  eq(err({ ...good, description: "x".repeat(2001) })?.error, "bad_description");
  eq(err({ ...good, visible: "ja" })?.error, "bad_visible");
  eq(err({ ...good, sort: 1.5 })?.error, "bad_sort");
  eq(err({ ...good, sort: 100001 })?.error, "bad_sort");
  eq(err({ ...good, sort: "abc" })?.error, "bad_sort");
  eq(cleanSave({ ...good, sort: -100000 }).ok, true);
  eq(err({ ...good, id: "123" })?.error, "bad_id");
  eq(err({ ...good, id: 5 })?.error, "bad_id");
  eq(isId("00000000-0000-4000-8000-0000000000a1"), true);
  eq(isId("x"), false);
});

Deno.test("lijst: links zonder handtekening, totalen en verborgen items", () => {
  const rows = [
    { id: "00000000-0000-4000-8000-0000000000a1", title: "Een", description: null, video_path: "a/film één.mp4", cover_path: "a/c.jpg", video_hd_path: null, poster_path: "a/p.jpg", visible: false, sort: 5, created_at: "2026-12-01T10:00:00Z" },
    { id: "00000000-0000-4000-8000-0000000000a2", title: "Twee", description: "T", video_path: "b.mp4", cover_path: "b.png", video_hd_path: "b_hd.mp4", visible: true, sort: 6, created_at: "2026-12-02T10:00:00Z" },
  ];
  const t = totalsMap([{ item_id: rows[1].id, plays: "3", seconds: 7200 }, { item_id: "x", plays: -1, seconds: "kapot" }, null, 5]);
  eq(t[rows[1].id], { plays: 3, seconds: 7200 });
  eq(t.x, { plays: 0, seconds: 0 });
  eq(totalsMap(null), {});
  const v = listView(rows, t);
  eq(v.items[0], { id: rows[0].id, title: "Een", description: "", video: H + "a/film%20%C3%A9%C3%A9n.mp4", cover: H + "a/c.jpg", videoHd: null, poster: H + "a/p.jpg",
    visible: false, sort: 5, plays: 0, seconds: 0, createdAt: "2026-12-01T10:00:00Z" });
  eq(v.items[1].videoHd, H + "b_hd.mp4");
  eq(v.items[1].poster, null);
  eq([v.items[1].plays, v.items[1].seconds], [3, 7200]);
  if (JSON.stringify(v).includes("play.php") || JSON.stringify(v).includes("&s=")) throw new Error("geen handtekening in het beheer");
});

Deno.test("stats: invoer en periode", () => {
  eq(parseStats({}), { days: 30 });
  for (const d of [7, 30, 90, 365, 0, "7"]) eq(parseStats({ days: d }), { days: Number(d) });
  for (const d of [1, 8, -7, 1000, "x", 7.5, true]) eq(parseStats({ days: d }), { error: "bad_days" }, String(d));
  const now = Date.parse("2026-12-08T10:00:00Z");
  eq(dayKey(now), "2026-12-08");
  eq(dayKey(Date.parse("2026-12-08T23:30:00Z")), "2026-12-09");          // Amsterdam (winter, UTC+1)
  eq(dayKey(Date.parse("2026-07-01T22:30:00Z")), "2026-07-02");          // zomertijd UTC+2
  eq(dayRange("2026-03-02", 4), ["2026-02-27", "2026-02-28", "2026-03-01", "2026-03-02"]);
  eq(dayRange("2028-03-01", 2), ["2028-02-29", "2028-03-01"]);          // schrikkeljaar
  eq(statsSince(0, now), null);
  eq(Date.parse(statsSince(7, now)!) < Date.parse("2026-12-02T00:00:00+01:00"), true);
});

const T = { a: "Film A", b: "Film B" };
const A = "00000000-0000-4000-8000-0000000000a1", B = "00000000-0000-4000-8000-0000000000a2";
const ev = (created_at: string, item_id: string | null, surface: string | null, platform: string | null, device: string | null, seconds: number | null) =>
  ({ item_id, surface, platform, device, seconds, created_at });

Deno.test("stats: aggregatie per scherm, platform, apparaat, video en dag", () => {
  const now = Date.parse("2026-12-08T10:00:00Z");
  const rows = [
    ev("2026-12-08T09:00:00Z", A, "live", "tvos", "Apple TV 4K", 600),
    ev("2026-12-08T09:30:00Z", A, "live", "tvos", "Apple TV 4K", 300),
    ev("2026-12-07T20:00:00Z", B, "series", "ios", "iPhone 15", 120),
    ev("2026-12-07T22:59:59Z", A, "series", "android", null, 0),
    ev("2026-12-06T23:30:00Z", B, "live", "web", "Chrome", 60),        // Amsterdam: 7 december
    ev("2026-11-01T12:00:00Z", A, "live", "ios", "iPhone 15", 999),    // buiten 7 dagen
    ev("kapot", A, "live", "ios", "x", 1),
  ];
  const s = aggregateStats(rows, { [A]: "Film A", [B]: "Film B" }, 7, now);
  eq(s.totals, { sessions: 5, seconds: 1080, items: 2, devices: 3 });
  eq(s.bySurface, [{ surface: "live", sessions: 3, seconds: 960 }, { surface: "series", sessions: 2, seconds: 120 }]);
  eq(s.byPlatform, [{ platform: "tvos", sessions: 2, seconds: 900 }, { platform: "ios", sessions: 1, seconds: 120 }, { platform: "web", sessions: 1, seconds: 60 }, { platform: "android", sessions: 1, seconds: 0 }]);
  eq(s.byDevice[0], { device: "Apple TV 4K", sessions: 2, seconds: 900 });
  eq(s.byDevice.map((d) => d.device), ["Apple TV 4K", "iPhone 15", "Chrome", "Onbekend"]);
  eq(s.byItem, [{ id: A, title: "Film A", sessions: 3, seconds: 900, live: 2, series: 1 }, { id: B, title: "Film B", sessions: 2, seconds: 180, live: 1, series: 1 }]);
  eq(s.byDay.length, 7);
  eq(s.byDay[0].day, "2026-12-02");
  eq(s.byDay[6], { day: "2026-12-08", sessions: 2, seconds: 900 });
  eq(s.byDay.find((d) => d.day === "2026-12-07"), { day: "2026-12-07", sessions: 3, seconds: 180 });
  eq(s.byDay.find((d) => d.day === "2026-12-05"), { day: "2026-12-05", sessions: 0, seconds: 0 });
  eq(s.byDay.reduce((n, d) => n + d.sessions, 0), s.totals.sessions);
  eq(s.truncated, false);
});

Deno.test("stats: alles (days 0), leeg en onbekende waarden", () => {
  const now = Date.parse("2026-12-08T10:00:00Z");
  const all = aggregateStats([ev("2026-11-01T12:00:00Z", A, "live", "ios", "iPhone", 10), ev("2026-12-08T09:00:00Z", A, "series", "weird", "", null)], {}, 0, now, true);
  eq(all.totals, { sessions: 2, seconds: 10, items: 1, devices: 1 });
  eq(all.byDay, [{ day: "2026-11-01", sessions: 1, seconds: 10 }, { day: "2026-12-08", sessions: 1, seconds: 0 }]);
  eq(all.byItem[0].title, "");
  eq(all.truncated, true);
  const empty = aggregateStats([], {}, 30, now);
  eq(empty.totals, { sessions: 0, seconds: 0, items: 0, devices: 0 });
  eq(empty.bySurface, [{ surface: "live", sessions: 0, seconds: 0 }, { surface: "series", sessions: 0, seconds: 0 }]);
  eq(empty.byDay.length, 30);
  eq(empty.byPlatform, []);
});

Deno.test("stats: top 25 apparaten, gesorteerd op sessies", () => {
  const now = Date.parse("2026-12-08T10:00:00Z");
  const rows = Array.from({ length: 40 }, (_, i) => ev("2026-12-08T09:00:00Z", A, "live", "web", `Toestel ${String(i).padStart(2, "0")}`, 1))
    .concat(Array.from({ length: 5 }, () => ev("2026-12-08T09:00:00Z", A, "live", "web", "Favoriet", 1)));
  const s = aggregateStats(rows, {}, 7, now);
  eq(s.byDevice.length, 25);
  eq(s.byDevice[0], { device: "Favoriet", sessions: 5, seconds: 5 });
  eq(s.totals.devices, 41);
});

Deno.test("check: uitslag per bestand", () => {
  eq(fileCheck("video", 206, { contentRange: "bytes 0-0/4294967296", contentType: "video/mp4" }), { status: "ok", bytes: 4294967296, type: "video/mp4" });
  eq(fileCheck("video", 200, { contentLength: "1234", contentType: "video/mp4" }), { status: "ok", bytes: 1234, type: "video/mp4" });
  eq(fileCheck("cover", 206, { contentRange: "bytes 0-0/55", contentType: "image/jpeg" }), { status: "ok", bytes: 55, type: "image/jpeg" });
  eq(fileCheck("cover", 200, { contentLength: "5", contentType: "image/webp; charset=binary" }).status, "ok");
  eq(fileCheck("video", 404, {}), { status: "not_found" });
  eq(fileCheck("video", 403, {}), { status: "forbidden" });
  eq(fileCheck("video", 416, {}), { status: "empty" });
  eq(fileCheck("video", 302, {}), { status: "error" });
  eq(fileCheck("video", 500, {}), { status: "error" });
  eq(fileCheck("video", 206, { contentRange: "bytes 0-0/10", contentType: "text/html" }).status, "bad_type");
  eq(fileCheck("cover", 206, { contentRange: "bytes 0-0/10", contentType: "video/mp4" }).status, "bad_type");
  eq(fileCheck("video", 206, { contentRange: "bytes 0-0/10" }).status, "bad_type");
  eq(fileCheck("video", 200, { contentLength: "0", contentType: "video/mp4" }).status, "empty");
  eq(fileCheck("video", 206, { contentRange: "rommel", contentType: "video/mp4" }), { status: "ok", bytes: undefined, type: "video/mp4" });
});

Deno.test("check: invoer per veld, videoHd optioneel", () => {
  eq(parseCheck({ video: H + "a.mp4", cover: H + "a.jpg" }), { paths: { video: "a.mp4", cover: "a.jpg" }, invalid: {} });
  eq(parseCheck({ video: H + "a.mp4", cover: H + "a.jpg", poster: H + "p.webp" }).paths.poster, "p.webp");
  eq(parseCheck({ video: H + "a.mp4", cover: H + "a.jpg", poster: "" }).paths.poster, undefined);
  eq(parseCheck({ video: H + "a.mp4", cover: H + "a.jpg", poster: H + "p.mp4" }).invalid, { poster: "bad_extension" });
  eq(parseCheck({ video: H + "a.mp4", cover: H + "a.jpg", videoHd: "" }).paths.videoHd, undefined);
  eq(parseCheck({ video: H + "a.mp4", cover: H + "a.jpg", videoHd: H + "h.mp4" }).paths.videoHd, "h.mp4");
  eq(parseCheck({ video: "https://x.example/a.mp4", cover: H + "a.mp4", videoHd: 5 }), { paths: {}, invalid: { video: "bad_host", cover: "bad_extension", videoHd: "bad_url" } });
  eq(parseCheck({}), { paths: {}, invalid: { video: "bad_url", cover: "bad_url" } });
});
