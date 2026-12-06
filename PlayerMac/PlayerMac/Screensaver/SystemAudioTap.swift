import AudioToolbox
import CoreAudio
import Darwin
import Foundation
import os

/// Listens to the sound Kinrox itself plays: its own process (local audio through mpv) and
/// its direct children (the Soloist Spotify engine). A private Core Audio process tap feeds
/// an analyzer; nothing is recorded, stored or sent anywhere, and other apps are not heard.
///
/// macOS asks once for "System Audio Recording" permission. If it is denied the tap
/// delivers silence and the screensaver keeps its idle motion.
@available(macOS 14.2, *)
final class SystemAudioTap: @unchecked Sendable {
    private let control = DispatchQueue(label: "app.kinrox.screensaver.tap", qos: .userInitiated)
    private let io = DispatchQueue(label: "app.kinrox.screensaver.io", qos: .userInteractive)
    private let output: AudioLevelsBox
    private let mutesOutput: Bool
    private let ownedProcesses: () -> [AudioObjectID]
    private let defaultOutput: () -> (id: AudioObjectID, uid: String)?
    private let logger = Logger(subsystem: "app.kinrox.player", category: "ScreensaverAudio")

    // Confined to `control`.
    private var running = false
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var tapped: [AudioObjectID] = []
    private var outputUID: String?
    private var listener: AudioObjectPropertyListenerBlock?

    /// `mutesOutput` silences the tapped processes on the speakers while still analyzing
    /// them; only verification tools use it, so tests never make sound.
    init(
        output: AudioLevelsBox, mutesOutput: Bool = false,
        ownedProcesses: @escaping () -> [AudioObjectID] = SystemAudioTap.ownedProcessObjects,
        defaultOutput: @escaping () -> (id: AudioObjectID, uid: String)? = SystemAudioTap
            .defaultOutputDevice
    ) {
        self.output = output
        self.mutesOutput = mutesOutput
        self.ownedProcesses = ownedProcesses
        self.defaultOutput = defaultOutput
    }

    func start() {
        control.async {
            guard !self.running else { return }
            self.running = true
            self.installListeners()
            self.rebuild()
        }
    }

    /// True while a tap delivers audio; for diagnostics and verification.
    var isCapturing: Bool { control.sync { procID != nil } }

    func stop() {
        control.async {
            guard self.running else { return }
            self.running = false
            self.removeListeners()
            self.teardown()
            self.output.reset()
        }
    }

    // MARK: - Tap lifecycle

    private func rebuild() {
        guard running else { return }
        let processes = ownedProcesses()
        let outputDevice = defaultOutput()
        guard
            processes != tapped || outputDevice?.uid != outputUID
                || aggregateID == kAudioObjectUnknown
        else { return }
        teardown()
        tapped = processes
        outputUID = outputDevice?.uid
        guard !processes.isEmpty, let outputDevice else { return }

        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.uuid = UUID()
        description.name = "Kinrox Screensaver"
        description.isPrivate = true
        description.muteBehavior = mutesOutput ? .muted : .unmuted
        var tap = AudioObjectID(kAudioObjectUnknown)
        var status = AudioHardwareCreateProcessTap(description, &tap)
        guard status == noErr else {
            logger.error("Process tap failed: \(status, privacy: .public)")
            return
        }
        tapID = tap
        guard let created = createAggregate(tapUUID: description.uuid, outputDevice: outputDevice)
        else {
            teardown()
            return
        }
        aggregateID = created.aggregate
        let totalInputBuffers = Self.bufferCount(
            of: created.aggregate, scope: kAudioObjectPropertyScopeInput)
        let tapBuffers = created.subDeviceInputBuffers..<totalInputBuffers
        guard !tapBuffers.isEmpty, let format = Self.tapFormat(tap),
            let consumer = TapConsumer(
                format: format, output: output, includedBuffers: tapBuffers)
        else {
            logger.error("Unsupported tap format or stream layout")
            teardown()
            return
        }
        var proc: AudioDeviceIOProcID?
        status = AudioDeviceCreateIOProcIDWithBlock(&proc, created.aggregate, io) {
            _, input, _, _, _ in
            consumer.consume(input)
        }
        guard status == noErr, let proc else {
            logger.error("IO proc failed: \(status, privacy: .public)")
            teardown()
            return
        }
        procID = proc
        if !configureStreamUsage(
            aggregate: created.aggregate, proc: proc,
            subDeviceInputStreams: created.subDeviceInputStreams)
        {
            teardown()
            return
        }
        status = AudioDeviceStart(created.aggregate, proc)
        if status != noErr {
            logger.error("Tap start failed: \(status, privacy: .public)")
            teardown()
        }
    }

