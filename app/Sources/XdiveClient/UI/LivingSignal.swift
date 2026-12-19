import AppKit
import QuartzCore
import SwiftUI

/// Canonical Living Signal tokens shared with Trillion's `tools/ui/show/sound-signal`
/// (`LIVING_SIGNAL_TOKENS`, `sound-looks.json`) and `tools/ui/show/feel/scene-motion-feels.json`.
public enum LivingSignalTokens {
    /// Materialize (`enter-scene`) cubic-bezier: fast settle, zero bounce.
    public static let enterBezier: (Double, Double, Double, Double) = (0.16, 1.0, 0.3, 1.0)
    /// Dissolve (`leave-scene`) cubic-bezier: clean acceleration out.
    public static let exitBezier: (Double, Double, Double, Double) = (0.4, 0.0, 1.0, 1.0)

    public static let enterDuration: Double = 0.38
    public static let exitDuration: Double = 0.24
    public static let targetLockDuration: Double = 0.30
    public static let edgeArrivalDuration: Double = 0.42
    public static let reducedMotionDuration: Double = 0.15

    /// Asymmetric audio envelope constants (30 ms fast attack, 120 ms smooth release).
    public static let attackMs: Double = 30.0
    public static let releaseMs: Double = 120.0
    public static let noiseGate: Double = 0.015
    /// Below this level, silk waves rest as a calm, taut, softly glowing filament (zero fake flapping).
    public static let silenceThreshold: Double = 0.025

    /// Half-resolution bloom factor, dreamy Gaussian prism haze radii, softened inner-wisp bounds, and film grain.
    public static let blurFactor: CGFloat = 0.5
    public static let outerHazeBlurRadius: CGFloat = 14.0
    public static let midMistBlurRadius: CGFloat = 6.0
    public static let wispCoreOpacityMin: Double = 0.14
    public static let wispCoreOpacityMax: Double = 0.34
    public static let wispStrokeWidthMin: CGFloat = 0.7
    public static let wispStrokeWidthMax: CGFloat = 1.2
    public static let auroraCurrentCount: Int = 6
    public static let auroraOuterMistBlurRadius: CGFloat = 20.0
    public static let auroraMidBloomBlurRadius: CGFloat = 9.0
    public static let auroraSilkSheenBlurRadius: CGFloat = 4.0
    public static let auroraSilkSheenOpacityMin: Double = 0.10
    public static let auroraSilkSheenOpacityMax: Double = 0.18
    public static let grainOpacity: Double = 0.06
    public static let grainScale: CGFloat = 1.5
    public static let defaultStrandCount: Int = 20
}

/// Default brand-agnostic palettes derived strictly from `Theme.Palette` (`screen-look`).
public enum LivingSignalPalette {
    public static var screenLookPrism: [Color] {
        [
            Theme.Palette.prismWarm,
            Theme.Palette.prismCoral,
            Theme.Palette.prismViolet,
            Theme.Palette.prismCobalt,
        ]
    }

    public static var thread: [Color] {
        [
            Theme.Palette.canopy,
            Theme.Palette.canopyHi,
            Theme.Palette.prismWarm,
        ]
    }

    public static var lock: [Color] {
        [
            Theme.Palette.landed,
            Theme.Palette.sky,
            Theme.Palette.prismViolet,
        ]
    }

    /// Elevates translucent adaptive `Theme.Palette` prism hues to full chroma while preserving
    /// exact Light/Dark appearance adaptation so silk-thread opacity controls translucency cleanly.
    static func fullChroma(_ color: Color) -> Color {
        Color(nsColor: NSColor(name: nil) { app in
            var resolved: NSColor = NSColor(color)
            app.performAsCurrentDrawingAppearance {
                if let rgb = NSColor(color).usingColorSpace(.sRGB) {
                    resolved = rgb.withAlphaComponent(1.0)
                }
            }
            return resolved
        })
    }
}

/// Pure, zero-dependency deterministic math core for Living Signal surfaces.
public enum LivingSignalMath {
    public struct HarmonicTerm: Sendable, Equatable {
        public let k: Int
        public let amplitude: Double
        public let speed: Double
        public let phase: Double

        public init(k: Int, amplitude: Double, speed: Double, phase: Double = 0) {
            self.k = k
            self.amplitude = amplitude
            self.speed = speed
            self.phase = phase
        }
    }

    public struct SignalTriad: Sendable, Equatable {
        public let low: Double
        public let mid: Double
        public let high: Double
        public let values: [Double]
    }

    public struct StrandPoint: Sendable, Equatable {
        public let x: Double
        public let y: Double
        public let r: Double
        public let theta: Double
    }

    public struct LiquidStrand: Sendable, Equatable {
        public let points: [StrandPoint]
        public let radialOffset: Double
        public let strokeWidth: Double
        public let opacity: Double
    }

    public struct BracketCorner: Sendable, Equatable {
        public let start: CGPoint
        public let vertex: CGPoint
        public let end: CGPoint
    }

    public struct CornerBracketLayout: Sendable, Equatable {
        public let corners: [BracketCorner]
        public let opacity: Double
        public let easedProgress: Double
        public let insetOffset: Double
    }

    public struct GrainDot: Sendable, Equatable {
        public let x: Double
        public let y: Double
        public let size: Double
        public let alpha: Double
        public let bright: Bool
    }

    public struct SilkRibbonPoint: Sendable, Equatable {
        public let normalizedX: Double
        public let offsetY: Double
    }

    public struct SilkRibbon: Sendable, Equatable {
        public let points: [SilkRibbonPoint]
        public let strokeWidth: Double
        public let opacity: Double
        public let phaseShift: Double
    }

