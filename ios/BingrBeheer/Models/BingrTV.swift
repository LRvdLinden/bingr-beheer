import Foundation

/// Tab BingrTV (build 226): eigen video's van Bingr (mp4 + cover op bingrtv.bingr.online) die in Live TV en Series verschijnen,
/// met bekijkcijfers. Acties `bingrtv_list` / `bingrtv_save` / `bingrtv_delete` / `bingrtv_check` / `bingrtv_stats` van de
/// functie admin; vormen volgens het contract van build 226. Links zijn volledige URL's zonder handtekening.
struct BingrTVItem: Identifiable, Hashable {
    let id: String
    let title: String
    let description: String
    let video: String
    let cover: String
    let videoHd: String?
    /// optionele 2:3-poster voor Series (URL zonder handtekening)
    let poster: String?
    let visible: Bool
    let sort: Int
    let plays: Int
    let seconds: Int
    let createdAt: Date?

    init(_ j: JSON) {
        id = j["id"].text ?? ""
        title = j["title"].text ?? ""
        description = j["description"].text ?? ""
        video = j["video"].text ?? ""
        cover = j["cover"].text ?? ""
        videoHd = j["videoHd"].text
        poster = j["poster"].text
        visible = j["visible"].bool ?? true
        sort = j["sort"].int ?? 100
        plays = j["plays"].int ?? 0
        seconds = j["seconds"].int ?? 0
        createdAt = j["createdAt"].date
    }
}

struct BingrTVList {
    let items: [BingrTVItem]

    init(_ j: JSON) {
        items = j["items"].array.map(BingrTVItem.init).filter { !$0.id.isEmpty }
    }
}

/// Uitkomst van `bingrtv_check` voor één bestand: `status` is een HTTP-status of een korte tekst van de server.
struct BingrTVFileCheck {
    let status: String
    let bytes: Double?

    init?(_ j: JSON) {
        if j.isNull { return nil }
        if let n = j["status"].int { status = String(n) } else { status = j["status"].text ?? "?" }
        bytes = j["bytes"].double
    }

    var ok: Bool {
        if let n = Int(status) { return (200..<300).contains(n) }
        return ["ok", "reachable"].contains(status.lowercased())
    }

    var text: String {
        let size = bytes.map { " · " + Fmt.bytes($0) } ?? ""
        return ok ? String(localized: "Bereikbaar") + size : String(localized: "Niet bereikbaar (\(status))")
    }
}

struct BingrTVCheck {
    let video: BingrTVFileCheck?
    let cover: BingrTVFileCheck?
    let videoHd: BingrTVFileCheck?
    let poster: BingrTVFileCheck?

    init(_ j: JSON) {
        video = BingrTVFileCheck(j["video"])
        cover = BingrTVFileCheck(j["cover"])
        videoHd = BingrTVFileCheck(j["videoHd"])
        poster = BingrTVFileCheck(j["poster"])
    }
}

/// Rij van een uitsplitsing: sessies en kijktijd (seconden).
struct BingrTVSplit: Identifiable, Hashable {
    let id: String
    let label: String
    let sessions: Int
    let seconds: Int
    let live: Int
    let series: Int

    init(id: String, label: String, sessions: Int, seconds: Int, live: Int, series: Int) {
        self.id = id
        self.label = label
        self.sessions = sessions
        self.seconds = seconds
        self.live = live
        self.series = series
    }

    /// Dezelfde rij met een leesbaar label (platform- of schermnaam).
    static func relabeled(_ r: BingrTVSplit, _ label: String) -> BingrTVSplit {
        BingrTVSplit(id: r.id, label: label, sessions: r.sessions, seconds: r.seconds, live: r.live, series: r.series)
    }

    init(label: String, _ j: JSON) {
        self.label = label.isEmpty ? String(localized: "Onbekend") : label
        id = self.label
        sessions = j["sessions"].int ?? 0
        seconds = j["seconds"].int ?? 0
        live = j["live"].int ?? 0
        series = j["series"].int ?? 0
    }
}

struct BingrTVDay: Identifiable, Hashable {
    var id: String { day }
    let day: String
    let date: Date?
    let sessions: Int
    let seconds: Int

    init(_ j: JSON) {
        day = j["day"].text ?? ""
        date = DateParser.day(day)
        sessions = j["sessions"].int ?? 0
        seconds = j["seconds"].int ?? 0
    }
}

struct BingrTVStats {
    let sessions: Int
    let seconds: Int
    let items: Int
    let devices: Int
    let bySurface: [BingrTVSplit]
    let byPlatform: [BingrTVSplit]
    let byDevice: [BingrTVSplit]
    let byItem: [BingrTVSplit]
    let byDay: [BingrTVDay]

    init(_ j: JSON) {
        let t = j["totals"]
        sessions = t["sessions"].int ?? 0
        seconds = t["seconds"].int ?? 0
        items = t["items"].int ?? 0
        devices = t["devices"].int ?? 0
        bySurface = j["bySurface"].array.map { BingrTVSplit(label: $0["surface"].text ?? "", $0) }
        byPlatform = j["byPlatform"].array.map { BingrTVSplit(label: $0["platform"].text ?? "", $0) }
        byDevice = j["byDevice"].array.map { BingrTVSplit(label: $0["device"].text ?? "", $0) }
        byItem = j["byItem"].array.map { BingrTVSplit(label: $0["title"].text ?? "", $0) }
        byDay = j["byDay"].array.map(BingrTVDay.init).filter { $0.date != nil }.sorted { $0.day < $1.day }
    }
}

enum BingrTVPeriod: Int, CaseIterable, Identifiable {
    case d7 = 7, d30 = 30, d90 = 90, y1 = 365, all = 0

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .d7: return String(localized: "7 dagen")
        case .d30: return String(localized: "30 dagen")
        case .d90: return String(localized: "90 dagen")
        case .y1: return String(localized: "1 jaar")
        case .all: return String(localized: "Alles")
        }
    }
}

enum BingrTVLabels {
    static func surface(_ s: String) -> String {
        switch s {
        case "live": return String(localized: "Live TV")
        case "series": return String(localized: "Series")
        default: return s
        }
    }
}
