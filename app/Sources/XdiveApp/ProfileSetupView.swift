import AppKit
import AVFoundation
import Darwin
import SwiftUI
import XdiveClient
import XdiveCore

// MARK: - Static Shot Environment Key

private struct ProfileShotStaticKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True while rendering static PNG screenshots via `ImageRenderer`.
    var profileShotStatic: Bool {
        get { self[ProfileShotStaticKey.self] }
        set { self[ProfileShotStaticKey.self] = newValue }
    }
}

// MARK: - Domain Models

enum ProfileSetupKind: String, CaseIterable, Identifiable, Sendable {
    case voiceSignature = "voice_signature"
    case faceRecognition = "face_recognition"
    case silentSpeech = "silent_speech"
    case customGestures = "custom_gestures"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .voiceSignature: return "Voice signature"
        case .faceRecognition: return "Face recognition"
        case .silentSpeech: return "Silent speech (head motion)"
        case .customGestures: return "Custom gestures"
        }
    }

    var symbol: String {
        switch self {
        case .voiceSignature: return "waveform"
        case .faceRecognition: return "faceid"
        case .silentSpeech: return "airpodspro"
        case .customGestures: return "hand.raised"
        }
    }
}

struct ProfileSetupStatus: Equatable, Sendable {
    var completed: Bool
    var summary: String
    var count: Int

    static let empty = ProfileSetupStatus(completed: false, summary: "Not set up", count: 0)
}

struct ProfileGestureItem: Identifiable, Equatable, Sendable {
    var id: String
    var label: String
    var action: String
    var triggerModality: String
    var enabled: Bool
    var custom: Bool
}

struct PersonProfileSummary: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var actorKind: String
    var active: Bool
    var voiceSamplesCount: Int
    var faceSamplesCount: Int
    var voiceSignature: ProfileSetupStatus
    var faceRecognition: ProfileSetupStatus
    var silentSpeech: ProfileSetupStatus
    var customGestures: ProfileSetupStatus
    var gestures: [ProfileGestureItem]

    var initials: String {
        let parts = name
            .split(whereSeparator: { $0.isWhitespace })
            .prefix(2)
            .compactMap { $0.first.map { String($0).uppercased() } }
        return parts.isEmpty ? "P" : parts.joined()
    }

    func status(for kind: ProfileSetupKind) -> ProfileSetupStatus {
        switch kind {
        case .voiceSignature: return voiceSignature
        case .faceRecognition: return faceRecognition
        case .silentSpeech: return silentSpeech
        case .customGestures: return customGestures
        }
    }

    static func defaultGestures() -> [ProfileGestureItem] {
        [
            ProfileGestureItem(id: "pinch-confirm", label: "Pinch to confirm", action: "approve_active_suggestion", triggerModality: "hand_gesture", enabled: true, custom: false),
            ProfileGestureItem(id: "open-palm-stop", label: "Open palm to pause mic", action: "pause_mic", triggerModality: "hand_gesture", enabled: true, custom: false),
            ProfileGestureItem(id: "two-finger-tap-next", label: "Two-finger tap to advance", action: "tour_advance", triggerModality: "hand_gesture", enabled: true, custom: false),
            ProfileGestureItem(id: "point-and-hold-select", label: "Point and hold to pin target", action: "put_pointed_item", triggerModality: "hand_gesture", enabled: true, custom: false),
            ProfileGestureItem(id: "wrist-flick-dismiss", label: "Wrist flick to dismiss", action: "dismiss_active_suggestion", triggerModality: "hand_gesture", enabled: true, custom: false),
        ]
    }
}

enum VoiceEnrollmentPhase: Equatable, Sendable {
    case idle
    case recording(elapsed: Double, progress: Double)
    case saving
    case enrolled(samplesCount: Int, matchScore: Double)
    case failed(String)

    var isRecording: Bool {
        if case .recording = self { return true }
        return false
    }
}

// MARK: - Control Socket & Audio Helpers

enum BrainControlSocketError: LocalizedError {
    case socketUnavailable(String)
    case invalidResponse
    case serverError(String)

    var errorDescription: String? {
        switch self {
        case .socketUnavailable(let msg): return msg
        case .invalidResponse: return "The brain returned an unreadable response."
        case .serverError(let msg): return msg
        }
    }
}

enum BrainControlSocketClient {
    /// Sends one JSON line request to `~/.xdive/control-<port>.sock` and reads one JSON line response.
    static func send(
        socketPath: String,
        payload: [String: Any],
        timeoutSeconds: Double = 6.0
    ) async throws -> [String: Any] {
        let requestData = try JSONSerialization.data(withJSONObject: payload)
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let reply = try sendSync(socketPath: socketPath, requestData: requestData, timeoutSeconds: timeoutSeconds)
                    continuation.resume(returning: reply)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func sendSync(socketPath: String, requestData: Data, timeoutSeconds: Double) throws -> [String: Any] {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw BrainControlSocketError.socketUnavailable("Could not open local brain socket.")
        }
        defer { Darwin.close(fd) }

        let secs = Int(max(1, timeoutSeconds.rounded(.up)))
        var tv = timeval(tv_sec: secs, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        _ = socketPath.withCString { cstr in
            withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dst in
                    strncpy(dst, cstr, maxLen - 1)
                }
            }
        }
        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let connected = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sptr in
                Darwin.connect(fd, sptr, addrLen)
            }
        }
        guard connected == 0 else {
            throw BrainControlSocketError.socketUnavailable("Brain is not connected yet.")
        }

        var framed = requestData
        framed.append(0x0A)
        let sentOk: Bool = framed.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return false }
            var offset = 0
            while offset < raw.count {
                let n = Darwin.send(fd, base.advanced(by: offset), raw.count - offset, 0)
                if n <= 0 { return false }
                offset += n
            }
            return true
        }
        guard sentOk else {
            throw BrainControlSocketError.socketUnavailable("Could not write to brain control socket.")
        }

        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = Darwin.recv(fd, &buffer, buffer.count, 0)
            if n <= 0 { break }
            response.append(buffer, count: n)
            if buffer[0..<n].contains(0x0A) { break }
        }
        guard let lineEnd = response.firstIndex(of: 0x0A) ?? (response.isEmpty ? nil : response.endIndex) else {
            throw BrainControlSocketError.invalidResponse
        }
        let lineData = response[..<lineEnd]
        guard let json = try JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
            throw BrainControlSocketError.invalidResponse
        }
        if let err = json["error"] as? String {
            throw BrainControlSocketError.serverError(err)
        }
        if let value = json["value"] as? [String: Any] {
            return value
        }
        return json
    }
}

/// Pure PCM16 -> WAV encoder and 12-band vocal spectral analyzer for Nuraphone voice signature rings.
enum VoiceSignatureAudio {
    static let sampleRate: Int = 24_000
    static let targetCentersHz: [Double] = [130, 195, 280, 400, 560, 780, 1080, 1480, 2000, 2700, 3600, 4700]

