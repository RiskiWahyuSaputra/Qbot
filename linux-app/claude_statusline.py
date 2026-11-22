#!/usr/bin/env python3
"""Statusline Claude Code untuk Coucou: simpan limit pemakaian ke file untuk island.

Claude Code mengirim JSON sesi ke stdin statusline setiap kali status bar
diperbarui. Untuk akun Pro/Max, JSON itu memuat `rate_limits` (setelah respons
pertama di sesi):
    {"five_hour": {"used_percentage": 23.0, "resets_at": 1794400000}, "seven_day": {...}}
Data terakhir disimpan di ~/.local/share/hermes-coucou/claude_limits.json, lalu
dibaca tab Agent. Yang dicetak ke stdout menjadi statusline di terminal.
"""
import json
import os
from pathlib import Path
import sys
import tempfile
import time


def limits_path():
    base = os.environ.get("XDG_DATA_HOME") or str(Path.home() / ".local" / "share")
    return Path(base) / "hermes-coucou" / "claude_limits.json"


def save(limits, model):
    path = limits_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    data = {"updated": int(time.time() * 1000), "model": model}
    for key in ("five_hour", "seven_day"):
        window = limits.get(key)
        if isinstance(window, dict) and window.get("used_percentage") is not None:
            data[key] = {"used_percentage": float(window["used_percentage"]),
                         "resets_at": window.get("resets_at")}
    fd, temp = tempfile.mkstemp(prefix=".claude_limits-", dir=path.parent)
    with os.fdopen(fd, "w", encoding="utf-8") as stream:
        json.dump(data, stream)
    os.replace(temp, path)


def percent(limits, key):
    window = limits.get(key)
    if isinstance(window, dict) and window.get("used_percentage") is not None:
        return "%d%%" % round(float(window["used_percentage"]))
    return None


def main():
    try:
        payload = json.load(sys.stdin)
    except (ValueError, OSError):
        payload = {}
    if not isinstance(payload, dict):
        payload = {}
    model = (payload.get("model") or {}).get("display_name") or ""
    limits = payload.get("rate_limits")
    parts = [model] if model else []
    if isinstance(limits, dict) and limits:
        try:
            save(limits, model)
        except OSError:
            pass  # statusline tetap tampil walau file tak bisa ditulis
        session, week = percent(limits, "five_hour"), percent(limits, "seven_day")
        if session:
            parts.append("sesi " + session)
        if week:
            parts.append("minggu " + week)
    print(" · ".join(parts))


if __name__ == "__main__":
    main()
