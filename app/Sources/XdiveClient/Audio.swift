import AudioToolbox
import AVFoundation
import Combine
import Foundation

/// Converts any PCM buffer to 24 kHz mono 16-bit little-endian samples.
public final class PCMConverter {
    public static let outputFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 24_000, channels: 1, interleaved: true)!
    let converter: AVAudioConverter

    public init?(from input: AVAudioFormat) {
        guard let c = AVAudioConverter(from: input, to: Self.outputFormat) else { return nil }
        // A discrete microphone layout has no speaker positions for a mono
        // downmix. Core Audio may return full buffers of zeros in that case.
        // Take the first input channel, leaving standard layouts unchanged.
        if input.channelCount > 1,
           input.channelLayout?.layoutTag == (kAudioChannelLayoutTag_DiscreteInOrder | input.channelCount) {
            c.channelMap = [0]
        }
        converter = c
    }

    public func convert(_ buffer: AVAudioPCMBuffer) -> [Int16] {
        let ratio = Self.outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 32)
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.outputFormat, frameCapacity: capacity) else { return [] }
        var fed = false
        var err: NSError?
        converter.convert(to: out, error: &err) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard err == nil, let p = out.int16ChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: p[0], count: Int(out.frameLength)))
    }
}

/// Collects samples and emits fixed-size chunks (default 40 ms at 24 kHz).
public struct PCMChunker {
    public let samplesPerChunk: Int
    var pending: [Int16] = []

    public init(chunkMs: Int = 40, sampleRate: Int = 24_000) {
        precondition((20...40).contains(chunkMs), "chunks are 20-40 ms")
        samplesPerChunk = sampleRate * chunkMs / 1000
    }

    /// Little-endian PCM16 chunks ready to send.
    public mutating func push(_ samples: [Int16]) -> [Data] {
        pending += samples
        var out: [Data] = []
        while pending.count >= samplesPerChunk {
            let chunk = pending.prefix(samplesPerChunk)
            pending.removeFirst(samplesPerChunk)
            out.append(Self.littleEndian(Array(chunk)))
        }
        return out
    }

    public mutating func flush() -> Data? {
        guard !pending.isEmpty else { return nil }
        defer { pending.removeAll() }
        return Self.littleEndian(pending)
    }

    public static func littleEndian(_ s: [Int16]) -> Data {
        var d = Data(capacity: s.count * 2)
        for v in s {
            let u = UInt16(bitPattern: v)
            d.append(UInt8(u & 0xFF))
            d.append(UInt8(u >> 8))
        }
        return d
    }
}

/// Perceptual RMS level & real-time 12-band vocal spectrum in 0...1 driving the living silk waves.
/// Noise floor at -58 dBFS stays strictly 0.0 (calm resting filament in room silence),
/// while typical conversational MacBook Pro / AirPods speech (-46 to -20 dBFS)
/// lifts immediately into 0.35–0.90 for instant zero-latency reactivity without clipping.
public enum AudioLevel {
    /// Noise-floor gate in dBFS (~0.00126 RMS). Audio at or below this floor returns 0.0.
    public static let noiseFloorDB: Double = -58.0
    /// Speech ceiling in dBFS (~0.1585 RMS) mapped to 1.0.
    public static let speechCeilingDB: Double = -16.0
    /// Perceptual power curve exponent lifting conversational speech smoothly above the floor.
    public static let perceptualExponent: Double = 0.72
    /// 12 logarithmically spaced vocal-range resonator centers (Hz) spanning fundamental to sibilance.
    public static let spectralBandCentersHz: [Double] = [
        110, 165, 240, 340, 480, 680, 950, 1320, 1850, 2550, 3500, 4800,
    ]

    public static func rms(_ s: [Int16]) -> Double {
        guard !s.isEmpty else { return 0 }
        var sum = 0.0
        for v in s { let f = Double(v) / 32768; sum += f * f }
        return (sum / Double(s.count)).squareRoot()
    }

    public static func rms(_ s: ArraySlice<Int16>) -> Double {
        guard !s.isEmpty else { return 0 }
        var sum = 0.0
        for v in s { let f = Double(v) / 32768; sum += f * f }
        return (sum / Double(s.count)).squareRoot()
    }

    public static func perceptualLevel(rms r: Double) -> Double {
        guard r.isFinite, r > 0 else { return 0 }
        let db = 20 * log10(r)
        guard db > noiseFloorDB else { return 0 }
        let span = max(1.0, speechCeilingDB - noiseFloorDB)
        let norm = min(1.0, max(0.0, (db - noiseFloorDB) / span))
        return min(1.0, max(0.0, pow(norm, perceptualExponent)))
    }

    public static func level(_ s: [Int16]) -> Double {
        perceptualLevel(rms: rms(s))
    }

