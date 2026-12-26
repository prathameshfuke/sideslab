<p align="center">
  <img src="docs/hero.svg" alt="SideSlab sliding out of the edge of the screen, showing Claude usage and agents">
</p>

<h1 align="center"><img src="docs/logo.png" width="72" alt=""><br>SideSlab</h1>

<p align="center">
  A small black notch for your Mac that shows which Claude agents need you, which builds broke and what's next in your day.<br>
  It's also a launcher, clipboard history and window manager. Swipe it out from the edge of the screen, and it hides again when you're done.
</p>

<p align="center">
  <a href="https://github.com/prathameshfuke/sideslab/releases/latest/download/SideSlab.dmg"><b>Download for Mac</b></a>
  &nbsp;·&nbsp; <a href="https://sideslab.vercel.app">Website</a>
  &nbsp;·&nbsp; <a href="#install">Install</a>
  &nbsp;·&nbsp; <a href="#set-it-up">Set it up</a>
  &nbsp;·&nbsp; <a href="#if-something-isnt-working">Help</a>
</p>

<p align="center">
  <a href="https://github.com/prathameshfuke/sideslab/actions/workflows/build.yml"><img src="https://img.shields.io/github/actions/workflow/status/prathameshfuke/sideslab/build.yml?branch=main&style=flat-square&label=build&labelColor=000&color=555" alt="Build status"></a>
  <a href="https://github.com/prathameshfuke/sideslab/releases/latest"><img src="https://img.shields.io/github/v/release/prathameshfuke/sideslab?style=flat-square&labelColor=000&color=555" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-555?style=flat-square&labelColor=000" alt="macOS 14 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-555?style=flat-square&labelColor=000" alt="MIT license"></a>
</p>

## What's inside

<img src="docs/tabs.svg" alt="Six of the tabs: a live push, pull requests, your day, music, clipboard history and your Mac">

**Claude**
- 5-hour and weekly limits, for more than one account
- Which Claude Code agents are working, idle or waiting for you, and what they're asking
- Allow or deny what an agent wants to do, with the exact command in front of you
- Slides out by itself for a few seconds when an agent needs you, and tells you when one finishes
- Warns you when you're on pace to run out before a limit resets
- Tokens used today

**GitHub**
- Your latest push, live: every job, the step it's on and the time left
- An alert when your push passes or fails, with buttons to re-run the failed jobs or cancel
- Recent builds for your repos and the ones you contribute to, with the log when one fails
- Open pull requests grouped by status: needs your review, merge conflicts, checks failing, changes requested, ready to merge, approved, waiting, drafts
- Alerts when a pull request gets conflicts, needs your review or is ready to merge
- Issues assigned to you
- Your notifications
- Local repos with conflicts, uncommitted or unpushed work

**Day**
- Your next meeting, with a Join button for video calls
- A focus timer, a quick note, and a switch that keeps your Mac awake

**Music**
- Play, skip, seek, shuffle and repeat for Spotify's Mac app and Apple Music, with cover art from Spotify

**Clipboard**
- Text, links, colors, images and files you copied recently. Click to copy one again, or right-click to pin it

**Shelf**
- Drag files to the edge of the screen to park them, then drag them out wherever you need them, or AirDrop them all

**Mac**
- CPU, GPU, memory, chip temperature, battery, power and free disk space, and the apps using the most
- Dev servers that are running, with a Stop button

**Find**

<img src="docs/find.svg" alt="Find, showing an app search, a currency sum and window moves">

- Press <kbd>Control</kbd> <kbd>Option</kbd> <kbd>F</kbd> and type to open apps, files, settings, repos, pull requests, agents, shortcuts and scripts
- Lists inside it: clipboard history, emoji and symbols, open windows, the current app's menus, file contents, your schedule, contacts, notes and running processes
- Answers as you type: `15% of 80`, `10 km in miles`, `100 usd in inr`, `5pm london in tokyo`, `days until 31 mar`
- `define` followed by a word, and `remind me to` followed by anything
- Snippets that expand as you type a keyword in any app, and links that take a search. Import both from Raycast
- Press <kbd>Command</kbd> <kbd>K</kbd> on anything for more actions, or to pin it, name it or give it a shortcut
- Move and resize windows, copy text from the screen, pick a color, and control sound, Wi-Fi and power

It's a native app of a few megabytes that uses about 30 MB of memory.

## Install

