import Accelerate
import Foundation
import os

/// Latest analyzer output, shared between the audio queue and the render loop.
final class AudioLevelsBox: Sendable {
    private struct State {
        var levels = AudioLevels.silent
        var heardSignal = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var levels: AudioLevels { state.withLock { $0.levels } }

    /// True once the tap has delivered any non-zero sample since the last reset. A tap
    /// that stays all-zero while music plays usually means audio permission was denied.
    var heardSignal: Bool { state.withLock { $0.heardSignal } }

    func publish(_ levels: AudioLevels) { state.withLock { $0.levels = levels } }

    func markHeard() { state.withLock { $0.heardSignal = true } }

    func reset() { state.withLock { $0 = State() } }
}

/// Turns mono PCM into bass / mid / treble levels and beat events.
///
/// Every `hop` samples it windows the latest `size` samples, runs a real FFT and sums
/// band energies. Each band is normalized by its own slowly decaying peak, so quiet and
/// loud recordings both use the full visual range; true silence stays at zero.
/// Not thread-safe: feed it from one serial queue.
final class AudioSpectrumAnalyzer {
    static let size = 1024
    static let hop = 512
    /// Below this RMS (about −60 dBFS) the input counts as silence.
    static let silenceRMS: Float = 0.001
    static let bands: [ClosedRange<Float>] = [30...160, 160...2_000, 2_000...10_000]
    /// Per-hop peak decay: peaks halve in about 1.5 seconds at 48 kHz.
    static let peakDecay: Float = 0.995
    /// Hops ignored after start: a new tap can open with a click that would otherwise
    /// set the peaks far too high for several seconds.
    static let warmUpHops = 8

    private let sampleRate: Float
    private let log2Size: vDSP_Length
    private let setup: FFTSetup
    private let window: [Float]
    private var history: [Float]
    private var pending = 0
    private var real: [Float]
    private var imaginary: [Float]
    private var magnitudes: [Float]
    private var bandPeaks: [Float] = [1e-4, 1e-4, 1e-4]
    private var rmsPeak: Float = 0.02
    private var bassHistory: [Float] = []
    private var lastBeatSample = Int.min / 2
    private var processedSamples = 0
    private var analyzedHops = 0
    private(set) var levels = AudioLevels.silent

    init?(sampleRate: Double) {
        guard sampleRate.isFinite, sampleRate >= 8_000 else { return nil }
        let log2Size = vDSP_Length(log2(Double(Self.size)))
        guard let setup = vDSP_create_fftsetup(log2Size, FFTRadix(kFFTRadix2)) else { return nil }
        self.sampleRate = Float(sampleRate)
        self.log2Size = log2Size
        self.setup = setup
        window = vDSP.window(
            ofType: Float.self, usingSequence: .hanningDenormalized, count: Self.size,
            isHalfWindow: false)
        history = [Float](repeating: 0, count: Self.size)
        real = [Float](repeating: 0, count: Self.size / 2)
        imaginary = [Float](repeating: 0, count: Self.size / 2)
        magnitudes = [Float](repeating: 0, count: Self.size / 2)
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// Appends mono samples; returns true when `levels` changed.
    @discardableResult
    func process(_ samples: UnsafeBufferPointer<Float>) -> Bool {
        var changed = false
        var start = 0
        while start < samples.count {
            let take = min(Self.hop - pending, samples.count - start)
            history.removeFirst(take)
            history.append(contentsOf: samples[start..<(start + take)])
            pending += take
            start += take
            processedSamples += take
            if pending == Self.hop {
                pending = 0
                analyze()
                changed = true
            }
        }
        return changed
    }

    private func analyze() {
        analyzedHops += 1
        guard analyzedHops > Self.warmUpHops else { return }
        let latest = history.suffix(Self.hop).map { $0.isFinite ? $0 : 0 }
        let rms = vDSP.rootMeanSquare(latest)
        guard rms > Self.silenceRMS else {
            levels = AudioLevels(beats: levels.beats)
            bassHistory.removeAll(keepingCapacity: true)
            return
        }
        let windowed = vDSP.multiply(history, window)
        real.withUnsafeMutableBufferPointer { realPointer in
            imaginary.withUnsafeMutableBufferPointer { imaginaryPointer in
                var split = DSPSplitComplex(
                    realp: realPointer.baseAddress!, imagp: imaginaryPointer.baseAddress!)
                windowed.withUnsafeBufferPointer { input in
                    input.baseAddress!.withMemoryRebound(
                        to: DSPComplex.self, capacity: Self.size / 2
                    ) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(Self.size / 2)) }
                }
                vDSP_fft_zrip(setup, &split, 1, log2Size, FFTDirection(FFT_FORWARD))
                magnitudes.withUnsafeMutableBufferPointer { output in
                    vDSP_zvmags(&split, 1, output.baseAddress!, 1, vDSP_Length(Self.size / 2))
                }
            }
        }
        let binWidth = sampleRate / Float(Self.size)
        let bandLevels = Self.bands.map { band -> Float in
            let lower = max(1, Int(band.lowerBound / binWidth))
            let upper = min(Self.size / 2 - 1, Int(band.upperBound / binWidth))
            guard upper >= lower else { return 0 }
            return sqrt(magnitudes[lower...upper].reduce(0, +) / Float(upper - lower + 1))
        }
        // Each band follows its own peak, which halves in about 1.5 seconds, so quiet
        // treble still moves. The floor ties bands together: a band far below the loudest
        // one stays low instead of being amplified to full scale.
        let loudest = max(bandPeaks.max() ?? 0, bandLevels.max() ?? 0)
        var values = [Float](repeating: 0, count: bandLevels.count)
        for index in bandLevels.indices {
            bandPeaks[index] = max(
                bandLevels[index], bandPeaks[index] * Self.peakDecay, loudest * 0.08, 1e-4)
            values[index] = min(1, bandLevels[index] / bandPeaks[index])
        }
        rmsPeak = max(rms, rmsPeak * Self.peakDecay, 0.02)
        var beats = levels.beats
        if detectBeat(bass: values[0]) { beats &+= 1 }
        levels = AudioLevels(
            bass: shape(values[0]), mid: shape(values[1]), treble: shape(values[2]),
            energy: shape(min(1, rms / rmsPeak)), beats: beats)
    }

    /// A beat is bass at least 40% above its recent average, after a quarter-second gap.
    private func detectBeat(bass: Float) -> Bool {
        let historyLength = max(8, Int(sampleRate) / Self.hop)  // about one second
        let average =
            bassHistory.isEmpty ? bass : bassHistory.reduce(0, +) / Float(bassHistory.count)
        bassHistory.append(bass)
        if bassHistory.count > historyLength { bassHistory.removeFirst() }
        let gap = processedSamples - lastBeatSample
        guard bassHistory.count >= 8, bass > 0.35, bass > average * 1.4,
            gap >= Int(sampleRate * 0.25)
        else { return false }
        lastBeatSample = processedSamples
        return true
    }

    /// Slight curve so moderate music already moves the visuals.
    private func shape(_ value: Float) -> Float { pow(max(0, min(1, value)), 0.8) }
}