    /// Low-latency perceptual level across 20 ms sub-windows so large Core Audio tap buffers
    /// never smear sharp spoken syllable transients while silence remains strictly 0.0.
    public static func instantLevel(_ s: [Int16], windowSamples: Int = 480) -> Double {
        guard !s.isEmpty else { return 0 }
        let step = max(64, windowSamples)
        if s.count <= step {
            return level(s)
        }
        let tailStart = max(0, s.count - step)
        let tailLevel = perceptualLevel(rms: rms(s[tailStart..<s.count]))
        var peakLevel = tailLevel
        var offset = 0
        while offset < tailStart {
            let end = min(s.count, offset + step)
            let lv = perceptualLevel(rms: rms(s[offset..<end]))
            if lv > peakLevel { peakLevel = lv }
            offset += step
        }
        return max(tailLevel, peakLevel * 0.85)
    }

    /// Computes 12 real perceptual frequency-band energies in `[0, 1]` from PCM16 samples via
    /// Hann-windowed Goertzel resonators. Returns all zeros when the window sits below the noise floor.
    public static func spectralBands(_ s: [Int16], sampleRate: Double = 24_000) -> [Double] {
        let bandCount = spectralBandCentersHz.count
        guard s.count >= 32, sampleRate > 0 else { return Array(repeating: 0.0, count: bandCount) }

        // Analyze the newest 20 ms (480 samples @ 24 kHz) — or the loudest 480-sample sub-window
        // if a transient occurred slightly earlier in a large Core Audio buffer.
        let windowLen = min(480, s.count)
        let slice: ArraySlice<Int16>
        if s.count <= windowLen {
            slice = s[...]
        } else {
            let tailStart = s.count - windowLen
            var bestStart = tailStart
            var bestRMS = rms(s[tailStart..<s.count])
            if bestRMS == 0 {
                var offset = 0
                while offset + windowLen <= tailStart {
                    let candidate = rms(s[offset..<(offset + windowLen)])
                    if candidate > bestRMS {
                        bestRMS = candidate
                        bestStart = offset
                    }
                    offset += windowLen
                }
            }
            slice = s[bestStart..<(bestStart + windowLen)]
        }

        guard perceptualLevel(rms: rms(slice)) > 0 else {
            return Array(repeating: 0.0, count: bandCount)
        }

        let n = slice.count
        let nDouble = Double(n)
        let denom = Double(max(1, n - 1))
        var windowed = [Double](repeating: 0, count: n)
        var idx = 0
        for sample in slice {
            let hann = 0.5 * (1.0 - cos(2.0 * Double.pi * Double(idx) / denom))
            windowed[idx] = (Double(sample) / 32768.0) * hann
            idx += 1
        }

        let scaleToRMS = (2.0 * 2.0.squareRoot()) / nDouble
        var out = [Double](repeating: 0, count: bandCount)
        for (b, freq) in spectralBandCentersHz.enumerated() {
            guard freq < sampleRate * 0.49 else { continue }
            let omega = 2.0 * Double.pi * freq / sampleRate
            let coeff = 2.0 * cos(omega)
            var s1 = 0.0
            var s2 = 0.0
            for x in windowed {
                let s0 = x + coeff * s1 - s2
                s2 = s1
                s1 = s0
            }
            let power = max(0.0, s1 * s1 + s2 * s2 - coeff * s1 * s2)
            let bandRMS = power.squareRoot() * scaleToRMS
            out[b] = perceptualLevel(rms: bandRMS)
        }
        return out
    }
}

/// Request access without opening an audio stream.
@MainActor
public final class MicrophonePermission: ObservableObject {
    @Published public private(set) var status: AVAuthorizationStatus
    @Published public private(set) var requesting = false
    private let readStatus: () -> AVAuthorizationStatus
    private let request: () async -> Bool

    public convenience init() {
        self.init(readStatus: { MicStreamer.permission },
                  request: { await AVCaptureDevice.requestAccess(for: .audio) })
    }

    init(readStatus: @escaping () -> AVAuthorizationStatus, request: @escaping () async -> Bool) {
        self.readStatus = readStatus
        self.request = request
        status = readStatus()
    }

    public func refresh() {
        let current = readStatus()
        if current != status { status = current }
    }

    public func resolve(openSettings: () -> Void) async {
        guard !requesting else { return }
        refresh()
        guard status == .notDetermined else {
            openSettings()
            return
        }
        requesting = true
        defer { requesting = false }
        _ = await request()
        refresh()
    }
}

