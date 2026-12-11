# Ambilight for macOS

A tiny, native menu-bar app for a DIY **Adalight** LED strip behind your monitor (Arduino + WS2812/WS2811
strip on a USB-serial port). A lightweight replacement for [Prismatik](https://github.com/psieg/Lightpack)
for the way most people actually use it: a warm glow in the evening that takes care of itself.

<p>
<img src="docs/panel-color.png" width="300" alt="Menu panel, colour mode">
<img src="docs/panel-fire.png" width="300" alt="Menu panel, fire mode">
<img src="docs/panel-music.png" width="300" alt="Menu panel, music mode">
</p>

## Features

- **Colour mode** — one colour on the whole strip. *Evening* and *Night* presets follow the
  schedule (tuned with a *Warmth* slider: red → amber → warm white); add your own presets in
  any colour and pick them from the menu
- **Evening → Night** — after a set time (23:00 by default) the light fades to a dimmer night colour
- **Fire mode** — a fireplace: every LED flickers between ember red and flame amber, neighbours
  pull each other along and flames flare up now and then; brightness and flicker in the menu
- **Music mode** — the strip follows what the Mac plays (any app, speakers or headphones) through
  a Core Audio system-audio tap — no microphone, no BlackHole/Soundflower driver as Prismatik
  needs. *Spectrum*: bass at the bottom centre, treble at the top (warm, rainbow or your own
  bass → treble colours); *Pulse*: the whole strip breathes with the bass and flashes on beats,
  in its own colour picked in the menu.
  FFT on Accelerate, ~2–3 % CPU while playing, nothing when the mode is off. Needs macOS 14.2+
  and the one-time “System Audio Recording” permission
- **Exact values** — every setting in the menu shows its value (percent or colour code); click it
  to type or paste a new one
- **Screen mode** — classic ambilight: every LED follows the edge of the screen (ScreenCaptureKit),
  with smoothing and a boost for dark scenes
- **Lights only after dark** — on at sunset, off at sunrise (sun times computed locally, optional
  offsets; location looked up once or entered by hand)
- **Sleep, wake, start, shut down**
  - off before the Mac sleeps, back on when it wakes (if it's evening)
  - on at login after dark, off when the Mac shuts down or the app quits
  - waits for your password after waking: nothing runs at the lock screen, so login stays snappy
  - optional: off while the display is asleep or the screen is locked
- **Self-healing connection** — the serial port is released before sleep and reopened fresh on wake;
  a failed write or a replugged board reconnects automatically, and the board is found again by its
  USB ID if it moves to another port. No need to restart the app (or Prismatik) after sleep.
- **Imports Prismatik** — on first launch the port, LED count, colour order, gamma, the *Evening*
  and *Night* mood-lamp colours and the 25 grab zones are taken from `~/.Prismatik`
- **Light on resources** — ~15 MB memory, 0 % CPU while the colour is steady (one 81-byte keep-alive
  write per second); the menu's UI exists only while it's open. Screen mode captures at 160 px wide
  on the GPU and only when the screen changes.

## Requirements

- macOS 14 Sonoma or newer, Apple silicon
- An Adalight-compatible controller (Arduino with the Adalight / Adalight-FastLED sketch), 115200 baud
  by default

## Install

1. Build it (below) and move **Ambilight.app** to Applications.
2. If it's not signed with your own certificate: **right-click → Open → Open** the first time.
3. **Quit Prismatik** and remove it from login items — only one app can hold the serial port.
4. Settings… → General → **Launch at login**.
5. Screen mode only: allow **Screen Recording** when asked (System Settings → Privacy & Security).

### Build from source

Requires Xcode 15.3+ (Swift 5.10+).

```bash
scripts/build-app.sh --install   # builds dist/Ambilight.app and copies it to /Applications
```

The script signs with your *Apple Development* certificate if you have one (so the Screen Recording
permission survives rebuilds), otherwise ad-hoc. Set `CODESIGN_IDENTITY` to override.

## Settings

<img src="docs/settings-device.png" width="420" alt="Device settings">

- **Lights** — evening and night colours and brightness, night start time, your own presets
  (name, colour), fire flicker, music style, spectrum and pulse colours, sensitivity, screen-mode
  frame rate, speed and boost
- **Device** — port (Automatic or a specific one), speed, colour order, gamma, LED layout (counts per
  side, stand gap, zone depth) or zones imported from Prismatik, *Test Order* to light the LEDs one
  by one
- **Schedule** — location and sunset/sunrise offsets
- **General** — launch at login; switch off on sleep / screen lock / display sleep; wait for login
  after wake; log file

## How it works

Frames use the Adalight protocol: `Ada`, LED count − 1 (hi, lo), checksum (`hi ^ lo ^ 0x55`), then
three bytes per LED. Colours go through the same gamma curve as Prismatik (default 2.0), so the
imported colours look the same. Opening the port resets most Arduino boards, so the app waits for
the `Ada` greeting (or ~2 s) before the first frame and keeps the port open while it runs.

- Troubleshooting log: `~/Library/Logs/Ambilight.log` (Settings… → General → Show in Finder)
- `Ambilight --snapshot <dir>` renders the panel and settings to PNGs without touching the port

## Firmware (optional)

The stock Adalight `LEDstream` sketch flashes the whole strip red, green and blue every time the board
starts — at power-on, and whenever an app opens the port (the app's launch and every wake).
[`firmware/LEDstream`](firmware/LEDstream) is the same sketch with that test replaced by a plain
blackout, so the strip just stays dark until the first frame. For WS2801 strips on hardware SPI
(Arduino pins 11/13), as `LEDstream` is.

Quit Ambilight first (it holds the port), then flash it with the Arduino IDE (Arduino Nano clones with
a CH340 usually need *Processor → ATmega328P (Old Bootloader)*) or from the command line:

```bash
arduino-cli compile -b arduino:avr:nano:cpu=atmega328old --output-dir build firmware/LEDstream
avrdude -c arduino -p m328p -P /dev/cu.usbserial-XXXX -b 57600 -U flash:w:build/LEDstream.ino.hex:i
```

Back up what's on the board first with `-U flash:r:backup.hex:i` to be able to go back.

## Credits & license

- [Prismatik / Lightpack](https://github.com/psieg/Lightpack) and
  [Adalight](https://github.com/adafruit/Adalight) for the protocol and colour handling this app follows.

Licensed under the [Apache License 2.0](LICENSE), except `firmware/LEDstream`, which keeps Adalight's
LGPL-3.0. See [NOTICE](NOTICE).
