import SwiftUI

/// Tactile 3D beveled squircle icon badge following `TactileButtonFace`'s exact 5-layer depth anatomy:
/// rich vertical gradient fill, top-to-bottom specular sheen, 1pt top-lit inset bevel,
/// crisp outer rim, soft contact shadow, and dimensional white SF Symbol — never a flat dead square.
public struct TactileIconBadge: View {
    public enum Tone: Sendable, Equatable {
        case graphite
        case cobalt
        case crimson
        case emerald
        case amber
        case slate
        case indigo
        case teal

        var gradientStops: (top: Color, mid: Color, bottom: Color) {
            switch self {
            case .graphite:
                return (
                    Color(.sRGB, red: 0.56, green: 0.58, blue: 0.62, opacity: 1),
                    Color(.sRGB, red: 0.42, green: 0.44, blue: 0.48, opacity: 1),
                    Color(.sRGB, red: 0.30, green: 0.32, blue: 0.36, opacity: 1)
                )
            case .cobalt:
                return (
                    Color(.sRGB, red: 0.35, green: 0.62, blue: 1.00, opacity: 1),
                    Color(.sRGB, red: 0.18, green: 0.46, blue: 0.96, opacity: 1),
                    Color(.sRGB, red: 0.11, green: 0.33, blue: 0.80, opacity: 1)
                )
            case .crimson:
                return (
                    Color(.sRGB, red: 1.00, green: 0.35, blue: 0.32, opacity: 1),
                    Color(.sRGB, red: 0.96, green: 0.16, blue: 0.16, opacity: 1),
                    Color(.sRGB, red: 0.76, green: 0.08, blue: 0.10, opacity: 1)
                )
            case .emerald:
                return (
                    Color(.sRGB, red: 0.28, green: 0.80, blue: 0.55, opacity: 1),
                    Color(.sRGB, red: 0.12, green: 0.64, blue: 0.41, opacity: 1),
                    Color(.sRGB, red: 0.07, green: 0.47, blue: 0.30, opacity: 1)
                )
            case .amber:
                return (
                    Color(.sRGB, red: 0.99, green: 0.71, blue: 0.22, opacity: 1),
                    Color(.sRGB, red: 0.88, green: 0.50, blue: 0.08, opacity: 1),
                    Color(.sRGB, red: 0.68, green: 0.35, blue: 0.04, opacity: 1)
                )
            case .slate:
                return (
                    Color(.sRGB, red: 0.46, green: 0.50, blue: 0.58, opacity: 1),
                    Color(.sRGB, red: 0.33, green: 0.37, blue: 0.44, opacity: 1),
                    Color(.sRGB, red: 0.23, green: 0.26, blue: 0.32, opacity: 1)
                )
            case .indigo:
                return (
                    Color(.sRGB, red: 0.52, green: 0.48, blue: 0.98, opacity: 1),
                    Color(.sRGB, red: 0.36, green: 0.32, blue: 0.88, opacity: 1),
                    Color(.sRGB, red: 0.24, green: 0.21, blue: 0.70, opacity: 1)
                )
            case .teal:
                return (
                    Color(.sRGB, red: 0.22, green: 0.76, blue: 0.86, opacity: 1),
                    Color(.sRGB, red: 0.09, green: 0.58, blue: 0.72, opacity: 1),
                    Color(.sRGB, red: 0.05, green: 0.42, blue: 0.56, opacity: 1)
                )
            }
        }
    }

    public let symbol: String
    public let tone: Tone
    public var size: CGFloat = 22
    public var symbolScale: CGFloat = 0.48

    @Environment(\.colorScheme) private var colorScheme

    public init(symbol: String, tone: Tone, size: CGFloat = 22, symbolScale: CGFloat = 0.48) {
        self.symbol = symbol
        self.tone = tone
        self.size = size
        self.symbolScale = symbolScale
    }

    public var body: some View {
        let corner = max(5, round(size * 0.27))
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let stops = tone.gradientStops
        let isDark = colorScheme == .dark

        ZStack {
            // 1. Rich vertical tactile gradient + contact shadow
            shape
                .fill(
                    LinearGradient(
                        colors: [stops.top, stops.mid, stops.bottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .shadow(color: Color.black.opacity(isDark ? 0.42 : 0.16), radius: 1.5, y: 1)

            // 2. Top-to-bottom glass sheen
            shape.fill(
                LinearGradient(
                    stops: [
                        .init(color: Color.white.opacity(0.28), location: 0.0),
                        .init(color: Color.white.opacity(0.04), location: 0.45),
                        .init(color: Color.black.opacity(0.14), location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            // 3. 1pt top-lit inset specular bevel (exact TactileButtonFace anatomy)
            shape
                .inset(by: 0.5)
                .stroke(Color.white.opacity(isDark ? 0.34 : 0.42), lineWidth: 1)
                .offset(y: 0.75)
                .mask(shape)

            // 4. Crisp outer rim
            shape.strokeBorder(
                isDark ? Color.black.opacity(0.45) : Color.black.opacity(0.16),
                lineWidth: 0.75
            )

            // 5. Dimensional white SF Symbol glyph
            Image(systemName: symbol)
                .font(.system(size: round(size * symbolScale), weight: .semibold))
                .foregroundStyle(
                    LinearGradient(
                        colors: [Color.white, Color.white.opacity(0.88)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .shadow(color: Color.black.opacity(0.24), radius: 0.8, y: 0.75)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
