<img src="docs/icon.png" width="96" alt="">

# Brightop

Display brightness, system load and Claude Code activity in one macOS menu bar panel.

[Tiếng Việt](README.vi.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/panel-en-dark.png">
  <img src="docs/panel-en-light.png" width="350" alt="Brightop panel with brightness sliders, CPU, RAM, disk, network and Claude Code sessions (sample data)">
</picture>

- **Displays:** brightness for the built-in screen and for external monitors, plus monitor volume where the monitor supports it.
- **System:** CPU with a 3-minute graph, RAM and swap, disk space, network speed.
- **Claude Code:** which sessions are running, idle or waiting for you, tokens used today and over 7 days per model, and plan limits when Claude Code has saved current numbers.

English and Vietnamese, following your system language.

## Requirements

- A Mac with Apple Silicon (M1 or later). Intel Macs are not supported.
- macOS 13 or later.
- For external monitors: DDC/CI turned on in the monitor's own menu. Some hubs, docks and TVs do not pass DDC through.

So far it has been tested on one setup: an M1 MacBook Pro on macOS 15.1 with a Dell U2419HC. Several external monitors at once are supported in code but untested. Reports from other setups are welcome.

## Install

1. Download `Brightop-<version>.zip` from [Releases](../../releases), unzip it and move `Brightop.app` to Applications.
2. Open it. macOS blocks it the first time, because the app is not notarized by Apple.
3. Go to **System Settings → Privacy & Security**, scroll down and choose **Open Anyway**. You only do this once.

If you would rather not trust a downloaded binary, build it yourself.

## Build from source

You need the Xcode Command Line Tools (`xcode-select --install`), not the full Xcode.

```bash
./build.sh install
```

`./build.sh` only builds the app, and `./build.sh zip` packs it for a release.

## Privacy

Brightop makes no network requests and collects nothing. For the Claude section it reads files that Claude Code keeps on your Mac:

| File | Used for |
|---|---|
| `~/.claude/sessions/*.json` | session names and status |
| `~/.claude/projects/**/*.jsonl` | token counts (read when you open the panel) |
| `~/.claude.json` | the last saved plan limits |

`~/.claude.json` also holds account details. Brightop uses only the limit figures from it, and never touches the Keychain. Session names are visible in the panel, so check it before sharing a screenshot.

## Good to know

- Token counts cover Claude Code on this Mac only, not claude.ai chats or other machines.
- Those Claude Code files are not a documented format, so an update to Claude Code can break this section.
- Brightness control uses private macOS interfaces, because Apple offers no public one. A macOS update can break it, and the app cannot be on the App Store.
- With the panel closed, Brightop used about 0.2% of one CPU core on the M1 test machine.

## Contributing

Interface text is English in the source, with translations in `Resources/<language>.lproj/Localizable.strings`. To add a language, copy the `vi.lproj` folder and translate the right-hand side.

`Brightop.app/Contents/MacOS/Brightop --check` prints every reading, which helps in bug reports. Remove session names before posting it.

## Credits

[MonitorControl](https://github.com/MonitorControl/MonitorControl) and [m1ddc](https://github.com/waydabber/m1ddc) showed that DDC works on Apple Silicon.

Brightop is an independent project, not affiliated with Anthropic or Apple. Released under the [MIT License](LICENSE).
