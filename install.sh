#!/bin/bash
# Video Subtitle Studio installer for macOS (Apple Silicon).
#
#   curl -fsSL https://jc-chao.github.io/subtitle-studio/install.sh | bash
#
# What it does:
#   1. Checks this Mac: Apple Silicon, macOS version, memory (RAM) and free storage.
#   2. Downloads the app and puts it in /Applications (or ~/Applications).
#   3. Asks whether to download the speech model now (2.5 GB). If you say no, the app downloads it later.
#   4. Opens the app.
#
# Options (after "bash -s --" when piping, e.g. "curl … | bash -s -- --yes"):
#   --yes        don't ask: install the app and download the model
#   --no-model   don't download the model (the app can do it later)
#
# Why no "chmod" is needed: piping into bash runs the script directly; it's never saved as a program.
# Why no Gatekeeper warning: files downloaded by curl aren't marked "downloaded from the internet"
# (no com.apple.quarantine attribute), so macOS opens the unsigned app normally.
set -euo pipefail

# ---- Release settings ----
REPO="jc-chao/subtitle-studio"            # public repo holding the releases
ASSET="SubtitleStudio-mac-arm64.zip"      # zip attached to each release
OLD_APP_NAMES=("Subtitle Studio.app")     # earlier names of the app, replaced on update
APP_URL="${SUBTITLE_STUDIO_APP_URL:-https://github.com/$REPO/releases/latest/download/$ASSET}"   # override: testing

# ---- Speech model (pinned to one Hugging Face commit, checked with SHA-256) ----
MODEL_REPO="mlx-community/parakeet-tdt-0.6b-v3"
MODEL_REV="ed2b7e8c15f9aaa0b5772e2efb986255eaef7e15"
MODEL_DIR="${SUBTITLE_STUDIO_MODEL_DIR:-$HOME/Library/Application Support/youtube-subtitle-studio/models/parakeet-tdt-0.6b-v3}"
MODEL_BYTES=2509044141
# file  size  sha256 ("-" = small file, size check only)
MODEL_FILES="
config.json 244093 -
model.safetensors 2508288736 05e01c7f396c298cf7d23f61da7b504adeab698f0aaeafd9c82d198625464592
tokenizer.model 360916 eacec2b0a77f336d4a2ca4a25a7047575d3c2b74de47e997f4c205126ed3135e
tokenizer.vocab 101024 -
vocab.txt 46772 -
"

# ---- Requirements (measured: model 1.3 GB loaded, ~3 GB peak while transcribing) ----
MIN_MACOS_MAJOR=14            # MLX, the speech engine, needs macOS 14 (Sonoma) or newer
MIN_RAM_GB=8                  # below this, transcription is likely to be slow or fail
RECOMMENDED_RAM_GB=16
APP_SIZE_GUESS=$((900 * 1024 * 1024))   # used if the download size can't be read
HEADROOM=$((1024 * 1024 * 1024))         # 1 GB spare for temporary audio files

# ---- Options ----
ASSUME_YES=0
MODEL_CHOICE="${SUBTITLE_STUDIO_MODEL:-}"   # yes | no | (empty: ask)
for arg in "$@"; do
  case "$arg" in
    --yes|-y) ASSUME_YES=1 ;;
    --no-model) MODEL_CHOICE=no ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

# ---- Output helpers ----
if [ -t 1 ]; then B=$'\033[1m'; G=$'\033[32m'; Y=$'\033[33m'; R=$'\033[31m'; N=$'\033[0m'; else B=; G=; Y=; R=; N=; fi
say()  { printf '%s\n' "$*"; }
section() { printf '\n%s%s%s\n' "$B" "$*" "$N"; }
ok()   { printf '  %s✓%s %s\n' "$G" "$N" "$*"; }
warn() { printf '  %s!%s %s\n' "$Y" "$N" "$*"; }
fail() { printf '\n%sError:%s %s\n' "$R" "$N" "$*" >&2; exit 1; }
gb()   { awk -v b="$1" 'BEGIN { printf "%.1f GB", b / 1000000000 }'; }  # decimal GB, as Finder shows

# Questions read from the keyboard (/dev/tty): when piped from curl, stdin is the script itself.
HAVE_TTY=0; { : </dev/tty; } 2>/dev/null && HAVE_TTY=1
ask() { # ask "Question" default(y|n) -> returns 0 for yes
  local q="$1" def="$2" ans
  if [ "$ASSUME_YES" = 1 ]; then return 0; fi
  if [ "$HAVE_TTY" = 0 ]; then [ "$def" = y ]; return; fi
  local hint="[Y/n]"; [ "$def" = n ] && hint="[y/N]"
  printf '%s %s ' "$q" "$hint" >/dev/tty
  read -r ans </dev/tty || ans=""
  ans="$(printf '%s' "$ans" | tr '[:upper:]' '[:lower:]')"
  [ -z "$ans" ] && ans="$def"
  [ "$ans" = y ] || [ "$ans" = yes ]
}

