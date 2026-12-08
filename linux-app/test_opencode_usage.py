import json
import sqlite3
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from opencode_usage import usage

NOW = time.mktime((2026, 11, 25, 15, 0, 0, 0, 0, -1))
HOUR = 3600


def ms(ts):
    return int(ts * 1000)


class OpencodeUsageTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.db = Path(self.tmp.name) / "opencode.db"
        conn = sqlite3.connect(self.db)
        conn.executescript("""
            CREATE TABLE session (id TEXT PRIMARY KEY, parent_id TEXT, directory TEXT, title TEXT, model TEXT,
                tokens_input INTEGER, tokens_output INTEGER, tokens_reasoning INTEGER,
                time_updated INTEGER, time_archived INTEGER);
            CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT, time_created INTEGER, data TEXT);
        """)
        model = json.dumps({"id": "glm-free", "providerID": "opencode"})
        sessions = [
            ("s1", None, "/p/alpha", "Hari ini", model, 100, 50, 0, ms(NOW - HOUR), None),
            ("s1c", "s1", "/p/alpha", "Subagent", model, 30, 10, 0, ms(NOW - HOUR), None),
            ("s2", None, "/p/beta", "Kemarin", model, 1000, 0, 0, ms(NOW - 26 * HOUR), None),
            ("s3", None, "/p/old", "Lama", model, 5, 5, 0, ms(NOW - 30 * 24 * HOUR), None),
        ]
        conn.executemany("INSERT INTO session VALUES (?,?,?,?,?,?,?,?,?,?)", sessions)

        def msg(mid, sid, ts, inp, out, role="assistant"):
            data = {"role": role, "cost": 0.01, "tokens": {"input": inp, "output": out, "reasoning": 0,
                                                            "cache": {"read": 9999, "write": 0}}}
            return (mid, sid, ms(ts), json.dumps(data))

        conn.executemany("INSERT INTO message VALUES (?,?,?,?)", [
            msg("m1", "s1", NOW - HOUR, 100, 50),
            msg("m1u", "s1", NOW - HOUR, 0, 0, role="user"),
            msg("m2", "s1c", NOW - HOUR, 30, 10),
            msg("m3", "s2", NOW - 26 * HOUR, 1000, 0),
            msg("m4", "s3", NOW - 30 * 24 * HOUR, 5, 5),
        ])
        conn.commit()
        conn.close()

    def tearDown(self):
        self.tmp.cleanup()

    def test_missing_db(self):
        self.assertEqual(usage(Path(self.tmp.name) / "nope.db", NOW), {"missing": True})

    def test_windows_count_parent_sessions_and_skip_cache(self):
        out = usage(self.db, NOW)
        self.assertEqual(out["today"]["sessions"], 1)  # subagent ikut sesi induk
        self.assertEqual(out["today"]["tokens"], 190)
        self.assertEqual(out["week"]["sessions"], 2)
        self.assertEqual(out["week"]["tokens"], 1190)

    def test_recent_top_level_with_child_tokens(self):
        recent = usage(self.db, NOW)["recent"]
        self.assertEqual([r["id"] for r in recent], ["s1", "s2", "s3"])
        self.assertEqual(recent[0]["tokens"], 190)
        self.assertEqual(recent[0]["project"], "alpha")
        self.assertEqual(recent[0]["model"], "glm-free")


if __name__ == "__main__":
    unittest.main()
