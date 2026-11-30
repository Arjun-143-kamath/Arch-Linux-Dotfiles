#!/usr/bin/env python3
"""Render a wallpaper-themed monthly calendar for Waybar's custom module."""

from __future__ import annotations

import argparse
import calendar
import json
import re
from datetime import date, datetime, timedelta
from pathlib import Path

WALLTHEME_FILE = Path.home() / ".config/walltheme/current.json"
STATE_FILE = Path.home() / ".local/state/waybar-calendar/month-offset"
FALLBACK_COLORS = {
    "foreground": "#c8d0cc",
    "muted": "#8a9ea0",
    "accent": "#4a6b6f",
    "accent_secondary": "#d0a85c",
}


def safe_color(theme: dict, key: str) -> str:
    value = theme.get(key, FALLBACK_COLORS[key])
    if isinstance(value, str) and re.fullmatch(r"#[0-9a-fA-F]{6}", value):
        return value
    return FALLBACK_COLORS[key]


def load_colors() -> dict[str, str]:
    try:
        theme = json.loads(WALLTHEME_FILE.read_text(encoding="utf-8"))
        if not isinstance(theme, dict):
            theme = {}
    except (OSError, json.JSONDecodeError):
        theme = {}
    return {key: safe_color(theme, key) for key in FALLBACK_COLORS}


def read_month_offset() -> int:
    try:
        value = int(STATE_FILE.read_text(encoding="utf-8").strip())
    except (OSError, ValueError):
        return 0
    return max(-1200, min(1200, value))


def write_month_offset(value: int) -> None:
    STATE_FILE.parent.mkdir(parents=True, exist_ok=True)
    temporary = STATE_FILE.with_suffix(".tmp")
    temporary.write_text(
        f"{max(-1200, min(1200, value))}\n",
        encoding="utf-8",
    )
    temporary.replace(STATE_FILE)


def pango(text: str, color: str, *, bold: bool = False, underline: bool = False) -> str:
    content = text
    if underline:
        content = f"<u>{content}</u>"
    if bold:
        content = f"<b>{content}</b>"
    return f'<span foreground="{color}">{content}</span>'


def shifted_month(today: date, offset: int) -> tuple[int, int]:
    month_index = today.year * 12 + today.month - 1 + offset
    year, month_zero_based = divmod(month_index, 12)
    return year, month_zero_based + 1


def render_calendar(today: date, offset: int, colors: dict[str, str]) -> str:
    year, month = shifted_month(today, offset)
    month_calendar = calendar.Calendar(firstweekday=calendar.SUNDAY)
    weeks = month_calendar.monthdayscalendar(year, month)

    title = pango(
        f"{calendar.month_name[month]} {year}",
        colors["foreground"],
        bold=True,
    )
    weekday_labels = ("Su", "Mo", "Tu", "We", "Th", "Fr", "Sa")
    weekday_cells = [
        pango(
            f"{label:>2}",
            colors["accent_secondary"] if column in (0, 6) else colors["muted"],
            bold=True,
        )
        for column, label in enumerate(weekday_labels)
    ]
    header = " ".join(weekday_cells) + "  " + pango(
        "Wk",
        colors["muted"],
        bold=True,
    )

    first_day = date(year, month, 1)
    first_week_start = first_day - timedelta(days=(first_day.weekday() + 1) % 7)
    rows: list[str] = []

    for row_index, week in enumerate(weeks):
        cells: list[str] = []
        for column, day_number in enumerate(week):
            if day_number == 0:
                cells.append("  ")
                continue

            current = date(year, month, day_number)
            if offset == 0 and current == today:
                cells.append(
                    pango(
                        f"{day_number:2d}",
                        colors["accent"],
                        bold=True,
                        underline=True,
                    )
                )
            elif column in (0, 6):
                cells.append(pango(f"{day_number:2d}", colors["accent_secondary"]))
            else:
                cells.append(pango(f"{day_number:2d}", colors["foreground"]))

        week_start = first_week_start + timedelta(weeks=row_index)
        week_number = week_start.strftime("%U")
        rows.append(
            " ".join(cells)
            + "  "
            + pango(week_number, colors["muted"])
        )

    return "<tt>" + "\r".join([title, header, *rows]) + "</tt>"


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--shift",
        type=int,
        help="move the displayed calendar by this many months",
    )
    parser.add_argument(
        "--reset",
        action="store_true",
        help="return the calendar to the current month",
    )
    args = parser.parse_args()

    if args.reset:
        write_month_offset(0)
        return
    if args.shift is not None:
        write_month_offset(read_month_offset() + args.shift)
        return

    now = datetime.now().astimezone()
    today = now.date()
    offset = read_month_offset()
    colors = load_colors()

    output = {
        "text": f"  {now:%A, %d %B %Y}",
        "tooltip": render_calendar(today, offset, colors),
    }
    print(json.dumps(output, ensure_ascii=False))


if __name__ == "__main__":
    main()
