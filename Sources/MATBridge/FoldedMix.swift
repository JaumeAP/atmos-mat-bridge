// The driver's shared mix, read and folded to 5.1.
import CTrueHD
import CoreAudio
import Foundation

/// Channels of a fold output (FL FR FC LFE SL SR), per frame: what the encoder and the stereo downmix read.
let foldChannels = Int(THB_FOLD_CHANNELS)

/// Why the driver's shared ring did not open; `missing` if there is none (ENOENT).
struct SharedRingError: Error, CustomStringConvertible {
    let description: String
    let missing: Bool
}

/// An open mapping of the driver's shared ring, closed with this object.
final class SharedRing {
    let handle: OpaquePointer

    init() throws {
        var err = [CChar](repeating: 0, count: 256)
        guard let handle = thb_shm_open(&err, 256) else {
            let missing = errno == ENOENT
            throw SharedRingError(description: String(cString: err), missing: missing)
        }
        self.handle = handle
    }
    deinit { thb_shm_close(handle) }

    var channels: Int { Int(thb_shm_channels(handle)) }
}

/// Owns an open shared mix and the buffers to read it through: `next` is safe on a real-time thread.
final class FoldedMix {
    let maxFrames: Int
    private let shared: SharedRing
    private let map: UnsafeMutablePointer<Int32>     // source channel for each channel of the format
    private let format: UnsafePointer<thb_format>
    private let channels: Int                        // channels per source frame
    private let floats: UnsafeMutablePointer<Float32>
    private let out: UnsafeMutablePointer<Float32>   // FL FR FC LFE SL SR

    /// Opens the driver's shared mix once, for `format`. Never blocks: safe on the main queue.
    /// - Parameter sources: source channel index (0-based) for each channel of the format.
    static func open(format: UnsafePointer<thb_format>, sources: [Int], maxFrames: Int) throws -> FoldedMix {
        let needed = try neededChannels(format, sources)
        return try FoldedMix(attach(), format, sources: sources, needed: needed, maxFrames: maxFrames)
    }

    /// Like `open`, but a missing ring, or one with too few channels, is retried with the IO of the virtual device `dev`
    /// started briefly: the driver creates or replaces the ring when the device's IO first starts (after a reboot or
    /// coreaudiod restart, nothing may have played yet). Blocks up to 1 s.
    static func openStartingIO(dev: AudioObjectID, format: UnsafePointer<thb_format>, sources: [Int], maxFrames: Int) throws -> FoldedMix {
        let needed = try neededChannels(format, sources)
        var ring: SharedRing?
        do {
            ring = try SharedRing()
        } catch let error as SharedRingError where !error.missing {
            throw ConfigError("virtual device: \(error)")
        } catch {}
        if (ring?.channels ?? 0) < needed {
            ring = nil
            do {
                try DeviceIO.runBriefly(dev) {
                    guard let new = try? SharedRing(), new.channels >= needed else { return false }
                    ring = new
                    return true
                }
            } catch {
                throw ConfigError("virtual device: \(error)")
            }
        }
        return try FoldedMix(ring ?? attach(), format, sources: sources, needed: needed, maxFrames: maxFrames)
    }

    private static func attach() throws -> SharedRing {
        do { return try SharedRing() } catch { throw ConfigError("virtual device: \(error)") }
    }

    /// The source channels a ring must have, after checking there is one source per channel of the format.
    private static func neededChannels(_ format: UnsafePointer<thb_format>, _ sources: [Int]) throws -> Int {
        let n = Int(format.pointee.channels)
        guard sources.count == n else { throw ConfigError("\(formatName(format)) needs \(n) channels, not \(sources.count)") }
        return (sources.max() ?? 0) + 1
    }

    private init(_ shared: SharedRing, _ format: UnsafePointer<thb_format>, sources: [Int], needed: Int, maxFrames: Int) throws {
        let channels = shared.channels
        guard needed <= channels else {
            throw ConfigError("the shared mix has \(channels) channels; need channel \(needed). Start the virtual device's IO (play to it), or rebuild the driver if it still says so: scripts/build-driver.sh, scripts/install-driver.sh")
        }
        self.shared = shared; self.maxFrames = maxFrames; self.format = format; self.channels = channels
        let n = Int(format.pointee.channels)
        map = .allocate(capacity: n)
        for (i, s) in sources.enumerated() { map[i] = Int32(s) }
        floats = .allocate(capacity: maxFrames * channels)
        out = .allocate(capacity: maxFrames * foldChannels)
    }
    deinit { map.deallocate(); floats.deallocate(); out.deallocate() }

    var writes: UInt64 { thb_shm_writes(shared.handle) }

    /// The next new frames (FL FR FC LFE SL SR), valid until the next call; nil when there are none.
    func next(_ lost: inout Int64) -> (frames: UnsafePointer<Float32>, count: Int)? {
        let n = Int(thb_shm_read(shared.handle, floats, Int32(maxFrames), &lost))
        guard n > 0 else { return nil }
        thb_format_fold(format, map, floats, Int32(channels), out, Int32(n))
        return (UnsafePointer(out), n)
    }
}
