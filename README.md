# StarLights

An Android app for LED stars driven by [WLED](https://kno.wled.ge). It knows the
shape of your star, so you control points and edges, not LED numbers.

![StarLights: the live star full screen, animations with previews, the shape builder, painting single LEDs, and the effect picker](docs/screenshots/hero.png)

WLED's own page treats a star as one long strip. StarLights draws the strip the way it
is bent: tap a point to recolour it, paint single LEDs with a finger, run
animations that rise, ripple and spin across the real outline, and build the
outline yourself when your star is not a plain five-point one.

It talks to the star directly over your Wi-Fi. No account, no cloud, no ads.

## Contents

- [Features](#features)
- [What you need](#what-you-need)
- [Install](#install)
- [First run](#first-run)
- [What keeps working without the phone](#what-keeps-working-without-the-phone)
- [Privacy](#privacy)
- [Build from source](#build-from-source)
- [Limits](#limits)
- [Contributing](#contributing)
- [Licence](#licence)

## Features

### The star is the screen

The top of the screen is the star itself, lit as it is right now. The controls
sit in a sheet you pull up and down: down, the star fills the screen; up, you
get more controls and the star shrinks to stay in view.

- **Parts.** Split the star into its points or its edges and tap the ones to
  change. Effects can run around the outline, inward from every tip, or outward.
- **Every WLED effect and palette**, in a list that searches without throwing the
  keyboard up, stays open while you try things, and keeps your favourites and
  recent picks at the top.
- **Each effect's own controls**, under the names WLED gives them, plus Mirror.
- **Shuffle.** One button beside the effect list for a random effect and
  palette. It skips effects made for LED grids or for sound input, which look
  dead on a strip.
- **Gradient designer.** Blend your own colours into a palette.

| ![The sheet pulled down: the star fills the screen](docs/screenshots/star-fullscreen.png) | ![The Style controls under the live star](docs/screenshots/style.png) | ![The effect list with a favourite at the top](docs/screenshots/effect-picker.png) | ![An effect's own sliders and switches](docs/screenshots/effect-options.png) |
|---|---|---|---|

### Draw it your way

How the star is drawn is yours to set, in Setup → Preview:

- **Diffuser** in three strengths, for the soft look of light behind frosted plastic.
- **LED dots** on, to see every LED, or off, to draw the strip as one smooth line.
  The two work in any pair.
- **LED size**, for stars with many LEDs or few.
- **Live colours** off, to save battery on an old phone.

![Preview settings, with the strip drawn as one diffused line](docs/screenshots/preview-settings.png)

### Build your star's shape

**Any shape your LED strip is bent into.**

![Four shapes drawn by the app: a five-point star, an eight-ray starburst, a Bethlehem star and a crossed pentagram](docs/screenshots/shapes.png)

A shape is the path the LED strip follows: a list of corners, and which LED sits
on each one. Everything else in the app follows it.

- **Start from a preset**: Star, Long and short, Bethlehem or Crossed, with any
  number of points and any inner-corner depth.
- **Edit by hand**: drag any corner, add or remove corners, mirror one half onto
  the other, undo, and leave the path open if your strip does not come back to
  its start. Lines through the middle are just corners dragged there.
- **Match it to the real thing**: the selected corner's LED lights white on the
  star; step it until it sits on that corner. LED numbers beside the drawing help
  you find it.
- **Or let the camera do it**: prop the phone in front of the star and the app
  lights the LEDs one by one, sees where each sits, and works out the corners
  and the LED on each. It needs the whole star in the picture and a phone that
  stays still. The LEDs are told apart by colour, so it works in daylight too. A result that fits badly says so, and the
  corner editor fixes what the camera got wrong.
- **Or start from a photo**: pick a picture of the lit star and the app traces
  its outline. A photo cannot tell which LED is where, so you then step one lit
  LED onto a marked corner and say which way the strip runs. It suits stars of
  every kind, not shapes whose lines cross.

| ![Starting from the Bethlehem preset](docs/screenshots/shape-presets.png) | ![Editing an eight-ray star corner by corner](docs/screenshots/shape-editor.png) | ![Corners dragged into a free-form shape](docs/screenshots/shape-freeform.png) |
|---|---|---|

The shape is saved on the star itself, as a small file called `star.json`, so
every phone sees the same one. This is the whole configuration of a star:

```json
{
  "corners": [[0, -100], [26.5, -36.4], [95.1, -30.9], [42.8, 13.9], [58.8, 80.9],
              [0, 45], [-58.8, 80.9], [-42.8, 13.9], [-95.1, -30.9], [-26.5, -36.4]],
  "closed": true,
  "cornerLeds": [94, 8, 18, 27, 37, 46, 56, 65, 75, 84]
}
```

- `corners`: the path the strip follows, corner by corner, as `[x, y]` on a
  drawing that runs from -100 to 100 each way, with `y` growing downwards.
- `closed`: whether the strip comes back to its first corner.
- `cornerLeds`: the number of the LED sitting on each corner, in the same order.
  The LEDs between two corners are spread evenly along that edge.

The example is a five-point star of 95 LEDs whose strip starts just after the
top tip. You never need to write this by hand; the shape builder does, and
Setup → Backup saves it along with everything else.

### Play: animate and paint

The Play tab is everything the phone draws itself, with a switch at the top
between **Animations** and **Paint**.

- **Paint** single LEDs with a soft brush by dragging across the star. A painted
  look can be saved as a preset and shows correctly without the app.
- **Shape animations**: Rise, Sweep, Ripple, Wave, Spin and Rain move across the
  star's real outline, not along the strip.
- **Music**: Beat, Points, Level, Spectrum and Sparkle react to sound through
  the phone's microphone.
- **Tilt**: Liquid, Marble, Sand and Bubble follow how you hold the phone; shake
  for sparkles.
- Every animation has a one-line description and a small live preview on a
  drawing of your star, and remembers its own colours and speed: one colour, a
  rainbow, or any palette on the star, your own gradients included. Star the ones
  you use to keep them at the top.

Animations keep playing with the screen off.

| ![The Play tab: animations with live previews](docs/screenshots/play.png) | ![An animation playing, with its own controls under its row](docs/screenshots/play-playing.png) | ![Painting single LEDs by dragging on the star](docs/screenshots/paint.png) |
|---|---|---|

### Presets, playlists and a schedule

- Save a look, rename it, and pick the one the star shows when it is switched on.
- Playlists step through presets, in order or shuffled.
- Timers show a preset or switch the star off at a time, at sunrise or at sunset,
  on chosen weekdays, and in part of the year only (December, say).
- A sleep timer fades the star out.

| ![Presets and playlists](docs/screenshots/presets.png) | ![A timer: weekdays at sunset](docs/screenshots/timer.png) |
|---|---|

### Without opening the app

- A **home-screen widget** with the on/off button and your presets. Resize it:
  wider shows more presets, taller adds rows of them.
- A **quick-settings tile** for on/off from the notification shade.

![The home-screen widget](docs/screenshots/widget.png)

### More than one star

Keep several stars, each with its own shape, and switch between them from the
star's name. With two or more: all on, all off, one brightness for all, and
"others copy this star".

### Looking after the star

Rename it, back up and restore everything on it (presets, playlists, gradients,
timers, shape) as one file, see Wi-Fi signal, power draw and uptime, set the fade
time and the power limit, and restart it. **Reset this star** puts the look,
shape, timers and gradients back to plain (presets too, if you tick them) while
staying connected. Builds made with the update check on
also say when a newer WLED is out.

## What you need

- A star (or any shape) made from an addressable LED strip, driven by a board
  running **WLED**. Built and tested on an ESP8266 with WLED 16.0.1 and 95 LEDs.
- An **Android** phone, Android 7.0 or newer, on the same Wi-Fi as the star.

## Install

1. Download the APK from the [latest release](../../releases/latest) onto the phone.
   The `universal` one runs on every phone; `arm64-v8a` is smaller and fits nearly
   all current phones.
2. Open it. Android asks you to allow installing from that source the first time.

Or [build it yourself](#build-from-source).

## First run

1. Put the phone on the same Wi-Fi as the star.
2. Open the app. It searches the network for WLED devices; pick your star, or
   type its address.
3. If the star has no saved shape, the app offers to set one. It takes about two
   minutes and makes taps and paint land on the right LEDs.

Give the star a fixed address in your router so the app keeps finding it.

## What keeps working without the phone

| | Needs the phone |
|---|---|
| Timers, sunrise and sunset, the startup preset, a running playlist | No. The star runs these itself |
| Effects, colours, presets, painted looks, the widget and tile | Only for the moment you press the button |
| Shape, music and tilt animations | Yes, the whole time. The phone sends every frame |

The star needs internet only to fetch the time for its timers; the app also sets
its clock every time it connects.

## Privacy

- The app talks to your star over the local network and to nothing else. One
  optional extra is off by default: built with `--dart-define=WLED_UPDATE_CHECK=true`,
  opening "About this star" asks GitHub for WLED's latest version number. That
  request carries nothing about you or the star.
- No account, no analytics, no ads.
- **Microphone**: used only while a music animation plays. Sound is turned into
  light on the phone and is not stored or sent.
- **Camera and photos**: the camera is used only while you map the star's shape
  with it, and a photo only if you pick one for that. They are looked at on the
  phone to find the LEDs and are not stored or sent.
- **Location**: used only when you tap "Use this phone's location" for sunrise
  and sunset timers. It is rounded to about a kilometre and sent to the star,
  nowhere else.

The full [privacy policy](PRIVACY.md) says the same in more detail.

## Build from source

You need [Flutter](https://docs.flutter.dev/get-started/install) (Dart 3.13 or
newer) and the Android SDK.

```sh
flutter pub get
flutter test
flutter build apk --release --split-per-abi
```

The APK for most phones is
`build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`. Without a keystore of
your own it is signed with the debug key; see
[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md#release) for signing.

## Limits

- Android only.
- Home Wi-Fi only; there is no remote access.

## Contributing

Issues and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) has the
short version of how to set up, what a good change looks like, and how to test
without a star of your own.

## Licence

Copyright (C) 2026 bytefoss

StarLights is free software under the [GNU General Public License, version 3](LICENSE)
or, at your option, any later version. Use it, change it and share it; if you
pass on a changed version, pass on its source under the same licence. It comes
with no warranty.

StarLights is an independent project and is not affiliated with WLED. It uses WLED's
JSON API and includes none of its code.
