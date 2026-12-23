<p align="center">
  <img src="web/hotkey.png" width="84" height="84" alt="Puck icon">
</p>

<h1 align="center">Puck</h1>

<p align="center"><strong>Hold Space and tap a key to open or switch macOS apps, while normal Space taps keep typing</strong></p>

<p align="center">
  <a href="README.md">中文</a> · English · <a href="https://wake-c.github.io/projects/puck/">Project page</a>
</p>

<p align="center">
  <a href="https://github.com/Wake-C/Puck/releases/latest"><img src="https://img.shields.io/badge/release-v0.1.11-a44a31?style=flat-square" alt="Release v0.1.11"></a>
  <img src="https://img.shields.io/badge/platform-macOS%20Apple%20Silicon-322d29?style=flat-square" alt="macOS Apple Silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-71665d?style=flat-square" alt="MIT License"></a>
</p>

<p align="center">
  <img src="docs/images/en-puck-ui.png" width="760" alt="Puck settings window showing Enable shortcuts and Launch at login switches, four Space shortcuts (Brave Browser, Cursor, Google Chrome, Ghostty), and default 200 ms Hold delay and Typing protection settings">
</p>

## Features

- **Hold to switch**: Hold Space past the delay and tap a letter or digit key to open or focus an app
- **Multi-switch holds**: Keep Space held to switch between apps; held trigger repeats never re-activate
- **Normal tap replay**: Short Space taps and early rolls replay as ordinary Space and text
- **Typing protection**: Space presses within 200 ms of typing stay ordinary input by default
- **System chord passthrough**: `Command` and `Control` shortcuts pass through without starting typing protection
- **Accessibility only**: No Screen Recording permission, no text logging, local config files only

## Install

Download the DMG from [Releases](https://github.com/Wake-C/Puck/releases/latest) and drag Puck to Applications. Quit any running copy before replacing it.

The release bundle is self-signed and not notarized by Apple. If macOS blocks the first launch, verify the source and click **Open Anyway** in **System Settings → Privacy & Security**.

1. Open settings from the menu bar icon (**Open settings**) and click **Add shortcut**.
2. Press a letter or digit key (`A` to `Z` or `0` to `9`, US physical key position), pick an `.app` with **Choose app…**, and save.
3. Turn on **Enable shortcuts** and grant Accessibility permission (listed under Device Control and Data Access on macOS 27).

Enable **Launch at login** (macOS 13+, using `SMAppService`) to start Puck in the menu bar at sign-in. If SpaceLauncher (`name.guoc.SpaceLauncher`) is running, Puck pauses and asks you to quit it before taking over Space.

<details>
<summary><strong>Timing and input safety</strong></summary>

<br>

Expand **Keyboard feel** to tune both timers from `0` to `2000` ms. Both default to `200` ms:

- **Hold delay**: How long Space must be held before mapped keys trigger. Once reached, you can press app keys at any time before releasing Space. A new Space hold right after release only needs the normal hold delay.
- **Typing protection**: How long after typing a new Space press stays ordinary input.

`gesture.h` and `input_darwin.m` track Space hold lifetime, swallowed trigger ownership, and typing history separately. `Shift` and `Option` remain eligible as text input, and an ordinary repeat after releasing `Command` or `Control` counts as typing. On tap timeout or Secure Input (`IsSecureEventInputEnabled`), Puck drops any buffered Space replay, drains abandoned shortcut edges without turning them into typing, and keeps existing typing protection intact. Asynchronous launches use monotonic activation tickets so late completions cannot steal focus after a newer shortcut, ordinary input, mouse click, or listener stop.

Bindings follow US physical key positions regardless of the active input source. Config files live in `~/Library/Application Support/Puck/` (`mappings.json`, `shortcuts.json`, `timing.json`) with mode `0600`.

</details>

<details>
<summary><strong>Build from source and verify</strong></summary>

<br>

Puck is built with Go (`github.com/egoist/mygo`), an Objective-C/C input layer, and an embedded `web/` settings UI.

Compile without signing or installing:

```sh
go build -trimpath -o build/Puck .
```

Package and install to `~/Applications/Puck.app` (override with `PUCK_INSTALL_PATH`):

```sh
security find-identity -v -p codesigning
# Save the chosen uppercase 40-char SHA-1 fingerprint to packaging/signing.sha1
make build
```

`packaging/build.sh` requires a pinned signing identity and refuses ad-hoc signatures so Accessibility permission and the designated requirement stay intact across updates.

| Command | Coverage |
| --- | --- |
| `make test-gesture` | Portable C recognizer regressions and adversarial traces |
| `make verify-gesture` | Bounded CBMC 6.11.0 contract proofs and mutation witnesses against `gesture.h` |
| `make test-native` | macOS callback, focus, and app-panel tests (system services substituted) |
| `make test` | Recognizer, native boundary, and Go tests on macOS |
| `python3 tests/correct_history.py` | Confirms current tests reject historical pre-fix bugs (`--native` for macOS callback traces) |
| `make test-e2e` | Synthetic Quartz delivery and real foreground-PID checks on an authorized macOS desktop |

See [INPUT_CONTRACT.md](INPUT_CONTRACT.md) for the full input contract and [tests/formal/README.md](tests/formal/README.md) for formal proof bounds.

</details>

## License

[MIT](LICENSE)
