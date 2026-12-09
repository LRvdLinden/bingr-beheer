#!/usr/bin/env python3
"""Rooktest van het web-dashboard (web/) met een gesimuleerde functie `admin`: geen netwerk, geen echte gegevens.

Serveert web/ lokaal, onderschept alle aanroepen naar functions/v1/admin en geeft antwoorden in de vorm van de
actuele contracten (insights.ts: metrics en series worden uit supabase/functions/admin/insights.ts gelezen). Opent de
tab Insights met alle bronnen aangevinkt en faalt bij JS-fouten, console-errors of ontbrekende bronnen/periodes/grafieken.
Daarna de tab Downloads, kaart Versies (releases.ts): laden, "Neem nieuwste build", voorbeeldbadge en opslaan.
Daarna de tab Lifetime-only (lifetime.ts, build 167): laden, opslaan met bevestiging, codes droog en echt, mail droog en
versturen in batches (nep-antwoorden; er gaat niets naar Stripe of naar een mailbox).
Daarna de tab Nieuwsbrief, blok Eigen mailing (mailing.ts): doelgroep met waarschuwing bij een servicebericht, voorbeeld,
testmail, versturen met bevestiging, voortgang en annuleren (alleen nep-antwoorden; er gaat nergens een mail heen).
Daarna de tab Omzet, blok Website en Apple (apple_revenue.ts): website en Apple apart, "Apple bijgewerkt t/m", de reeksen
Website en Apple in de grafiek, Apple-omzet bijwerken in stukken van 31 dagen, commissie en koersen opslaan
(tests/fixtures/revenue_apple.json, verzonnen bedragen; maken met tests/make_revenue_fixture.ts).

Gebruik: python3 tests/dashboard_smoke.py [--channel chrome]   (pip install playwright; lokaal: playwright install chromium)
"""
import functools, http.server, json, os, re, sys, threading
from datetime import datetime, timedelta, timezone
from pathlib import Path

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parent.parent
WEB = ROOT / "web"
INSIGHTS_TS = (ROOT / "supabase/functions/admin/insights.ts").read_text()


def metrics_from_ts():
    """{metric: {label, unit, series: [(key, label, agg)]}} uit METRICS in insights.ts (bron van het contract)."""
    block = INSIGHTS_TS.split("export const METRICS", 1)[1].split("\n};", 1)[0]
    out = {}
    for m in re.finditer(r"\n  (\w+): \{\s*label: \"([^\"]+)\", unit: \"([^\"]+)\",\s*series: \[(.*?)\],?\s*\n?\s*\},", block, re.S):
        series = re.findall(r'\{ key: "(\w+)", label: "([^"]+)", agg: "(\w+)"', m.group(4))
        out[m.group(1)] = {"label": m.group(2), "unit": m.group(3), "series": series}
    return out


METRICS = metrics_from_ts()
PERIODS = re.search(r"export const PERIODS = \[([^\]]+)\]", INSIGHTS_TS).group(1).replace('"', "").replace(" ", "").split(",")


def insights_answer(req):
    """InsightsOut (insights.ts build()) met 7 dagen en nepaantallen; nooit gegevens per persoon."""
    m = METRICS.get(req.get("metric"))
    if not m or req.get("period") not in PERIODS:
        return 400, {"error": "bad_metric" if not m else "bad_period"}
    now = datetime.now(timezone.utc).replace(minute=0, second=0, microsecond=0)
    start = now - timedelta(days=6)
    edges = [start + timedelta(days=i) for i in range(8)]
    iso = lambda t: t.strftime("%Y-%m-%dT%H:%M:%S.000Z")
    series = []
    for i, (key, label, agg) in enumerate(m["series"]):
        vals = [(j * 3 + i * 5) % 11 for j in range(7)]
        prev = [(j * 2 + i) % 9 for j in range(7)]
        series.append({"key": key, "label": label, "agg": agg, "available": True, "values": vals, "prev_values": prev,
                       "summary": {"total": sum(vals), "avg": round(sum(vals) / 7, 1), "min": min(vals), "max": max(vals),
                                   "last": vals[-1], "prev": sum(prev), "change_pct": 12.5}})
    out = {"metric": req["metric"], "label": m["label"], "unit": m["unit"], "period": req["period"], "offset": req.get("offset", 0),
           "step": "day", "tz": "Europe/Amsterdam", "from": iso(edges[0]), "to": iso(edges[-1]), "edges": [iso(t) for t in edges],
           "prev_from": iso(edges[0] - timedelta(days=7)), "prev_to": iso(edges[0]), "now_index": 6, "has_prev": True,
           "has_next": req.get("offset", 0) < 0, "series": series}
    if req.get("events"):
        out["events"] = [{"kind": "maintenance", "name": "Onderhoud", "from": iso(edges[2]), "to": iso(edges[2] + timedelta(hours=2))}]
    return 200, out


MAILING = {"active": None, "sent": []}


def mailing_answer(req):
    """Nep-antwoorden voor de eigen mailing (contract supabase/functions/admin/mailing.ts); alleen aantallen."""
    a = req["action"]
    if a == "mailing_status":
        act = MAILING["active"]
        return 200, {"active": act, "mailings": ([act] if act else []) + MAILING["sent"],
                     "audiences": {"newsletter": {"nl": 1000, "en": 234, "total": 1234}, "service": {"nl": 1100, "en": 300, "total": 1400}},
                     "per_hour": 200, "batch": 50, "sent_last_hour": 0}
    c = req.get("content") or {}
    if a == "mailing_render":
        lang = req.get("lang", "nl")
        subj = (c.get(lang) or {}).get("subject", "")
        return 200, {"subject": subj, "html": f'<!doctype html><html lang="{lang}"><body style="margin:0;background:#000000"><table role="presentation"><tr><td style="color:#ffffff;font-size:30px">BINGR</td></tr><tr><td><h1 style="color:#ffffff">{subj}</h1></td></tr></table></body></html>'}
    if a == "mailing_test":
        return (200, {"ok": True, "sent": 2 if req.get("lang") == "both" else 1}) if req.get("to") else (400, {"error": "bad_email"})
    if a == "mailing_send":
        if not re.fullmatch(r"[0-9a-f-]{36}", req.get("request_id", "")) or req.get("audience") not in ("newsletter", "service"):
            return 400, {"error": "bad_request_id"}
        MAILING["active"] = {"id": 7, "created_at": datetime.now(timezone.utc).isoformat(), "finished_at": None, "audience": req["audience"],
                             "status": "sending", "subject": {"nl": c["nl"]["subject"], "en": c["en"]["subject"]},
                             "recipients": {"nl": 1000, "en": 234, "total": 1234}, "sent": 300, "failed": 2, "skipped": 1, "cancelled": 0, "left": 931}
        return 200, {"ok": True, "id": 7, "duplicate": False, "recipients": {"nl": 1000, "en": 234, "total": 1234}}
    if a == "mailing_cancel":
        act = MAILING["active"]
        if not act:
            return 409, {"error": "not_active"}
        MAILING["sent"].insert(0, {**act, "status": "cancelled", "cancelled": act["left"], "left": 0})
        MAILING["active"] = None
        return 200, {"ok": True, "cancelled": 931}
    return 200, {}


RELEASES = {"apple": {"live": {"version": "1.0.2", "build": 152}, "beta": None}, "android": {"live": None, "beta": None}, "updatedAt": None}
SAVED = []


LT = {"lifetime_only": {"enabled": False, "announce_at": None, "cutover_at": None, "discount_pct": 30, "code_valid_until": None, "trial_days": 0,
                        "new_paid_from": None, "new_paid_from_apple": None},
      "iap": {"apple": False}, "upgrade_link": {"apple_eu": False}}
LT_SETS, LT_GEN, LT_MAIL = [], [], []


def lifetime_answer(req):
    """Nep-antwoorden in de vorm van lifetime.ts (zoals docs/ACCOUNT.md Build 167); alleen aantallen."""
    a = req.get("action")
    if a == "lifetime_settings":
        if "set" not in req:
            return 200, {**LT, "suggested_cutover_at": "2026-12-01T00:00:00+01:00", "suggested_code_valid_until": "2026-12-01T00:00:00+01:00"}
        st = req["set"]
        if st["lifetime_only"]["enabled"] and not LT["lifetime_only"]["enabled"] and not req.get("confirm"):
            return 409, {"error": "confirm_required", "confirm": ["enable"]}
        # build 168: een nieuwe datum "nieuwe accounts eerst kopen" vraagt bevestiging, met de waarschuwing zonder koopknop
        need = [k for k, f in (("new_paid", "new_paid_from"), ("new_paid_apple", "new_paid_from_apple"))
                if st["lifetime_only"].get(f) and st["lifetime_only"].get(f) != LT["lifetime_only"].get(f)]
        if need and not req.get("confirm"):
            warn = ["new_paid_apple_no_iap"] if st["lifetime_only"].get("new_paid_from_apple") and not st["iap"]["apple"] else []
            return 409, {"error": "confirm_required", "confirm": need, "warnings": warn}
        LT_SETS.append(req)
        LT["lifetime_only"].update(st["lifetime_only"]); LT["iap"] = st["iap"]; LT["upgrade_link"] = st["upgrade_link"]
        return 200, {"ok": True, **LT}
    if a == "lifetime_codes_stats":
        return 200, {"created": 120, "ready": 118, "pending_stripe": 2, "mailed": 100, "mail_error": 2, "reminded": 0, "remind_error": 0,
                     "redeemed": 9, "expired": 0, "open": 111, "candidates": 5, "mail_pending": 18, "remind_pending": 0, "unclaimed": 1}
    if a == "lifetime_codes_generate":
        LT_GEN.append(req)
        if req.get("dry_run", True):
            return 200, {"dry_run": True, "candidates": 5, "pending_stripe": 0, "created": 0, "stripe_created": 0, "stripe_errors": 0,
                         "remaining": 0, "done": True, "coupon": "bingr_lifetime_30_20261201", "valid_until": "2026-12-01T00:00:00+01:00",
                         "discount_pct": 30, "mode": "live"}
        if not req.get("confirm"):
            return 409, {"error": "confirm_required", "confirm": ["generate"]}
        n = sum(1 for g in LT_GEN if g.get("dry_run") is False)
        return 200, {"dry_run": False, "candidates": 0, "pending_stripe": 0, "created": 3 if n == 1 else 2, "stripe_created": 3 if n == 1 else 2,
                     "stripe_errors": 0, "remaining": 2 if n == 1 else 0, "done": n > 1, "coupon": None, "valid_until": None, "discount_pct": None, "mode": None}
    if a == "lifetime_mail":
        LT_MAIL.append(req)
        m = req.get("mode")
        base = {"mode": m, "notice_pending": 100, "remind_pending": 0, "remind_window": False, "enabled": True, "smtp": True,
                "sent": 0, "failed": 0, "retry": 0, "errors": {}, "remaining": 0, "done": True}
        if m == "dry_run":
            return 200, base
        if m == "preview":
            return 200, {"subject": "Bingr wordt Lifetime – met 30% korting voor jou", "html": "<html><body><p>BINGR-ABCD-EFGH</p></body></html>"}
        if m == "test":
            return 200, {**base, "sent": 2}
        if not req.get("confirm"):
            return 409, {"error": "confirm_required", "confirm": [m]}
        n = sum(1 for x in LT_MAIL if x.get("mode") == m)
        return 200, {**base, "sent": 50, "remaining": 50 if n == 1 else 0, "done": n > 1}
    return 400, {"error": "unknown_action"}


REVENUE = json.loads((ROOT / "tests/fixtures/revenue_apple.json").read_text())
APPLE_REFRESH, APPLE_SET = [], []