    @inline(__always)
    public static func clamp01(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1.0, max(0.0, value))
    }

    /// Asymmetric attack/release envelope follower with noise gate (30 ms attack, 120 ms release, 0.015 gate).
    public static func stepEnvelope(
        previous: Double,
        target: Double,
        dtMs: Double,
        attackMs: Double = LivingSignalTokens.attackMs,
        releaseMs: Double = LivingSignalTokens.releaseMs,
        noiseGate: Double = LivingSignalTokens.noiseGate
    ) -> Double {
        let prev = clamp01(previous)
        let raw = clamp01(target)
        let gate = clamp01(noiseGate)
        let gated = raw <= gate ? 0.0 : clamp01((raw - gate) / max(1e-6, 1.0 - gate))
        let dt = dtMs.isFinite ? max(0.0, dtMs) : 16.67
        if dt == 0 { return prev }
        let tau = gated > prev ? max(1.0, attackMs) : max(1.0, releaseMs)
        let alpha = 1.0 - exp(-dt / tau)
        return clamp01(prev + (gated - prev) * alpha)
    }

    /// Extracts low/mid/high triad from any 3-band or multi-band (e.g. 12-band) signal vector.
    public static func extractSignalTriad(bands: [Double], fallbackLevel: Double = 0) -> SignalTriad {
        let cleaned = bands.map(clamp01)
        if cleaned.isEmpty {
            let f = clamp01(fallbackLevel)
            return SignalTriad(low: f, mid: f, high: f, values: [f, f, f])
        }
        let third = max(1, cleaned.count / 3)
        func avg(_ slice: ArraySlice<Double>) -> Double {
            slice.isEmpty ? clamp01(fallbackLevel) : slice.reduce(0, +) / Double(slice.count)
        }
        let lowEnd = min(cleaned.count, third)
        let midEnd = min(cleaned.count, third * 2)
        return SignalTriad(
            low: avg(cleaned[0..<lowEnd]),
            mid: avg(cleaned[lowEnd..<midEnd]),
            high: avg(cleaned[midEnd..<cleaned.count]),
            values: cleaned
        )
    }

    /// Deterministic uint32 hash in [0, 1) keyed by strand index and salt (bit-identical across Swift and TS).
    static func strandRand(_ strandIndex: Int, salt: Int) -> Double {
        let a = UInt32(truncatingIfNeeded: strandIndex &+ 1) &* 0x9E37_79B1
        let b = UInt32(truncatingIfNeeded: salt &+ 1) &* 0x85EB_CA77
        var h = a ^ b
        h = (h ^ (h >> 13)) &* 0xC2B2_AE3D
        h = h ^ (h >> 16)
        return Double(h) / 4_294_967_296.0
    }

    /// Polar harmonic radius solver: r(theta, t) = R_0 + sum_k A_k * sin(k * theta + phase_k + speed_k * t).
    public static func polarHarmonicRadius(
        theta: Double,
        time: Double,
        baseRadius: Double,
        harmonics: [HarmonicTerm]
    ) -> Double {
        var radius = baseRadius
        for term in harmonics {
            radius += term.amplitude * sin(Double(term.k) * theta + term.phase + term.speed * time)
        }
        return max(0.0, radius)
    }

    /// Computes one closed organic multi-directional fluid-wave liquid strand around a hollow core (never concentric circles).
    /// Each strand receives independent pseudo-random harmonic phases & opposing drift directions (k = 2, 3, 4, 5, 7),
    /// asymmetric elliptical lobe stretching (tilt_i, eccentricity 1.12..1.34), large fluid radial wave excursions
    /// (12%..22% at rest, 18%..36% when active), and tangential swirl offset while strictly preserving a hollow core (>25% R).
    public static func liquidStrand(
        center: CGPoint,
        baseRadius: Double,
        time: Double,
        strandIndex: Int,
        strandCount: Int,
        bands: [Double],
        strength: Double,
        sampleCount: Int = 96,
        level: Double = 0
    ) -> LiquidStrand {
        let count = max(1, strandCount)
        let fraction = count > 1 ? Double(strandIndex) / Double(count - 1) : 0.5
        let signed = fraction * 2.0 - 1.0
        let triad = extractSignalTriad(bands: bands, fallbackLevel: level)
        let ampScale = max(0.0, strength)
        let energy = clamp01(max(clamp01(level), triad.low * 0.45 + triad.mid * 0.35 + triad.high * 0.20))
        let tau = Double.pi * 2.0

        // Scatter mean strand radii organically instead of concentric shells so threads weave & cross freely.
        let ribbonHalfWidth = baseRadius * (0.09 + 0.04 * triad.low * ampScale)
        let radialOffset = signed * ribbonHalfWidth
        let radialJitter = (strandRand(strandIndex, salt: 0) - 0.5) * 0.30 * baseRadius
        let effectiveBase = baseRadius * (0.96 + 0.07 * triad.low * ampScale) + radialOffset * 0.30 + radialJitter

        // Per-strand harmonic frequencies k = 2, 3, 4, 5, 7 with distinct wave archetypes, uncorrelated phases,
        // and opposing angular drift directions so every thread flows along its own fluid trajectory.
        let values = triad.values
        let b0 = values[0 % values.count]
        let b1 = values[1 % values.count]
        let b2 = values[2 % values.count]
        let b3 = values[3 % values.count]
        let b4 = values[4 % values.count]

        let waveGain = 0.84 + 0.58 * strandRand(strandIndex, salt: 4)
        let ks = [2, 3, 4, 5, 7]
        let restFracs = [0.115, 0.094, 0.062, 0.042, 0.022]
        let activeFracs = [0.142, 0.118, 0.088, 0.064, 0.042]
        let bandDrivers = [
            triad.low * 0.50 + b0 * 0.50,
            triad.mid * 0.55 + b1 * 0.45,
            triad.mid * 0.45 + b2 * 0.55,
            triad.high * 0.55 + b3 * 0.45,
            triad.high * 0.65 + b4 * 0.35,
        ]

        let primaryMode = Int(floor(strandRand(strandIndex, salt: 6) * 3.0))
        let secondaryMode = 2 + Int(floor(strandRand(strandIndex, salt: 7) * 3.0))

        var harmonics: [HarmonicTerm] = []
        harmonics.reserveCapacity(ks.count)
        for m in 0..<ks.count {
            let dir = strandRand(strandIndex, salt: 20 + m) > 0.5 ? 1.0 : -1.0
            let baseSpeed = 0.55 + 1.45 * strandRand(strandIndex, salt: 30 + m)
            let modeWeight: Double
            if m == primaryMode {
                modeWeight = 1.45
            } else if m == secondaryMode {
                modeWeight = 1.15
            } else {
                modeWeight = 0.42 + 0.45 * strandRand(strandIndex, salt: 80 + m)
            }
            harmonics.append(HarmonicTerm(
                k: ks[m],
                amplitude: baseRadius * (restFracs[m] + activeFracs[m] * bandDrivers[m] * ampScale) * waveGain * modeWeight,
                speed: dir * baseSpeed * (1.0 + 0.45 * bandDrivers[m] * ampScale),
                phase: strandRand(strandIndex, salt: 10 + m) * tau
            ))
        }

        // Asymmetric elliptical / organic lobe stretching tilted independently per strand (eccentricity 1.14..1.36).
        let tilt = strandRand(strandIndex, salt: 40) * tau + (strandRand(strandIndex, salt: 41) - 0.5) * 0.52 * time
        let cosTilt = cos(tilt)
        let sinTilt = sin(tilt)
        let eccentricity = 1.14 + 0.22 * strandRand(strandIndex, salt: 42)
        let scaleMajor = sqrt(eccentricity)
        let scaleMinor = 1.0 / scaleMajor

        // Sweeping one-sided billowing lobe envelope + gentle independent strand center drift.
        let lobePhase = strandRand(strandIndex, salt: 45) * tau
        let lobeSpeed = (strandRand(strandIndex, salt: 46) > 0.5 ? 1.0 : -1.0) * (0.42 + 0.58 * strandRand(strandIndex, salt: 47))
        let lobeDepth = 0.20 + 0.14 * strandRand(strandIndex, salt: 48) + 0.09 * energy * ampScale

        let swirlPhase1 = strandRand(strandIndex, salt: 50) * tau
        let swirlPhase2 = strandRand(strandIndex, salt: 51) * tau
        let swirlSpeed = (strandRand(strandIndex, salt: 52) > 0.5 ? 1.0 : -1.0) * (0.68 + 0.92 * strandRand(strandIndex, salt: 53))

        let driftAngle = strandRand(strandIndex, salt: 54) * tau + (strandRand(strandIndex, salt: 55) - 0.5) * 0.46 * time
        let driftMag = baseRadius * (0.065 + 0.085 * strandRand(strandIndex, salt: 56)) * (0.72 + 0.28 * energy * ampScale)
        let driftX = cos(driftAngle) * driftMag
        let driftY = sin(driftAngle) * driftMag

        // Smooth C-infinity hollow core protection (>0.25 * baseRadius strictly everywhere) & generous soft outer ceiling.
        let floorR = max(0.0, baseRadius * 0.29)
        let maxOuterR = max(floorR + 1.0, baseRadius * 1.64)
        let softEps = max(1e-4, baseRadius * 0.08)

        let steps = max(16, sampleCount)
        var points: [StrandPoint] = []
        points.reserveCapacity(steps)
        for step in 0..<steps {
            let theta = (Double(step) / Double(steps)) * tau
            let harmonicR = polarHarmonicRadius(theta: theta, time: time, baseRadius: effectiveBase, harmonics: harmonics)
            let lobeScale = 1.0 + lobeDepth * sin(theta + lobePhase + lobeSpeed * time)
            let rawR = max(0.0, harmonicR * lobeScale)

            // Rich tangential swirl bends waves into sweeping liquid-silk eddies & diagonal currents.
            let swirl = (0.20 + 0.24 * energy * ampScale) * sin(2.0 * theta + swirlPhase1 + swirlSpeed * time)
                + (0.10 + 0.14 * triad.high * ampScale) * cos(3.0 * theta + swirlPhase2 - swirlSpeed * 1.35 * time)
            let swirledTheta = theta + swirl

            let u = cos(swirledTheta) * rawR * scaleMajor
            let v = sin(swirledTheta) * rawR * scaleMinor
            let dxRaw = u * cosTilt - v * sinTilt + driftX
            let dyRaw = u * sinTilt + v * cosTilt + driftY
            let dist = hypot(dxRaw, dyRaw)

            let aboveFloor = floorR + 0.5 * ((dist - floorR) + hypot(dist - floorR, softEps))
            let safeR = maxOuterR - 0.5 * ((maxOuterR - aboveFloor) + hypot(maxOuterR - aboveFloor, softEps))
            let ratio = dist > 1e-6 ? safeR / dist : 0.0
            let dx = dist > 1e-6 ? dxRaw * ratio : cos(theta) * safeR
            let dy = dist > 1e-6 ? dyRaw * ratio : sin(theta) * safeR
            points.append(StrandPoint(
                x: Double(center.x) + dx,
                y: Double(center.y) + dy,
                r: safeR,
                theta: atan2(dy, dx)
            ))
        }

        let centerFocus = 0.25 + 0.75 * strandRand(strandIndex, salt: 60)
        let strokeWidth = 0.8 + 1.0 * (0.25 + 0.75 * centerFocus)
        let opacity = 0.25 + 0.60 * (0.20 + 0.80 * centerFocus)
        return LiquidStrand(points: points, radialOffset: radialOffset, strokeWidth: strokeWidth, opacity: opacity)
    }

    /// Normalizes any FFT/band vector into a deterministic [0, 1] radial voiceprint/biometric signature ring.
    public static func normalizeVoiceSignature(
        bands: [Double],
        sampleCount: Int = 64,
        lockProgress: Double = 0
    ) -> [Double] {
        let count = max(8, sampleCount)
        let triad = extractSignalTriad(bands: bands, fallbackLevel: 0)
        let values = triad.values
        let maxVal = values.max() ?? 0
        let lock = clamp01(lockProgress)
        let tau = Double.pi * 2.0
        var result: [Double] = []
        result.reserveCapacity(count)
        for index in 0..<count {
            let theta = (Double(index) / Double(count)) * tau
            var accum = 0.0
            var weightSum = 0.0
            for (b, value) in values.enumerated() {
                let norm = maxVal > 1e-6 ? value / maxVal : 0.0
                let harmonic = 0.5 + 0.5 * cos(Double(b + 1) * theta + Double(b) * 0.85)
                let weight = 1.0 / (1.0 + Double(b) * 0.22)
                accum += norm * harmonic * weight
                weightSum += weight
            }
            let raw = weightSum > 0 ? clamp01(accum / weightSum) : 0.0
            let lockedCrystal = 0.58 + 0.14 * cos(theta * 3.0) * (0.35 + 0.65 * maxVal)
            result.append(clamp01(raw * (1.0 - lock) + lockedCrystal * lock))
        }
        return result
    }

    /// Exact CSS cubic-bezier(p1x, p1y, p2x, p2y) evaluator via Newton-Raphson with bisection fallback.
    public static func evaluateCubicBezier(
        t: Double,
        p1x: Double,
        p1y: Double,
        p2x: Double,
        p2y: Double
    ) -> Double {
        let x = clamp01(t)
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }

        func sampleX(_ u: Double) -> Double {
            (((1.0 - 3.0 * p2x + 3.0 * p1x) * u + (3.0 * p2x - 6.0 * p1x)) * u + 3.0 * p1x) * u
        }
        func sampleY(_ u: Double) -> Double {
            (((1.0 - 3.0 * p2y + 3.0 * p1y) * u + (3.0 * p2y - 6.0 * p1y)) * u + 3.0 * p1y) * u
        }
        func slopeX(_ u: Double) -> Double {
            (3.0 * (1.0 - 3.0 * p2x + 3.0 * p1x) * u + 2.0 * (3.0 * p2x - 6.0 * p1x)) * u + 3.0 * p1x
        }

        var u = x
        for _ in 0..<8 {
            let err = sampleX(u) - x
            if abs(err) < 1e-7 { break }
            let slope = slopeX(u)
            if abs(slope) < 1e-7 { break }
            u -= err / slope
        }
        if u < 0 || u > 1 || abs(sampleX(u) - x) > 1e-5 {
            var lo = 0.0
            var hi = 1.0
            u = x
            for _ in 0..<24 {
                let mid = sampleX(u)
                if abs(mid - x) < 1e-7 { break }
                if mid < x { lo = u } else { hi = u }
                u = (lo + hi) * 0.5
            }
        }
        return sampleY(u)
    }

    /// Computes 4 razor-thin corner brackets flying inward on `enterBezier` to lock onto `rect`.
    public static func cornerBracketLayout(
        rect: CGRect,
        progress: Double,
        bracketLength: CGFloat? = nil,
        flightDistance: CGFloat = 22
    ) -> CornerBracketLayout {
        let b = LivingSignalTokens.enterBezier
        let eased = evaluateCubicBezier(t: progress, p1x: b.0, p1y: b.1, p2x: b.2, p2y: b.3)
        let insetOffset = Double(flightDistance) * (1.0 - eased)
        let offset = CGFloat(insetOffset)
        let minEdge = max(8, min(rect.width, rect.height))
        let length = min(bracketLength ?? max(10, min(22, minEdge * 0.24)), minEdge * 0.45)

        let left = rect.minX - offset
        let right = rect.maxX + offset
        let top = rect.minY - offset
        let bottom = rect.maxY + offset

        let corners: [BracketCorner] = [
            BracketCorner(start: CGPoint(x: left, y: top + length), vertex: CGPoint(x: left, y: top), end: CGPoint(x: left + length, y: top)),
            BracketCorner(start: CGPoint(x: right - length, y: top), vertex: CGPoint(x: right, y: top), end: CGPoint(x: right, y: top + length)),
            BracketCorner(start: CGPoint(x: left, y: bottom - length), vertex: CGPoint(x: left, y: bottom), end: CGPoint(x: left + length, y: bottom)),
            BracketCorner(start: CGPoint(x: right - length, y: bottom), vertex: CGPoint(x: right, y: bottom), end: CGPoint(x: right, y: bottom - length)),
        ]
        return CornerBracketLayout(
            corners: corners,
            opacity: clamp01(eased * 1.15),
            easedProgress: eased,
            insetOffset: insetOffset
        )
    }

    /// Symmetrical center-outward harmonic wave amplitudes radiating cleanly from center to left & right edges.
    /// Peaks at center, tapers gracefully toward outer edges, and settles to a whisper-thin breathing line at rest.
    public static func centerWaveAmplitudes(
        bands: [Double],
        level: Double,
        time: Double,
        barCount: Int = 21,
        strength: Double = 0.8,
        reduceMotion: Bool = false
    ) -> [Double] {
        let count = max(3, barCount | 1)
        let center = Double(count - 1) * 0.5
        let triad = extractSignalTriad(bands: bands, fallbackLevel: level)
        let ampScale = clamp01(strength)
        let lv = clamp01(level)
        let activeEnergy = clamp01(lv * ampScale)
        var out = Array(repeating: 0.0, count: count)

        for i in 0...Int(center) {
            let dist = abs(Double(i) - center) / max(1.0, center)
            let taper = pow(cos(dist * Double.pi * 0.48), 1.35)
            let bandEnergy: Double
            if dist < 0.35 {
                bandEnergy = triad.low * 0.7 + triad.mid * 0.3
            } else if dist < 0.72 {
                bandEnergy = triad.mid * 0.65 + triad.low * 0.2 + triad.high * 0.15
            } else {
                bandEnergy = triad.high * 0.65 + triad.mid * 0.35
            }
            let harmonic: Double = reduceMotion
                ? 0.55 + 0.18 * cos(dist * Double.pi * 2.0)
                : 0.52 + 0.34 * sin(time * (2.6 + 1.4 * triad.high) - dist * 5.2)
                    + 0.14 * cos(time * 1.7 + dist * 3.1)
            let restLine = 0.05 + 0.03 * taper * (reduceMotion ? 1.0 : 0.5 + 0.5 * sin(time * 1.1))
            let wave = restLine + (0.08 + 0.87 * clamp01(bandEnergy * 0.65 + activeEnergy * 0.35))
                * taper * clamp01(harmonic) * (activeEnergy > 0.02 ? 1.0 : 0.12)
            let clamped = clamp01(wave)
            out[i] = clamped
            out[count - 1 - i] = clamped
        }
        return out
    }

    /// Maps raw audio level + frequency bands into a voice-reactive energy in `[0, 1]`.
    /// Strictly `0.0` below `LivingSignalTokens.silenceThreshold` (`0.025`) so silent audio
    /// produces zero fake wave flapping, and rises smoothly and monotonically for `0.025 .. 1.0`.
    public static func voiceEnergy(level: Double, bands: [Double] = []) -> Double {
        let lv = clamp01(level)
        let triad = extractSignalTriad(bands: bands, fallbackLevel: lv)
        let raw = clamp01(max(lv, triad.low * 0.45 + triad.mid * 0.35 + triad.high * 0.20))
        let gate = LivingSignalTokens.silenceThreshold
        guard raw > gate else { return 0.0 }
        let normalized = clamp01((raw - gate) / max(1e-6, 1.0 - gate))
        return clamp01(pow(normalized, 0.82))
    }

    /// Computes one voice-reactive multi-harmonic Siri-style liquid-silk ribbon spanning the horizontal width.
    /// When silent (`level < 0.025`), sits as a calm, taut, softly glowing resting filament (`~0.032` max amplitude,
    /// near-zero idle drift — ZERO fake flapping). When real voice audio arrives (`0.025 .. 1.0`), displacement and
    /// harmonic spread scale directly and monotonically with voice energy.
    public static func silkRibbonPoints(
        ribbonIndex: Int,
        ribbonCount: Int = 14,
        sampleCount: Int = 64,
        bands: [Double],
        level: Double,
        time: Double,
        activeWeight: Double,
        reduceMotion: Bool = false
    ) -> SilkRibbon {
        let count = max(1, ribbonCount)
        let steps = max(8, sampleCount)
        let fraction = count > 1 ? Double(ribbonIndex) / Double(count - 1) : 0.5
        let signed = fraction * 2.0 - 1.0
        let triad = extractSignalTriad(bands: bands, fallbackLevel: level)
        let lv = clamp01(level)
        let w = clamp01(activeWeight)
        let t = reduceMotion ? 0.0 : time
        let tau = Double.pi * 2.0

        let voice = voiceEnergy(level: lv, bands: bands)
        let restAmp = 0.032
        let activeScale = 0.86 + 0.14 * w
        let voiceAmp = 0.94 * voice * activeScale * (reduceMotion ? 0.72 : 1.0)
        let voiceBlend = clamp01(voice / 0.12)
        let totalAmp = restAmp + voiceAmp

        let phaseBase = Double(ribbonIndex) * 0.57 + signed * 0.85
        let k1 = (1.55 + 0.38 * abs(signed)) * tau
        let k2 = (2.65 + 0.62 * fraction) * tau
        let k3 = (4.35 + 0.95 * (1.0 - abs(signed))) * tau
        // Constant per-ribbon wave speeds so changing mic energy never scrambles phase against large timestamps.
        let s1 = 1.25 + 0.42 * signed
        let s2 = -(1.75 + 0.48 * (fraction - 0.5))
        let s3 = 2.45 + 0.65 * signed

        let meanBand = (triad.low + triad.mid + triad.high) / 3.0
        let lowWeight = max(0.15, 0.54 + 0.35 * (triad.low - meanBand))
        let midWeight = max(0.15, 0.31 + 0.35 * (triad.mid - meanBand))
        let highWeight = max(0.10, 0.15 + 0.35 * (triad.high - meanBand))
        let normFactor = max(1e-6, lowWeight + midWeight + highWeight)

        let restMicro = reduceMotion ? 0.0 : 0.0025 * sin(t * 0.40 + signed * 1.1)

        var points: [SilkRibbonPoint] = []
        points.reserveCapacity(steps)
        for step in 0..<steps {
            let u = Double(step) / Double(steps - 1)
            let centered = u * 2.0 - 1.0
            let edgeTaper = sin(u * Double.pi)
            let gaussian = exp(-2.5 * centered * centered)
            let centerEnvelope = edgeTaper * (0.24 + 0.76 * gaussian)

            // Calm, taut resting filament when silent (< 0.025).
            let restY = (restAmp * signed * 0.72 + restMicro) * centerEnvelope

            // Voice-driven multi-harmonic silk wave scaling cleanly with real voice energy.
            let h1 = sin(k1 * u + phaseBase + s1 * t)
            let h2 = sin(k2 * u + phaseBase * 1.43 + 1.15 + s2 * t)
            let h3 = sin(k3 * u + phaseBase * 1.91 + 2.40 + s3 * t)
            let harmonicMix = (h1 * lowWeight + h2 * midWeight + h3 * highWeight) / normFactor
            let braidOffset = 0.22 * signed * sin(u * Double.pi + signed * 0.65 + t * 0.58)
            let activeY = (harmonicMix * 0.86 + braidOffset) * centerEnvelope * totalAmp

            let blended = restY * (1.0 - voiceBlend) + activeY * voiceBlend
            let offsetY = max(-1.0, min(1.0, blended))
            points.append(SilkRibbonPoint(normalizedX: u, offsetY: offsetY))
        }

        let centerFocus = 1.0 - abs(signed)
        let strokeWidth = 0.90 + 1.20 * (0.28 + 0.72 * centerFocus)
        let opacity = 0.20 + 0.56 * (0.22 + 0.78 * centerFocus)
        return SilkRibbon(points: points, strokeWidth: strokeWidth, opacity: opacity, phaseShift: phaseBase)
    }

    /// Computes one voice-reactive multi-harmonic Siri-style liquid-silk ribbon spanning the horizontal width.
    /// Silent audio (`level < 0.025`) sits as a calm, taut resting filament; real speech (`0.025 .. 1.0`)
    /// blooms outward proportionally to voice energy, and `reduceMotion == true` locks deterministically.
    public static func silkRibbonPoints(
        ribbonIndex: Int,
        ribbonCount: Int = 14,
        sampleCount: Int = 64,
        bands: [Double],
        level: Double,
        time: Double,
        active: Bool,
        reduceMotion: Bool = false
    ) -> SilkRibbon {
        silkRibbonPoints(
            ribbonIndex: ribbonIndex,
            ribbonCount: ribbonCount,
            sampleCount: sampleCount,
            bands: bands,
            level: level,
            time: time,
            activeWeight: active ? 1.0 : 0.0,
            reduceMotion: reduceMotion
        )
    }

    /// Deterministic LCG fine film grain coordinates (zero global randomness).
    public static func deterministicGrainPoints(seed: UInt32, count: Int, size: CGSize) -> [GrainDot] {
        var state: UInt32 = seed ^ 0x9E37_79B9
        func next() -> Double {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Double(state) / Double(UInt32.max)
        }
        let n = max(0, count)
        var dots: [GrainDot] = []
        dots.reserveCapacity(n)
        for _ in 0..<n {
            dots.append(GrainDot(
                x: next() * Double(size.width),
                y: next() * Double(size.height),
                size: 0.75 + next() * Double(LivingSignalTokens.grainScale),
                alpha: (0.35 + next() * 0.65) * LivingSignalTokens.grainOpacity,
                bright: next() > 0.45
            ))
        }
        return dots
    }
}

