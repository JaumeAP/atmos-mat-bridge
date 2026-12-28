// The driver's shared mix, read and folded to 5.1.
import CTrueHD
import CoreAudio
import Foundation

/// Channels of a fold output (FL FR FC LFE SL SR), per frame: what the encoder and the stereo downmix read.
let foldChannels = Int(THB_FOLD_CHANNELS)

/// Owns an open shared mix and the buffers to read it through: `next` is safe on a real-time thread.
final class FoldedMix {
    let maxFrames: Int
    private let shm: OpaquePointer
    private let map: UnsafeMutablePointer<Int32>     // source channel for each channel of the format
    private let format: UnsafePointer<thb_format>
    private let channels: Int                        // channels per source frame
    private let floats: UnsafeMutablePointer<Float32>
    private let out: UnsafeMutablePointer<Float32>   // FL FR FC LFE SL SR

    /// Opens the driver's shared mix on the virtual device `dev` for `format`. With `retry`, a missing ring, or one with
    /// too few channels, is retried with IO started briefly: the driver creates or replaces the ring when the device's IO
    /// first starts (after a reboot or coreaudiod restart, nothing may have played yet). Without it the ring is opened once.
    /// - Parameter sources: source channel index (0-based) for each channel of the format.
    static func open(dev: AudioObjectID, format: UnsafePointer<thb_format>, sources: [Int], maxFrames: Int, retry: Bool = true) throws -> FoldedMix {
        let n = Int(format.pointee.channels), needed = (sources.max() ?? 0) + 1
        guard sources.count == n else { throw ConfigError("\(formatName(format)) needs \(n) channels, not \(sources.count)") }
        var err = [CChar](repeating: 0, count: 256)
        var h = thb_shm_open(&err, 256)
        if retry, needsRetry(h, needed: needed) {
            let fresh: OpaquePointer?
            do {
                fresh = try VirtualDeviceIO.runBriefly(dev) {
                    guard let new = thb_shm_open(&err, 256) else { return nil }
                    if Int(thb_shm_channels(new)) >= needed { return new }
                    thb_shm_close(new)
                    return nil
                }
            } catch {
                if let stale = h { thb_shm_close(stale) }
                throw ConfigError("virtual device: \(error)")
            }
            if let fresh {
                if let stale = h { thb_shm_close(stale) }
                h = fresh
            }
        }
        guard let h else { throw ConfigError("virtual device: \(String(cString: err))") }
        return try FoldedMix(h, format, sources: sources, needed: needed, maxFrames: maxFrames)
    }

    /// True if the ring is missing (ENOENT, read from errno just now) or has fewer channels than `needed`.
    private static func needsRetry(_ h: OpaquePointer?, needed: Int) -> Bool {
        guard let h else { return errno == ENOENT }
        return Int(thb_shm_channels(h)) < needed
    }

    /// Takes over `shm`: closed with this object, or at once if the ring does not hold the channels the format reads.
    private init(_ shm: OpaquePointer, _ format: UnsafePointer<thb_format>, sources: [Int], needed: Int, maxFrames: Int) throws {
        let channels = Int(thb_shm_channels(shm))
        guard needed <= channels else {
            thb_shm_close(shm)
            throw ConfigError("the shared mix has \(channels) channels; need channel \(needed). Start the virtual device's IO (play to it), or rebuild the driver if it still says so: scripts/build-driver.sh, scripts/install-driver.sh")
        }
        self.shm = shm; self.maxFrames = maxFrames; self.format = format; self.channels = channels
        let n = Int(format.pointee.channels)
        map = .allocate(capacity: n)
        for (i, s) in sources.enumerated() { map[i] = Int32(s) }
        floats = .allocate(capacity: maxFrames * channels)
        out = .allocate(capacity: maxFrames * foldChannels)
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
}