CRASH_RESOLVED = []
CRASH_GROUP = {"signature": "EXC_BAD_ACCESS PlayerView.swift:120", "kind": "crash", "reports": 4, "occurrences": 7, "platforms": ["ios", "tvos"],
               "builds": [170, 171], "devices": 3, "accounts": 2, "first_seen": "2026-11-14T10:00:00Z", "last_seen": "2026-11-15T10:00:00Z",
               "message": "Attempted to dereference <url>", "app_version": "1.0.7 (171)", "status": "regressed", "resolved_build": 171,
               "resolved_at": "2026-11-14T12:00:00Z", "regressed_at": "2026-11-15T10:00:00Z"}


def crashes_answer(req):
    """Nep-antwoorden voor de tab Crashes (contract supabase/functions/admin/crashes.ts); verzonnen rapporten."""
    op = req.get("op", "list")
    if op == "resolve":
        CRASH_RESOLVED.append((req.get("signature"), req.get("resolved_build")))
        return 200, {"ok": True, "status": "resolved" if req.get("resolved_build") else "open"}
    if op == "detail":
        return 200, {"group": {k: CRASH_GROUP[k] for k in ("signature", "kind", "first_seen", "last_seen", "status", "resolved_build", "resolved_at", "regressed_at")},
                     "reports": [{"id": 1, "created_at": "2026-11-15T10:00:00Z", "occurred_at": "2026-11-15T09:59:00Z", "platform": "ios", "kind": "crash",
                                  "app_version": "1.0.7 (171)", "build": 171, "os_version": "iOS 18.1", "device_model": "iPhone15,3",
                                  "message": "Attempted to dereference <url>", "stack": "0 Bingr PlayerView.body + 120\n1 SwiftUI", "count": 2, "signed_in": True}]}
    groups = [CRASH_GROUP] if req.get("status") in (None, "all", "regressed") else []
    return 200, {"groups": groups, "platforms": ["ios", "tvos"], "builds": [171, 170], "totals": {"groups": 1, "open": 0, "regressed": 1, "reports_24h": 4}}


MAIL_LOG_CALLS = []


def mail_log_answer(req):
    """Nep-antwoord voor de tab Verzonden (contract supabase/functions/admin/mail_log.ts); verzonnen adressen."""
    MAIL_LOG_CALLS.append(req)
    items = [{"id": 2, "at": "2026-11-27T09:01:00Z", "source": "support", "to": "voorbeeld@example.com", "subject": "Re: je vraag", "ok": True, "error": ""},
             {"id": 1, "at": "2026-11-27T09:00:00Z", "source": "status", "to": "ander@example.com", "subject": "Storing", "ok": False, "error": "smtp_550"}]
    if req.get("status") == "failed":
        items = [i for i in items if not i["ok"]]
    return 200, {"items": items, "totals": {"total_7d": 2, "failed_7d": 1}, "sources": ["status", "support"]}


PAY_CALLS = []


def appstore_answer(req):
    """Nep-antwoord voor de tab App Store (contract supabase/functions/admin/index.ts, actie appstore); verzonnen gegevens."""
    return 200, {"configured": True, "at": "2026-12-02T08:00:00Z",
            "app": {"ok": True, "name": "Bingr", "bundle_id": "nl.example.bingr", "locale": "nl-NL", "status_url_set": True, "status_url_version": "V2"},
            "versions": {"ok": True, "platforms": [
                {"platform": "IOS", "version": "1.1.6", "state": "READY_FOR_SALE", "release_type": "MANUAL", "created": "2026-12-01T10:00:00Z", "review_state": "COMPLETE", "review_submitted": "2026-12-01T11:00:00Z"},
                {"platform": "MAC_OS", "version": "1.1.5", "state": "IN_REVIEW", "release_type": "MANUAL", "created": "2026-11-25T10:00:00Z", "review_state": "IN_REVIEW", "review_submitted": "2026-11-26T10:00:00Z"}]},
            "builds": {"ok": True, "total": 311, "latest": [{"build": "212", "platform": "IOS", "version": "1.1.6", "uploaded": "2026-12-02T01:00:00Z", "state": "VALID", "expired": False}]},
            "testflight": {"ok": True, "testers": 240, "groups": [{"name": "INTERN", "internal": True}], "crashes": {"total": 4, "latest": [{"id": "c1", "created": "2026-12-01T09:00:00Z", "device": "AppleTV14,1", "os": "26.1", "platform": "TV_OS", "comment": None}]},
                           "feedback": {"total": 1, "latest": []}},
            "reviews": {"ok": False, "error": "asc_forbidden"},
            "products": {"ok": True, "subscriptions": [{"product_id": "x.monthly", "name": "Maand", "state": "APPROVED", "period": "ONE_MONTH"}], "purchases": [{"product_id": "x.lifetime", "name": "Lifetime", "type": "NON_CONSUMABLE", "state": "APPROVED"}]},
            "analytics": {"ok": True, "requests": [{"access": "ONGOING", "stopped": False}]}}


def payments_answer(req):
    """Nep-antwoord voor de tab Betalingen (contract supabase/functions/admin/payments_check.ts); verzonnen cijfers, geen personen."""
    PAY_CALLS.append(req)
    days = [{"date": f"2026-11-{20 + i}", "apple_sold": i % 3, "apple_new": i % 2, "apple_lifetime": 0} for i in range(8)]
    return 200, {
        "ok": True, "checked_at": "2026-11-27T19:00:00.000Z", "verdict": "attention",
        "issues": [{"level": "error", "key": "stripe_missing", "nl": "1 betaling in Stripe (7 dagen) staat niet bij ons vastgelegd.", "en": "1 payment in Stripe (7 days) is not recorded on our side."},
                   {"level": "warn", "key": "apple_unlinked", "nl": "2 Apple-abonnementen (7 dagen) nog niet aan een account gekoppeld en zonder claim-mail.", "en": "2 Apple subscriptions."}],
        "days": days,
        "apple": {"last_sales_date": "2026-11-26", "unlinked_7d": 4, "unlinked_no_mail": 2, "notifications_3d": {"premium_trialing_upsert": 1, "bad_transaction_x": 2}},
        "stripe": {"queried": True, "paid_in_stripe_7d": 3, "recorded_7d": 2,
                   "missing": [{"kind": "checkout", "short_id": "abc123", "amount_cents": 499, "paid_at": "2026-11-26T09:00:00Z"}],
                   "pending_over_1h": 0, "incomplete_over_1d": 0, "past_due": 1},
        # build 193: Lifetime via de sandbox en de betaaltrechter (8 dagen x 3 groepen; alleen 2 dagen met meldingen)
        "sandbox": {"lifetime_accounts": 18, "active_7d": 13, "temporary": 1},
        "funnel": {"days": [{"date": f"2026-11-{20 + i}", "group": g, "shown": 12 if (i, g) == (7, "apple") else 3 if (i, g) == (6, "web") else 0,
                             "started": 4 if (i, g) == (7, "apple") else 0, "ok": 1 if (i, g) == (7, "apple") else 0,
                             "failed": 2 if (i, g) == (7, "apple") else 0, "cancelled": 1 if (i, g) == (7, "apple") else 0}
                            for i in range(8) for g in ("apple", "android", "web")],
                   "top_errors": [{"error": "http_413", "n": 2}, {"error": "waiver_required", "n": 1}]},
    }


USERS_CALLS = []


def users_answer(req):
    """Accountlijst (alleen voor het filter Sandbox, build 193): verzonnen accounts met gemaskeerd adres."""
    USERS_CALLS.append(req)
    sandbox = req.get("filter") == "sandbox"
    items = [{"id": "00000000-0000-4000-8000-0000000000b1", "email": "t***@example.invalid", "created_at": "2026-11-21T10:00:00Z", "confirmed": True,
              "device_count": 1, "platforms": ["iPhone"], "app_versions": [], "profile_count": 1, "plan": {"plan": "lifetime", "source": "purchase"},
              "sandbox": True, "sandbox_until": None}] if sandbox else []
    flt = str(req.get("filter") or "")
    if flt.startswith("access:"):
        # build 194: accounts per soort abonnement (verzonnen)
        a = flt[7:]
        items = [{"id": "00000000-0000-4000-8000-0000000000c1", "email": "j***@example.invalid", "created_at": "2026-11-22T10:00:00Z", "confirmed": True,
                  "device_count": 1, "platforms": ["iPhone"], "app_versions": [], "profile_count": 1, "plan": {"plan": "lifetime", "source": "subscription"},
                  "access": "yearly", "access_trial": True, "access_provider": "apple", "access_until": "2027-11-22T10:00:00Z", "access_test": False,
                  "access_extra": None}] if a in ("yearly", "subscription") else []
    elif not sandbox:
        items = [{"id": "00000000-0000-4000-8000-0000000000c2", "email": "o***@example.invalid", "created_at": "2026-11-23T10:00:00Z", "confirmed": True,
                  "device_count": 0, "platforms": [], "app_versions": [], "profile_count": 0, "plan": {"plan": "lifetime", "source": "legacy"},
                  "access": "legacy_lifetime", "access_trial": False, "access_provider": None, "access_until": None, "access_test": False, "access_extra": "monthly"},
                 {"id": "00000000-0000-4000-8000-0000000000c3", "email": "x***@example.invalid", "created_at": "2026-11-24T10:00:00Z", "confirmed": True,
                  "device_count": 0, "platforms": [], "app_versions": [], "profile_count": 0, "plan": {"plan": "free"}}]
    return 200, {"total": len(items), "blocked_total": 0, "lifetime_total": 30, "free_total": 100, "sandbox_total": 18,
                 "access_totals": {"no_plan": 5, "free": 100, "legacy_lifetime": 20, "lifetime": 8, "gifted_lifetime": 2, "monthly": 3, "half_year": 1, "yearly": 4},
                 "page": 0, "page_size": 25, "items": items}


NOPLAN = {"on": False, "sets": []}


def noplan_answer(req):
    """no_plan_overview / no_plan_set_deletion (noplan.ts): verzonnen aantallen, geen adressen of id's."""
    if req.get("action") == "no_plan_set_deletion":
        if req.get("enabled") is True and req.get("confirm") is not True:
            return 409, {"error": "confirm_required", "confirm": ["enable_deletion"]}
        NOPLAN["sets"].append(req.get("enabled"))
        NOPLAN["on"] = req.get("enabled") is True
    return 200, {"ok": True, "deletion_enabled": NOPLAN["on"], "dry_run": not NOPLAN["on"],
                 "counts": {"waiting_mail1": 5, "mail1_sent": 4, "mail2_sent": 3, "deletable": 2, "deleted": 1 if NOPLAN["on"] else 0},
                 "hours": {"mail1": 24, "mail2": 40, "delete": 48},
                 "recent": [{"stage": "mail2", "at": "2026-12-02T10:00:00Z"}, {"stage": "mail1", "at": "2026-12-01T10:00:00Z"}]}


APPUPDATE = {"apple": {"enabled": False, "min_build": 0, "url": None}, "android": {"enabled": False, "min_build": 0, "url": None}, "sets": [], "pushes": []}


