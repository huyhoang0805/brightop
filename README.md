<img src="docs/icon.png" width="96" alt="">

# Brightop

**A macOS menu bar app for developers: free up disk space, set fan speed and display brightness, and keep an eye on Claude Code.**

pnpm stores, old builds and app caches fill a Mac quietly, and macOS files much of it under "System Data". Brightop shows what is there, how much deleting it really frees, and removes what you tick. No more pasting `rm -rf` commands into Terminal.

[Tiếng Việt](README.vi.md) · [Download](../../releases) · [Build from source](#build-from-source)

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/panel-en-dark.png">
    <img src="docs/panel-en-light.png" width="270" align="top" alt="Brightop panel with brightness sliders, CPU, RAM, disk, network, fan and Claude Code sessions (sample data)">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/disk-en-dark.png">
    <img src="docs/disk-en-light.png" width="500" align="top" alt="Brightop disk window listing package manager, app and project leftovers with their sizes (sample data)">
  </picture>
</p>

- **[Disk clean-up](#disk-clean-up):** finds caches, old builds, `node_modules` and other leftovers. Each item says whether it is safe to delete, and files in use are left alone.
- **[Fan](#fan-control):** chip temperature and fan speed, with a slider to set the speed yourself. New, so please read its limits first.
- **Displays:** brightness for the built-in screen and external monitors, plus monitor volume where supported.
- **System:** CPU with a 3-minute graph, RAM and swap, disk space, network speed.
- **Claude Code:** which sessions are running, idle or waiting for you, tokens used today and over 7 days, and plan limits when Claude Code has saved them.

No network requests, no tracking. In English and Vietnamese, following your system language.

## Disk clean-up

Choose **Clean up disk…** in the panel. The scan only reads. Nothing is deleted until you tick it and confirm.

| Label | Meaning |
|---|---|
| Safe | Caches and logs that apps make again by themselves. Ticked for you. |
| Needs rebuild | Comes back, but you wait for a download, an install or a build. |
| Check first | May hold something you want, such as an old Node version or large files. **Select all** skips these. |

It looks for:

- **Dev tools:** pnpm, npm, npx, Yarn, Bun, nvm, pip, Poetry, uv, Homebrew, Go, Cargo, Gradle, CocoaPods, Hugging Face, Playwright and other test browsers, Xcode and Simulator.
- **Projects:** `node_modules`, `.next`, `.turbo`, `.venv`, `Pods`, `target` and similar, only when the matching project file sits beside them.
- **Apps:** caches of browsers and Electron apps such as VS Code and Slack, Chrome's AI model, the Claude Cowork disk image, old logs and temporary files.

**What takes space** lets you walk through folders by size, including the ones macOS counts as "System Data".

How it avoids mistakes:

- Files in use by a running app are left alone. This is checked during the scan and again right before deleting.
- It never follows links, never deletes outside your home and temporary folders, and never touches `.git` or files tracked by Git.
- Sizes are what you really get back. Packages shared between projects, or copied by macOS without using space, count only when their last copy goes. That is why Finder can show more.
- Every deletion is written to `~/Library/Logs/Brightop/cleanup.log`.

`dist`, `build` and `out` folders are not listed, because some projects keep real files there. Docker is not covered yet.

## Fan control

Reading the temperature and speed needs no setup. To change the speed, macOS requires administrator rights, so Brightop installs a small helper once and asks for your password through the usual macOS prompt.

- The slider covers the fan's own range, from its minimum to its maximum, so it never stops the fan. As the chip goes from 75 to 95 °C the lowest allowed speed rises to full, whatever the slider says.
- The fan goes back to automatic when Brightop quits or crashes, when the Mac sleeps, or when the temperature cannot be read.
- The helper accepts only the copy of Brightop that installed it. After an update you turn fan control on again.
- To remove it, open the gear menu and choose **Remove the fan helper…**.

**Fan control is new.** Reading works on an M1 MacBook Pro. Changing the speed has not been confirmed on a real Mac yet. M3 and newer Macs lock the fan in a way Brightop does not unlock, and a MacBook Air has no fan.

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

Brightop makes no network requests and collects nothing. Tools it runs for you, such as `pnpm store prune`, are the ones already on your Mac.

The disk scan reads folder names, sizes and dates, and which files are open. macOS asks before letting it look in Desktop, Documents and Downloads, and the scan waits for your answer. Full Disk Access is optional and adds a few folders macOS hides otherwise.

For the Claude section it reads files that Claude Code keeps on your Mac:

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
- The app is not signed with an Apple developer certificate, so macOS asks for folder access again after each update.
- With the panel closed, Brightop used about 0.2% of one CPU core on the M1 test machine.

## Contributing

Interface text is English in the source, with translations in `Resources/<language>.lproj/Localizable.strings`. To add a language, copy the `vi.lproj` folder and translate the right-hand side.

`swift run BrightopChecks` tests the scanning and deleting code on temporary folders it creates itself. `swift run BrightopChecks scan` lists what would be offered on your Mac, without deleting anything.

`Brightop.app/Contents/MacOS/Brightop --check` prints every reading, which helps in bug reports. Remove session and folder names before posting it.

## Credits

[MonitorControl](https://github.com/MonitorControl/MonitorControl) and [m1ddc](https://github.com/waydabber/m1ddc) showed that DDC works on Apple Silicon.

Brightop is an independent project, not affiliated with Anthropic or Apple. Released under the [MIT License](LICENSE).
