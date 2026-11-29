import Foundation

/// Build 59: verplichte update. Zelfde contract als supabase/functions/admin/appupdate.ts en de tab App-update van het
/// web-dashboard (acties app_update, app_update_set en app_update_old_push). Alleen instellingen en aantallen.
struct AppUpdateSetting: Equatable {
    var enabled = false
    var minBuild = 0
    var url = ""

    init() {}
    init(_ j: JSON) {
        enabled = j["enabled"].bool ?? false
        minBuild = j["min_build"].int ?? 0
        url = j["url"].string ?? ""
    }
}

struct AppUpdateOverview {
    /// "apple" (iOS, iPadOS, tvOS, macOS) en "android" (Android, Android TV).
    var settings: [String: AppUpdateSetting] = ["apple": AppUpdateSetting(), "android": AppUpdateSetting()]
    var defaultURL: [String: String] = [:]
    /// Nieuwste bekende build per groep (uit de versies bij Downloads); nil = onbekend.
    var latest: [String: Int] = [:]

    static let groups: [(id: String, title: String, hint: String, target: String)] = [
        ("apple", "Apple", "iPhone, iPad, Apple TV en Mac", "de App Store"),
        ("android", "Android", "Telefoons, tablets en Android TV", "de APK-download"),
    ]

    init(_ j: JSON) {
        for g in ["apple", "android"] {
            settings[g] = AppUpdateSetting(j[g])
            defaultURL[g] = j["defaults"][g].string ?? ""
            if let n = j["latest"][g].int, n > 0 { latest[g] = n }
        }
    }
}

struct OldBuildsCount {
    var devices: Int?
    var titleNL = ""

    init(_ j: JSON) {
        devices = j["devices"].int
        titleNL = j["template"]["title_nl"].string ?? ""
    }
}