def appupdate_answer(req):
    """app_update / app_update_set / app_update_old_push (appupdate.ts): verzonnen instellingen en aantallen."""
    a = req.get("action")
    view = lambda: {"ok": True, "apple": APPUPDATE["apple"], "android": APPUPDATE["android"],
                    "defaults": {"apple": "https://apps.apple.com/nl/app/bingr/id6821401598", "android": "https://bingr.online/apk"},
                    "latest": {"apple": 200, "android": 201}}
    if a == "app_update_set":
        g = req.get("group")
        if req.get("enabled") is True and not APPUPDATE[g]["enabled"] and req.get("confirm") is not True:
            return 409, {"error": "confirm_required", "confirm": ["enable_update"]}
        APPUPDATE[g] = {"enabled": req.get("enabled"), "min_build": req.get("min_build"), "url": req.get("url") or None}
        APPUPDATE["sets"].append((g, req.get("enabled"), req.get("min_build")))
    if a == "app_update_old_push":
        if req.get("count_only"):
            return 200, {"devices": 7, "by_platform": {"android": 7}, "template": {"title_nl": "Werk Bingr bij", "body_nl": "Tik om bij te werken.", "url": "https://bingr.online/apk"}}
        if req.get("confirm") is not True:
            return 409, {"error": "confirm_required", "confirm": ["send_push"]}
        APPUPDATE["pushes"].append((req.get("group"), req.get("below_build")))
        return 200, {"message_id": 1, "devices": 7, "queued": 7, "sent": 0, "failed": 0, "invalid": 0, "done": False, "notes": []}
    return 200, view()


BTV = {"items": [
    {"id": "00000000-0000-4000-8000-0000000000a1", "title": "Noorse Kerst Lodge", "description": "Drie uur gezellig.", "video": "https://bingrtv.bingr.online/noorse/film_4K.mp4",
     "cover": "https://bingrtv.bingr.online/noorse/cover.jpg", "videoHd": "https://bingrtv.bingr.online/noorse/film_1080.mp4", "poster": "https://bingrtv.bingr.online/noorse/poster.jpg", "visible": True, "sort": 10,
     "plays": 12, "seconds": 36000, "createdAt": "2026-12-01T10:00:00Z",
     "seriesId": "00000000-0000-4000-8000-0000000000c1", "season": 1, "episode": 2, "showLive": True, "showSeries": False}],
    "series": [{"id": "00000000-0000-4000-8000-0000000000c1", "title": "Kerst in Noorwegen", "description": "Serie.", "cover": "https://bingrtv.bingr.online/noorse/scover.jpg",
                "poster": None, "visible": True, "sort": 10, "episodes": 1, "createdAt": "2026-12-01T09:00:00Z"}],
    "saves": [], "deletes": [], "checks": 0, "ssaves": [], "sdeletes": []}


def bingrtv_answer(req):
    """bingrtv_* (bingrtv.ts): verzonnen items en cijfers; de validatie van de echte functie staat in bingrtv_test.ts."""
    a = req.get("action")
    if a == "bingrtv_list":
        return 200, {"items": BTV["items"], "series": BTV["series"]}
    if a == "bingrtv_series_save":
        BTV["ssaves"].append(req)
        if req.get("id"):
            for x in BTV["series"]:
                if x["id"] == req["id"]:
                    x.update(visible=req["visible"], title=req["title"])
            return 200, {"ok": True, "id": req["id"]}
        BTV["series"].append({"id": "00000000-0000-4000-8000-0000000000c2", "title": req["title"], "description": req.get("description") or "", "cover": req["cover"],
                              "poster": req.get("poster") or None, "visible": req["visible"], "sort": int(req["sort"]), "episodes": 0, "createdAt": "2026-12-08T10:00:00Z"})
        return 200, {"ok": True, "id": "00000000-0000-4000-8000-0000000000c2"}
    if a == "bingrtv_series_delete":
        BTV["sdeletes"].append(req.get("id"))
        BTV["series"] = [x for x in BTV["series"] if x["id"] != req.get("id")]
        for i in BTV["items"]:
            if i.get("seriesId") == req.get("id"):
                i["seriesId"] = None
        return 200, {"ok": True}
    if a == "bingrtv_save":
        if not str(req.get("video", "")).startswith("https://bingrtv.bingr.online/"):
            return 400, {"error": "bad_video", "reason": "bad_host"}
        BTV["saves"].append(req)
        if req.get("id"):
            for i in BTV["items"]:
                if i["id"] == req["id"]:
                    i.update(visible=req["visible"], title=req["title"])
            return 200, {"ok": True, "id": req["id"]}
        BTV["items"].append({"id": "00000000-0000-4000-8000-0000000000b2", "title": req["title"], "description": req.get("description") or "", "video": req["video"], "cover": req["cover"],
                             "videoHd": req.get("videoHd") or None, "poster": req.get("poster") or None, "visible": req["visible"], "sort": int(req["sort"]), "plays": 0, "seconds": 0, "createdAt": "2026-12-08T10:00:00Z",
                             "seriesId": req.get("seriesId"), "season": int(req.get("season") or 1), "episode": int(req["episode"]) if req.get("episode") else 1,
                             "showLive": req.get("showLive", True), "showSeries": req.get("showSeries", True)})
        return 200, {"ok": True, "id": "00000000-0000-4000-8000-0000000000b2"}
    if a == "bingrtv_delete":
        BTV["deletes"].append(req.get("id"))
        BTV["items"] = [i for i in BTV["items"] if i["id"] != req.get("id")]
        return 200, {"ok": True}
    if a == "bingrtv_check":
        BTV["checks"] += 1
        return 200, {"ok": False, "video": {"status": "ok", "bytes": 4294967296, "type": "video/mp4"}, "cover": {"status": "not_found"}}
    if a == "bingrtv_stats":
        return 200, {"totals": {"sessions": 12, "seconds": 36000, "items": 1, "devices": 2},
                     "bySurface": [{"surface": "live", "sessions": 8, "seconds": 30000}, {"surface": "series", "sessions": 4, "seconds": 6000}],
                     "byPlatform": [{"platform": "tvos", "sessions": 10, "seconds": 33000}, {"platform": "ios", "sessions": 2, "seconds": 3000}],
                     "byDevice": [{"device": "Apple TV 4K", "sessions": 10, "seconds": 33000}],
                     "byItem": [{"id": "00000000-0000-4000-8000-0000000000a1", "title": "Noorse Kerst Lodge", "sessions": 12, "seconds": 36000, "live": 8, "series": 4}],
                     "byDay": [{"day": "2026-12-07", "sessions": 5, "seconds": 10000}, {"day": "2026-12-08", "sessions": 7, "seconds": 26000}], "truncated": False}
    return 400, {"error": "unknown_action"}


def answer(req):
    a = req.get("action")
    if str(a).startswith("bingrtv_"):
        return bingrtv_answer(req)
    if str(a).startswith("app_update"):
        return appupdate_answer(req)
    if str(a).startswith("no_plan_"):
        return noplan_answer(req)
    if a == "appstore":
        return appstore_answer(req)
    if a == "payments_check":
        return payments_answer(req)
    if a == "users":
        return users_answer(req)
    if a == "mail_log":
        return mail_log_answer(req)
    if a == "crashes":
        return crashes_answer(req)
    if a == "premium_settings":
        return 200, {"settings": {"enabled": False, "test_users": [], "prices": {"month": 4, "half": 20, "year": 36, "lifetime": 60}}, "phase": {}}
    if a == "premium_mailing":
        return 200, {"nl": {"subject": "Onderwerp", "body": "Tekst"}, "en": {"subject": "Subject", "body": "Text"}}
    if a == "revenue":
        return 200, REVENUE
    if a == "revenue_accounts":
        return 200, {"from": "2026-11-01T00:00:00Z", "to": "2026-12-01T00:00:00Z", "mode": "live", "total": 3, "items": [
            {"at": "2026-11-20T10:00:00Z", "provider": "stripe", "kind": "year", "status": "active", "mode": "live", "trial": False, "renews": True, "amount": 2999, "currency": "eur", "user_id": "00000000-0000-4000-8000-0000000000a1", "email": "t***t@e***.test"},
            {"at": "2026-11-12T10:00:00Z", "provider": "apple", "kind": "month", "status": "trialing", "mode": "live", "trial": True, "renews": True, "amount": None, "currency": None, "user_id": "00000000-0000-4000-8000-0000000000a2", "email": "v***n@e***.test"},
            {"at": "2026-11-02T10:00:00Z", "provider": "stripe", "kind": "lifetime", "status": "paid", "mode": "live", "trial": False, "renews": None, "amount": 499, "currency": "eur", "user_id": None, "email": None}]}
    if a == "apple_sales_refresh":
        APPLE_REFRESH.append((req.get("from"), req.get("to")))
        return 200, {"configured": True, "days": 31, "ok": 20, "empty": 10, "not_ready": 1, "failed": 0, "rows": 40, "through": "2026-11-05", "error": None}
    if a == "revenue_apple_set":
        APPLE_SET.append(req)
        return 200, {"ok": True, "fx_rates": {"USD": 0.95}, "commission": 30}
    if str(a).startswith("lifetime_"):
        return lifetime_answer(req)
    if a == "purchases_unclaimed":
        return 200, {"total": 2, "paid": 1, "items": [
            {"id": 12, "provider": "stripe", "status": "paid", "amount": 499, "currency": "eur", "paid_at": "2026-12-08T10:00:00Z", "created_at": None, "mode": "live", "email_known": True},
            {"id": 13, "provider": "apple", "status": "pending", "amount": 499, "currency": "eur", "paid_at": None, "created_at": "2026-12-08T11:00:00Z", "mode": "test", "email_known": False}]}
    if a == "releases_get":
        return 200, {"releases": RELEASES}
    if a == "releases_set":
        SAVED.append(req.get("releases"))
        return 200, {"ok": True, "releases": RELEASES}
    if a == "builds":
        return 200, {"ready": True, "updated": "2026-10-30T10:00:00Z", "release_push": {}, "platforms": {
            "apple": {"version": "1.0.3", "build": 154, "file": "Bingr-1.0.3-154-Xcode.zip", "size": 1000, "uploaded_at": "2026-10-30T09:00:00Z", "history": []},
            "android": {"version": "1.0.3", "build": 154, "file": "Bingr-1.0.3-154.apk", "size": 1000, "date": "2026-10-29", "history": []}}}
    if a == "insights":
        return insights_answer(req)
    if a == "support_counts":
        return 200, {"new": 0, "open": 0, "pending": 0}
    if str(a).startswith("mailing_"):
        return mailing_answer(req)
    if a == "newsletter_set_sections":
        keys = [k for k in ("top10", "popular", "monthly", "recap") if isinstance(req.get(k), bool)]
        return (200, {"ok": True, "sections": {k: req.get(k, True) for k in ("top10", "popular", "monthly", "recap")}}) if keys else (400, {"error": "bad_sections"})
    if a == "newsletter_status":
        return 200, {"enabled": True, "next": None, "recipients": {"nl": 1000, "en": 234, "total": 1234}, "editions": [], "welcome": None,
                     "monthly": {"enabled": True, "next": {"key": "2026-11", "at": "2026-10-31T17:00:00.000Z"},
                                 "editions": [{"key": "2026-10", "created_at": "2026-09-30T16:00:03Z", "recipients": 1200, "sent": 1190, "failed": 10, "done": True}]},
                     "recap": {"enabled": True, "audience": "lifetime", "next": {"key": "2026-11", "at": "2026-12-01T19:00:00.000Z"},
                               "history": [{"month": "2026-11", "sent": 321, "failed": 2, "skipped": 4, "open": 0}]}}
    if a == "recap_render":
        return 200, {"subject": "Jouw november op Bingr", "html": "<html><body><p>BINGR maandrecap</p></body></html>", "key": "2026-11"}
    if a == "recap_preview":
        return 200, {"ok": True, "own": False}
    if a == "monthly_render":
        return 200, {"subject": "Volgende maand op Bingr: Film en meer in november", "html": "<html><body><p>BINGR maandoverzicht</p></body></html>", "key": "2026-11"}
    if a == "monthly_preview":
        return 200, {"ok": True}
    return 200, {}


