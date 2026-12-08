"""Riwayat clipboard untuk popup QBot (Mod+Alt+V).

Sumbernya cliphist, yang sudah diisi `wl-paste --watch` milik iNiR: QBot tidak
memasang perekam kedua, jadi tidak ada entri ganda. Memilih entri menyalinnya
kembali ke clipboard lalu menekan pintasan paste di jendela yang fokus.
"""
import json
import subprocess
import threading
import time

MAX_ITEMS = 60
MAX_PREVIEW = 300
# Terminal memakai Ctrl+Shift+V; aplikasi lain Ctrl+V.
TERMINALS = {"kitty", "foot", "footclient", "alacritty", "org.wezfurlong.wezterm", "com.mitchellh.ghostty",
             "org.kde.konsole", "konsole", "org.gnome.ptyxis", "org.gnome.console", "xterm"}
PASTE_DELAY = 0.25   # beri waktu popup menutup supaya fokus kembali ke jendela asal


def valid_entry_id(value):
    return isinstance(value, str) and value.isdigit() and len(value) <= 12


def parse_list(output, query="", limit=MAX_ITEMS):
    """Keluaran `cliphist list` (id<TAB>pratinjau, terbaru di atas) → [{id, text}]."""
    needle = (query or "").strip().lower()
    items = []
    for line in output.splitlines():
        entry_id, sep, preview = line.partition("\t")
        if not sep or not entry_id.isdigit():
            continue
        if preview.startswith("[[ binary data"):
            continue   # gambar: popup ini khusus teks
        if needle and needle not in preview.lower():
            continue
        items.append({"id": entry_id, "text": preview[:MAX_PREVIEW]})
        if len(items) >= limit:
            break
    return items


def paste_keys(app_id):
    if (app_id or "").lower() in TERMINALS:
        return ["wtype", "-M", "ctrl", "-M", "shift", "v", "-m", "shift", "-m", "ctrl"]
    return ["wtype", "-M", "ctrl", "v", "-m", "ctrl"]


class ClipboardHistory:
    def __init__(self, emit, run=subprocess.run, sleep=time.sleep):
        self.emit = emit
        self.run = run
        self.sleep = sleep

    def list(self, query=""):
        if query is not None and not isinstance(query, str):
            raise ValueError("Kata kunci tidak valid")
        result = self.run(["cliphist", "list"], capture_output=True, timeout=5)
        text = result.stdout.decode("utf-8", "replace") if result.returncode == 0 else ""
        items = parse_list(text, query or "")
        self.emit({"event": "ClipboardList", "query": query or "", "items": items})
        return "%d entri" % len(items)

    def _decode(self, entry_id):
        if not valid_entry_id(entry_id):
            raise ValueError("Entri clipboard tidak valid")
        result = self.run(["cliphist", "decode", entry_id], capture_output=True, timeout=5)
        if result.returncode != 0:
            raise ValueError("Entri clipboard tidak ditemukan")
        return result.stdout

    def _focused_app(self):
        try:
            result = self.run(["niri", "msg", "-j", "focused-window"], capture_output=True, text=True, timeout=2)
            return (json.loads(result.stdout or "null") or {}).get("app_id", "")
        except (OSError, subprocess.SubprocessError, ValueError, AttributeError):
            return ""

    def paste(self, entry_id, auto_paste=True):
        data = self._decode(entry_id)
        # wl-copy tetap hidup di latar untuk melayani clipboard: jangan tunggu pipanya.
        self.run(["wl-copy"], input=data, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5)
        if auto_paste:
            threading.Thread(target=self._press_paste, daemon=True).start()
            return "Ditempel"
        return "Tersalin"

    def _press_paste(self):
        self.sleep(PASTE_DELAY)
        try:
            self.run(paste_keys(self._focused_app()), capture_output=True, timeout=3)
        except (OSError, subprocess.SubprocessError):
            pass   # tetap tersalin; pengguna bisa paste manual

    def delete(self, entry_id):
        if not valid_entry_id(entry_id):
            raise ValueError("Entri clipboard tidak valid")
        result = self.run(["cliphist", "list"], capture_output=True, timeout=5)
        line = next((l for l in result.stdout.decode("utf-8", "replace").splitlines()
                     if l.split("\t", 1)[0] == entry_id), None)
        if line is None:
            raise ValueError("Entri clipboard tidak ditemukan")
        self.run(["cliphist", "delete"], input=(line + "\n").encode("utf-8"), capture_output=True, timeout=5)
        return "Dihapus"
