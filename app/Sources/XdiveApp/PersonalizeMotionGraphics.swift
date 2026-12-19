import AppKit
import SwiftUI
import XdiveClient
import XdiveCore

// MARK: - Profile Name Splitting & Joining

/// Cleanly splits/joins a person's First name and Last name for onboarding capture,
/// treating generic system placeholders (`"Primary Profile"`, `"Your profile"`) as empty
/// so live onboarding never pre-populates fake or placeholder names.
struct PersonalizeNameParts: Equatable, Sendable {
    var firstName: String
    var lastName: String

    private static let genericPlaceholders: Set<String> = [
        "",
        "primary profile",
        "your profile",
        "default",
        "default profile",
    ]

    static func parse(from rawName: String?) -> PersonalizeNameParts {
        let trimmed = (rawName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !genericPlaceholders.contains(trimmed.lowercased()) else {
            return PersonalizeNameParts(firstName: "", lastName: "")
        }
        let pieces = trimmed.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
        let first = pieces.first.map(String.init) ?? ""
        let last = pieces.count > 1
            ? String(pieces[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
        return PersonalizeNameParts(firstName: first, lastName: last)
    }

    var combinedName: String {
        [firstName, lastName]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    var isEmpty: Bool {
        combinedName.isEmpty
    }
}

// MARK: - Pillar Display Metadata & Slot-Ready Media Spec

/// Media slot descriptor for each Personalize pillar.
/// Ships with authentic Apple-native SF Symbols 6/7 + live `.symbolEffect` continuous motion,
/// while keeping a clean slot boundary for optional drop-in `.riv` / `.lottie` / video loops later.
struct PersonalizePillarMediaSpec: Equatable, Sendable {
    let primarySymbol: String
    let fallbackSymbol: String
    let weight: Font.Weight

    /// Resolves to `primarySymbol` when present on the running macOS SF Symbols catalog,
    /// otherwise gracefully falls back to `fallbackSymbol` so a blank missing glyph never renders.
    func resolvedSymbolName() -> String {
        if NSImage(systemSymbolName: primarySymbol, accessibilityDescription: nil) != nil {
            return primarySymbol
        }
        return fallbackSymbol
    }
}

extension ProfileSetupKind {
    /// Clear, plain-English use case beneath each 4-column personalization pillar.
    var personalizeMicroLine: String {
        switch self {
        case .voiceSignature: return "Only answers your voice"
        case .faceRecognition: return "Knows when you’re looking"
        case .silentSpeech: return "Speak in quiet rooms"
        case .customGestures: return "Trigger actions by hand"
        }
    }

    /// Strict action wording beneath each pillar: `"Update"` when ready, `"Set up"` when pending.
    static func personalizeButtonTitle(completed: Bool) -> String {
        completed ? "Update" : "Set up"
    }

    /// Canonical Apple-native SF Symbol spec for each Personalize pillar.
    var personalizeMediaSpec: PersonalizePillarMediaSpec {
        switch self {
        case .voiceSignature:
            return PersonalizePillarMediaSpec(
                primarySymbol: "waveform",
                fallbackSymbol: "waveform",
                weight: .semibold
            )
        case .faceRecognition:
            return PersonalizePillarMediaSpec(
                primarySymbol: "faceid",
                fallbackSymbol: "faceid",
                weight: .medium
            )
        case .silentSpeech:
            return PersonalizePillarMediaSpec(
                primarySymbol: "airpods.pro",
                fallbackSymbol: "airpodspro",
                weight: .medium
            )
        case .customGestures:
            return PersonalizePillarMediaSpec(
                primarySymbol: "hand.pinch",
                fallbackSymbol: "hand.tap",
                weight: .medium
            )
        }
    }
}

// MARK: - Native SF Symbol Continuous Motion Graphic

/// Slot-ready animated pillar graphic using authentic Apple-native SF Symbols 6/7 vectors
/// (`.symbolRenderingMode(.hierarchical)`) paired with native continuous `.symbolEffect` motion
/// and a soft ambient radial aura.
///
/// - Pending (`completed == false`): crisp monochrome `P.ink` with whisper ambient depth.
/// - Completed (`completed == true`): smoothly transitions to luminous emerald green (`P.landed`)
///   with a soft emerald radial glow while continuing its gentle looping animation.
struct PersonalizePillarGraphic: View {
    let kind: ProfileSetupKind
    let completed: Bool
    var size: CGFloat = 92
    var symbolSize: CGFloat = 46

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.onboardingStatic) private var isOnboardingStatic
    @Environment(\.profileShotStatic) private var isProfileStatic

    var body: some View {
        let isDark = colorScheme == .dark
        let isLive = !(isOnboardingStatic || isProfileStatic || reduceMotion)
        let spec = kind.personalizeMediaSpec
        let symbolName = spec.resolvedSymbolName()

        ZStack {
            // Soft ambient halo behind the native SF Symbol (luminous emerald when completed)
            Circle()
                .fill(
                    RadialGradient(
                        stops: [
                            .init(
                                color: completed
                                    ? P.landed.opacity(isDark ? 0.28 : 0.18)
                                    : (isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.045)),
                                location: 0.0
                            ),
                            .init(
                                color: completed
                                    ? P.landed.opacity(isDark ? 0.10 : 0.06)
                                    : Color.clear,
                                location: 0.56
                            ),
                            .init(color: Color.clear, location: 1.0),
                        ],
                        center: .center,
                        startRadius: 2,
                        endRadius: size * 0.52
                    )
                )
                .frame(width: size, height: size)

            symbolView(name: symbolName, weight: spec.weight, isLive: isLive)
                .foregroundStyle(completed ? P.landed : P.ink)
                .shadow(
                    color: completed ? P.landed.opacity(isDark ? 0.34 : 0.20) : Color.clear,
                    radius: 10,
                    y: 2
                )
        }
        .frame(width: size, height: size)
        .animation(isLive ? Theme.Motion.soft : nil, value: completed)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func symbolView(name: String, weight: Font.Weight, isLive: Bool) -> some View {
        let base = Image(systemName: name)
            .font(.system(size: symbolSize, weight: weight))
            .symbolRenderingMode(.hierarchical)

        if !isLive {
            base
        } else {
            switch kind {
            case .voiceSignature:
                base.symbolEffect(
                    .variableColor.iterative.dimInactiveLayers,
                    options: .repeating,
                    isActive: true
                )
            case .faceRecognition:
                if #available(macOS 15.0, *) {
                    base.symbolEffect(.breathe, options: .repeating, isActive: true)
                } else {
                    base.symbolEffect(.pulse, options: .repeating, isActive: true)
                }
            case .silentSpeech:
                base.symbolEffect(
                    .variableColor.iterative,
                    options: .repeating,
                    isActive: true
                )
            case .customGestures:
                if #available(macOS 15.0, *) {
                    base.symbolEffect(.wiggle, options: .repeating, isActive: true)
                } else {
                    base.symbolEffect(.pulse, options: .repeating, isActive: true)
                }
            }
        }
    }
}