1. [Download SideSlab](https://github.com/prathameshfuke/sideslab/releases/latest/download/SideSlab.dmg), open the file and drag SideSlab to Applications.
2. Open it. macOS says it can't verify the app, so click **Done**.
3. Go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**.

macOS asks because SideSlab isn't registered with Apple's paid developer program.

After that, SideSlab updates itself. It looks for a new version once a day, checks that it's signed with the same key, and restarts when you've been away for 5 minutes. You can turn this off or update right away in **Settings > General**. Version 0.5.0 and older can't do this, so download the new version once.

**Prefer Terminal?** This installs or updates SideSlab, and checks the download before opening it:

```bash
curl -fsSL https://raw.githubusercontent.com/prathameshfuke/sideslab/main/install.sh | bash
```

## Use it

| To do this | Do this |
|---|---|
| Open | Move the pointer to the left edge of the screen and swipe right with two fingers, or press <kbd>Control</kbd> <kbd>Option</kbd> <kbd>S</kbd> |
| Close | Swipe back, press <kbd>Esc</kbd> or click anywhere else |
| Switch tabs | Click a tab. If you opened it with the shortcut, <kbd>1</kbd> to <kbd>8</kbd> and the arrow keys work too. While typing, hold <kbd>Command</kbd> with the number |
| Search | Press <kbd>Control</kbd> <kbd>Option</kbd> <kbd>F</kbd>, pick with the arrow keys and press <kbd>Return</kbd>. <kbd>Command</kbd> <kbd>Return</kbd> does the second action, such as Show in Finder. <kbd>Esc</kbd> goes back a step |
| Change settings | Click the gear |

In Settings you can record your own shortcut, move the notch to any side of the screen, adjust the swipe and animation, hide tabs, and choose your alerts. SideSlab stays quiet while your microphone is in use or another app is in full screen.

## Set it up

Every connection is optional. Connect only what you use.

| For | You need |
|---|---|
| Claude | [Claude Code](https://code.claude.com/docs), signed in. To see a second account, add it in **Settings > Claude** |
| Approvals | Turn on **Settings > Claude > Allow or deny from SideSlab**. Claude's own prompt keeps working, and whichever you answer first counts |
| GitHub | The [gh tool](https://cli.github.com), signed in with `gh auth login`. If you have several accounts, pick one in **Settings > GitHub** |
| Meetings | An account in Apple's Calendar app, such as Google, Outlook or iCloud. Then click **Connect** in the Day tab |
| Music | [Spotify's Mac app](https://www.spotify.com/download/mac/) or Apple Music |
| Clipboard | Click **Turn on** in the Clipboard tab |
| Moving windows, pasting from Find and expanding snippets | Allow Accessibility access in **Settings > Find** |
| Your own scripts | Run **Open Scripts folder** in Find and put executable files there. Raycast script commands work if they take no arguments |

## If something isn't working

<details>
<summary><b>The swipe does nothing</b></summary>

Start with the pointer touching the edge, near the middle of the screen. If you use more than one display, the edge between two displays doesn't work. The shortcut always opens it, and you can raise the swipe sensitivity in Settings.
</details>

<details>
<summary><b>The swipe opens Notification Center</b></summary>

macOS uses the same swipe on the right side. Choose another side in Settings, or use the shortcut.
</details>

<details>
<summary><b>GitHub isn't connected</b></summary>

Run `gh auth status` in Terminal. If you're signed out, run `gh auth login`, then click **Try again** in the GitHub tab.
</details>

<details>
<summary><b>An agent is missing, or an old one is listed</b></summary>

Sessions idle for 3 hours, and questions older than a day, move under **Show older**. SideSlab can't tell when you've finished an agent's work yourself, so its question can stay for up to a day.
</details>

<details>
<summary><b>Spotify doesn't show up</b></summary>

It has to be the Mac app, because Spotify's web player can't be controlled. If macOS asked for permission and you declined, allow it under **System Settings > Privacy & Security > Automation**.
</details>

## Privacy

SideSlab has no account, server or tracking.

- **It contacts** GitHub for your builds, pull requests, notifications and updates, and Spotify for cover art. Claude usage comes from asking Claude Code on your Mac.
- **Approvals** are off until you turn them on, which adds a hook to `~/.claude/settings.json`. Turning them off removes it, so do that before you uninstall. Requests stay on your Mac, and nothing is ever approved without your click.
- **It only changes things on GitHub** when you click to re-run or cancel a build. Your GitHub login is held in memory and never saved.
- **Extra Claude accounts** are signed in and stored by Claude Code itself.
- **Find** searches on your Mac. What you type only leaves it when you pick a web search. Currency sums download the day's rates from frankfurter.dev, without the amount. Snippets are saved as plain text, so don't keep passwords in them.
- **Clipboard history** is off until you turn it on. It stays in memory, clears when you quit, and skips what password managers mark as private. Text you pin is saved as plain text.
- **Snippet keywords** are off until you turn them on. SideSlab then watches your typing for them, keeps only the last few letters, and never saves or sends them.

## Build it

It's Swift and SwiftUI, with no third-party packages. GitHub Actions runs the tests, draws the icon and builds the disk image, so you don't need Xcode to contribute: push a branch and download the app from its run. Releases are signed with one key, so macOS remembers what you allowed after an update. Builds from forks aren't, so it asks again each time.

| Folder | What's there |
|---|---|
| `Sources/SideSlab` | The app |
| `Tests` | Tests, run with `swift test` |
| `Packaging` | Code that draws the icon, disk image and README graphics |

Push a tag such as `v1.2.3` to publish a release.

## Uninstall

Remove any extra Claude accounts in Settings first, then run:

```bash
curl -fsSL https://raw.githubusercontent.com/prathameshfuke/sideslab/main/install.sh | bash -s uninstall
```

## License

[MIT](LICENSE)
