import CoreAudio
import Foundation
import Testing

@testable import Kinrox

@Suite("Screensaver audio analysis")
struct ScreensaverAudioTests {
    private let sampleRate = 48_000.0

    private func tone(_ frequency: Double, seconds: Double, amplitude: Float = 0.5) -> [Float] {
        (0..<Int(sampleRate * seconds)).map {
            amplitude * Float(sin(2 * Double.pi * frequency * Double($0) / sampleRate))
        }
    }

    private func analyze(_ samples: [Float]) throws -> AudioLevels {
        let analyzer = try #require(AudioSpectrumAnalyzer(sampleRate: sampleRate))
        samples.withUnsafeBufferPointer { _ = analyzer.process($0) }
        return analyzer.levels
    }

    @Test("Low tones drive bass, high tones drive treble")
    func bands() throws {
        let low = try analyze(tone(80, seconds: 1))
        #expect(low.bass > 0.8)
        #expect(low.energy > 0.5)
        let high = try analyze(tone(5_000, seconds: 1))
        #expect(high.treble > 0.8)
        let mixed = try analyze(
            zip(tone(80, seconds: 1), tone(5_000, seconds: 1, amplitude: 0.01)).map(+))
        #expect(mixed.bass > mixed.treble)
    }

    @Test("Silence produces zero levels and no beats")
    func silence() throws {
        let levels = try analyze([Float](repeating: 0, count: Int(sampleRate)))
        #expect(levels == .silent)
    }

    @Test("A steady kick produces about one beat per kick")
    func beats() throws {
        var samples: [Float] = []
        for _ in 0..<8 {
            samples += tone(60, seconds: 0.12, amplitude: 0.8)
            samples += tone(60, seconds: 0.38, amplitude: 0.02)
        }
        let levels = try analyze(samples)
        #expect((5...8).contains(levels.beats))
    }

    @Test("Isolated kicks separated by silent gaps are still detected without false silent beats")
    func beatsAcrossSilence() throws {
        var samples: [Float] = []
        let silence = [Float](repeating: 0, count: Int(sampleRate * 0.38))
        for _ in 0..<8 {
            samples += tone(60, seconds: 0.12, amplitude: 0.8)
            samples += silence
        }
        let analyzer = try #require(AudioSpectrumAnalyzer(sampleRate: sampleRate))
        samples.withUnsafeBufferPointer { _ = analyzer.process($0) }
        let afterKicks = analyzer.levels.beats
        #expect((6...8).contains(afterKicks))

        let sustainedSilence = [Float](repeating: 0, count: Int(sampleRate * 3))
        sustainedSilence.withUnsafeBufferPointer { _ = analyzer.process($0) }
        #expect(analyzer.levels.beats == afterKicks)
        #expect(analyzer.levels.energy == 0 && analyzer.levels.bass == 0)
    }

    @Test("Beats are found in a dense mix with a steady bass line")
    func beatsInDenseMix() throws {
        var samples: [Float] = []
        let pad = tone(220, seconds: 4, amplitude: 0.2)
        let bassLine = tone(55, seconds: 4, amplitude: 0.25)
        samples = zip(pad, bassLine).map(+)
        let period = Int(sampleRate * 0.5)
        for start in stride(from: 0, to: samples.count, by: period) {
            for index in 0..<min(Int(sampleRate * 0.08), samples.count - start) {
                let decay = Float(exp(-Double(index) / (sampleRate * 0.03)))
                samples[start + index] +=
                    0.7 * decay
                    * Float(sin(2 * Double.pi * 70 * Double(index) / sampleRate))
            }
        }
        let levels = try analyze(samples)
        #expect((6...8).contains(levels.beats))
    }

    @Test("Analyzer rejects sample rates it cannot use")
    func invalidRate() {
        #expect(AudioSpectrumAnalyzer(sampleRate: 0) == nil)
        #expect(AudioSpectrumAnalyzer(sampleRate: .nan) == nil)
    }