def mailing_smoke(b, base, errors, calls):
    """Tab Nieuwsbrief, blok Eigen mailing. Vult errors aan; geeft het aantal geslaagde stappen terug."""
    page = b.new_page(viewport={"width": 1280, "height": 900})
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and errors.append(f"console: {m.text}"))
    dialogs = []
    page.on("dialog", lambda d: (dialogs.append(d.message), d.accept()))
    page.route("**/functions/v1/admin", lambda r: route_to(r, calls))
    page.add_init_script("""
      const exp = new Date(Date.now() + 3600e3).toISOString();
      sessionStorage.setItem('bingrAdmin', JSON.stringify({ token: 'smoke', expires_at: exp }));
      sessionStorage.setItem('bingrAdmin.tab', 'newsletter');
      try { localStorage.removeItem('bingr.beheer.mailing.draft'); } catch (e) {}
    """)
    steps = 0
    def check(cond, msg):
        nonlocal steps
        if cond:
            steps += 1
        else:
            errors.append(f"eigen mailing: {msg}")
    page.goto(base + "#newsletter")
    page.wait_for_selector("#tab-newsletter:not(.hidden)", timeout=10000)
    page.wait_for_function("document.getElementById('mlCntNews').textContent.includes('1.234')", timeout=10000)
    check(page.is_enabled("#mlSend"), "Versturen niet beschikbaar bij nieuwsbrief-abonnees")
    # secties Top 10 / Populair (standaard aan; schakelaar slaat meteen op)
    check(page.is_checked("#nlSecTop10") and page.is_checked("#nlSecPopular"), "secties niet standaard aan")
    page.click("#nlSecTop10 + .track")
    page.wait_for_timeout(400)
    check(calls.count("newsletter_set_sections") == 1 and not page.is_checked("#nlSecTop10") and page.is_enabled("#nlSecTop10")
          and page.is_checked("#nlSecPopular"), "sectie Top 10 niet uitgezet")
    # maandoverzicht: standaard aan, volgende verzending, geschiedenis, voorbeeld, testmail en uitzetten (met bevestiging)
    check(page.is_checked("#moEnabled") and page.is_enabled("#moEnabled"), "maandoverzicht niet aan")
    check("november 2026" in page.inner_text("#moFacts") and "oktober 2026" in page.inner_text("#moEditions")
          and "1.190" in page.inner_text("#moEditions"), "maandoverzicht: volgende verzending of geschiedenis ontbreekt")
    page.click("#moShow")
    page.wait_for_selector("#moView:not(.hidden)", timeout=5000)
    check("november" in page.inner_text("#moSubject")
          and page.evaluate("document.getElementById('moView').shadowRoot.textContent.includes('maandoverzicht')"), "maandoverzicht: voorbeeld niet getoond")
    page.fill("#moTo", "test@example.com")
    page.click("#moSend")
    page.wait_for_timeout(300)
    check(calls.count("monthly_preview") == 1, "maandoverzicht: testmail niet aangevraagd")
    page.click("#moEnabled + .track")
    page.wait_for_timeout(400)
    check(calls.count("newsletter_set_sections") == 2 and any("maandoverzicht uitzetten" in d for d in dialogs), "maandoverzicht niet uitgezet")
    # maandrecap: alleen Lifetime, volgende verzending, geschiedenis, voorbeeld, testmail en uitzetten (met bevestiging)
    check(page.is_checked("#rcEnabled") and "Lifetime" in page.inner_text("#rcFacts") and "december" not in page.inner_text("#rcHistory")
          and "321" in page.inner_text("#rcHistory") and "november 2026" in page.inner_text("#rcHistory"), "maandrecap: stand of geschiedenis ontbreekt")
    page.click("#rcShow")
    page.wait_for_selector("#rcView:not(.hidden)", timeout=5000)
    check(page.evaluate("document.getElementById('rcView').shadowRoot.textContent.includes('maandrecap')"), "maandrecap: voorbeeld niet getoond")
    page.fill("#rcTo", "test@example.com")
    page.click("#rcSend")
    page.wait_for_timeout(300)
    check(calls.count("recap_preview") == 1, "maandrecap: testmail niet aangevraagd")
    n0 = calls.count("newsletter_set_sections")
    page.click("#rcEnabled + .track")
    page.wait_for_timeout(400)
    check(calls.count("newsletter_set_sections") == n0 + 1 and any("maandrecap uitzetten" in d for d in dialogs), "maandrecap niet uitgezet")
    page.click('input[name="mlAudience"][value="service"] + span')
    check(page.is_visible("#mlWarn"), "geen waarschuwing bij een servicebericht")
    check(not page.is_enabled("#mlSend"), "servicebericht zonder vinkje toch te versturen")
    page.check("#mlAck")
    check(page.is_enabled("#mlSend"), "servicebericht met vinkje niet te versturen")
    page.click('input[name="mlAudience"][value="newsletter"] + span')
    check(page.is_hidden("#mlWarn"), "waarschuwing blijft staan bij nieuwsbrief-abonnees")
    page.fill("#mlSubNl", "Nieuw in Bingr"); page.fill("#mlBodyNl", "# Kop\n\nTekst met **vet**.")
    page.fill("#mlSubEn", "New in Bingr"); page.fill("#mlBodyEn", "Text")
    page.click("#mlPrevNl")
    page.wait_for_selector("#mlView:not(.hidden)", timeout=5000)
    check("Nieuw in Bingr" in page.inner_text("#mlSubject"), "voorbeeld zonder onderwerp")
    check(page.evaluate("document.getElementById('mlView').shadowRoot.textContent.includes('BINGR')"), "voorbeeld niet getoond")
    page.fill("#mlTo", "test@example.com")
    page.click('#mlTestLang button[data-lang="both"]')
    page.click("#mlTest")
    page.wait_for_timeout(300)
    check(calls.count("mailing_test") == 1, "testmail niet aangevraagd")
    page.click("#mlSend")
    page.wait_for_selector("#mlActive:not(.hidden)", timeout=5000)
    check(any("1.000 krijgen de Nederlandse versie" in d for d in dialogs), "bevestiging zonder aantallen per taal")
    check("931" in page.inner_text("#mlActive"), "voortgang zonder 'te gaan'")
    check(page.evaluate("document.querySelector('#mlActive .bar span').style.width") == "25%", "voortgangsbalk niet gezet")
    check(not page.is_enabled("#mlSend"), "tweede mailing te versturen terwijl er een loopt")
    page.click("#mlCancel")
    page.wait_for_selector("#mlActive.hidden", state="attached", timeout=5000)
    check("geannuleerd" in page.inner_text("#mlList"), "geannuleerde mailing niet in de lijst")
    page.close()
    return steps


def releases_smoke(b, base, errors, calls):
    """Tab Downloads, kaart Versies. Vult errors aan; geeft het aantal geslaagde stappen terug."""
    page = b.new_page(viewport={"width": 1280, "height": 900})
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and errors.append(f"console: {m.text}"))
    page.route("**/functions/v1/admin", lambda r: route_to(r, calls))
    page.add_init_script("""
      const exp = new Date(Date.now() + 3600e3).toISOString();
      sessionStorage.setItem('bingrAdmin', JSON.stringify({ token: 'smoke', expires_at: exp }));
      sessionStorage.setItem('bingrAdmin.tab', 'downloads');
    """)
    steps = 0
    def check(cond, msg):
        nonlocal steps
        if cond:
            steps += 1
        else:
            errors.append(f"versies: {msg}")
    page.goto(base + "#downloads")
    page.wait_for_selector('#relForm [data-rel="apple.live.version"]', timeout=10000)
    page.wait_for_selector("#dlList .bld-card", timeout=10000)
    check(page.input_value('[data-rel="apple.live.version"]') == "1.0.2", "live-versie Apple niet geladen")
    check("Live 1.0.2 (152)" in page.inner_text('[data-rel-prev="apple"]'), "voorbeeldbadge Apple live ontbreekt")
    page.click('button[data-rel-take="apple"]')
    check(page.input_value('[data-rel="apple.beta.build"]') == "154" and page.input_value('[data-rel="apple.beta.date"]') == "2026-10-30",
          "nieuwste build niet ingevuld als bèta")
    check("TestFlight 1.0.3 (154)" in page.inner_text('[data-rel-prev="apple"]'), "voorbeeldbadge TestFlight ontbreekt")
    page.click('button[data-rel-take="android"]')
    page.click("#relSave")
    page.wait_for_timeout(400)
    got = SAVED[-1] if SAVED else {}
    check(got.get("apple", {}).get("beta", {}).get("build") == "154" and got.get("android", {}).get("beta", {}).get("label") == "Beta"
          and got.get("android", {}).get("live", {}).get("version") == "", f"releases_set met verkeerde inhoud: {got}")
    page.close()
    return steps


def wait_text(page, sel, text, timeout=5.0):
    """Wachten tot de tekst er staat (geen wait_for_function: de CSP van het dashboard staat geen eval toe)."""
    import time
    end = time.time() + timeout
    while time.time() < end:
        if text in page.inner_text(sel):
            return
        page.wait_for_timeout(100)
    raise AssertionError(f"{sel}: {text!r} niet gevonden in {page.inner_text(sel)!r}")


