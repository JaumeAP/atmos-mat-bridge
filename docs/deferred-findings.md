# Deferred findings

One line per finding, its file first. The next change of that file fixes it.

- `Sources/CTrueHD/formats.c`: clamp1 maps NaN to +1 on the Mac output, while the TV path maps NaN to 0 (Pipeline.swift:9-12). Fix: map NaN to 0 in clamp1.
- `Sources/MATBridge/Support.swift`: the `.map { Int($0) ?? -1 }` in --channel-map uses -1 as a "not a number" sentinel that the range check rejects. Fix: a throwing map that guards `Int($0)` and the range.
- `Sources/MATBridge/Support.swift`: `channelMap` and the computed `sources` are two fields for one concept, and the count is checked twice. Fix: resolve once into a stored `sources`, keep one count check.
- `Sources/CTrueHD/formats.c`: each format's channel count is typed beside its speaker list, so a mismatch compiles silently, and thb_format_named assigns inside the for condition. Fix: derive the count from the list length; write thb_format_named as a plain loop.
- `Sources/MATBridge/Support.swift`: the format-name list is typed out in three strings, and formatName and listFormats sit away from FoldedMix. Fix: build the name list once from thb_format_at; move formatName and listFormats next to FoldedMix.
- `Sources/MATBridge/Pipeline.swift`: the scratch buffer that Capture allocates for Pipeline.pull carries its size contract only in a doc comment. Fix: Pipeline allocates its own scratch and pull takes only the mix.
- `scripts/build-driver.sh`: the driver geometry is typed as literals (`kNumber_Of_Channels=16`, `driver/channel-labels.patch` `theItemIndex < 6`), a third copy beside formats.h. Fix: read THB_SOURCE_CHANNELS from formats.h in build-driver.sh.
- `Sources/MATBridge/FoldedMix.swift`: the guard message in FoldedMix.open is a long remediation procedure inside the validation line. Fix: keep the guard to the fact and move the hint to the caller.
- `Sources/MATBridge/Router.swift`: SoundDetector and LevelMeter (the meter code) sit in the router file, which grew to about 300 lines. Fix: move them to a Meter.swift beside SharedMix.swift.
- `Sources/MATBridge/Router.swift`: Router.init can block the main queue up to 1 s in handOff when the ring is missing or stale. Fix: open the ring off the main queue, or retry from check() without sleeping.
- `Sources/MATBridge/SharedMix.swift`: a ring the driver replaces while it has written nothing is not seen by remap (the old mapping then writes nothing either, and the writes do not differ). Fix: a generation id written by the driver (bump MATB_SHM_VERSION), compared by remap.
- `Sources/MATBridge/SharedMix.swift`: remap reopens the name once a second while the ring stands still, and a rejected smaller ring is reopened each time. Fix: back off after a rejected ring.
- `Sources/MATBridge/SharedMix.swift`: remap reads the writes of the stalled mapping, then opens the name; if the live ring resumes writing in that window, the Router's output is stopped and reopened for no reason (a brief gap). Fix: after the open, re-read thb_shm_writes(handle) and return false if it moved.
- `Sources/MATBridge/Devices.swift`: VirtualDeviceIO.runBriefly sleeps up to 1 s, and SharedMix.open calls it on the main queue (the bridge's tick and handOff). Fix: open the ring off the main queue, or retry from the tick without sleeping.
- `Sources/MATBridge/Recovery.swift`: the status command opens the shared mix with its own thb_shm_open (it prints the error text). Fix: use SharedMix.attach once it can return the error text.
- `Sources/MATBridge/SharedMix.swift`: the driver-rebuild hint is repeated in the error messages of SharedMix.open. Fix: one constant.
- `Sources/MATBridge/Support.swift`: a six-entry --channel-map is refused for the default 7.1.4, so an install.sh LaunchAgent crash-loops while install.sh reports installed. Fix: validate the arguments in install.sh before it writes the plist, and note the change in the README.
- `Sources/MATBridge/Support.swift`: the default channel mapping no longer follows the Audio MIDI Setup order and logs nothing, so a reordered device routes silently. Fix: log the device's channel labels at start when the first six are not L R C LFE Ls Rs.