    @Test("The level box resets heard signal and levels together")
    func box() {
        let box = AudioLevelsBox()
        box.publish(AudioLevels(bass: 1, beats: 3))
        box.markHeard()
        #expect(box.heardSignal && box.levels.beats == 3)
        box.reset()
        #expect(!box.heardSignal && box.levels == .silent)
    }

    @Test("Tap-only aggregate excludes hardware subdevices and masks non-tap streams")
    func tapOnlyAggregateAndStreamMask() {
        guard #available(macOS 14.2, *) else { return }
        let tapUUID = UUID()
        let settings = SystemAudioTap.tapOnlyAggregateSettings(tapUUID: tapUUID)
        #expect(settings[kAudioAggregateDeviceSubDeviceListKey] == nil)
        #expect(settings[kAudioAggregateDeviceMainSubDeviceKey] == nil)
        #expect(settings[kAudioAggregateDeviceIsPrivateKey] as? Bool == true)
        #expect(
            SystemAudioTap.streamUsageMask(totalStreams: 3, includedStreams: 2..<3) == [0, 0, 1])
    }

    @Test("Silent process tap with loud hardware input produces silent analyzer levels")
    func tapConsumerExcludesNonTapBuffers() throws {
        guard #available(macOS 14.2, *) else { return }
        var format = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8,
            mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        let box = AudioLevelsBox()
        let consumer = try #require(
            TapConsumer(format: format, output: box, includedBuffers: 1..<2))

        // Buffer 0 simulates a duplex hardware microphone with a loud 80 Hz tone;
        // Buffer 1 simulates a silent stereo process tap.
        let frames = Int(sampleRate)
        var hardware = tone(80, seconds: 1, amplitude: 0.9)
        var silentTap = [Float](repeating: 0, count: frames * 2)
        let list = AudioBufferList.allocate(maximumBuffers: 2)
        defer { free(list.unsafeMutablePointer) }
        hardware.withUnsafeMutableBufferPointer { hw in
            silentTap.withUnsafeMutableBufferPointer { tap in
                list[0] = AudioBuffer(
                    mNumberChannels: 1,
                    mDataByteSize: UInt32(hw.count * MemoryLayout<Float>.size),
                    mData: hw.baseAddress)
                list[1] = AudioBuffer(
                    mNumberChannels: 2,
                    mDataByteSize: UInt32(tap.count * MemoryLayout<Float>.size),
                    mData: tap.baseAddress)
                consumer.consume(list.unsafePointer)
            }
        }
        #expect(box.levels == .silent)
        #expect(!box.heardSignal)

        // With buffer 0 disabled (nil/0 bytes) and audio on buffer 1, the tap still drives bass.
        let mono = tone(80, seconds: 1, amplitude: 0.5)
        var stereoTap = [Float](repeating: 0, count: frames * 2)
        for index in 0..<frames {
            stereoTap[index * 2] = mono[index]
            stereoTap[index * 2 + 1] = mono[index]
        }
        stereoTap.withUnsafeMutableBufferPointer { tap in
            list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 0, mData: nil)
            list[1] = AudioBuffer(
                mNumberChannels: 2,
                mDataByteSize: UInt32(tap.count * MemoryLayout<Float>.size),
                mData: tap.baseAddress)
            consumer.consume(list.unsafePointer)
        }
        #expect(box.heardSignal)
        #expect(box.levels.bass > 0.8)
    }

    @Test("Rebuild teardown clears published levels and heard state when output disappears")
    func rebuildClearsStaleLevelsOnMissingOutput() async throws {
        guard #available(macOS 14.2, *) else { return }
        let box = AudioLevelsBox()
        box.publish(AudioLevels(bass: 0.9, mid: 0.5, treble: 0.4, energy: 0.8, beats: 2))
        box.markHeard()
        let tap = SystemAudioTap(
            output: box, ownedProcesses: { [AudioObjectID(42)] }, defaultOutput: { nil })
        tap.start()
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while box.heardSignal || box.levels != .silent, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        tap.stop()
        #expect(box.levels == .silent)
        #expect(!box.heardSignal)
        #expect(!tap.isCapturing)
    }
}

