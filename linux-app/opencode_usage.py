#!/usr/bin/env python3
"""Ringkasan pemakaian OpenCode untuk tab Agent, dibaca dari opencode.db.

OpenCode tidak punya rate limit seperti Claude, jadi yang ditampilkan adalah
jumlah sesi dan token (input + output + reasoning; cache tidak dihitung) untuk
hari ini dan 7 hari terakhir, plus beberapa sesi terbaru. Database dibuka
read-only supaya OpenCode yang sedang jalan tidak terganggu.

Keluaran (stdout, satu baris JSON):
    {"today": {"sessions", "tokens", "cost"}, "week": {...},
     "recent": [{"title", "project", "model", "tokens", "updated"}], "updated"}
Bila database belum ada: {"missing": true}.
"""
import json
import os
from pathlib import Path
import sqlite3
import sys
import time

TOKENS = ("coalesce(json_extract(data, '$.tokens.input'), 0)"
          " + coalesce(json_extract(data, '$.tokens.output'), 0)"
          " + coalesce(json_extract(data, '$.tokens.reasoning'), 0)")


def db_path():
    base = os.environ.get("XDG_DATA_HOME") or str(Path.home() / ".local" / "share")
    return Path(base) / "opencode" / "opencode.db"


def start_of_today_ms(now):
    local = time.localtime(now)
    return int(time.mktime((local.tm_year, local.tm_mon, local.tm_mday, 0, 0, 0, 0, 0, -1)) * 1000)


def window(conn, since_ms):
    # Sesi dihitung bila ada balasan asisten di jendela itu; subagent ikut sesi induknya.
    tokens, cost = conn.execute(
        "SELECT coalesce(sum(" + TOKENS + "), 0), coalesce(sum(json_extract(data, '$.cost')), 0)"
        " FROM message WHERE time_created >= ? AND json_extract(data, '$.role') = 'assistant'",
        (since_ms,)).fetchone()
    sessions = conn.execute(
        "SELECT count(DISTINCT coalesce(s.parent_id, s.id)) FROM message m JOIN session s ON s.id = m.session_id"
        " WHERE m.time_created >= ? AND json_extract(m.data, '$.role') = 'assistant'",
        (since_ms,)).fetchone()[0]
    return {"sessions": int(sessions), "tokens": int(tokens), "cost": round(float(cost), 4)}


def model_name(raw):
    try:
        data = json.loads(raw or "")
    except ValueError:
        return raw or ""
    return data.get("id", "") if isinstance(data, dict) else ""


def recent(conn, limit):
    rows = conn.execute(
        "SELECT s.id, s.title, s.directory, s.model, s.time_updated,"
        " (SELECT coalesce(sum(t.tokens_input + t.tokens_output + t.tokens_reasoning), 0)"
        "  FROM session t WHERE t.id = s.id OR t.parent_id = s.id)"
        " FROM session s WHERE s.parent_id IS NULL AND s.time_archived IS NULL"
        " ORDER BY s.time_updated DESC LIMIT ?", (limit,)).fetchall()
    return [{"id": sid, "title": title, "project": Path(directory).name or directory,
             "model": model_name(model), "updated": updated, "tokens": int(tokens)}
            for sid, title, directory, model, updated, tokens in rows]


def usage(path, now=None):
    now = time.time() if now is None else now
    if not path.exists():
        return {"missing": True}
    conn = sqlite3.connect("file:%s?mode=ro" % path, uri=True, timeout=2)
    try:
        return {"updated": int(now * 1000),
                "today": window(conn, start_of_today_ms(now)),
                "week": window(conn, int((now - 7 * 86400) * 1000)),
                "recent": recent(conn, 4)}
    finally:
        conn.close()


def main():
    try:
        out = usage(db_path())
    except sqlite3.Error as err:
        out = {"error": str(err)}
    json.dump(out, sys.stdout)
    sys.stdout.write("\n")


if __name__ == "__main__":
    main()
