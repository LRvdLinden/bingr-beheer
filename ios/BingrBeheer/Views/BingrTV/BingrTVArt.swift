import SwiftUI

/// Voorbeeldafbeelding van BingrTV (build 229): poster 2:3 of cover 16:9 uit een ondertekende voorbeeldlink van de server
/// (`posterView` / `coverView`, 1 uur geldig). Zonder link of bij een fout staat er een placeholder met een korte tekst.
struct BingrTVPic: View {
    enum Kind { case poster, cover }

    let url: String?
    let kind: Kind
    /// Hoogte in punten; de breedte volgt uit de verhouding.
    let height: CGFloat

    private var ratio: CGFloat { kind == .poster ? 2.0 / 3.0 : 16.0 / 9.0 }
    private var width: CGFloat { (height * ratio).rounded() }
    private var missingText: String { kind == .poster ? String(localized: "Geen poster") : String(localized: "Geen cover") }
    private var imageURL: URL? {
        guard let url, !url.isEmpty else { return nil }
        return URL(string: url)
    }

    var body: some View {
        content
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
            .accessibilityLabel(kind == .poster ? String(localized: "Poster 2:3") : String(localized: "Cover 16:9"))
    }

    @ViewBuilder private var content: some View {
        if let imageURL {
            AsyncImage(url: imageURL) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .failure:
                    placeholder(String(localized: "Niet te laden"))
                default:
                    ZStack {
                        Color.white.opacity(0.06)
                        ProgressView().controlSize(.small)
                    }
                }
            }
        } else {
            placeholder(missingText)
        }
    }

    private func placeholder(_ text: String) -> some View {
        ZStack {
            Color.white.opacity(0.06)
            Text(text)
                .font(.caption2)
                .foregroundStyle(Color.textDim)
                .multilineTextAlignment(.center)
                .padding(4)
        }
    }
}

/// Poster en cover naast elkaar, elk met een kleine bijschrifttekst.
struct BingrTVArt: View {
    let posterURL: String?
    let coverURL: String?
    let height: CGFloat
    var captions = true

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            figure(posterURL, .poster, String(localized: "Poster 2:3"))
            figure(coverURL, .cover, String(localized: "Cover 16:9"))
        }
    }

    private func figure(_ url: String?, _ kind: BingrTVPic.Kind, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            BingrTVPic(url: url, kind: kind, height: height)
            if captions { Text(caption).font(.caption2).foregroundStyle(Color.textDim).lineLimit(1) }
        }
    }
}
