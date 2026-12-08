import SwiftUI

/// Video opvoeren of bewerken (`bingrtv_save` / `bingrtv_delete` / `bingrtv_check` van de functie admin).
/// Plak volledige adressen van bingrtv.bingr.online; de server haalt er het pad uit en bewaart alleen dat.
struct BingrTVEditView: View {
    let item: BingrTVItem?
    let onSaved: () async -> Void

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var video = ""
    @State private var cover = ""
    @State private var videoHd = ""
    @State private var poster = ""
    @State private var details = ""
    @State private var visible = true
    @State private var sortText = "100"
    @State private var error = ""
    @State private var saving = false
    @State private var checking = false
    @State private var check: BingrTVCheck?
    @State private var confirmDelete = false

    private var isNew: Bool { item == nil }

    var body: some View {
        Form {
            Section {
                TextField("Titel", text: $title)
                TextField("Beschrijving (optioneel)", text: $details, axis: .vertical).lineLimit(2...6)
            } header: { Text("Video") }
            Section {
                linkField("mp4-URL (hoogste kwaliteit, 4K)", text: $video)
                linkField("Cover-URL (jpg, png of webp)", text: $cover)
                linkField("1080p-mp4-URL (optioneel)", text: $videoHd)
                linkField("Poster-URL (2:3, optioneel)", text: $poster)
            } header: {
                Text("Bestanden")
            } footer: {
                Text("Volledige adressen van bingrtv.bingr.online. Apple TV HD, oudere Apple TV's en lichte modus gebruiken de 1080p-versie als die er is. Series toont de poster (2:3) als die er is, anders de cover; Live TV gebruikt altijd de cover.")
            }
            Section {
                Button { Task { await runCheck() } } label: {
                    HStack {
                        Text("Controleer links")
                        if checking { Spacer(); ProgressView() }
                    }
                }
                .disabled(checking || video.trimmed.isEmpty || cover.trimmed.isEmpty)
                if let c = check {
                    checkRow("mp4", c.video)
                    checkRow("Cover", c.cover)
                    if !videoHd.trimmed.isEmpty { checkRow("1080p", c.videoHd) }
                    if !poster.trimmed.isEmpty { checkRow("Poster", c.poster) }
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
                Text("Laagste volgorde staat bovenaan. Verborgen video's blijven bewaard maar verdwijnen uit Live TV en Series.")
            }
            if !error.isEmpty {
                Section { Text(error).foregroundStyle(Color.warn) }
            }
            if !isNew {
                Section {
                    Button("Verwijderen", role: .destructive) { confirmDelete = true }
                } footer: {
                    Text("Verwijdert de video en zijn bekijkcijfers. De bestanden op de hosting blijven staan.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .screenBackground()
        .navigationTitle(isNew ? String(localized: "Video opvoeren") : String(localized: "Video bewerken"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Annuleren") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(isNew ? String(localized: "Opvoeren") : String(localized: "Opslaan")) { Task { await save() } }.disabled(saving)
            }
        }
        .confirmationDialog(String(localized: "Video \"\(item?.title ?? "")\" en zijn bekijkcijfers verwijderen?"), isPresented: $confirmDelete,
                            titleVisibility: .visible) {
            Button("Verwijderen", role: .destructive) { Task { await delete() } }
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
        guard let it = item else { return }
        title = it.title
        details = it.description
        video = it.video
        cover = it.cover
        videoHd = it.videoHd ?? ""
        poster = it.poster ?? ""
        visible = it.visible
        sortText = String(it.sort)
    }

    private func runCheck() async {
        checking = true
        defer { checking = false }
        do {
            let j = try await session.call("bingrtv_check", [
                "video": video.trimmed, "cover": cover.trimmed,
                "videoHd": videoHd.trimmed.isEmpty ? nil : videoHd.trimmed,
                "poster": poster.trimmed.isEmpty ? nil : poster.trimmed,
            ])
            check = BingrTVCheck(j)
            error = ""
        } catch let e as APIError {
            if e.code != "auth" { error = e.errorDescription ?? "" }
        } catch {}
    }

    private func save() async {
        guard !title.trimmed.isEmpty else { error = APIError.text("bingrtv_title_missing"); return }
        guard !video.trimmed.isEmpty, !cover.trimmed.isEmpty else { error = APIError.text("bingrtv_links_missing"); return }
        guard let sort = Int(sortText.trimmed), (0...100000).contains(sort) else { error = APIError.text("bingrtv_bad_sort"); return }
        let params: [String: Any?] = [
            "id": item?.id, "title": title.trimmed, "description": details.trimmed,
            "video": video.trimmed, "cover": cover.trimmed,
            // leeg = geen 1080p-variant (null)
            "videoHd": videoHd.trimmed.isEmpty ? NSNull() : videoHd.trimmed,
            // leeg = geen poster (Series gebruikt dan de cover)
            "poster": poster.trimmed.isEmpty ? NSNull() : poster.trimmed,
            "visible": visible, "sort": sort,
        ]
        saving = true
        defer { saving = false }
        do {
            try await session.call("bingrtv_save", params)
            session.show(isNew ? String(localized: "Video opgevoerd.") : String(localized: "Video opgeslagen."))
            await onSaved()
            dismiss()
        } catch let e as APIError {
            if e.code != "auth" { error = e.errorDescription ?? "" }
        } catch {}
    }

    private func delete() async {
        guard let it = item else { return }
        do {
            try await session.call("bingrtv_delete", ["id": it.id])
            session.show(String(localized: "Video verwijderd."))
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
