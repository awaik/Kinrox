import Foundation

/// Instantaneous band levels from an audio analyzer, each 0...1.
struct AudioLevels: Sendable, Equatable {
    var bass: Float = 0
    var mid: Float = 0
    var treble: Float = 0
    var energy: Float = 0
    /// Increments once per detected beat; the renderer turns changes into a decaying pulse.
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
    var beat: Float = 0
    var beatCount: Float = 0
    var hue: Float = 0
    var reserved: Float = 0
}

/// Turns raw analyzer levels into smooth motion: fast attack and slow release keep the
/// visuals on the beat without flicker, and a gentle idle flow keeps silence alive.
struct ScreensaverMotion: Equatable {
    static let idleFlowRate: Float = 0.55
    static let maximumStep: Double = 0.1

    private(set) var time: Float = 0
    private(set) var flow: Float = 0
    private(set) var bass: Float = 0
    private(set) var mid: Float = 0
    private(set) var treble: Float = 0
    private(set) var energy: Float = 0
    private(set) var beat: Float = 0
    private(set) var beatCount: Float = 0
    private(set) var hue: Float = 0
    private var lastBeats: UInt64?

    /// A still frame for previews: mid-flow, gently lit, as if music were playing.
    static func preview(at seconds: Float) -> ScreensaverMotion {
        var motion = ScreensaverMotion()
        motion.time = seconds
        motion.flow = seconds
        motion.bass = 0.45
        motion.mid = 0.4
        motion.treble = 0.35
        motion.energy = 0.5
        motion.beat = 0.3
        motion.hue = 0
        return motion
    }

    mutating func advance(by seconds: Double, levels: AudioLevels) {
        let step = Float(min(max(seconds, 0), Self.maximumStep))
        guard step > 0 else { return }
        time += step
        bass = Self.follow(bass, toward: levels.bass, attack: 16, release: 3.5, step: step)
        mid = Self.follow(mid, toward: levels.mid, attack: 12, release: 3, step: step)
        treble = Self.follow(treble, toward: levels.treble, attack: 20, release: 4, step: step)
        energy = Self.follow(energy, toward: levels.energy, attack: 8, release: 1.6, step: step)
        if let lastBeats, levels.beats > lastBeats {
            beat = 1
            beatCount += Float(levels.beats - lastBeats)
            hue += 0.03
        }
        lastBeats = levels.beats
        beat *= exp(-step * 4.5)
        flow += step * (Self.idleFlowRate + 1.5 * energy + 0.6 * bass)
        hue = (hue + step * 0.005).truncatingRemainder(dividingBy: 1)
    }

    func uniforms(resolution: CGSize) -> ScreensaverUniforms {
        ScreensaverUniforms(
            resolution: SIMD2(Float(max(resolution.width, 1)), Float(max(resolution.height, 1))),
            time: time, flow: flow, bass: bass, mid: mid, treble: treble, energy: energy,
            beat: beat, beatCount: beatCount, hue: hue)
    }

    private static func follow(
        _ current: Float, toward target: Float, attack: Float, release: Float, step: Float
    ) -> Float {
        let clamped = min(max(target.isFinite ? target : 0, 0), 1)
        let rate = clamped > current ? attack : release
        return current + (clamped - current) * (1 - exp(-rate * step))
    }
}