/// Deterministic state projection for `.livingMaterialize(visible:active:)` so tests and views share one source of truth.
public struct LivingMaterializeState: Sendable, Equatable {
    public let opacity: Double
    public let scale: CGFloat
    public let offsetY: CGFloat
    public let blurRadius: CGFloat
    public let shimmerOpacity: Double

    public static func resolve(visible: Bool, active: Bool, reduceMotion: Bool) -> LivingMaterializeState {
        if reduceMotion {
            return LivingMaterializeState(
                opacity: visible ? 1.0 : 0.0,
                scale: 1.0,
                offsetY: 0,
                blurRadius: 0,
                shimmerOpacity: 0
            )
        }
        return LivingMaterializeState(
            opacity: visible ? 1.0 : 0.0,
            scale: visible ? 1.0 : 0.94,
            offsetY: visible ? 0 : 8,
            blurRadius: visible ? 0 : 6,
            shimmerOpacity: (visible && active) ? 0.28 : 0.0
        )
    }
}

/// Bezier materialize (`enter-scene`) & dissolve (`leave-scene`) modifier with subtle fine-grain chromatic shimmer
/// and automatic Reduce Motion fallback.
public struct LivingMaterializeModifier: ViewModifier {
    public let visible: Bool
    public let active: Bool
    public let colors: [Color]
    public let reduceMotionOverride: Bool?

