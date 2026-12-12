import SwiftUI
import UIKit

/// Surfaces and semantic colours for the personal assistant. Use system text sizes
/// and dynamic colours so a sheet and the same content in navigation look alike.
enum XiaStyle {
    static let ink = Color(light: 0x182A40, dark: 0xEFF4FB)
    static let secondary = Color(light: 0x586A7E, dark: 0xAFBED1)
    static let canvas = Color(light: 0xF3F6F9, dark: 0x0E1520)
    static let paper = Color(light: 0xFFFFFF, dark: 0x192332)
    static let accent = Color(light: 0x2D5A90, dark: 0xA2CCFF)
    static let waiting = Color(light: 0x266D76, dark: 0x8ED9D5)
    static let review = Color(light: 0x925E23, dark: 0xF2C085)
    static let hairline = Color(UIColor { traits in
        let dark = traits.userInterfaceStyle == .dark
        let high = traits.accessibilityContrast == .high
        return (dark ? UIColor.white : UIColor(hex: 0x1A3555))
            .withAlphaComponent(high ? 0.42 : (dark ? 0.14 : 0.09))
    })
    static let navy = Color(light: 0x162E4F, dark: 0x213F65)
    static let mist = Color(light: 0xEDF3F9, dark: 0x233249)
    static let shadow = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? .clear : UIColor(hex: 0x253F63).withAlphaComponent(0.055)
    })
}

extension View {
    func xiaSurface(radius: CGFloat = 20) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background {
            shape.fill(XiaStyle.paper)
                .shadow(color: XiaStyle.shadow, radius: 9, x: 0, y: 4)
                .overlay { shape.strokeBorder(XiaStyle.hairline, lineWidth: 0.7) }
        }
    }
}

/// Status is always also named in the adjacent text. These marks are not checkboxes.
struct XiaStatusGlyph: View {
    enum Kind {
        case waiting, review

        var symbol: String {
            switch self {
            case .waiting: "clock.arrow.circlepath"
            case .review: "doc.text.magnifyingglass"
            }
        }

        var tint: Color { self == .waiting ? XiaStyle.waiting : XiaStyle.review }
        var ground: Color {
            switch self {
            case .waiting: Color(light: 0xE5F3F1, dark: 0x1D393F)
            case .review: Color(light: 0xFBF1E2, dark: 0x3C3026)
            }
        }
    }

    let kind: Kind
    init(_ kind: Kind) { self.kind = kind }

    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: 18, weight: .medium))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(kind.tint)
            .frame(width: 36, height: 36)
            .background {
                let tile = RoundedRectangle(cornerRadius: 12, style: .continuous)
                tile.fill(kind.ground)
                    .overlay { tile.strokeBorder(kind.tint.opacity(0.12), lineWidth: 0.7) }
            }
            .fixedSize()
            .accessibilityHidden(true)
    }
}

/// A quiet, static line drawing on the leading task, outside the text area.
struct XiaFocusSurface: View {
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 23, style: .continuous)
        LinearGradient(colors: [Color(light: 0x142C4B, dark: 0x1B3657),
                                Color(light: 0x254E76, dark: 0x264C72),
                                Color(light: 0x477891, dark: 0x356076)],
                       startPoint: .leading, endPoint: .bottomTrailing)
            .overlay {
                if contrast != .increased {
                    Canvas { context, size in
                        let w = size.width, h = size.height
                        for n in 0..<25 {
                            let t = CGFloat(n) / 24
                            var line = Path()
                            line.move(to: CGPoint(x: w * 0.24, y: h * (1.14 + t * 0.17)))
                            line.addCurve(to: CGPoint(x: w * 1.09, y: h * (0.19 + t * 0.58)),
                                          control1: CGPoint(x: w * 0.80, y: h * (1.15 - t * 0.31)),
                                          control2: CGPoint(x: w * 0.72, y: h * (0.04 + t * 1.35)))
                            context.stroke(line, with: .color(.white.opacity(0.08 + Double(n) * 0.007)), lineWidth: 0.7)
                        }
                    }
                    .mask(LinearGradient(colors: [.clear, .white], startPoint: .init(x: 0.35, y: 0.5), endPoint: .trailing))
                }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8) }
            .shadow(color: XiaStyle.shadow, radius: 12, x: 0, y: 6)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