model_present() {
  [ -f "$MODEL_DIR/config.json" ] && [ -f "$MODEL_DIR/model.safetensors" ] &&
    [ "$(stat -f%z "$MODEL_DIR/model.safetensors")" = 2508288736 ]
}

# =====================================================================
section "Video Subtitle Studio installer"

section "1. Checking your Mac"
[ "$(uname -s)" = Darwin ] || fail "Video Subtitle Studio runs on macOS only."
[ "$(uname -m)" = arm64 ] || fail "Video Subtitle Studio needs a Mac with an M1 chip or newer (M1, M2, M3, M4). This Mac has an Intel processor."
ok "M-series chip (M1 or newer)"

MACOS="$(sw_vers -productVersion)"
[ "${MACOS%%.*}" -ge "$MIN_MACOS_MAJOR" ] || fail "Video Subtitle Studio needs macOS $MIN_MACOS_MAJOR or newer. This Mac has macOS $MACOS: update it in System Settings → General → Software Update."
ok "macOS $MACOS"

RAM_BYTES="$(sysctl -n hw.memsize)"
RAM_GB=$((RAM_BYTES / 1073741824))
if [ "$RAM_GB" -lt "$MIN_RAM_GB" ]; then
  warn "Memory: ${RAM_GB} GB. Video Subtitle Studio needs at least ${MIN_RAM_GB} GB; transcribing uses about 3 GB."
  ask "  Install anyway?" n || fail "Cancelled."
elif [ "$RAM_GB" -lt "$RECOMMENDED_RAM_GB" ]; then
  ok "Memory: ${RAM_GB} GB (enough; close other big apps while transcribing long videos)"
else
  ok "Memory: ${RAM_GB} GB"
fi

# Where the app goes: /Applications if we can write there without sudo.
DEST="${SUBTITLE_STUDIO_DEST:-/Applications}"; [ -w "$DEST" ] || DEST="$HOME/Applications"

# Is there a release to download? How big is it?
APP_BYTES="$(curl -fsIL "$APP_URL" 2>/dev/null | awk 'tolower($1)=="content-length:" { n=$2 } END { gsub("\r","",n); print n+0 }')" ||
  APP_BYTES=0
if [ "${APP_BYTES:-0}" -le 0 ]; then
  curl -fsIL -o /dev/null "$APP_URL" 2>/dev/null ||
    fail "Couldn't find the app download. Check your internet connection. (If you are the developer: no release has been published yet.)"
  APP_BYTES=$APP_SIZE_GUESS
fi

FREE_BYTES=$(( $(df -k "$HOME" | awk 'NR==2 { print $4 }') * 1024 ))
NEED_APP=$((APP_BYTES * 3 + HEADROOM))   # zip + unzipped app + spare
NEED_ALL=$((NEED_APP + MODEL_BYTES))
model_present && NEED_ALL=$NEED_APP

say ""
say "  Storage needed:"
say "    App                 $(gb "$((APP_BYTES * 2))")"
if model_present; then
  say "    Speech model        already downloaded"
else
  say "    Speech model        $(gb "$MODEL_BYTES")"
fi
say "    Spare for audio     $(gb "$HEADROOM")"
say "  Free on this Mac:     $(gb "$FREE_BYTES")"
[ "$FREE_BYTES" -ge "$NEED_APP" ] || fail "Not enough free storage. Free up at least $(gb "$((NEED_APP - FREE_BYTES))") and try again."
if [ "$FREE_BYTES" -ge "$NEED_ALL" ]; then ok "Enough free storage"; fi

# ---- Model: ask now, download after the app ----
DO_MODEL=0
if model_present; then
  DO_MODEL=0
elif [ "$MODEL_CHOICE" = no ]; then
  DO_MODEL=0
elif [ "$FREE_BYTES" -lt "$NEED_ALL" ]; then
  warn "Not enough free storage for the speech model ($(gb "$MODEL_BYTES")) as well. The app will ask for it later."
elif [ "$MODEL_CHOICE" = yes ]; then
  DO_MODEL=1
