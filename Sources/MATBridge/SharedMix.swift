// The driver's shared mix (matbridge_shm.h) with its one reader: opened, read, and remapped when the driver replaces it.
import CTrueHD
import CoreAudio
import Foundation

/// One reader of the driver's shared mix. `read` is real-time safe. `remap` is not: call it on the main queue, and while
/// a reader that runs on an IO thread is stopped (its `beforeSwap` does that).
final class SharedMix {
    static let maxChannels = Int(THB_SOURCE_CHANNELS)

    private var handle: OpaquePointer
    /// Channels of the ring now mapped.
    private(set) var channels: Int

    /// Nil (and the mapping closed) if the ring has more channels than the driver can write.
    private init?(_ h: OpaquePointer) {
        guard Int(thb_shm_channels(h)) <= Self.maxChannels else { thb_shm_close(h); return nil }
        handle = h
        channels = Int(thb_shm_channels(h))
        skipToNow()
    }
    deinit { thb_shm_close(handle) }

    private var lastWrites: UInt64 = .max

    /// False if the driver wrote nothing since the previous call: the capture's health check.
    func writesAdvanced() -> Bool {
        let w = thb_shm_writes(handle); defer { lastWrites = w }
        return w != lastWrites
    }

    /// The ring as it is now, from now on; nil if there is none (or it is not the driver's).
    static func attach() -> SharedMix? {
        var err = [CChar](repeating: 0, count: 256)
        guard let h = thb_shm_open(&err, 256) else { return nil }
        return SharedMix(h)
    }

    /// Opens the ring for `dev`. A missing ring, or one with fewer than `needed` channels, is retried with IO started
    /// briefly: the driver creates or replaces the ring when the device's IO first starts (after a reboot or coreaudiod
    /// restart, nothing may have played yet).
    static func open(dev: AudioObjectID, needed: Int) throws -> SharedMix {
        var err = [CChar](repeating: 0, count: 256)
        var h = thb_shm_open(&err, 256)
        if needsRetry(h, needed: needed) {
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
        guard let mix = SharedMix(h) else {
            throw ConfigError("virtual device: the shared mix has more than \(maxChannels) channels. Rebuild the driver: scripts/build-driver.sh, scripts/install-driver.sh")
        }
        return mix
    }

    /// True if the ring is missing (ENOENT, read from errno just now) or has fewer channels than `needed`.
    private static func needsRetry(_ h: OpaquePointer?, needed: Int) -> Bool {
        guard let h else { return errno == ENOENT }
        return Int(thb_shm_channels(h)) < needed
    }

    /// Remaps the ring if the driver replaced it (a new inode under the same name) with one of `needed` to `maxChannels`
    /// channels. `beforeSwap` runs only when a swap is coming. Returns true if the ring was remapped.
    @discardableResult
    func remap(needed: Int, beforeSwap: () -> Void) -> Bool {
        let current = thb_shm_current_identity()
        guard current != 0, current != thb_shm_identity(handle) else { return false }
        var err = [CChar](repeating: 0, count: 256)
        guard let h = thb_shm_open(&err, 256) else { return false }
        let n = Int(thb_shm_channels(h))
        guard n >= needed, n <= Self.maxChannels else { thb_shm_close(h); return false }
        beforeSwap()
        thb_shm_close(handle)
        handle = h
        channels = n
        skipToNow()
        return true
    }

    /// Real-time safe: copies up to `max` new frames into `dst` (room for `max` frames of `maxChannels`); returns how many.
    func read(_ dst: UnsafeMutablePointer<Float32>, _ max: Int, _ lost: inout Int64) -> Int {
        Int(thb_shm_read(handle, dst, Int32(max), &lost))
    }

    /// The first read after opening only resynchronizes, so this makes the next frames the first ones read.
    private func skipToNow() {
        var dummy = [Float32](repeating: 0, count: Self.maxChannels)
        var lost: Int64 = 0
        _ = dummy.withUnsafeMutableBufferPointer { thb_shm_read(handle, $0.baseAddress, 1, &lost) }
    }

    /// Runs a silent, input-off IOProc on `dev` for up to 1 s, calling `attempt` until it returns non-nil.
    private static func startIOBriefly(_ dev: AudioObjectID, _ attempt: () -> OpaquePointer?) -> OpaquePointer? {
        guard let proc = VirtualDeviceIO.startProc(dev, { _, _, _, out, _ in VirtualDeviceIO.silence(out) }) else { return nil }
        defer { VirtualDeviceIO.stopProc(dev, proc) }
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.05)
            if let h = attempt() { return h }
        }
        return nil
    }
}
