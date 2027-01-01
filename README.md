<p align="center"><img src="docs/icon.png" width="128" alt="Polykit icon"></p>
<h1 align="center">Polykit</h1>
<p align="center">Everyday Mac tools in one small menu bar app.</p>

![The menu bar panel in light and dark mode](docs/panel.png)

## What it does

| Tool | Details |
|---|---|
| **Screenshots** | An area, a window or the full screen. The editor opens in front right away. |
| **Editor** | Arrows, lines, shapes, pen, highlighter, text, step numbers, blur, cover and crop |
| **Private details** | Finds emails, phone numbers, cards and keys, and covers them before the picture is copied. It can miss some, so check before you share. |
| **Text from the screen** | Copies text and QR codes from any part of the screen |
| **Color picker** | Copies any color on the screen as HEX, RGB or HSL |
| **Microphone** | Locks the input you choose, mutes it, and shows which app is using it |
| **History** | Searchable clipboard and screenshot history |
| **Small things** | Keep the Mac awake, headphone battery, pin a screenshot on top |

Everything happens on the Mac. The app makes no network connections and has no dependencies.

![The screenshot editor in light and dark mode](docs/editor.png)

## Install

Needs macOS 15.4 or later on Apple silicon.

1. Download `Polykit.zip` from [Releases](../../releases/latest), open it, and move Polykit to Applications.
2. Open it. Apple hasn't checked this app, so macOS blocks it the first time. Go to System Settings → Privacy & Security and choose **Open Anyway**.
3. Take a screenshot. When macOS asks, turn on Polykit under Screen Recording and choose **Quit & Reopen**.

## Shortcuts

| Keys | Action |
|---|---|
| ⌃⌥1 | Capture full screen |
| ⌃⌥2 | Capture area |
| ⌃⌥3 | Capture window |
| ⌃⌥O | Copy text from the screen |
| ⌃⌥C | Pick a color |
| ⌃⌥M | Mute the microphone |
| ⌃⌥V | Clipboard history |
| ⌃⌥H | Screenshot history |

You can change all of them in Settings, along with the save folder, the file type and what happens after a screenshot.

![Screenshot settings in light and dark mode](docs/settings.png)

## Build it yourself

Needs only the Xcode Command Line Tools.

```bash
Scripts/install.sh
```

This builds the app, copies it to Applications and starts it.

To run the checks, give them an empty folder. They also draw every window there as a PNG file.

```bash
swift build && "$(swift build --show-bin-path)/Polykit" --selftest "$(mktemp -d)"
```

**Signing:** `Scripts/build.sh` uses a self-signed certificate named `Polykit Dev` if your keychain has one. macOS then keeps the Screen Recording permission between builds. Without it, macOS asks again after each build.

## Where things are

```
Sources/Polykit/
  App/          start, shortcuts, settings, keep awake, self-test
  Screenshots/  capture, editor, text recognition, saving
  Tools/        microphone, color picker
  History/      clipboard and screenshot history
  UI/           menu bar panel, colors, shared controls, icon
Scripts/        build and install
Brand/logo/     logo files and how to use them
```

## License

[MIT](LICENSE)
