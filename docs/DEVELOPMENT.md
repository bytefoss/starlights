# StarLights: developer notes

How the app is built, released and put together, for people changing the code.
[README.md](../README.md) says what the app does.

It was developed against an ESP8266 running WLED 16.0.1 with 95 LEDs.

```sh
flutter pub get
flutter analyze
flutter test
```

## Release
```sh
flutter build apk --release --split-per-abi
# install build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```
- Signing: with `android/key.properties` present, release builds are signed with
  your keystore; without it they fall back to the debug key so they still build.
  Both the file and keystores are git-ignored. Make the keystore once
  (`keytool -genkey -v -keystore ~/star-release.jks -keyalg RSA -keysize 2048
  -validity 10000 -alias star`), then write `android/key.properties` with
  `storeFile`, `storePassword`, `keyAlias` and `keyPassword`. An APK signed with a
  new key cannot be installed over one signed with another; uninstall first.
- Publishing: `.github/workflows/release.yml` does it. Bump `version:` in
  `pubspec.yaml`, commit, then push a tag with the same number (`git tag v1.2.0`,
  `git push origin v1.2.0`). The workflow checks the tag against `pubspec.yaml`,
  runs the analyzer and tests, builds the signed APKs and publishes them as a
  GitHub release. It needs three repository secrets: `KEYSTORE_BASE64` (the
  keystore file, base64-encoded), `KEYSTORE_PASSWORD` and `KEY_ALIAS`, and refuses
  to publish without them.
- Bump `version:` in `pubspec.yaml` for a release you hand to others; the `+N`
  build number must go up, or phones refuse it as an update.
- The "newer WLED is out" notice asks GitHub, so it is off unless you build with
  `--dart-define=WLED_UPDATE_CHECK=true`.

## First run on the phone
The phone must be on the same Wi-Fi as the star. On first launch a short setup
runs: it searches the Wi-Fi for WLED devices and shows each one found as a card,
where **Blink** flashes the real star to tell it from the others. You connect to
one, or type its address. A star with no saved shape then gets to pick one of the
presets; a star that has one goes straight in. It does not show again.

If the star later stops answering, the main screen offers **Find star**, which
reopens the search. Give the star a fixed address in the router so it does not
move. To point the app at another address, use Setup → **Disconnect this star**
and find it again.

Music animations ask for the microphone the first time one is started.

## Several stars, and other shapes
Tap the star's name at the top for the list of stars this phone knows: switch,
**Add a star**, and with two or more saved, **All on**, **All off** and
**Others copy this star** (WLED's own sync). Each star keeps its presets,
schedule and setup on itself, so switching loses nothing.

The shape is free-form: the path the LED strip follows, as a list of corners.
Setup → **Shape** starts from a preset (Star, Long and short, Bethlehem, Crossed)
with a point count and inner-corner depth, and **Edit corners by hand** lets you
drag any corner on the drawing, add or remove corners, set the LED on each, and
leave the path open. Lines through the middle are just corners dragged there.

**Map with the camera** (`lib/features/setup/camera_mapper.dart`) does the same
without hands: with every LED off it keeps one dark frame, then lights the LEDs
one at a time over realtime UDP, in magenta, and takes the strongest spot of that
colour that was not in the dark frame as that LED's place. It looks at colour, not
brightness, and underexposes the picture first, so that daylight behind the star,
which is bright but has little colour, does not drown the LEDs. The spot must stand
clear of how much the rest of the picture is changing, the dark frame is taken
again every 30 LEDs, and a box drawn on the picture limits where it looks. It waits for the spot to leave the last LED's
place and hold still for two frames, not for a fixed time, so a slow frame cannot
shift every LED by one; it holds the camera's exposure for the scan; and it
lights the first LEDs again at the end to catch a phone that moved.
`StarGeometry.mapLedPositions` turns the places into corners: the path is
simplified to its bends, each corner is put where the lines through its two edges
meet, and the fit (how far the seen LEDs sit from the fitted shape, in LED
spacings) is shown with the result. One LED a frame is about five a second, so
long strips take a while.

For tuning the scan, a build made with `--dart-define=SCAN_DEBUG=true` writes
what each scan saw (a line for every LED and three of the frames) to the app's
own folder on the phone, `Android/data/com.bytefoss.starlights/files/`. Normal
builds write nothing.

**Use a photo instead**, on the same screen, traces the outline of a lit star in
a picked photo (`findOutline`: the bright pixels, averaged in 240 directions out
from their middle) and fits corners to it the same way. It gives the shape only;
the first corner's LED and the strip's direction are then set by hand, and the
LEDs spread evenly from there. Looking out from the middle, it cannot follow a
crossed star or an open strip.
**Undo** and **Mirror** help while editing. Parts, symmetry and the animations
follow the shape.

## Presets, schedule, backup
- Presets → the ⋮ menu on a row: show at startup, rename, edit a playlist, delete.
- A look with painted LEDs is saved as a small WLED playlist (two helper presets
  whose names start with `· `, hidden in the app), so it also shows correctly
  from a timer, at startup or from WLED's own page.
- Schedule is a list of WLED's own timers. Each shows a preset or switches off,
  at a time or at sunrise or sunset (up to 59 minutes either side), on chosen
  weekdays, and for timed ones in part of the year only (such as December).
  WLED has eight timed timers and one each for sunrise and sunset. Sunrise and
  sunset need a rough location: **Use this phone's location** sends it to the
  star and nowhere else.
- Style → Effect lists every effect's own sliders and switches under the names
  WLED gives them, plus **Mirror**. The effect and palette lists search without
  bringing the keyboard up, stay open while you try things, and keep starred
  favourites and the last five picked at the top (remembered on this phone).
- Animations keep playing with the app in the background or the screen off (a
  notification shows while they do). Tilt animations stop when the app is hidden.
- With two or more stars, the star list has **Brightness for all**.
- Setup → **Backup** saves presets, playlists, gradients, the schedule, the
  startup preset and the shape as one file, and restores it to this or another
  star. Setup → **About this star** shows Wi-Fi signal, power draw and uptime,
  says when a newer WLED is out (only in builds made with the update check on), and
  holds the fade time between looks, the power limit and **Restart this star**.
- Pull the star down to read it again from the star. Setup → the pencil renames
  the star itself.
- Setup → **Reset this star** puts the chosen things on the star back to plain
  (look, shape, timers, gradients, and presets if ticked) and stays connected.
  **Disconnect this star** forgets it on this phone; removing the last one also
  clears favourites and animation settings and returns to the first-run setup.

## Without opening the app
- **Home-screen widget** (4 x 1): the star's on/off button and its first three
  presets. Long-press the home screen → Widgets → StarLights.
- **Quick-settings tile**: on/off from the notification shade. Edit the tiles
  and drag **StarLights** in.
Both talk to the star the app last used, straight over Wi-Fi, and catch up with
the app's presets and name whenever the app is left. Code:
`android/app/src/main/kotlin/com/bytefoss/starlights/` (`StarRemote`, `StarWidget`,
`StarTileService`).

## How it fits together
- `assets/icon/`: the app icon's master artwork (`star-mark.svg` the mark alone,
  `star-icon.svg` the full icon). Not bundled into the app: the launcher icon is
  built from it into `android/app/src/main/res/` (`ic_launcher_*`).
