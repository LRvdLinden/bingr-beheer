import Charts
import SwiftUI

/// Tab BingrTV (build 226): de eigen video's van Bingr opvoeren (titel, mp4-URL, cover-URL, optioneel 1080p-URL, beschrijving,
/// zichtbaar, volgorde), bewerken, verbergen en verwijderen, met daaronder de bekijkcijfers. Zelfde gegevens als de tab
/// BingrTV van het web-dashboard (acties `bingrtv_list` en `bingrtv_stats`).
struct BingrTVView: View {
    @Environment(Session.self) private var session
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage("bingrtvPeriod") private var periodRaw = BingrTVPeriod.d30.rawValue
    @State private var list: BingrTVList?
    @State private var stats: BingrTVStats?
    @State private var error: String?
    @State private var statsError: String?
    @State private var editing: EditTarget?
    @State private var editingSeries: SeriesTarget?

    struct EditTarget: Identifiable {
        let id = UUID()
        let item: BingrTVItem?
    }

    struct SeriesTarget: Identifiable {
        let id = UUID()
        let series: BingrTVSeries?
    }

    private var period: BingrTVPeriod { BingrTVPeriod(rawValue: periodRaw) ?? .d30 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let error { NoticeBanner(text: error) }
                seriesCard
                itemsCard
                analytics
            }
            .padding(16)
        }
        .screenBackground()
        .navigationTitle("BingrTV")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { editing = EditTarget(item: nil) } label: { Label("Video opvoeren", systemImage: "film") }
                    Button { editingSeries = SeriesTarget(series: nil) } label: { Label("Serie opvoeren", systemImage: "rectangle.stack") }
                } label: { Label("Opvoeren", systemImage: "plus") }
            }
        }
        .sheet(item: $editing) { t in
            NavigationStack {
                BingrTVEditView(item: t.item, series: list?.series ?? []) { await loadList() }
            }
        }
        .sheet(item: $editingSeries) { t in
            NavigationStack {
                BingrTVSeriesEditView(series: t.series) { await loadList() }
            }
        }
        .refreshableCommand { await loadList(); await loadStats() }
        .task { await loadList() }
        .task(id: periodRaw) { await loadStats() }
    }

    // MARK: series met afleveringen (build 229)

    /// Afleveringen van een serie, gesorteerd op seizoen, aflevering en volgorde.
    private func episodes(of s: BingrTVSeries, in l: BingrTVList) -> [BingrTVItem] {
        l.items.filter { $0.seriesId == s.id }.sorted { a, b in
            if a.season != b.season { return a.season < b.season }
            if a.episode != b.episode { return a.episode < b.episode }
            return a.sort < b.sort
        }
    }

    /// Losse video's: zonder serie, of met een serie die niet (meer) bestaat.
    private func looseItems(in l: BingrTVList) -> [BingrTVItem] {
        let ids = Set(l.series.map { $0.id })
        return l.items.filter { it in
            guard let sid = it.seriesId else { return true }
            return !ids.contains(sid)
        }
    }

    private var seriesCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardHeader(title: String(localized: "Series"), subtitle: String(localized: "Per serie poster en cover, met de afleveringen eronder; tik om te bewerken"))
            if let l = list {
                if l.series.isEmpty {
                    EmptyText(text: String(localized: "Nog geen series. Tik op + om er een op te voeren."))
                }
                ForEach(l.series) { x in
                    seriesBlock(x, in: l)
                    if x.id != l.series.last?.id { Divider().overlay(Color.white.opacity(0.08)) }
                }
            } else if error == nil {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .card()
    }

    private func seriesBlock(_ x: BingrTVSeries, in l: BingrTVList) -> some View {
        let eps = episodes(of: x, in: l)
        return VStack(alignment: .leading, spacing: 12) {
            Button { editingSeries = SeriesTarget(series: x) } label: { seriesHead(x) }
                .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 12) {
                if eps.isEmpty {
                    Text("Nog geen afleveringen. Verplaats een video hierheen via Wijzig.")
                        .font(.caption).foregroundStyle(Color.textDim)
                }
                ForEach(eps) { it in
                    Button { editing = EditTarget(item: it) } label: { videoRow(it, inSeries: true, artHeight: 54) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.leading, 14)
            .overlay(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.12)).frame(width: 2)
            }
        }
        .opacity(x.visible ? 1 : 0.65)
    }

    private func seriesHead(_ x: BingrTVSeries) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            BingrTVArt(posterURL: x.posterView, coverURL: x.coverView, height: 108)
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(x.title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                    if !x.description.isEmpty {
                        Text(x.description).font(.caption).foregroundStyle(Color.textSecondary).lineLimit(3).multilineTextAlignment(.leading)
                    }
                    HStack(spacing: 6) {
                        Chip(text: x.visible ? String(localized: "Zichtbaar") : String(localized: "Verborgen"), tone: x.visible ? .good : .warn)
                        Chip(text: Fmt.plural(x.episodes, String(localized: "aflevering"), String(localized: "afleveringen")))
                    }
                    Text("volgorde \(x.sort)").font(.caption).foregroundStyle(Color.textDim)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.textDim)
            }
        }
        .contentShape(Rectangle())
    }

    // MARK: losse video's

    private var itemsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(title: String(localized: "Losse video's"), subtitle: String(localized: "Video's die niet in een serie zitten; per video kies je Live TV, Series of beide"))
            if let l = list {
                let loose = looseItems(in: l)
                if loose.isEmpty {
                    EmptyText(text: l.items.isEmpty ? String(localized: "Nog geen video's. Tik op + om er een op te voeren.") : String(localized: "Alle video's zitten in een serie."))
                }
                ForEach(loose) { it in
                    Button { editing = EditTarget(item: it) } label: { videoRow(it, inSeries: false, artHeight: 72) }
                        .buttonStyle(.plain)
                    if it.id != loose.last?.id { Divider().overlay(Color.white.opacity(0.08)) }
                }
            } else if error == nil {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .card()
    }

    /// Rij van een video: poster en cover (naast de tekst op iPad, erboven op iPhone) en de gegevens.
    @ViewBuilder private func videoRow(_ it: BingrTVItem, inSeries: Bool, artHeight: CGFloat) -> some View {
        if sizeClass == .regular {
            HStack(alignment: .top, spacing: 12) {
                BingrTVArt(posterURL: it.posterView, coverURL: it.coverView, height: artHeight, captions: false)
                videoText(it, inSeries: inSeries)
            }
            .contentShape(Rectangle())
        } else {
            VStack(alignment: .leading, spacing: 8) {
                BingrTVArt(posterURL: it.posterView, coverURL: it.coverView, height: artHeight, captions: false)
                videoText(it, inSeries: inSeries)
            }
            .contentShape(Rectangle())
        }
    }

    private func videoText(_ it: BingrTVItem, inSeries: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                if inSeries {
                    Text(verbatim: "S\(it.season) E\(it.episode)").font(.caption.weight(.bold)).foregroundStyle(Color.bingrRed)
                }
                Text(it.title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                if !it.description.isEmpty {
                    Text(it.description).font(.caption).foregroundStyle(Color.textSecondary).lineLimit(2).multilineTextAlignment(.leading)
                }
                HStack(spacing: 6) {
                    Chip(text: it.visible ? String(localized: "Zichtbaar") : String(localized: "Verborgen"), tone: it.visible ? .good : .warn)
                    Chip(text: placementText(it))
                    if it.videoHd != nil { Chip(text: "1080p") }
                    if !inSeries { Chip(text: it.seriesId == nil ? String(localized: "Losse video") : String(localized: "Onbekende serie")) }
                }
                Text("\(Fmt.plural(it.plays, String(localized: "sessie"), String(localized: "sessies"))) · \(Fmt.duration(seconds: it.seconds)) · volgorde \(it.sort)")
                    .font(.caption).foregroundStyle(Color.textDim)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.textDim)
        }
        .opacity(it.visible ? 1 : 0.65)
    }

    private func placementText(_ it: BingrTVItem) -> String {
        it.placement.label
    }

    // MARK: analytics

    @ViewBuilder private var analytics: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(title: String(localized: "Bekijkcijfers"), subtitle: String(localized: "Anoniem per afspeelsessie; geen account, e-mail of IP"))
            Picker("Periode", selection: $periodRaw) {
                ForEach(BingrTVPeriod.allCases) { p in Text(p.title).tag(p.rawValue) }
            }
            .pickerStyle(.segmented)
            if let statsError { NoticeBanner(text: statsError) }
        }
        .card()
        if let s = stats {
            let cols = [GridItem(.adaptive(minimum: sizeClass == .regular ? 200 : 150), spacing: 12)]
            LazyVGrid(columns: cols, spacing: 12) {
                KPITile(label: String(localized: "Kijktijd"), value: Fmt.duration(seconds: s.seconds), hint: hours(s.seconds))
                KPITile(label: String(localized: "Sessies"), value: Fmt.num(s.sessions), hint: String(localized: "\(Fmt.num(s.items)) video's bekeken"))
                KPITile(label: String(localized: "Apparaattypes"), value: Fmt.num(s.devices), hint: period.title)
                KPITile(label: String(localized: "Gemiddeld"), value: Fmt.duration(seconds: s.sessions > 0 ? s.seconds / s.sessions : 0), hint: String(localized: "per sessie"))
            }
            dayCard(s)
            splitCard(String(localized: "Per scherm"), rows: s.bySurface.map { BingrTVSplit.relabeled($0, BingrTVLabels.surface($0.label)) })
            splitCard(String(localized: "Per platform"), rows: s.byPlatform.map { BingrTVSplit.relabeled($0, Labels.platform($0.label)) })
            splitCard(String(localized: "Per apparaat"), rows: s.byDevice, note: String(localized: "Top 25"))
            itemSplitCard(s)
        }
    }

    private func hours(_ seconds: Int) -> String {
        let h = Double(seconds) / 3600
        return String(localized: "\(h.formatted(.number.precision(.fractionLength(0...1)).locale(Fmt.nl))) uur totaal")
    }

    private func dayCard(_ s: BingrTVStats) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(title: String(localized: "Per dag"), subtitle: String(localized: "Kijktijd in minuten"))
            if s.byDay.count < 1 {
                EmptyText(text: String(localized: "Nog geen gegevens."))
            } else {
                Chart(s.byDay) { d in
                    BarMark(x: .value("Dag", d.date ?? Date(), unit: .day), y: .value("Minuten", Double(d.seconds) / 60))
                        .foregroundStyle(Color.bingrRed)
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine().foregroundStyle(Color.white.opacity(0.08))
                        AxisValueLabel()
                    }
                }
                .frame(height: 180)
            }
        }
        .card()
    }

    private func splitCard(_ title: String, rows: [BingrTVSplit], note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(title: title, subtitle: note ?? String(localized: "Kijktijd in minuten, tussen haakjes het aantal sessies"))
            HBarList(rows: rows.map {
                HBarList.Row(label: $0.label, detail: String(localized: "\(Fmt.num($0.sessions))×"), value: Int((Double($0.seconds) / 60).rounded()))
            })
        }
        .card()
    }

    /// Videotitel, met de serie erachter als de video een aflevering is.
    private static func itemLabel(_ r: BingrTVSplit) -> String {
        guard let st = r.seriesTitle else { return r.label }
        return "\(r.label) (\(st))"
    }

    private func itemSplitCard(_ s: BingrTVStats) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHeader(title: String(localized: "Per video"), subtitle: String(localized: "Kijktijd in minuten; sessies in Live TV en Series"))
            HBarList(rows: s.byItem.map {
                HBarList.Row(label: Self.itemLabel($0), detail: String(localized: "\(Fmt.num($0.live)) live · \(Fmt.num($0.series)) series"),
                             value: Int((Double($0.seconds) / 60).rounded()))
            })
        }
        .card()
    }

    // MARK: laden

    private func loadList() async {
        do {
            let j = try await session.call("bingrtv_list")
            list = BingrTVList(j)
            error = nil
        } catch {
            if !(error is CancellationError) { self.error = Self.message(error) }
        }
    }

    private func loadStats() async {
        do {
            let j = try await session.call("bingrtv_stats", ["days": period.rawValue])
            stats = BingrTVStats(j)
            statsError = nil
        } catch {
            if !(error is CancellationError) { self.statsError = Self.message(error) }
        }
    }

    private static func message(_ e: Error) -> String {
        if let a = e as? APIError {
            if a.code == "unknown_action" { return String(localized: "De server kent BingrTV nog niet (workflow Admin-functie in bingr-beheer draaien).") }
            return a.errorDescription ?? APIError.text("server_error")
        }
        return APIError.text("server_error")
    }
}