else
  section "2. Speech model"
  say "  Video Subtitle Studio turns speech into text on your Mac with a speech model (Parakeet, by NVIDIA)."
  say "  It's a one-time download of $(gb "$MODEL_BYTES"). You can also do it later from the app."
  if [ "$HAVE_TTY" = 0 ] && [ "$ASSUME_YES" = 0 ]; then
    say "  (No keyboard available, so skipping it: the app will download it on first use.)"
  elif ask "  Download the speech model now?" y; then
    DO_MODEL=1
  fi
fi

# ---- App ----
section "3. Installing the app"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
say "  Downloading Video Subtitle Studio…"
curl -fL --progress-bar --retry 3 "$APP_URL" -o "$TMP/$ASSET" || fail "Download failed. Check your internet connection and try again."
ditto -x -k "$TMP/$ASSET" "$TMP/unzipped"
# The .app inside the zip (its name has changed between releases, so don't hard-code it).
APP_NAME=""
for f in "$TMP/unzipped"/*.app; do [ -d "$f" ] && APP_NAME="$(basename "$f")" && break; done
[ -n "$APP_NAME" ] || fail "The download didn't contain the app."

# Replace the installed copy, under its current or an earlier name.
for name in "$APP_NAME" "${OLD_APP_NAMES[@]}"; do
  if [ -d "$DEST/$name" ]; then
    osascript -e "quit app \"${name%.app}\"" >/dev/null 2>&1 || true
    sleep 1
    rm -rf "${DEST:?}/$name"
  fi
done
mkdir -p "$DEST"
mv "$TMP/unzipped/$APP_NAME" "$DEST/"
APP="$DEST/$APP_NAME"
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true
# Apple Silicon only runs signed code. Releases are signed "ad-hoc"; if the signature is missing or broken,
# sign it here (ad-hoc signing is local, free, and needs no Apple account).
codesign --verify --deep "$APP" >/dev/null 2>&1 || codesign --force --deep --sign - "$APP" >/dev/null 2>&1 ||
  warn "Couldn't sign the app. If it doesn't open, run: codesign --force --deep --sign - \"$APP\""
ok "Installed to $APP"

# ---- Model download ----
if [ "$DO_MODEL" = 1 ]; then
  section "4. Downloading the speech model ($(gb "$MODEL_BYTES"))"
  # Downloads into a .partial folder first; running the installer again resumes an interrupted download.
  PART="$MODEL_DIR.partial"
  mkdir -p "$PART"
  while read -r name size sha; do
    [ -n "$name" ] || continue
    f="$PART/$name"
    have=0; [ -f "$f" ] && have="$(stat -f%z "$f")"
    [ "$have" -gt "$size" ] && { rm -f "$f"; have=0; }   # bigger than expected: start this file again
    if [ "$have" != "$size" ]; then
      say "  ${name}"
      curl -fL --progress-bar --retry 5 --retry-delay 3 -C - \
        "https://huggingface.co/$MODEL_REPO/resolve/$MODEL_REV/$name" -o "$f" ||
        fail "The model download was interrupted. Run the installer again to resume."
      [ "$(stat -f%z "$f")" = "$size" ] || { rm -f "$f"; fail "${name} didn't download completely. Run the installer again."; }
    fi
    # Always check large files, including ones left from an earlier, interrupted run.
    if [ "$sha" != "-" ]; then
      say "  Checking ${name}…"
      [ "$(shasum -a 256 "$f" | awk '{ print $1 }')" = "$sha" ] ||
        { rm -f "$f"; fail "${name} is damaged (checksum mismatch). Run the installer again to download it fresh."; }
    fi
  done <<< "$MODEL_FILES"
  rm -rf "$MODEL_DIR"
  mv "$PART" "$MODEL_DIR"
  ok "Speech model ready"
elif model_present; then
  ok "Speech model already downloaded"
fi

# ---- Done ----
section "Done!"
say "  Requirements while running: about 3 GB of free memory when transcribing, and enough storage for the"
say "  subtitle files (small) plus temporary audio (about 2 MB per minute of video)."
if ! model_present; then
  say "  The speech model isn't downloaded yet: the app will offer to download it (Settings → Download model)."
fi
say ""
say "  Video Subtitle Studio is installed in ${DEST}."
say "  To open it any time:"
say "    • Spotlight: press ⌘ Space, type \"Video Subtitle Studio\", press Return"
say "    • Finder: open ${DEST}, double-click Video Subtitle Studio"
say "    • Terminal: copy and run this line:"
say "        open \"$APP\""
say "  Tip: while it's open, right-click its icon in the Dock → Options → Keep in Dock."
say ""
if [ -n "${SUBTITLE_STUDIO_NO_OPEN:-}" ]; then   # testing: install only
  say "  Installed (not opened, as asked)."
else
  say "  Opening it now. Sign in with Google to start: your first video each week is free."
  open "$APP"
fi
