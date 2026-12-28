// The driver's shared mix, read and folded to 5.1.
import CTrueHD
import CoreAudio

/// The shared mix read through a `SharedMix`, folded to 5.1. `next` is safe on a real-time thread.
final class FoldedMix {
    let maxFrames: Int
    private let ring: SharedMix
    private let format: UnsafePointer<thb_format>
    private let map: UnsafeMutablePointer<Int32>       // source channel for each channel of the format
    private let floats: UnsafeMutablePointer<Float32>  // one read of the ring: up to SharedMix.maxChannels per frame
    private let out: UnsafeMutablePointer<Float32>     // FL FR FC LFE SL SR

    /// Opens the ring for `dev` (see SharedMix.open).
    /// - Parameter sources: source channel index (0-based) for each channel of the format.
    static func open(dev: AudioObjectID, format: UnsafePointer<thb_format>, sources: [Int], maxFrames: Int) throws -> FoldedMix {
        let needed = (sources.max() ?? 0) + 1
        let ring = try SharedMix.open(dev: dev, needed: needed)
        let n = Int(format.pointee.channels)
        guard sources.count == n else {
            throw ConfigError("\(formatName(format)) needs \(n) channels, not \(sources.count)")
        }
        return FoldedMix(ring, format, sources: sources, maxFrames: maxFrames)
    }

    private init(_ ring: SharedMix, _ format: UnsafePointer<thb_format>, sources: [Int], maxFrames: Int) {
        self.ring = ring; self.format = format; self.maxFrames = maxFrames
        let n = Int(format.pointee.channels)
        map = .allocate(capacity: n)
        for (i, s) in sources.enumerated() { map[i] = Int32(s) }
        floats = .allocate(capacity: maxFrames * SharedMix.maxChannels)
        out = .allocate(capacity: maxFrames * Int(THB_FOLD_CHANNELS))
    }
    deinit { map.deallocate(); floats.deallocate(); out.deallocate() }

    /// False if the driver wrote nothing since the previous call (see SharedMix.writesAdvanced).
    func writesAdvanced() -> Bool { ring.writesAdvanced() }

    /// Switches to a ring the driver replaced (see SharedMix.remap). Main queue only; the reader is stopped in `beforeSwap`.
    @discardableResult
    func remap(beforeSwap: () -> Void) -> Bool { ring.remap(beforeSwap: beforeSwap) }

    /// The next new frames (FL FR FC LFE SL SR), valid until the next call; nil when there are none.
    func next(_ lost: inout Int64) -> (frames: UnsafePointer<Float32>, count: Int)? {
        let n = ring.read(floats, maxFrames, &lost)
        guard n > 0 else { return nil }
        thb_format_fold(format, map, floats, Int32(ring.channels), out, Int32(n))
        return (UnsafePointer(out), n)
    }
}