def lifetime_smoke(b, base, errors, calls):
    """Tab Lifetime-only. Vult errors aan; geeft het aantal geslaagde stappen terug."""
    page = b.new_page(viewport={"width": 1280, "height": 900})
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    # 409 confirm_required hoort erbij (eerst zonder bevestiging, dan met)
    page.on("console", lambda m: m.type == "error" and "status of 409" not in m.text and errors.append(f"console: {m.text}"))
    dialogs = []
    page.on("dialog", lambda d: (dialogs.append(d.message), d.accept()))
    page.route("**/functions/v1/admin", lambda r: route_to(r, calls))
    page.add_init_script("""
      const exp = new Date(Date.now() + 3600e3).toISOString();
      sessionStorage.setItem('bingrAdmin', JSON.stringify({ token: 'smoke', expires_at: exp }));
      sessionStorage.setItem('bingrAdmin.tab', 'lifetime');
    """)
    steps = 0
    def check(cond, msg):
        nonlocal steps
        if cond:
            steps += 1
        else:
            errors.append(f"lifetime: {msg}")
    # de test gaat uit van een moment vóór de overgang van 1 december 2026: klok van de pagina vast op 20 november (loopt daarna gewoon door)
    page.clock.install(time=datetime(2026, 11, 20, 12, 0, tzinfo=timezone.utc))
    page.clock.resume()
    page.goto(base + "#lifetime")
    page.wait_for_selector("#tab-lifetime:not(.hidden) #ltStats .kpi", timeout=10000)
    check("Uit" in page.inner_text("#ltState"), "stand niet Uit")
    wait_text(page, "#ltUnclaimed", "2 niet geclaimd")
    check("#12 · Website (Stripe)" in page.inner_text("#ltUnclaimed") and "@" not in page.inner_text("#ltUnclaimed"), "niet geclaimde aankopen")
    check("120" in page.inner_text("#ltStats") and "5 nog te maken" in page.inner_text("#ltStats"), "totalen ontbreken")
    # aanzetten met overgang: eerst 409, dan bevestigen en opnieuw met confirm
    page.click("label:has(#ltEnabled) .track")
    # aanvulling 2: het vaste voorstel (1 december 2026 00:00) staat al ingevuld, ook voor de code
    check(page.input_value("#ltCutover") == "2026-12-01T00:00" and page.input_value("#ltValid") == "2026-12-01T00:00", "voorstel 1 december niet ingevuld")
    page.click("#ltSave")
    page.wait_for_timeout(500)
    got = LT_SETS[-1] if LT_SETS else {}
    check(got.get("confirm") is True and got["set"]["lifetime_only"]["cutover_at"] == "2026-12-01T00:00:00+01:00"
          and got["set"]["lifetime_only"]["code_valid_until"] == "2026-12-01T00:00:00+01:00", f"opslaan zonder bevestiging of verkeerde tijd: {got}")
    check(any("Lifetime-only gaat AAN" in d for d in dialogs), "geen bevestiging bij aanzetten")
    wait_text(page, "#ltState", "Aangekondigd")
    steps += 1
    page.click("#ltGenDry")
    wait_text(page, "#ltGenOut", "5 nieuwe codes")
    steps += 1
    page.click("#ltGen")
    wait_text(page, "#ltGenOut", "Aangemaakt: 5, in Stripe: 5.")
    steps += 1
    page.click("#ltPreview")
    wait_text(page, "#ltSubject", "Bingr wordt Lifetime")
    steps += 1
    page.click("#ltMailDry")
    wait_text(page, "#ltMailOut", "mail 100 te versturen")
    steps += 1
    page.click("#ltMailSend")
    wait_text(page, "#ltMailOut", "Verstuurd: 100.")
    sends = [m for m in LT_MAIL if m.get("mode") == "send"]
    check(len(sends) == 2 and all(m.get("confirm") is True for m in sends), f"versturen niet in batches met bevestiging: {sends}")
    # build 168: nieuwe accounts eerst kopen, web en Android nu; daarna Apple met de waarschuwing (koopknop uit)
    page.click("#ltRefresh")
    page.wait_for_function("document.querySelector('#ltNpWeb') && document.querySelector('#ltNpWeb').value === ''", timeout=5000)
    page.click("#ltNpWebNow")
    check(page.input_value("#ltNpWeb") != "" and page.input_value("#ltNpApple") == "", "knop Nu vult alleen web en Android")
    n0 = len(dialogs)
    page.click("#ltSave")
    page.wait_for_timeout(500)
    got = LT_SETS[-1] if LT_SETS else {}
    lo = got.get("set", {}).get("lifetime_only", {})
    check(got.get("confirm") is True and isinstance(lo.get("new_paid_from"), str) and lo["new_paid_from"].endswith(":00+01:00")
          and lo.get("new_paid_from_apple") is None, f"web en Android niet goed opgeslagen: {lo}")
    check(any("web en Android" in d for d in dialogs[n0:]), "geen bevestiging bij nieuwe accounts web en Android")
    wait_text(page, "#ltState", "Nieuwe accounts eerst kopen: web en Android vanaf")
    page.click("#ltNpAppleNow")
    check(not page.is_hidden("#ltNpWarn") and "koopknop" in page.inner_text("#ltNpWarn"), "geen waarschuwing bij Apple zonder koopknop")
    n0 = len(dialogs)
    page.click("#ltSave")
    page.wait_for_timeout(500)
    check(any("Apple-apps eerst Lifetime kopen" in d and "koopknop" in d for d in dialogs[n0:]), f"bevestiging Apple zonder waarschuwing: {dialogs[n0:]}")
    check(isinstance(LT_SETS[-1]["set"]["lifetime_only"].get("new_paid_from_apple"), str), "Apple-datum niet opgeslagen")
    page.close()
    return steps


def revenue_smoke(b, base, errors, calls):
    """Tab Omzet, blok Website en Apple. Vult errors aan; geeft het aantal geslaagde stappen terug."""
    page = b.new_page(viewport={"width": 1280, "height": 900})
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and errors.append(f"console: {m.text}"))
    page.route("**/functions/v1/admin", lambda r: route_to(r, calls))
    page.add_init_script("""
      const exp = new Date(Date.now() + 3600e3).toISOString();
      sessionStorage.setItem('bingrAdmin', JSON.stringify({ token: 'smoke', expires_at: exp }));
      sessionStorage.setItem('bingrAdmin.tab', 'revenue');
    """)
    steps = 0
    def check(cond, msg):
        nonlocal steps
        if cond:
            steps += 1
        else:
            errors.append(f"omzet: {msg}")
    page.goto(base + "#revenue")
    page.wait_for_selector("#tab-revenue:not(.hidden) #revSrcBox:not(.hidden) #revSources table", timeout=10000)
    src = page.inner_text("#revSources")
    check("Website (Stripe)" in src and "Apple (App Store)" in src and "Totaal" in src, "kolommen website / Apple / totaal")
    check(all(x in src for x in ("Bruto", "Inhouding", "Netto opbrengst", "Aantal", "Terugbetaald")), f"regels ontbreken: {src!r}")
    check("29,94" in src and "49,90" in src, f"bruto Apple en totaal: {src!r}")
    check("Apple bijgewerkt t/m 5 november 2026" in page.inner_text("#revAppleState"), "bijgewerkt t/m")
    note = page.inner_text("#revAppleNote")
    check("4 via de app aan een account gekoppeld" in note and "JPY" in note, f"gekoppeld en niet omgerekend: {note!r}")
    legend = page.inner_text("#revMoney .ins-series")
    check("Website" in legend and "Apple" in legend, f"reeksen Website en Apple: {legend!r}")
    page.wait_for_selector("#revBuyersRows tr[data-id]", timeout=10000)
    buy = page.inner_text("#revBuyers")
    check("3 aankopen" in buy and "Jaarabonnement" in buy and "Maandabonnement" in buy and "Lifetime" in buy, f"aankopen per account: {buy!r}")
    check("t***t@e***.test" in buy and "29,99" in buy and "Account verwijderd" in buy and "Proef" in buy, f"account, bedrag, verwijderd, proef: {buy!r}")
    check(page.locator("#revBuyersRows tr[data-id]").count() == 2, "alleen rijen met een account zijn klikbaar")
    check(page.input_value("#revComm") == "15" and "USD = 0,92" in page.input_value("#revFx"), "commissie en koersen ingevuld")
    page.fill("#revAppleFrom", "2026-01-01")
    page.fill("#revAppleTo", "2026-11-05")
    page.click("#revAppleRun")
    page.wait_for_timeout(1500)
    days = [(f, t) for f, t in APPLE_REFRESH]
    from datetime import date
    span = lambda f, t: (date.fromisoformat(t) - date.fromisoformat(f)).days + 1
    check(len(days) == 10 and days[0][0] == "2026-01-01" and days[-1][1] == "2026-11-05" and all(span(f, t) <= 31 for f, t in days)
          and all(date.fromisoformat(days[i + 1][0]) == date.fromisoformat(days[i][1]) + timedelta(days=1) for i in range(len(days) - 1)),
          f"bijwerken niet in aansluitende stukken van max. 31 dagen: {days}")
    page.fill("#revComm", "30")
    page.fill("#revFx", "usd = 0,95")
    page.click("#revFxForm button[type=submit]")
    page.wait_for_timeout(500)
    got = APPLE_SET[-1] if APPLE_SET else {}
    check(got.get("fx_rates") == {"USD": "0.95"} and got.get("commission") == "30", f"commissie en koersen opslaan: {got}")
    page.fill("#revFx", "dollar 1")
    n0 = len(APPLE_SET)
    page.click("#revFxForm button[type=submit]")
    page.wait_for_timeout(300)
    check(len(APPLE_SET) == n0, "ongeldige koers toch verstuurd")
    page.close()
    return steps


def menu_smoke(b, base, errors, calls):
    """Menu in groepen (indeling A): kopjes als labels, oude hash-routes (#insights, #premium, #lifetime) en de snelkoppelingen
    Zonder plan en App-update. Geeft het aantal stappen terug."""
    steps = 0
    def check(cond, msg):
        nonlocal steps
        if cond:
            steps += 1
        else:
            errors.append(f"menu: {msg}")
    def fresh(h):
        page = b.new_page(viewport={"width": 390, "height": 800})
        page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
        page.on("console", lambda m: m.type == "error" and errors.append(f"console: {m.text}"))
        page.route("**/functions/v1/admin", lambda r: route_to(r, calls))
        page.add_init_script("""
          const exp = new Date(Date.now() + 3600e3).toISOString();
          sessionStorage.setItem('bingrAdmin', JSON.stringify({ token: 'smoke', expires_at: exp }));
        """)
        page.goto(base + h)
        return page
    page = fresh("")
    page.wait_for_selector("#tab-overview:not(.hidden)", timeout=10000)
    page.click("#menuBtn")
    labels = page.eval_on_selector_all('#appMenu [role=group]', "els => els.map(e => document.getElementById(e.getAttribute('aria-labelledby')).textContent)")
    check(labels == ["Klanten", "Abonnementen en geld", "Berichten", "Apps en server"], f"kopjes: {labels}")
    items = page.eval_on_selector_all('#appMenu [data-go]', "els => els.map(e => e.dataset.go)")
    check(items == ["overview", "users", "noplan", "support", "premium", "revenue", "payments", "messages", "newsletter", "mail", "status", "crashes", "server", "bingrtv", "appupdate", "appstore", "downloads", "settings"], f"volgorde: {items}")
    check(page.get_attribute('#appMenu [data-go=overview]', "aria-current") == "page", "Overzicht gemarkeerd")
    page.click('#appMenu [data-go=noplan]')
    page.wait_for_selector("#tab-noplan:not(.hidden)", timeout=5000)
    page.click("#menuBtn")
    check(page.get_attribute('#appMenu [data-go=noplan]', "aria-current") == "page" and page.get_attribute('#appMenu [data-go=users]', "aria-current") is None, "Zonder plan gemarkeerd")
    page.click('#appMenu [data-go=appupdate]')
    page.wait_for_selector("#tab-appupdate:not(.hidden)", timeout=5000)
    page.click("#menuBtn")
    check(page.get_attribute('#appMenu [data-go=appupdate]', "aria-current") == "page", "App-update gemarkeerd")
    page.close()
    for h, tab, item in [("#insights", "insights", "overview"), ("#premium", "premium", "premium"), ("#lifetime", "lifetime", "premium"),
                         ("#abonnementen", "premium", "premium"), ("#noplan", "noplan", "noplan"), ("#app-update", "appupdate", "appupdate"),
                         ("#crashes", "crashes", "crashes")]:
        pg = fresh(h)
        try:
            pg.wait_for_selector(f"#tab-{tab}:not(.hidden)", timeout=10000)
            pg.click("#menuBtn")
            check(pg.get_attribute(f'#appMenu [data-go={item}]', "aria-current") == "page", f"{h}: menu-onderdeel {item} niet gemarkeerd")
        except Exception as e:
            errors.append(f"menu: {h} -> {tab}: {str(e)[:120]}")
        pg.close()
    page = fresh("#insights")
    page.wait_for_selector("#tab-insights:not(.hidden)", timeout=10000)
    page.click('#tab-insights .subtab[data-sub=overview]')
    check(page.is_visible("#tab-overview"), "tabblad Dashboard onder Overzicht")
    page.click('#tab-overview .subtab[data-sub=insights]')
    check(page.is_visible("#tab-insights"), "tabblad Insights onder Overzicht")
    page.close()
    return steps


