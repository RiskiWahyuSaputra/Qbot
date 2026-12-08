import os
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from git_ops import GitOps, parse_status

ENV = {"GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@t", "GIT_COMMITTER_NAME": "t",
       "GIT_COMMITTER_EMAIL": "t@t", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"}


def git(path, *args):
    return subprocess.run(["git", "-C", str(path), *args], check=True, capture_output=True, text=True,
                          env={**os.environ, **ENV}).stdout


class ParseTest(unittest.TestCase):
    def test_parse_v2_z(self):
        raw = "\0".join([
            "# branch.oid abc", "# branch.head fitur", "# branch.upstream origin/fitur", "# branch.ab +2 -0",
            "1 M. N... 100644 100644 100644 a b src/a b.py",
            "1 .D N... 100644 100644 000000 a b hapus.txt",
            "2 R. N... 100644 100644 100644 a b R100 baru.py", "lama.py",
            "u UU N... 100644 100644 100644 100644 a b c konflik.py",
            "? catatan.md", ""])
        info = parse_status(raw)
        self.assertEqual((info["branch"], info["upstream"], info["ahead"], info["behind"]), ("fitur", "origin/fitur", 2, 0))
        self.assertEqual([(f["path"], f["kind"], f["staged"]) for f in info["files"]],
                         [("src/a b.py", "ubah", True), ("hapus.txt", "hapus", False), ("baru.py", "rename", True),
                          ("konflik.py", "konflik", False), ("catatan.md", "baru", False)])
        self.assertTrue(info["files"][3]["conflict"])


class OpsTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        root = Path(self.tmp.name)
        self.remote = root / "remote.git"
        subprocess.run(["git", "init", "-q", "--bare", "-b", "main", str(self.remote)], check=True)
        self.projects = root / "projects"
        self.projects.mkdir()
        self.repo = self.projects / "app"
        self.repo.mkdir()
        git(self.repo, "init", "-q", "-b", "main")
        for key, value in (("user.name", "t"), ("user.email", "t@t")):
            git(self.repo, "config", key, value)
        git(self.repo, "remote", "add", "origin", str(self.remote))
        (self.repo / "a.txt").write_text("satu\n")
        git(self.repo, "add", "a.txt")
        git(self.repo, "commit", "-qm", "awal")
        git(self.repo, "push", "-qu", "origin", "main")
        self.events = []
        self.gh_calls = []
        self.ops = GitOps(self.events.append, roots=[self.projects], run=self.fake_run,
                          llm=lambda messages: iter(["menambahkan ", "b.txt"]))
        self.path = str(self.repo)

    def tearDown(self):
        self.tmp.cleanup()

    def fake_run(self, cmd, **kwargs):
        if cmd[0] == "gh":
            self.gh_calls.append(cmd)
            return subprocess.CompletedProcess(cmd, 0, stdout="https://github.com/u/app/pull/7\n", stderr="")
        return subprocess.run(cmd, **kwargs)

    def do(self, method, *args):
        start = len(self.events)
        getattr(self.ops, method)(*args)
        deadline = time.time() + 20
        while time.time() < deadline:
            done = [e for e in self.events[start:] if e["event"] == "GitState"]
            if done:
                return next((e for e in self.events[start:] if e["event"] == "GitResult"), None), done[-1]
            time.sleep(0.02)
        self.fail("tidak ada GitState")

    def test_add_commit_push_flow(self):
        (self.repo / "b.txt").write_text("dua\n")
        (self.repo / "a.txt").write_text("satu diubah\n")
        result, state = self.do("stage", self.path, ["b.txt"], True)
        self.assertTrue(result["ok"], result)
        self.assertEqual({f["path"]: f["staged"] for f in state["files"]}, {"a.txt": False, "b.txt": True})
        result, state = self.do("commit", self.path, "menambahkan b")
        self.assertTrue(result["ok"], result)
        self.assertIn("menambahkan b", result["message"])
        self.assertEqual(state["ahead"], 1)
        self.assertEqual([f["path"] for f in state["files"]], ["a.txt"])   # a.txt tidak ikut
        result, state = self.do("push", self.path)
        self.assertTrue(result["ok"], result)
        self.assertEqual(state["ahead"], 0)
        self.assertIn("menambahkan b", git(self.remote, "log", "-1", "--format=%s"))

    def test_commit_all_and_empty_commit(self):
        result, _ = self.do("commit", self.path, "kosong")
        self.assertFalse(result["ok"])
        (self.repo / "c.txt").write_text("x")
        result, state = self.do("commit", self.path, "semua", True)
        self.assertTrue(result["ok"], result)
        self.assertEqual(state["files"], [])

    def test_new_branch_push_sets_upstream_and_pr(self):
        result, state = self.do("switch", self.path, "fitur-x", True)
        self.assertTrue(result["ok"], result)
        self.assertEqual(state["branch"], "fitur-x")
        (self.repo / "d.txt").write_text("x")
        self.do("commit", self.path, "fitur", True)
        result, state = self.do("pull_request", self.path, "main", "Fitur X", "isi")
        self.assertTrue(result["ok"], result)
        self.assertEqual(result["url"], "https://github.com/u/app/pull/7")
        self.assertEqual(state["upstream"], "origin/fitur-x")   # otomatis di-push dulu
        self.assertEqual(self.gh_calls[0][:7], ["gh", "pr", "create", "--base", "main", "--head", "fitur-x"])

    def test_pr_from_base_branch_is_refused(self):
        result, _ = self.do("pull_request", self.path, "main", "Judul", "")
        self.assertFalse(result["ok"])
        self.assertEqual(self.gh_calls, [])

    def test_merge_conflict_then_abort(self):
        self.do("switch", self.path, "lain", True)
        (self.repo / "a.txt").write_text("versi lain\n")
        self.do("commit", self.path, "lain", True)
        self.do("switch", self.path, "main")
        (self.repo / "a.txt").write_text("versi main\n")
        self.do("commit", self.path, "main", True)
        result, state = self.do("merge", self.path, "lain")
        self.assertFalse(result["ok"])
        self.assertIn("Konflik di 1 file", result["message"])
        self.assertTrue(state["merging"])
        result, state = self.do("merge_abort", self.path)
        self.assertTrue(result["ok"], result)
        self.assertFalse(state["merging"])

    def test_clean_merge(self):
        self.do("switch", self.path, "fitur", True)
        (self.repo / "e.txt").write_text("x")
        self.do("commit", self.path, "e", True)
        self.do("switch", self.path, "main")
        result, state = self.do("merge", self.path, "fitur")
        self.assertTrue(result["ok"], result)
        self.assertEqual(state["ahead"], 1)

    def test_validation(self):
        with self.assertRaises(ValueError):
            self.ops.state("/etc")
        with self.assertRaises(ValueError):
            self.ops.commit(self.path, "  ")
        result, _ = self.do("stage", self.path, ["../../etc/passwd"], True)
        self.assertFalse(result["ok"])
        for bad in ("-x", "a..b", "nama spasi", ""):
            result, _ = self.do("switch", self.path, bad, True)
            self.assertFalse(result["ok"], bad)
        result, _ = self.do("merge", self.path, "--abort")
        self.assertFalse(result["ok"])

    def test_suggest_streams_message(self):
        (self.repo / "b.txt").write_text("dua\n")
        result, _ = self.do("suggest", self.path)
        self.assertTrue(result["ok"], result)
        text = "".join(e["text"] for e in self.events if e["event"] == "GitMessage")
        self.assertEqual(text, "menambahkan b.txt")

    def test_list_repos(self):
        self.ops.list_repos()
        self.assertEqual(self.events[-1]["repos"], [{"name": "app", "path": self.path}])


if __name__ == "__main__":
    unittest.main()
