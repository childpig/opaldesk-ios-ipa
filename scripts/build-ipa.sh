#!/usr/bin/env bash
# Build an unsigned OpalDesk iOS IPA on Linux / WSL2 via xtool.
# Usage: bash scripts/build-ipa.sh [/path/to/Xcode_27.1.xip]
set -euo pipefail

XIP_PATH="${1:-${XIP_PATH:-}}"
mkdir -p "$HOME/.local/bin"
export PATH="$HOME/.local/bin:$PATH"

if [[ "$(uname -s)" != "Linux" ]]; then
  echo "ERROR: Run this script inside WSL2 (Ubuntu), not Windows PowerShell / Git Bash." >&2
  exit 1
fi

echo "==> [1/5] Checking prerequisites"
if ! command -v swift >/dev/null 2>&1; then
  echo "ERROR: Swift 6.4 is not installed. See https://swift.org/install/linux" >&2
  exit 1
fi
echo "    Swift: $(swift --version | head -1)"

sudo apt-get update -qq
sudo apt-get install -y -qq zip usbmuxd libfuse2 || sudo apt-get install -y -qq zip usbmuxd libfuse2t64

echo "==> [2/5] Installing xtool"
if ! command -v xtool >/dev/null 2>&1; then
  arch="$(uname -m)"
  curl -fL "https://github.com/xtool-org/xtool/releases/latest/download/xtool-${arch}.AppImage" \
    -o "$HOME/.local/bin/xtool"
  chmod +x "$HOME/.local/bin/xtool"
fi
xtool --version

echo "==> [3/5] Preparing Darwin SDK"
if swift sdk list | grep -qi '^darwin'; then
  echo "    Darwin SDK already installed, skipping."
else
  if [[ -z "$XIP_PATH" ]]; then
    for candidate in "$HOME/Downloads/Xcode_27.1.xip" "$HOME/Downloads/Xcode.xip"; do
      if [[ -f "$candidate" ]]; then
        XIP_PATH="$candidate"
        break
      fi
    done
  fi
  if [[ -z "$XIP_PATH" || ! -f "$XIP_PATH" ]]; then
    echo "ERROR: Xcode.xip not found." >&2
    echo "Download Xcode 27.1 with a free Apple ID from:" >&2
    echo "  https://developer.apple.com/download/all/?q=Xcode" >&2
    echo "Then run: bash scripts/build-ipa.sh /path/to/Xcode_27.1.xip" >&2
    exit 1
  fi
  echo "    Installing SDK from $XIP_PATH (may take several minutes)..."
  xtool sdk install "$XIP_PATH" --slim
fi
swift sdk list

echo "==> [4/5] Building unsigned IPA"
xtool dev build --ipa

echo "==> [5/5] Result"
found="$(find . -maxdepth 3 -name '*.ipa' -type f -print -quit)"
if [[ -n "$found" ]]; then
  echo "    IPA: $(realpath "$found") ($(du -h "$found" | cut -f1))"
else
  echo "WARNING: No .ipa found. Check xtool output above." >&2
  exit 1
fi