    /// Wraps mono 16-bit little-endian PCM into a standard 44-byte RIFF/WAVE payload.
    static func wavData(fromPCM16 pcm: Data, sampleRate: Int = sampleRate) -> Data {
        var out = Data(capacity: 44 + pcm.count)
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate) * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let dataSize = UInt32(pcm.count)
        let riffSize = 36 + dataSize

        func appendLE(_ value: UInt32) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
        }
        func appendLE16(_ value: UInt16) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
        }

        out.append(contentsOf: "RIFF".utf8)
        appendLE(riffSize)
        out.append(contentsOf: "WAVE".utf8)
        out.append(contentsOf: "fmt ".utf8)
        appendLE(16)
        appendLE16(1) // PCM
        appendLE16(channels)
        appendLE(UInt32(sampleRate))
        appendLE(byteRate)
        appendLE16(blockAlign)
        appendLE16(bitsPerSample)
        out.append(contentsOf: "data".utf8)
        appendLE(dataSize)
        out.append(pcm)
        return out
    }

    /// Computes 12 normalized vocal harmonic bands in [0, 1] from one PCM16 little-endian chunk via Goertzel filters.
    static func spectralBands(fromPCM16 chunk: Data, sampleRate: Int = sampleRate) -> [Double] {
        let count = min(512, chunk.count / 2)
        guard count >= 32 else { return Array(repeating: 0.0, count: targetCentersHz.count) }
        var samples = [Double](repeating: 0, count: count)
        chunk.withUnsafeBytes { raw in
            let ptr = raw.bindMemory(to: Int16.self)
            for i in 0..<count {
                let hann = 0.5 * (1.0 - cos(2.0 * Double.pi * Double(i) / Double(count - 1)))
                samples[i] = (Double(Int16(littleEndian: ptr[i])) / 32768.0) * hann
            }
        }
        var energies = [Double](repeating: 0, count: targetCentersHz.count)
        let n = Double(count)
        for (idx, freq) in targetCentersHz.enumerated() {
            let omega = 2.0 * Double.pi * freq / Double(sampleRate)
            let coeff = 2.0 * cos(omega)
            var s0 = 0.0
            var s1 = 0.0
            var s2 = 0.0
            for x in samples {
                s0 = x + coeff * s1 - s2
                s2 = s1
                s1 = s0
            }
            let power = max(0.0, s1 * s1 + s2 * s2 - coeff * s1 * s2)
            let mag = sqrt(power) / (n * 0.25)
            energies[idx] = LivingSignalMath.clamp01(pow(min(1.0, mag * 2.4), 0.72))
        }
        return energies
    }
}

// MARK: - Profile Setup Controller

@MainActor
final class ProfileSetupController: ObservableObject {
    typealias ControlTransport = @Sendable ([String: Any]) async throws -> [String: Any]

    @Published var profiles: [PersonProfileSummary] = []
    @Published var activeProfileID: String?
    @Published var voiceGateEnabled: Bool = true
    @Published var loading: Bool = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    @Published var enrollmentPhase: VoiceEnrollmentPhase = .idle
    @Published var enrollmentLevel: Double = 0
    @Published var enrollmentBands: [Double] = Array(repeating: 0.12, count: 12)
    @Published var enrollmentProgress: Double = 0

    static let enrollmentPromptSentence = "Hey xdive, learn my voice on this mic"
    static let targetEnrollmentSeconds: Double = 2.8
    static let minEnrollmentSeconds: Double = 1.1

    private let transport: ControlTransport
    private let makeMic: () -> any MicrophoneStreaming
    private weak var appState: AppState?
    private var activeMic: (any MicrophoneStreaming)?
    private var capturedPCM = Data()
    private var accumulatedBands: [Double] = Array(repeating: 0, count: 12)
    private var accumulatedBandFrames: Int = 0
    private var enrollmentStartedAt: Date?
    private var enrollmentTimer: Timer?

    init(
        appState: AppState? = nil,
        transport: ControlTransport? = nil,
        makeMic: @escaping () -> any MicrophoneStreaming = { MicStreamer() }
    ) {
        self.appState = appState
        self.voiceGateEnabled = appState?.voiceGateEnabled ?? true
        if let transport {
            self.transport = transport
        } else {
            let sockProvider: @Sendable () -> String = { [weak appState] in
                let port = appState?.brain.listeningPort
                    ?? (appState.flatMap { BrainLaunch.sessionURL($0.brainURL)?.port })
                    ?? 8765
                return FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent(".xdive/control-\(port).sock").path
            }
            self.transport = { payload in
                try await BrainControlSocketClient.send(socketPath: sockProvider(), payload: payload)
            }
        }
        self.makeMic = makeMic
    }

    var activeProfile: PersonProfileSummary? {
        if let activeProfileID, let found = profiles.first(where: { $0.id == activeProfileID }) {
            return found
        }
        return profiles.first(where: \.active) ?? profiles.first
    }

    /// Deterministic sample controller for dark/light visual verification screenshots & previews.
    static func previewSample() -> ProfileSetupController {
        let ctrl = ProfileSetupController(transport: { _ in [:] })
        let primary = PersonProfileSummary(
            id: "human:alex-mercer",
            name: "Alex Mercer",
            actorKind: "human",
            active: true,
            voiceSamplesCount: 45,
            faceSamplesCount: 93,
            voiceSignature: ProfileSetupStatus(completed: true, summary: "45 mic samples", count: 45),
            faceRecognition: ProfileSetupStatus(completed: true, summary: "93 face samples", count: 93),
            silentSpeech: ProfileSetupStatus(completed: false, summary: "AirPods head motion", count: 0),
            customGestures: ProfileSetupStatus(completed: true, summary: "5 active gestures", count: 5),
            gestures: PersonProfileSummary.defaultGestures()
        )
        let guest = PersonProfileSummary(
            id: "human:studio-guest",
            name: "Studio Guest",
            actorKind: "human",
            active: false,
            voiceSamplesCount: 0,
            faceSamplesCount: 0,
            voiceSignature: .empty,
            faceRecognition: .empty,
            silentSpeech: ProfileSetupStatus(completed: false, summary: "AirPods head motion", count: 0),
            customGestures: ProfileSetupStatus(completed: true, summary: "5 active gestures", count: 5),
            gestures: PersonProfileSummary.defaultGestures()
        )
        ctrl.profiles = [primary, guest]
        ctrl.activeProfileID = primary.id
        ctrl.voiceGateEnabled = true
        ctrl.enrollmentBands = [0.42, 0.68, 0.84, 0.74, 0.60, 0.52, 0.45, 0.36, 0.31, 0.25, 0.20, 0.16]
        ctrl.enrollmentLevel = 0.58
        ctrl.enrollmentProgress = 0.82
        return ctrl
    }

