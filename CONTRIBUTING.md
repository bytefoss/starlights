# Contributing to StarLights

Thanks for wanting to help. This is a small hobby project, so the process is
light: open an issue or a pull request, and say what you tried it on.

## Getting set up

You need [Flutter](https://docs.flutter.dev/get-started/install) (Dart 3.13 or
newer) and the Android SDK.

```sh
flutter pub get
flutter run
```

### Without a star

You do not need an LED star to work on the app. `tools/fake_wled.py` is a
stand-in WLED device:

```sh
python3 tools/fake_wled.py
```

In the app, connect to that computer on port 8099. From the Android emulator the
address is `10.0.2.2:8099`. It answers what the app asks and prints every change
it is sent. It does not send live colours, so the star in the app stays a dim
outline.

Anything that depends on how real WLED behaves (timers, playlists, painted
looks, realtime frames) needs a real device before it can be called working.
[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) lists the WLED quirks found so far.

## Before you send a change

```sh
flutter analyze
flutter test
```

Both should come back clean. If you change how something is worked out (the
star's geometry, an animation), add or update a test for it in `test/`.
Then try the change on a device or the emulator, and
say in the pull request what you tested and on what: the board, the WLED
version, the number of LEDs. A screenshot helps for anything visible.

## What a good change looks like

- **Small and about one thing.** A fix and a new feature are two pull requests.
- **The least code that does the job.** Extend what is there before adding
  something parallel to it. No options or modes "for later".
- **Names that say what they do and hold.** Functions are a verb and a noun
  (`loadPresets`, `saveSchedule`); booleans read as questions (`isReachable`,
  `hasSavedSetup`).
- **Flat and easy to follow.** One class talks to WLED (`WledClient`); screens
  call the star's controller directly. A helper earns its place by removing real
  repetition.
- **Comments say why, not what.**
- **Nothing that leaves the home network by default.** The app talks to the star
  and to nothing else. Anything that reaches the internet is off unless a build
  flag turns it on, as the WLED update check is.

## Commits

Commit messages follow [Conventional Commits](https://www.conventionalcommits.org/):
`feat(play): add a spectrum animation`, `fix(schedule): keep the star on when a
timer is saved`. Short, imperative, lower case, with a body when the reason is
not obvious.

## Reporting a problem

Open an issue with:

- what you did and what happened instead of what you expected;
- your phone and Android version;
- your board (ESP8266 or ESP32), WLED version and number of LEDs;
- a screenshot if it is something you can see.

## Ideas that are welcome

- Trying the app on boards and WLED versions other than an ESP8266 on 16.0.1.
- An iPhone build. The app is Flutter; the widget and the quick-settings tile
  are Android-only.
- Finding stars by their network name instead of sweeping addresses.
- Following summer time for timers.

## Licence

By contributing you agree that your work is released under the project's
[GNU General Public License, version 3 or later](LICENSE).
