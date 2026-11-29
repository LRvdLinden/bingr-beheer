import SwiftUI

/// Build 58: accounts zonder plan, zoals de tab Zonder plan van het web-dashboard: aantallen per stap (wacht op mail 1, mail 1,
/// mail 2, verwijderklaar, verwijderd), de schakelaar Verwijderen na 48 uur (standaard uit = dry-run; aanzetten is onomkeerbaar en
/// vraagt een bevestiging; elke wijziging komt in het logboek) en de recente verzendingen. Acties no_plan_overview en
/// no_plan_set_deletion. Alleen aantallen, stage en tijd.
struct NoPlanView: View {
    @Environment(Session.self) private var session
    @State private var overview: NoPlanOverview?
    @State private var loadError: String?
    @State private var busy = false
    @State private var confirmShown = false

    var body: some View {
        Form {
            if let o = overview {
                stateSection(o)
                countsSection(o)
                deleteSection(o)
                recentSection(o)
            } else if let loadError {
                Text(loadError).foregroundStyle(Color.warn)
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Zonder plan")
        .environment(\.timeZone, Fmt.amsterdam)
        .task { await load() }
        .refreshable { await load() }
        .alert("Verwijderen na 48 uur aanzetten?", isPresented: $confirmShown) {
            Button("Aanzetten", role: .destructive) { Task { await setDeletion(true, confirm: true) } }
            Button("Annuleren", role: .cancel) {}
        } message: {
            Text("Accounts zonder plan worden na 48 uur echt verwijderd. Dat kan niet ongedaan worden gemaakt. Het geldt ook voor accounts die nu al verwijderklaar zijn. Controleer eerst het aantal Verwijderklaar.")
        }
    }

    private func stateSection(_ o: NoPlanOverview) -> some View {
        Section {
            HStack {
                Text("Stand")
                Spacer()
                Chip(text: o.stateText, tone: o.deletionEnabled ? .bad : .neutral)
            }
            Text(o.explanation).font(.footnote).foregroundStyle(Color.textDim)
        } header: {
            Text("Stand")
        }
    }

    private func countsSection(_ o: NoPlanOverview) -> some View {
        Section {
            LabeledContent("Wacht op mail 1", value: Fmt.num(o.waitingMail1))
            LabeledContent("Mail 1 verstuurd", value: Fmt.num(o.mail1Sent))
            LabeledContent("Mail 2 verstuurd", value: Fmt.num(o.mail2Sent))
            LabeledContent("Verwijderklaar", value: Fmt.num(o.deletable))
            LabeledContent("Verwijderd", value: Fmt.num(o.deleted))
        } header: {
            Text("Aantallen")
        } footer: {
            Text("Mail 1 na \(o.hoursMail1) uur, mail 2 na \(o.hoursMail2) uur, verwijderen na \(o.hoursDelete) uur zonder plan. Alleen totalen, geen gegevens per persoon.")
        }
    }

    private func deleteSection(_ o: NoPlanOverview) -> some View {
        Section {
            Toggle(isOn: Binding(get: { o.deletionEnabled }, set: { want in
                if want { confirmShown = true } else { Task { await setDeletion(false, confirm: false) } }
            })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Verwijderen na 48 uur")
                    Text("Standaard uit. Aan = accounts zonder plan worden na 48 uur echt en onomkeerbaar verwijderd. Uit = alleen de mails (dry-run). Elke wijziging komt in het logboek.")
                        .font(.caption).foregroundStyle(Color.textDim)
                }
            }
            .tint(.bingrRed)
            .disabled(busy)
        } header: {
            Text("Verwijderen")
        }
    }

    private func recentSection(_ o: NoPlanOverview) -> some View {
        Section {
            if o.recent.isEmpty {
                Text("Nog geen verzendingen of verwijderingen.").foregroundStyle(Color.textDim)
            } else {
                ForEach(o.recent) { e in
                    LabeledContent(e.title, value: Fmt.dateTimeNL(e.at))
                }
            }
        } header: {
            Text("Recent")
        } footer: {
            Text("Laatste verzendingen en verwijderingen, alleen stage en tijd (geen adressen of accounts).")
        }
    }

    private func load() async {
        do {
            overview = NoPlanOverview(try await session.call("no_plan_overview"))
            loadError = nil
        } catch {
            if (error as? APIError)?.code != "auth" { loadError = error.localizedDescription }
        }
    }

    private func setDeletion(_ on: Bool, confirm: Bool) async {
        busy = true
        defer { busy = false }
        do {
            try await session.call("no_plan_set_deletion", ["enabled": on, "confirm": confirm ? true : nil])
            session.show(on ? "Verwijderen na 48 uur staat AAN." : "Verwijderen staat uit (dry-run).")
        } catch {
            if (error as? APIError)?.code != "auth" { session.show(error.localizedDescription, bad: true) }
        }
        await load()
    }
}
