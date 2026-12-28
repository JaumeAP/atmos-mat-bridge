<img src="icon/matbridge.svg" alt="MATBridge icon" width="96">

# atmos-mat-bridge

A virtual audio device for macOS that takes the output of a render in **5.1.2, 7.1.2, 9.1, 7.1.4 or 9.1.6** and sends it live to an HDMI receiver as a Dolby MAT bitstream. It is derived from [MATBridge](https://github.com/robertying/MATBridge) by Rui Ying ([NOTICE.md](NOTICE.md)); the program and the device keep the name MATBridge, and installing this driver replaces the original one.

> **Status: experimental, and no Dolby Atmos yet.** The device and the capture carry all the channels, and every channel has its fixed speaker position, but the encoder is FFmpeg's TrueHD encoder, which stops at 5.1. So today the render is **folded down to TrueHD 5.1** and the receiver shows Dolby TrueHD, not Atmos. What is missing is an encoder that writes the channels as Atmos objects at those positions.
>
> It changes system audio settings and takes the HDMI output exclusively. Every change is undone when it stops or crashes, and `MATBridge recover` undoes it by hand.

## Render formats

Choose the format with `--format` (default `7.1.4`). The render's channels go to the device's channels in this order:

| Format | Channels | Order |
|---|---|---|
| `5.1.2` | 8 | L R C LFE Ls Rs Tsl Tsr |
| `7.1.2` | 10 | L R C LFE Ls Rs Lb Rb Tsl Tsr |
| `9.1` | 10 | L R C LFE Ls Rs Lb Rb Lw Rw |
| `7.1.4` | 12 | L R C LFE Ls Rs Lb Rb Tfl Tfr Tbl Tbr |
| `9.1.6` | 16 | L R C LFE Ls Rs Lb Rb Lw Rw Tfl Tfr Tsl Tsr Tbl Tbr |

Lb Rb are the rear surrounds, Lw Rw the wides, Tfl Tfr the front heights, Tsl Tsr the middle ones and Tbl Tbr the rear ones. If the render plays them in another order, give the order with `--channel-map`. Channels go by number: the speaker setup of the device in Audio MIDI Setup is not used.

Each speaker has a fixed position, the one ETSI TS 103 420 gives it. `MATBridge formats` prints them. They have no effect on the sound until there is an object encoder.

**Fold-down to 5.1.** L R C LFE Ls Rs go through bit for bit. Lb Rb and Tbl Tbr are added to Ls Rs at -3 dB; Lw Rw and Tfl Tfr to L R at -3 dB; Tsl Tsr half to L R and half to Ls Rs (-6 dB each). There is no limiter: a loud mix can clip.

## Requirements

- **A Mac with Apple silicon**, macOS 15 or later.
- **An HDMI output whose connected sink accepts Dolby MAT (TrueHD)**: a TV with eARC passthrough, an AV receiver, or a soundbar. Check with `MATBridge devices` after building; the right output is marked `accepts Dolby MAT (TrueHD)`. macOS only offers that format while a capable sink is connected and switched on.
- **Homebrew FFmpeg** (provides the `truehd` encoder and `spdif` muxer): `brew install ffmpeg`.
- **Xcode**. The Command Line Tools are enough to build MATBridge itself; building the virtual audio device needs full Xcode.
- For the Apple Music Atmos hand-off: an admin account (to read Music's log without sudo) and Music's Dolby Atmos setting on Automatic or Always On.
- Optional: an Apple code-signing certificate for the driver. A Developer ID is used if you have one, otherwise an Apple Development certificate, otherwise an ad-hoc signature.

## Quick start

1. Build:
   ```bash
   swift build -c release
   ```
2. Check that your HDMI output accepts Dolby MAT:
   ```bash
   .build/release/MATBridge devices
   ```
3. Test the speaker order without installing anything. Each speaker speaks its own name in turn ("front left", "front right", "center", then a 50 Hz tone from the subwoofer, then "surround left", "surround right"):
   ```bash
   scripts/make-channel-test.sh
   ```
   ```bash
   .build/release/MATBridge run --test-file test/channel-id-48000.s32le
   ```
   Your receiver or soundbar should show **Dolby TrueHD 5.1**. The 12-second clip loops; stop with Ctrl-C. Start and stop it a few times to check the order holds every time the HDMI link restarts.
4. Build and install the MATBridge virtual audio device. The install asks for your password, and audio stops for a moment while macOS reloads its audio drivers:
   ```bash
   scripts/build-driver.sh
   ```
   ```bash
   scripts/install-driver.sh
   ```
5. Run it, then play anything, such as a 5.1 test video:
   ```bash
   .build/release/MATBridge run
   ```
6. Once it sounds right, install it as a background app that starts at login:
   ```bash
   scripts/install.sh
   ```
   Options are passed through, for example `scripts/install.sh --rate 192000`. The log is at `~/Library/Logs/MATBridge.log` and starts over once it passes 10 MB. The app lives in `~/Library/Application Support/MATBridge/MATBridge.app` and appears as MATBridge in System Settings → General → Login Items.

## How it works

```
apps ──► "MATBridge" virtual device (16 ch, the system output; reports the real latency to apps)
            │ output mix, Float32, published by the driver in shared memory
            ▼
   capture ─► PCM ring ─► encoder thread ─────────────────────► MAT ring ─► HDMI output
   (the format's          drift control (drop/repeat single      (61 440-byte   (exclusive "hog" mode,
    channels, folded       frames) → libavcodec "truehd"          bursts,        physical format 'mtct':
    down to 5.1)           → libavformat "spdif" (MAT framing)    20 ms each)    2ch 16-bit 768 kHz, raw bytes)
```

- **Capture.** The MATBridge driver copies every output mix it receives into a POSIX shared-memory ring, and MATBridge reads that ring from an IOProc on the device. The IOProc keeps the device running and wakes MATBridge once per ~5 ms IO cycle. The device has no input side, so neither MATBridge nor the apps playing to it count as recording: no microphone indicator, no permission prompt. [docs/design.md](docs/design.md#getting-the-system-mix-to-matbridge) explains why, and compares the alternatives.
- **Encoder.** FFmpeg's TrueHD encoder is linked directly, not run as the `ffmpeg` command. Piping through the command added 13–97 ms of uneven buffering; the library adds a fixed 15 ms. The output is byte-identical to `ffmpeg -c:a truehd -strict experimental -f spdif`. TrueHD stores 24 bits, so 24-bit audio passes through unchanged. Encoding runs about 140× faster than real time at 48 kHz (about 47× at 192 kHz). With `--codec ac3`, FFmpeg's Dolby Digital encoder (`ac3_fixed`, 5.1 at 640 kb/s) is used instead, sent in AC-3 bursts in the output's 48 kHz IEC 60958 format (`'cac3'`). It's lossy, but it's the format every Dolby decoder has handled for decades, so it can tell whether a problem comes from the TrueHD stream.
- **Sender.** The HDMI output is opened exclusively ("hog mode") with mixing off and the Dolby MAT format set, then fed raw bytes. When it stops, everything is put back. On an underrun the output gets a pre-encoded *silent* MAT burst instead of nothing, so the receiver stays locked rather than clicking while it re-syncs.
- **Clock drift.** The virtual device and the HDMI output run on different clocks. The difference is absorbed by dropping or repeating single samples before encoding, under a proportional controller capped at ±1000 ppm. In practice that's a few hundred samples while it settles after start, then close to none. This is the only place samples are changed.
- **Real-time.** The capture and output callbacks don't allocate memory or take locks. The encoder thread runs with real-time scheduling and joins the audio device's IO workgroup.
- **Virtual device.** It's [BlackHole](https://github.com/ExistentialAudio/BlackHole) v0.7.3, built with 16 output channels (no input side) at 48, 96 and 192 kHz, plus four small patches: `driver/reported-output-latency.patch`, described under [Latency and lip sync](#latency-and-lip-sync); `driver/shared-memory-mix.patch`, which publishes the mix for capture (layout in `Sources/CTrueHD/matbridge_shm.h`); `driver/hdmi-passthrough.patch`, which makes it report HDMI and list the TV's Dolby formats (see [Apple Music hand-off](#apple-music-hand-off)); and `driver/channel-labels.patch`, which labels only the first six channels as speakers. An app that plays by speaker layout is folded into those six; channels 7 to 16 are reached by channel number.

## Apple Music hand-off

Apple Music plays Dolby Atmos itself, as Dolby Digital Plus with Atmos, which beats the 5.1 MATBridge can make. So MATBridge lets Music have the HDMI output for Atmos tracks and keeps it for everything else. Turn this off with `--no-music-handoff`.

- **Stereo and lossless tracks** play into the MATBridge device like any other app's audio. They reach the receiver as TrueHD 5.1, mixed with whatever else is playing.
- **Atmos tracks.** Music's log says which audio format it is about to play: MATBridge reads it with `log stream`, filtered to one line per track. When the format is Dolby, MATBridge releases the HDMI output, and Music switches to passing Atmos through to it, usually within half a second. Music prepares the next track up to about 20 s early (more with crossfade); MATBridge then waits until that track starts, so the end of the current one still plays. Music only reconsiders when the system output changes, so if releasing the output didn't make macOS change it, MATBridge switches the system output to the TV and straight back.
- **Other apps meanwhile.** The system output stays on MATBridge. While Music holds the HDMI output, other apps play from the Mac's built-in speakers. In the moment the output passes between Music and MATBridge they are silent, so the HDMI audio format changes only once (some DisplayPort-to-HDMI converters blank the picture briefly at each change).
- **Taking it back.** When Music pauses or stops, or lets go of the HDMI output, MATBridge waits `--handoff-delay` (default 0.5 s) and then takes the output back as soon as something audible plays to the MATBridge device, for example the next track without Atmos. Until then the output stays as Music left it, so pausing and resuming an Atmos track doesn't switch anything. Music keeps the output for about 3 s after pausing; sound that starts meanwhile plays from the Mac's speakers, and MATBridge takes the output the moment Music lets go. From one Atmos track to the next, Music keeps the output, so nothing switches either. After an Atmos track, MATBridge waits until 1.5 s after Music let go: switched sooner, the TV kept sending silent 2-channel PCM to the soundbar.
- **If Music doesn't pass Atmos through** within 10 s of the release (it keeps decoding it into the MATBridge device), MATBridge takes the output back as above and ignores Dolby from Music for 30 s.

**Through a USB-C hub.** Music only passes Dolby through when the *system output* is an HDMI device that lists Dolby formats, and the TV is free at that moment. Through hubs and adapters that convert DisplayPort to HDMI, macOS sees the TV as a DisplayPort device, so Music would decode Atmos itself. The MATBridge device reports HDMI and lists the formats the TV accepts (`driver/hdmi-passthrough.patch`), so Music passes Atmos through on either connection. It only lists them: Music still sends the Atmos stream to the TV directly. `MATBridge status` shows how macOS sees the TV (`hdmi` or `dprt`) and what the MATBridge device lists. [docs/design.md](docs/design.md#apple-music-passthrough) has the measurements.

**Without an admin account** `log stream` isn't allowed. MATBridge logs that once and falls back to releasing the HDMI output whenever Music plays. Atmos still passes through, but stereo tracks and other apps then reach the receiver as stereo PCM during Music sessions.

Music's `com.apple.Music.playerInfo` notification tells MATBridge when Music plays, pauses and stops. Music only sends it when its state changes, so at startup MATBridge also checks whether Music is already playing and holds the HDMI output, and looks back in Music's log for the format it is playing (`log show`), so an Atmos track that was already playing is handed over too. If Music quits without saying so (a crash), MATBridge takes the output back within a few seconds.

## Latency and lip sync

Measured at 48 kHz:

| Stage | ms |
|---|---|
| Capture: the driver's shared mix, read once per ~5 ms IO cycle | ~5, logged at start |
| Pipeline: encoder (15) + MAT grouping (up to 20) + safety buffer, held at `--target-ms` | 70 (default) |
| HDMI output; the MAT format fixes its buffer at one 20 ms burst | ~23 |
| **Total before the receiver** | **≈ 98** |
| Receiver's TrueHD decode | unknown, can't be measured from the Mac |

Video players delay the picture by the latency the output device *reports*. Stock BlackHole reports 0, so the picture would run about 100 ms ahead of the sound. BlackHole's own latency setting doesn't help either: it also sets the "safety offset", which really delays the audio. `driver/reported-output-latency.patch` adds a latency that is only reported (output side, scaled to the current sample rate), so players hold the picture back by that much while nothing is actually delayed.

The reported value is fixed when you build the driver: `scripts/build-driver.sh <ms>`, default 98. It's stored in microseconds and scaled to the sample rate, so `--rate` doesn't affect it. If you change `--target-ms` or `--codec` (with `ac3` the TV's own output latency is higher; about 57 ms instead of 23 ms on the tested setup), rebuild the driver with the new total; MATBridge prints the breakdown when it starts. You can lower `--target-ms` at the risk of underruns, each of which is logged and heard as a short silent gap.

## Reliability and recovery

A health check runs every second and on device changes. It rebuilds the pipeline when:

- the HDMI output disappears (TV off, cable unplugged, display sleep);
- another app changes the output's exclusive hold or format;
- the capture or output stops delivering audio, or the driver stops updating its shared mix;
- the virtual device disappears or changes sample rate;
- the encoder thread stops.

It finds the output again by UID, `--tv` name, or auto-detection, and retries every 2 s. Before system sleep it releases the output; 2 s after wake it takes it back. While the output is gone, the virtual device stays the system output, so audio is silent rather than suddenly playing from the Mac speakers.

MATBridge never leaves the HDMI output changed:

1. On Ctrl-C, SIGTERM or SIGHUP it restores the output's original PCM format, mixing and exclusive hold. It points the system output back at the HDMI output, or at the Mac's built-in speakers if that's gone or held by another app.
2. `run` is a small supervisor process. If the worker exits for any reason, including a crash or `kill -9`, the supervisor runs the same recovery, then restarts the worker. It gives up after 5 crashes in 2 minutes.
3. If the supervisor dies, the worker notices within a second, cleans up and exits.
4. The original format is saved in `~/Library/Application Support/MATBridge/state.json` before anything changes. After a hard kill, macOS can reset the output to 2-channel PCM; recovery puts back the exact original.

To restore everything by hand at any time:

```bash
.build/release/MATBridge recover
```

`MATBridge status` shows the output's format, who holds it, the virtual device, whether the driver's shared mix is there, and the saved state.

## Command reference

```
MATBridge <command> [options]
  run        run the bridge (supervisor + worker)
  recover    restore the HDMI output and the system output; safe to run any time
  status     show the HDMI output, virtual device, shared mix and saved state
  devices    list audio devices; marks outputs that accept Dolby MAT
  formats    list the render formats, with the speaker and the position of every channel

  --tv NAME / --tv-uid UID         HDMI output (default: the one used last time, else the first that accepts Dolby MAT)
  --codec truehd|ac3               TrueHD in MAT (default, lossless) or Dolby Digital 5.1 at 640 kb/s (48 kHz only)
  --format F                       5.1.2, 7.1.2, 9.1, 7.1.4 (default) or 9.1.6
  --rate 48000|96000|192000        TrueHD sample rate (MAT runs at 768 kHz on the wire either way)
  --target-ms MS                   pipeline buffer (default 70)
  --no-music-handoff               keep the output while Apple Music plays
  --handoff-delay S                wait after Music pauses or lets go before taking the output back (default 0.5)
  --no-default-output              never change the system output
  --channel-map a,b,...            0-based source channel for each channel of the format (default: 0,1,2,...)
  --test-file PATH                 loop a raw s32le 6-channel file instead of capturing
  --stats-interval S               seconds between stats lines in the log (default 60)
  --mute, --no-realtime            diagnostics
```

## Troubleshooting

- **No output is marked "accepts Dolby MAT".** The sink must be on and support TrueHD/MAT passthrough. For a TV with eARC, enable passthrough or bitstream in the TV's sound settings. Some sinks only accept MAT over eARC, not plain ARC.
- **The receiver shows PCM, or no sound.** Run `MATBridge status`, then `MATBridge recover`, and check the log.
- **Apple Music plays Atmos tracks as 5.1 or stereo, not Atmos.** In Music → Settings → Playback, Dolby Atmos must be Automatic or Always On. Check that the log shows `Music audio queue: '…' (Dolby)` lines; without them, Music's log isn't readable (see [Apple Music hand-off](#apple-music-hand-off)). `MATBridge status` should list Dolby formats for Apple Music; if it says the driver doesn't support that, rebuild and reinstall the driver.
- **It doesn't start after `brew upgrade ffmpeg`** (the log shows a dyld error). FFmpeg changed major version: rebuild with `swift build -c release`, then re-run `scripts/install.sh` if installed.
- **Silence, and you can't tell where it starts.** Each stats line in the log begins with how loud the mix sent to the output was since the last line (`sound peak … dBFS, audible …%`). Sound there but none from the receiver means the problem is after MATBridge.
- **The receiver or soundbar restarts by itself.** Try `--codec ac3` for a while (`scripts/install.sh --codec ac3`). If the restarts stop, the TrueHD stream is the trigger; please report it.
- **Short gaps in the sound.** The log counts underruns. Try a larger `--target-ms`, then rebuild the driver with the new total.
- **Channels on the wrong speakers.** Run the channel test from the quick start. If that is right, check that `--format` matches the render and that the render plays its channels in the order `MATBridge formats` lists.
- **Apps (for example Chrome) ask for the microphone before they play.** The installed MATBridge device still has an input side (it was built before `kDevice_HasInput=false`), and macOS checks microphone access for every app that plays to a device with inputs. `MATBridge devices` shows `in  6` for it. Rebuild and reinstall the driver (`scripts/build-driver.sh`, `scripts/install-driver.sh`).
- **No sound after quitting MATBridge.** The system output may still be the MATBridge device. Run `MATBridge recover`, or pick another output in Control Center.

When reporting a problem, include the output of `MATBridge devices` and `MATBridge status`, and the relevant part of the log.

## Known limits

- **The bitstream is 5.1.** FFmpeg's TrueHD encoder supports up to 5.1, so every format is folded down to it (see [Render formats](#render-formats)). There is no Atmos yet.
- **48 kHz family only.** MAT runs at 768 kHz, so 44.1 kHz sources are resampled to 48 kHz by macOS. That includes Apple Music's lossless and hi-res stereo tracks: Music on macOS never changes the output's sample rate, so they play at the device's 48 kHz.
- **The Atmos hand-off reads Music's log text**, which Apple can change in any update. If it stops matching, Atmos tracks play as decoded 5.1 TrueHD instead of Atmos. Switching between TrueHD and Atmos also makes the receiver re-lock, which mutes it for a moment.
- **The MATBridge device calls itself HDMI and lists Dolby formats**, so other apps may offer Dolby passthrough to it. Selecting one of those formats is refused, and they play PCM as usual.
- **The TrueHD encoder is marked experimental** in FFmpeg. It has seen far less use than Dolby's own encoder. `--codec ac3` uses FFmpeg's long-established Dolby Digital encoder instead, at the cost of lossy 640 kb/s audio.
- **No volume control in MATBridge.** Use your receiver's volume. If you move the MATBridge device's volume slider, samples are scaled before encoding.
- **The shared mix is readable by any local process.** The driver runs as `_coreaudiod` and can't hand the ring to just your user, so any program on the Mac can read what plays through MATBridge. See [docs/design.md](docs/design.md#the-shared-mix).
- **Fixed reported latency.** It's set when the driver is built, and doesn't include the receiver's decode time.
- **Clock-drift correction drops or repeats single samples**, so those few samples aren't bit-exact. For a minute or two after a start, while the correction settles, this can be heard as faint ticks on a pure test tone; music masks it.
- Hard crashes cause a ~2 s gap while the supervisor restarts the worker.

## Uninstall

```bash
scripts/uninstall.sh
```

```bash
sudo rm -rf /Library/Audio/Plug-Ins/HAL/MATBridge.driver && sudo killall AirPlayXPCHelper coreaudiod
```

The first removes the login item and the installed app, and restores the HDMI output and the system output. The second removes the virtual device; its 4 MB shared-memory ring goes away at the next restart. The saved state and the log stay behind in `~/Library/Application Support/MATBridge` and `~/Library/Logs/MATBridge.log`; delete them if you like.

## Tested setup

Of the original MATBridge, by its author; the 16-channel device has not been tested on this setup. Mac Studio (M5 Max), macOS 27.2, FFmpeg 9.0.2, LG TV with eARC → 5.1.2 soundbar. Connected both through the Mac's HDMI port and through a USB-C hub whose HDMI port is DisplayPort-based (a Synaptics converter; macOS reports the TV as DisplayPort). Apple Music Atmos passthrough was checked on the hub.

## Repository layout

```
LICENSE                  GPL-3.0
Sources/CTrueHD/         C: lock-free ring buffer, TrueHD encoder + MAT burst assembly (libavcodec/libavformat),
                         the render formats and their fold-down (formats.h), IO-workgroup helper, reader for the driver's shared mix (matbridge_shm.h: the layout
                         shared with the driver)
Sources/MATBridge/       Swift: CoreAudio helpers, capture, HDMI sender, pipeline, supervisor, Apple Music hand-off
                         (Bridge, MusicLog, Router), recovery
docs/design.md           how the system mix reaches MATBridge, how Apple Music's Atmos passthrough works, and the
                         alternatives that were measured
driver/                  patches for the virtual device (BlackHole v0.7.3 is downloaded at build time)
scripts/                 build-driver, install-driver, install, uninstall, make-channel-test, test
Tests/                   tests of the portable C code; run them with scripts/test.sh
prototype/bitsend.swift  the original proof of concept: plays a pre-encoded IEC 61937 file bit-exact
```

## Credits and trademarks

- Derived from [MATBridge](https://github.com/robertying/MATBridge) by Rui Ying (GPL-3.0).
- Encoding by [FFmpeg](https://ffmpeg.org) (libavcodec `truehd`, libavformat `spdif`).
- The virtual device is built from [BlackHole](https://github.com/ExistentialAudio/BlackHole) by Existential Audio (GPL-3.0).
- Dolby, Dolby TrueHD, Dolby Atmos and Dolby MAT are trademarks of Dolby Laboratories. This project is not affiliated with or endorsed by Dolby.

## License

MATBridge is licensed under the [GNU General Public License v3.0](LICENSE). The driver patches modify BlackHole (GPL-3.0), and Homebrew's FFmpeg is a GPL build, so GPL-3.0 keeps everything compatible.
