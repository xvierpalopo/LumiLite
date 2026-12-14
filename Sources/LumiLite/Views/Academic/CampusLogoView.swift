import AppKit
import LumiLiteCore
import SwiftUI

/// Renders the official high-resolution campus logo (`ui-logo.png`, `ugm-logo.png`, `itb-logo.png`)
/// from `Bundle.main` / `Resources/CampusLogos/`, with a clean SwiftUI vector fallback crest.
public struct CampusLogoView: View {
    public let campusID: String
    public let size: CGFloat
    public let bundle: Bundle
    public let searchDirectories: [URL]

    public init(
        campusID: String,
        size: CGFloat = 28,
        bundle: Bundle = .main,
        searchDirectories: [URL] = []
    ) {
        self.campusID = campusID
        self.size = size
        self.bundle = bundle
        self.searchDirectories = searchDirectories
    }

    public var body: some View {
        Group {
            if let nsImage = CampusLogoAssetResolver.shared.image(
                for: campusID,
                bundle: bundle,
                searchDirectories: searchDirectories
            ) {
                Image(nsImage: nsImage)
                    .interpolation(.high)
                    .resizable()
                    .scaledToFit()
            } else {
                CampusLogoFallbackVector(campusID: campusID, size: size)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(accessibilityTitle)
    }

    private var accessibilityTitle: String {
        switch campusID.lowercased() {
        case "ui": return "Universitas Indonesia"
        case "ugm": return "Universitas Gadjah Mada"
        case "itb": return "Institut Teknologi Bandung"
        default: return campusID.uppercased()
        }
    }
}

private struct CampusLogoFallbackVector: View {
    let campusID: String
    let size: CGFloat

    private var normalized: String {
        campusID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var brandColor: Color {
        switch normalized {
        case "ui": return Color(hex: "#facc15")
        case "ugm": return Color(hex: "#60a5fa")
        case "itb": return Color(hex: "#38bdf8")
        default: return Color(hex: "#94a3b8")
        }
    }

    private var monogram: String {
        switch normalized {
        case "ui": return "UI"
        case "ugm": return "UGM"
        case "itb": return "ITB"
        default: return String(normalized.prefix(3)).uppercased()
        }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(brandColor.opacity(0.18))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                        .stroke(brandColor.opacity(0.65), lineWidth: max(1, size * 0.05))
                )

            Text(monogram)
                .font(.system(size: max(8, size * 0.34), weight: .heavy, design: .rounded))
                .foregroundStyle(brandColor)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
        }
        .frame(width: size, height: size)
    }
}
