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
/// Every `hop` samples it windows the latest `size` samples and runs a real FFT.
///
/// - Levels are in decibels below each band's own slowly falling peak, mapped over
///   `rangeDB`, which matches how loudness is heard and keeps quiet passages from being
///   amplified into noise. A band's reference never drops more than `tieDB` below the
///   loudest band, so a faint band stays faint.
/// - A noise gate with hysteresis keeps true silence at zero.
/// - Beats come from spectral flux (the rise of the log spectrum, bass weighted) above an
///   adaptive median threshold, picked at local maxima, which catches kicks and snares in
///   dense mixes far better than a bass level threshold.
///
/// Not thread-safe: feed it from one serial queue.
final class AudioSpectrumAnalyzer {
    static let size = 1024
    static let hop = 512
    static let gateOpenDB: Float = -56
    static let gateCloseDB: Float = -64
    static let bands: [ClosedRange<Float>] = [30...160, 160...2_000, 2_000...10_000]
    static let rangeDB: Float = 30
    static let tieDB: Float = 22
    static let peakFallPerSecond: Float = 2.5
    static let fluxBand: ClosedRange<Float> = 30...6_000
    static let fluxHistorySeconds: Float = 0.75
    static let minimumBeatGap: Float = 0.22
    /// Hops ignored after start: a new tap can open with a click that would otherwise
    /// set the peaks far too high for several seconds.
    static let warmUpHops = 8

    private let sampleRate: Float
    private let log2Size: vDSP_Length
    private let setup: FFTSetup
    private let window: [Float]
    private let peakFallPerHop: Float
    private let fluxBins: ClosedRange<Int>
    private let fluxWeights: [Float]
    private let fluxHistoryLength: Int
    private var history: [Float]
    private var pending = 0
    private var real: [Float]
    private var imaginary: [Float]
    private var magnitudes: [Float]
    private var logSpectrum: [Float]
    private var previousLogSpectrum: [Float]
    private var hasPreviousSpectrum = false
    private var bandPeaksDB: [Float] = [-120, -120, -120]
    private var rmsPeakDB: Float = -120
    private var gateOpen = false
    private var fluxHistory: [Float] = []
    private var fluxPeak: Float = 0
    private var recentFlux: (older: Float, previous: Float) = (0, 0)
    private var previousThreshold: Float = .infinity
    private var lastBeatSample = Int.min / 2
    private var processedSamples = 0
    private var analyzedHops = 0
    private(set) var levels = AudioLevels.silent

    init?(sampleRate: Double) {
        guard sampleRate.isFinite, sampleRate >= 8_000 else { return nil }
        let log2Size = vDSP_Length(log2(Double(Self.size)))
        guard let setup = vDSP_create_fftsetup(log2Size, FFTRadix(kFFTRadix2)) else { return nil }
        let rate = Float(sampleRate)
        self.sampleRate = rate
        self.log2Size = log2Size
        self.setup = setup
        window = vDSP.window(
            ofType: Float.self, usingSequence: .hanningDenormalized, count: Self.size,
            isHalfWindow: false)
        peakFallPerHop = Self.peakFallPerSecond * Float(Self.hop) / rate
        let binWidth = rate / Float(Self.size)
        let lower = max(1, Int(Self.fluxBand.lowerBound / binWidth))
        let upper = max(lower, min(Self.size / 2 - 1, Int(Self.fluxBand.upperBound / binWidth)))
        fluxBins = lower...upper
        fluxWeights = fluxBins.map { Float($0) * binWidth < 200 ? 2 : 1 }
        fluxHistoryLength = max(8, Int(Self.fluxHistorySeconds * rate / Float(Self.hop)))
        history = [Float](repeating: 0, count: Self.size)
        real = [Float](repeating: 0, count: Self.size / 2)
        imaginary = [Float](repeating: 0, count: Self.size / 2)
        magnitudes = [Float](repeating: 0, count: Self.size / 2)
        logSpectrum = [Float](repeating: 0, count: Self.size / 2)
        previousLogSpectrum = [Float](repeating: 0, count: Self.size / 2)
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
        let rmsDB = Self.decibels(power: vDSP.meanSquare(latest))
        gateOpen = rmsDB > (gateOpen ? Self.gateCloseDB : Self.gateOpenDB)
        guard gateOpen else {
            for index in fluxBins { previousLogSpectrum[index] = 0 }
            hasPreviousSpectrum = true
            var beats = levels.beats
            if recordFlux(0) { beats &+= 1 }
            levels = AudioLevels(beats: beats)
            return
        }
        spectrum()
        let binWidth = sampleRate / Float(Self.size)
        let bandDB = Self.bands.map { band -> Float in
            let lower = max(1, Int(band.lowerBound / binWidth))
            let upper = min(Self.size / 2 - 1, Int(band.upperBound / binWidth))
            guard upper >= lower else { return -120 }
            return Self.decibels(
                power: magnitudes[lower...upper].reduce(0, +) / Float(upper - lower + 1))
        }
        let loudest = max(bandPeaksDB.max() ?? -120, bandDB.max() ?? -120)
        var values = [Float](repeating: 0, count: bandDB.count)
        for index in bandDB.indices {
            bandPeaksDB[index] = max(
                bandDB[index], bandPeaksDB[index] - peakFallPerHop, loudest - Self.tieDB)
            values[index] = Self.unit(bandDB[index], below: bandPeaksDB[index])
        }
        rmsPeakDB = max(rmsDB, rmsPeakDB - peakFallPerHop)
        var beats = levels.beats
        if detectBeat() { beats &+= 1 }
        levels = AudioLevels(
            bass: values[0], mid: values[1], treble: values[2],
            energy: Self.unit(rmsDB, below: rmsPeakDB), beats: beats)
    }