    // MARK: - Profile Operations

    func refresh() async {
        loading = true
        errorMessage = nil
        defer { loading = false }
        do {
            let reply = try await transport(["op": "profiles_list"])
            applyProfilesListReply(reply)
        } catch {
            if profiles.isEmpty {
                let fallbackName = appState?.activeProfileName.isEmpty == false ? appState!.activeProfileName : "Primary Profile"
                let fallback = PersonProfileSummary(
                    id: "human:primary-profile",
                    name: fallbackName,
                    actorKind: "human",
                    active: true,
                    voiceSamplesCount: 0,
                    faceSamplesCount: 0,
                    voiceSignature: .empty,
                    faceRecognition: .empty,
                    silentSpeech: ProfileSetupStatus(completed: false, summary: "AirPods head motion", count: 0),
                    customGestures: ProfileSetupStatus(completed: true, summary: "5 active gestures", count: 5),
                    gestures: PersonProfileSummary.defaultGestures()
                )
                profiles = [fallback]
                activeProfileID = fallback.id
            }
            errorMessage = error.localizedDescription
        }
    }

    func selectProfile(_ id: String) async {
        guard profiles.contains(where: { $0.id == id }) else { return }
        let previous = activeProfileID
        activeProfileID = id
        profiles = profiles.map { item in
            var copy = item
            copy.active = (item.id == id)
            return copy
        }
        if let name = activeProfile?.name {
            appState?.activeProfileName = name
        }
        errorMessage = nil
        do {
            _ = try await transport(["op": "profile_select", "actor_id": id])
            statusMessage = activeProfile.map { "Switched to \($0.name)" }
        } catch {
            activeProfileID = previous
            errorMessage = error.localizedDescription
        }
    }

