// deno test supabase/functions/admin/noplan_test.ts
// Accounts zonder plan (build 200): overzicht en schakelaar voor verwijderen. Alleen verzonnen gegevens; geen adressen of echte account-id's.
import { cleanSetDeletion, confirmNeeded, overviewView, RECENT_MAX } from "./noplan.ts";

const ok = (c: unknown, m: string) => { if (!c) throw new Error(m); };
const eq = (a: unknown, b: unknown, m: string) => { if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${m}: ${JSON.stringify(a)} != ${JSON.stringify(b)}`); };

Deno.test("overviewView: standaard is uit (dry-run) en alles 0", () => {
  const v = overviewView(null);
  eq([v.deletion_enabled, v.dry_run, v.recent.length], [false, true, 0], "standaard");
  eq(Object.values(v.counts), [0, 0, 0, 0, 0], "tellers");
  eq(v.hours, { mail1: 24, mail2: 40, delete: 48 }, "uren");
});
Deno.test("overviewView: tellers, uren en alleen aan bij echt true", () => {
  const v = overviewView({ deletion_enabled: "true", counts: { waiting_mail1: 3, mail1_sent: 2, mail2_sent: -1, deletable: 1.9, deleted: "x" } });
  eq([v.deletion_enabled, v.dry_run], [false, true], "string telt niet");
  eq(v.counts, { waiting_mail1: 3, mail1_sent: 2, mail2_sent: 0, deletable: 1, deleted: 0 }, "tellers opgeschoond");
  eq(overviewView({ deletion_enabled: true }).dry_run, false, "aan");
  eq(overviewView({ hours: { mail1: 12, mail2: 0, delete: 9999 } }).hours, { mail1: 12, mail2: 40, delete: 48 }, "uren");
});
Deno.test("overviewView: recent gesorteerd, begrensd, zonder persoonsgegevens", () => {
  const v = overviewView({ recent: [
    { stage: "mail1", at: "2026-12-01T10:00:00Z", email: "x@example.invalid", user_id: "u" },
    { stage: "deleted", sent_at: "2026-12-03T10:00:00Z" },
    { stage: "onbekend", at: "2026-12-04T10:00:00Z" },
    { stage: "mail2", at: "morgen" },
    { stage: "mail_2", at: "2026-12-02T10:00:00Z" },
  ] });
  eq(v.recent, [{ stage: "deleted", at: "2026-12-03T10:00:00Z" }, { stage: "mail2", at: "2026-12-02T10:00:00Z" }, { stage: "mail1", at: "2026-12-01T10:00:00Z" }], "volgorde en velden");
  ok(!JSON.stringify(v).includes("example") && !JSON.stringify(v).includes("user_id"), "geen persoonsgegevens");
  const many = overviewView({ recent: Array.from({ length: 80 }, (_, i) => ({ stage: "mail1", at: new Date(Date.UTC(2026, 11, 1, 0, i)).toISOString() })) });
  eq(many.recent.length, RECENT_MAX, "maximum");
});
Deno.test("cleanSetDeletion en confirmNeeded", () => {
  eq(cleanSetDeletion({ enabled: "ja" }), { ok: false, error: "bad_enabled" }, "boolean");
  eq(cleanSetDeletion({}), { ok: false, error: "bad_enabled" }, "ontbreekt");
  eq(cleanSetDeletion({ enabled: true }), { ok: true, enabled: true }, "geldig");
  eq(confirmNeeded(false, true), ["enable_deletion"], "aanzetten vraagt bevestiging");
  eq(confirmNeeded(true, false), [], "uitzetten niet");
  eq(confirmNeeded(true, true), [], "ongewijzigd");
});