    private func createAggregate(
        tapUUID: UUID, outputDevice: (id: AudioObjectID, uid: String)
    ) -> (aggregate: AudioObjectID, subDeviceInputStreams: Int, subDeviceInputBuffers: Int)? {
        var aggregate = AudioObjectID(kAudioObjectUnknown)
        let tapOnly = Self.tapOnlyAggregateSettings(tapUUID: tapUUID)
        var status = AudioHardwareCreateAggregateDevice(tapOnly as CFDictionary, &aggregate)
        if status == noErr {
            return (aggregate, 0, 0)
        }
        // Fallback when Core Audio requires a sub-device clock; hardware input streams are
        // explicitly disabled on the IO proc and excluded from `TapConsumer`.
        let clocked = Self.clockedAggregateSettings(tapUUID: tapUUID, outputUID: outputDevice.uid)
        status = AudioHardwareCreateAggregateDevice(clocked as CFDictionary, &aggregate)
        guard status == noErr else {
            logger.error("Aggregate device failed: \(status, privacy: .public)")
            return nil
        }
        let subStreams = Self.streamCount(
            of: outputDevice.id, scope: kAudioObjectPropertyScopeInput)
        let subBuffers = Self.bufferCount(
            of: outputDevice.id, scope: kAudioObjectPropertyScopeInput)
        return (aggregate, subStreams, subBuffers)
    }

    private func configureStreamUsage(
        aggregate: AudioObjectID, proc: AudioDeviceIOProcID, subDeviceInputStreams: Int
    ) -> Bool {
        let totalInputStreams = Self.streamCount(
            of: aggregate, scope: kAudioObjectPropertyScopeInput)
        let tapStreams = subDeviceInputStreams..<totalInputStreams
        guard !tapStreams.isEmpty else {
            logger.error("Aggregate device has no tap input streams")
            return false
        }
        if subDeviceInputStreams > 0 {
            let mask = Self.streamUsageMask(
                totalStreams: totalInputStreams, includedStreams: tapStreams)
            let status = Self.setStreamUsage(
                device: aggregate, proc: proc, scope: kAudioObjectPropertyScopeInput, mask: mask)
            guard status == noErr else {
                logger.error("Failed to disable non-tap input streams: \(status, privacy: .public)")
                return false
            }
        }
        let totalOutputStreams = Self.streamCount(
            of: aggregate, scope: kAudioObjectPropertyScopeOutput)
        if totalOutputStreams > 0 {
            let outputMask = [UInt32](repeating: 0, count: totalOutputStreams)
            _ = Self.setStreamUsage(
                device: aggregate, proc: proc, scope: kAudioObjectPropertyScopeOutput,
                mask: outputMask)
        }
        return true
    }

