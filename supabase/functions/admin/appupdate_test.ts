// deno test supabase/functions/admin/appupdate_test.ts
// Verplichte update (build 201): weergave, invoer, bevestiging en het sjabloon Oude builds. Alleen verzonnen gegevens.
import { cleanOldPush, cleanSet, confirmNeeded, DEFAULT_URLS, latestBuilds, oldBuildsTemplate, overviewView } from "./appupdate.ts";
import { cleanPushInput, cleanTarget, summarizeTarget } from "./push.ts";

const eq = (a: unknown, b: unknown, m: string) => { if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${m}: ${JSON.stringify(a)} != ${JSON.stringify(b)}`); };

Deno.test("overviewView: standaard uit, alles 0 en de standaardlinks", () => {
  const v = overviewView(null);
  eq(v.apple, { enabled: false, min_build: 0, url: null }, "apple");
  eq(v.android, { enabled: false, min_build: 0, url: null }, "android");
  eq(v.defaults, DEFAULT_URLS, "links");
  eq(v.latest, { apple: null, android: null }, "latest");
});
Deno.test("overviewView: kapotte waarden vallen terug, alleen echt true is aan", () => {
  const v = overviewView({ apple: { enabled: "true", min_build: -3, url: "http://x" }, android: { enabled: true, min_build: 205, url: "https://example.invalid/a" } });
  eq(v.apple, { enabled: false, min_build: 0, url: null }, "apple");
  eq(v.android, { enabled: true, min_build: 205, url: "https://example.invalid/a" }, "android");
});
Deno.test("latestBuilds: apple alleen live, android live of bèta (de hoogste)", () => {
  eq(latestBuilds({ apple: { live: { version: "1.1.3", build: 200 }, beta: { build: 201 } }, android: { live: { build: 199 }, beta: { build: 201 } } }), { apple: 200, android: 201 }, "beide");
  eq(latestBuilds({ apple: { live: null, beta: { build: 201 } }, android: {} }), { apple: null, android: null }, "geen live");
  eq(latestBuilds("rommel"), { apple: null, android: null }, "rommel");
});
Deno.test("cleanSet: groep, boolean, minimum 0..100000, https of leeg", () => {
  eq(cleanSet({ group: "android", enabled: true, min_build: 205 }), { ok: true, group: "android", enabled: true, min_build: 205, url: null }, "ok");
  eq(cleanSet({ group: "apple", enabled: false, min_build: "0", url: "  " }), { ok: true, group: "apple", enabled: false, min_build: 0, url: null }, "uit, string");
  eq(cleanSet({ group: "apple", enabled: true, min_build: 5, url: "https://example.invalid/x" }).ok, true, "https");
  for (const [b, e] of [
    [{ group: "web", enabled: true, min_build: 5 }, "bad_group"], [{ enabled: true, min_build: 5 }, "bad_group"],
    [{ group: "apple", enabled: "true", min_build: 5 }, "bad_enabled"], [{ group: "apple", min_build: 5 }, "bad_enabled"],
    [{ group: "apple", enabled: false, min_build: -1 }, "bad_min_build"], [{ group: "apple", enabled: false, min_build: 100001 }, "bad_min_build"],
    [{ group: "apple", enabled: false, min_build: 1.5 }, "bad_min_build"], [{ group: "apple", enabled: false, min_build: "x" }, "bad_min_build"],
    [{ group: "apple", enabled: true, min_build: 0 }, "min_build_required"],
    [{ group: "apple", enabled: true, min_build: 3, url: "http://example.invalid" }, "bad_url"],
    [{ group: "apple", enabled: true, min_build: 3, url: "javascript:alert(1)" }, "bad_url"], [{ group: "apple", enabled: true, min_build: 3, url: 5 }, "bad_url"],
  ] as [unknown, string][]) eq((cleanSet(b) as { error?: string }).error, e, JSON.stringify(b));
});
Deno.test("confirmNeeded: alleen uit -> aan", () => {
  eq(confirmNeeded(false, true), ["enable_update"], "aanzetten");
  eq([confirmNeeded(true, true), confirmNeeded(true, false), confirmNeeded(false, false)], [[], [], []], "rest");
});
Deno.test("cleanOldPush: groep en below_build 1..100000", () => {
  eq(cleanOldPush({ group: "apple", below_build: 201 }), { ok: true, group: "apple", below_build: 201, count_only: false }, "ok");
  eq(cleanOldPush({ group: "android", below_build: "150", count_only: true }), { ok: true, group: "android", below_build: 150, count_only: true }, "count");
  eq((cleanOldPush({ group: "web", below_build: 5 }) as { error?: string }).error, "bad_group", "groep");
  for (const b of [0, -1, 100001, 1.5, "x", null]) eq((cleanOldPush({ group: "apple", below_build: b }) as { error?: string }).error, "bad_min_build", String(b));
});
Deno.test("sjabloon Oude builds: geldige pushinvoer, alleen platforms met push, link standaard of ingesteld", () => {
  const a = cleanPushInput(oldBuildsTemplate("apple", 201, null));
  if (!a.ok) throw new Error("apple ongeldig");
  eq(a.value.url, DEFAULT_URLS.apple, "apple-link");
  eq(a.value.target, { platforms: ["ios", "ipados", "macos"], below_build: 201 }, "apple-doel (geen tvos)");
  const g = cleanPushInput(oldBuildsTemplate("android", 150, "https://example.invalid/apk"));
  if (!g.ok) throw new Error("android ongeldig");
  eq([g.value.url, g.value.target], ["https://example.invalid/apk", { platforms: ["android"], below_build: 150 }], "android");
  eq([!!a.value.title_en, !!a.value.body_en], [true, true], "ook Engels");
});
Deno.test("doelgroep met below_build: alleen bij platforms, anders afgekeurd", () => {
  eq(cleanTarget({ platforms: ["android"], below_build: 150 }), { ok: true, value: { platforms: ["android"], below_build: 150 } }, "ok");
  eq(cleanTarget({ platforms: ["android"] }), { ok: true, value: { platforms: ["android"] } }, "zonder");
  for (const t of [{ platforms: ["android"], below_build: 0 }, { platforms: ["android"], below_build: "5" }, { platforms: ["android"], below_build: 1.5 },
    { all: true, below_build: 5 }, { below_build: 5 }]) eq((cleanTarget(t) as { ok: boolean }).ok, false, JSON.stringify(t));
  eq(summarizeTarget({ platforms: ["ios"], below_build: 7 }), { type: "platforms", platforms: ["ios"], below_build: 7 }, "samenvatting");
  eq(summarizeTarget({ platforms: ["ios"] }), { type: "platforms", platforms: ["ios"] }, "samenvatting zonder");
});
