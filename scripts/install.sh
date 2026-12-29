#!/bin/bash
# Installs or updates Topnook from its latest GitHub release.
# No admin password. An older Topnook goes to the Trash. Your notes and settings stay.
set -euo pipefail

# Everything is in a function, so a download of this script that gets cut off does nothing.
main() {
  local repo="m7mdwb/topnook" app="Topnook.app" id="io.github.m7mdwb.topnook"

  [ "$(uname -s)" = "Darwin" ] || fail "it only runs on a Mac."
  [ "$(uname -m)" = "arm64" ] || fail "it needs a Mac with an Apple chip (M1 or newer)."
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || fail "it needs macOS 14 or newer."

  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
  local base="${TOPNOOK_FROM:-https://github.com/$repo/releases/latest/download}"
  echo "Downloading Topnook..."
  curl -fsSL "$base/Topnook.zip" -o "$work/Topnook.zip" || fail "the download didn't work. Check your internet connection."
  curl -fsSL "$base/Topnook.zip.sha256" -o "$work/Topnook.zip.sha256" || fail "the checksum file is missing."
  ( cd "$work" && shasum -a 256 -c Topnook.zip.sha256 >/dev/null 2>&1 ) || fail "the download is damaged. Try again."

  ditto -x -k "$work/Topnook.zip" "$work/new"
  [ -d "$work/new/$app" ] || fail "the download doesn't hold the app."
  codesign --verify --deep --strict "$work/new/$app" 2>/dev/null || fail "the app's signature is broken."
  [ "$(defaults read "$work/new/$app/Contents/Info" CFBundleIdentifier)" = "$id" ] || fail "this isn't Topnook."

  # An update goes where Topnook already is, so there's never a second copy.
  local target="/Applications"
  if [ ! -d "$target/$app" ] && { [ -d "$HOME/Applications/$app" ] || [ ! -w "$target" ]; }; then
    target="$HOME/Applications"
    mkdir -p "$target"
  fi

  if pgrep -x Topnook >/dev/null; then
    osascript -e "tell application id \"$id\" to quit" >/dev/null 2>&1 || true
    for _ in $(seq 20); do pgrep -x Topnook >/dev/null || break; sleep 0.5; done
    if pgrep -x Topnook >/dev/null; then fail "the old Topnook is still open. Quit it and try again."; fi
  fi

  # The new copy is complete before the old one moves, and the old one comes back if the swap fails.
  local fresh="$target/.Topnook-new-$$.app" old="$target/.Topnook-old-$$.app"
  if ! ditto "$work/new/$app" "$fresh"; then rm -rf "$fresh"; fail "there was no room or no permission to write to $target."; fi
  if [ -d "$target/$app" ] && ! mv "$target/$app" "$old"; then
    rm -rf "$fresh"
    fail "macOS didn't allow replacing the old copy. Allow your terminal in System Settings > Privacy & Security > App Management, then try again."
  fi
  if ! mv "$fresh" "$target/$app"; then
    if [ -d "$old" ]; then mv "$old" "$target/$app"; fi
    rm -rf "$fresh"
    fail "the new copy couldn't be put in place, so the old one was put back."
  fi
  if [ -d "$old" ]; then
    # Some terminals may not touch the Trash. The old copy is only the app, never your notes.
    mv "$old" "$HOME/.Trash/Topnook $(date +%Y-%m-%d-%H%M%S).app" 2>/dev/null || rm -rf "$old"
  fi

  open "$target/$app"
  echo "Topnook is installed in $target. It's open now: look at the notch at the top of your screen."
}

fail() { echo "Topnook was not installed: $1" >&2; exit 1; }

main "$@"
