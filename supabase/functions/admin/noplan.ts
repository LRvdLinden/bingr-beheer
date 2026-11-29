// Accounts zonder plan in het beheer (docs/ACCOUNT.md in iptv-ios-appletv, build 200; tabel no_plan_notices).
// Mail 1 na 24 uur, mail 2 na 40 uur, verwijdering na 48 uur (verwijderen staat standaard UIT = dry-run).
// Pure logica (getest in noplan_test.ts): het antwoord van de database terugbrengen tot totalen en recente gebeurtenissen,
// en de invoer van de schakelaar controleren. Nooit e-mailadressen, namen of account-id's: alleen aantallen, stage en tijd.

type J = Record<string, unknown>;
const obj = (v: unknown): J => (v && typeof v === "object" && !Array.isArray(v) ? v as J : {});
const nat = (v: unknown): number => (typeof v === "number" && Number.isFinite(v) && v >= 0 ? Math.floor(v) : 0);

/** Namen van de RPC's van de server (afgesproken contract; als de server-agent ze anders noemt, alleen hier aanpassen). */
export const NOPLAN_CALLS = {
  rpc: { overview: "bingr_admin_no_plan_overview", setDeletion: "bingr_admin_no_plan_set_deletion" },
} as const;

/** Stages in de tabel no_plan_notices (user_id, stage, sent_at); "deleted" = account na 48 uur verwijderd. */
export const STAGES = ["mail1", "mail2", "deleted"] as const;
export type Stage = typeof STAGES[number];
export const COUNT_KEYS = ["waiting_mail1", "mail1_sent", "mail2_sent", "deletable", "deleted"] as const;
export type Counts = Record<typeof COUNT_KEYS[number], number>;
export const DEFAULT_HOURS = { mail1: 24, mail2: 40, delete: 48 } as const;
export const RECENT_MAX = 50;

const stageOf = (v: unknown): Stage | null => {
  const s = typeof v === "string" ? v.toLowerCase() : "";
  if (s === "mail1" || s === "mail_1" || s === "1") return "mail1";
  if (s === "mail2" || s === "mail_2" || s === "2") return "mail2";
  if (s === "deleted" || s === "delete" || s === "removed") return "deleted";
  return null;
};
const iso = (v: unknown): string | null => (typeof v === "string" && v.length <= 40 && Number.isFinite(Date.parse(v)) ? v : null);

export type NoPlanView = {
  deletion_enabled: boolean; dry_run: boolean; counts: Counts; hours: { mail1: number; mail2: number; delete: number };
  recent: { stage: Stage; at: string }[];
};

/** Wat de database teruggeeft, netjes: ontbrekende tellers = 0, onbekende stages en tijden vallen weg, geen andere velden. */
export function overviewView(raw: unknown): NoPlanView {
  const o = obj(raw), c = obj(o.counts), h = obj(o.hours);
  const counts = {} as Counts;
  for (const k of COUNT_KEYS) counts[k] = nat(c[k]);
  const hrs = (v: unknown, d: number) => (typeof v === "number" && Number.isFinite(v) && v > 0 && v <= 720 ? v : d);
  const recent: NoPlanView["recent"] = [];
  for (const r of Array.isArray(o.recent) ? o.recent : []) {
    const e = obj(r), stage = stageOf(e.stage), at = iso(e.at ?? e.sent_at);
    if (stage && at) recent.push({ stage, at });
  }
  recent.sort((a, b) => Date.parse(b.at) - Date.parse(a.at));
  const enabled = o.deletion_enabled === true;
  return {
    deletion_enabled: enabled, dry_run: !enabled, counts,
    hours: { mail1: hrs(h.mail1, DEFAULT_HOURS.mail1), mail2: hrs(h.mail2, DEFAULT_HOURS.mail2), delete: hrs(h.delete, DEFAULT_HOURS.delete) },
    recent: recent.slice(0, RECENT_MAX),
  };
}

/** Invoer van no_plan_set_deletion: alleen een boolean `enabled`. */
export function cleanSetDeletion(body: unknown): { ok: true; enabled: boolean } | { ok: false; error: string } {
  const b = obj(body);
  if (typeof b.enabled !== "boolean") return { ok: false, error: "bad_enabled" };
  return { ok: true, enabled: b.enabled };
}

/** Aanzetten is onomkeerbaar voor de accounts die daarna worden verwijderd: dat vraagt een bevestiging (409). Uitzetten niet. */
export function confirmNeeded(cur: boolean, next: boolean): string[] {
  return !cur && next ? ["enable_deletion"] : [];
}