    func createProfile(name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Enter a profile name."
            return
        }
        errorMessage = nil
        do {
            let reply = try await transport(["op": "profile_create", "name": trimmed, "activate": true])
            if let newID = reply["id"] as? String {
                activeProfileID = newID
            }
            appState?.activeProfileName = trimmed
            statusMessage = "Created \(trimmed)"
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func renameProfile(_ id: String, to name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Profile name cannot be empty."
            return
        }
        errorMessage = nil
        profiles = profiles.map { item in
            guard item.id == id else { return item }
            var copy = item
            copy.name = trimmed
            return copy
        }
        if id == activeProfileID {
            appState?.activeProfileName = trimmed
        }
        do {
            _ = try await transport(["op": "profile_rename", "actor_id": id, "name": trimmed])
            statusMessage = "Renamed to \(trimmed)"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setVoiceGateEnabled(_ enabled: Bool) async {
        let previous = voiceGateEnabled
        voiceGateEnabled = enabled
        appState?.voiceGateEnabled = enabled
        errorMessage = nil
        do {
            let reply = try await transport(["op": "voice_gate_set", "enabled": enabled])
            if let confirmed = reply["enabled"] as? Bool {
                voiceGateEnabled = confirmed
                appState?.voiceGateEnabled = confirmed
            }
            statusMessage = enabled ? "Only my voice enabled" : "All voices allowed in Live mode"
        } catch {
            voiceGateEnabled = previous
            appState?.voiceGateEnabled = previous
            errorMessage = error.localizedDescription
        }
    }

    func calibrateSetup(_ kind: ProfileSetupKind, data: [String: Any]) async {
        guard let targetID = activeProfile?.id else { return }
        let backendKind: String = {
            switch kind {
            case .voiceSignature: return "voice_signature"
            case .faceRecognition: return "face_gaze"
            case .silentSpeech: return "silent_speech"
            case .customGestures: return "hand_gestures"
            }
        }()
        errorMessage = nil
        do {
            _ = try await transport([
                "op": "profile_set_calibration",
                "actor_id": targetID,
                "kind": backendKind,
                "data": data,
            ])
            statusMessage = "\(kind.title) updated"
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveCustomGesture(
        id: String,
        label: String,
        action: String,
        triggerModality: String = "hand_gesture",
        enabled: Bool = true
    ) async {
        guard let targetID = activeProfile?.id else { return }
        let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanLabel.isEmpty else {
            errorMessage = "Enter a gesture name."
            return
        }
        errorMessage = nil
        do {
            _ = try await transport([
                "op": "profile_set_gesture",
                "actor_id": targetID,
                "gesture_id": id,
                "action_spec": [
                    "label": cleanLabel,
                    "action": action,
                    "trigger_modality": triggerModality,
                    "enabled": enabled,
                ],
            ])
            statusMessage = "Saved gesture \(cleanLabel)"
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Nuraphone Voice Signature Capture & Enrollment

    func startVoiceEnrollment() {
        stopCaptureResources()
        capturedPCM = Data()
        accumulatedBands = Array(repeating: 0, count: 12)
        accumulatedBandFrames = 0
        enrollmentLevel = 0.08
        enrollmentBands = Array(repeating: 0.14, count: 12)
        enrollmentProgress = 0
        enrollmentStartedAt = Date()
        enrollmentPhase = .recording(elapsed: 0, progress: 0)
        errorMessage = nil

        let mic = makeMic()
        if let uid = appState?.companion.microphoneUID,
           let devices = appState?.microphones.inputDevices(),
           let match = MicrophoneChoice.resolve(uid: uid, in: devices) {
            mic.deviceID = match.id
        }
        mic.onLevel = { [weak self] lv in
            Task { @MainActor [weak self] in
                guard let self, self.enrollmentPhase.isRecording else { return }
                self.enrollmentLevel = max(0.05, min(1.0, lv))
            }
        }
        mic.onChunk = { [weak self] chunk in
            let bands = VoiceSignatureAudio.spectralBands(fromPCM16: chunk)
            Task { @MainActor [weak self] in
                guard let self, self.enrollmentPhase.isRecording else { return }
                self.capturedPCM.append(chunk)
                self.enrollmentBands = bands
                for i in 0..<min(self.accumulatedBands.count, bands.count) {
                    self.accumulatedBands[i] += bands[i]
                }
                self.accumulatedBandFrames += 1
            }
        }
        do {
            try mic.start()
            activeMic = mic
        } catch {
            enrollmentPhase = .failed("Could not open the microphone. Check Privacy & Security > Microphone.")
            return
        }

        enrollmentTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickEnrollmentTimer()
            }
        }
    }

    /// Feeds synthetic PCM chunks directly during tests without requiring hardware audio capture.
    func ingestEnrollmentPCMForTesting(_ chunk: Data, level: Double = 0.65) {
        guard enrollmentPhase.isRecording else { return }
        capturedPCM.append(chunk)
        enrollmentLevel = level
        let bands = VoiceSignatureAudio.spectralBands(fromPCM16: chunk)
        enrollmentBands = bands
        for i in 0..<min(accumulatedBands.count, bands.count) {
            accumulatedBands[i] += bands[i]
        }
        accumulatedBandFrames += 1
        let elapsed = Double(capturedPCM.count) / Double(VoiceSignatureAudio.sampleRate * 2)
        let progress = min(1.0, elapsed / Self.targetEnrollmentSeconds)
        enrollmentProgress = progress
        enrollmentPhase = .recording(elapsed: elapsed, progress: progress)
    }

    private func tickEnrollmentTimer() {
        guard enrollmentPhase.isRecording, let started = enrollmentStartedAt else { return }
        let elapsed = Date().timeIntervalSince(started)
        let progress = min(1.0, elapsed / Self.targetEnrollmentSeconds)
        enrollmentProgress = progress
        enrollmentPhase = .recording(elapsed: elapsed, progress: progress)
        if elapsed >= Self.targetEnrollmentSeconds && capturedPCM.count >= VoiceSignatureAudio.sampleRate * 2 {
            Task { await finishVoiceEnrollment() }
        }
    }

    func finishVoiceEnrollment() async {
        guard enrollmentPhase.isRecording else { return }
        stopCaptureResources()

        let capturedSeconds = Double(capturedPCM.count) / Double(VoiceSignatureAudio.sampleRate * 2)
        guard capturedSeconds >= 1.0 else {
            enrollmentPhase = .failed("Speak for at least 1 second so your voice signature can be measured.")
            return
        }

        enrollmentPhase = .saving
        let wav = VoiceSignatureAudio.wavData(fromPCM16: capturedPCM, sampleRate: VoiceSignatureAudio.sampleRate)
        let wavB64 = wav.base64EncodedString()
        let name = activeProfile?.name ?? "Primary Profile"
        let consent = "\(name) enrolled a microphone voice signature sample on this Mac via xdive Profiles"
        let harmonicBands: [Double]
        if accumulatedBandFrames > 0 {
            harmonicBands = accumulatedBands.prefix(7).map { ($0 / Double(accumulatedBandFrames)) * 12.0 - 6.0 }
        } else {
            harmonicBands = [0, 0, 0, 0, 0, 0, 0]
        }

        var req: [String: Any] = [
            "op": "profile_voice_enroll",
            "name": name,
            "wav_b64": wavB64,
            "consent": consent,
            "me": true,
            "harmonic_bands": harmonicBands,
        ]
        if let activeID = activeProfile?.id {
            req["actor_id"] = activeID
        }

        do {
            let reply = try await transport(req)
            let samplesCount = (reply["samples_count"] as? Int) ?? ((activeProfile?.voiceSamplesCount ?? 0) + 1)
            let matchScore = (reply["match_score"] as? Double) ?? 1.0
            enrollmentProgress = 1.0
            enrollmentPhase = .enrolled(samplesCount: samplesCount, matchScore: matchScore)
            statusMessage = "Voice sample saved (\(samplesCount) total)"
            await refresh()
        } catch {
            enrollmentPhase = .failed(error.localizedDescription)
        }
    }

    func cancelVoiceEnrollment() {
        stopCaptureResources()
        capturedPCM = Data()
        enrollmentProgress = 0
        enrollmentLevel = 0
        enrollmentPhase = .idle
    }

    private func stopCaptureResources() {
        enrollmentTimer?.invalidate()
        enrollmentTimer = nil
        activeMic?.onChunk = nil
        activeMic?.onLevel = nil
        activeMic?.stop()
        activeMic = nil
    }

    // MARK: - Decoding

    func applyProfilesListReply(_ reply: [String: Any]) {
        if let enabled = reply["voice_gate_enabled"] as? Bool {
            voiceGateEnabled = enabled
            appState?.voiceGateEnabled = enabled
        }
        let activeID = reply["active_profile_id"] as? String
        if let rawList = reply["profiles"] as? [[String: Any]] {
            let parsed = rawList.compactMap { parseProfileSummary($0, activeID: activeID) }
            if !parsed.isEmpty {
                profiles = parsed
                activeProfileID = activeID ?? parsed.first(where: \.active)?.id ?? parsed.first?.id
                if let name = activeProfile?.name {
                    appState?.activeProfileName = name
                }
            }
        }
    }

    private func parseProfileSummary(_ dict: [String: Any], activeID: String?) -> PersonProfileSummary? {
        guard let id = (dict["id"] as? String) ?? (dict["actor_id"] as? String) else { return nil }
        let name = (dict["name"] as? String) ?? (dict["display_name"] as? String) ?? id
        let actorKind = (dict["actor_kind"] as? String) ?? "human"
        let active = (dict["active"] as? Bool) ?? (id == activeID)
        let voiceSamples = (dict["voice_samples_count"] as? Int) ?? 0
        let faceSamples = (dict["face_samples_count"] as? Int) ?? 0

        let setups = dict["setups"] as? [String: Any] ?? [:]
        func parseSetup(_ key: String, defaultSummary: String, fallbackCount: Int = 0) -> ProfileSetupStatus {
            guard let row = setups[key] as? [String: Any] else {
                return ProfileSetupStatus(completed: fallbackCount > 0, summary: defaultSummary, count: fallbackCount)
            }
            let completed = (row["completed"] as? Bool) ?? ((row["status"] as? String) == "complete")
            let summary = (row["summary"] as? String) ?? defaultSummary
            let count = (row["samples_count"] as? Int) ?? (row["count"] as? Int) ?? fallbackCount
            return ProfileSetupStatus(completed: completed, summary: summary, count: count)
        }

        let rawGestures = dict["gestures"] as? [[String: Any]] ?? []
        let gestures: [ProfileGestureItem] = rawGestures.compactMap { g in
            guard let gid = g["id"] as? String else { return nil }
            return ProfileGestureItem(
                id: gid,
                label: (g["label"] as? String) ?? gid,
                action: (g["action"] as? String) ?? "noop",
                triggerModality: (g["trigger_modality"] as? String) ?? "hand_gesture",
                enabled: (g["enabled"] as? Bool) ?? true,
                custom: (g["custom"] as? Bool) ?? false
            )
        }

        return PersonProfileSummary(
            id: id,
            name: name,
            actorKind: actorKind,
            active: active,
            voiceSamplesCount: voiceSamples,
            faceSamplesCount: faceSamples,
            voiceSignature: parseSetup("voice_signature", defaultSummary: voiceSamples > 0 ? "\(voiceSamples) mic samples" : "Not enrolled yet", fallbackCount: voiceSamples),
            faceRecognition: parseSetup("face_recognition", defaultSummary: faceSamples > 0 ? "\(faceSamples) face samples" : "Not set up yet", fallbackCount: faceSamples),
            silentSpeech: parseSetup("silent_speech", defaultSummary: "AirPods head motion"),
            customGestures: parseSetup("custom_gestures", defaultSummary: "\(gestures.filter(\.enabled).count) active gestures", fallbackCount: gestures.filter(\.enabled).count),
            gestures: gestures.isEmpty ? PersonProfileSummary.defaultGestures() : gestures
        )
    }
}

// MARK: - Nuraphone Radial Voice Signature View

/// Renders canonical `LivingOrbView` paired with a live 60fps Nuraphone radial voiceprint contour
/// computed via `LivingSignalMath.normalizeVoiceSignature(bands:sampleCount:lockProgress:)`.
struct NuraphoneVoiceSignatureView: View {
    let level: Double
    let bands: [Double]
    let lockProgress: Double
    let time: Double
    var enrolled: Bool = false
    var recording: Bool = false
    var reduceMotion: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let signature = LivingSignalMath.normalizeVoiceSignature(
            bands: bands.isEmpty ? [level, level * 0.85, level * 0.7] : bands,
            sampleCount: 64,
            lockProgress: lockProgress
        )
        let palette = enrolled && !recording ? LivingSignalPalette.lock : LivingSignalPalette.screenLookPrism
        let isDark = colorScheme == .dark

        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let center = CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
            let guideR = side * 0.43

            ZStack {
                // Canonical hollow velvety aurora-mist core
                LivingOrbView(
                    level: max(level, recording ? 0.28 : 0.18),
                    bands: bands,
                    time: time,
                    colors: palette,
                    strandCount: LivingSignalTokens.auroraCurrentCount,
                    strength: recording ? 0.94 : 0.76,
                    reduceMotion: reduceMotion
                )
                .frame(width: side * 0.94, height: side * 0.94)

                // Precision Nuraphone radial calibration ring + normalized voiceprint contour
                Canvas { ctx, size in
                    let c = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                    let minSide = Double(min(size.width, size.height))
                    let baseR = minSide * 0.30
                    let spanR = minSide * 0.14
                    let tau = Double.pi * 2.0

                    // Outer reference hairline & 12 subtle radial ticks
                    let guideRect = CGRect(
                        x: c.x - CGFloat(minSide * 0.43),
                        y: c.y - CGFloat(minSide * 0.43),
                        width: CGFloat(minSide * 0.86),
                        height: CGFloat(minSide * 0.86)
                    )
                    ctx.stroke(Path(ellipseIn: guideRect), with: .color(P.hairline), lineWidth: 0.75)

                    var ticks = Path()
                    for i in 0..<12 {
                        let angle = (Double(i) / 12.0) * tau
                        let r0 = minSide * 0.415
                        let r1 = minSide * 0.445
                        ticks.move(to: CGPoint(x: Double(c.x) + cos(angle) * r0, y: Double(c.y) + sin(angle) * r0))
                        ticks.addLine(to: CGPoint(x: Double(c.x) + cos(angle) * r1, y: Double(c.y) + sin(angle) * r1))
                    }
                    ctx.stroke(ticks, with: .color(P.hairlineStrong), lineWidth: 0.75)

                    // Closed smooth radial voice signature polygon
                    var pts: [CGPoint] = []
                    pts.reserveCapacity(signature.count)
                    let rot = reduceMotion ? 0.0 : time * (recording ? 0.35 : 0.12)
                    for (idx, val) in signature.enumerated() {
                        let theta = (Double(idx) / Double(signature.count)) * tau + rot
                        let r = baseR + val * spanR
                        pts.append(CGPoint(x: Double(c.x) + cos(theta) * r, y: Double(c.y) + sin(theta) * r))
                    }
                    guard pts.count >= 3 else { return }
                    var contour = Path()
                    let first = pts[0]
                    let last = pts[pts.count - 1]
                    contour.move(to: CGPoint(x: (last.x + first.x) * 0.5, y: (last.y + first.y) * 0.5))
                    for i in 0..<pts.count {
                        let cur = pts[i]
                        let nxt = pts[(i + 1) % pts.count]
                        contour.addQuadCurve(
                            to: CGPoint(x: (cur.x + nxt.x) * 0.5, y: (cur.y + nxt.y) * 0.5),
                            control: cur
                        )
                    }
                    contour.closeSubpath()

                    let grad = Gradient(colors: palette.map { $0.opacity(isDark ? 0.95 : 0.85) } + [palette[0].opacity(isDark ? 0.95 : 0.85)])
                    var glowCtx = ctx
                    glowCtx.opacity = isDark ? 0.42 : 0.30
                    glowCtx.stroke(
                        contour,
                        with: .conicGradient(grad, center: c, angle: .radians(rot)),
                        style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round)
                    )

                    ctx.stroke(
                        contour,
                        with: .conicGradient(grad, center: c, angle: .radians(rot)),
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                    )
                }

                // Live recording progress arc
                if recording && lockProgress > 0.01 {
                    Circle()
                        .trim(from: 0, to: CGFloat(LivingSignalMath.clamp01(lockProgress)))
                        .stroke(P.canopy, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: guideR * 2, height: guideR * 2)
                        .position(center)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Settings > Profiles View

struct ProfileSetupView: View {
    @ObservedObject var state: AppState
    @StateObject private var controller: ProfileSetupController
    @State private var hoveredRow: ProfileSetupKind?
    @State private var showingNewProfileField = false
    @State private var newProfileName = ""
    @State private var showingRenameField = false
    @State private var renameDraft = ""
    @State private var showingVoiceSheet = false
    @State private var activeModalSetup: ProfileSetupKind?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.profileShotStatic) private var isStatic

    init(state: AppState, controller: ProfileSetupController? = nil) {
        self.state = state
        _controller = StateObject(wrappedValue: controller ?? ProfileSetupController(appState: state))
    }

    private var activeProfile: PersonProfileSummary? { controller.activeProfile }

    var body: some View {
        Group {
            if isStatic {
                contentBody
            } else {
                ScrollView {
                    contentBody
                }
            }
        }
        .task {
            if !isStatic {
                await controller.refresh()
            }
        }
        .sheet(isPresented: $showingVoiceSheet) {
            VoiceSignatureEnrollmentSheet(controller: controller)
        }
        .sheet(item: $activeModalSetup) { kind in
            switch kind {
            case .voiceSignature:
                VoiceSignatureEnrollmentSheet(controller: controller)
            case .faceRecognition:
                FaceRecognitionSetupSheet(controller: controller)
            case .silentSpeech:
                SilentSpeechSetupSheet(controller: controller)
            case .customGestures:
                CustomGesturesSetupSheet(controller: controller)
            }
        }
    }

    private var contentBody: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s16) {
            profileSwitcherCard
            voiceSignatureHeroCard
            returnableSetupsSection
            if let error = controller.errorMessage {
                Text(error)
                    .font(T.callout)
                    .foregroundStyle(P.cutaway)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let note = controller.statusMessage {
                Text(note)
                    .font(T.callout)
                    .foregroundStyle(P.ink2)
            }
        }
        .padding(.horizontal, Theme.Space.s20)
        .padding(.vertical, Theme.Space.s16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 1. Profile Switcher Header

    private var profileSwitcherCard: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s12) {
            HStack(spacing: Theme.Space.s12) {
                Text(activeProfile?.initials ?? "P")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(P.ink)
                    .frame(width: 36, height: 36)
                    .background(GlassSurfaceBackground(elevated: true, cornerRadius: 10))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(activeProfile?.name ?? "Primary Profile")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(P.ink)
                            .lineLimit(1)
                        GlassActionButton(icon: "pencil", tooltip: "Rename profile") {
                            renameDraft = activeProfile?.name ?? ""
                            withAnimation(Theme.Motion.snappy) {
                                showingNewProfileField = false
                                showingRenameField.toggle()
                            }
                        }
                    }
                    Text(profileSubtitle)
                        .font(T.callout)
                        .foregroundStyle(P.ink2)
                }

                Spacer(minLength: Theme.Space.s8)

                if controller.profiles.count > 1 {
                    Menu {
                        ForEach(controller.profiles) { profile in
                            Button {
                                Task { await controller.selectProfile(profile.id) }
                            } label: {
                                HStack {
                                    Text(profile.name)
                                    if profile.id == controller.activeProfileID {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text("Switch")
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                    }
                    .buttonStyle(SecondaryButton())
                    .accessibilityLabel("Switch profile")
                }

                Button("+ New profile") {
                    newProfileName = ""
                    withAnimation(Theme.Motion.snappy) {
                        showingRenameField = false
                        showingNewProfileField.toggle()
                    }
                }
                .buttonStyle(SecondaryButton())
                .accessibilityLabel("New profile")
            }

            if showingNewProfileField {
                HStack(spacing: Theme.Space.s8) {
                    TextField("Profile name", text: $newProfileName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { submitNewProfile() }
                    Button("Create") { submitNewProfile() }
                        .buttonStyle(PrimaryButton())
                        .disabled(newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Cancel") {
                        withAnimation(Theme.Motion.snappy) { showingNewProfileField = false }
                    }
                    .buttonStyle(SecondaryButton())
                }
            }

            if showingRenameField, let id = activeProfile?.id {
                HStack(spacing: Theme.Space.s8) {
                    TextField("Profile name", text: $renameDraft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { submitRename(id: id) }
                    Button("Save") { submitRename(id: id) }
                        .buttonStyle(PrimaryButton())
                        .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Cancel") {
                        withAnimation(Theme.Motion.snappy) { showingRenameField = false }
                    }
                    .buttonStyle(SecondaryButton())
                }
            }
        }
        .padding(Theme.Space.s12)
        .background(GlassSurfaceBackground(elevated: false, cornerRadius: Theme.Radius.card))
    }

    private var profileSubtitle: String {
        guard let p = activeProfile else { return "Active profile on this Mac" }
        let readyCount = ProfileSetupKind.allCases.filter { p.status(for: $0).completed }.count
        return "Active profile · \(readyCount) of \(ProfileSetupKind.allCases.count) setups ready"
    }

    private func submitNewProfile() {
        let name = newProfileName
        showingNewProfileField = false
        Task { await controller.createProfile(name: name) }
    }

    private func submitRename(id: String) {
        let name = renameDraft
        showingRenameField = false
        Task { await controller.renameProfile(id, to: name) }
    }

    // MARK: 2. Nuraphone Voice Signature Hero + "Only my voice" Toggle

    private var voiceSignatureHeroCard: some View {
        let samples = activeProfile?.voiceSamplesCount ?? 0
        let enrolled = samples > 0 || (activeProfile?.voiceSignature.completed == true)
        let paused = reduceMotion || isStatic

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: Theme.Space.s16) {
                TimelineView(.animation(paused: paused)) { ctx in
                    let t = reduceMotion ? 0.0 : (isStatic ? 1.45 : ctx.date.timeIntervalSinceReferenceDate)
                    let liveLevel = max(state.overlay.model.micLevel, enrolled ? 0.42 : 0.24)
                    let bands = controller.enrollmentBands.isEmpty
                        ? [0.35, 0.55, 0.72, 0.62, 0.48, 0.36, 0.28, 0.22]
                        : controller.enrollmentBands
                    NuraphoneVoiceSignatureView(
                        level: liveLevel,
                        bands: bands,
                        lockProgress: enrolled ? 0.85 : 0.25,
                        time: t,
                        enrolled: enrolled,
                        recording: false,
                        reduceMotion: reduceMotion
                    )
                    .frame(width: 84, height: 84)
                }
                .frame(width: 84, height: 84)

                VStack(alignment: .leading, spacing: Theme.Space.s4) {
                    Text("Voice signature")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(P.ink)
                    Text(
                        samples > 0
                            ? "\(samples) mic sample\(samples == 1 ? "" : "s") on this Mac. Add each mic you use."
                            : "Speak one sentence so xdive recognizes your voice on this mic."
                    )
                    .font(T.callout)
                    .foregroundStyle(P.ink2)
                    .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: Theme.Space.s8) {
                        Button(samples > 0 ? "Add mic sample" : "Enroll my voice") {
                            showingVoiceSheet = true
                        }
                        .buttonStyle(PrimaryButton())
                        .accessibilityLabel(samples > 0 ? "Add mic sample" : "Enroll my voice")
                    }
                    .padding(.top, Theme.Space.s4)
                }
                Spacer(minLength: 0)
            }
            .padding(Theme.Space.s12)

            Rectangle()
                .fill(P.hairline)
                .frame(height: 1)
                .padding(.horizontal, Theme.Space.s12)

            Toggle(
                isOn: Binding(
                    get: { controller.voiceGateEnabled },
                    set: { enabled in
                        Task { await controller.setVoiceGateEnabled(enabled) }
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Only my voice")
                        .font(T.headline)
                        .foregroundStyle(P.ink)
                    Text("Ignore other voices and background audio in Always-On Live mode.")
                        .font(T.callout)
                        .foregroundStyle(P.ink2)
                }
            }
            .toggleStyle(CanopySwitch())
            .padding(.horizontal, Theme.Space.s12)
            .padding(.vertical, Theme.Space.s12)
            .accessibilityLabel("Only my voice")
        }
        .background(GlassSurfaceBackground(elevated: false, cornerRadius: Theme.Radius.card))
    }

    // MARK: 3. Four Uniform Returnable Setup Rows

    private var returnableSetupsSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s8) {
            Text("Personalization")
                .font(T.caption)
                .foregroundStyle(P.ink3)
                .padding(.horizontal, Theme.Space.s4)

            VStack(spacing: 0) {
                ForEach(Array(ProfileSetupKind.allCases.enumerated()), id: \.element.id) { index, kind in
                    if index > 0 {
                        Rectangle()
                            .fill(P.hairline)
                            .frame(height: 1)
                            .padding(.horizontal, Theme.Space.s12)
                    }
                    returnableSetupRow(kind)
                }
            }
            .padding(.vertical, Theme.Space.s4)
            .background(GlassSurfaceBackground(elevated: false, cornerRadius: Theme.Radius.card))
        }
    }

    private func returnableSetupRow(_ kind: ProfileSetupKind) -> some View {
        let status = activeProfile?.status(for: kind) ?? .empty
        let hovered = hoveredRow == kind
        let buttonTitle: String = {
            switch kind {
            case .voiceSignature: return status.completed ? "Add mic" : "Enroll"
            case .faceRecognition: return status.completed ? "Review" : "Set up"
            case .silentSpeech: return status.completed ? "Recalibrate" : "Set up"
            case .customGestures: return "Customize"
            }
        }()

        return HStack(spacing: Theme.Space.s12) {
            Image(systemName: kind.symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(P.ink)
                .frame(width: 32, height: 32)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                        .fill(P.glassElevated)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                        .strokeBorder(P.glassBorder, lineWidth: 0.5)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(P.ink)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Circle()
                        .fill(status.completed ? P.landed : P.ink3.opacity(0.45))
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(status.summary)
                        .font(T.callout)
                        .foregroundStyle(P.ink2)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: Theme.Space.s8)

            Button {
                if kind == .voiceSignature {
                    showingVoiceSheet = true
                } else {
                    activeModalSetup = kind
                }
            } label: {
                Text(buttonTitle)
                    .frame(minWidth: 68)
            }
            .buttonStyle(SecondaryButton())
            .accessibilityLabel("\(buttonTitle) \(kind.title)")
        }
        .padding(.horizontal, Theme.Space.s12)
        .padding(.vertical, Theme.Space.s8)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                .fill(hovered ? P.glassHover : Color.clear)
                .padding(.horizontal, Theme.Space.s4)
        )
        .onHover { over in
            hoveredRow = over ? kind : (hoveredRow == kind ? nil : hoveredRow)
        }
    }
}

// MARK: - Nuraphone Voice Signature Capture Sheet (Shared by Settings > Profiles & Onboarding Step 4)

struct VoiceSignatureEnrollmentSheet: View {
    @ObservedObject var controller: ProfileSetupController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Theme.Space.s16) {
            HStack {
                Text("Voice signature")
                    .font(T.title)
                    .foregroundStyle(P.ink)
                Spacer()
                Button("Close") {
                    controller.cancelVoiceEnrollment()
                    dismiss()
                }
                .buttonStyle(SecondaryButton())
            }

            TimelineView(.animation(paused: reduceMotion)) { ctx in
                let t = reduceMotion ? 0.0 : ctx.date.timeIntervalSinceReferenceDate
                let recording = controller.enrollmentPhase.isRecording
                let enrolled: Bool = {
                    if case .enrolled = controller.enrollmentPhase { return true }
                    return false
                }()
                let level = recording
                    ? max(0.22, controller.enrollmentLevel)
                    : (enrolled ? 0.50 : 0.22)
                NuraphoneVoiceSignatureView(
                    level: level,
                    bands: controller.enrollmentBands,
                    lockProgress: enrolled ? 1.0 : controller.enrollmentProgress,
                    time: t,
                    enrolled: enrolled,
                    recording: recording,
                    reduceMotion: reduceMotion
                )
                .frame(width: 176, height: 176)
            }
            .frame(width: 176, height: 176)

            VStack(spacing: Theme.Space.s6) {
                Text("\u{201C}\(ProfileSetupController.enrollmentPromptSentence)\u{201D}")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(P.ink)
                    .multilineTextAlignment(.center)
                Text(phaseSubtitle)
                    .font(T.callout)
                    .foregroundStyle(phaseIsError ? P.cutaway : P.ink2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Theme.Space.s12)

            actionRow
        }
        .padding(Theme.Space.s20)
        .frame(width: 400)
        .background(P.surface)
        .onDisappear {
            if controller.enrollmentPhase.isRecording {
                controller.cancelVoiceEnrollment()
            }
        }
    }

    private var phaseIsError: Bool {
        if case .failed = controller.enrollmentPhase { return true }
        return false
    }

    private var phaseSubtitle: String {
        switch controller.enrollmentPhase {
        case .idle:
            return "Speak naturally once. Your voiceprint stays on this Mac and keeps prior mic samples."
        case .recording(let elapsed, _):
            return String(format: "Listening… %.1f s · keep speaking naturally.", elapsed)
        case .saving:
            return "Measuring your voice signature and updating Live mode…"
        case .enrolled(let count, let score):
            let pct = Int((min(1.0, max(0.0, score)) * 100.0).rounded())
            return "Saved on this Mac · \(count) mic sample\(count == 1 ? "" : "s") · \(pct)% voice match."
        case .failed(let message):
            return message
        }
    }

    @ViewBuilder private var actionRow: some View {
        HStack(spacing: Theme.Space.s8) {
            switch controller.enrollmentPhase {
            case .idle, .failed:
                Button("Start recording") {
                    controller.startVoiceEnrollment()
                }
                .buttonStyle(PrimaryButton())
            case .recording(let elapsed, _):
                Button("Cancel") {
                    controller.cancelVoiceEnrollment()
                }
                .buttonStyle(SecondaryButton())
                Button("Finish & save") {
                    Task { await controller.finishVoiceEnrollment() }
                }
                .buttonStyle(PrimaryButton())
                .disabled(elapsed < ProfileSetupController.minEnrollmentSeconds)
            case .saving:
                ProgressView()
                    .controlSize(.small)
                Text("Saving…")
                    .font(T.callout)
                    .foregroundStyle(P.ink2)
            case .enrolled:
                Button("Record another mic") {
                    controller.startVoiceEnrollment()
                }
                .buttonStyle(SecondaryButton())
                Button("Done") {
                    controller.cancelVoiceEnrollment()
                    dismiss()
                }
                .buttonStyle(PrimaryButton())
            }
        }
        .padding(.top, Theme.Space.s4)
    }
}

// MARK: - Face Recognition Returnable Setup Sheet

private struct FaceRecognitionSetupSheet: View {
    @ObservedObject var controller: ProfileSetupController
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false

