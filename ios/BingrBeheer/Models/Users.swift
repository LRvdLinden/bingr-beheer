import Foundation

/// Voor- en achternaam uit user_metadata (first_name / last_name): "Jan de Vries", of nil als er niets is.
enum PersonName {
    static func full(_ first: String?, _ last: String?) -> String? {
        let parts = [first, last].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// Wat een account precies heeft (build 56): `access` van de server. Een oudere server geeft het niet: `code` is dan nil
/// en de weergave valt terug op Gratis/Lifetime uit `plan`.
struct AccountAccess: Hashable {
    let code: String?
    /// De proefperiode loopt nog (`access_trial`).
    let trial: Bool
    /// "stripe" of "apple" (`access_provider`); nil = onbekend of niet van toepassing.
    let provider: String?
    /// Einde van Premium of van een tijdelijke (sandbox-)Lifetime (`access_until`).
    let until: Date?
    /// Testabonnement, geen echte betaling (`access_test`).
    let test: Bool
    /// Lopend abonnement naast een Lifetime (`access_extra`).
    let extra: String?

    static let known = ["free", "no_plan", "legacy_lifetime", "lifetime", "gifted_lifetime", "monthly", "half_year", "yearly", "subscription"]
    static let names = ["free": "Gratis", "no_plan": "Geen plan", "legacy_lifetime": "Oude Lifetime", "lifetime": "Lifetime", "gifted_lifetime": "Gratis Lifetime gegeven",
                        "monthly": "Maand", "half_year": "Halfjaar", "yearly": "Jaar", "subscription": "Premium"]
    static let help = ["free": "Oud account met nog gratis toegang", "no_plan": "Heeft een plan nodig maar geen Lifetime of abonnement: ziet de betaalmuur, geen toegang", "legacy_lifetime": "Lifetime als cadeau bij de invoering van abonnementen (bestaand account)",
                       "lifetime": "Lifetime, gekocht", "gifted_lifetime": "Lifetime gratis gegeven (uit het beheer)", "monthly": "Premium per maand",
                       "half_year": "Premium per halfjaar", "yearly": "Premium per jaar", "subscription": "Premium-abonnement"]

    init(_ j: JSON) {
        let c = j["access"].text
        code = c.flatMap { AccountAccess.known.contains($0) ? $0 : nil }
        trial = j["access_trial"].bool ?? false
        provider = j["access_provider"].text.flatMap { ["stripe", "apple"].contains($0) ? $0 : nil }
        until = j["access_until"].date
        test = j["access_test"].bool ?? false
        extra = j["access_extra"].text.flatMap { AccountAccess.known.contains($0) && $0 != "free" && $0 != "no_plan" ? $0 : nil }
    }

    var isKnown: Bool { code != nil }
    var isSubscription: Bool { ["monthly", "half_year", "yearly", "subscription"].contains(code ?? "") }
    var isLifetime: Bool { ["legacy_lifetime", "lifetime", "gifted_lifetime"].contains(code ?? "") }
    var providerName: String? { provider.map { $0 == "apple" ? "Apple" : "Stripe" } }
    /// "Jaar (proef) + …": naam met proef, test en een abonnement erbij.
    var text: String {
        guard let code, let name = AccountAccess.names[code] else { return "" }
        var t = name
        // Gratis = oud account; als bekend tot wanneer ("Gratis (tot 1 dec)")
        if code == "free", let until { t += " (tot \(until.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "nl_NL"))).replacingOccurrences(of: ".", with: "")))" }
        if trial { t += " (proef)" }
        if test { t += " (test)" }
        if let extra, let n = AccountAccess.names[extra] { t += " + \(n)" }
        return t
    }
    /// Uitleg onder de chip.
    var detail: String {
        guard let code else { return "" }
        var parts = [AccountAccess.help[code] ?? ""]
        if let n = providerName { parts.append("via \(n)") }
        if trial { parts.append("proefperiode loopt") }
        if test { parts.append("testabonnement (geen echte betaling)") }
        if let until { parts.append((isSubscription ? "loopt tot " : "tot ") + Fmt.date(until)) }
        if let extra, let n = AccountAccess.names[extra] { parts.append("daarnaast een lopend abonnement (\(n))") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Rij uit `users` (e-mail gemaskeerd door de functie; voor- en achternaam uit user_metadata, of nil).
struct UserRow: Identifiable, Hashable {
    let id: String
    let email: String
    let firstName: String?
    let lastName: String?
    let createdAt: Date?
    let lastSignInAt: Date?
    let confirmed: Bool
    let deviceCount: Int
    let platforms: [String]
    let appVersions: [String]
    let profileCount: Int
    /// Actieve blokkade (`blocked` niet leeg); einddatum nil = onbepaald.
    let isBlocked: Bool
    let blockedUntil: Date?
    /// Abonnement (`plan`: Gratis als het ontbreekt).
    let plan: AccountPlan
    /// Krijgt de nieuwsbrief (`newsletter`); nil = onbekend.
    let newsletter: Bool?
    /// Laatst gezien land (`country`, alleen de landcode); nil = onbekend.
    let country: String?
    /// Toegang uit de Apple-sandbox (`sandbox`, build 193): een testaankoop, niet betaald. `sandboxUntil` = einde van tijdelijke toegang.
    let sandbox: Bool
    let sandboxUntil: Date?
    /// Wat het account precies heeft (build 56, `access`).
    let access: AccountAccess

    init(_ j: JSON) {
        id = j["id"].text ?? UUID().uuidString
        access = AccountAccess(j)
        sandbox = j["sandbox"].bool ?? false
        sandboxUntil = j["sandbox_until"].date
        country = j["country"].text
        newsletter = j["newsletter"].bool
        plan = AccountPlan(j["plan"])
        isBlocked = j["blocked"].object != nil
        blockedUntil = j["blocked"]["until"].date
        email = j["email"].text ?? ""
        firstName = j["first_name"].text
        lastName = j["last_name"].text
        createdAt = j["created_at"].date
        lastSignInAt = j["last_sign_in_at"].date
        confirmed = j["confirmed"].bool ?? false
        deviceCount = j["device_count"].int ?? 0
        platforms = j["platforms"].strings
        appVersions = j["app_versions"].strings
        profileCount = j["profile_count"].int ?? 0
    }

    /// "Jan de Vries", of nil zonder naam.
    var fullName: String? { PersonName.full(firstName, lastName) }
}

/// Antwoord van `user_detail`.
struct UserDetail {
    struct Device: Identifiable {
        let id = UUID()
        let name: String?
        let platform: String?
        let appVersion: String?
        let osVersion: String?
        let createdAt: Date?
        let lastSeenAt: Date?
        var country: String? = nil
    }

    let id: String
    let email: String
    let firstName: String?
    let lastName: String?
    let createdAt: Date?
    let lastSignInAt: Date?
    let confirmed: Bool
    let lang: String?
    /// Laatst gezien land (`country`, alleen de landcode); nil = onbekend.
    let country: String?
    let profileCount: Int
    let activeDays30d: Int
    let watchingNow: Int
    let emailOptOut: Bool
    /// Nieuwsbrief van dit account (`newsletter`); nil = onbekend (kolom nog niet aangemaakt).
    var newsletter: NewsletterPref?
    let devices: [Device]
    /// Xtream-server van het account (`servers`): alleen het adres (schema + host + poort), de naam van de klant en of het de
    /// actieve bron is. Nooit inloggegevens; M3U en andere soorten staan er niet in.
    struct Server: Identifiable {
        let id = UUID()
        let host: String
        let name: String?
        let active: Bool
    }
    /// nil = onbekend (de functie kon de servers niet lezen).
    let servers: [Server]?
    /// Actieve blokkade en de geschiedenis (nieuwste eerst, max. 20).
    let block: AccountBlock?
    let blocks: [AccountBlock]
    let plan: AccountPlan
    /// Toegang uit de Apple-sandbox (`sandbox`): een testaankoop, niet betaald.
    let sandbox: Bool
    /// Wat het account precies heeft (build 56, `access`).
    let access: AccountAccess
    /// build 167: persoonlijke kortingscode (`lifetime_code`); nil = geen code.
    let lifetimeCode: LifetimeCode?

    init(_ j: JSON) {
        id = j["id"].text ?? ""
        lifetimeCode = LifetimeCode(j["lifetime_code"])
        plan = AccountPlan(j["plan"])
        sandbox = j["sandbox"].bool ?? false
        access = AccountAccess(j)
        email = j["email"].text ?? ""
        firstName = j["first_name"].text
        lastName = j["last_name"].text
        createdAt = j["created_at"].date
        lastSignInAt = j["last_sign_in_at"].date
        confirmed = j["confirmed"].bool ?? false
        lang = j["lang"].text
        country = j["country"].text
        profileCount = j["profile_count"].int ?? 0
        activeDays30d = j["active_days_30d"].int ?? 0
        watchingNow = j["watching_now"].int ?? 0
        emailOptOut = j["email_opt_out"].bool ?? false
        newsletter = NewsletterPref(j["newsletter"])
        block = j["block"].object != nil ? AccountBlock(j["block"]) : nil
        blocks = j["blocks"].array.map(AccountBlock.init)
        if case .array(let list) = j["servers"] {
            servers = list.compactMap { s in
                guard let host = s["host"].text, s["deleted"].bool != true else { return nil }
                return Server(host: host, name: s["name"].text, active: s["active"].bool ?? false)
            }
        } else {
            servers = nil
        }
        devices = j["devices"].array.map {
            Device(name: $0["name"].text, platform: $0["platform"].text, appVersion: $0["app_version"].text,
                   osVersion: $0["os_version"].text, createdAt: $0["created_at"].date, lastSeenAt: $0["last_seen_at"].date,
                   country: $0["country"].text)
        }
    }

    /// "Jan de Vries", of nil zonder naam.
    var fullName: String? { PersonName.full(firstName, lastName) }
}

/// Blokkade van een account (`account_blocks`): reden (ziet de klant), einddatum (nil = onbepaald) en hoe hij eindigde.
struct AccountBlock: Identifiable {
    let id: Int
    let reason: String
    let until: Date?
    let createdAt: Date?
    let notified: Bool
    let liftedAt: Date?
    let liftedBy: String?

    init(_ j: JSON) {
        id = j["id"].int ?? 0
        reason = j["reason"].text ?? ""
        until = j["until"].date
        createdAt = j["created_at"].date
        notified = j["notified"].bool ?? false
        liftedAt = j["lifted_at"].date
        liftedBy = j["lifted_by"].text
    }

    /// "tot 21 okt 2026 12:00" of "voor onbepaalde tijd"
    var untilText: String { until.map { "tot \(Fmt.dateTime($0))" } ?? "voor onbepaalde tijd" }

    var endedText: String? {
        guard let liftedAt else { return nil }
        let how: String
        switch liftedBy {
        case "beheer": how = "opgeheven"
        case "verlopen": how = "verlopen"
        case "vervangen": how = "vervangen"
        default: how = "beëindigd"
        }
        return "\(how) \(Fmt.date(liftedAt))"
    }
}

/// Abonnement van een account (`account_plans`; geen rij = Gratis). Standaardlimieten zoals de server
/// (supabase/functions/_shared/plans.ts in iptv-ios-appletv); eigen limieten nil = standaard.
struct AccountPlan: Hashable {
    static let defaults: [String: (streams: Int, devices: Int)] = ["free": (1, 8), "lifetime": (3, 15)]
    static let options: [Option] = options(source: nil, sandbox: false)
    /// Het abonnement noemen zoals het echt is: gekocht, Apple-sandbox (niet betaald) of gratis gegeven uit het beheer.
    static func options(source: String?, sandbox: Bool) -> [Option] {
        let life = sandbox ? "Lifetime (Apple-sandbox, niet betaald)" : source == "purchase" ? "Lifetime (gekocht)" : "Lifetime (gratis gegeven)"
        return [.init("free", "Gratis"), .init("lifetime", life)]
    }

    let plan: String
    let maxStreams: Int?
    let maxDevices: Int?
    let source: String?
    let note: String?
    let updatedAt: Date?
    /// Laatste aankoop via Stripe (build 133): datum, bedrag (centen) en status (paid, refunded, disputed); nil = niet gekocht.
    let purchasedAt: Date?
    let amount: Int?
    let currency: String?
    let amountEur: Int?
    let purchaseStatus: String?

    init(_ j: JSON) {
        plan = j["plan"].text == "lifetime" ? "lifetime" : "free"
        purchasedAt = j["purchased_at"].date
        amount = j["amount"].int
        currency = j["currency"].text
        amountEur = j["amount_eur"].int
        purchaseStatus = j["status"].text
        maxStreams = j["max_streams"].int
        maxDevices = j["max_devices"].int
        source = j["source"].text
        note = j["note"].text
        updatedAt = j["updated_at"].date
    }

    var isLifetime: Bool { plan == "lifetime" }
    var isCustom: Bool { maxStreams != nil || maxDevices != nil }
    var name: String { isLifetime ? "Lifetime" : "Gratis" }
    var streams: Int { maxStreams ?? AccountPlan.defaults[plan]!.streams }
    var devices: Int { maxDevices ?? AccountPlan.defaults[plan]!.devices }
    /// "Lifetime" of "Lifetime · 10/20" bij eigen limieten (streams/apparaten)
    var chipText: String { isCustom ? "\(name) · \(streams)/\(devices)" : name }

    /// "gekocht op 19 okt 2026 voor € 4,99" (of terugbetaald), uit de laatste aankoop
    var purchaseText: String? {
        guard let purchasedAt else { return nil }
        let what = purchaseStatus == "refunded" ? "terugbetaald" : purchaseStatus == "disputed" ? "chargeback" : "gekocht"
        return "\(what) op \(Fmt.date(purchasedAt))" + (amount.map { " voor \(Fmt.money($0, currency: currency, eur: amountEur))" } ?? "")
    }

    var sourceText: String? {
        switch source {
        case "legacy": return "cadeau bij de invoering (bestaand account)"
        case "admin": return "via het beheer"
        case "purchase": return purchaseText ?? "gekocht"
        default: return nil
        }
    }
}
