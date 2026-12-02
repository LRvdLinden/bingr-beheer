import SwiftUI

/// Kaart "Automatische releasemelding" (tab Downloads, zoals op het web): status per platform (iOS, tvOS, Android) en de
/// kill-switch. Acties `release_auto` / `release_auto_set` (app_settings.release_auto). De melding zelf draait op de server
/// (cron elke 15 minuten): Apple pas als iOS én tvOS Ready zijn voor dezelfde versie en build, Android bij een nieuwere APK.
struct ReleaseAutoCard: View {
    @Environment(Session.self) private var session
    @State private var view: JSON?
    @State private var loadError: String?
    @State private var saving = false
    @State private var askOff = false

    private static let states: [String: String] = [
        "READY_FOR_SALE": "Ready for Sale", "READY_FOR_DISTRIBUTION": "Ready for Distribution", "IN_REVIEW": "In review",
        "WAITING_FOR_REVIEW": "Wacht op review", "PREPARE_FOR_SUBMISSION": "In voorbereiding", "PENDING_DEVELOPER_RELEASE": "Wacht op release",
        "PENDING_APPLE_RELEASE": "Wacht op Apple", "REJECTED": "Afgewezen", "DEVELOPER_REJECTED": "Ingetrokken",
        "PROCESSING_FOR_APP_STORE": "Wordt verwerkt", "ACCEPTED": "Goedgekeurd", "READY_FOR_REVIEW": "Klaar voor review",
    ]
    private static let waits: [String: String] = [
        "ios": "Wacht op iOS", "tvos": "Wacht op tvOS", "geen_van_beide": "Wacht op iOS en tvOS",
        "versie_verschilt": "iOS en tvOS staan op een andere versie", "build_verschilt": "iOS en tvOS hebben een ander buildnummer",
        "build_onbekend": "Buildnummer nog niet op te halen", "apple_onbekend": "Apple (App Store Connect) niet bereikbaar of niet gekoppeld",
        "onbekend": "Onbekend",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(title: "Automatische releasemelding",
                       subtitle: "Zodra een nieuwe versie klaar staat, gaat er vanzelf een pushmelding naar gebruikers met een oudere build. Apple: pas als iOS én tvOS allebei Ready for Distribution zijn voor dezelfde versie en hetzelfde buildnummer. Android: zodra er een nieuwere APK bij Downloads staat. Elke 15 minuten gecontroleerd; tussen 22:00 en 08:00 wacht het tot de ochtend.")
            if let view {
                let enabled = view["enabled"].bool != false
                Text(status(view, enabled)).font(.subheadline.weight(.semibold))
                Text("Apple").font(.caption.weight(.bold)).foregroundStyle(Color.textSecondary)
                platform("iOS", view["apple"]["ios"])
                platform("tvOS", view["apple"]["tvos"])
                Text(appleLine(view)).font(.caption).foregroundStyle(Color.textDim)
                Text("Android").font(.caption.weight(.bold)).foregroundStyle(Color.textSecondary)
                Text(androidLine(view)).font(.caption).foregroundStyle(Color.textDim)
                Button {
                    if enabled { askOff = true } else { Task { await set(true) } }
                } label: {
                    if saving { ProgressView() } else { Text(enabled ? "Automatische melding uitzetten" : "Automatische melding aanzetten").fontWeight(.semibold) }
                }
                .buttonStyle(.borderedProminent)
                .tint(enabled ? Color.bingrRed : Color.accentColor)
                .disabled(saving)
            } else if let loadError {
                NoticeBanner(text: loadError)
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .card()
        .task { if view == nil { await load() } }
        .confirmationDialog("Automatische releasemelding uitzetten?", isPresented: $askOff, titleVisibility: .visible) {
            Button("Uitzetten", role: .destructive) { Task { await set(false) } }
            Button("Annuleren", role: .cancel) {}
        } message: {
            Text("Nieuwe versies krijgen dan geen pushmelding meer, tenzij je die zelf verstuurt bij Downloads.")
        }
    }

    private func status(_ v: JSON, _ enabled: Bool) -> String {
        var s = enabled ? "Aan" : "Uit"
        if enabled, v["quiet_now"].bool == true { s += " (nu stille uren: meldingen wachten tot 08:00)" }
        if let at = v["checked_at"].date { s += ". Laatst gecontroleerd \(Fmt.dateTime(at))" }
        return s + "."
    }

    @ViewBuilder private func platform(_ name: String, _ p: JSON) -> some View {
        if p.object == nil {
            Text("\(name): onbekend").font(.callout)
        } else {
            let state = p["state"].text.map { Self.states[$0] ?? $0 } ?? "onbekend"
            let live = p["ready_build"].int.map { "Live: \(p["ready_version"].text ?? "?") (build \($0))" } ?? "Nog niet live"
            Text("\(name): nieuwste versie \(p["version"].text ?? "?"), \(state). \(live)").font(.callout)
        }
    }

    private func last(_ s: JSON) -> String {
        guard let build = s["build"].int else { return "nog niets gemeld" }
        let ver = s["version"].text.flatMap { $0 == "0" ? nil : "\($0) " } ?? ""
        var out = "\(ver)build \(build)"
        if let at = s["at"].date, at.timeIntervalSince1970 > 86_400 { out += ", \(Fmt.dateTime(at))" } else { out += " (vastgelegd bij het inschakelen)" }
        if let d = s["devices"].int { out += ", \(Fmt.num(d)) apparaten" }
        if s["duplicate"].bool == true { out += ", was al verstuurd" }
        return out
    }

    private func appleLine(_ v: JSON) -> String {
        let r = v["apple"]["ready"]
        let head = r["build"].int.map { "Beide Ready: \(r["version"].text ?? "?") (build \($0))." }
            ?? (v["waiting"].text.flatMap { Self.waits[$0] } ?? "Geen nieuwe versie om te melden.")
        return "\(head) Laatst gemeld: \(last(v["apple"]["last"]))."
    }

    private func androidLine(_ v: JSON) -> String {
        let l = v["android"]["latest"]
        let latest = l["build"].int.map { "Nieuwste APK in Downloads: \(l["version"].text ?? "?") (build \($0))" } ?? "Geen APK in Downloads"
        return "\(latest). Laatst gemeld: \(last(v["android"]["last"]))."
    }

    private func load() async {
        do {
            view = try await session.call("release_auto")
            loadError = nil
        } catch {
            if error is CancellationError { return }
            loadError = (error as? APIError)?.errorDescription ?? APIError.text("server_error")
            session.report(error)
        }
    }

    private func set(_ on: Bool) async {
        saving = true
        defer { saving = false }
        do {
            _ = try await session.call("release_auto_set", ["enabled": on])
            session.show(on ? "Automatische releasemelding staat aan." : "Automatische releasemelding staat uit.")
            await load()
        } catch {
            session.report(error)
        }
    }
}
