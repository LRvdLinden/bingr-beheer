// Automatische releasemelding (build 219): de beslislogica. Elke 15 minuten (pg_cron bingr-release-watch, iptv-ios-appletv)
// vraagt de functie admin (actie release_watch) de stand op: Apple uit de App Store Connect API (apple-sales, actie
// release_state: iOS en tvOS) en Android uit Downloads (manifest.json). Pure functies, getest in release_watch_test.ts.
// Staat in app_settings.release_auto. Geen persoonsgegevens, alleen versies, builds en tijden.

type J = Record<string, unknown>;
const obj = (v: unknown): J => (v && typeof v === "object" && !Array.isArray(v) ? v as J : {});

export const GROUPS = ["apple", "android"] as const;
export type Group = typeof GROUPS[number];
/** Stille uren in Nederlandse tijd: van 22:00 tot 08:00 gaat er niets uit (het wacht tot 08:00). */
export const QUIET_FROM = 22, QUIET_TO = 8;

export type Sent = { version: string; build: number; at: string; devices?: number | null; duplicate?: boolean };
export type AutoState = {
  /** Kill-switch; standaard aan. */
  enabled: boolean;
  apple: Sent | null;
  android: Sent | null;
  /** Laatste controle (voor het beheer): wanneer en waarop gewacht wordt. */
  checked_at: string | null;
  waiting: string | null;
};
export const defaultState = (): AutoState => ({ enabled: true, apple: null, android: null, checked_at: null, waiting: null });

const buildOk = (v: unknown): v is number => typeof v === "number" && Number.isInteger(v) && v >= 1 && v <= 9_999_999;
const versionOk = (v: unknown): v is string => typeof v === "string" && /^[0-9][0-9A-Za-z.\-]{0,19}$/.test(v);
const iso = (v: unknown): string | null => { const d = typeof v === "string" ? new Date(v) : null; return d && !isNaN(d.getTime()) ? d.toISOString() : null; };
function sent(v: unknown): Sent | null {
  const o = obj(v);
  if (!buildOk(o.build) || !versionOk(o.version)) return null;
  const at = iso(o.at) ?? new Date(0).toISOString();
  return { version: o.version, build: o.build, at, ...(typeof o.devices === "number" ? { devices: o.devices } : {}), ...(o.duplicate === true ? { duplicate: true } : {}) };
}
/** Opgeslagen waarde van app_settings.release_auto → bruikbare staat (kapotte velden vallen terug; alleen `enabled: false` zet uit). */
export function stateView(raw: unknown): AutoState {
  const o = obj(raw);
  const w = typeof o.waiting === "string" && /^[a-z_]{1,30}$/.test(o.waiting) ? o.waiting : null;
  return { enabled: o.enabled !== false, apple: sent(o.apple), android: sent(o.android), checked_at: iso(o.checked_at), waiting: w };
}

/** Uur (0-23) in Nederlandse tijd. */
export function nlHour(now: Date): number {
  const h = new Intl.DateTimeFormat("en-GB", { timeZone: "Europe/Amsterdam", hour: "2-digit", hour12: false }).format(now);
  return Number(h) % 24;
}
export const isQuiet = (now: Date) => { const h = nlHour(now); return h >= QUIET_FROM || h < QUIET_TO; };

export type AppleSource = { ready: { version: string; build: number } | null; waiting: string | null; ios_build?: number | null; tvos_build?: number | null } | null;
export type AndroidSource = { version: string; build: number } | null;
export type Candidate = { group: Group; version: string; build: number };
export type Decision = {
  /** Wat er nu verstuurd moet worden (leeg bij seed, kill-switch, stille uren of niets nieuws). */
  send: Candidate[];
  /** Nieuwe staat om op te slaan (zonder de verstuurde meldingen: die worden na het versturen vastgelegd). */
  state: AutoState;
  /** Eerste keer per bron: alleen de stand vastgelegd. */
  seeded: Group[];
  /** Waarom er (nog) niets verstuurd wordt, voor het log en het beheer. */
  held: string | null;
};

/**
 * Basisstand bij de eerste run (seed): Apple de laagste van de Ready-builds die al bekend zijn (zo komt een versie waarop nog
 * gewacht wordt later wel langs), Android de nieuwste build in Downloads. Niets bekend = nog niet seeden (volgende run).
 */
export function seedApple(src: AppleSource, ios: number | null, tvos: number | null): Sent | null {
  if (src?.ready) return { version: src.ready.version, build: src.ready.build, at: new Date(0).toISOString() };
  const b = [ios, tvos].filter((x): x is number => typeof x === "number");
  return b.length ? { version: "0", build: Math.min(...b), at: new Date(0).toISOString() } : null;
}

/**
 * De beslissing. Apple meldt alleen als iOS én tvOS Ready zijn voor dezelfde versie met hetzelfde buildnummer (src.ready),
 * en dat nummer hoger is dan het laatst gemelde. Android meldt als de nieuwste APK in Downloads een hoger buildnummer heeft.
 * Eerste keer = seed, niets sturen. Kill-switch uit = niets sturen. Stille uren = wachten (de staat blijft ongewijzigd zodat de
 * volgende run om 08:00 het alsnog doet). Nooit twee keer dezelfde build: `state.<groep>.build` is de laatst gemelde.
 */
