#!/usr/bin/env bash

set -Eeuo pipefail

echo
echo "========== SYSTEM PACKAGE UPDATES =========="

sudo pacman -Syu
yay -Syu

echo
echo "========== FLATPAK UPDATES =========="

flatpak update

echo
echo "========== APPIMAGE UPDATES =========="

SCRIPT_PATH="$(readlink -f -- "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(dirname -- "$SCRIPT_PATH")"
APPIMAGE_UPDATER="$SCRIPT_DIR/update-appimages.sh"

if [[ ! -x "$APPIMAGE_UPDATER" ]]; then
    echo "ERROR: AppImage updater not found or not executable:"
    echo "$APPIMAGE_UPDATER" >&2
    exit 1
fi

"$APPIMAGE_UPDATER" --apply

echo
echo "========== ALL UPDATES COMPLETED =========="
