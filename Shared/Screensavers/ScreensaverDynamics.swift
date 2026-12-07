import Foundation

/// Critically damped follower (the "SmoothDamp" integrator). Unlike an exponential chase it
/// starts and stops without a kink in velocity, so visuals driven by music glide instead of
/// jerking. Rising and falling targets use separate smoothing times.
struct ScreensaverSpring: Equatable {
    private(set) var value: Float
    private(set) var velocity: Float = 0

    init(value: Float = 0) { self.value = value }

    mutating func step(toward target: Float, attack: Float, release: Float, dt: Float) {
        guard dt > 0 else { return }
        let smoothTime = max(target > value ? attack : release, 0.0001)
        let omega = 2 / smoothTime
        let x = omega * dt
        let decay = 1 / (1 + x + 0.48 * x * x + 0.235 * x * x * x)
        let change = value - target
        let carried = (velocity + omega * change) * dt
        velocity = (velocity - omega * carried) * decay
        value = target + (change + carried) * decay
    }
}

/// Follows the beat period from detected beats and runs a phase oscillator that keeps
/// ticking between beats. Visuals use the phase to breathe in time with the music.
struct ScreensaverTempo: Equatable {
    static let periods: ClosedRange<Float> = 0.3...1.2
    static let historyLength = 8

    /// Position inside the current beat, 0..<1; a beat lands at 0.
    private(set) var phase: Float = 0
    private(set) var period: Float = 0.5
    /// 0 without a steady beat, approaching 1 while beats keep a consistent period.
    private(set) var confidence: Float = 0
    private var intervals: [Float] = []
    private var sinceBeat: Float = .infinity
    private var consecutiveFolds = 0

    mutating func advance(by dt: Float) {
        sinceBeat += dt
        phase = (phase + dt / period).truncatingRemainder(dividingBy: 1)
        if sinceBeat > period * 2.5 { confidence = max(0, confidence - dt * 0.4) }
    }

    mutating func beat() {
        defer { sinceBeat = 0 }
        guard sinceBeat.isFinite, sinceBeat >= 0.2, sinceBeat <= 2.6 else {
            if sinceBeat > 2.6 {
                intervals.removeAll(keepingCapacity: true)
                consecutiveFolds = 0
            }
            phase = 0
            return
        }
        // Only fold missed beats once the tempo is established; otherwise slow music
        // locks onto half its true period against the initial 0.5 s default.
        var interval = sinceBeat
        if confidence >= 0.3 {
            let multiple = max(1, (sinceBeat / period).rounded())
            if multiple > 1 {
                if consecutiveFolds < 2 || !Self.periods.contains(sinceBeat) {
                    interval = sinceBeat / multiple
                    consecutiveFolds += 1
                }
            } else {
                consecutiveFolds = 0
            }
        } else {
            consecutiveFolds = 0
        }
        while interval > Self.periods.upperBound { interval /= 2 }
        while interval < Self.periods.lowerBound { interval *= 2 }
        intervals.append(interval)
        if intervals.count > Self.historyLength { intervals.removeFirst() }
        let median = intervals.sorted()[intervals.count / 2]
        period = intervals.count < 4 ? median : period + (median - period) * 0.35
        let steady = intervals.filter { abs($0 - median) <= median * 0.12 }.count
        let target = intervals.count >= 4 ? Float(steady) / Float(intervals.count) : 0
        confidence += (target - confidence) * 0.3
        // Phase-locked loop: pull the oscillator gently toward the beat.
        var error = phase
        if error > 0.5 { error -= 1 }
        phase = confidence > 0.3 ? phase - error * 0.35 : 0
        if phase < 0 { phase += 1 }
    }
}

/// Twelve ripple slots for the shaders: center (centered screen units), start time in
/// `ScreensaverMotion.time`, and strength. A slot with zero strength is unused. Twelve
/// slots cover the full lifetime plus Matrix's surface delay at the minimum spawn gap
/// (`12 * 0.35 s = 4.2 s > 3.7 s`), so a new beat never cuts off a live ring.
struct ScreensaverRipples: Equatable {
    var r0 = SIMD4<Float>(0, 0, 0, 0)
    var r1 = SIMD4<Float>(0, 0, 0, 0)
    var r2 = SIMD4<Float>(0, 0, 0, 0)
    var r3 = SIMD4<Float>(0, 0, 0, 0)
    var r4 = SIMD4<Float>(0, 0, 0, 0)
    var r5 = SIMD4<Float>(0, 0, 0, 0)
    var r6 = SIMD4<Float>(0, 0, 0, 0)
    var r7 = SIMD4<Float>(0, 0, 0, 0)
    var r8 = SIMD4<Float>(0, 0, 0, 0)
    var r9 = SIMD4<Float>(0, 0, 0, 0)
    var r10 = SIMD4<Float>(0, 0, 0, 0)
    var r11 = SIMD4<Float>(0, 0, 0, 0)

    static let count = 12

    subscript(index: Int) -> SIMD4<Float> {
        get {
            switch index {
            case 0: r0
            case 1: r1
            case 2: r2
            case 3: r3
            case 4: r4
            case 5: r5
            case 6: r6
            case 7: r7
            case 8: r8
            case 9: r9
            case 10: r10
            default: r11
            }
        }
        set {
            switch index {
            case 0: r0 = newValue
            case 1: r1 = newValue
            case 2: r2 = newValue
            case 3: r3 = newValue
            case 4: r4 = newValue
            case 5: r5 = newValue
            case 6: r6 = newValue
            case 7: r7 = newValue
            case 8: r8 = newValue
            case 9: r9 = newValue
            case 10: r10 = newValue
            default: r11 = newValue
            }
        }
    }
}

enum ScreensaverDrift {
    /// A point that floats across the screen on a slow, never-repeating path. Beats send
    /// ripples out from wherever it is. Centered units: y spans about ±0.4, x about ±0.7.
    static func position(at time: Float) -> SIMD2<Float> {
        SIMD2(
            0.5 * sin(0.083 * time + 1.1) + 0.2 * sin(0.191 * time + 0.3),
            0.26 * sin(0.067 * time + 2.2) + 0.12 * sin(0.157 * time + 0.9))
    }
}
