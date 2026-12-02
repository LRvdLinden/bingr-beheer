import Foundation

/// Onderdeel App Store (actie `appstore` van de functie admin): alleen-lezen momentopname van Bingr uit App Store Connect.
/// Zelfde vorm als supabase/functions/_shared/asc_connect.ts. Nooit namen of e-mailadressen van testers of recensenten.
struct ASPlatform: Identifiable, Hashable {
    let platform: String, version: String, state: String, reviewState: String?, reviewSubmitted: Date?, created: Date?
    var id: String { platform }
    init(_ j: JSON) {
        platform = j["platform"].text ?? ""
        version = j["version"].text ?? "—"
        state = j["state"].text ?? ""
        reviewState = j["review_state"].text
        reviewSubmitted = j["review_submitted"].date
        created = j["created"].date
    }
    var platformText: String { ["IOS": "iPhone en iPad", "TV_OS": "Apple TV", "MAC_OS": "Mac"][platform] ?? platform }
}

struct ASBuild: Identifiable, Hashable {
    let build: String, platform: String, version: String, uploaded: Date?, state: String, expired: Bool
    var id: String { "\(build)-\(platform)-\(version)" }
    init(_ j: JSON) {
        build = j["build"].text ?? "—"
        platform = j["platform"].text ?? ""
        version = j["version"].text ?? "—"
        uploaded = j["uploaded"].date
        state = j["state"].text ?? ""
        expired = j["expired"].bool ?? false
    }
    var platformText: String { ["IOS": "iPhone en iPad", "TV_OS": "Apple TV", "MAC_OS": "Mac"][platform] ?? (platform.isEmpty ? "—" : platform) }
}

struct ASFeedback: Identifiable, Hashable {
    let id: String, kind: String, created: Date?, device: String, os: String, comment: String
    init(_ j: JSON, kind: String, index: Int) {
        id = "\(kind)-\(j["id"].text ?? String(index))"
        self.kind = kind
        created = j["created"].date
        device = j["device"].text ?? "—"
        os = j["os"].text ?? "—"
        comment = j["comment"].text ?? ""
    }
}

struct ASReview: Identifiable, Hashable {
    let id: String, rating: Int, title: String, body: String, territory: String, created: Date?
    init(_ j: JSON, index: Int) {
        id = j["id"].text ?? "r\(index)"
        rating = j["rating"].int ?? 0
        title = j["title"].text ?? ""
        body = j["body"].text ?? ""
        territory = j["territory"].text ?? "—"
        created = j["created"].date
    }
}

struct ASProduct: Identifiable, Hashable {
    let productID: String, kind: String, period: String, state: String
    var id: String { productID + kind }
}

struct AppStoreSnapshot {
    let configured: Bool
    let at: Date?
    let appName: String
    let bundleID: String
    let statusURLSet: Bool
    let statusURLVersion: String
    /// Sectienaam -> foutcode, voor onderdelen die niet zijn opgehaald (de rest blijft staan).
    let errors: [String: String]
    let platforms: [ASPlatform]
    let builds: [ASBuild]
    let buildsTotal: Int
    let testers: Int
    let groups: [String]
    let crashTotal: Int
    let feedbackTotal: Int
    let feedback: [ASFeedback]
    let reviewAverage: Double?
    let reviewTotal: Int
    let reviewSample: Int
    let distribution: [Int]   // index 0 = 1 ster … 4 = 5 sterren
    let reviews: [ASReview]
    let products: [ASProduct]
    let analytics: [String]
    let hasReviews: Bool
    let hasTestflight: Bool