@Suite("Screensaver motion")
struct ScreensaverMotionTests {
    private static let frame = 1.0 / 120
    private static let loud = AudioLevels(bass: 1, mid: 1, treble: 1, energy: 1)

    @Test("Silence still flows; music swells the flow gently, never in a rush")
    func flow() {
        var quiet = ScreensaverMotion()
        var music = ScreensaverMotion()
        for _ in 0..<1_200 {
            quiet.advance(by: Self.frame, levels: .silent)
            music.advance(by: Self.frame, levels: Self.loud)
        }
        #expect(quiet.flow > 5)
        #expect(music.flow > quiet.flow * 1.3)
        #expect(music.flow < quiet.flow * 1.7)
        #expect(music.bass > 0.95 && quiet.bass == 0)
        #expect(music.swell > 0.9)
    }

    @Test("Geometry follows the slow swell; light follows the faster springs")
    func speeds() {
        var motion = ScreensaverMotion()
        for _ in 0..<30 { motion.advance(by: Self.frame, levels: Self.loud) }
        #expect(motion.bass > 0.6)
        #expect(motion.swell < 0.25)
    }

    @Test("Springs rise without a kink and never overshoot")
    func spring() {
        var spring = ScreensaverSpring()
        var previous: Float = 0
        var previousStep: Float = 0
        for index in 0..<240 {
            spring.step(toward: 1, attack: 0.2, release: 0.5, dt: 1.0 / 120)
            let step = spring.value - previous
            #expect(spring.value <= 1.0001)
            if index < 3 { #expect(step >= previousStep) }
            previous = spring.value
            previousStep = step
        }
        #expect(spring.value > 0.99)
    }

    @Test("A beat rises smoothly to one, then fades within a second")
    func beatPulse() {
        var motion = ScreensaverMotion()
        motion.advance(by: Self.frame, levels: AudioLevels(beats: 0))
        motion.advance(by: Self.frame, levels: AudioLevels(beats: 1))
        #expect(motion.beat < 0.3 && motion.beatCount == 1)
        var peak: Float = 0
        for _ in 0..<20 {
            motion.advance(by: Self.frame, levels: AudioLevels(beats: 1))
            peak = max(peak, motion.beat)
        }
        #expect(peak > 0.95)
        for _ in 0..<100 { motion.advance(by: Self.frame, levels: AudioLevels(beats: 1)) }
        #expect(motion.beat < 0.05)
    }

    @Test("Beats start ripples at the drifting point and recycle only expired slots")
    func ripples() {
        var motion = ScreensaverMotion()
        var beats: UInt64 = 0
        var spawned: [Float] = []
        motion.advance(by: Self.frame, levels: AudioLevels(beats: beats))
        for _ in 0..<6 {
            beats += 1
            motion.advance(by: Self.frame, levels: AudioLevels(beats: beats))
            spawned.append(motion.time)
            for _ in 0..<59 { motion.advance(by: Self.frame, levels: AudioLevels(beats: beats)) }
        }
        let slots = (0..<ScreensaverRipples.count).map { motion.ripples[$0] }
        let activeStarts = slots.filter { $0.w > 0 }.map(\.z)
        #expect(activeStarts.count == 6)
        for start in spawned {
            #expect(activeStarts.contains { abs($0 - start) < 1e-4 })
        }
        let latest = slots.filter { $0.w > 0 }.max { $0.z < $1.z }!
        let point = ScreensaverDrift.position(at: latest.z)
        #expect(abs(latest.x - point.x) < 1e-4 && abs(latest.y - point.y) < 1e-4)

        // Rapid beats at the minimum spawn gap recycle only after Matrix's full lifetime + delay.
        var rapid = ScreensaverMotion()
        var rapidBeats: UInt64 = 0
        rapid.advance(by: Self.frame, levels: AudioLevels(beats: rapidBeats))
        for step in 0..<(ScreensaverRipples.count + 4) {
            let slotIndex = step % ScreensaverRipples.count
            let previous = rapid.ripples[slotIndex]
            rapidBeats += 1
            rapid.advance(by: Self.frame, levels: AudioLevels(beats: rapidBeats))
            if previous.w > 0 {
                #expect(rapid.time - previous.z >= ScreensaverMotion.rippleLifetime + 0.5)
            }
            for _ in 0..<42 {
                rapid.advance(by: Self.frame, levels: AudioLevels(beats: rapidBeats))
            }
        }

        var burst = ScreensaverMotion()
        burst.advance(by: Self.frame, levels: AudioLevels(beats: 0))
        burst.advance(by: Self.frame, levels: AudioLevels(beats: 1))
        burst.advance(by: Self.frame, levels: AudioLevels(beats: 2))
        let used = (0..<ScreensaverRipples.count).filter { burst.ripples[$0].w > 0 }
        #expect(used.count == 1)
    }

    @Test("The tempo oscillator locks onto steady beats and lets go in silence")
    func tempo() {
        var motion = ScreensaverMotion()
        var beats: UInt64 = 0
        for frame in 0..<(120 * 8) {
            if frame % 60 == 0 { beats += 1 }
            motion.advance(by: Self.frame, levels: AudioLevels(beats: beats))
        }
        #expect(abs(motion.tempo.period - 0.5) < 0.03)
        #expect(motion.tempo.confidence > 0.6)
        for _ in 0..<(120 * 6) { motion.advance(by: Self.frame, levels: AudioLevels(beats: beats)) }
        #expect(motion.tempo.confidence < 0.1)
    }

    @Test("Slow 60 BPM music locks onto 1 second; an isolated missed beat at 120 BPM stays locked")
    func tempoSlowAndMissedBeat() {
        var slow = ScreensaverMotion()
        var slowBeats: UInt64 = 0
        for frame in 0..<(120 * 10) {
            if frame % 120 == 0 { slowBeats += 1 }
            slow.advance(by: Self.frame, levels: AudioLevels(beats: slowBeats))
        }
        #expect(abs(slow.tempo.period - 1.0) < 0.05)
        #expect(slow.tempo.confidence > 0.6)

        var missed = ScreensaverMotion()
        var missedBeats: UInt64 = 0
        for frame in 0..<(120 * 10) {
            let beatNumber = frame / 60
            if frame % 60 == 0, beatNumber != 12 { missedBeats += 1 }
            missed.advance(by: Self.frame, levels: AudioLevels(beats: missedBeats))
        }
        #expect(abs(missed.tempo.period - 0.5) < 0.05)
        #expect(missed.tempo.confidence > 0.6)
    }

    @Test("The dance pulses with beats and changes speed without a jolt")
    func dance() {
        var motion = ScreensaverMotion()
        var values: [Float] = []
        var beats: UInt64 = 0
        for frame in 0..<(120 * 4) {
            if frame % 60 == 0 { beats += 1 }
            let age = Double(frame % 60) / 120
            let bass = Float(0.25 + 0.75 * exp(-age / 0.12))
            motion.advance(
                by: Self.frame, levels: AudioLevels(bass: bass, energy: 0.7, beats: beats))
            values.append(motion.dance)
        }
        let lastBeat = values.suffix(60)
        #expect(lastBeat.max()! - lastBeat.min()! > 0.22)
        let velocities = zip(values.dropFirst(), values).map { $0 - $1 }
        let jolts = zip(velocities.dropFirst(), velocities).map { abs($0 - $1) }
        #expect(jolts.max()! < 0.01)
    }

    @Test("The hue drifts continuously, without a jump on a beat")
    func hue() {
        var motion = ScreensaverMotion()
        motion.advance(by: Self.frame, levels: AudioLevels(beats: 0))
        let before = motion.hue
        motion.advance(by: Self.frame, levels: AudioLevels(beats: 1))
        #expect(abs(motion.hue - before) < 0.001)
    }

    @Test("Long frame gaps and bad levels cannot jump or poison the motion")
    func clamps() {
        var motion = ScreensaverMotion()
        motion.advance(
            by: 30, levels: AudioLevels(bass: .nan, mid: 4, treble: -1, energy: .infinity))
        #expect(motion.time <= Float(ScreensaverMotion.maximumStep) + 0.0001)
        #expect(motion.bass.isFinite && motion.mid <= 1 && motion.treble >= 0 && motion.energy <= 1)
        #expect(motion.swell.isFinite && motion.hue.isFinite)
    }

    @Test("Frame clock snaps display jitter without losing elapsed time at other rates")
    func frameClock() {
        var jitter = ScreensaverFrameClock()
        _ = jitter.step(at: 10.0, frameRate: 120)
        #expect(abs(jitter.step(at: 10.0091, frameRate: 120) - 1.0 / 120) < 1e-9)
        #expect(abs(jitter.step(at: 10.0249, frameRate: 120) - 2.0 / 120) < 1e-9)

        var ninety = ScreensaverFrameClock()
        var now = 0.0
        _ = ninety.step(at: now, frameRate: 120)
        var elapsed = 0.0
        for _ in 0..<90 {
            now += 1.0 / 90
            elapsed += ninety.step(at: now, frameRate: 120)
        }
        #expect(abs(elapsed - 1.0) < 1.0 / 120)

        var mixed = ScreensaverFrameClock()
        var mixedNow = 0.0
        _ = mixed.step(at: mixedNow, frameRate: 120)
        var mixedElapsed = 0.0
        let pattern = [0.011, 0.007, 0.013, 0.009, 0.010]
        for _ in 0..<20 {
            for dt in pattern {
                mixedNow += dt
                mixedElapsed += mixed.step(at: mixedNow, frameRate: 120)
            }
        }
        #expect(abs(mixedElapsed - 1.0) < 1.0 / 120)
    }

    @Test("Swift uniforms match the Metal layout")
    func layout() {
        #expect(MemoryLayout<ScreensaverUniforms>.stride == 272)
        #expect(MemoryLayout<ScreensaverUniforms>.offset(of: \.time) == 8)
        #expect(MemoryLayout<ScreensaverUniforms>.offset(of: \.swell) == 32)
        #expect(MemoryLayout<ScreensaverUniforms>.offset(of: \.frameDelta) == 52)
        #expect(MemoryLayout<ScreensaverUniforms>.offset(of: \.drift) == 56)
        #expect(MemoryLayout<ScreensaverUniforms>.offset(of: \.ripples) == 64)
        #expect(MemoryLayout<ScreensaverUniforms>.offset(of: \.dance) == 256)
    }
}

@Suite("Screensaver monitor")
@MainActor struct ScreensaverMonitorTests {
    private final class FakeCapture: ScreensaverAudioCapture {
        var started = 0
        var stopped = 0
        func start() { started += 1 }
        func stop() { stopped += 1 }
    }

    @Test("Start and stop own the capture once; stop clears levels")
    func lifecycle() {
        let capture = FakeCapture()
        let monitor = ScreensaverAudioMonitor { _ in capture }
        monitor.start()
        monitor.start()
        #expect(capture.started == 1 && monitor.isListening)
        monitor.box.publish(AudioLevels(bass: 1))
        monitor.stop()
        #expect(capture.stopped == 1 && !monitor.isListening)
        #expect(monitor.levels() == .silent)
    }

    @Test("Silent capture while music plays shows the permission hint")
    func permissionHint() async throws {
        let monitor = ScreensaverAudioMonitor { _ in FakeCapture() }
        monitor.isMusicAudible = { true }
        monitor.start()
        defer { monitor.stop() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while !monitor.showsPermissionHint, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(monitor.showsPermissionHint)
        monitor.box.markHeard()
        try await Task.sleep(for: .milliseconds(1_200))
        #expect(!monitor.showsPermissionHint)
    }
}
