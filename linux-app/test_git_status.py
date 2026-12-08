import os
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import git_status
from git_status import find_repos, parse_status, repo_status, snapshot

ENV = {**os.environ, "GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@t", "GIT_COMMITTER_NAME": "t",
       "GIT_COMMITTER_EMAIL": "t@t", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"}


def git(path, *args, date=None):
    env = dict(ENV)
    if date:
        env["GIT_AUTHOR_DATE"] = env["GIT_COMMITTER_DATE"] = date
    subprocess.run(["git", "-C", str(path), *args], check=True, capture_output=True, env=env)


def commit(path, name, message, date=None):
    (path / name).write_text(message)
    git(path, "add", name)
    git(path, "commit", "-m", message, date=date)


class ParseStatusTest(unittest.TestCase):
    def test_counts_and_branch(self):
        text = ("# branch.oid abc\n# branch.head main\n# branch.upstream origin/main\n# branch.ab +2 -1\n"
                "1 M. N... 100644 100644 100644 a b src/a.py\n"
                "1 .M N... 100644 100644 100644 a b src/b.py\n"
                "1 MM N... 100644 100644 100644 a b src/c.py\n"
                "2 R. N... 100644 100644 100644 a b R100 new.py\told.py\n"
                "u UU N... 100644 100644 100644 100644 a b c conflict.py\n"
                "? notes.txt\n? tmp/\n")
        info = parse_status(text)
        self.assertEqual((info["branch"], info["upstream"], info["ahead"], info["behind"]),
                         ("main", "origin/main", 2, 1))
        self.assertEqual((info["staged"], info["unstaged"], info["untracked"], info["conflicts"]), (3, 2, 2, 1))

    def test_detached_and_empty(self):
        self.assertEqual(parse_status("# branch.head (detached)\n")["branch"], "HEAD terlepas")
        self.assertEqual(parse_status("")["branch"], "")


class RepoTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def make_repo(self, name):
        path = self.root / name
        path.mkdir()
        git(path, "init", "-q", "-b", "main")
        return path

    def test_find_repos_skips_plain_and_hidden_folders(self):
        self.make_repo("alpha")
        self.make_repo(".hidden")
        (self.root / "plain").mkdir()
        self.assertEqual([p.name for p in find_repos([self.root, self.root / "missing"])], ["alpha"])

    def test_unpushed_commits_and_reminder(self):
        remote = self.root / "remote.git"
        subprocess.run(["git", "init", "-q", "--bare", str(remote)], check=True, env=ENV)
        repo = self.make_repo("app")
        git(repo, "remote", "add", "origin", str(remote))
        commit(repo, "a.txt", "pertama")
        git(repo, "push", "-q", "origin", "main")
        old = int(time.time()) - 3600
        commit(repo, "b.txt", "belum dipush", date="@%d +0700" % old)
        (repo / "c.txt").write_text("baru")
        info = repo_status(repo)
        self.assertEqual(info["branch"], "main")
        self.assertEqual(info["unpushed"], 1)
        self.assertEqual(info["unpushed_since"], old)
        self.assertTrue(info["remind_push"])
        self.assertEqual(info["untracked"], 1)
        self.assertEqual(info["changed"], 1)
        self.assertEqual(info["last_subject"], "belum dipush")

    def test_fresh_unpushed_commit_has_no_reminder(self):
        remote = self.root / "remote.git"
        subprocess.run(["git", "init", "-q", "--bare", str(remote)], check=True, env=ENV)
        repo = self.make_repo("app")
        git(repo, "remote", "add", "origin", str(remote))
        commit(repo, "a.txt", "baru saja")
        info = repo_status(repo)
        self.assertEqual(info["unpushed"], 1)
        self.assertFalse(info["remind_push"])

    def test_repo_without_remote_never_reminds(self):
        repo = self.make_repo("lokal")
        commit(repo, "a.txt", "x", date="@1000000000 +0000")
        info = repo_status(repo)
        self.assertFalse(info["has_remote"])
        self.assertEqual(info["unpushed"], 0)
        self.assertFalse(info["remind_push"])

    def test_snapshot_picks_most_recent_repo_as_active(self):
        old = self.make_repo("lama")
        new = self.make_repo("baru")
        commit(old, "a.txt", "x")
        commit(new, "a.txt", "y")
        past = time.time() - 7200
        for path in (old / ".git").rglob("*"):
            os.utime(path, (past, past))
        data = snapshot([self.root])
        self.assertEqual(data["active"]["name"], "baru")
        self.assertEqual([r["name"] for r in data["repos"]], ["baru", "lama"])

    def test_snapshot_without_repos(self):
        self.assertEqual(snapshot([self.root]), {"active": None, "repos": []})


if __name__ == "__main__":
    unittest.main()
