import SwiftUI

/// Onderdeel App Store: alleen-lezen momentopname van Bingr uit App Store Connect (actie `appstore`, zelfde gegevens als de tab
/// App Store van het web-dashboard): versies en reviewstatus per platform, builds, TestFlight, klantreviews en producten.
/// Er wordt niets aangepast; nooit namen of e-mailadressen van testers of recensenten.
struct AppStoreView: View {
    @Environment(Session.self) private var session
    @State private var data: AppStoreSnapshot?
    @State private var error: String?
    @State private var busy = false

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 12)]

    var body: some View {
        List {
            if let error { NoticeBanner(text: error).listRowBackground(Color.clear) }
            if let d = data {
                if !d.configured {
                    Section { Label("App Store Connect staat niet aan: de GitHub-secrets ontbreken (workflow Backend).", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.tone(.warn)) }
                } else {
                    Section {
                        let bad = d.errors.keys.sorted()
                        if bad.isEmpty {
                            Label("Alles opgehaald · \(d.appName)", systemImage: "checkmark.seal.fill").foregroundStyle(Color.tone(.good))
                        } else {
                            Label("\(bad.count) \(bad.count == 1 ? "onderdeel" : "onderdelen") niet opgehaald", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.tone(.warn))
                            Text(bad.map { "\($0): \(AppStoreSnapshot.errorText(d.errors[$0] ?? ""))" }.joined(separator: " · ")).font(.caption).foregroundStyle(Color.textSecondary)
                        }
                    } footer: { Text("Opgehaald op \(Fmt.dateTime(d.at)). Rechtstreeks uit App Store Connect; er wordt niets aangepast.") }
                    Section {
                        LazyVGrid(columns: columns, spacing: 12) {
                            KPITile(label: "Beoordeling", value: d.reviewAverage.map { String(format: "%.2f ★", $0).replacingOccurrences(of: ".", with: ",") } ?? "—",
                                    hint: d.hasReviews ? "\(Fmt.num(d.reviewTotal)) reviews" : "", small: true)
                            KPITile(label: "In review", value: Fmt.num(d.inReview), hint: "platforms", small: true)
                            KPITile(label: "Nieuwste build", value: d.builds.first?.build ?? "—", hint: "\(Fmt.num(d.buildsTotal)) builds in totaal", small: true)
                            KPITile(label: "Testers", value: d.hasTestflight ? Fmt.num(d.testers) : "—", hint: "\(d.groups.count) groepen", small: true)
                            KPITile(label: "Crashes (TestFlight)", value: d.hasTestflight ? Fmt.num(d.crashTotal) : "—", hint: "ingestuurd door testers", small: true)
                            KPITile(label: "Feedback (TestFlight)", value: d.hasTestflight ? Fmt.num(d.feedbackTotal) : "—", hint: "met schermafbeelding", small: true)
                        }
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    }
                    Section("Versies en review") {
                        if d.platforms.isEmpty { Text("Geen versies.").foregroundStyle(Color.textDim) }
                        ForEach(d.platforms) { p in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text("\(p.platformText) · \(p.version)").font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(AppStoreSnapshot.stateText(p.state)).font(.subheadline)
                                        .foregroundStyle(AppStoreSnapshot.isBad(p.state) ? Color.tone(.bad) : Color.textSecondary)
                                }
                                if let rs = p.reviewState {
                                    Text("Laatste reviewinzending: \(AppStoreSnapshot.stateText(rs)) · \(Fmt.dateTime(p.reviewSubmitted))").font(.caption).foregroundStyle(Color.textSecondary)
                                }
                            }
                        }
                    }
                    Section("Nieuwste builds") {
                        if d.builds.isEmpty { Text("Geen builds.").foregroundStyle(Color.textDim) }
                        ForEach(d.builds.prefix(15)) { b in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Build \(b.build) · \(b.platformText)").font(.subheadline.weight(.semibold))
                                    Text("\(b.version) · \(Fmt.dateTime(b.uploaded))").font(.caption).foregroundStyle(Color.textSecondary)
                                }
                                Spacer()
                                Text(b.expired ? "Verlopen" : AppStoreSnapshot.stateText(b.state)).font(.caption)
                                    .foregroundStyle(AppStoreSnapshot.isBad(b.state) ? Color.tone(.bad) : Color.textSecondary)
                            }
                        }
                    }
                    Section {
                        if d.hasReviews {
                            Text("Gemiddeld \(d.reviewAverage.map { String(format: "%.2f", $0).replacingOccurrences(of: ".", with: ",") } ?? "—") uit de laatste \(Fmt.num(d.reviewSample)) reviews · "
                                 + (0..<5).reversed().map { "\($0 + 1)★ \(Fmt.num(d.distribution[$0]))" }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(Color.textSecondary)
                            if d.reviews.isEmpty { Text("Nog geen reviews.").foregroundStyle(Color.textDim) }
                        } else {
                            Text("Reviews niet opgehaald: \(AppStoreSnapshot.errorText(d.errors["reviews"] ?? "")).").foregroundStyle(Color.textDim)
                        }
                        ForEach(d.reviews) { r in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(String(repeating: "★", count: max(0, min(5, r.rating)))).font(.subheadline).foregroundStyle(Color.tone(.warn))
                                    Spacer()
                                    Text("\(r.territory) · \(Fmt.dateTime(r.created))").font(.caption).foregroundStyle(Color.textSecondary)
                                }
                                if !r.title.isEmpty { Text(r.title).font(.subheadline.weight(.semibold)) }
                                if !r.body.isEmpty { Text(r.body).font(.callout).foregroundStyle(Color.textSecondary) }
                            }
                        }
                    } header: { Text("Klantreviews") }
                    Section {
                        if d.hasTestflight {
                            Text("Testers: \(Fmt.num(d.testers)) · groepen: \(d.groups.isEmpty ? "—" : d.groups.joined(separator: ", "))").font(.caption).foregroundStyle(Color.textSecondary)
                            if d.feedback.isEmpty { Text("Geen crashes of feedback.").foregroundStyle(Color.textDim) }
                        } else {
                            Text("TestFlight niet opgehaald: \(AppStoreSnapshot.errorText(d.errors["testflight"] ?? "")).").foregroundStyle(Color.textDim)
                        }
                        ForEach(d.feedback) { f in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text("\(f.kind) · \(f.device) · \(f.os)").font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(Fmt.dateTime(f.created)).font(.caption).foregroundStyle(Color.textSecondary)
                                }
                                if !f.comment.isEmpty { Text(f.comment).font(.caption).foregroundStyle(Color.textSecondary) }
                            }
                        }
                    } header: { Text("TestFlight: crashes en feedback") }
                    Section("Producten") {
                        if d.products.isEmpty { Text(d.errors["products"] == nil ? "Geen producten." : "Niet opgehaald.").foregroundStyle(Color.textDim) }
                        ForEach(d.products) { p in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.productID).font(.subheadline.weight(.semibold))
                                    Text(p.period == "—" ? p.kind : "\(p.kind) · \(p.period)").font(.caption).foregroundStyle(Color.textSecondary)
                                }
                                Spacer()
                                Text(AppStoreSnapshot.stateText(p.state)).font(.caption)
                                    .foregroundStyle(AppStoreSnapshot.isBad(p.state) ? Color.tone(.bad) : Color.textSecondary)
                            }
                        }
                    }
                    Section {
                        Text("Server-meldingen (V2) ingesteld: \(d.statusURLSet ? "ja (versie \(d.statusURLVersion.isEmpty ? "?" : d.statusURLVersion))" : "nee") · Analytics-aanvraag: \(d.analytics.isEmpty ? "geen" : d.analytics.joined(separator: ", "))")
                            .font(.caption).foregroundStyle(Color.textSecondary)
                    }
                }
            } else if error == nil {
                Section { HStack { ProgressView(); Text("Ophalen…").foregroundStyle(Color.textDim) } }
            }
        }
        .scrollContentBackground(.hidden)
        .screenBackground()
        .navigationTitle("App Store")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await load() } } label: { Label("Vernieuwen", systemImage: "arrow.clockwise") }.disabled(busy)
            }
        }
        .refreshableCommand { await load() }
        .task { if data == nil { await load() } }
    }

    private func load() async {
        if busy { return }
        busy = true
        defer { busy = false }
        do {
            data = AppStoreSnapshot(try await session.call("appstore", [:]))
            error = nil
        } catch {
            if !(error is CancellationError) { self.error = (error as? APIError)?.errorDescription ?? APIError.text("server_error") }
        }
    }
}
