// deno test --no-check supabase/functions/admin/release_watch_test.ts
// Automatische releasemelding: beslislogica. Alleen verzonnen gegevens.
import { appleSource, applePlatforms, buildView, cleanSet, decide, defaultState, isQuiet, mergeChannels, nlHour, recordSent, seedApple, stateView } from "./release_watch.ts";

const eq = (a: unknown, b: unknown, m = "") => { if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${m}: ${JSON.stringify(a)} != ${JSON.stringify(b)}`); };
const DAY = new Date("2026-12-02T12:00:00Z");      // 13:00 NL
const NIGHT = new Date("2026-12-02T22:30:00Z");    // 23:30 NL
const EARLY = new Date("2026-12-02T06:59:00Z");    // 07:59 NL
const MORNING = new Date("2026-12-02T07:00:00Z");  // 08:00 NL
const ready = (version: string, build: number) => ({ ready: { version, build }, waiting: null, ios_build: build, tvos_build: build });
const wait = (waiting: string, ios: number | null, tv: number | null) => ({ ready: null, waiting, ios_build: ios, tvos_build: tv });
const st = (apple: number | null, android: number | null, enabled = true) => ({ ...defaultState(), enabled,
  apple: apple ? { version: "1.1.6", build: apple, at: "2026-12-01T10:00:00.000Z" } : null, android: android ? { version: "1.1.6", build: android, at: "2026-12-01T10:00:00.000Z" } : null });

Deno.test("stille uren: 22:00 t/m 07:59 Nederlandse tijd", () => {
  eq([nlHour(DAY), isQuiet(DAY), isQuiet(NIGHT), isQuiet(EARLY), isQuiet(MORNING)], [13, false, true, true, false]);
  eq(isQuiet(new Date("2026-07-01T20:00:00Z")), true, "zomertijd: 22:00 NL");
  eq(isQuiet(new Date("2026-07-01T19:59:00Z")), false, "zomertijd: 21:59 NL");
});
Deno.test("eerste run: alleen vastleggen (seed), niets sturen", () => {
  const d = decide(DAY, defaultState(), ready("1.1.6", 218), { version: "1.1.6", build: 218 });
  eq(d.send, []); eq(d.seeded, ["apple", "android"]);
  eq([d.state.apple?.build, d.state.android?.build], [218, 218]);
});
Deno.test("seed met een versie waarop nog gewacht wordt: laagste Ready-build, zodat hij later wel langskomt", () => {
  const d1 = decide(DAY, defaultState(), wait("tvos", 218, 212), null);
  eq(d1.state.apple?.build, 212); eq(d1.seeded, ["apple"]);
  const d2 = decide(DAY, d1.state, ready("1.1.6", 218), null);
  eq(d2.send, [{ group: "apple", version: "1.1.6", build: 218 }], "pas als beide klaar zijn");
  eq(seedApple(wait("x", null, null), null, null), null, "niets bekend: nog niet seeden");
  eq(decide(DAY, defaultState(), wait("geen_van_beide", null, null), null).seeded, []);
});
Deno.test("Apple: alleen iOS Ready = niet sturen, alleen tvOS Ready = niet sturen, beide = sturen, daarna nooit opnieuw", () => {
  const prev = st(212, null);
  eq(decide(DAY, prev, wait("tvos", 218, 212), null).send, [], "alleen iOS");
  eq(decide(DAY, prev, wait("ios", 212, 218), null).send, [], "alleen tvOS");
  eq(decide(DAY, prev, wait("build_verschilt", 218, 217), null).send, [], "builds lopen uiteen");
  const d = decide(DAY, prev, ready("1.1.6", 218), null);
  eq(d.send, [{ group: "apple", version: "1.1.6", build: 218 }], "beide");
  const after = recordSent(d.state, d.send[0], DAY, 12, false);
  eq(decide(DAY, after, ready("1.1.6", 218), null).send, [], "niet opnieuw");
  eq(after.apple?.build, 218); eq(after.apple?.devices, 12);
});
Deno.test("Apple: dezelfde of lagere build = niets", () => {
  eq(decide(DAY, st(218, null), ready("1.1.6", 218), null).send, []);
  eq(decide(DAY, st(218, null), ready("1.1.5", 210), null).send, []);
});
Deno.test("Android: nieuwe APK met hogere build in Downloads", () => {
  const prev = st(null, 212);
  eq(decide(DAY, { ...prev, apple: st(212, null).apple }, null, { version: "1.1.6", build: 218 }).send, [{ group: "android", version: "1.1.6", build: 218 }]);
  eq(decide(DAY, prev, null, { version: "1.1.6", build: 212 }).send, [], "zelfde build");
  eq(decide(DAY, prev, null, null).send, [], "bron onbereikbaar");
});
Deno.test("beide tegelijk: twee meldingen, een per platform", () => {
  const d = decide(DAY, st(212, 212), ready("1.1.6", 218), { version: "1.1.6", build: 218 });
  eq(d.send.map((x) => x.group), ["apple", "android"]);
});
Deno.test("stille uren: wachten, de staat blijft zodat het om 08:00 alsnog gaat", () => {
  const prev = st(212, 212);
  const d = decide(NIGHT, prev, ready("1.1.6", 218), { version: "1.1.6", build: 218 });
  eq([d.send, d.held, d.state.apple?.build, d.state.android?.build], [[], "stille_uren", 212, 212]);
  eq(decide(EARLY, prev, ready("1.1.6", 218), null).send, [], "07:59 nog stil");
  eq(decide(MORNING, d.state, ready("1.1.6", 218), { version: "1.1.6", build: 218 }).send.length, 2, "08:00 gaat het uit");
});
Deno.test("kill-switch: niets sturen, wel de stand bijhouden", () => {
  const d = decide(DAY, st(212, 212, false), ready("1.1.6", 218), { version: "1.1.6", build: 218 });
  eq([d.send, d.held, d.state.enabled], [[], "uitgezet", false]);
  eq(d.state.apple?.build, 212, "build blijft oud: bij weer aanzetten gaat hij alsnog");
});
Deno.test("kapotte invoer: geen melding bij ongeldige versie of build", () => {
  eq(decide(DAY, st(212, 212), { ready: { version: "x y", build: 218 }, waiting: null }, null).send, []);
  eq(decide(DAY, st(212, 212), null, { version: "1.1.6", build: 0 }).send, []);
  eq(decide(DAY, st(212, 212), null, { version: "1.1.6", build: 218.5 }).send, []);
});
Deno.test("stateView: standaard aan, alleen enabled:false zet uit, kapotte velden vallen terug", () => {
  eq(stateView(null), defaultState());
  eq(stateView({ enabled: "nee", apple: { build: "x" }, android: { version: "1.1.6", build: 5, at: "kapot" } }).enabled, true);
  eq(stateView({ enabled: false }).enabled, false);
  eq(stateView({ apple: { version: "1.1.6", build: 7, at: "2026-12-02T10:00:00Z", devices: 3 } }).apple, { version: "1.1.6", build: 7, at: "2026-12-02T10:00:00.000Z", devices: 3 });
});
Deno.test("appleSource en applePlatforms uit het antwoord van apple-sales", () => {
  const raw = { configured: true, at: "x", platforms: [
    { platform: "IOS", latest: { version: "1.1.6", state: "READY_FOR_SALE" }, ready: { id: "a", version: "1.1.6", build: 218 } },
    { platform: "TV_OS", latest: { version: "1.1.6", state: "IN_REVIEW" }, ready: { id: "b", version: "1.1.5", build: 210 } }],
    ready: null, waiting: "versie_verschilt" };
  eq(appleSource(raw), { ready: null, waiting: "versie_verschilt", ios_build: 218, tvos_build: 210 });
  eq(applePlatforms(raw).tvos, { version: "1.1.6", state: "IN_REVIEW", ready_version: "1.1.5", ready_build: 210 });
  eq(appleSource({ configured: false }), null); eq(appleSource({ configured: true, error: "asc_forbidden" }), null); eq(appleSource(null), null);
  eq(appleSource({ configured: true, ready: { version: "1.1.6", build: 218 }, platforms: [] })?.ready, { version: "1.1.6", build: 218 });
});
Deno.test("buildView: toont per platform de status en waarop gewacht wordt", () => {
  const v = buildView(DAY, st(212, 212), { configured: true, platforms: [{ platform: "IOS", latest: { version: "1.1.6", state: "READY_FOR_SALE" }, ready: { version: "1.1.6", build: 218 } },
    { platform: "TV_OS", latest: { version: "1.1.6", state: "IN_REVIEW" }, ready: null }], ready: null, waiting: "tvos" }, { version: "1.1.6", build: 218 });
  eq([v.enabled, v.quiet_now, v.waiting, v.apple.ios?.state, v.apple.tvos?.state, v.apple.tvos?.ready_build, v.android.latest?.build], [true, false, "tvos", "READY_FOR_SALE", "IN_REVIEW", null, 218]);
  eq(buildView(DAY, st(null, null), null, null).waiting, "apple_onbekend");
});
Deno.test("cleanSet: alleen een boolean", () => {
  eq(cleanSet({ enabled: false }), { ok: true, enabled: false }); eq(cleanSet({ enabled: "false" }), { ok: false, error: "bad_enabled" }); eq(cleanSet(null), { ok: false, error: "bad_enabled" });
});
Deno.test("mergeChannels: nooit omlaag, rest blijft, bèta houdt zijn label", () => {
  const raw = { apple: { live: { version: "1.1.5", build: 210, date: "2026-12-01" }, beta: { version: "1.1.6", build: 212, label: "TestFlight" } }, android: { live: null, beta: { version: "1.1.5", build: 210, label: "Beta" } }, updatedAt: "2026-12-01T00:00:00.000Z" };
  const r = mergeChannels(raw, { version: "1.1.6", build: 218 }, { version: "1.1.6", build: 218 }, DAY);
  eq(r.changed, true);
  eq((r.value.apple as Record<string, unknown>).live, { version: "1.1.6", build: 218, date: "2026-12-02" });
  eq((r.value.apple as Record<string, unknown>).beta, { version: "1.1.6", build: 212, label: "TestFlight" }, "bèta onaangeroerd");
  eq((r.value.android as Record<string, unknown>).beta, { version: "1.1.6", build: 218, date: "2026-12-02", label: "Beta" });
  eq(mergeChannels(r.value, { version: "1.1.5", build: 210 }, { version: "1.1.6", build: 218 }, DAY).changed, false, "geen verlaging, geen gelijke");
  eq(mergeChannels(null, null, null, DAY).changed, false);
});
