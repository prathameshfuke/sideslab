# SideSlab

A small black notch for developers that slides out of any edge of your Mac's screen and stays hidden the rest of the time.

**Status: early preview.** The swipe, animation, tabs and side picker are in place. The tab contents are next.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/prathameshfuke/sideslab/main/install.sh | bash
```

Needs macOS 14 or later. You don't need Xcode; GitHub Actions builds the app.

SideSlab isn't notarized by Apple, so a copy downloaded in a browser is blocked at first launch. The command above checks the download against its published checksum before installing it.

## Use

- **Open:** move the pointer to the screen edge and swipe inward with two fingers, or press Control-Option-S.
- **Close:** swipe back, press Escape, or click anywhere else.
- **Change side, open at login, quit:** use the "…" button in the notch.

On the right side, the swipe can clash with Notification Center.

## Planned tabs

| Tab | Contents |
|---|---|
| Claude | Usage limits, tokens today, running agents |
| GitHub | Builds, failed logs, reviews, unpushed work, ports |
| Day | Next meeting, focus timer, quick note, keep awake |
| Music | Spotify and Apple Music controls |
| Clipboard | Recent text |

## Uninstall

```bash
curl -fsSL https://raw.githubusercontent.com/prathameshfuke/sideslab/main/install.sh | bash -s uninstall
```

## Develop

Swift and SwiftUI, with no third-party packages. Push a branch and GitHub Actions tests and builds it. Push a `v*` tag to publish a release.

## License

MIT