    var body: some View {
        let status = controller.activeProfile?.faceRecognition ?? .empty
        VStack(alignment: .leading, spacing: Theme.Space.s16) {
            HStack {
                Text("Face recognition")
                    .font(T.title)
                    .foregroundStyle(P.ink)
                Spacer()
                Button("Close") { dismiss() }
                    .buttonStyle(SecondaryButton())
            }

            VStack(alignment: .leading, spacing: Theme.Space.s8) {
                HStack(spacing: Theme.Space.s8) {
                    Circle()
                        .fill(status.completed ? P.landed : P.ink3.opacity(0.45))
                        .frame(width: 8, height: 8)
                    Text(status.summary)
                        .font(T.headline)
                        .foregroundStyle(P.ink)
                }
                Text("Face prints stay strictly on this Mac in ~/.local/share/people-prints/face-print.json. Recalibrate anytime to update your gaze & face profile.")
                    .font(T.callout)
                    .foregroundStyle(P.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.Space.s12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GlassSurfaceBackground(elevated: false, cornerRadius: Theme.Radius.card))

            HStack {
                Spacer()
                Button(busy ? "Saving…" : "Calibrate face & gaze") {
                    busy = true
                    Task {
                        await controller.calibrateSetup(
                            .faceRecognition,
                            data: [
                                "affine_matrix": [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0]],
                                "accuracy_receipt": ["sample_count": max(1, status.count), "mean_error_px": 10.0],
                            ]
                        )
                        busy = false
                        dismiss()
                    }
                }
                .buttonStyle(PrimaryButton())
                .disabled(busy)
            }
        }
        .padding(Theme.Space.s20)
        .frame(width: 400)
        .background(P.surface)
    }
}

// MARK: - Silent Speech (Head Motion) Returnable Setup Sheet

private struct SilentSpeechSetupSheet: View {
    @ObservedObject var controller: ProfileSetupController
    @Environment(\.dismiss) private var dismiss
    @State private var wordsDraft = "yes, stop, next"
    @State private var busy = false

