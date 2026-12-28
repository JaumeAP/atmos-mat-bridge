// The driver's shared mix, read and folded to 5.1.
import CTrueHD
import CoreAudio

/// The shared mix read through a `SharedMix`, folded to 5.1. `next` is safe on a real-time thread.
final class FoldedMix {
    let maxFrames: Int
    private let ring: SharedMix
    private let needed: Int                            // channels the format reads: the highest source channel + 1
    private let format: UnsafePointer<thb_format>
    private let map: UnsafeMutablePointer<Int32>       // source channel for each channel of the format
    private let floats: UnsafeMutablePointer<Float32>  // one read of the ring: up to SharedMix.maxChannels per frame
    private let out: UnsafeMutablePointer<Float32>     // FL FR FC LFE SL SR

    /// Opens the ring for `dev` (see SharedMix.open).
    /// - Parameter sources: source channel index (0-based) for each channel of the format.
    static func open(dev: AudioObjectID, format: UnsafePointer<thb_format>, sources: [Int], maxFrames: Int) throws -> FoldedMix {
        let needed = (sources.max() ?? 0) + 1
        return try FoldedMix(SharedMix.open(dev: dev, needed: needed), format, sources: sources, needed: needed, maxFrames: maxFrames)
    }

    /// Takes over `ring`: released with this object, or at once if the format does not fit it.
    private init(_ ring: SharedMix, _ format: UnsafePointer<thb_format>, sources: [Int], needed: Int, maxFrames: Int) throws {
        let n = Int(format.pointee.channels)
        guard sources.count == n else { throw ConfigError("\(formatName(format)) needs \(n) channels, not \(sources.count)") }
        guard needed <= ring.channels else {
            throw ConfigError("the shared mix has \(ring.channels) channels; need channel \(needed). Start the virtual device's IO (play to it), or rebuild the driver if it still says so: scripts/build-driver.sh, scripts/install-driver.sh")
        }
        self.ring = ring; self.needed = needed; self.format = format; self.maxFrames = maxFrames
        map = .allocate(capacity: n)
        for (i, s) in sources.enumerated() { map[i] = Int32(s) }
        floats = .allocate(capacity: maxFrames * SharedMix.maxChannels)
        out = .allocate(capacity: maxFrames * Int(THB_FOLD_CHANNELS))
    }
    deinit { map.deallocate(); floats.deallocate(); out.deallocate() }

    /// False if the driver wrote nothing since the previous call (see SharedMix.writesAdvanced).
    func writesAdvanced() -> Bool { ring.writesAdvanced() }

    /// Remaps the ring if the driver replaced it (see SharedMix.remap). Call it on the main queue, with the reader stopped
    /// in `beforeSwap`.
    @discardableResult
    func remap(beforeSwap: () -> Void) -> Bool { ring.remap(needed: needed, beforeSwap: beforeSwap) }

    /// The next new frames (FL FR FC LFE SL SR), valid until the next call; nil when there are none.
    func next(_ lost: inout Int64) -> (frames: UnsafePointer<Float32>, count: Int)? {
        let n = ring.read(floats, maxFrames, &lost)
        guard n > 0 else { return nil }
        thb_format_fold(format, map, floats, Int32(ring.channels), out, Int32(n))
        return (UnsafePointer(out), n)
    }
}
