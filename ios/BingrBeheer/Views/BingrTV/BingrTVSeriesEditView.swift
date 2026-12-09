import SwiftUI

/// Serie opvoeren of bewerken (build 228; `bingrtv_series_save` / `bingrtv_series_delete` / `bingrtv_check` van de functie admin).
/// Een serie bundelt video's als afleveringen. Plak volledige adressen van bingrtv.bingr.online.
struct BingrTVSeriesEditView: View {
    let series: BingrTVSeries?
    let onSaved: () async -> Void

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var details = ""
    @State private var cover = ""
    @State private var poster = ""
    @State private var visible = true
    @State private var sortText = "100"
    @State private var error = ""
    @State private var saving = false
    @State private var checking = false
    @State private var check: BingrTVCheck?
    @State private var confirmDelete = false

    private var isNew: Bool { series == nil }

    var body: some View {
        Form {
            Section {
                TextField("Titel", text: $title)
                TextField("Beschrijving (optioneel)", text: $details, axis: .vertical).lineLimit(2...6)
            } header: { Text("Serie") }
            Section {
                linkField("Cover-URL (16:9, jpg, png of webp)", text: $cover)
                linkField("Poster-URL (2:3, optioneel)", text: $poster)
            } header: {
                Text("Bestanden")
            } footer: {
                Text("Volledige adressen van bingrtv.bingr.online. Series toont de poster (2:3) als die er is, anders de cover.")
            }
            Section {
                Button { Task { await runCheck() } } label: {
                    HStack {
                        Text("Controleer links")
                        if checking { Spacer(); ProgressView() }
                    }
                }
                .disabled(checking || cover.trimmed.isEmpty)
                if let c = check {
                    checkRow("Cover", c.seriesCover)
                    if !poster.trimmed.isEmpty { checkRow("Poster", c.seriesPoster) }
                }
            }
            Section {
                Toggle("Zichtbaar in de apps", isOn: $visible)
                HStack {
                    Text("Volgorde")
                    Spacer()
                    TextField("100", text: $sortText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 100)
                }
            } footer: {
                Text("Uit = de serie staat niet in Series; de video's blijven wel in Live TV als dat is aangevinkt. Laagste volgorde staat bovenaan.")
            }
            if !error.isEmpty {
                Section { Text(error).foregroundStyle(Color.warn) }
            }
            if let s = series {
                Section {
                    Button("Serie verwijderen", role: .destructive) { confirmDelete = true }
                } footer: {
                    Text("Verwijdert alleen de serie. De \(s.episodes) video's erin blijven bestaan als losse video's.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .screenBackground()
        .navigationTitle(isNew ? String(localized: "Serie opvoeren") : String(localized: "Serie bewerken"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Annuleren") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(isNew ? String(localized: "Opvoeren") : String(localized: "Opslaan")) { Task { await save() } }.disabled(saving)
            }
        }
        .confirmationDialog(String(localized: "Serie \"\(series?.title ?? "")\" verwijderen? De video's blijven bestaan als losse video's."), isPresented: $confirmDelete,
                            titleVisibility: .visible) {
            Button("Serie verwijderen", role: .destructive) { Task { await delete() } }
        }
        .onAppear(perform: fill)
    }

    private func linkField(_ placeholder: LocalizedStringKey, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }

    private func checkRow(_ label: LocalizedStringKey, _ r: BingrTVFileCheck?) -> some View {
        HStack {
            Text(label)
            Spacer()
            if let r {
                Chip(text: r.text, tone: r.ok ? .good : .bad)
            } else {
                Text("—").foregroundStyle(Color.textDim)
            }
        }
    }

    private func fill() {
        guard let s = series else { return }
        title = s.title
        details = s.description
        cover = s.cover
        poster = s.poster ?? ""
        visible = s.visible
        sortText = String(s.sort)
    }

    private func runCheck() async {
        checking = true
        defer { checking = false }
        do {
            let j = try await session.call("bingrtv_check", [
                "seriesCover": cover.trimmed,
                "seriesPoster": poster.trimmed.isEmpty ? nil : poster.trimmed,
            ])
            check = BingrTVCheck(j)
            error = ""
        } catch let e as APIError {
            if e.code != "auth" { error = e.errorDescription ?? "" }
        } catch {}
    }

    private func save() async {
        guard !title.trimmed.isEmpty else { error = APIError.text("bingrtv_title_missing"); return }
        guard !cover.trimmed.isEmpty else { error = APIError.text("bad_cover"); return }
        guard let sort = Int(sortText.trimmed), (0...100000).contains(sort) else { error = APIError.text("bingrtv_bad_sort"); return }
        let params: [String: Any?] = [
            "id": series?.id, "title": title.trimmed, "description": details.trimmed,
            "cover": cover.trimmed,
            // leeg = geen poster (Series gebruikt dan de cover)
            "poster": poster.trimmed.isEmpty ? NSNull() : poster.trimmed,
            "visible": visible, "sort": sort,
        ]
        saving = true
        defer { saving = false }
        do {
            try await session.call("bingrtv_series_save", params)
            session.show(isNew ? String(localized: "Serie opgevoerd.") : String(localized: "Serie opgeslagen."))
            await onSaved()
            dismiss()
        } catch let e as APIError {
            if e.code != "auth" { error = e.errorDescription ?? "" }
        } catch {}
    }

    private func delete() async {
        guard let s = series else { return }
        do {
            try await session.call("bingrtv_series_delete", ["id": s.id])
            session.show(String(localized: "Serie verwijderd; de video's zijn los."))
            await onSaved()
            dismiss()
        } catch let e as APIError {
            if e.code != "auth" { error = e.errorDescription ?? "" }
        } catch {}
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
