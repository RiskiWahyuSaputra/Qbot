import subprocess
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from clipboard_history import ClipboardHistory, parse_list, paste_keys, valid_entry_id

LIST = "12\tgit push origin main\n11\t[[ binary data 20 KiB png 100x100 ]]\n10\tHalo Dunia\nrusak\n9\tgit status\n"


class FakeRun:
    def __init__(self, decode=b"isi asli\n", focused='{"app_id": "kitty"}'):
        self.calls = []
        self.decode = decode
        self.focused = focused

    def __call__(self, cmd, **kwargs):
        self.calls.append((cmd, kwargs))
        if cmd == ["cliphist", "list"]:
            return subprocess.CompletedProcess(cmd, 0, stdout=LIST.encode())
        if cmd[:2] == ["cliphist", "decode"]:
            ok = cmd[2] in ("12", "10", "9")
            return subprocess.CompletedProcess(cmd, 0 if ok else 1, stdout=self.decode if ok else b"")
        if cmd[0] == "niri":
            return subprocess.CompletedProcess(cmd, 0, stdout=self.focused)
        return subprocess.CompletedProcess(cmd, 0, stdout=b"")


class ParseTest(unittest.TestCase):
    def test_skips_binary_and_malformed(self):
        self.assertEqual([i["id"] for i in parse_list(LIST)], ["12", "10", "9"])

    def test_search_is_case_insensitive_and_limited(self):
        self.assertEqual([i["text"] for i in parse_list(LIST, "GIT")], ["git push origin main", "git status"])
        self.assertEqual(len(parse_list(LIST, "", limit=1)), 1)

    def test_ids_and_paste_keys(self):
        self.assertTrue(valid_entry_id("123"))
        for bad in ("", "1;rm", "-1", 5, None, "1" * 13):
            self.assertFalse(valid_entry_id(bad))
        self.assertIn("shift", paste_keys("kitty"))
        self.assertNotIn("shift", paste_keys("chromium"))
        self.assertNotIn("shift", paste_keys(None))


class HistoryTest(unittest.TestCase):
    def setUp(self):
        self.events = []
        self.run = FakeRun()
        self.clip = ClipboardHistory(self.events.append, run=self.run, sleep=lambda s: None)

    def test_list_emits_items(self):
        self.clip.list("halo")
        self.assertEqual(self.events[-1], {"event": "ClipboardList", "query": "halo",
                                           "items": [{"id": "10", "text": "Halo Dunia"}]})

    def test_paste_copies_exact_bytes_then_presses_terminal_shortcut(self):
        self.clip._press_paste = lambda: ClipboardHistory._press_paste(self.clip)
        self.assertEqual(self.clip.paste("12", auto_paste=False), "Tersalin")
        copy = next(c for c in self.run.calls if c[0] == ["wl-copy"])
        self.assertEqual(copy[1]["input"], b"isi asli\n")
        self.clip._press_paste()
        self.assertEqual(self.run.calls[-1][0], paste_keys("kitty"))

    def test_paste_rejects_bad_or_missing_entry(self):
        with self.assertRaises(ValueError):
            self.clip.paste("1; rm -rf ~")
        with self.assertRaises(ValueError):
            self.clip.paste("99")
        self.assertFalse(any(c[0] == ["wl-copy"] for c in self.run.calls))

    def test_delete_sends_matching_line(self):
        self.clip.delete("10")
        cmd, kwargs = self.run.calls[-1]
        self.assertEqual(cmd, ["cliphist", "delete"])
        self.assertEqual(kwargs["input"], b"10\tHalo Dunia\n")
        with self.assertRaises(ValueError):
            self.clip.delete("77")


if __name__ == "__main__":
    unittest.main()