    public init(
        visible: Bool,
        active: Bool = false,
        colors: [Color] = LivingSignalPalette.screenLookPrism,
        reduceMotionOverride: Bool? = nil
    ) {
        self.visible = visible
        self.active = active
        self.colors = colors
        self.reduceMotionOverride = reduceMotionOverride
    }

    private var reduceMotion: Bool { reduceMotionOverride ?? Theme.Motion.reduce }

    private var animation: Animation {
        if reduceMotion {
            return .easeOut(duration: LivingSignalTokens.reducedMotionDuration)
        }
        if visible {
            let b = LivingSignalTokens.enterBezier
            return .timingCurve(b.0, b.1, b.2, b.3, duration: LivingSignalTokens.enterDuration)
        }
        let b = LivingSignalTokens.exitBezier
        return .timingCurve(b.0, b.1, b.2, b.3, duration: LivingSignalTokens.exitDuration)
    }

    public func body(content: Content) -> some View {
        let state = LivingMaterializeState.resolve(visible: visible, active: active, reduceMotion: reduceMotion)
        let rimColors = colors.isEmpty ? LivingSignalPalette.screenLookPrism : colors
        content
            .opacity(state.opacity)
            .scaleEffect(state.scale)
            .offset(y: state.offsetY)
            .blur(radius: state.blurRadius)
            .overlay {
                if state.shimmerOpacity > 0 {
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .strokeBorder(
                            AngularGradient(colors: rimColors + [rimColors[0]], center: .center),
                            lineWidth: 0.9
                        )
                        .opacity(state.shimmerOpacity)
                        .allowsHitTesting(false)
                }
            }
            .animation(animation, value: visible)
            .animation(animation, value: active)
    }
}