- `lib/data/wled_client.dart`: the one place that talks to WLED. JSON API over
  HTTP, the live websocket, file uploads and realtime UDP.
- `lib/data/star.dart`: `StarController`, the star as the app knows it and every
  change the app makes. WLED's state is kept as the JSON it sends. Two files
  beside it hold parts of the same class: `star_presets.dart` (presets, playlists,
  schedule) and `star_storage.dart` (gradients, shape, backup).
- `lib/core/star_geometry.dart`: the drawn star. The corners of the strip's path,
  which LED sits on each, the parts (whole, points, edges) and which edges to
  reverse for symmetry.
- `lib/features/play/shape_player.dart`: the animations. A frame is worked out
  from each LED's place on the star 30 times a second and sent as realtime UDP.
- `lib/app/theme.dart`: Material 3, dark only. True black with one bright gold
  for whatever is selected or on, and the 8dp spacing scale. Screens use
  `Theme.of(context).colorScheme` and the Material type scale, never fixed
  colours or sizes; the only literal colours left are LED colours.
- `lib/features/home/home_shell.dart`: the frame. The star is the page and
  takes all the room the controls leave; the controls sit in a pull-up sheet
  with the tabs pinned at its top. From 600dp wide, the star gets its own pane
  beside the controls and the tabs become a navigation rail.
- `lib/core/widgets/star_view.dart`: the live star, with a halo in the star's
  own average colour.
- `lib/features/<name>/`: one folder per tab (style, play, presets, schedule,
  setup) plus `home` for the frame around them.

Stored on the star:
- `/star.json`: the star's shape (corner positions, open or closed) and which LED
  sits on each corner (Setup).
- `/paletteN.json`: gradients from the gradient designer (WLED custom palettes).
- Presets, playlists, timers and the boot preset are WLED's own.

## WLED quirks the app works around (seen on 16.0.1)
- Custom palette N has palette number `200 - N`.
- Painted pixels sent in the same request as a segment change are often dropped,
  so a painted look is saved as a playlist: one preset sets the parts, the next
  the pixels.
- Saving a preset that holds `"on": false` also switches the star off; the app
  switches it back after making the "Schedule off" preset.
- `{"rmcpal": N}` removes custom palette N.
- A running playlist only stops when a different preset is applied; applying the
  one it is on does nothing, so the app nudges the speed first.
- Timer `en` must be `1`/`0`, not `true`/`false`.
- Realtime frames only cover the whole strip when "use main segment only" is off;
  the app turns it off before the first animation.
