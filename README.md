<img src="docs/logo.png" width="112" alt="SideSlab logo">

# SideSlab

A small black notch that slides out of the edge of your Mac's screen when you swipe, and stays hidden the rest of the time.

**[Download SideSlab for Mac](https://github.com/prathameshfuke/sideslab/releases/latest/download/SideSlab.dmg)** (macOS 14 or later)

## Install

1. Open the downloaded file and drag SideSlab to Applications.
2. Open SideSlab from Applications. The first time, macOS says it can't verify the app. Click **Done**.
3. Go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**.

You only do steps 2 and 3 once per download. macOS asks because SideSlab isn't registered with Apple's paid developer program.

## Use

- **Open:** move the pointer to the left edge of the screen and swipe right with two fingers, or press Control-Option-S.
- **Close:** swipe back, press Esc or click anywhere else.
- **Switch tabs:** click them, press 1 to 5, or use the arrow keys after opening with the shortcut.
- **Settings:** click the gear to change the shortcut, screen side, animation, tabs and alerts.

| Tab | What it shows |
|---|---|
| Claude | Usage limits, tokens used today, and which Claude Code agents are working or waiting for you |
| GitHub | Builds with failed logs, pull requests to review, work you haven't pushed, and local dev servers |
| Day | Your next meeting from Apple's Calendar, a focus timer, a quick note and keep awake |
| Music | Controls for Spotify's Mac app and Apple Music |
| Clipboard | Text you copied recently |

You can hide any tab you don't need. On the right side of the screen, the swipe can clash with Notification Center.

## Connect things

- **Claude limits** need Claude Code. Click **Turn on** in the Claude tab to add a status line to its settings, which are backed up first. The numbers update when Claude Code replies in a terminal.
- **GitHub** needs the [gh tool](https://cli.github.com), signed in with `gh auth login`.
- **Meetings** come from any account you've added to Apple's Calendar.

## Privacy

There's no SideSlab account, server or tracking. The app contacts GitHub for your builds and reviews, and for updates when you check. Your GitHub login is only held in memory, and so is your clipboard history, which is off until you turn it on.

## For developers

Swift and SwiftUI, with no third-party packages in the app. GitHub Actions runs the tests, draws the icon and builds the disk image. Push a `v*` tag to publish a release.

To install or update from Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/prathameshfuke/sideslab/main/install.sh | bash
```

To uninstall, turn off **Show usage limits** in Settings first if you use it, then:

```bash
curl -fsSL https://raw.githubusercontent.com/prathameshfuke/sideslab/main/install.sh | bash -s uninstall
```

MIT license.