extension View {
    public func livingMaterialize(
        visible: Bool,
        active: Bool = false,
        colors: [Color] = LivingSignalPalette.screenLookPrism,
        reduceMotion: Bool? = nil
    ) -> some View {
        modifier(LivingMaterializeModifier(visible: visible, active: active, colors: colors, reduceMotionOverride: reduceMotion))
    }
}

/// Display-rate C1-continuous dual-stage exponential smoother for Living Signal level, bands, and active state.
/// First sample initializes immediately (so static `ImageRenderer` shots and deterministic tests have zero lag);
/// subsequent display frames integrate smoothly via `CACurrentMediaTime()` with zero stepped jumps or deadbands.
public final class LivingSignalSmoother {
    public struct Snapshot: Sendable, Equatable {
        public let level: Double
        public let bands: [Double]
        public let activeWeight: Double
        public let phaseTime: Double

        public init(level: Double, bands: [Double], activeWeight: Double, phaseTime: Double = 0) {
            self.level = level
            self.bands = bands
            self.activeWeight = activeWeight
            self.phaseTime = phaseTime
        }
    }

    private var initialized = false
    private var lastWallTime: Double = 0
    private var stage1Level: Double = 0
    private var smoothLevel: Double = 0
    private var stage1Bands: [Double] = []
    private var smoothBands: [Double] = []
    private var smoothActive: Double = 0
    private var phaseTime: Double = 0

    public init() {}

    public func sample(
        level: Double,
        bands: [Double],
        active: Bool,
        now: Double = CACurrentMediaTime(),
        reduceMotion: Bool = false,
        initialTime: Double? = nil
    ) -> Snapshot {
        let targetLevel = LivingSignalMath.clamp01(level)
        let targetBands = bands.map(LivingSignalMath.clamp01)
        let targetActive = active ? 1.0 : 0.0

        if reduceMotion {
            return Snapshot(level: targetLevel, bands: targetBands, activeWeight: targetActive, phaseTime: initialTime ?? 0)
        }

        if !initialized || !now.isFinite {
            initialized = true
            lastWallTime = now.isFinite ? now : 0
            stage1Level = targetLevel
            smoothLevel = targetLevel
            stage1Bands = targetBands
            smoothBands = targetBands
            smoothActive = targetActive
            phaseTime = (initialTime?.isFinite == true ? initialTime! : 0)
            return Snapshot(level: smoothLevel, bands: smoothBands, activeWeight: smoothActive, phaseTime: phaseTime)
        }

        let rawDt = now - lastWallTime
        if rawDt <= 1e-4 {
            return Snapshot(level: smoothLevel, bands: smoothBands, activeWeight: smoothActive, phaseTime: phaseTime)
        }
        lastWallTime = now
        let dtMs = min(50.0, max(1.0, rawDt * 1000.0))

        // Stage 1: tight speech-responsive asymmetric envelope (30 ms attack / 160 ms smooth release).
        // Stage 2: 40 ms C1-continuous velocity follow -> crisp syllable tracking with zero stepped jumps.
        stage1Level = LivingSignalMath.stepEnvelope(
            previous: stage1Level,
            target: targetLevel,
            dtMs: dtMs,
            attackMs: 30.0,
            releaseMs: 160.0,
            noiseGate: 0.0
        )
        let followAlpha = 1.0 - exp(-dtMs / 40.0)
        smoothLevel = LivingSignalMath.clamp01(smoothLevel + (stage1Level - smoothLevel) * followAlpha)

        if stage1Bands.count != targetBands.count {
            stage1Bands = targetBands
            smoothBands = targetBands
        } else {
            for i in 0..<targetBands.count {
                stage1Bands[i] = LivingSignalMath.stepEnvelope(
                    previous: stage1Bands[i],
                    target: targetBands[i],
                    dtMs: dtMs,
                    attackMs: 32.0,
                    releaseMs: 160.0,
                    noiseGate: 0.0
                )
                smoothBands[i] = LivingSignalMath.clamp01(
                    smoothBands[i] + (stage1Bands[i] - smoothBands[i]) * followAlpha
                )
            }
        }

        let activeAlpha = 1.0 - exp(-dtMs / 135.0)
        smoothActive = LivingSignalMath.clamp01(smoothActive + (targetActive - smoothActive) * activeAlpha)

        // Integrate monotonic phase time scaled by real voice energy:
        // near-still at silence (0.04x), accelerating smoothly up to 1.60x while speaking (zero phase scrambling).
        let voice = LivingSignalMath.voiceEnergy(level: smoothLevel, bands: smoothBands)
        let speedMultiplier = 0.04 + 1.56 * voice
        phaseTime += (dtMs / 1000.0) * speedMultiplier

        return Snapshot(level: smoothLevel, bands: smoothBands, activeWeight: smoothActive, phaseTime: phaseTime)
    }
}

/// Hollow velvety aurora-mist halo (living voice signature):
/// NO solid filled center disk and ZERO prominent thin spaghetti threads — 6 thick, dreamy,
/// ultra-diffused aurora light-smoke currents billowing organically around a luminous hollow core
/// across wide atmospheric Gaussian mist (16–24 pt blur), soft mid-bloom (9 pt blur), and an
/// ultra-subtle (0.10–0.18) luminous silk inner sheen (4 pt blur).
public struct LivingOrbView: View {
    public let level: Double
    public let bands: [Double]
    public let time: Double
    public let colors: [Color]
    public let strandCount: Int
    public let strength: Double
    public let reduceMotionOverride: Bool?

    @State private var smoother = LivingSignalSmoother()
    @Environment(\.colorScheme) private var colorScheme

    public init(
        level: Double,
        bands: [Double] = [],
        time: Double = 0,
        colors: [Color] = LivingSignalPalette.screenLookPrism,
        strandCount: Int = LivingSignalTokens.defaultStrandCount,
        strength: Double = 0.78,
        reduceMotion: Bool? = nil
    ) {
        self.level = level
        self.bands = bands
        self.time = time
        self.colors = colors
        self.strandCount = max(4, min(36, strandCount))
        self.strength = LivingSignalMath.clamp01(strength)
        self.reduceMotionOverride = reduceMotion
    }

    /// Number of velvety aurora-mist currents rendered (defaults to 6 even for legacy callers passing 20).
    public var auroraCurrentCount: Int {
        strandCount <= 12 ? max(4, strandCount) : LivingSignalTokens.auroraCurrentCount
    }

    private var reduceMotion: Bool { reduceMotionOverride ?? Theme.Motion.reduce }

    private static func closedPath(from points: [LivingSignalMath.StrandPoint]) -> Path {
        var path = Path()
        guard points.count >= 3 else { return path }
        let first = points[0]
        let last = points[points.count - 1]
        path.move(to: CGPoint(x: (last.x + first.x) * 0.5, y: (last.y + first.y) * 0.5))
        for i in 0..<points.count {
            let cur = points[i]
            let nxt = points[(i + 1) % points.count]
            path.addQuadCurve(
                to: CGPoint(x: (cur.x + nxt.x) * 0.5, y: (cur.y + nxt.y) * 0.5),
                control: CGPoint(x: cur.x, y: cur.y)
            )
        }
        path.closeSubpath()
        return path
    }

