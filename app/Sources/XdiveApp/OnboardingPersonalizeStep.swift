import SwiftUI
import XdiveClient
import XdiveCore

/// Step 5, Personalize: equal-weight setup for Voice, Face, Silent speech, and Custom gestures.
/// Reuses our canonical dividerless `UnifiedActionCard` + `UnifiedActionRow` and living
/// `PersonalSignatureOrb` from `ProfileSetupView`, opening the exact same returnable setup sheets
/// available anytime in `Settings > Profiles`.
extension OnboardingView {
    @ViewBuilder var personalizeStep: some View {
        let profile = profileSetup.activeProfile
        let profileName = profile?.name
            ?? (state.activeProfileName.isEmpty ? "Your profile" : state.activeProfileName)
        let statusLine = profile?.activeStatusLine
            ?? "Active profile · 0 of \(ProfileSetupKind.allCases.count) ready"

        VStack(alignment: .leading, spacing: 16) {
            // Living 4-pillar PersonalSignatureOrb summary card (matching Settings > Profiles)
            HStack(spacing: Theme.Space.s16) {
                PersonalSignatureOrb(
                    profile: profile,
                    fallbackBands: profileSetup.enrollmentBands,
                    size: 68
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text(profileName)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(P.ink)
                        .lineLimit(1)
                    Text(statusLine)
                        .font(T.callout)
                        .foregroundStyle(P.ink2)
                        .lineLimit(1)
                    Text("Everything stays private on this Mac.")
                        .font(.system(size: 12))
                        .foregroundStyle(P.ink3)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .obLabel("\(profileName). \(statusLine). Everything stays private on this Mac.")

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GlassSurfaceBackground(elevated: false, cornerRadius: Theme.Radius.card))

            // Equal-weight 4-pillar dividerless action card (Voice, Face, Silent speech, Custom gestures)
            VStack(alignment: .leading, spacing: Theme.Space.s8) {
                Text("Ways to interact")
                    .font(T.caption)
                    .foregroundStyle(P.ink3)
                    .padding(.horizontal, Theme.Space.s4)
                    .obLabel("Ways to interact")

                UnifiedActionCard(spacing: 4) {
                    ForEach(ProfileSetupKind.allCases) { kind in
                        personalizeRow(kind, profile: profile)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.profileShotStatic, isStatic)
        .onAppear {
            if !isStatic {
                Task { await profileSetup.refresh() }
            }
        }
        .sheet(item: $activePersonalizeSheet) { kind in
            switch kind {
            case .voiceSignature:
                VoiceSignatureEnrollmentSheet(controller: profileSetup)
            case .faceRecognition:
                FaceRecognitionSetupSheet(controller: profileSetup)
            case .silentSpeech:
                SilentSpeechSetupSheet(controller: profileSetup)
            case .customGestures:
                CustomGesturesSetupSheet(controller: profileSetup)
            }
        }
    }

    private func personalizeRow(_ kind: ProfileSetupKind, profile: PersonProfileSummary?) -> some View {
        let status = profile?.status(for: kind) ?? .empty
        let buttonTitle: String = {
            switch kind {
            case .voiceSignature: return status.completed ? "Update" : "Add voice"
            case .faceRecognition: return status.completed ? "Review" : "Add face"
            case .silentSpeech: return status.completed ? "Review" : "Set up"
            case .customGestures: return "Customize"
            }
        }()
        let hint: String = {
            switch kind {
            case .voiceSignature:
                return "Opens voice setup so xdive recognizes your voice automatically on any mic."
            case .faceRecognition:
                return "Opens face and gaze setup privately on this Mac."
            case .silentSpeech:
                return "Opens silent speech setup using AirPods head motion privately on this Mac."
            case .customGestures:
                return "Opens custom hand gesture setup so you can customize or practice gestures."
            }
        }()

        return UnifiedActionRow(
            symbol: kind.symbol,
            title: kind.title,
            status: status.displayLabel,
            statusActive: status.completed,
            actionTitle: buttonTitle,
            actionMinWidth: 78,
            actionAccessibilityLabel: "\(buttonTitle) \(kind.title)"
        ) {
            activePersonalizeSheet = kind
            if !isStatic {
                Task { await profileSetup.refresh() }
            }
        }
        .obControl(
            "\(kind.title): \(buttonTitle)",
            hint: hint,
            value: status.displayLabel
        )
    }
}
