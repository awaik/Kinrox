import Foundation

/// Instantaneous band levels from an audio analyzer, each 0...1.
struct AudioLevels: Sendable, Equatable {
    var bass: Float = 0
    var mid: Float = 0
    var treble: Float = 0
    var energy: Float = 0
    /// Increments once per detected beat; the renderer turns changes into events.
    var beats: UInt64 = 0

    static let silent = AudioLevels()
}

/// Mirrors `ScreensaverUniforms` in ScreensaverShaderCommon.h byte for byte.
struct ScreensaverUniforms: Equatable {
    var resolution = SIMD2<Float>(1, 1)
    var time: Float = 0
    var flow: Float = 0
    var bass: Float = 0
    var mid: Float = 0
    var treble: Float = 0
    var energy: Float = 0
    var swell: Float = 0
    var beat: Float = 0
    var tempoPhase: Float = 0
    var tempoConfidence: Float = 0
    var hue: Float = 0
    var frameDelta: Float = 0
    var drift = SIMD2<Float>(0, 0)
    var ripples = ScreensaverRipples()
    var dance: Float = 0
}

/// Turns raw analyzer levels into smooth motion, separated by speed as music visualizers do:
///
/// - `swell` (about 1.5 s) moves geometry: wave height, zoom, camera speed;
/// - `bass`, `mid`, `treble`, `energy` (about 0.25 s, critically damped) drive light only;
/// - beats never move anything directly. Each one starts a soft pulse with a rounded attack,
///   a ripple ring from the drifting point, and nudges the hue; a tempo oscillator keeps
///   breathing between beats.
struct ScreensaverMotion: Equatable {
    static let idleFlowRate: Float = 0.6
    static let swellFlowRate: Float = 0.35
    static let maximumStep: Double = 0.1
    /// Rise time of the beat pulse; it peaks at 1 after this many seconds.
    static let beatRise: Float = 0.12
    /// Time constant of the pulse's fade after its peak.
    static let beatFall: Float = 0.22
    static let rippleLifetime: Float = 3.2
    static let rippleGap: Float = 0.35

    private(set) var time: Float = 0
    private(set) var flow: Float = 0
    private(set) var frameDelta: Float = 0
    private(set) var beat: Float = 0
    private(set) var beatCount: Float = 0
    private(set) var tempo = ScreensaverTempo()
    private(set) var ripples = ScreensaverRipples()
    private var bassSpring = ScreensaverSpring()
    private var midSpring = ScreensaverSpring()
    private var trebleSpring = ScreensaverSpring()
    private var energySpring = ScreensaverSpring()
    private var swellSpring = ScreensaverSpring()
    private var hueSpring = ScreensaverSpring()
    private var danceSpring = ScreensaverSpring()
    private var hueTarget: Float = 0
    private var sinceBeat: Float = .infinity
    private var lastRipple: Float = -.infinity
    private var nextRipple = 0
    private var lastBeats: UInt64?

    var bass: Float { Self.unit(bassSpring.value) }
    var mid: Float { Self.unit(midSpring.value) }
    var treble: Float { Self.unit(trebleSpring.value) }
    var energy: Float { Self.unit(energySpring.value) }
    var swell: Float { Self.unit(swellSpring.value) }
    var hue: Float { hueSpring.value }
    /// Smooth pulse for geometry: bass, beat and tempo breathing, damped once more.
    var dance: Float { Self.unit(danceSpring.value) }

    /// A still frame for previews: mid-flow, gently lit, as if music were playing.
    static func preview(at seconds: Float) -> ScreensaverMotion {
        var motion = ScreensaverMotion()
        motion.time = seconds
        motion.flow = seconds
        motion.bassSpring = ScreensaverSpring(value: 0.45)
        motion.midSpring = ScreensaverSpring(value: 0.4)
        motion.trebleSpring = ScreensaverSpring(value: 0.35)
        motion.energySpring = ScreensaverSpring(value: 0.5)
        motion.swellSpring = ScreensaverSpring(value: 0.55)
        motion.beat = 0.3
        motion.danceSpring = ScreensaverSpring(value: 0.5)
        for (slot, age) in [Float(0.7), 1.6].enumerated() {
            let start = seconds - age
            let center = ScreensaverDrift.position(at: start)
            motion.ripples[slot] = SIMD4(center.x, center.y, start, 0.8)
        }
        return motion
    }