    public var body: some View {
        let palette = (colors.isEmpty ? LivingSignalPalette.screenLookPrism : colors).map(LivingSignalPalette.fullChroma)
        let rawBands = bands.isEmpty ? [level, level * 0.8, level * 0.6] : bands
        let smoothed = smoother.sample(
            level: level,
            bands: rawBands,
            active: level > LivingSignalTokens.silenceThreshold,
            reduceMotion: reduceMotion,
            initialTime: time
        )
        let effectiveTime = reduceMotion ? time * 0.08 : smoothed.phaseTime
        let effectiveStrength = reduceMotion ? strength * 0.38 : strength
        let samples = reduceMotion ? 64 : 88
        let currents = auroraCurrentCount
        let isDark = colorScheme == .dark
        let blend: BlendMode = isDark ? .plusLighter : .normal
        let lv = smoothed.level
        let activeBands = smoothed.bands
        let voice = LivingSignalMath.voiceEnergy(level: lv, bands: activeBands)
        let tau = Double.pi * 2.0
        let energy = (0.52 + 0.36 * strength) * (0.52 + 0.48 * voice)

        GeometryReader { geo in
            let side = max(24.0, min(geo.size.width, geo.size.height))
            let scale = max(0.45, side / 160.0)
            let outerBlur = min(22.0, max(16.0, 17.5 + 3.0 * lv)) * Double(scale)
            let midBlur = Double(LivingSignalTokens.auroraMidBloomBlurRadius) * Double(scale)
            let sheenBlur = Double(LivingSignalTokens.auroraSilkSheenBlurRadius) * 0.9 * Double(scale)

            ZStack {
                // Layer 1: Wide velvety atmospheric aurora mist (6 thick 11–15pt currents at 160pt, 16–22pt Gaussian diffusion).
                Canvas { ctx, size in
                    let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                    let unit = Double(min(size.width, size.height))
                    let baseRadius = unit * 0.258
                    let strokeScale = max(0.45, unit / 160.0)
                    let gradient = Gradient(colors: palette + [palette[0]])

                    for index in 0..<currents {
                        let strand = LivingSignalMath.liquidStrand(
                            center: center,
                            baseRadius: baseRadius,
                            time: effectiveTime,
                            strandIndex: index * 3,
                            strandCount: LivingSignalTokens.defaultStrandCount,
                            bands: activeBands,
                            strength: effectiveStrength * 0.92,
                            sampleCount: 72,
                            level: lv
                        )
                        let path = Self.closedPath(from: strand.points)
                        let dir = LivingSignalMath.strandRand(index, salt: 70) > 0.5 ? 1.0 : -1.0
                        let phase = LivingSignalMath.strandRand(index, salt: 71) * tau
                        let angle = effectiveTime * 0.28 * dir + phase
                        let focus = LivingSignalMath.clamp01((strand.opacity - 0.25) / 0.60)
                        let width = (11.0 + 4.5 * focus) * strokeScale
                        let alpha = ((isDark ? 0.26 : 0.20) + (isDark ? 0.12 : 0.09) * focus) * energy
                        var layerCtx = ctx
                        layerCtx.opacity = LivingSignalMath.clamp01(alpha)
                        layerCtx.stroke(
                            path,
                            with: .conicGradient(gradient, center: center, angle: .radians(angle)),
                            style: StrokeStyle(lineWidth: CGFloat(width), lineCap: .round, lineJoin: .round)
                        )
                    }
                }
                .blur(radius: CGFloat(outerBlur))
                .blendMode(blend)

                // Layer 2: Soft velvety mid-bloom currents (6 thick 7.5–11.5pt currents at 160pt, 9pt Gaussian diffusion).
                Canvas { ctx, size in
                    let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                    let unit = Double(min(size.width, size.height))
                    let baseRadius = unit * 0.258
                    let strokeScale = max(0.45, unit / 160.0)
                    let gradient = Gradient(colors: palette + [palette[0]])

                    for index in 0..<currents {
                        let strand = LivingSignalMath.liquidStrand(
                            center: center,
                            baseRadius: baseRadius,
                            time: effectiveTime,
                            strandIndex: index * 3,
                            strandCount: LivingSignalTokens.defaultStrandCount,
                            bands: activeBands,
                            strength: effectiveStrength * 0.96,
                            sampleCount: 72,
                            level: lv
                        )
                        let path = Self.closedPath(from: strand.points)
                        let dir = LivingSignalMath.strandRand(index, salt: 70) > 0.5 ? 1.0 : -1.0
                        let phase = LivingSignalMath.strandRand(index, salt: 71) * tau
                        let angle = effectiveTime * 0.34 * dir + phase + 0.55
                        let focus = LivingSignalMath.clamp01((strand.opacity - 0.25) / 0.60)
                        let width = (7.5 + 4.0 * focus) * strokeScale
                        let alpha = ((isDark ? 0.24 : 0.19) + (isDark ? 0.12 : 0.09) * focus) * energy
                        var layerCtx = ctx
                        layerCtx.opacity = LivingSignalMath.clamp01(alpha)
                        layerCtx.stroke(
                            path,
                            with: .conicGradient(gradient, center: center, angle: .radians(angle)),
                            style: StrokeStyle(lineWidth: CGFloat(width), lineCap: .round, lineJoin: .round)
                        )
                    }
                }
                .blur(radius: CGFloat(midBlur))
                .blendMode(blend)

                // Layer 3: Ultra-subtle luminous silk inner sheen (0.10–0.18 opacity, broad 4.0–6.5pt velvet fold, ~3.6pt blur).
                // ZERO crisp thin wire lines — reads as ethereal pearlescent aurora light-smoke.
                Canvas { ctx, size in
                    let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                    let unit = Double(min(size.width, size.height))
                    let baseRadius = unit * 0.258
                    let strokeScale = max(0.45, unit / 160.0)
                    let gradient = Gradient(colors: palette + [palette[0]])
                    let sheenSpan = LivingSignalTokens.auroraSilkSheenOpacityMax - LivingSignalTokens.auroraSilkSheenOpacityMin

                    for index in 0..<currents {
                        let strand = LivingSignalMath.liquidStrand(
                            center: center,
                            baseRadius: baseRadius,
                            time: effectiveTime,
                            strandIndex: index * 3,
                            strandCount: LivingSignalTokens.defaultStrandCount,
                            bands: activeBands,
                            strength: effectiveStrength * 0.96,
                            sampleCount: samples,
                            level: lv
                        )
                        let path = Self.closedPath(from: strand.points)
                        let dir = LivingSignalMath.strandRand(index, salt: 70) > 0.5 ? 1.0 : -1.0
                        let phase = LivingSignalMath.strandRand(index, salt: 71) * tau
                        let angle = effectiveTime * 0.38 * dir + phase + 1.1
                        let focus = LivingSignalMath.clamp01((strand.opacity - 0.25) / 0.60)
                        let baseSheen = LivingSignalTokens.auroraSilkSheenOpacityMin + sheenSpan * focus
                        let width = (4.0 + 2.5 * focus) * strokeScale
                        var layerCtx = ctx
                        layerCtx.opacity = LivingSignalMath.clamp01(
                            baseSheen * (isDark ? 1.0 : 0.85) * (0.76 + 0.24 * (0.35 + 0.65 * lv * strength))
                        )
                        layerCtx.stroke(
                            path,
                            with: .conicGradient(gradient, center: center, angle: .radians(angle)),
                            style: StrokeStyle(lineWidth: CGFloat(width), lineCap: .round, lineJoin: .round)
                        )
                    }
                }
                .blur(radius: CGFloat(sheenBlur))
                .blendMode(blend)

                // Layer 4: Subtle atmospheric fine film grain strictly along the hollow aurora annulus.
                Canvas { ctx, size in
                    let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                    let unit = Double(min(size.width, size.height))
                    let baseRadius = unit * 0.250
                    let seed: UInt32 = reduceMotion ? 17 : UInt32(truncatingIfNeeded: max(0, Int(effectiveTime * 18))) &+ 17
                    let dots = LivingSignalMath.deterministicGrainPoints(seed: seed, count: 64, size: size)
                    let innerR = baseRadius * 0.48
                    let outerR = baseRadius * 1.62
                    for dot in dots {
                        let dist = hypot(dot.x - Double(center.x), dot.y - Double(center.y))
                        guard dist >= innerR && dist <= outerR else { continue }
                        let color = dot.bright ? palette[0] : palette[palette.count - 1]
                        ctx.fill(
                            Path(CGRect(x: dot.x, y: dot.y, width: dot.size, height: dot.size)),
                            with: .color(color.opacity(dot.alpha * (0.45 + 0.45 * strength)))
                        )
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Siri / Agent.ly 5-layer click-through screen/window perimeter glow driven by live audio level.
/// Automatically hides itself whenever `hideForCapture` is true so screen captures remain spotless.
public struct LivingPerimeterAuraView: View {
    public let level: Double
    public let bands: [Double]
    public let time: Double
    public let active: Bool
    public let hideForCapture: Bool
    public let colors: [Color]
    public let cornerRadius: CGFloat
    public let reduceMotionOverride: Bool?

    public init(
        level: Double,
        bands: [Double] = [],
        time: Double = 0,
        active: Bool = true,
        hideForCapture: Bool = false,
        colors: [Color] = LivingSignalPalette.screenLookPrism,
        cornerRadius: CGFloat = 0,
        reduceMotion: Bool? = nil
    ) {
        self.level = level
        self.bands = bands
        self.time = time
        self.active = active
        self.hideForCapture = hideForCapture
        self.colors = colors
        self.cornerRadius = cornerRadius
        self.reduceMotionOverride = reduceMotion
    }

    /// Pure capture/activity gate: strictly 0 when hidden for capture or inactive.
    public static func effectiveOpacity(active: Bool, hideForCapture: Bool, level: Double) -> Double {
        guard active && !hideForCapture else { return 0 }
        return LivingSignalMath.clamp01(0.28 + 0.72 * LivingSignalMath.clamp01(level))
    }

    private var reduceMotion: Bool { reduceMotionOverride ?? Theme.Motion.reduce }

    public var body: some View {
        let opacity = Self.effectiveOpacity(active: active, hideForCapture: hideForCapture, level: level)
        if opacity <= 0 {
            Color.clear.allowsHitTesting(false).accessibilityHidden(true)
        } else {
            let palette = colors.isEmpty ? LivingSignalPalette.screenLookPrism : colors
            let gradient = Gradient(colors: palette + [palette[0]])
            let triad = LivingSignalMath.extractSignalTriad(bands: bands, fallbackLevel: level)
            let energy = reduceMotion ? 0.25 : LivingSignalMath.clamp01(0.2 + 0.8 * triad.low)
            let angle = reduceMotion ? 0.0 : time * 0.55

            ZStack {
                if !reduceMotion {
                    // Layer 1: Wide half-res-equivalent chromatic outer bloom.
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            AngularGradient(gradient: gradient, center: .center, angle: .radians(angle)),
                            lineWidth: CGFloat(10 + 18 * energy)
                        )
                        .blur(radius: CGFloat(16 + 18 * energy) * LivingSignalTokens.blurFactor)
                        .opacity(0.45 * opacity)

                    // Layer 2: Mid wave chromatic glow driven by mids.
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            AngularGradient(gradient: gradient, center: .center, angle: .radians(-angle * 1.2 + 1.1)),
                            lineWidth: CGFloat(4 + 8 * triad.mid)
                        )
                        .blur(radius: CGFloat(7 + 8 * triad.mid) * LivingSignalTokens.blurFactor)
                        .opacity(0.62 * opacity)

                    // Layer 3: Inner chromatic rim wash driven by highs.
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            AngularGradient(gradient: gradient, center: .center, angle: .radians(angle * 1.6 + 2.2)),
                            lineWidth: CGFloat(2 + 3 * triad.high)
                        )
                        .blur(radius: 2)
                        .opacity(0.75 * opacity)
                }

                // Layer 4: Crisp 1 px retina perimeter hairline.
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        AngularGradient(gradient: gradient, center: .center, angle: .radians(angle)),
                        lineWidth: 1
                    )
                    .opacity(reduceMotion ? 0.45 * opacity : opacity)

                // Layer 5: Subtle edge-only film grain.
                if !reduceMotion {
                    Canvas { ctx, size in
                        let seed = UInt32(truncatingIfNeeded: max(0, Int(time * 24))) &+ 73
                        let dots = LivingSignalMath.deterministicGrainPoints(seed: seed, count: 48, size: size)
                        let margin = 16.0
                        for dot in dots {
                            let nearEdge = dot.x < margin || dot.x > Double(size.width) - margin
                                || dot.y < margin || dot.y > Double(size.height) - margin
                            guard nearEdge else { continue }
                            ctx.fill(
                                Path(CGRect(x: dot.x, y: dot.y, width: dot.size, height: dot.size)),
                                with: .color(palette[0].opacity(dot.alpha * opacity))
                            )
                        }
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// 4 razor-thin brackets flying inward on `enter-scene` bezier `[0.16, 1, 0.3, 1]` to lock onto an agent's target rect.
public struct CornerBracketLockView: View {
    public let targetRect: CGRect
    public let progress: Double
    public let color: Color
    public let lineWidth: CGFloat
    public let reduceMotionOverride: Bool?

    public init(
        targetRect: CGRect,
        progress: Double = 1.0,
        color: Color = Theme.Palette.canopy,
        lineWidth: CGFloat = 1.5,
        reduceMotion: Bool? = nil
    ) {
        self.targetRect = targetRect
        self.progress = progress
        self.color = color
        self.lineWidth = lineWidth
        self.reduceMotionOverride = reduceMotion
    }

    private var reduceMotion: Bool { reduceMotionOverride ?? Theme.Motion.reduce }

    public var body: some View {
        let effectiveProgress = reduceMotion ? 1.0 : progress
        let layout = LivingSignalMath.cornerBracketLayout(rect: targetRect, progress: effectiveProgress)
        Canvas { ctx, _ in
            var path = Path()
            for corner in layout.corners {
                path.move(to: corner.start)
                path.addLine(to: corner.vertex)
                path.addLine(to: corner.end)
            }
            ctx.opacity = layout.opacity
            ctx.stroke(
                path,
                with: .color(color),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Universal actor-agnostic whimsical Siri-style flowing multi-ribbon liquid-silk chromatic wave
/// (works identically for a full-width menu-bar popover voice bar or alongside any speaking actor's avatar).
/// Gently glides and breathes even at rest (`active == false`), and surges richly outward from center
/// when speaking or listening (`active == true`).
public struct CenterWaveView<Avatar: View>: View {
    public let signal: [Double]
    public let level: Double
    public let accent: Color
    public let colors: [Color]
    public let active: Bool
    public let compact: Bool
    public let time: Double
    public let ribbonCount: Int
    public let reduceMotionOverride: Bool?
    private let hasAvatar: Bool
    private let actorAvatar: Avatar

    @State private var smoother = LivingSignalSmoother()
    @Environment(\.colorScheme) private var colorScheme

    public init(
        signal: [Double],
        accent: Color = Theme.Palette.canopy,
        colors: [Color] = LivingSignalPalette.screenLookPrism,
        active: Bool = true,
        compact: Bool = false,
        time: Double = 0,
        ribbonCount: Int = 14,
        reduceMotion: Bool? = nil,
        @ViewBuilder actorAvatar: () -> Avatar
    ) {
        self.signal = signal
        let avg = signal.isEmpty ? 0.0 : signal.reduce(0, +) / Double(signal.count)
        self.level = LivingSignalMath.clamp01(avg)
        self.accent = accent
        self.colors = colors
        self.active = active
        self.compact = compact
        self.time = time
        self.ribbonCount = max(10, min(18, ribbonCount))
        self.reduceMotionOverride = reduceMotion
        self.hasAvatar = true
        self.actorAvatar = actorAvatar()
    }

    private var reduceMotion: Bool { reduceMotionOverride ?? Theme.Motion.reduce }
    public var barCount: Int { compact ? 13 : 21 }

    private static func smoothSilkPath(from points: [LivingSignalMath.SilkRibbonPoint], size: CGSize) -> Path {
        var path = Path()
        guard points.count >= 2 else { return path }
        let midY = size.height * 0.5
        let halfH = max(2.0, size.height * 0.44)
        func cgPoint(_ pt: LivingSignalMath.SilkRibbonPoint) -> CGPoint {
            CGPoint(x: CGFloat(pt.normalizedX) * size.width, y: midY + CGFloat(pt.offsetY) * halfH)
        }
        path.move(to: cgPoint(points[0]))
        if points.count == 2 {
            path.addLine(to: cgPoint(points[1]))
            return path
        }
        for i in 1..<(points.count - 1) {
            let cur = cgPoint(points[i])
            let nxt = cgPoint(points[i + 1])
            path.addQuadCurve(
                to: CGPoint(x: (cur.x + nxt.x) * 0.5, y: (cur.y + nxt.y) * 0.5),
                control: cur
            )
        }
        path.addLine(to: cgPoint(points[points.count - 1]))
        return path
    }

    private static func ribbonGradient(palette: [Color], alpha: Double, shift: Int) -> Gradient {
        let count = palette.count
        let stops: [Gradient.Stop] = [
            .init(color: palette[shift % count].opacity(alpha * 0.05), location: 0.0),
            .init(color: palette[shift % count].opacity(alpha * 0.72), location: 0.16),
            .init(color: palette[(shift + 1) % count].opacity(alpha), location: 0.38),
            .init(color: palette[(shift + 2) % count].opacity(alpha), location: 0.62),
            .init(color: palette[(shift + 3) % count].opacity(alpha * 0.72), location: 0.84),
            .init(color: palette[(shift + 3) % count].opacity(alpha * 0.05), location: 1.0),
        ]
        return Gradient(stops: stops)
    }

    public var body: some View {
        let basePalette = (colors.isEmpty ? LivingSignalPalette.screenLookPrism : colors).map(LivingSignalPalette.fullChroma)
        let rawLevel = max(level, signal.max() ?? 0)
        let rawBands = signal.isEmpty ? [rawLevel, rawLevel, rawLevel] : signal
        let smoothed = smoother.sample(
            level: rawLevel,
            bands: rawBands,
            active: active,
            reduceMotion: reduceMotion,
            initialTime: time
        )
        let effectiveLevel = smoothed.level
        let effectiveBands = smoothed.bands
        let activeWeight = smoothed.activeWeight
        let effectiveTime = reduceMotion ? 0.0 : smoothed.phaseTime
        let samples = reduceMotion ? 48 : (compact ? 44 : 64)
        let ribbons = compact ? max(10, ribbonCount - 4) : ribbonCount
        let isDark = colorScheme == .dark
        let blend: BlendMode = isDark ? .plusLighter : .normal
        let voice = LivingSignalMath.voiceEnergy(level: effectiveLevel, bands: effectiveBands)
        // Serene softly glowing resting filament when silent (0.44); blooms brightly with real voice energy.
        let energyScale = 0.44 + 0.62 * voice

        HStack(spacing: compact ? 6 : 10) {
            if hasAvatar {
                actorAvatar
            }
            ZStack {
                // Layer 1: Wide outer atmospheric Gaussian prism aura (blur 14 / compact 8).
                Canvas { ctx, size in
                    let bloomIndices = [ribbons / 5, ribbons / 2, (ribbons * 4) / 5]
                    for (pass, idx) in bloomIndices.enumerated() {
                        let ribbon = LivingSignalMath.silkRibbonPoints(
                            ribbonIndex: idx,
                            ribbonCount: ribbons,
                            sampleCount: samples,
                            bands: effectiveBands,
                            level: effectiveLevel,
                            time: effectiveTime,
                            activeWeight: activeWeight,
                            reduceMotion: reduceMotion
                        )
                        let path = Self.smoothSilkPath(from: ribbon.points, size: size)
                        let baseBloom: Double = pass == 1 ? (isDark ? 0.36 : 0.28) : (isDark ? 0.26 : 0.21)
                        let bloomAlpha = baseBloom * energyScale
                        let grad = Self.ribbonGradient(palette: basePalette, alpha: bloomAlpha, shift: pass)
                        let widthRatio: CGFloat = pass == 1 ? 0.48 : 0.36
                        ctx.stroke(
                            path,
                            with: .linearGradient(
                                grad,
                                startPoint: CGPoint(x: 0, y: size.height * 0.5),
                                endPoint: CGPoint(x: size.width, y: size.height * 0.5)
                            ),
                            style: StrokeStyle(lineWidth: max(compact ? 6 : 10, size.height * widthRatio), lineCap: .round, lineJoin: .round)
                        )
                    }
                }
                .blur(radius: compact ? 8 : LivingSignalTokens.outerHazeBlurRadius)
                .blendMode(blend)

                // Layer 2: Mid iridescent silk mist (3–6 pt soft blurred ribbons melting into luminous fog).
                Canvas { ctx, size in
                    for index in stride(from: 0, to: ribbons, by: 2) {
                        let ribbon = LivingSignalMath.silkRibbonPoints(
                            ribbonIndex: index,
                            ribbonCount: ribbons,
                            sampleCount: samples,
                            bands: effectiveBands,
                            level: effectiveLevel,
                            time: effectiveTime,
                            activeWeight: activeWeight,
                            reduceMotion: reduceMotion
                        )
                        let path = Self.smoothSilkPath(from: ribbon.points, size: size)
                        let focus = LivingSignalMath.clamp01((ribbon.opacity - 0.20) / 0.56)
                        let mistAlpha = ((isDark ? 0.17 : 0.15) + (isDark ? 0.14 : 0.11) * focus) * energyScale
                        let mistWidth: CGFloat = compact ? CGFloat(2.2 + 1.8 * focus) : CGFloat(3.2 + 2.6 * focus)
                        let grad = Self.ribbonGradient(palette: basePalette, alpha: mistAlpha, shift: index)
                        ctx.stroke(
                            path,
                            with: .linearGradient(
                                grad,
                                startPoint: CGPoint(x: 0, y: size.height * 0.5),
                                endPoint: CGPoint(x: size.width, y: size.height * 0.5)
                            ),
                            style: StrokeStyle(lineWidth: mistWidth, lineCap: .round, lineJoin: .round)
                        )
                    }
                }
                .blur(radius: compact ? 3.5 : LivingSignalTokens.midMistBlurRadius)
                .blendMode(blend)

                // Layer 3: Almost-imperceptible delicate inner silk wisps (0.7–1.2 pt, 0.14–0.34 soft opacity)
                // softly diffused so individual threads dissolve whimsically into the iridescent haze.
                Canvas { ctx, size in
                    let opacitySpan = LivingSignalTokens.wispCoreOpacityMax - LivingSignalTokens.wispCoreOpacityMin
                    let widthSpan = Double(LivingSignalTokens.wispStrokeWidthMax - LivingSignalTokens.wispStrokeWidthMin)
                    for index in 0..<ribbons {
                        let ribbon = LivingSignalMath.silkRibbonPoints(
                            ribbonIndex: index,
                            ribbonCount: ribbons,
                            sampleCount: samples,
                            bands: effectiveBands,
                            level: effectiveLevel,
                            time: effectiveTime,
                            activeWeight: activeWeight,
                            reduceMotion: reduceMotion
                        )
                        let path = Self.smoothSilkPath(from: ribbon.points, size: size)
                        let opacityNorm = LivingSignalMath.clamp01((ribbon.opacity - 0.20) / 0.56)
                        let widthNorm = LivingSignalMath.clamp01((ribbon.strokeWidth - 0.90) / 1.20)
                        let baseWispAlpha = LivingSignalTokens.wispCoreOpacityMin + opacitySpan * opacityNorm
                        let alpha = LivingSignalMath.clamp01(baseWispAlpha * (isDark ? 1.0 : 0.88) * energyScale)
                        let wispWidth = Double(LivingSignalTokens.wispStrokeWidthMin) + widthSpan * widthNorm
                        let grad = Self.ribbonGradient(palette: basePalette, alpha: alpha, shift: index)
                        ctx.stroke(
                            path,
                            with: .linearGradient(
                                grad,
                                startPoint: CGPoint(x: 0, y: size.height * 0.5),
                                endPoint: CGPoint(x: size.width, y: size.height * 0.5)
                            ),
                            style: StrokeStyle(lineWidth: CGFloat(wispWidth), lineCap: .round, lineJoin: .round)
                        )
                    }
                }
                .blur(radius: compact ? 0.65 : 1.05)
                .blendMode(blend)

                // Layer 4: Subtle atmospheric fine film grain diffused gently along the wave envelope.
                Canvas { ctx, size in
                    let seed: UInt32 = reduceMotion ? 29 : UInt32(truncatingIfNeeded: max(0, Int(effectiveTime * 18))) &+ 29
                    let dots = LivingSignalMath.deterministicGrainPoints(seed: seed, count: compact ? 24 : 44, size: size)
                    let midY = Double(size.height) * 0.5
                    for dot in dots {
                        let cx = (dot.x / max(1.0, Double(size.width))) * 2.0 - 1.0
                        let cy = (dot.y - midY) / max(1.0, Double(size.height) * 0.46)
                        let envelope = exp(-2.2 * cx * cx) * exp(-2.4 * cy * cy)
                        guard envelope >= 0.08 else { continue }
                        let color = dot.bright ? basePalette[0] : basePalette[basePalette.count - 1]
                        ctx.fill(
                            Path(CGRect(x: dot.x, y: dot.y, width: dot.size, height: dot.size)),
                            with: .color(color.opacity(dot.alpha * envelope * energyScale))
                        )
                    }
                }
            }
            .frame(height: compact ? 24 : 44)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension CenterWaveView where Avatar == EmptyView {
    public init(
        signal: [Double],
        accent: Color = Theme.Palette.canopy,
        colors: [Color] = LivingSignalPalette.screenLookPrism,
        active: Bool = true,
        compact: Bool = false,
        time: Double = 0,
        ribbonCount: Int = 14,
        reduceMotion: Bool? = nil
    ) {
        self.signal = signal
        let avg = signal.isEmpty ? 0.0 : signal.reduce(0, +) / Double(signal.count)
        self.level = LivingSignalMath.clamp01(avg)
        self.accent = accent
        self.colors = colors
        self.active = active
        self.compact = compact
        self.time = time
        self.ribbonCount = max(10, min(18, ribbonCount))
        self.reduceMotionOverride = reduceMotion
        self.hasAvatar = false
        self.actorAvatar = EmptyView()
    }
}
