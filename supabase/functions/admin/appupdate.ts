// Verplichte update in het beheer (docs/ACCOUNT.md in iptv-ios-appletv, sectie "Build 201: verplichte update").
// Per platformgroep (apple = ios, ipados, tvos, macos; android = android, androidtv) een schakelaar, een minimum build en een
// optionele https-link; de apps vragen het op via de publieke functie app-update. Pure logica (getest in appupdate_test.ts).
// Geen persoonsgegevens: alleen instellingen en aantallen.

type J = Record<string, unknown>;
const obj = (v: unknown): J => (v && typeof v === "object" && !Array.isArray(v) ? v as J : {});

export const GROUPS = ["apple", "android"] as const;
export type Group = typeof GROUPS[number];
export const MAX_BUILD = 100000;
/** Standaardlinks als er geen eigen url is ingesteld (zelfde als in de functie app-update). */
export const DEFAULT_URLS: Record<Group, string> = {
  apple: "https://apps.apple.com/nl/app/bingr/id6821401598",
  android: "https://bingr.online/apk",
};
/** Namen van de RPC's van de server (afgesproken contract, iptv-ios-appletv supabase/schema.sql). */
export const APPUPDATE_CALLS = { rpc: { get: "bingr_admin_app_update_get", set: "bingr_admin_app_update_set" } } as const;
/** Systeem-push bestaat niet op tvOS en Android TV: de pushmelding "Oude builds" gaat alleen naar deze platforms. */
export const OLD_PUSH_PLATFORMS: Record<Group, string[]> = { apple: ["ios", "ipados", "macos"], android: ["android"] };

export type GroupSetting = { enabled: boolean; min_build: number; url: string | null };
export type AppUpdateView = {
  apple: GroupSetting; android: GroupSetting;
  defaults: Record<Group, string>;
  /** Nieuwste bekende build per groep uit de versies van de downloadknoppen (release_channels); null = onbekend. */
  latest: Record<Group, number | null>;
};

export function httpsUrl(v: unknown): string | null {
  return typeof v === "string" && v.length <= 500 && /^https:\/\/[^\s]+$/.test(v) ? v : null;
}
const groupView = (g: unknown): GroupSetting => {
  const o = obj(g);
  const mb = typeof o.min_build === "number" && Number.isInteger(o.min_build) && o.min_build >= 0 && o.min_build <= MAX_BUILD ? o.min_build : 0;
  return { enabled: o.enabled === true, min_build: mb, url: httpsUrl(o.url) };
};

/**
 * Nieuwste build per groep. Apple: alleen wat live in de App Store staat (de popup stuurt daarheen; TestFlight telt niet).
 * Android: de nieuwste van live en bèta (de popup stuurt naar de APK, die de bèta is).
 */
export function latestBuilds(releases: unknown): Record<Group, number | null> {
  const r = obj(releases);
  const n = (c: unknown) => { const b = obj(c).build; return typeof b === "number" && Number.isInteger(b) && b > 0 ? b : null; };
  const max = (...v: (number | null)[]) => { const a = v.filter((x): x is number => x !== null); return a.length ? Math.max(...a) : null; };
  const ap = obj(r.apple), an = obj(r.android);
  return { apple: max(n(ap.live)), android: max(n(an.live), n(an.beta)) };
}

/** Weergave van het antwoord van bingr_admin_app_update_get, met de standaardlinks en de nieuwste builds. */
export function overviewView(raw: unknown, releases: unknown = null): AppUpdateView {
  const o = obj(raw);
  return { apple: groupView(o.apple), android: groupView(o.android), defaults: { ...DEFAULT_URLS }, latest: latestBuilds(releases) };
}

export type SetError = "bad_group" | "bad_enabled" | "bad_min_build" | "min_build_required" | "bad_url";
/** Invoer van app_update_set: groep, enabled (boolean), min_build (geheel getal 0..100000) en url (https of leeg). */
export function cleanSet(body: unknown): { ok: true; group: Group; enabled: boolean; min_build: number; url: string | null } | { ok: false; error: SetError } {
  const b = obj(body);
  if (!(GROUPS as readonly unknown[]).includes(b.group)) return { ok: false, error: "bad_group" };
  if (typeof b.enabled !== "boolean") return { ok: false, error: "bad_enabled" };
  const raw = typeof b.min_build === "string" && /^\d{1,6}$/.test(b.min_build.trim()) ? Number(b.min_build.trim()) : b.min_build;
  if (typeof raw !== "number" || !Number.isInteger(raw) || raw < 0 || raw > MAX_BUILD) return { ok: false, error: "bad_min_build" };
  if (b.enabled && raw < 1) return { ok: false, error: "min_build_required" };
  let url: string | null = null;
  if (b.url !== undefined && b.url !== null && !(typeof b.url === "string" && b.url.trim() === "")) {
    url = httpsUrl(typeof b.url === "string" ? b.url.trim() : b.url);
    if (!url) return { ok: false, error: "bad_url" };
  }
  return { ok: true, group: b.group as Group, enabled: b.enabled, min_build: raw, url };
}

/** Aanzetten (uit -> aan) vraagt een bevestiging: de apps tonen daarna een blokkerende popup. Uitzetten of aanpassen niet. */
export function confirmNeeded(cur: boolean, next: boolean): string[] {
  return !cur && next ? ["enable_update"] : [];
}

/** Invoer van app_update_old_push: groep, below_build (1..100000) en optioneel count_only. */
export function cleanOldPush(body: unknown): { ok: true; group: Group; below_build: number; count_only: boolean } | { ok: false; error: "bad_group" | "bad_min_build" } {
  const b = obj(body);
  if (!(GROUPS as readonly unknown[]).includes(b.group)) return { ok: false, error: "bad_group" };
  const raw = typeof b.below_build === "string" && /^\d{1,6}$/.test(b.below_build.trim()) ? Number(b.below_build.trim()) : b.below_build;
  if (typeof raw !== "number" || !Number.isInteger(raw) || raw < 1 || raw > MAX_BUILD) return { ok: false, error: "bad_min_build" };
  return { ok: true, group: b.group as Group, below_build: raw, count_only: b.count_only === true };
}

/** Sjabloon "Oude builds": pushmelding (nl + en) voor apparaten met een build ouder dan N, met een link naar de App Store of de APK. */
export function oldBuildsTemplate(group: Group, below_build: number, url: string | null) {
  return {
    title_nl: "Werk Bingr bij",
    body_nl: "Je gebruikt een oude versie van Bingr. Tik om de nieuwste versie te installeren.",
    title_en: "Update Bingr",
    body_en: "You are using an old version of Bingr. Tap to install the latest version.",
    url: url ?? DEFAULT_URLS[group],
    target: { platforms: OLD_PUSH_PLATFORMS[group], below_build },
  };
}