    static func tapOnlyAggregateSettings(
        tapUUID: UUID, uid: String = "app.kinrox.screensaver." + UUID().uuidString
    ) -> [String: Any] {
        [
            kAudioAggregateDeviceNameKey: "Kinrox Screensaver",
            kAudioAggregateDeviceUIDKey: uid,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: tapUUID.uuidString,
                ]
            ],
        ]
    }

    static func clockedAggregateSettings(
        tapUUID: UUID, outputUID: String,
        uid: String = "app.kinrox.screensaver." + UUID().uuidString
    ) -> [String: Any] {
        var settings = tapOnlyAggregateSettings(tapUUID: tapUUID, uid: uid)
        settings[kAudioAggregateDeviceMainSubDeviceKey] = outputUID
        settings[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: outputUID]]
        return settings
    }

    static func streamUsageMask(totalStreams: Int, includedStreams: Range<Int>) -> [UInt32] {
        guard totalStreams > 0 else { return [] }
        return (0..<totalStreams).map { includedStreams.contains($0) ? 1 : 0 }
    }

    private func teardown() {
        if aggregateID != kAudioObjectUnknown, let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        procID = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
        tapped = []
        outputUID = nil
        output.reset()
    }

    // MARK: - Change listeners

    private static let watchedSelectors = [
        kAudioHardwarePropertyProcessObjectList, kAudioHardwarePropertyDefaultOutputDevice,
    ]

    private func installListeners() {
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.rebuild() }
        listener = block
        for selector in Self.watchedSelectors {
            var address = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, control, block)
        }
    }

    private func removeListeners() {
        guard let listener else { return }
        for selector in Self.watchedSelectors {
            var address = Self.address(selector)
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, control, listener)
        }
        self.listener = nil
    }

    // MARK: - Core Audio queries

    private static func address(_ selector: AudioObjectPropertySelector)
        -> AudioObjectPropertyAddress
    {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
    }

    /// Kinrox and its direct children that currently have audio clients, in stable order.
    static func ownedProcessObjects() -> [AudioObjectID] {
        var address = address(kAudioHardwarePropertyProcessObjectList)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0
        else { return [] }
        var objects = [AudioObjectID](
            repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else {
            return []
        }
        return objects.filter { object in
            var pidAddress = Self.address(kAudioProcessPropertyPID)
            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            guard AudioObjectGetPropertyData(object, &pidAddress, 0, nil, &pidSize, &pid) == noErr
            else { return false }
            return isOwned(pid)
        }.sorted()
    }

    static func isOwned(_ pid: pid_t) -> Bool {
        let own = getpid()
        if pid == own { return true }
        var info = proc_bsdinfo()
        let expected = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, expected) == expected else {
            return false
        }
        return info.pbi_ppid == UInt32(own) && info.pbi_uid == getuid()
    }

    private static func defaultOutputDevice() -> (id: AudioObjectID, uid: String)? {
        var address = address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
            device != kAudioObjectUnknown
        else { return nil }
        var uidAddress = Self.address(kAudioDevicePropertyDeviceUID)
        var uid: Unmanaged<CFString>?
        var uidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &uidAddress, 0, nil, &uidSize, &uid) == noErr,
            let uid
        else { return nil }
        return (device, uid.takeRetainedValue() as String)
    }

    private static func streamCount(
        of device: AudioObjectID, scope: AudioObjectPropertyScope
    ) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams, mScope: scope,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr else {
            return 0
        }
        return Int(size) / MemoryLayout<AudioObjectID>.size
    }

    private static func bufferCount(
        of device: AudioObjectID, scope: AudioObjectPropertyScope
    ) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration, mScope: scope,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr,
            size >= MemoryLayout<AudioBufferList>.size
        else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, raw) == noErr else {
            return 0
        }
        return Int(raw.assumingMemoryBound(to: AudioBufferList.self).pointee.mNumberBuffers)
    }

    private static func setStreamUsage(
        device: AudioObjectID, proc: AudioDeviceIOProcID, scope: AudioObjectPropertyScope,
        mask: [UInt32]
    ) -> OSStatus {
        guard !mask.isEmpty,
            let headerSize = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn)
        else { return noErr }
        let size = headerSize + mask.count * MemoryLayout<UInt32>.stride
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: size, alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment)
        defer { raw.deallocate() }
        raw.initializeMemory(as: UInt8.self, repeating: 0, count: size)
        let usage = raw.bindMemory(to: AudioHardwareIOProcStreamUsage.self, capacity: 1)
        usage.pointee.mIOProc = unsafeBitCast(proc, to: UnsafeMutableRawPointer.self)
        usage.pointee.mNumberStreams = UInt32(mask.count)
        let flags = raw.advanced(by: headerSize).bindMemory(to: UInt32.self, capacity: mask.count)
        for (index, value) in mask.enumerated() { flags[index] = value }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyIOProcStreamUsage, mScope: scope,
            mElement: kAudioObjectPropertyElementMain)
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(size), raw)
    }

    private static func tapFormat(_ tap: AudioObjectID) -> AudioStreamBasicDescription? {
        var address = address(kAudioTapPropertyFormat)
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format) == noErr else {
            return nil
        }
        return format
    }
}

/// Mixes only the tap's IO buffers to mono and feeds the analyzer. Used only on the IO queue.
final class TapConsumer: @unchecked Sendable {
    private let analyzer: AudioSpectrumAnalyzer
    private let output: AudioLevelsBox
    private let includedBuffers: Range<Int>
    private var mono: [Float] = []

    init?(
        format: AudioStreamBasicDescription, output: AudioLevelsBox,
        includedBuffers: Range<Int> = 0..<Int.max
    ) {
        guard !includedBuffers.isEmpty, format.mFormatID == kAudioFormatLinearPCM,
            format.mBitsPerChannel == 32,
            format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
            let analyzer = AudioSpectrumAnalyzer(sampleRate: format.mSampleRate)
        else { return nil }
        self.analyzer = analyzer
        self.output = output
        self.includedBuffers = includedBuffers
    }

    func consume(_ input: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let selected = includedBuffers.clamped(to: 0..<buffers.count)
        guard !selected.isEmpty else { return }
        var channelCount = 0
        var frames = 0
        for index in selected {
            let buffer = buffers[index]
            let channels = Int(buffer.mNumberChannels)
            guard buffer.mData != nil, channels > 0 else { continue }
            let available = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / channels
            guard available > 0 else { continue }
            channelCount += channels
            if frames == 0 { frames = available } else { frames = min(frames, available) }
        }
        guard channelCount > 0, frames > 0 else { return }
        if mono.count != frames { mono = [Float](repeating: 0, count: frames) }
        var heard = false
        mono.withUnsafeMutableBufferPointer { mix in
            for index in 0..<frames { mix[index] = 0 }
            let scale = 1 / Float(channelCount)
            for index in selected {
                let buffer = buffers[index]
                let channels = Int(buffer.mNumberChannels)
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self), channels > 0
                else { continue }
                let available = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / channels
                for frame in 0..<min(frames, available) {
                    for channel in 0..<channels {
                        let sample = data[frame * channels + channel]
                        if sample != 0 { heard = true }
                        mix[frame] += sample * scale
                    }
                }
            }
        }
        if heard { output.markHeard() }
        let changed = mono.withUnsafeBufferPointer { analyzer.process($0) }
        if changed { output.publish(analyzer.levels) }
    }
}
