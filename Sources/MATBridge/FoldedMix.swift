// The driver's shared mix, read and folded to 5.1.
import CTrueHD
import CoreAudio
import Foundation

/// Owns an open shared mix and the buffers to read it through: `next` is safe on a real-time thread.
final class FoldedMix {
    let maxFrames: Int
    private let shm: OpaquePointer
    private let map: UnsafeMutablePointer<Int32>     // source channel for each channel of the format
    private let format: UnsafePointer<thb_format>
    private let channels: Int                        // channels per source frame
    private let floats: UnsafeMutablePointer<Float32>
    private let out: UnsafeMutablePointer<Float32>   // FL FR FC LFE SL SR

    /// Opens the driver's shared mix on the virtual device `dev` for `format`. The driver creates the ring, or replaces
    /// one an older driver left with fewer channels, when the device's IO first starts (after a reboot or coreaudiod
    /// restart, nothing may have played yet). So a missing or short ring is retried with IO started briefly.
    /// - Parameter sources: source channel index (0-based) for each channel of the format.
    static func open(dev: AudioObjectID, format: UnsafePointer<thb_format>, sources: [Int], maxFrames: Int) throws -> FoldedMix {
        var err = [CChar](repeating: 0, count: 256)
        let needed = (sources.max() ?? 0) + 1
        var h = thb_shm_open(&err, 256)
        if h.map({ Int(thb_shm_channels($0)) < needed }) ?? (errno == ENOENT) {
            let fresh = startIOBriefly(dev) {
                guard let new = thb_shm_open(&err, 256) else { return nil }
                if Int(thb_shm_channels(new)) >= needed { return new }
                thb_shm_close(new)
                return nil
            }
            if let fresh {
                if let stale = h { thb_shm_close(stale) }
                h = fresh
            }
        }
        guard let h else { throw ConfigError("virtual device: \(String(cString: err))") }
        return try FoldedMix(h, format, sources: sources, maxFrames: maxFrames)
    }

    /// Takes over `shm`: closed with this object, or at once if the format does not fit it.
    private init(_ shm: OpaquePointer, _ format: UnsafePointer<thb_format>, sources: [Int], maxFrames: Int) throws {
        let channels = Int(thb_shm_channels(shm))
        let n = Int(format.pointee.channels), last = sources.max() ?? 0
        do {
            guard sources.count == n else { throw ConfigError("\(formatName(format)) needs \(n) channels, not \(sources.count)") }
            guard last < channels else { throw ConfigError("the shared mix has \(channels) channels; need channel \(last + 1). Start the virtual device's IO (play to it), or rebuild the driver if it still says so: scripts/build-driver.sh, scripts/install-driver.sh") }
        } catch {
            thb_shm_close(shm)
            throw error
        }
        self.shm = shm; self.maxFrames = maxFrames; self.format = format; self.channels = channels
        map = .allocate(capacity: n)
        for (i, s) in sources.enumerated() { map[i] = Int32(s) }
        floats = .allocate(capacity: maxFrames * channels)
        out = .allocate(capacity: maxFrames * Int(THB_FOLD_CHANNELS))
    }
    deinit { map.deallocate(); floats.deallocate(); out.deallocate(); thb_shm_close(shm) }

    var writes: UInt64 { thb_shm_writes(shm) }

    /// The next new frames (FL FR FC LFE SL SR), valid until the next call; nil when there are none.
    func next(_ lost: inout Int64) -> (frames: UnsafePointer<Float32>, count: Int)? {
        let n = Int(thb_shm_read(shm, floats, Int32(maxFrames), &lost))
        guard n > 0 else { return nil }
        thb_format_fold(format, map, floats, Int32(channels), out, Int32(n))
        return (UnsafePointer(out), n)
    }

    // MARK: the virtual device's IO, for the driver to create the ring

    /// Silence for an output buffer: adds nothing to the mix.
    static func silence(_ out: UnsafeMutablePointer<AudioBufferList>) {
        for buf in UnsafeMutableAudioBufferListPointer(out) { if let d = buf.mData { memset(d, 0, Int(buf.mDataByteSize)) } }
    }

    /// Runs a silent, input-off IOProc on `dev` for up to 1 s, calling `attempt` until it returns non-nil.
    private static func startIOBriefly(_ dev: AudioObjectID, _ attempt: () -> OpaquePointer?) -> OpaquePointer? {
        var proc: AudioDeviceIOProcID?
        guard AudioDeviceCreateIOProcIDWithBlock(&proc, dev, nil, { _, _, _, out, _ in silence(out) }) == noErr, let proc else { return nil }
        defer { AudioDeviceStop(dev, proc); AudioDeviceDestroyIOProcID(dev, proc) }
        guard disableInputStreams(dev, proc) == noErr, AudioDeviceStart(dev, proc) == noErr else { return nil }
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.05)
            if let h = attempt() { return h }
        }
        return nil
    }

    /// By default the HAL hands every IOProc the device's input streams too, and that alone counts as recording
    /// (kAudioProcessPropertyIsRunningInput = 1, the orange indicator). Switch them all off for `proc`. The device as
    /// built has none; this only matters if a driver built with an input side is installed.
    static func disableInputStreams(_ dev: AudioObjectID, _ proc: AudioDeviceIOProcID) -> OSStatus {
        var a = addr(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        var st = AudioObjectGetPropertyDataSize(dev, &a, 0, nil, &size)
        guard st == noErr else { return st }
        guard size >= UInt32(MemoryLayout<AudioHardwareIOProcStreamUsage>.size) else { return noErr }  // no input streams
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16); defer { raw.deallocate() }
        let usage = raw.assumingMemoryBound(to: AudioHardwareIOProcStreamUsage.self)
        usage.pointee.mIOProc = unsafeBitCast(proc, to: UnsafeMutableRawPointer.self)
        st = AudioObjectGetPropertyData(dev, &a, 0, nil, &size, raw)
        guard st == noErr else { return st }
        let n = Int(usage.pointee.mNumberStreams)
        withUnsafeMutablePointer(to: &usage.pointee.mStreamIsOn) {
            $0.withMemoryRebound(to: UInt32.self, capacity: n) { for i in 0..<n { $0[i] = 0 } }
        }
        return AudioObjectSetPropertyData(dev, &a, 0, nil, size, raw)
    }
}