def sidebar_smoke(b, base, errors, calls):
    """Vaste zijbalk vanaf 1100px: zichtbaar op 1280px (zonder hamburger en zonder horizontale scroll), dezelfde kopjes en
    routes als het menu, navigatie, markering, teller bij Zonder plan, onderaan Instellingen/uitloggen; onder 1100px
    (390px en 1099px) de hamburger en geen zijbalk. Geeft het aantal stappen terug."""
    steps = 0
    def check(cond, msg):
        nonlocal steps
        if cond:
            steps += 1
        else:
            errors.append(f"zijbalk: {msg}")
    def fresh(w, h=""):
        page = b.new_page(viewport={"width": w, "height": 800})
        page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
        page.on("console", lambda m: m.type == "error" and errors.append(f"console: {m.text}"))
        page.route("**/functions/v1/admin", lambda r: route_to(r, calls))
        page.add_init_script("""
          const exp = new Date(Date.now() + 3600e3).toISOString();
          sessionStorage.setItem('bingrAdmin', JSON.stringify({ token: 'smoke', expires_at: exp }));
        """)
        page.goto(base + h)
        page.wait_for_selector("#tab-overview:not(.hidden), .tab:not(.hidden)", timeout=10000)
        return page
    page = fresh(1280)
    check(page.is_visible("#sideNav") and not page.is_visible("#menuBtn"), "1280px: zijbalk zichtbaar, hamburger weg")
    check(page.get_attribute("#sideNav", "aria-label") == "Hoofdmenu" and page.evaluate("document.getElementById('sideNav').tagName") == "NAV", "nav met label")
    check("BINGR" in page.inner_text("#sideNav .side-brand") and "Beheer" in page.inner_text("#sideNav .side-brand"), "logo en Beheer bovenin")
    w = page.evaluate("document.getElementById('sideNav').getBoundingClientRect().width")
    check(abs(w - 270) < 2, f"breedte {w}")
    labels = page.eval_on_selector_all('#sideNav [role=group]', "els => els.map(e => document.getElementById(e.getAttribute('aria-labelledby')).textContent)")
    check(labels == ["Klanten", "Abonnementen en geld", "Berichten", "Apps en server"], f"kopjes: {labels}")
    items = page.eval_on_selector_all('#sideNav [data-go]', "els => els.map(e => e.dataset.go)")
    menu = page.eval_on_selector_all('#appMenu [data-go]', "els => els.map(e => e.dataset.go)")
    check(items == menu and len(items) == 18, f"zelfde onderdelen als het menu: {items}")
    check(page.eval_on_selector_all('[id]', "els => els.length - new Set(els.map(e => e.id)).size") == 0, "geen dubbele id's")
    check(page.get_attribute('#sideNav [data-go=overview]', "aria-current") == "page", "Overzicht gemarkeerd")
    check(page.evaluate("getComputedStyle(document.querySelector('#sideNav .menu-label')).textTransform") == "uppercase", "kopjes in hoofdletters")
    last = page.eval_on_selector_all('#sideNav .side-it', "els => els.slice(-3).map(e => e.textContent.trim())")
    check(last == ["Instellingen", "Overal uitloggen", "Uitloggen"], f"onderaan: {last}")
    page.click('#sideNav [data-go=noplan]')
    page.wait_for_selector("#tab-noplan:not(.hidden)", timeout=5000)
    check(page.get_attribute('#sideNav [data-go=noplan]', "aria-current") == "page" and page.get_attribute('#sideNav [data-go=users]', "aria-current") is None, "navigatie en markering")
    check(page.get_attribute('#appMenu [data-go=noplan]', "aria-current") == "page", "menu houdt dezelfde markering")
    page.click('#sideNav [data-go=users]')
    page.wait_for_selector("#tab-users:not(.hidden)", timeout=5000)
    try:
        page.wait_for_selector("#sideNav [data-src=menuNoPlan]:not(.hidden)", state="attached", timeout=15000)
        check(page.inner_text('#sideNav [data-src=menuNoPlan]').strip() != "", "teller bij Zonder plan")
    except Exception as ex:
        info = str(ex).splitlines()[0][:200] + " | " + page.evaluate("(() => { const e = document.querySelector('#sideNav [data-src=menuNoPlan]'); return e ? e.className + '|' + e.textContent : 'geen element'; })()")
        errors.append(f"zijbalk: teller bij Zonder plan niet getoond (element: {info}; users-aanroepen: {len(USERS_CALLS)}; tab: {page.evaluate('sessionStorage.getItem(\"bingrAdmin.tab\")')})")
    page.focus('#sideNav [data-go=overview]')
    page.keyboard.press("ArrowDown")
    check(page.evaluate("document.activeElement.dataset.go") == "users", "pijl omlaag naar volgend onderdeel")
    page.keyboard.press("End")
    check(page.evaluate("document.activeElement.dataset.src") == "mLogout", "End naar Uitloggen")
    for tab in ["overview", "users", "support", "premium", "revenue", "crashes", "downloads", "settings"]:
        page.click(f'#sideNav [data-go={tab}]')
        page.wait_for_selector(f"#tab-{tab}:not(.hidden)", timeout=5000)
        page.wait_for_timeout(150)
        ov = page.evaluate("document.documentElement.scrollWidth - document.documentElement.clientWidth")
        check(ov <= 0, f"{tab}: horizontale scroll {ov}px op 1280px")
    page.click('#sideNav [data-src=mLogout]')
    page.wait_for_selector("#login:not(.hidden)", timeout=5000)
    check(not page.is_visible("#sideNav"), "na uitloggen geen zijbalk")
    page.close()
    page = fresh(390)
    check(not page.is_visible("#sideNav") and page.is_visible("#menuBtn"), "390px: hamburger, geen zijbalk")
    page.close()
    page = fresh(1099)
    check(not page.is_visible("#sideNav") and page.is_visible("#menuBtn"), "1099px: hamburger, geen zijbalk")
    page.close()
    page = fresh(1100)
    check(page.is_visible("#sideNav") and not page.is_visible("#menuBtn"), "1100px: zijbalk")
    page.close()
    return steps


def crashes_smoke(b, base, errors, calls):
    """Tab Crashes (build 171): lijst, filters, details met stack, markeren als opgelost. Geeft het aantal stappen terug."""
    page = b.new_page(viewport={"width": 1280, "height": 900})
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and errors.append(f"console: {m.text}"))
    page.route("**/functions/v1/admin", lambda r: route_to(r, calls))
    page.add_init_script("""
      const exp = new Date(Date.now() + 3600e3).toISOString();
      sessionStorage.setItem('bingrAdmin', JSON.stringify({ token: 'smoke', expires_at: exp }));
      sessionStorage.setItem('bingrAdmin.tab', 'crashes');
    """)
    steps = 0
    def check(cond, msg):
        nonlocal steps
        if cond:
            steps += 1
        else:
            errors.append(f"crashes: {msg}")
    page.goto(base + "#crashes")
    page.wait_for_selector("#tab-crashes:not(.hidden) #crashRows tr[data-i]", timeout=10000)
    rows = page.inner_text("#crashRows")
    check("EXC_BAD_ACCESS" in rows and "Teruggekomen" in rows and "170, 171" in rows, f"lijst: {rows!r}")
    check(page.eval_on_selector_all("#crashBuild option", "els => els.map(e => e.value)") == ["", "171", "170"], "buildfilter")
    check("Teruggekomen" in page.inner_text("#crashFilters"), "statusfilters")
    page.click("#crashRows tr[data-i]")
    page.wait_for_selector("#drawerBody .crash-stack", state="attached", timeout=5000)
    check("PlayerView.body" in page.inner_text("#drawerBody") or page.locator("#drawerBody .crash-stack").count() == 1, "stack in de details")
    page.fill("#crashBuildIn", "172")
    page.click("#crashResolve button[type=submit]")
    page.wait_for_timeout(500)
    check(CRASH_RESOLVED and CRASH_RESOLVED[-1] == ("EXC_BAD_ACCESS PlayerView.swift:120", 172), f"opgelost in build 172: {CRASH_RESOLVED}")
    page.close()
    return steps


def mail_smoke(b, base, errors, calls):
    """Tab Verzonden: lijst, filter op mislukt, bronfilter en zoeken. Geeft het aantal stappen terug."""
    page = b.new_page(viewport={"width": 1280, "height": 900})
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and errors.append(f"console: {m.text}"))
    page.route("**/functions/v1/admin", lambda r: route_to(r, calls))
    page.add_init_script("""
      const exp = new Date(Date.now() + 3600e3).toISOString();
      sessionStorage.setItem('bingrAdmin', JSON.stringify({ token: 'smoke', expires_at: exp }));
      sessionStorage.setItem('bingrAdmin.tab', 'mail');
    """)
    steps = 0
    def check(cond, msg):
        nonlocal steps
        if cond:
            steps += 1
        else:
            errors.append(f"verzonden: {msg}")
    page.goto(base + "#mail")
    page.wait_for_selector("#tab-mail:not(.hidden) #mailRows tr td[data-l]", timeout=10000)
    rows = page.inner_text("#mailRows")
    check("voorbeeld@example.com" in rows and "Aangenomen" in rows and "Mislukt (smtp_550)" in rows, f"lijst: {rows!r}")
    check("2 mails, 1 mislukt" in page.inner_text("#mailCount"), "teller")
    check(page.eval_on_selector_all("#mailSource option", "els => els.map(e => e.value)") == ["", "status", "support"], "bronfilter")
    page.click('#mailFilters [data-f="failed"]')
    page.wait_for_timeout(500)
    check("ander@example.com" in page.inner_text("#mailRows") and "voorbeeld@example.com" not in page.inner_text("#mailRows"), "filter mislukt")
    page.fill("#mailSearch", "voorbeeld")
    page.wait_for_timeout(900)
    check(MAIL_LOG_CALLS and MAIL_LOG_CALLS[-1].get("q") == "voorbeeld", f"zoeken: {MAIL_LOG_CALLS[-1:]}")
    page.close()
    return steps


def appstore_smoke(b, base, errors, calls):
    """Tab App Store: tegels, versies met reviewstatus, een mislukt onderdeel (reviews) laat de rest staan."""
    page = b.new_page(viewport={"width": 1280, "height": 900})
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and errors.append(f"console: {m.text}"))
    page.route("**/functions/v1/admin", lambda r: route_to(r, calls))
    page.add_init_script("""
      const exp = new Date(Date.now() + 3600e3).toISOString();
      sessionStorage.setItem('bingrAdmin', JSON.stringify({ token: 'smoke', expires_at: exp }));
      sessionStorage.setItem('bingrAdmin.tab', 'appstore');
    """)
    steps = 0
    def check(cond, msg):
        nonlocal steps
        if cond:
            steps += 1
        else:
            errors.append(f"app store: {msg}")
    page.goto(base + "#appstore")
    page.wait_for_selector("#tab-appstore:not(.hidden) #asVersions tr td[data-l]", timeout=10000)
    check("onderdeel niet opgehaald" in page.inner_text("#asBanner") and "geen toegang" in page.inner_text("#asBanner"), f"banner: {page.inner_text('#asBanner')!r}")
    check(page.eval_on_selector_all("#asTiles .kpi", "els => els.length") == 6, "tegels")
    v = page.inner_text("#asVersions")
    check("iPhone en iPad" in v and "In de App Store" in v and "Mac" in v and "In review" in v, f"versies: {v!r}")
    check("212" in page.inner_text("#asBuilds") and "Gereed" in page.inner_text("#asBuilds"), "builds")
    check("AppleTV14,1" in page.inner_text("#asFeedback") and "Crash" in page.inner_text("#asFeedback"), "crashes")
    check("x.monthly" in page.inner_text("#asProducts") and "1 maand" in page.inner_text("#asProducts") and "Lifetime" in page.inner_text("#asProducts"), "producten")
    check("geen toegang" in page.inner_text("#asRating"), "reviews mislukt, rest blijft")
    check("ja (versie V2)" in page.inner_text("#asNote"), "server-meldingen")
    page.close()
    return steps


