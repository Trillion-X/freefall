import Testing
@testable import XdiveCore

private let noConsent = OnboardingFlow.Facts(consentCovered: false)
private let consent = OnboardingFlow.Facts(consentCovered: true)
private let allowed = OnboardingFlow.Facts(consentCovered: true, permissionsGranted: true)

/// One move, and whether it was allowed (#expect cannot call a mutating method).
private enum Move { case next, back, skip }

private func apply(_ f: inout OnboardingFlow, _ m: Move, _ facts: OnboardingFlow.Facts) -> Bool {
    switch m {
    case .next: return f.next(facts)
    case .back: return f.back()
    case .skip: return f.skip(facts)
    }
}

@Test func fiveStepsThenAnOptionalPractice() {
    #expect(OnboardingStep.allCases == [.welcome, .agent, .share, .permissions, .voice, .personalize, .practice])
    #expect(OnboardingStep.allCases.filter(\.isGate) == [.share, .permissions])
    #expect(OnboardingTab.allCases.map(\.name) == ["Welcome", "Agent", "Permissions", "Voice", "Personalize"])
    #expect(OnboardingStep.allCases.map(\.tab) == [.welcome, .agent, .agent, .permissions, .voice, .personalize, nil])
    #expect(OnboardingFlow(step: .welcome).position == "Step 1 of 5")
    #expect(OnboardingFlow(step: .share).position == "Step 2 of 5")
    #expect(OnboardingFlow(step: .voice).position == "Step 4 of 5")
    #expect(OnboardingFlow(step: .personalize).position == "Step 5 of 5")
    #expect(OnboardingFlow(step: .practice).position == "Practice, optional")
    for s in OnboardingStep.allCases { #expect(OnboardingStep(key: s.key) == s) }
    #expect(OnboardingStep(key: "unknown-step") == nil)
}

@Test func continueStopsAtTheDisclosureUntilConsent() {
    var f = OnboardingFlow()
    #expect(f.step == .welcome)
    #expect(apply(&f, .next, noConsent) && f.step == .agent)
    #expect(apply(&f, .next, noConsent) && f.step == .share)
    // However many times: no consent, no way forward.
    for _ in 0..<5 {
        let moved = apply(&f, .next, noConsent)
        #expect(!moved)
    }
    #expect(f.step == .share)
    #expect(!f.maySend(noConsent))
    #expect(apply(&f, .next, consent) && f.step == .permissions)
}

@Test func nothingCanBeSentBeforeConsentFromAnyPathOrStep() {
    // Every reachable state, by every move, without consent: sending stays
    // refused, nothing after the disclosure is entered, nothing finishes.
    for facts in [noConsent, OnboardingFlow.Facts(consentCovered: false, permissionsGranted: true)] {
        var frontier = [OnboardingFlow()]
        var visited: [OnboardingFlow] = []
        let moves: [Move] = [.next, .back, .skip]
        while let f = frontier.popLast() {
            if visited.contains(f) { continue }
            visited.append(f)
            #expect(!f.maySend(facts))
            #expect(f.step <= .share)
            #expect(!f.finished)
            for m in moves {
                var g = f
                if apply(&g, m, facts) { frontier.append(g) }
            }
        }
        #expect(visited.contains { $0.step == .share })
    }
}

@Test func skipIsNeverOfferedOnAnyOnboardingStep() {
    for step in OnboardingStep.allCases {
        var f = OnboardingFlow.walked(to: step)
        #expect(!f.canSkip, "\(step.name) must not offer Skip")
        #expect(!apply(&f, .skip, consent) && f.step == step)
        #expect(!apply(&f, .skip, noConsent) && f.step == step)
    }
    // Walking cleanly with Continue advances Welcome -> Agent -> Share -> Permissions -> Voice -> Personalize -> Practice -> Done.
    var f = OnboardingFlow()
    #expect(apply(&f, .next, noConsent) && f.step == .agent)
    #expect(apply(&f, .next, noConsent) && f.step == .share)
    #expect(apply(&f, .next, consent) && f.step == .permissions)
    #expect(apply(&f, .next, consent) && f.step == .voice)
    #expect(apply(&f, .next, consent) && f.step == .personalize)
    #expect(apply(&f, .next, consent) && f.step == .practice)
    #expect(f.seen.isSuperset(of: [.share, .permissions, .voice, .personalize]))
    #expect(apply(&f, .next, consent) && f.finished)
}

@Test func allowedPermissionsAreNotAskedAgain() {
    var f = OnboardingFlow(step: .share)
    #expect(apply(&f, .next, allowed) && f.step == .voice)  // passed over, counted as shown
    #expect(f.seen.contains(.permissions))
    #expect(apply(&f, .next, allowed) && f.step == .personalize)
    #expect(apply(&f, .next, allowed) && f.step == .practice)
    #expect(f.canFinish(consent))  // even if one is revoked later, the page did its job
    // Back still reaches permissions, to look.
    #expect(apply(&f, .back, allowed) && apply(&f, .back, allowed) && apply(&f, .back, allowed) && f.step == .permissions)
    // Without consent, allowed permissions change nothing at the disclosure.
    var g = OnboardingFlow(step: .share)
    #expect(!apply(&g, .next, OnboardingFlow.Facts(consentCovered: false, permissionsGranted: true)))
}

@Test func walkedFlowPassesEveryGate() {
    let f = OnboardingFlow.walked(to: .practice)
    #expect(f.step == .practice)
    #expect(f.seen == Set(OnboardingStep.allCases))
    #expect(f.canFinish(consent))
}

@Test func finishingNeedsConsentAndThePermissionsPage() {
    // Opened straight at the last page (screenshots), it cannot finish: no gate was shown.
    var direct = OnboardingFlow(step: .practice)
    #expect(!direct.canFinish(consent))
    #expect(!apply(&direct, .next, consent))
    #expect(!apply(&direct, .skip, consent))
    #expect(!direct.finished)

    var f = OnboardingFlow()
    while f.step != .practice { #expect(apply(&f, .next, consent)) }
    #expect(f.canFinish(consent))
    #expect(!f.canFinish(noConsent))  // the model changed to a new company: ask again first
    #expect(!apply(&f, .next, noConsent))
    #expect(apply(&f, .next, consent) && f.finished)
    #expect(!apply(&f, .back, consent))
}

@Test func changingTheAgentAfterConsentBlocksSendingUntilAskedAgain() {
    var f = OnboardingFlow()
    while f.step != .practice { #expect(apply(&f, .next, consent)) }
    #expect(f.maySend(consent))
    while f.step != .agent { #expect(apply(&f, .back, consent)) }
    #expect(f.canEnter(.practice, consent))
    #expect(!f.canEnter(.practice, noConsent))
    #expect(!f.canEnter(.voice, noConsent))
    #expect(apply(&f, .next, noConsent) && f.step == .share)
    #expect(!apply(&f, .next, noConsent))
    #expect(!f.maySend(noConsent))
    #expect(apply(&f, .next, consent))
    #expect(f.step == .permissions)
    #expect(!apply(&f, .skip, consent))
    while f.step != .practice { #expect(apply(&f, .next, consent)) }
    #expect(f.maySend(consent))
}

@Test func backGoesToEveryEarlierPage() {
    var f = OnboardingFlow()
    #expect(!f.canGoBack)
    #expect(!apply(&f, .back, consent))
    for _ in 0..<3 { #expect(apply(&f, .next, consent)) }
    #expect(f.step == .permissions)
    #expect(apply(&f, .back, consent) && f.step == .share)
    #expect(apply(&f, .back, consent) && f.step == .agent)
    #expect(f.canGoBack)
    #expect(!f.canSkip)
    #expect(apply(&f, .back, consent) && f.step == .welcome)
    #expect(!f.canGoBack)
}

@Test func aRelaunchResumesWhereTheFirstRunLeftOff() {
    // macOS asked to quit and reopen after Screen Recording: back on Permissions.
    let back = OnboardingFlow.resume(saved: "permissions", consent)
    #expect(back.step == .permissions)
    #expect(back.seen.isSuperset(of: [.welcome, .agent, .share, .permissions]))
    #expect(back.maySend(consent))
    // Everything allowed by then: on to Voice, nothing asked again.
    #expect(OnboardingFlow.resume(saved: "permissions", allowed).step == .voice)
    #expect(OnboardingFlow.resume(saved: "voice", consent).step == .voice)
    #expect(OnboardingFlow.resume(saved: "personalize", consent).step == .personalize)
    #expect(OnboardingFlow.resume(saved: "practice", consent).canFinish(consent))
    // The consent no longer covers everyone (or was never given): the disclosure first.
    #expect(OnboardingFlow.resume(saved: "voice", noConsent).step == .share)
    #expect(OnboardingFlow.resume(saved: "personalize", noConsent).step == .share)
    // Nothing saved, or an unknown word from an older version: the start.
    #expect(OnboardingFlow.resume(saved: nil, consent).step == .welcome)
    #expect(OnboardingFlow.resume(saved: "firstTry", consent).step == .welcome)
}

@Test func permissionsFoldAllowedAndOpenTheFirstMissing() {
    #expect(PermissionFocus.rows([false, false, false]) == [.current, .waiting, .waiting])
    #expect(PermissionFocus.rows([true, false, false]) == [.done, .current, .waiting])
    #expect(PermissionFocus.rows([true, false, true]) == [.done, .current, .done])
    #expect(PermissionFocus.rows([false, true, false]) == [.current, .done, .waiting])
    #expect(PermissionFocus.rows([true, true, false]) == [.done, .done, .current])  // e.g. microphone denied
    #expect(PermissionFocus.rows([true, true, true]) == [.done, .done, .done])
    // Every combination: at most one current, and it is the first missing one.
    for n in 0..<8 {
        let g = [n & 1 != 0, n & 2 != 0, n & 4 != 0]
        let rows = PermissionFocus.rows(g)
        #expect(rows.filter { $0 == .current }.count == (g.contains(false) ? 1 : 0))
        #expect(rows.firstIndex(of: .current) == g.firstIndex(of: false))
        #expect(zip(g, rows).allSatisfy { $0 == ($1 == .done) })
    }
}
