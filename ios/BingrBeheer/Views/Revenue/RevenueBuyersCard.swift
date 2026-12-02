import SwiftUI

/// Blok "Aankopen in deze periode" op de omzetpagina (zoals loadRevBuyers in web/admin.js, actie revenue_accounts): welke accounts
/// kochten in de gekozen periode een abonnement of Lifetime. Nieuwste eerst, hoogstens 200; het e-mailadres is gemaskeerd.
/// Een rij opent het account.
struct RevenueBuyersCard: View {
    @Environment(Session.self) private var session
    /// zelfde periode, offset en modus als de omzetpagina (zonder bucket)
    let params: [String: Any?]
    /// telt op bij Vernieuwen van de omzetpagina
    let revision: Int
    @State private var items: [Buyer] = []
    @State private var total = 0
    @State private var modeText = ""
    @State private var note: String?
    @State private var loaded = false

    struct Buyer: Identifiable {
        let id: Int
        let at: Date?
        let provider: String
        let kind: String
        let status: String
        let test: Bool
        let trial: Bool
        let stopping: Bool
        let amount: Int?
        let currency: String?
        let amountEur: Int?
        let userID: String?
        let email: String?

        init(_ j: JSON, id: Int) {
            self.id = id
            at = j["at"].date
            provider = j["provider"].text ?? ""
            kind = j["kind"].text ?? ""
            status = j["status"].text ?? ""
            test = j["mode"].text == "test"
            trial = j["trial"].bool ?? false
            stopping = j["renews"].bool == false && (j["status"].text == "active")
            amount = j["amount"].int
            currency = j["currency"].text
            amountEur = j["amount_eur"].int
            userID = j["user_id"].text
            email = j["email"].text
        }

        var kindText: String {
            ["month": "Maandabonnement", "half": "Halfjaarabonnement", "year": "Jaarabonnement", "lifetime": "Lifetime"][kind] ?? kind
        }
        var statusText: String {
            ["trialing": "Proef", "active": "Actief", "past_due": "Betaling mislukt", "grace": "Respijt", "canceled": "Opgezegd",
             "expired": "Verlopen", "revoked": "Ingetrokken", "paid": "Betaald"][status] ?? status
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(title: "Aankopen in deze periode", subtitle: subtitle)
            if let note {
                EmptyText(text: note)
            } else if !loaded {
                ProgressView()
            } else if items.isEmpty {
                EmptyText(text: "Geen aankopen in deze periode.")
            } else {
                ForEach(items) { b in
                    if let uid = b.userID {
                        NavigationLink {
                            UserDetailView(userID: uid, fallbackEmail: b.email ?? "")
                        } label: { row(b) }
                            .buttonStyle(.plain)
                    } else {
                        row(b)
                    }
                    if b.id != items.last?.id { Divider().overlay(Color.white.opacity(0.08)) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .task(id: taskKey) { await load() }
    }

    private var taskKey: String {
        let v = ["period", "offset", "mode"].map { k -> String in
            if let x = params[k], let y = x { return "\(y)" }
            return ""
        }
        return "\(revision)|" + v.joined(separator: "|")
    }

    private var subtitle: String? {
        guard loaded, note == nil else { return nil }
        let cut = total > items.count ? ", de nieuwste \(Fmt.num(items.count)) getoond" : ""
        return "\(Fmt.num(total)) \(total == 1 ? "aankoop" : "aankopen")\(modeText.isEmpty ? "" : " (\(modeText))")\(cut). Tik op een rij om het account te openen."
    }

    private func row(_ b: Buyer) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(b.userID == nil ? "Account verwijderd" : (b.email ?? "(account)")).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 8)
                Text(Fmt.money(b.amount, currency: b.currency, eur: b.amountEur)).font(.subheadline.monospacedDigit())
            }
            HStack(spacing: 6) {
                Text(b.kindText).font(.caption)
                if b.trial { Chip(text: "Proef") }
                if b.test { Chip(text: "Test", tone: .warn) }
                Text("· \(b.provider == "apple" ? "Apple" : "Website (Stripe)") · \(b.statusText)\(b.stopping ? " (stopt)" : "")")
                    .font(.caption).foregroundStyle(Color.textSecondary)
            }
            Text(Fmt.dateTime(b.at)).font(.caption2).foregroundStyle(Color.textDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func load() async {
        var p: [String: Any?] = [:]
        for k in ["period", "offset", "mode"] { if let v = params[k] { p[k] = v } }
        do {
            let j = try await session.call("revenue_accounts", p)
            items = j["items"].array.enumerated().map { Buyer($1, id: $0) }
            total = j["total"].int ?? items.count
            let m = j["mode"].text ?? ""
            modeText = ["live": "live", "test": "test", "all": "live en test"][m] ?? m
            note = nil
            loaded = true
        } catch is CancellationError {
        } catch {
            if (error as? APIError)?.code == "auth" { return }
            note = APIError.text((error as? APIError)?.code ?? "server_error")
            loaded = true
        }
    }
}
