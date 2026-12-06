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
    @Test("Silence still flows; music speeds the flow up")
    func flow() {
        var quiet = ScreensaverMotion()
        var loud = ScreensaverMotion()
        for _ in 0..<120 {
            quiet.advance(by: 1.0 / 60, levels: .silent)
            loud.advance(by: 1.0 / 60, levels: AudioLevels(bass: 1, mid: 1, treble: 1, energy: 1))
        }
        #expect(quiet.flow > 1.0)
        #expect(loud.flow > quiet.flow * 2)
        #expect(loud.bass > 0.95 && quiet.bass == 0)
    }

    @Test("A beat pulses to one and fades within a second")
    func beatPulse() {
        var motion = ScreensaverMotion()
        motion.advance(by: 1.0 / 60, levels: AudioLevels(beats: 0))
        motion.advance(by: 1.0 / 60, levels: AudioLevels(beats: 1))
        #expect(motion.beat > 0.9 && motion.beatCount == 1)
        for _ in 0..<60 { motion.advance(by: 1.0 / 60, levels: AudioLevels(beats: 1)) }
        #expect(motion.beat < 0.02)
    }

    @Test("Long frame gaps and bad levels cannot jump or poison the motion")
    func clamps() {
        var motion = ScreensaverMotion()
        motion.advance(
            by: 30, levels: AudioLevels(bass: .nan, mid: 4, treble: -1, energy: .infinity))
        #expect(motion.time <= Float(ScreensaverMotion.maximumStep) + 0.0001)
        #expect(motion.bass.isFinite && motion.mid <= 1 && motion.treble >= 0 && motion.energy <= 1)
    }

    @Test("Swift uniforms match the Metal layout")
    func layout() {
        #expect(MemoryLayout<ScreensaverUniforms>.stride == 48)
        #expect(MemoryLayout<ScreensaverUniforms>.offset(of: \.time) == 8)
        #expect(MemoryLayout<ScreensaverUniforms>.offset(of: \.reserved) == 44)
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
