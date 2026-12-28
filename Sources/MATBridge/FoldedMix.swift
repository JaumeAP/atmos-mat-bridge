// The driver's shared mix, read and folded to 5.1.
import CTrueHD

/// Owns an open shared mix and the buffers to read it through: `next` is safe on a real-time thread.
final class FoldedMix {
    let maxFrames: Int
    private let shm: OpaquePointer
    private let fold: Fold
    private let floats: UnsafeMutablePointer<Float32>

    /// Takes over `shm`: closed with this object, or at once if the format does not fit it.
    init(_ shm: OpaquePointer, _ format: UnsafePointer<thb_format>, sources: [Int], maxFrames: Int) throws {
        let channels = Int(thb_shm_channels(shm))
        do { fold = try Fold(format, sources: sources, channels: channels, maxFrames: maxFrames) } catch { thb_shm_close(shm); throw error }
        self.shm = shm; self.maxFrames = maxFrames
        floats = .allocate(capacity: maxFrames * channels)
    }
    deinit { floats.deallocate(); thb_shm_close(shm) }

    var writes: UInt64 { thb_shm_writes(shm) }

    /// The next new frames (FL FR FC LFE SL SR), valid until the next call; nil when there are none.
    func next(_ lost: inout Int64) -> (frames: UnsafePointer<Float32>, count: Int)? {
        let n = Int(thb_shm_read(shm, floats, Int32(maxFrames), &lost))
        return n == 0 ? nil : (fold.apply(floats, n), n)
    }
}

/// Folds frames of the driver's shared mix (one of the render formats, see formats.h) down to 5.1.
/// The buffers are made up front: `apply` is safe on a real-time thread.
final class Fold {
    let maxFrames: Int
    private let format: UnsafePointer<thb_format>
    private let channels: Int                        // channels per source frame
    private let map: UnsafeMutablePointer<Int32>     // source channel for each channel of the format
    private let out: UnsafeMutablePointer<Float32>   // FL FR FC LFE SL SR

    /// - Parameter sources: source channel index (0-based) for each channel of the format.
    init(_ format: UnsafePointer<thb_format>, sources: [Int], channels: Int, maxFrames: Int) throws {
        let n = Int(format.pointee.channels), last = sources.max() ?? 0
        guard sources.count == n else { throw ConfigError("\(formatName(format)) needs \(n) channels, not \(sources.count)") }
        guard last < channels else { throw ConfigError("the shared mix has \(channels) channels; need channel \(last + 1). Rebuild the driver: scripts/build-driver.sh, scripts/install-driver.sh") }
        self.format = format; self.channels = channels; self.maxFrames = maxFrames
        map = .allocate(capacity: n)
        for (i, s) in sources.enumerated() { map[i] = Int32(s) }
        out = .allocate(capacity: maxFrames * encChannels)
    }
    deinit { map.deallocate(); out.deallocate() }

    /// Up to `maxFrames` frames; the result is valid until the next call.
    func apply(_ src: UnsafePointer<Float32>, _ frames: Int) -> UnsafePointer<Float32> {
        thb_format_fold(format, map, src, Int32(channels), out, Int32(frames))
        return UnsafePointer(out)
    }
}
