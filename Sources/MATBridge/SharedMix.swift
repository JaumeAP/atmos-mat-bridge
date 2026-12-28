// The driver's shared mix (matbridge_shm.h) with its one reader: opened, read, and remapped when the driver replaces it.
// Only the reader of the Router and of the sound detector remap. The capture does not: when the driver replaces the
// ring under the capture, the bridge's health check (Bridge.swift) stops the capture and starts it again.
import CTrueHD
import CoreAudio
import Foundation

/// One reader of the driver's shared mix. `read` is real-time safe. `remap` is not: call it on the main queue, and let a
/// reader that runs on an IO thread stop in `beforeSwap`.
final class SharedMix {
    static let maxChannels = Int(THB_SOURCE_CHANNELS)

    private var handle: OpaquePointer
    /// Channels of the ring now mapped.
    private(set) var channels: Int
    /// Channels a replacement must offer.
    private let needed: Int
    private var lastWrites: UInt64 = .max          // for writesAdvanced
    private var watchedWrites: UInt64              // writes of the mapping, as seen at the last remap check
    private var watchedSince = Date()              // when those writes were first seen

    /// Nil (and the mapping closed) if the ring has more channels than the driver can write.
    private init?(_ h: OpaquePointer, needed: Int) {
        guard Int(thb_shm_channels(h)) <= Self.maxChannels else { thb_shm_close(h); return nil }
        handle = h
        channels = Int(thb_shm_channels(h))
        self.needed = needed
        watchedWrites = thb_shm_writes(h)
        skipToNow()
    }
    deinit { thb_shm_close(handle) }

    /// The ring as it is now, from now on; nil if there is none (or it is not the driver's).
    static func attach() -> SharedMix? {
        var err = [CChar](repeating: 0, count: 256)
        guard let h = thb_shm_open(&err, 256) else { return nil }
        return SharedMix(h, needed: 1)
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
        guard let mix = SharedMix(h, needed: needed) else {
            throw ConfigError("virtual device: the shared mix has more than \(maxChannels) channels. Rebuild the driver: scripts/build-driver.sh, scripts/install-driver.sh")
        }
        guard mix.channels >= needed else {
            throw ConfigError("the shared mix has \(mix.channels) channels; need channel \(needed). Start the virtual device's IO (play to it), or rebuild the driver if it still says so: scripts/build-driver.sh, scripts/install-driver.sh")
        }
        return mix
    }

    /// True if the ring is missing (ENOENT, read from errno just now) or has fewer channels than `needed`.
    private static func needsRetry(_ h: OpaquePointer?, needed: Int) -> Bool {
        guard let h else { return errno == ENOENT }
        return Int(thb_shm_channels(h)) < needed
    }

    /// Checks for a replaced ring, at most once a second. The driver unlinks the old ring and creates a new one, so the
    /// old mapping stops getting writes. When it has stood still for a second and the name now maps a ring of at least
    /// `needed` channels that has written since, the reader switches to it. An idle device stands still too, but its
    /// ring is the same, so nothing changes. `beforeSwap` runs only when the switch happens.
    /// A ring the driver replaced while it had written nothing is not seen (the old mapping then writes nothing either).
    /// Main queue only.
    @discardableResult
    func remap(beforeSwap: () -> Void) -> Bool {
        let w = thb_shm_writes(handle)
        if w != watchedWrites { watchedWrites = w; watchedSince = Date(); return false }
        guard Date().timeIntervalSince(watchedSince) > 1 else { return false }
        watchedSince = Date()
        var err = [CChar](repeating: 0, count: 256)
        guard let h = thb_shm_open(&err, 256) else { return false }
        let n = Int(thb_shm_channels(h))
        guard n >= needed, n <= Self.maxChannels, thb_shm_writes(h) != w else { thb_shm_close(h); return false }
        beforeSwap()
        thb_shm_close(handle)
        handle = h
        channels = n
        watchedWrites = thb_shm_writes(h); watchedSince = Date()
        skipToNow()
        return true
    }

    /// False if the driver wrote nothing since the previous call: the capture's health check.
    func writesAdvanced() -> Bool {
        let w = thb_shm_writes(handle); defer { lastWrites = w }
        return w != lastWrites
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
        guard let proc = try? VirtualDeviceIO.startProc(dev, { _, _, _, out, _ in VirtualDeviceIO.silence(out) }) else { return nil }
        defer { VirtualDeviceIO.stopProc(dev, proc) }
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.05)
            if let h = attempt() { return h }
        }
        return nil
    }
}
