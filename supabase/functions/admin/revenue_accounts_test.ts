// deno test supabase/functions/admin/revenue_accounts_test.ts
// Alleen verzonnen gegevens; geen adressen of echte account-id's.
import { accountPurchases, eurCents, MAX_ROWS, type SubRow } from "./revenue_accounts.ts";

const ok = (c: unknown, m: string) => { if (!c) throw new Error(m); };
const eq = (a: unknown, b: unknown, m: string) => { if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${m}: ${JSON.stringify(a)} != ${JSON.stringify(b)}`); };
const FROM = Date.parse("2026-12-01T00:00:00Z"), TO = Date.parse("2026-12-03T00:00:00Z");
const sub = (o: Partial<SubRow>): SubRow => ({ user_id: "u1", provider: "stripe", plan: "month", status: "active", started_at: "2026-12-01T10:00:00Z", created_at: "2026-12-01T09:59:00Z",
  trial_until: null, will_renew: true, mode: "live", ...o });
const base = { pays: [], lifetime: [], from: FROM, to: TO, mode: "live" as const };

Deno.test("abonnementen in de periode, nieuwste eerst", () => {
  const r = accountPurchases({ ...base, subs: [sub({ user_id: "a" }), sub({ user_id: "b", started_at: "2026-12-02T08:00:00Z", provider: "apple", plan: "year" })] });
  eq(r.total, 2, "twee");
  eq(r.items.map((x) => x.user_id), ["b", "a"], "nieuwste eerst");
  eq(r.items[0].provider, "apple", "aanbieder");
});
Deno.test("buiten de periode, onvolledig en onbekend plan tellen niet; grens: van = erin, tot = eruit", () => {
  const r = accountPurchases({ ...base, subs: [
    sub({ started_at: "2026-11-30T23:59:59Z" }), sub({ started_at: "2026-12-03T00:00:00Z" }), sub({ status: "incomplete" }), sub({ plan: "lifetime" }),
    sub({ started_at: "2026-12-01T00:00:00Z" }),
  ] });
  eq(r.total, 1, "alleen de aankoop op de ondergrens");
});
Deno.test("zonder started_at telt created_at", () => {
  eq(accountPurchases({ ...base, subs: [sub({ started_at: null, created_at: "2026-12-02T01:00:00Z" })] }).total, 1, "created_at");
});
Deno.test("modus: live, test (Apple-sandbox) en alles", () => {
  const subs = [sub({ user_id: "l" }), sub({ user_id: "t", mode: "test" }), sub({ user_id: "n", mode: null })];
  eq(accountPurchases({ ...base, subs }).items.map((x) => x.user_id).sort(), ["l", "n"], "live (zonder modus = live)");
  eq(accountPurchases({ ...base, subs, mode: "test" }).items.map((x) => x.user_id), ["t"], "test");
  eq(accountPurchases({ ...base, subs, mode: "all" }).total, 3, "alles");
  eq(accountPurchases({ ...base, subs, mode: "all" }).items.find((x) => x.user_id === "t")?.mode, "test", "modus zichtbaar");
});
Deno.test("proef en bedrag: bedrag alleen van een Stripe-betaling in de periode", () => {
  const pays = [{ user_id: "u1", amount: 499, currency: "eur", paid_at: "2026-12-01T10:01:00Z", mode: "live", billing_reason: "subscription_create" },
    { user_id: "u1", amount: 999, currency: "eur", paid_at: "2026-11-01T10:01:00Z", mode: "live", billing_reason: "subscription_cycle" }];
  const r = accountPurchases({ ...base, pays, subs: [sub({}), sub({ user_id: "u2", status: "trialing", trial_until: "2026-12-04T00:00:00Z" }), sub({ user_id: "u3", provider: "apple" })] });
  const by = (u: string) => r.items.find((x) => x.user_id === u)!;
  eq([by("u1").amount, by("u1").currency], [499, "eur"], "bedrag van de betaling in de periode");
  eq([by("u2").trial, by("u2").amount], [true, null], "proef zonder betaling");
  eq(by("u3").amount, null, "Apple: geen bedrag");
});
Deno.test("Lifetime via Stripe: alleen betaald in de periode", () => {
  const lifetime = [
    { user_id: "x", amount: 499, currency: "eur", paid_at: "2026-12-02T12:00:00Z", status: "paid" },
    { user_id: "y", amount: 499, currency: "eur", paid_at: "2026-12-02T12:00:00Z", status: "refunded" },
    { user_id: "z", amount: 499, currency: "eur", paid_at: "2026-11-02T12:00:00Z", status: "paid" },
    { user_id: "w", amount: 499, currency: "eur", paid_at: null, status: "paid" },
  ];
  const r = accountPurchases({ ...base, subs: [], lifetime });
  eq(r.items.map((x) => [x.user_id, x.kind, x.amount]), [["x", "lifetime", 499]], "één Lifetime");
});
Deno.test("Lifetime via Apple: sandbox is test, Production is live, Stripe blijft Stripe", () => {
  const row = (o: Record<string, unknown>) => ({ user_id: "a", amount: 4499, currency: "eur", paid_at: "2026-12-02T06:31:00Z", status: "paid", ...o });
  const lifetime = [row({ user_id: "sand", provider: "apple", environment: "test" }), row({ user_id: "prod", provider: "apple", environment: "live" }),
    row({ user_id: "web", provider: "stripe", environment: "live" }), row({ user_id: "old" })];
  const pv = (mode: "live" | "test" | "all") => accountPurchases({ ...base, subs: [], lifetime, mode }).items.map((x) => [x.user_id, x.provider, x.mode]).sort();
  eq(pv("live"), [["old", "stripe", "live"], ["prod", "apple", "live"], ["web", "stripe", "live"]], "live: geen sandbox");
  eq(pv("test"), [["sand", "apple", "test"]], "test: alleen sandbox");
  eq(pv("all").length, 4, "alles");
});
Deno.test("eurCents: euro blijft, andere valuta met vaste koers, zonder koers null", () => {
  eq(eurCents(4499, "eur"), 4499, "euro blijft"); eq(eurCents(4499, null), 4499, "geen valuta = euro");
  eq(eurCents(19990, "sar", { SAR: 0.25 }), 4998, "SAR met koers");
  eq(eurCents(4499, "cad", { SAR: 0.25 }), null, "geen koers voor CAD");
  eq(eurCents(null, "eur"), null, "geen bedrag");
  const r = accountPurchases({ ...base, subs: [], mode: "all", fx: { SAR: 0.25 },
    lifetime: [{ user_id: "a", amount: 19990, currency: "sar", paid_at: "2026-12-02T06:31:00Z", status: "paid", provider: "apple", environment: "test" }] });
  eq([r.items[0].amount, r.items[0].currency, r.items[0].amount_eur], [19990, "sar", 4998], "origineel blijft, euro erbij");
});
Deno.test("verwijderd account blijft zichtbaar zonder koppeling; lijst is begrensd", () => {
  eq(accountPurchases({ ...base, subs: [sub({ user_id: null })] }).items[0].user_id, null, "geen account");
  const many = Array.from({ length: MAX_ROWS + 5 }, (_, n) => sub({ user_id: `u${n}`, started_at: new Date(FROM + n * 1000).toISOString() }));
  const r = accountPurchases({ ...base, subs: many });
  ok(r.items.length === MAX_ROWS && r.total === MAX_ROWS + 5, "begrensd, totaal klopt");
});
