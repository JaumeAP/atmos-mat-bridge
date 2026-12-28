# Deferred findings

One line per finding, its file first. The next change of that file fixes it.

- `Sources/MATBridge/Router.swift`: the shared mix is not re-opened when the driver replaces the ring without a reboot (a reinstall, or a ring with another channel count). The Router and the take-back sound watch keep the unlinked mapping, so the TV is not taken back by sound and the speakers stay silent until the next hand-off or a restart. Fix: a follow-up PR with a re-open on replacement, tested on a Mac with the driver reinstalled; the attempt by inode failed (st_ino is 0 on macOS), a writes-stall check needs a driver generation id (bump MATB_SHM_VERSION).
- `Sources/CTrueHD/include/formats.h`: thb_fold_stereo is a Router-only stereo downmix in the format header, and formats.c:65 has a stale comment. Fix: export only the -3 dB constant; keep the loop in Router.pull.
- `Sources/CTrueHD/ctruehd.c`: the encoder input is named by THB_FOLD_CHANNELS (the alias THB_CHANNELS was removed). Fix: an encoder-named constant in ctruehd.h.
- `Sources/CTrueHD/formats.c`: clamp1 maps NaN to +1 on the Mac output, while the TV path maps NaN to 0 (Pipeline.swift:9-12). Fix: map NaN to 0 in clamp1.
- `Sources/MATBridge/Support.swift`: the `.map { Int($0) ?? -1 }` in --channel-map uses -1 as a "not a number" sentinel that the range check rejects. Fix: a throwing map that guards `Int($0)` and the range.
- `Sources/MATBridge/Support.swift`: `channelMap` and the computed `sources` are two fields for one concept, and the count is checked twice. Fix: resolve once into a stored `sources`, keep one count check.
- `Sources/CTrueHD/formats.c`: each format's channel count is typed beside its speaker list, so a mismatch compiles silently, and thb_format_named assigns inside the for condition. Fix: derive the count from the list length; write thb_format_named as a plain loop.
- `Sources/MATBridge/Support.swift`: the format-name list is typed out in three strings, and formatName and listFormats sit away from FoldedMix. Fix: build the name list once from thb_format_at; move formatName and listFormats next to FoldedMix.
- `Sources/MATBridge/Pipeline.swift`: the scratch buffer that Capture allocates for Pipeline.pull carries its size contract only in a doc comment. Fix: Pipeline allocates its own scratch and pull takes only the mix.
- `scripts/build-driver.sh`: the driver geometry is typed as literals (`kNumber_Of_Channels=16`, `driver/channel-labels.patch` `theItemIndex < 6`), a third copy beside formats.h. Fix: read THB_SOURCE_CHANNELS from formats.h in build-driver.sh.
- `Sources/MATBridge/FoldedMix.swift`: the guard message in FoldedMix.init is a long remediation procedure inside the validation line. Fix: keep the guard to the fact and move the hint to the caller.
- `Sources/MATBridge/Router.swift`: SoundDetector and LevelMeter (the meter code) sit in the router file, which grew to about 300 lines. Fix: move them to a Meter.swift.
- `Sources/MATBridge/Support.swift`: a six-entry --channel-map is refused for the default 7.1.4, so an install.sh LaunchAgent crash-loops while install.sh reports installed. Fix: validate the arguments in install.sh before it writes the plist, and note the change in the README.
- `Sources/MATBridge/Support.swift`: the default channel mapping no longer follows the Audio MIDI Setup order and logs nothing, so a reordered device routes silently. Fix: log the device's channel labels at start when the first six are not L R C LFE Ls Rs.
- `Sources/MATBridge/FoldedMix.swift`: SharedRing exposes its raw `handle`, so callers still call the C functions on it; only `channels` is wrapped. Fix: make `handle` private and add `rate`, `writes` and `read(into:maxFrames:lost:)`.
- `Sources/MATBridge/FoldedMix.swift`: in openStartingIO the tolerated case (ring missing) reads backwards, and the bare `catch {}` looks like it swallows every error. Fix: `catch let error as SharedRingError where error.missing {}`, then `catch { throw ConfigError(...) }`.
- `Sources/MATBridge/Router.swift`: SoundDetector takes the peak over all ring channels, while Router and Capture forward only `sources` folded to 5.1, so with a wrong --format a dropped channel still triggers the take-back. Fix: measure the folded frames of a FoldedMix.
- `Sources/MATBridge/Bridge.swift`: routerError is cleared only when a Router opens, so the next hand-off failing with the same error logs nothing. Fix: clear it first in stopRouter().
- `Sources/MATBridge/Devices.swift`: a Capture start error no longer says "capture". Fix: wrap the DeviceIO.startProc error in Capture.start.
- `Sources/CTrueHD/ctruehd.c`: thb_shm_open sets errno only when shm_open or the owner check fails, so SharedRingError.missing reads a stale errno on the other failures. Fix: set errno on those paths.
- `Tests/formats_test.c`: no test calls thb_fold_stereo. Fix: add one with one-hot gains per channel and the clamp at both ends.