export function decide(now: Date, prev: AutoState, apple: AppleSource, android: AndroidSource): Decision {
  const state: AutoState = { ...prev, checked_at: now.toISOString(), waiting: apple === null ? "apple_onbekend" : apple.waiting };
  const seeded: Group[] = [];
  const send: Candidate[] = [];
  if (!prev.apple && apple) {
    const s = seedApple(apple, apple.ios_build ?? null, apple.tvos_build ?? null);
    if (s) { state.apple = s; seeded.push("apple"); }
  }
  if (!prev.android && android) { state.android = { version: android.version, build: android.build, at: new Date(0).toISOString() }; seeded.push("android"); }
  const ready = apple?.ready ?? null;
  if (prev.apple && ready && buildOk(ready.build) && versionOk(ready.version) && ready.build > prev.apple.build) send.push({ group: "apple", version: ready.version, build: ready.build });
  if (prev.android && android && buildOk(android.build) && versionOk(android.version) && android.build > prev.android.build) send.push({ group: "android", version: android.version, build: android.build });
  if (!prev.enabled) return { send: [], state, seeded, held: send.length ? "uitgezet" : null };
  if (send.length && isQuiet(now)) return { send: [], state, seeded, held: "stille_uren" };
  return { send, state, seeded, held: null };
}

/** Na een geslaagde (of dubbele) melding: de build vastleggen zodat hij nooit opnieuw gaat. */
export function recordSent(state: AutoState, c: Candidate, at: Date, devices: number | null, duplicate: boolean): AutoState {
  const s: Sent = { version: c.version, build: c.build, at: at.toISOString(), devices, ...(duplicate ? { duplicate: true } : {}) };
  return { ...state, [c.group]: s };
}

/** Wat het beheer laat zien. */
export type ReleaseAutoView = {
  enabled: boolean; quiet_now: boolean; checked_at: string | null; waiting: string | null;
  apple: { last: Sent | null; ios: PlatformView | null; tvos: PlatformView | null; ready: { version: string; build: number } | null };
  android: { last: Sent | null; latest: { version: string; build: number } | null };
};
export type PlatformView = { version: string | null; state: string | null; ready_version: string | null; ready_build: number | null };

/** Uit het antwoord van apple-sales release_state de twee platformen voor het beheer. */
export function applePlatforms(raw: unknown): { ios: PlatformView | null; tvos: PlatformView | null } {
  const list = Array.isArray(obj(raw).platforms) ? obj(raw).platforms as unknown[] : [];
  const one = (p: string): PlatformView | null => {
    const x = obj(list.find((i) => obj(i).platform === p));
    if (!Object.keys(x).length) return null;
    const l = obj(x.latest), r = obj(x.ready);
    const str = (v: unknown, max: number) => (typeof v === "string" && /^[A-Za-z0-9_.\-]{1,40}$/.test(v) ? v.slice(0, max) : null);
    return { version: str(l.version, 20), state: str(l.state, 40), ready_version: str(r.version, 20), ready_build: buildOk(r.build) ? r.build : null };
  };
  return { ios: one("IOS"), tvos: one("TV_OS") };
}
/** Het antwoord van apple-sales release_state als bron voor decide(); null als Apple niet te bereiken was of niet is ingesteld. */
export function appleSource(raw: unknown): AppleSource {
  const o = obj(raw);
  if (o.configured !== true || typeof o.error === "string") return null;
  const r = obj(o.ready);
  const p = applePlatforms(o);
  const ready = buildOk(r.build) && versionOk(r.version) ? { version: r.version as string, build: r.build as number } : null;
  const w = typeof o.waiting === "string" && /^[a-z_]{1,30}$/.test(o.waiting) ? o.waiting : null;
  return { ready, waiting: ready ? null : w ?? "onbekend", ios_build: p.ios?.ready_build ?? null, tvos_build: p.tvos?.ready_build ?? null };
}

export function buildView(now: Date, st: AutoState, appleRaw: unknown, android: AndroidSource): ReleaseAutoView {
  const p = applePlatforms(appleRaw);
  const src = appleSource(appleRaw);
  return {
    enabled: st.enabled, quiet_now: isQuiet(now), checked_at: st.checked_at, waiting: src ? src.waiting : "apple_onbekend",
    apple: { last: st.apple, ios: p.ios, tvos: p.tvos, ready: src?.ready ?? null },
    android: { last: st.android, latest: android },
  };
}

/** Invoer van release_auto_set: alleen {enabled: boolean}. */
export function cleanSet(body: unknown): { ok: true; enabled: boolean } | { ok: false; error: "bad_enabled" } {
  const b = obj(body);
  return typeof b.enabled === "boolean" ? { ok: true, enabled: b.enabled } : { ok: false, error: "bad_enabled" };
}

/** Versies bij de downloadknoppen (app_settings.release_channels) automatisch bijwerken: nooit omlaag, rest blijft staan. */
export function mergeChannels(raw: unknown, apple: { version: string; build: number } | null, android: { version: string; build: number } | null, now: Date): { value: J; changed: boolean } {
  const today = new Intl.DateTimeFormat("en-CA", { timeZone: "Europe/Amsterdam", year: "numeric", month: "2-digit", day: "2-digit" }).format(now);
  const o = JSON.parse(JSON.stringify(obj(raw))) as J;
  let changed = false;
  const bump = (g: Group, slot: "live" | "beta", c: { version: string; build: number } | null, label?: string) => {
    if (!c) return;
    const grp = obj(o[g]); const cur = obj(grp[slot]);
    if (buildOk(cur.build) && cur.build >= c.build) return;
    grp[slot] = { version: c.version, build: c.build, date: today, ...(slot === "beta" ? { label: typeof cur.label === "string" ? cur.label : label } : {}) };
    o[g] = grp; changed = true;
  };
  bump("apple", "live", apple);
  bump("android", "beta", android, "Beta");
  if (changed) o.updatedAt = now.toISOString();
  return { value: o, changed };
}
