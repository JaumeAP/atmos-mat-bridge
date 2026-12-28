// The driver's shared mix, read and folded to 5.1.
import CTrueHD
import CoreAudio
import Foundation

/// Channels of a fold output (FL FR FC LFE SL SR), per frame: what the encoder and the stereo downmix read.
let foldChannels = Int(THB_FOLD_CHANNELS)

/// One open of the driver's ring: `missing` means there is none (ENOENT), `error` says why `ring` is nil. The caller
/// closes `ring`.
typealias Ring = (ring: OpaquePointer?, error: String, missing: Bool)

func openRing() -> Ring {
    var err = [CChar](repeating: 0, count: 256)
    let ring = thb_shm_open(&err, 256)
    let missing = ring == nil && errno == ENOENT
    return (ring, String(cString: err), missing)
}

/// Owns an open shared mix and the buffers to read it through: `next` is safe on a real-time thread.
final class FoldedMix {
    let maxFrames: Int
    private let shm: OpaquePointer
    private let map: UnsafeMutablePointer<Int32>     // source channel for each channel of the format
    private let format: UnsafePointer<thb_format>
    private let channels: Int                        // channels per source frame
    private let floats: UnsafeMutablePointer<Float32>
    private let out: UnsafeMutablePointer<Float32>   // FL FR FC LFE SL SR

    /// Opens the driver's shared mix once, for `format`. Never blocks: safe on the main queue.
    /// - Parameter sources: source channel index (0-based) for each channel of the format.
    static func open(format: UnsafePointer<thb_format>, sources: [Int], maxFrames: Int) throws -> FoldedMix {
        let needed = try neededChannels(format, sources)
        return try FoldedMix(openRing(), format, sources: sources, needed: needed, maxFrames: maxFrames)
    }

    /// Like `open`, but a missing ring, or one with too few channels, is retried with the IO of the virtual device `dev`
    /// started briefly: the driver creates or replaces the ring when the device's IO first starts (after a reboot or
    /// coreaudiod restart, nothing may have played yet). Blocks up to 1 s.
    static func openStartingIO(dev: AudioObjectID, format: UnsafePointer<thb_format>, sources: [Int], maxFrames: Int) throws -> FoldedMix {
        let needed = try neededChannels(format, sources)
        var opened = openRing()
        if opened.missing || opened.ring.map({ Int(thb_shm_channels($0)) < needed }) == true {
            if let stale = opened.ring { thb_shm_close(stale) }
            do {
                try DeviceIO.runBriefly(dev) {
                    guard let ring = openRing().ring else { return false }
                    defer { thb_shm_close(ring) }
                    return Int(thb_shm_channels(ring)) >= needed
                }
            } catch {
                throw ConfigError("virtual device: \(error)")
            }
            opened = openRing()
        }
        return try FoldedMix(opened, format, sources: sources, needed: needed, maxFrames: maxFrames)
    }

    /// The source channels a ring must have, after checking there is one source per channel of the format.
    private static func neededChannels(_ format: UnsafePointer<thb_format>, _ sources: [Int]) throws -> Int {
        let n = Int(format.pointee.channels)
        guard sources.count == n else { throw ConfigError("\(formatName(format)) needs \(n) channels, not \(sources.count)") }
        return (sources.max() ?? 0) + 1
    }

    /// Takes over the ring: closed with this object, or at once if it does not hold the channels the format reads.
    private init(_ opened: Ring, _ format: UnsafePointer<thb_format>, sources: [Int], needed: Int, maxFrames: Int) throws {
        guard let shm = opened.ring else { throw ConfigError("virtual device: \(opened.error)") }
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
