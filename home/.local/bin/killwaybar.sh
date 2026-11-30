#!/usr/bin/env bash

CONFIG="$HOME/.config/walltheme/generated/waybar-config.jsonc"
STYLE="$HOME/.config/waybar/style.css"

pkill -x waybar 2>/dev/null || true
waybar -c "$CONFIG" -s "$STYLE" >/dev/null 2>&1 &