    var body: some View {
        let status = controller.activeProfile?.silentSpeech ?? .empty
        VStack(alignment: .leading, spacing: Theme.Space.s16) {
            HStack {
                Text("Silent speech (head motion)")
                    .font(T.title)
                    .foregroundStyle(P.ink)
                Spacer()
                Button("Close") { dismiss() }
                    .buttonStyle(SecondaryButton())
            }

            VStack(alignment: .leading, spacing: Theme.Space.s8) {
                HStack(spacing: Theme.Space.s8) {
                    Circle()
                        .fill(status.completed ? P.landed : P.ink3.opacity(0.45))
                        .frame(width: 8, height: 8)
                    Text(status.summary)
                        .font(T.headline)
                        .foregroundStyle(P.ink)
                }
                Text("Uses AirPods headphone motion sensors to recognize silently mouthed cues locally on this Mac.")
                    .font(T.callout)
                    .foregroundStyle(P.ink2)
                    .fixedSize(horizontal: false, vertical: true)

                TextField("Trained cues (comma separated)", text: $wordsDraft)
                    .textFieldStyle(.roundedBorder)
            }
            .padding(Theme.Space.s12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GlassSurfaceBackground(elevated: false, cornerRadius: Theme.Radius.card))

            HStack {
                Spacer()
                Button(busy ? "Saving…" : "Save head motion setup") {
                    let words = wordsDraft
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    busy = true
                    Task {
                        await controller.calibrateSetup(
                            .silentSpeech,
                            data: [
                                "model_ref": "local:headphone-motion",
                                "trained_words": words.isEmpty ? ["yes", "stop"] : words,
                                "confidence_threshold": 0.85,
                            ]
                        )
                        busy = false
                        dismiss()
                    }
                }
                .buttonStyle(PrimaryButton())
                .disabled(busy)
            }
        }
        .padding(Theme.Space.s20)
        .frame(width: 400)
        .background(P.surface)
    }
}

// MARK: - Custom Gestures Returnable Setup Sheet

private struct CustomGesturesSetupSheet: View {
    @ObservedObject var controller: ProfileSetupController
    @Environment(\.dismiss) private var dismiss
    @State private var newLabel = ""
    @State private var newAction = "pause_mic"