    mutating func advance(by seconds: Double, levels: AudioLevels) {
        let step = Float(min(max(seconds, 0), Self.maximumStep))
        guard step > 0 else { return }
        time += step
        frameDelta = step
        bassSpring.step(toward: Self.unit(levels.bass), attack: 0.1, release: 0.32, dt: step)
        midSpring.step(toward: Self.unit(levels.mid), attack: 0.12, release: 0.36, dt: step)
        trebleSpring.step(toward: Self.unit(levels.treble), attack: 0.1, release: 0.3, dt: step)
        energySpring.step(toward: Self.unit(levels.energy), attack: 0.18, release: 0.55, dt: step)
        swellSpring.step(toward: Self.unit(levels.energy), attack: 0.9, release: 2.2, dt: step)

        tempo.advance(by: step)
        sinceBeat += step
        if let lastBeats, levels.beats > lastBeats {
            beatCount += Float(levels.beats - lastBeats)
            sinceBeat = 0
            tempo.beat()
            hueTarget += 0.015
            spawnRipple(strength: 0.55 + 0.45 * Self.unit(levels.bass))
        }
        lastBeats = levels.beats
        // Rounded pulse: an ease-in-out rise to 1 at `beatRise` (no jolt at the start),
        // then a soft exponential tail.
        let s = sinceBeat / Self.beatRise
        if !s.isFinite {
            beat = 0
        } else if s < 1 {
            beat = s * s * (3 - 2 * s)
        } else {
            beat = exp(-(sinceBeat - Self.beatRise) / Self.beatFall)
        }

        let breathing = tempo.confidence * (0.5 + 0.5 * cos(2 * Float.pi * tempo.phase))
        danceSpring.step(
            toward: 0.3 * bass + 0.55 * beat + 0.15 * breathing, attack: 0.07, release: 0.22,
            dt: step)

        flow += step * (Self.idleFlowRate + Self.swellFlowRate * swell)
        hueTarget += step * 0.004
        hueSpring.step(toward: hueTarget, attack: 1.6, release: 1.6, dt: step)
        if hueTarget > 64 {
            hueTarget -= 64
            hueSpring = ScreensaverSpring(value: hueSpring.value - 64)
        }
    }

    private mutating func spawnRipple(strength: Float) {
        guard time - lastRipple >= Self.rippleGap else { return }
        lastRipple = time
        let center = ScreensaverDrift.position(at: time)
        ripples[nextRipple] = SIMD4(center.x, center.y, time, strength)
        nextRipple = (nextRipple + 1) % ScreensaverRipples.count
    }

    /// Uniforms for one frame. `hasHistory` is false when a feedback screensaver has no
    /// previous frame to blend, which the shaders read as a zero `frameDelta`.
    func uniforms(resolution: CGSize, hasHistory: Bool = true) -> ScreensaverUniforms {
        ScreensaverUniforms(
            resolution: SIMD2(Float(max(resolution.width, 1)), Float(max(resolution.height, 1))),
            time: time, flow: flow, bass: bass, mid: mid, treble: treble, energy: energy,
            swell: swell, beat: beat, tempoPhase: tempo.phase,
            tempoConfidence: tempo.confidence, hue: hue,
            frameDelta: hasHistory ? frameDelta : 0, drift: ScreensaverDrift.position(at: time),
            ripples: ripples, dance: dance)
    }

    private static func unit(_ value: Float) -> Float {
        min(max(value.isFinite ? value : 0, 0), 1)
    }
}