/// The microphone stream `AppState` drives. `MicStreamer` is the real one;
/// tests substitute a fake that records calls and feeds synthetic PCM.
public protocol MicrophoneStreaming: AnyObject {
    var onChunk: ((Data) -> Void)? { get set }
    var onLevel: ((Double) -> Void)? { get set }
    var onBands: (([Double]) -> Void)? { get set }
    var deviceID: UInt32? { get set }
    func start() throws
    func stop()
}

public extension MicrophoneStreaming {
    var onBands: (([Double]) -> Void)? {
        get { nil }
        set {}
    }
}

/// Microphone -> 24 kHz mono PCM16 chunks. Starting it opens the mic (and may
/// prompt for permission); nothing starts it until the user holds the talk key.
public final class MicStreamer: MicrophoneStreaming {
    let engine = AVAudioEngine()
    var converter: PCMConverter?
    var chunker = PCMChunker()
    public var onChunk: ((Data) -> Void)?
    public var onLevel: ((Double) -> Void)?
    public var onBands: (([Double]) -> Void)?
    public private(set) var running = false
    /// Core Audio device to open; nil = the system default input.
    public var deviceID: UInt32?

    public init() {}

    public static var permission: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }

    public func start() throws {
        guard !running else { return }
        let input = engine.inputNode
        if var id = deviceID, let unit = input.audioUnit {
            // A device that vanished since Settings listed it: keep the default.
            _ = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                     &id, UInt32(MemoryLayout<UInt32>.size))
        }
        let fmt = Self.tapFormat(hardware: input.inputFormat(forBus: 0), node: input.outputFormat(forBus: 0))
        converter = PCMConverter(from: fmt)
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buf, _ in self?.handle(buf) }
        do {
            try engine.start()
        } catch {
            // Left in place, this tap makes the next start install a second
            // one on bus 0, and AVAudioEngine raises an uncaught exception.
            input.removeTap(onBus: 0)
            throw error
        }
        running = true
    }

    /// The format the microphone tap is installed with: the input hardware's
    /// own (public #1207). After a switch to the saved device, the node's
    /// output format can still carry the output device's rate (44.1 kHz with
    /// the input at 48 kHz), and installTap then raises "format mismatch" and
    /// the mic never starts. `PCMConverter` resamples either way. The node's
    /// format stays the fallback when the hardware reports none.
    static func tapFormat(hardware: AVAudioFormat, node: AVAudioFormat) -> AVAudioFormat {
        hardware.sampleRate > 0 && hardware.channelCount > 0 ? hardware : node
    }

    public func stop() {
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        running = false
        if let tail = chunker.flush() { onChunk?(tail) }
    }

    /// Public so tests can feed generated buffers without a microphone.
    public func handle(_ buf: AVAudioPCMBuffer) {
        if converter == nil { converter = PCMConverter(from: buf.format) }
        guard let samples = converter?.convert(buf), !samples.isEmpty else { return }
        onLevel?(AudioLevel.instantLevel(samples))
        if let onBands {
            onBands(AudioLevel.spectralBands(samples, sampleRate: PCMConverter.outputFormat.sampleRate))
        }
        for c in chunker.push(samples) { onChunk?(c) }
    }
}

/// Watches whether PCM is still arriving while capture is active. Pure and
/// clock-injected so tests can drive stalls and recoveries without waiting.
/// Any PCM counts, including silence: only missing callbacks are a stall.
public struct MicrophoneAudioWatch: Equatable, Sendable {
    public static let defaultTimeout: TimeInterval = 2.0
    public let timeout: TimeInterval
    private var startedAt: TimeInterval?
    private var lastPCM: TimeInterval?
    private var warned = false

    public init(timeout: TimeInterval = Self.defaultTimeout) { self.timeout = timeout }

    public var isActive: Bool { startedAt != nil }

    public mutating func start(now: TimeInterval) {
        startedAt = now
        lastPCM = nil
        warned = false
    }

    public mutating func stop() {
        startedAt = nil
        lastPCM = nil
        warned = false
    }

    /// A PCM callback arrived. Returns true when this ends a stall that was
    /// already warned about, so the caller can clear the warning once.
    @discardableResult
    public mutating func pcm(now: TimeInterval) -> Bool {
        guard startedAt != nil else { return false }
        lastPCM = now
        let recovered = warned
        warned = false
        return recovered
    }

    /// While a warned stall goes on: seconds since the last PCM (or since
    /// capture started). nil when there is no warned stall.
    public func stalledFor(now: TimeInterval) -> TimeInterval? {
        guard let start = startedAt, warned else { return nil }
        return now - (lastPCM ?? start)
    }

    /// True once per stall, when no PCM arrived for `timeout` seconds since
    /// capture started or the last callback.
    public mutating func check(now: TimeInterval) -> Bool {
        guard let start = startedAt, !warned else { return false }
        guard now - (lastPCM ?? start) >= timeout else { return false }
        warned = true
        return true
    }
}