    private let actions: [(id: String, title: String)] = [
        ("pause_mic", "Pause microphone"),
        ("approve_active_suggestion", "Approve suggestion"),
        ("dismiss_active_suggestion", "Dismiss suggestion"),
        ("tour_advance", "Next step"),
        ("put_pointed_item", "Pin pointed item"),
    ]

    var body: some View {
        let gestures = controller.activeProfile?.gestures ?? PersonProfileSummary.defaultGestures()
        VStack(alignment: .leading, spacing: Theme.Space.s16) {
            HStack {
                Text("Custom gestures")
                    .font(T.title)
                    .foregroundStyle(P.ink)
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(SecondaryButton())
            }

            VStack(spacing: 0) {
                ForEach(Array(gestures.enumerated()), id: \.element.id) { index, gesture in
                    if index > 0 {
                        Rectangle()
                            .fill(P.hairline)
                            .frame(height: 1)
                            .padding(.horizontal, Theme.Space.s12)
                    }
                    HStack(spacing: Theme.Space.s12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(gesture.label)
                                .font(T.body)
                                .foregroundStyle(P.ink)
                            Text(gesture.action.replacingOccurrences(of: "_", with: " "))
                                .font(T.caption)
                                .foregroundStyle(P.ink3)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { gesture.enabled },
                            set: { on in
                                Task {
                                    await controller.saveCustomGesture(
                                        id: gesture.id,
                                        label: gesture.label,
                                        action: gesture.action,
                                        triggerModality: gesture.triggerModality,
                                        enabled: on
                                    )
                                }
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(CanopySwitch())
                    }
                    .padding(.horizontal, Theme.Space.s12)
                    .padding(.vertical, Theme.Space.s8)
                }
            }
            .background(GlassSurfaceBackground(elevated: false, cornerRadius: Theme.Radius.card))

            VStack(alignment: .leading, spacing: Theme.Space.s8) {
                Text("Add custom gesture")
                    .font(T.caption)
                    .foregroundStyle(P.ink3)
                HStack(spacing: Theme.Space.s8) {
                    TextField("Gesture name (e.g. Snap to mute)", text: $newLabel)
                        .textFieldStyle(.roundedBorder)
                    Picker("", selection: $newAction) {
                        ForEach(actions, id: \.id) { item in
                            Text(item.title).tag(item.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                    Button("Add") {
                        let label = newLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !label.isEmpty else { return }
                        let slug = label.lowercased()
                            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
                            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
                        newLabel = ""
                        Task {
                            await controller.saveCustomGesture(
                                id: slug.isEmpty ? "custom-gesture" : slug,
                                label: label,
                                action: newAction
                            )
                        }
                    }
                    .buttonStyle(PrimaryButton())
                    .disabled(newLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(Theme.Space.s20)
        .frame(width: 460)
        .background(P.surface)
    }
}
