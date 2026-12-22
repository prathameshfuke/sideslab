#!/bin/bash
# Installs or updates SideSlab. Run with "uninstall" to remove it.
set -euo pipefail

main() {
  local base="https://github.com/prathameshfuke/sideslab/releases/latest/download"
  local dir=/Applications
  [ -w "$dir" ] || dir="$HOME/Applications"
  local app="$dir/SideSlab.app"

  if [ "${1:-}" = uninstall ]; then
    pkill -x SideSlab || true
    rm -rf "$app"
    defaults delete io.github.prathameshfuke.sideslab 2>/dev/null || true
    echo "SideSlab removed."
    return
  fi

  local major
  major="$(sw_vers -productVersion | cut -d. -f1)"
  if [ "$major" -lt 14 ]; then
    echo "SideSlab needs macOS 14 or later." >&2
    return 1
  fi

  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  echo "Downloading SideSlab..."
  curl -fsSL "$base/SideSlab.zip" -o "$tmp/SideSlab.zip"
  curl -fsSL "$base/SideSlab.zip.sha256" -o "$tmp/SideSlab.zip.sha256"
  (cd "$tmp" && shasum -a 256 -c SideSlab.zip.sha256 >/dev/null)
  ditto -x -k "$tmp/SideSlab.zip" "$tmp/out"
  codesign --verify --strict "$tmp/out/SideSlab.app"

  mkdir -p "$dir"
  pkill -x SideSlab || true
  rm -rf "$app"
  mv "$tmp/out/SideSlab.app" "$app"
  open "$app"
  echo "Installed to $app"
  echo "Move the pointer to the left screen edge and swipe right with two fingers, or press Control-Option-S."
}

# Wrapped in a function so a cut-off download never runs half a script.
main "$@"
