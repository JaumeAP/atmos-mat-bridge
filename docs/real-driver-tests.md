# Tests still to run on a Mac with the driver installed

This branch is not merged. The following was checked only by code reading, a C test suite (scripts/test.sh, 349 checks)
and a Swift typecheck against the C header. Nothing was run on a real device.

1. Full build: `swift build` with Homebrew FFmpeg. CTrueHD/ctruehd.c was not compiled here (FFmpeg headers missing).
   Check the rename THB_CHANNELS -> THB_FOLD_CHANNELS in ctruehd.c and the removal of the alias in ctruehd.h.
2. Driver replaced without a reboot (reinstall with another channel count, e.g. 6 -> 16): the Router and the take-back
   sound watch keep the old unlinked ring. Expect: no speakers for other apps and no TV take-back by sound until the next
   hand-off or a restart. This is the known gap recorded in docs/deferred-findings.md.
3. Cold start: first hand-off before any device IO since boot (no ring). The Router opens without retry and the tick
   retries from Bridge.tick (commit 77552f2). Check: the log shows "router: ..." once, then the Router starts when the
   device starts IO.
4. Capture open after reboot: the retry starts IO briefly and waits for the ring (FoldedMix.openStartingIO). Check the time it takes
   and that the ring gets 16 channels.
5. Default channel mapping: the order of the device's channels against Audio MIDI Setup. The map is now 0,1,2,... with no
   log line (deferred). Check that a reordered device is not routed silently for the user's setup.
6. --channel-map with six entries for the default 7.1.4: refused (needs 12). install.sh writes the argument into the
   LaunchAgent and keeps reporting "installed" (deferred). Check install.sh behaviour before fixing.
7. NaN from a misbehaving app: the Mac output gets +1 (clamp1), the TV path gets 0 (deferred). Check it is harmless.
8. Recovery status (`MATBridge status`) with a 16-channel ring.
9. Latency and gaps: none of the remap or retry paths is exercised in this branch (remap was removed). Check the
   Music hand-off and Atmos passthrough end to end.