def payments_smoke(b, base, errors, calls):
    """Tab Betalingen: uitslag met afwijkingen, tegels, dagen, ontbrekende Stripe-betaling en opnieuw controleren."""
    page = b.new_page(viewport={"width": 1280, "height": 900})
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and errors.append(f"console: {m.text}"))
    page.route("**/functions/v1/admin", lambda r: route_to(r, calls))
    page.add_init_script("""
      const exp = new Date(Date.now() + 3600e3).toISOString();
      sessionStorage.setItem('bingrAdmin', JSON.stringify({ token: 'smoke', expires_at: exp }));
      sessionStorage.setItem('bingrAdmin.tab', 'payments');
    """)
    steps = 0
    def check(cond, msg):
        nonlocal steps
        if cond:
            steps += 1
        else:
            errors.append(f"betalingen: {msg}")
    page.goto(base + "#payments")
    page.wait_for_selector("#tab-payments:not(.hidden) #payDays tr td[data-l]", timeout=10000)
    check("Er ontbreken betalingen" in page.inner_text("#payVerdict"), f"uitslag: {page.inner_text('#payVerdict')!r}")
    check(page.eval_on_selector("#payVerdict", "e => e.classList.contains('down')"), "kleur bij ontbrekende betaling")
    check("staat niet bij ons vastgelegd" in page.inner_text("#payIssues"), "afwijkingen")
    check(page.eval_on_selector_all("#payTiles .kpi", "els => els.length") == 7, "tegels")
    check("18" in page.inner_text("#paySandbox") and "13 actief in 7 dagen" in page.inner_text("#paySandbox"), f"sandbox-tegel: {page.inner_text('#paySandbox')!r}")
    check(page.eval_on_selector_all("#payFunnel tr", "els => els.length") == 2, "trechter: alleen dagen met meldingen")
    first = page.inner_text("#payFunnel tr:first-child")
    check("2026-11-27" in first and "Apple" in first and "12" in first and "25%" in first, f"trechter: {first!r}")
    check("http_413: 2" in page.inner_text("#payErrors") and "waiver_required: 1" in page.inner_text("#payErrors"), "foutcodes")
    check("…abc123" in page.inner_text("#payMissing") and "4,99" in page.inner_text("#payMissing"), f"ontbrekend: {page.inner_text('#payMissing')!r}")
    check(page.eval_on_selector_all("#payDays tr", "els => els.length") == 8, "8 dagen")
    check("bad_transaction_x: 2" in page.inner_text("#payNotif"), "meldingen")
    n = len(PAY_CALLS)
    page.click("#payRun")
    page.wait_for_timeout(600)
    check(len(PAY_CALLS) == n + 1, "opnieuw controleren")
    # build 193: de sandbox-tegel opent de accountlijst met het filter Sandbox
    page.click("#paySandbox")
    page.wait_for_selector("#tab-users:not(.hidden) #userRows tr[data-id]", timeout=10000)
    check(any(c.get("filter") == "sandbox" for c in USERS_CALLS), "accountlijst met filter sandbox")
    check("Sandbox" in page.inner_text("#userRows") and page.eval_on_selector("#userFilters button[data-f='sandbox']", "e => e.classList.contains('on') && e.textContent.includes('18')"), "badge en teller Sandbox")
    # build 194: kolom Abonnement en het filter op soort
    page.select_option("#userAccess", "")
    page.wait_for_selector("#userRows tr[data-id] td[data-l='Abonnement']", timeout=10000)
    rows = page.inner_text("#userRows")
    check("Oude Lifetime + Maand" in rows, f"Oude Lifetime met abonnement erbij: {rows!r}")
    check(page.eval_on_selector_all("#userRows td[data-l='Abonnement']", "els => els.length") == 2, "kolom Abonnement")
    check("Gratis" in page.inner_text("#userRows tr:nth-child(2) td[data-l='Abonnement']"), "een oudere server: oud label Gratis")
    opts = page.inner_text("#userAccess")
    check("Alle Premium-abonnementen (8)" in opts and "Oude Lifetime (20)" in opts and "Gratis Lifetime gegeven (2)" in opts, f"filterkeuzes met aantallen: {opts!r}")
    page.select_option("#userAccess", "yearly")
    page.wait_for_selector("#userRows td[data-l='Abonnement'] .plan-sub", timeout=10000)
    check(any(c.get("filter") == "access:yearly" for c in USERS_CALLS), "filter access:yearly doorgegeven")
    check("Jaar (proef)" in page.inner_text("#userRows") and "Apple" in page.inner_text("#userRows"), f"Jaar (proef) via Apple: {page.inner_text('#userRows')!r}")
    page.select_option("#userAccess", "monthly")
    page.wait_for_selector("#userRows .empty", timeout=10000)
    check("Geen accounts met dit abonnement" in page.inner_text("#userRows"), "lege lijst bij een soort zonder accounts")
    page.close()
    return steps


def noplan_smoke(b, base, errors, calls):
    """Tab Zonder plan: aantallen, standaard uit (dry-run), aanzetten alleen na bevestiging, uitzetten zonder."""
    page = b.new_page(viewport={"width": 1280, "height": 900})
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and errors.append(f"console: {m.text}"))
    dialogs = []
    page.on("dialog", lambda d: (dialogs.append(d.message), d.accept()))
    page.route("**/functions/v1/admin", lambda r: route_to(r, calls))
    page.add_init_script("""
      const exp = new Date(Date.now() + 3600e3).toISOString();
      sessionStorage.setItem('bingrAdmin', JSON.stringify({ token: 'smoke', expires_at: exp }));
      sessionStorage.setItem('bingrAdmin.tab', 'noplan');
    """)
    steps = 0
    def check(cond, msg):
        nonlocal steps
        if cond:
            steps += 1
        else:
            errors.append(f"zonder plan: {msg}")
    page.goto(base + "#noplan")
    page.wait_for_selector("#tab-noplan:not(.hidden) #npStats .kpi", timeout=10000)
    check(page.eval_on_selector_all("#npStats .kpi", "els => els.length") == 5, "5 tegels")
    check("dry-run" in page.inner_text("#npState"), f"standaard uit: {page.inner_text('#npState')!r}")
    check(not page.is_checked("#npDelete"), "schakelaar standaard uit")
    check("Mail 2 verstuurd" in page.inner_text("#npRecent") and "Mail 1 verstuurd" in page.inner_text("#npRecent"), "recent")
    page.click("#npDelete + .track")
    wait_text(page, "#npState", "Verwijderen aan")
    check(any("onomkeerbaar" in d or "niet ongedaan" in d for d in dialogs), f"bevestiging bij aanzetten: {dialogs}")
    check(NOPLAN["sets"] == [True], f"aangezet: {NOPLAN['sets']}")
    n = len(dialogs)
    page.click("#npDelete + .track")
    wait_text(page, "#npState", "dry-run")
    check(len(dialogs) == n and NOPLAN["sets"] == [True, False], "uitzetten zonder bevestiging")
    page.close()
    return steps


def appupdate_smoke(b, base, errors, calls):
    """Tab App-update: standaard uit, Nieuwste vult het minimum, aanzetten alleen na bevestiging, oude builds met bevestiging."""
    page = b.new_page(viewport={"width": 1280, "height": 900})
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and errors.append(f"console: {m.text}"))
    dialogs = []
    page.on("dialog", lambda d: (dialogs.append(d.message), d.accept()))
    page.route("**/functions/v1/admin", lambda r: route_to(r, calls))
    page.add_init_script("""
      const exp = new Date(Date.now() + 3600e3).toISOString();
      sessionStorage.setItem('bingrAdmin', JSON.stringify({ token: 'smoke', expires_at: exp }));
      sessionStorage.setItem('bingrAdmin.tab', 'appupdate');
    """)
    steps = 0
    def check(cond, msg):
        nonlocal steps
        if cond:
            steps += 1
        else:
            errors.append(f"app-update: {msg}")
    page.goto(base + "#appupdate")
    page.wait_for_selector("#tab-appupdate:not(.hidden) [data-au-card='android']", timeout=10000)
    check(not page.is_checked("[data-au='android.enabled']"), "standaard uit")
    check("Uit" in page.inner_text("[data-au-card='apple'] h2"), "chip uit")
    page.click("[data-au-latest='android']")
    check(page.input_value("[data-au='android.min_build']") == "201", "Nieuwste vult 201")
    page.click("[data-au='android.enabled'] + .track")
    page.click("[data-au-save='android']")
    page.wait_for_function("() => document.querySelector(\"[data-au-card='android'] h2\")?.textContent.includes('Verplicht aan')", timeout=10000)
    check(any("AANZETTEN" in d for d in dialogs), f"bevestiging bij aanzetten: {dialogs}")
    check(APPUPDATE["sets"] == [("android", True, 201)], f"opgeslagen: {APPUPDATE['sets']}")
    check(not APPUPDATE["apple"]["enabled"], "apple blijft uit")
    page.fill("[data-au='android.below']", "150")
    page.click("[data-au-count='android']")
    page.wait_for_function("() => document.querySelector(\"[data-au-out='android']\")?.textContent.includes('7 toestellen')", timeout=10000)
    n = len(dialogs)
    page.click("[data-au-push='android']")
    page.wait_for_function("() => document.querySelector(\"[data-au-out='android']\")?.textContent.includes('Verstuurd')", timeout=10000)
    check(len(dialogs) == n + 1 and APPUPDATE["pushes"] == [("android", 150)], f"push na bevestiging: {APPUPDATE['pushes']}")
    page.fill("[data-au='android.min_build']", "x")
    page.click("[data-au-save='android']")
    check("heel getal" in page.inner_text("[data-au-err='android']"), "ongeldig minimum meteen afgekeurd")
    page.close()
    return steps


