// Omzet: welke accounts kochten in de gekozen periode (tab Omzet, "Aankopen in deze periode"). Pure hulpjes zonder netwerk of
// database, getest in revenue_accounts_test.ts. Per aankoop: moment, aanbieder, soort (abonnement of Lifetime), status, modus
// en het account (id + gemaskeerd e-mailadres, net als in de lijst Gebruikers). Nooit het volledige e-mailadres, de naam, het
// Stripe-id of een Apple-id.
export type RevAccMode = "live" | "test" | "all";
export type SubRow = {
  user_id: string | null; provider: string; plan: string; status: string; started_at: string | null; created_at: string;
  trial_until: string | null; will_renew: boolean | null; mode: string | null;
};
export type PayRow = { user_id: string | null; amount: number; currency: string; paid_at: string; mode: string | null; billing_reason: string | null };
export type LifetimeRow = {
  user_id: string | null; amount: number; currency: string; paid_at: string | null; status: string;
  provider?: string | null; environment?: string | null;
};
export type AccPurchase = {
  at: string; provider: "stripe" | "apple"; kind: "month" | "half" | "year" | "lifetime"; status: string; mode: "live" | "test";
  trial: boolean; renews: boolean | null; amount: number | null; currency: string | null; user_id: string | null;
  /** het bedrag in eurocent (omgerekend met de vaste koers); null = geen koers voor die valuta */
  amount_eur?: number | null;
};
export const MAX_ROWS = 200;

/**
 * Bedrag in eurocent. Euro blijft zoals het is; een andere valuta (Apple rekent in de valuta van de koper) gaat met de vaste
 * koers uit app_settings.fx_rates (EUR per 1 eenheid, zoals bij Omzet Apple). Zonder koers: null (de aanroeper toont dan het
 * bedrag in de eigen valuta, nooit als euro).
 */
export function eurCents(amount: number | null | undefined, currency: string | null | undefined, fx: Record<string, number> = {}): number | null {
  if (amount === null || amount === undefined || !Number.isFinite(Number(amount))) return null;
  const cur = String(currency ?? "eur").toUpperCase();
  if (cur === "EUR") return Math.round(Number(amount));
  const rate = fx[cur];
  return typeof rate === "number" && Number.isFinite(rate) && rate > 0 ? Math.round(Number(amount) * rate) : null;
}
const PLANS = ["month", "half", "year"];
const when = (s: SubRow) => s.started_at || s.created_at;
const inRange = (iso: string | null | undefined, from: number, to: number) => {
  const t = Date.parse(String(iso ?? ""));
  return Number.isFinite(t) && t >= from && t < to;
};
const wantMode = (m: string | null, mode: RevAccMode) => mode === "all" || (m === "test" ? "test" : "live") === mode;

/** Betalingen (premium_payments) per account met het eerste bedrag in de periode; null als er geen betaling bekend is. */
function firstPayment(user: string | null, pays: PayRow[], from: number, to: number) {
  if (!user) return null;
  return pays.filter((p) => p.user_id === user && inRange(p.paid_at, from, to)).sort((a, b) => Date.parse(a.paid_at) - Date.parse(b.paid_at))[0] ?? null;
}

/**
 * Aankopen in [from, to): abonnementen die begonnen (started_at, anders created_at), betaalde Lifetime-aankopen (Stripe of Apple; een Apple-aankoop
 * met omgeving test is een sandbox-aankoop = geen echte betaling), in de gekozen modus; nieuwste eerst, hoogstens MAX_ROWS. incomplete = nooit afgerond (geen aankoop).
 */
export function accountPurchases(i: { subs: SubRow[]; pays: PayRow[]; lifetime: LifetimeRow[]; from: number; to: number; mode: RevAccMode; fx?: Record<string, number> }): { total: number; items: AccPurchase[] } {
  const out: AccPurchase[] = [];
  for (const s of i.subs) {
    if (!PLANS.includes(s.plan) || s.status === "incomplete") continue;
    if (s.provider !== "stripe" && s.provider !== "apple") continue;
    if (!inRange(when(s), i.from, i.to) || !wantMode(s.mode, i.mode)) continue;
    const p = s.provider === "stripe" ? firstPayment(s.user_id, i.pays, i.from, i.to) : null;
    out.push({
      at: new Date(Date.parse(when(s))).toISOString(), provider: s.provider, kind: s.plan as AccPurchase["kind"], status: s.status,
      mode: s.mode === "test" ? "test" : "live", trial: !!s.trial_until && s.status === "trialing", renews: s.will_renew,
      amount: p ? p.amount : null, currency: p ? p.currency : null, user_id: s.user_id,
      amount_eur: p ? eurCents(p.amount, p.currency, i.fx) : null,
    });
  }
  for (const l of i.lifetime) {
    if (l.status !== "paid" || !inRange(l.paid_at, i.from, i.to)) continue;
    // Apple-aankopen staan ook in billing_purchases (provider apple); environment test = sandbox (TestFlight, App Review)
    const mode = l.environment === "test" ? "test" : "live";
    if (!wantMode(mode, i.mode)) continue;
    out.push({
      at: new Date(Date.parse(String(l.paid_at))).toISOString(), provider: l.provider === "apple" ? "apple" : "stripe", kind: "lifetime",
      status: "paid", mode, trial: false, renews: null, amount: l.amount, currency: l.currency, user_id: l.user_id,
      amount_eur: eurCents(l.amount, l.currency, i.fx),
    });
  }
  out.sort((a, b) => Date.parse(b.at) - Date.parse(a.at));
  return { total: out.length, items: out.slice(0, MAX_ROWS) };
}
