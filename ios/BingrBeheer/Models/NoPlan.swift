import Foundation

/// Build 58: accounts zonder plan. Zelfde contract als supabase/functions/admin/noplan.ts en de tab Zonder plan van het
/// web-dashboard (acties no_plan_overview en no_plan_set_deletion). Alleen aantallen, stage en tijd: nooit adressen of account-id's.
struct NoPlanOverview {
    struct Event: Identifiable {
        let id: Int
        let stage: String
        let at: Date
        var title: String { NoPlanOverview.stageNames[stage] ?? stage }
    }

    var deletionEnabled = false
    var waitingMail1 = 0
    var mail1Sent = 0
    var mail2Sent = 0
    var deletable = 0
    var deleted = 0
    var hoursMail1 = 24
    var hoursMail2 = 40
    var hoursDelete = 48
    var recent: [Event] = []

    static let stageNames: [String: String] = ["mail1": "Mail 1 verstuurd", "mail2": "Mail 2 verstuurd", "deleted": "Account verwijderd"]

    init(_ j: JSON) {
        deletionEnabled = j["deletion_enabled"].bool ?? false
        let c = j["counts"]
        waitingMail1 = c["waiting_mail1"].int ?? 0
        mail1Sent = c["mail1_sent"].int ?? 0
        mail2Sent = c["mail2_sent"].int ?? 0
        deletable = c["deletable"].int ?? 0
        deleted = c["deleted"].int ?? 0
        let h = j["hours"]
        hoursMail1 = h["mail1"].int ?? 24
        hoursMail2 = h["mail2"].int ?? 40
        hoursDelete = h["delete"].int ?? 48
        var out: [Event] = []
        for (i, e) in j["recent"].array.enumerated() {
            if let stage = e["stage"].string, let at = e["at"].date { out.append(Event(id: i, stage: stage, at: at)) }
        }
        recent = out
    }

    var stateText: String { deletionEnabled ? "Verwijderen aan" : "Verwijderen uit (dry-run)" }

    var explanation: String {
        let rule = "Een account dat een plan nodig heeft maar er geen heeft, krijgt na \(hoursMail1) uur mail 1, na \(hoursMail2) uur mail 2 en wordt na \(hoursDelete) uur verwijderd."
        return rule + (deletionEnabled
            ? " Verwijderen staat AAN: accounts die verwijderklaar zijn worden echt verwijderd."
            : " Verwijderen staat UIT: de mails gaan wel, maar er wordt niets verwijderd; verwijderklaar telt alleen wie het zou treffen.")
    }
}