def bingrtv_smoke(b, base, errors, calls):
    """Tab BingrTV: lijst, kijkcijfers (breedtes via element.style), nieuw item met controle, verbergen, verwijderen met bevestiging, foutmelding bij een andere host."""
    page = b.new_page(viewport={"width": 1280, "height": 900})
    page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
    page.on("console", lambda m: m.type == "error" and "400 (Bad Request)" not in m.text and errors.append(f"console: {m.text}"))  # de 400 hoort bij de bewuste foute host
    dialogs = []
    page.on("dialog", lambda d: (dialogs.append(d.message), d.accept()))
    page.route("**/functions/v1/admin", lambda r: route_to(r, calls))
    page.add_init_script("""
      const exp = new Date(Date.now() + 3600e3).toISOString();
      sessionStorage.setItem('bingrAdmin', JSON.stringify({ token: 'smoke', expires_at: exp }));
      sessionStorage.setItem('bingrAdmin.tab', 'bingrtv');
    """)
    steps = 0
    def check(cond, msg):
        nonlocal steps
        if cond:
            steps += 1
        else:
            errors.append(f"bingrtv: {msg}")
    page.goto(base + "#bingrtv")
    page.wait_for_selector("#tab-bingrtv:not(.hidden) #btvSList article[data-id]", timeout=10000)
    check("Noorse Kerst Lodge" in page.inner_text("#btvSList"), "serie toont de aflevering")
    check("10 u" in page.inner_text("#btvSList"), "kijktijd bij de aflevering")
    check(page.locator("#btvSList .btv-art-l").count() == 1, "serie toont zijn artwork-vak (poster/cover)")
    page.wait_for_selector("#btvStats .btv-f", timeout=10000)
    check(page.eval_on_selector("#btvStats .btv-f", "e => e.style.width") == "100%", "breedte van de balk via element.style")
    check(page.eval_on_selector_all("#btvStats .btv-col", "els => els.length") == 2, "dagen in de grafiek")
    check("Live TV" in page.inner_text("#btvStats") and "Apple TV" in page.inner_text("#btvStats"), "scherm en platform met namen")
    # serie in de lijst; video met serie · S1 E2 en label Live TV
    check("Kerst in Noorwegen" in page.inner_text("#btvSList"), "serie in de serielijst")
    check("S1 E2" in page.inner_text("#btvSList") and "Alleen" not in page.inner_text("#btvSList") and "Live TV" in page.inner_text("#btvSList"), "S1 E2 en label per aflevering")
    # bestaande video bewerken: serie, seizoen, aflevering en plaatsing zijn ingevuld
    page.click("[data-btv-edit='00000000-0000-4000-8000-0000000000a1']")
    check(page.input_value("#btvSeries") == "00000000-0000-4000-8000-0000000000c1" and page.input_value("#btvSeason") == "1" and page.input_value("#btvEpisode") == "2" and page.input_value("#btvPlace") == "live", "bewerkformulier toont serie, seizoen, aflevering en plaatsing")
    page.select_option("#btvSeries", "")
    page.select_option("#btvPlace", "both")
    page.click("#btvSave")
    page.wait_for_function("() => document.getElementById('btvForm').classList.contains('hidden')", timeout=10000)
    check(BTV["saves"][-1]["seriesId"] is None and BTV["saves"][-1]["showLive"] is True and BTV["saves"][-1]["showSeries"] is True and BTV["saves"][-1]["id"].endswith("a1"), f"losmaken bewaart seriesId null: {BTV['saves'][-1]}")
    # nieuwe serie
    page.click("#btvSNew")
    page.fill("#btvSTitle", "Haard-serie")
    page.fill("#btvSCover", "https://bingrtv.bingr.online/haard/scover.jpg")
    page.click("#btvSSave")
    page.wait_for_function("() => document.querySelectorAll('#btvSList section[data-sid]').length === 2", timeout=10000)
    check(BTV["ssaves"][-1]["title"] == "Haard-serie" and "id" not in BTV["ssaves"][-1], "nieuwe serie opgeslagen")
    # nieuw item
    page.click("#btvNew")
    page.fill("#btvTitle", "Haardvuur")
    page.fill("#btvVideo", "https://bingrtv.bingr.online/haard/film.mp4")
    page.fill("#btvCover", "https://bingrtv.bingr.online/haard/cover.webp")
    page.fill("#btvPoster", "https://bingrtv.bingr.online/haard/poster.jpg")
    page.select_option("#btvSeries", "00000000-0000-4000-8000-0000000000c2")
    page.select_option("#btvPlace", "series")
    page.fill("#btvSeason", "2")
    page.click("#btvCheck")
    page.wait_for_function("() => document.getElementById('btvCheckOut').textContent.includes('niet gevonden')", timeout=10000)
    check("bereikbaar" in page.inner_text("#btvCheckOut") and "4,29 GB" in page.inner_text("#btvCheckOut"), "uitslag controle")
    page.click("#btvSave")
    page.wait_for_function("() => document.querySelectorAll('#tab-bingrtv article[data-id]').length === 2", timeout=10000)
    check("Poster: noorse/poster.jpg" in page.text_content("#tab-bingrtv"), "poster bij de bestanden")
    check(BTV["saves"][-1]["title"] == "Haardvuur" and BTV["saves"][-1]["poster"].endswith("haard/poster.jpg") and BTV["saves"][-1]["visible"] is True and "id" not in BTV["saves"][-1], f"nieuw opgeslagen: {BTV['saves'][-1]}")
    check(BTV["saves"][-1]["seriesId"].endswith("c2") and BTV["saves"][-1]["season"] == "2" and BTV["saves"][-1]["episode"] is None and BTV["saves"][-1]["showLive"] is False and BTV["saves"][-1]["showSeries"] is True, "serie, seizoen, lege aflevering en alleen Series")
    # andere host: foutmelding uit de server
    page.click("#btvNew")
    page.fill("#btvTitle", "Fout")
    page.fill("#btvVideo", "https://evil.example/a.mp4")
    page.fill("#btvCover", "https://bingrtv.bingr.online/x.jpg")
    page.click("#btvSave")
    page.wait_for_function("() => document.getElementById('btvErr').textContent.includes('bingrtv.bingr.online')", timeout=10000)
    check(True, "foutmelding bij andere host")
    page.click("#btvCancel")
    # verbergen
    page.click("[data-btv-vis='00000000-0000-4000-8000-0000000000a1']")
    page.wait_for_function("() => document.querySelector(\"article[data-id='00000000-0000-4000-8000-0000000000a1'] .chip.warn\")?.textContent === 'Verborgen'", timeout=10000)
    check(BTV["saves"][-1]["visible"] is False and BTV["saves"][-1]["id"] == "00000000-0000-4000-8000-0000000000a1", "verbergen bewaart id en zichtbaar=false")
    # verwijderen met bevestiging
    page.click("[data-btv-del='00000000-0000-4000-8000-0000000000b2']")
    page.wait_for_function("() => document.querySelectorAll('#tab-bingrtv article[data-id]').length === 1", timeout=10000)
    check(any("verwijderen" in d for d in dialogs) and BTV["deletes"] == ["00000000-0000-4000-8000-0000000000b2"], f"verwijderen na bevestiging: {dialogs}")
    # serie verwijderen met uitleg dat de video's los blijven
    page.click("[data-btv-sdel='00000000-0000-4000-8000-0000000000c2']")
    page.wait_for_function("() => document.querySelectorAll('#btvSList section[data-sid]').length === 1", timeout=10000)
    check(any("blijven bestaan als losse" in d for d in dialogs) and BTV["sdeletes"] == ["00000000-0000-4000-8000-0000000000c2"], f"serie verwijderen na bevestiging: {dialogs}")
    page.select_option("#btvDays", "7")
    page.wait_for_timeout(300)
    page.close()
    return steps


def route_to(r, calls):
    if r.request.method == "OPTIONS":
        return r.fulfill(status=204, headers={"access-control-allow-origin": "*", "access-control-allow-headers": "*"})
    body = json.loads(r.request.post_data or "{}")
    calls.append(body.get("action"))
    status, data = answer(body)
    r.fulfill(status=status, content_type="application/json", headers={"access-control-allow-origin": "*"}, body=json.dumps(data))


def main():
    channel = sys.argv[sys.argv.index("--channel") + 1] if "--channel" in sys.argv else None
    assert len(METRICS) >= 6 and "purchases" in METRICS, f"METRICS uit insights.ts niet gelezen: {list(METRICS)}"
    class Quiet(http.server.SimpleHTTPRequestHandler):
        def log_message(self, *a):
            pass
    handler = functools.partial(Quiet, directory=str(WEB))
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{srv.server_address[1]}/"
    errors, calls = [], []

    def route(r):
        if r.request.method == "OPTIONS":
            return r.fulfill(status=204, headers={"access-control-allow-origin": "*", "access-control-allow-headers": "*"})
        body = json.loads(r.request.post_data or "{}")
        calls.append(body.get("action"))
        status, data = answer(body)
        r.fulfill(status=status, content_type="application/json", headers={"access-control-allow-origin": "*"}, body=json.dumps(data))

    with sync_playwright() as p:
        b = p.chromium.launch(channel=channel) if channel else p.chromium.launch(**({"executable_path": os.environ["BINGR_CHROMIUM"]} if os.environ.get("BINGR_CHROMIUM") else {}))
        page = b.new_page(viewport={"width": 1280, "height": 900})
        page.on("pageerror", lambda e: errors.append(f"pageerror: {e}"))
        page.on("console", lambda m: m.type == "error" and errors.append(f"console: {m.text}"))
        page.route("**/functions/v1/admin", route)
        # alle bronnen aan, ingelogd (nep-token), tab Insights
        page.add_init_script("""
          const exp = new Date(Date.now() + 3600e3).toISOString();
          sessionStorage.setItem('bingrAdmin', JSON.stringify({ token: 'smoke', expires_at: exp }));
          sessionStorage.setItem('bingrAdmin.tab', 'insights');
          localStorage.setItem('bingrAdmin.insights', JSON.stringify({ sources: %s, period: '7d', events: true }));
        """ % json.dumps(list(METRICS)))
        page.goto(base + "#insights")
        page.wait_for_selector("#tab-insights:not(.hidden)", timeout=10000)
        try:
            page.wait_for_function(f"document.querySelectorAll('#insCharts .ins-card svg').length >= {len(METRICS)}", timeout=10000)
        except Exception:
            errors.append("niet alle grafieken getekend")
        srcs = page.eval_on_selector_all("#insSources input", "els => els.map(e => e.value)")
        periods = page.eval_on_selector_all("#insPeriods [data-p]", "els => els.map(e => e.dataset.p)")
        if sorted(srcs) != sorted(METRICS):
            errors.append(f"bronnen {srcs} != metrics {list(METRICS)}")
        if sorted(periods) != sorted(PERIODS):
            errors.append(f"periodes {periods} != {PERIODS}")
        # andere periode kiezen: opnieuw laden zonder fouten
        if periods:
            page.click('#insPeriods [data-p="30d"]')
            page.wait_for_timeout(500)
        rel_steps = releases_smoke(b, base, errors, calls)
        ml_steps = mailing_smoke(b, base, errors, calls)
        lt_steps = lifetime_smoke(b, base, errors, calls)
        rv_steps = revenue_smoke(b, base, errors, calls)
        cr_steps = crashes_smoke(b, base, errors, calls)
        menu_steps = menu_smoke(b, base, errors, calls)
        side_steps = sidebar_smoke(b, base, errors, calls)
        mail_steps = mail_smoke(b, base, errors, calls)
        pay_steps = payments_smoke(b, base, errors, calls)
        as_steps = appstore_smoke(b, base, errors, calls)
        np_steps = noplan_smoke(b, base, errors, calls)
        au_steps = appupdate_smoke(b, base, errors, calls)
        btv_steps = bingrtv_smoke(b, base, errors, calls)
        b.close()
    srv.shutdown()
    n = calls.count("insights")
    if errors:
        for e in errors:
            print(f"::error::Insights-rooktest: {e[:300]}")
        sys.exit(1)
    print(f"Insights-rooktest OK: {len(srcs)} bronnen, {len(periods)} periodes, {n} insights-aanroepen, geen JS-fouten")
    print(f"Versies OK: {rel_steps} stappen (laden, nieuwste build, voorbeeldbadge, opslaan)")
    print(f"Lifetime-only OK: {lt_steps} stappen (laden, opslaan met bevestiging, codes droog en echt, mail droog en in batches)")
    print(f"Omzet OK: {rv_steps} stappen (website en Apple apart, bijgewerkt t/m, reeksen, bijwerken in stukken, commissie en koersen)")
    print(f"Menu OK: {menu_steps} stappen (kopjes, volgorde, oude hash-routes, Zonder plan, App-update, tabbladen)")
    print(f"Zijbalk OK: {side_steps} stappen (zichtbaar op 1280px, hamburger op 390px, kopjes, navigatie, teller, toetsenbord, geen horizontale scroll)")
    print(f"Crashes OK: {cr_steps} stappen (lijst, filters, details met stack, opgelost in build N)")
    print(f"Betalingen OK: {pay_steps} stappen (uitslag, afwijkingen, tegels, ontbrekende betaling, dagen, meldingen, opnieuw controleren)")
    print(f"App Store OK: {as_steps} stappen")
    print(f"Zonder plan OK: {np_steps} stappen (aantallen, standaard uit, aanzetten met bevestiging, uitzetten)")
    print(f"App-update OK: {au_steps} stappen (standaard uit, nieuwste, aanzetten met bevestiging, oude builds met bevestiging)")
    print(f"BingrTV OK: {btv_steps} stappen (lijst, kijkcijfers, nieuw met controle, andere host geweigerd, verbergen, verwijderen met bevestiging)")
    print(f"Verzonden OK: {mail_steps} stappen (lijst, teller, bronfilter, filter mislukt, zoeken)")
    print(f"Eigen mailing OK: {ml_steps} stappen (doelgroep, waarschuwing, voorbeeld, testmail, versturen, voortgang, annuleren)")


if __name__ == "__main__":
    main()