    init(_ j: JSON) {
        configured = j["configured"].bool ?? false
        at = j["at"].date
        var errs: [String: String] = [:]
        for k in ["app", "versions", "builds", "testflight", "reviews", "products", "analytics"] where j[k]["ok"].bool == false {
            errs[k] = j[k]["error"].text ?? "asc_http"
        }
        errors = errs
        appName = j["app"]["name"].text ?? "Bingr"
        bundleID = j["app"]["bundle_id"].text ?? ""
        statusURLSet = j["app"]["status_url_set"].bool ?? false
        statusURLVersion = j["app"]["status_url_version"].text ?? ""
        platforms = j["versions"]["platforms"].array.map(ASPlatform.init)
        builds = j["builds"]["latest"].array.map(ASBuild.init)
        buildsTotal = j["builds"]["total"].int ?? 0
        hasTestflight = j["testflight"]["ok"].bool == true
        testers = j["testflight"]["testers"].int ?? 0
        groups = j["testflight"]["groups"].array.compactMap { g in
            guard let n = g["name"].text else { return nil }
            return n + (g["internal"].bool == true ? " (intern)" : "")
        }
        crashTotal = j["testflight"]["crashes"]["total"].int ?? 0
        feedbackTotal = j["testflight"]["feedback"]["total"].int ?? 0
        let crashes = j["testflight"]["crashes"]["latest"].array.enumerated().map { ASFeedback($1, kind: "Crash", index: $0) }
        let shots = j["testflight"]["feedback"]["latest"].array.enumerated().map { ASFeedback($1, kind: "Feedback", index: $0) }
        feedback = Array((crashes + shots).sorted { ($0.created ?? .distantPast) > ($1.created ?? .distantPast) }.prefix(15))
        hasReviews = j["reviews"]["ok"].bool == true
        reviewAverage = j["reviews"]["average"].double
        reviewTotal = j["reviews"]["total"].int ?? 0
        reviewSample = j["reviews"]["sample"].int ?? 0
        let d = j["reviews"]["distribution"]
        distribution = (1...5).map { d[String($0)].int ?? 0 }
        reviews = j["reviews"]["latest"].array.enumerated().map { ASReview($1, index: $0) }
        let subs = j["products"]["subscriptions"].array.map {
            ASProduct(productID: $0["product_id"].text ?? "—", kind: "Abonnement",
                      period: ["ONE_WEEK": "1 week", "ONE_MONTH": "1 maand", "TWO_MONTHS": "2 maanden", "THREE_MONTHS": "3 maanden", "SIX_MONTHS": "6 maanden", "ONE_YEAR": "1 jaar"][$0["period"].text ?? ""] ?? ($0["period"].text ?? "—"),
                      state: $0["state"].text ?? "")
        }
        let iaps = j["products"]["purchases"].array.map {
            ASProduct(productID: $0["product_id"].text ?? "—", kind: $0["type"].text == "NON_CONSUMABLE" ? "Eenmalig (Lifetime)" : ($0["type"].text ?? "Aankoop"),
                      period: "—", state: $0["state"].text ?? "")
        }
        products = subs + iaps
        analytics = j["analytics"]["requests"].array.map { ($0["access"].text ?? "—") + ($0["stopped"].bool == true ? " (gestopt)" : "") }
    }

    var inReview: Int { platforms.filter { $0.state == "IN_REVIEW" || $0.state == "WAITING_FOR_REVIEW" }.count }

    /// Leesbare naam van een App Store-status.
    static func stateText(_ s: String?) -> String {
        guard let s, !s.isEmpty else { return "—" }
        let map = ["READY_FOR_SALE": "In de App Store", "READY_FOR_DISTRIBUTION": "In de App Store", "IN_REVIEW": "In review", "WAITING_FOR_REVIEW": "Wacht op review",
                   "PREPARE_FOR_SUBMISSION": "Wordt voorbereid", "PENDING_DEVELOPER_RELEASE": "Goedgekeurd, wacht op release", "PENDING_APPLE_RELEASE": "Goedgekeurd, Apple geeft vrij",
                   "REJECTED": "Afgewezen", "METADATA_REJECTED": "Metadata afgewezen", "DEVELOPER_REJECTED": "Ingetrokken", "REMOVED_FROM_SALE": "Uit de verkoop",
                   "DEVELOPER_REMOVED_FROM_SALE": "Door ontwikkelaar uit de verkoop", "PROCESSING_FOR_APP_STORE": "Wordt verwerkt", "COMPLETE": "Afgerond", "COMPLETING": "Wordt afgerond",
                   "UNRESOLVED_ISSUES": "Openstaande punten", "READY_FOR_REVIEW": "Klaar voor review", "SUBMITTING": "Wordt ingediend", "APPROVED": "Goedgekeurd",
                   "MISSING_METADATA": "Metadata ontbreekt", "WAITING_FOR_EXPORT_COMPLIANCE": "Wacht op exportverklaring", "VALID": "Gereed", "PROCESSING": "Wordt verwerkt",
                   "INVALID": "Ongeldig", "FAILED": "Mislukt"]
        return map[s] ?? s.lowercased().replacingOccurrences(of: "_", with: " ")
    }
    static func isBad(_ s: String?) -> Bool { (s ?? "").contains("REJECT") || (s ?? "").contains("REMOVED") || s == "INVALID" || s == "FAILED" }
    static func errorText(_ code: String) -> String {
        ["asc_forbidden": "geen toegang met deze sleutel", "asc_not_found": "niet gevonden", "asc_unreachable": "Apple niet bereikbaar", "asc_http": "Apple gaf een fout"][code] ?? code
    }
}
