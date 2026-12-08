"""Status git untuk tab Kerja → Git: repo yang terakhir disentuh dianggap project aktif.

Semua perintah git memakai --no-optional-locks supaya membaca status tidak ikut
memperbarui index (yang akan membuat repo itu tampak "aktif" terus).
"""
import os
import subprocess
import time
from pathlib import Path

ROOTS = [Path.home() / "Projects", Path.home() / "Projects/project-web"]
MAX_REPOS = 8
# Commit yang belum di-push lebih lama dari ini memunculkan pengingat.
UNPUSHED_REMIND_SECONDS = 30 * 60


def find_repos(roots=None):
    """Folder anak langsung dari setiap root yang berisi .git (tanpa rekursi dalam)."""
    repos = []
    seen = set()
    for root in roots or ROOTS:
        try:
            children = sorted(Path(root).iterdir())
        except OSError:
            continue
        for child in children:
            if child.name.startswith(".") or not (child / ".git").is_dir():
                continue
            real = os.path.realpath(child)
            if real not in seen:
                seen.add(real)
                repos.append(child)
    return repos


def activity(path):
    """Waktu terakhir repo disentuh: add/commit/checkout/fetch/pull."""
    newest = 0.0
    for name in ("index", "logs/HEAD", "FETCH_HEAD", "HEAD"):
        try:
            newest = max(newest, (path / ".git" / name).stat().st_mtime)
        except OSError:
            pass
    return newest


def _git(path, *args, timeout=3):
    result = subprocess.run(["git", "--no-optional-locks", "-C", str(path), *args],
                            stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=timeout)
    return result.stdout if result.returncode == 0 else ""


def parse_status(text):
    """Keluaran `git status --porcelain=v2 --branch` → ringkasan."""
    info = {"branch": "", "upstream": "", "ahead": 0, "behind": 0,
            "staged": 0, "unstaged": 0, "untracked": 0, "conflicts": 0}
    for line in text.splitlines():
        if line.startswith("# branch.head "):
            info["branch"] = line[len("# branch.head "):]
        elif line.startswith("# branch.upstream "):
            info["upstream"] = line[len("# branch.upstream "):]
        elif line.startswith("# branch.ab "):
            for part in line.split()[2:]:
                try:
                    if part.startswith("+"):
                        info["ahead"] = int(part[1:])
                    elif part.startswith("-"):
                        info["behind"] = int(part[1:])
                except ValueError:
                    pass
        elif line.startswith(("1 ", "2 ")):
            xy = line.split(" ", 2)[1]
            if len(xy) == 2:
                if xy[0] != ".":
                    info["staged"] += 1
                if xy[1] != ".":
                    info["unstaged"] += 1
        elif line.startswith("u "):
            info["conflicts"] += 1
        elif line.startswith("? "):
            info["untracked"] += 1
    if info["branch"] == "(detached)":
        info["branch"] = "HEAD terlepas"
    return info


def repo_status(path, now=None):
    now = time.time() if now is None else now
    info = parse_status(_git(path, "status", "--porcelain=v2", "--branch"))
    info.update(name=path.name, path=str(path), changed=info["staged"] + info["unstaged"]
                + info["untracked"] + info["conflicts"], activity=activity(path),
                has_remote=bool(_git(path, "remote").strip()), unpushed=0, unpushed_since=0,
                last_subject="", last_time=0)
    last = _git(path, "log", "-1", "--format=%ct%x09%s").strip()
    if "\t" in last:
        stamp, subject = last.split("\t", 1)
        info["last_time"] = int(stamp) if stamp.isdigit() else 0
        info["last_subject"] = subject[:80]
    if info["has_remote"]:
        # Commit yang belum ada di remote mana pun; berlaku juga untuk branch tanpa upstream.
        stamps = [int(s) for s in _git(path, "log", "HEAD", "--not", "--remotes", "--format=%ct").split()
                  if s.isdigit()]
        info["unpushed"] = len(stamps)
        info["unpushed_since"] = min(stamps) if stamps else 0
    info["remind_push"] = bool(info["unpushed"] and now - info["unpushed_since"] >= UNPUSHED_REMIND_SECONDS)
    return info


def snapshot(roots=None, now=None):
    """Repo aktif + repo lain yang paling baru disentuh."""
    repos = sorted(find_repos(roots), key=activity, reverse=True)[:MAX_REPOS]
    items = []
    for path in repos:
        try:
            items.append(repo_status(path, now))
        except (OSError, subprocess.SubprocessError):
            continue
    return {"active": items[0] if items else None, "repos": items}
