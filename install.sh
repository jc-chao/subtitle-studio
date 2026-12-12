#!/bin/bash
# Subtitle Studio installer for macOS (Apple Silicon).
# Usage: curl -fsSL https://jc-chao.github.io/subtitle-studio/install.sh | bash
set -euo pipefail

# ---- Edit these before publishing ----
REPO="jc-chao/subtitle-studio"          # the public repo holding the releases
ASSET="SubtitleStudio-mac-arm64.zip"              # the zip attached to each release
APP_NAME="Subtitle Studio.app"                    # the .app inside the zip
# --------------------------------------

URL="https://github.com/$REPO/releases/latest/download/$ASSET"
DEST="/Applications"

say() { printf '\033[1m%s\033[0m\n' "$*"; }
fail() { printf '\033[31mError: %s\033[0m\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || fail "Subtitle Studio runs on macOS only."
[ "$(uname -m)" = "arm64" ] || fail "Subtitle Studio needs a Mac with Apple Silicon (M1 or newer)."

# Use ~/Applications if /Applications isn't writable without sudo.
[ -w "$DEST" ] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

say "Downloading Subtitle Studio…"
curl -fL --progress-bar "$URL" -o "$TMP/$ASSET" || fail "Download failed. Check your internet connection and try again."

say "Installing to $DEST…"
ditto -x -k "$TMP/$ASSET" "$TMP/unzipped"
[ -d "$TMP/unzipped/$APP_NAME" ] || fail "The download didn't contain $APP_NAME."

if [ -d "$DEST/$APP_NAME" ]; then
  osascript -e 'quit app "Subtitle Studio"' >/dev/null 2>&1 || true
  rm -rf "$DEST/$APP_NAME"
fi
mv "$TMP/unzipped/$APP_NAME" "$DEST/"
# curl downloads aren't quarantined, but clear the flag in case the zip carried one.
xattr -dr com.apple.quarantine "$DEST/$APP_NAME" 2>/dev/null || true

say "Done! Opening Subtitle Studio…"
say "On first launch, sign in with Google; the app then downloads the speech model (about 2.5 GB)."
open "$DEST/$APP_NAME"