    /// Fills `magnitudes` (squared) and `logSpectrum` from the windowed history.
    private func spectrum() {
        let windowed = vDSP.multiply(history.map { $0.isFinite ? $0 : 0 }, window)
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
        let scale = 1 / Float(Self.size)
        for index in fluxBins {
            logSpectrum[index] = log1p(100 * sqrt(magnitudes[index]) * scale)
        }
    }

    /// Spectral flux onset detection with an adaptive threshold and peak picking. The
    /// candidate is the previous hop, confirmed once the flux has started to fall.
    private func detectBeat() -> Bool {
        var flux: Float = 0
        if hasPreviousSpectrum {
            for (offset, index) in fluxBins.enumerated() {
                flux +=
                    max(0, logSpectrum[index] - previousLogSpectrum[index]) * fluxWeights[offset]
            }
            flux /= Float(fluxBins.count)
        }
        for index in fluxBins { previousLogSpectrum[index] = logSpectrum[index] }
        hasPreviousSpectrum = true
        return recordFlux(flux)
    }

    private func recordFlux(_ flux: Float) -> Bool {
        fluxPeak = max(flux, fluxPeak * 0.995)
        let sorted = fluxHistory.sorted()
        let median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
        let deviations = sorted.map { abs($0 - median) }.sorted()
        let spread = deviations.isEmpty ? 0 : deviations[deviations.count / 2]
        // Onsets fill only a few percent of hops, so the 85th percentile describes the
        // background, including the periodic shimmer of steady low tones.
        let upper = sorted.isEmpty ? 0 : sorted[sorted.count * 85 / 100]
        let threshold = max(median + 3 * spread, upper * 1.5, fluxPeak * 0.2, 1e-4)
        fluxHistory.append(flux)
        if fluxHistory.count > fluxHistoryLength { fluxHistory.removeFirst() }

        let candidate = recentFlux.previous
        let isPeak =
            candidate > previousThreshold && candidate >= recentFlux.older
            && candidate > flux
        recentFlux = (recentFlux.previous, flux)
        previousThreshold = threshold
        let candidateSample = processedSamples - Self.hop
        // The threshold needs some history first; until then steady tones look like onsets.
        guard isPeak, fluxHistory.count >= fluxHistoryLength / 2,
            candidateSample - lastBeatSample >= Int(sampleRate * Self.minimumBeatGap)
        else { return false }
        lastBeatSample = candidateSample
        return true
    }

    private static func decibels(power: Float) -> Float {
        guard power.isFinite, power > 0 else { return -120 }
        return max(-120, 10 * log10(power))
    }

    private static func unit(_ value: Float, below peak: Float) -> Float {
        max(0, min(1, 1 - (peak - value) / rangeDB))
    }
}
