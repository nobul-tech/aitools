#!/usr/bin/env python3
"""test-ait-harvest.py -- unit tests for scripts/ait-harvest.py (harvest + archive).

Purpose: Verify the fixes for the gaps in reference/artifact-harvesting.md:
  G1  scratch dir names are used verbatim: a dir whose name is longer than
      10 characters is harvested itself, and never resolves to the live
      session's dir through .scratch/.current-session.
  G2  harness bookkeeping (.harvested, .intelligence-last-check, events.jsonl,
      dotfiles) is never harvested; a second harvest copies only new or
      changed files; a legacy timestamp-only marker is honored.
  G3  archive files left uncommitted are committed by catch-up, and an archive
      commit never sweeps in other staged dotprofile work; a stale
      .git/index.lock is reported and does not block a stale-lock steal.
  G5  a transcript that grew is re-archived; subagent copies are named after
      their own files; a subagent already archived under a legacy positional
      name is not copied again.
  G6  .scratch/.current-session is cleared only when it names the harvested dir.
  #188 a git add that runs past the deadline (a large backlog, reproduced with
      real git and a slow clean filter) leaves no .git/index.lock: git is sent
      SIGTERM on POSIX and left to finish on Windows, never killed; pending
      archives are added in bounded batches; a spent budget or a timeout is
      warned with the count still pending; a harvester killed or interrupted
      mid-add leaves no lock either; pending deletions and renames never
      fail a batch; no push while a git left running may hold the index.
  #189 one archive per session: a session archived again on a later date
      reuses its existing archive (newest content, one copy), even when its
      new date's name is taken by another session; a different session that
      shares the 8-character id prefix is never overwritten; an empty
      archive is reused.
Also: catch-up skips the current session (full or legacy name) and live dirs;
Grok Build's nested subagent layout (<dir>/subagents/<id>/<id>.jsonl) is
archived with the parent session, the nested file winning over a flat copy.

Isolation: HOME and USERPROFILE point at a temp dir for the whole run (the
harvester's log and lock land there); every project and dotprofile is a temp
git repo. Nothing touches the real ~/.aitools, ~/.claude or any repo.

Usage: python3 tests/harvest/test-ait-harvest.py   (python on Windows)
Exit: 0 all tests pass, 1 any failure or no test ran.
Safe to re-run. Platform: macOS, Windows, Linux (stdlib only; needs git).
"""

from __future__ import annotations

import importlib.util
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from types import ModuleType

REPO_ROOT = Path(__file__).resolve().parents[2]
# AIT_HARVEST_PY_OVERRIDE: run the suite against another copy of the helper
# (e.g. the pre-fix version, to confirm a test reproduces its bug).
AIT_HARVEST_PY = Path(os.environ.get("AIT_HARVEST_PY_OVERRIDE")
                      or REPO_ROOT / "scripts" / "ait-harvest.py")

# ignore_cleanup_errors: on Windows git makes .git/objects files read-only, so
# removing the temp tree at exit can fail; that must not fail the suite.
_TMP = tempfile.TemporaryDirectory(prefix="aith-test-", ignore_cleanup_errors=True)
TMP = Path(_TMP.name)
TMP_HOME = TMP / "home"
TMP_HOME.mkdir()
os.environ["HOME"] = str(TMP_HOME)
os.environ["USERPROFILE"] = str(TMP_HOME)
for _k, _v in (("GIT_AUTHOR_NAME", "test"), ("GIT_AUTHOR_EMAIL", "test@example.invalid"),
               ("GIT_COMMITTER_NAME", "test"), ("GIT_COMMITTER_EMAIL", "test@example.invalid")):
    os.environ[_k] = _v
os.environ["GIT_CONFIG_NOSYSTEM"] = "1"

SID = "e99e5ef9-938e-4b85-a190-7f315ec84648"
# Older than the 30-minute liveness window AND always on a prior UTC date
# (not today), so any fixture mutation that forgets to restore mtime fails
# deterministically at every hour of the day instead of only 00:00Z-02:00Z.
OLD = time.time() - 26 * 3600


def load_ait_harvest() -> ModuleType:
    """Import scripts/ait-harvest.py (hyphenated name) as a module."""
    spec = importlib.util.spec_from_file_location("ait_harvest", AIT_HARVEST_PY)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"cannot load {AIT_HARVEST_PY}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


ah = load_ait_harvest()


def git(repo: Path, *args: str) -> str:
    out = subprocess.run(["git", "-C", str(repo), *args],
                         capture_output=True, text=True, check=True)
    return out.stdout


def make_repo(name: str) -> Path:
    """A fresh git repo per call (a new temp dir, never a removed and reused
    one: on Windows .git/objects files are read-only and rmtree fails)."""
    repo = Path(tempfile.mkdtemp(prefix=f"{name}-", dir=TMP))
    git(repo, "init", "-q")
    return repo


def write(p: Path, text: str, mtime: float | None = OLD) -> Path:
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(text, encoding="utf-8")
    if mtime is not None:
        os.utime(p, (mtime, mtime))
    return p


def age_dir(d: Path) -> None:
    """Make a scratch dir and its files look idle (older than the live window)."""
    for p in [d, *d.iterdir()]:
        os.utime(p, (OLD, OLD))


def make_dotprofile(name: str) -> Path:
    """A temp dotprofile repo with one commit."""
    dot = make_repo(name)
    write(dot / "README.md", "dotprofile\n")
    git(dot, "add", "README.md")
    git(dot, "commit", "-q", "-m", "init")
    return dot


def slow_git_add(dot: Path, seconds: int) -> None:
    """Make real git slow while it holds .git/index.lock: a clean filter that
    sleeps runs for every file `git add` stages under sessions/. This stands
    in for a large backlog (git hashes every file with the lock held). The
    attributes go in .git/info, so no tracked file changes."""
    git(dot, "config", "filter.slow.clean", f"sleep {seconds}; cat")
    write(dot / ".git" / "info" / "attributes", "sessions/** filter=slow\n", mtime=None)


def harvest_log() -> str:
    """The harvester's log in the isolated HOME ("" before the first line)."""
    p = TMP_HOME / ".aitools" / "logs" / "ait-harvest.log"
    return p.read_text(encoding="utf-8") if p.exists() else ""


def wait_for_left_git() -> None:
    """Wait for git processes the harvester left running after a timeout
    (the Windows path). A no-op on POSIX and on the pre-fix helper."""
    wait = getattr(ah, "wait_for_abandoned_git", None)
    if wait is not None:
        wait(60)


def wait_until_gone(p: Path, seconds: float) -> bool:
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if not p.exists():
            return True
        time.sleep(0.1)
    return not p.exists()


def wait_until_exists(p: Path, seconds: float) -> bool:
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if p.exists():
            return True
        time.sleep(0.05)
    return p.exists()


def git_rc(repo: Path, *args: str) -> int:
    return subprocess.run(["git", "-C", str(repo), *args],
                          capture_output=True, text=True).returncode


# Runs commit_pending_archives in its own process, so a test can kill or
# interrupt the harvester while git add is running.
DRIVER = (
    "import importlib.util, sys, time\n"
    "from pathlib import Path\n"
    "spec = importlib.util.spec_from_file_location('ait_harvest', sys.argv[1])\n"
    "m = importlib.util.module_from_spec(spec)\n"
    "spec.loader.exec_module(m)\n"
    "m.commit_pending_archives(Path(sys.argv[2]), time.monotonic() + 120)\n"
)


class ScratchNames(unittest.TestCase):
    """G1, G6 and own-session handling."""

    def setUp(self) -> None:
        self.proj = make_repo("proj-names")
        self.scratch = self.proj / ".scratch"
        self.live = self.scratch / f"session-{SID}"
        self.live.mkdir(parents=True)
        (self.scratch / ".current-session").write_text(str(self.live), encoding="utf-8")
        self.orphan = self.scratch / "session-s3maverify99"
        write(self.orphan / "blob-compare.sh", "echo hi\n")
        age_dir(self.orphan)

    def test_long_name_dir_harvested_and_live_dir_untouched(self) -> None:
        n, _ = ah._catchup_harvest(str(self.proj), SID, time.monotonic() + 30)
        self.assertEqual(n, 1)
        harvested = sorted(p.name for p in (self.proj / "harvesting").iterdir())
        self.assertIn(f"{ah.today_utc()}_session-s3maverify99_blob-compare.sh", harvested)
        self.assertTrue((self.orphan / ".harvested").exists())
        self.assertFalse((self.live / ".harvested").exists(), "live dir must not be marked")
        self.assertTrue((self.scratch / ".current-session").exists(), "live pointer must survive")

    def test_resolve_full_then_legacy_then_none(self) -> None:
        self.assertEqual(ah.resolve_session_dir(self.scratch, SID), self.live)
        other = "abcdef1234-5678-90ab-cdef-000000000001"
        legacy = self.scratch / "session-abcdef1234"
        legacy.mkdir()
        self.assertEqual(ah.resolve_session_dir(self.scratch, other), legacy)
        self.assertIsNone(ah.resolve_session_dir(self.scratch, "ffffffffff-nope"),
                          "a known id never falls back to the pointer")
        self.assertEqual(ah.resolve_session_dir(self.scratch, None), self.live)

    def test_own_session_skipped_full_and_legacy(self) -> None:
        write(self.live / "work.sh", "echo live\n")
        age_dir(self.live)
        legacy_own = self.scratch / f"session-{SID[:10]}"
        write(legacy_own / "old.sh", "echo old\n")
        age_dir(legacy_own)
        ah._catchup_harvest(str(self.proj), SID, time.monotonic() + 30)
        self.assertFalse((self.live / ".harvested").exists())
        self.assertFalse((legacy_own / ".harvested").exists())

    def test_live_dir_skipped(self) -> None:
        busy = self.scratch / "session-delegate1"
        write(busy / "wip.py", "print(1)\n", mtime=None)  # modified just now
        ah._catchup_harvest(str(self.proj), SID, time.monotonic() + 30)
        self.assertFalse((busy / ".harvested").exists())

    def test_pointer_cleared_only_for_own_dir(self) -> None:
        ah.harvest_scratch(str(self.proj), None, project_root=self.proj, session_dir=self.orphan)
        self.assertTrue((self.scratch / ".current-session").exists())
        write(self.live / "x.sh", "echo x\n")
        ah.harvest_scratch(str(self.proj), SID, project_root=self.proj)
        self.assertFalse((self.scratch / ".current-session").exists())


class ReHarvest(unittest.TestCase):
    """G2: bookkeeping is never harvested; only new or changed files are."""

    def setUp(self) -> None:
        self.proj = make_repo("proj-reharvest")
        self.sd = self.proj / ".scratch" / f"session-{SID}"
        write(self.sd / "tool.sh", "echo 1\n")
        write(self.sd / "events.jsonl", "{}\n")
        write(self.sd / ".intelligence-last-check", "2026-10-31T00:00:00Z\n")
        write(self.sd / ".hidden-note", "x\n")
        self.hdir = self.proj / "harvesting"

    def harvested(self) -> list[str]:
        return sorted(p.name for p in self.hdir.iterdir() if p.name != "harvest-manifest.json")

    def test_bookkeeping_never_harvested(self) -> None:
        n = ah.harvest_scratch(str(self.proj), SID, project_root=self.proj)
        self.assertEqual(n, 1)
        self.assertEqual(self.harvested(), [f"{ah.today_utc()}_session-{SID}_tool.sh"])

    def test_second_harvest_copies_only_new_or_changed(self) -> None:
        ah.harvest_scratch(str(self.proj), SID, project_root=self.proj)
        self.assertEqual(ah.harvest_scratch(str(self.proj), SID, project_root=self.proj), 0)
        self.assertEqual(len(self.harvested()), 1)
        self.assertEqual(ah.pending_scratch_files(self.sd), [])
        write(self.sd / "new.py", "print(2)\n")
        write(self.sd / "tool.sh", "echo changed\n", mtime=OLD + 60)
        self.assertEqual(ah.harvest_scratch(str(self.proj), SID, project_root=self.proj), 2)
        self.assertEqual(len(self.harvested()), 3)
        record = json.loads((self.sd / ".harvested").read_text(encoding="utf-8"))
        self.assertEqual(sorted(record["files"]), ["new.py", "tool.sh"])

    def test_legacy_marker_honored(self) -> None:
        marker = write(self.sd / ".harvested", "2026-10-01T00:00:00Z\n", mtime=OLD + 10)
        self.assertTrue(marker.exists())
        write(self.sd / "after.sh", "echo after\n", mtime=OLD + 20)
        n = ah.harvest_scratch(str(self.proj), SID, project_root=self.proj)
        self.assertEqual(n, 1, "only the file modified after the legacy marker")
        self.assertEqual(self.harvested(), [f"{ah.today_utc()}_session-{SID}_after.sh"])
        self.assertEqual(ah.harvest_scratch(str(self.proj), SID, project_root=self.proj), 0)

    def test_handoff_routed_with_full_name(self) -> None:
        write(self.sd / "handoff-notes.md", "# handoff\n")
        ah.harvest_scratch(str(self.proj), SID, project_root=self.proj)
        routed = list((self.proj / ".aitools" / "channel" / "handoffs").iterdir())
        self.assertEqual([p.name for p in routed],
                         [f"{ah.today_utc()}_session-{SID}_handoff-notes.md"])


class Archive(unittest.TestCase):
    """G3 and G5."""

    def setUp(self) -> None:
        self.dot = make_repo("dotprofile")
        write(self.dot / "README.md", "dotprofile\n")
        git(self.dot, "add", "README.md")
        git(self.dot, "commit", "-q", "-m", "init")
        self.tdir = TMP_HOME / ".claude" / "projects" / "-tmp-proj"
        if self.tdir.exists():
            shutil.rmtree(self.tdir)
        self.transcript = write(self.tdir / f"{SID}.jsonl",
                                json.dumps({"cwd": str(TMP / "gone-project")}) + "\n")
        self.subdir = self.tdir / SID / "subagents"

    def committed(self) -> list[str]:
        return sorted(git(self.dot, "ls-files", "sessions").split())

    def test_grown_transcript_and_new_subagents_archived(self) -> None:
        write(self.subdir / "agent-bbb.jsonl", '{"a":1}\n')
        self.assertTrue(ah.archive_claude_session(self.transcript, None, None,
                                                  user_repo=self.dot, deadline=time.monotonic() + 30))
        date = ah.transcript_date(self.transcript)
        p8 = SID[:8]
        self.assertIn(f"sessions/gone-project/{date}_{p8}_agent-bbb.jsonl", self.committed())
        # Not grown: nothing to do.
        self.assertFalse(ah.archive_claude_session(self.transcript, None, None,
                                                   user_repo=self.dot, deadline=time.monotonic() + 30))
        # Grown, with a new subagent that sorts first (positional names would shift).
        with open(self.transcript, "a", encoding="utf-8") as f:
            f.write(json.dumps({"more": True}) + "\n")
        os.utime(self.transcript, (OLD, OLD))
        write(self.subdir / "agent-aaa.jsonl", '{"a":2}\n')
        self.assertTrue(ah.archive_claude_session(self.transcript, None, None,
                                                  user_repo=self.dot, deadline=time.monotonic() + 30))
        archived = (self.dot / "sessions" / "gone-project" / f"{date}_{p8}.jsonl").read_text(encoding="utf-8")
        self.assertIn('"more": true', archived)
        self.assertIn(f"sessions/gone-project/{date}_{p8}_agent-aaa.jsonl", self.committed())

    def test_legacy_positional_subagent_not_duplicated(self) -> None:
        date = ah.transcript_date(self.transcript)
        p8 = SID[:8]
        write(self.subdir / "agent-ccc.jsonl", '{"c":1}\n')
        legacy = self.dot / "sessions" / "gone-project" / f"{date}_{p8}_subagent-1.jsonl"
        write(legacy, '{"c":1}\n')
        ah.archive_claude_session(self.transcript, None, None,
                                  user_repo=self.dot, deadline=time.monotonic() + 30)
        self.assertFalse((legacy.parent / f"{date}_{p8}_agent-ccc.jsonl").exists())

    def test_claude_code_layouts_unchanged(self) -> None:
        date = ah.transcript_date(self.transcript)
        p8 = SID[:8]
        write(self.subdir / "agent-eee.jsonl", '{"e":1}\n')
        write(self.tdir / "subagents" / "agent-fff.jsonl", '{"f":1}\n')
        dest = self.dot / "sessions" / "gone-project"
        dest.mkdir(parents=True)
        self.assertEqual(ah._archive_subagents(self.transcript, SID, dest, date, p8),
                         [f"{date}_{p8}_agent-eee.jsonl", f"{date}_{p8}_agent-fff.jsonl"])
        self.assertEqual(ah._archive_subagents(self.transcript, SID, dest, date, p8), [])

    def test_pending_archives_committed_without_other_staged_work(self) -> None:
        write(self.dot / "sessions" / "p" / "2026-10-29_aaaaaaaa.jsonl", "{}\n")
        write(self.dot / "notes.md", "user work in progress\n")
        git(self.dot, "add", "notes.md")
        n = ah.commit_pending_archives(self.dot, time.monotonic() + 30)
        self.assertEqual(n, 1)
        self.assertIn("sessions/p/2026-10-29_aaaaaaaa.jsonl", self.committed())
        head_files = git(self.dot, "show", "--name-only", "--format=", "HEAD").split()
        self.assertNotIn("notes.md", head_files, "other staged work must not be committed")
        self.assertIn("A  notes.md", git(self.dot, "status", "--porcelain"))

    def test_stale_index_lock_reported_and_not_blocking_steal(self) -> None:
        lock = write(self.dot / ".git" / "index.lock", "", mtime=OLD)
        buf = io.StringIO()
        with redirect_stdout(buf):
            ah._report_stale_index_lock(self.dot)
        self.assertIn("dotprofile git index is locked", buf.getvalue())
        self.assertFalse(ah.HarvestLock(self.dot)._dotprofile_index_locked())
        os.utime(lock, None)  # fresh lock: a live git may own it
        self.assertTrue(ah.HarvestLock(self.dot)._dotprofile_index_locked())
        buf = io.StringIO()
        with redirect_stdout(buf):
            ah._report_stale_index_lock(self.dot)
        self.assertEqual(buf.getvalue(), "")
        self.assertTrue(lock.exists(), "the tool never deletes index.lock")
        lock.unlink()


class IndexLockSafety(unittest.TestCase):
    """#188: catch-up never leaves .git/index.lock behind in the dotprofile."""

    def setUp(self) -> None:
        self.dot = make_dotprofile("dotprofile-lock")
        self.lock = self.dot / ".git" / "index.lock"
        self.sessions = self.dot / "sessions" / "p"

    def pending(self, n: int, text: str = "{}\n") -> list[Path]:
        return [write(self.sessions / f"2026-10-{10 + i:02d}_{i:08d}.jsonl", text) for i in range(n)]

    def archive_commits(self) -> int:
        return int(git(self.dot, "rev-list", "--count", "HEAD").strip()) - 1

    def test_timed_out_add_leaves_no_lock_and_repo_usable(self) -> None:
        self.pending(1)
        slow_git_add(self.dot, 8)
        before = len(harvest_log())
        start = time.monotonic()
        n = ah.commit_pending_archives(self.dot, time.monotonic() + 4)
        elapsed = time.monotonic() - start
        self.assertEqual(n, 0)
        self.assertLess(elapsed, 12, "the add is stopped near the deadline, not waited out")
        wait_for_left_git()
        self.assertFalse(self.lock.exists(), "a timed-out git add must not leave index.lock")
        self.assertEqual(git_rc(self.dot, "status"), 0)
        log = harvest_log()[before:]
        self.assertIn("timed out", log)
        self.assertIn("1 archived file(s) still uncommitted", log)
        # The repo is usable: the next run commits the file.
        git(self.dot, "config", "--unset", "filter.slow.clean")
        self.assertEqual(ah.commit_pending_archives(self.dot, time.monotonic() + 30), 1)
        self.assertFalse(self.lock.exists())

    def test_timed_out_add_left_running_path(self) -> None:
        """The Windows path, run on every OS: a timed-out git is left to
        finish (never killed), so it removes index.lock itself."""
        if not hasattr(ah, "GIT_SIGTERM_CLEANS_LOCKS"):
            self.fail("pre-fix helper: a timed-out git is killed (no left-running path)")
        self.pending(1)
        slow_git_add(self.dot, 5)
        saved = ah.GIT_SIGTERM_CLEANS_LOCKS
        try:
            ah.GIT_SIGTERM_CLEANS_LOCKS = False
            start = time.monotonic()
            self.assertEqual(ah.commit_pending_archives(self.dot, time.monotonic() + 3), 0)
            self.assertLess(time.monotonic() - start, 5, "the harvester does not wait for git")
            self.assertTrue(self.lock.exists(), "git is still running and holds its lock")
            self.assertTrue(ah.wait_for_abandoned_git(30))
        finally:
            ah.GIT_SIGTERM_CLEANS_LOCKS = saved
        self.assertFalse(self.lock.exists(), "git removed its own lock when it finished")
        self.assertEqual(git_rc(self.dot, "status"), 0)
        self.assertIn("A  sessions/p/", git(self.dot, "status", "--porcelain"))
        git(self.dot, "config", "--unset", "filter.slow.clean")
        self.assertEqual(ah.commit_pending_archives(self.dot, time.monotonic() + 30), 1)

    def test_spent_budget_starts_no_add_and_warns_pending_count(self) -> None:
        self.pending(3)
        before = len(harvest_log())
        self.assertEqual(ah.commit_pending_archives(self.dot, time.monotonic() + 0.5), 0)
        self.assertIn("3 archived file(s) still uncommitted", harvest_log()[before:])
        self.assertEqual(self.archive_commits(), 0)
        self.assertFalse(self.lock.exists())

    def test_backlog_added_in_bounded_batches(self) -> None:
        saved = (getattr(ah, "ARCHIVE_BATCH_MAX_FILES", None),
                 getattr(ah, "ARCHIVE_BATCH_MAX_BYTES", None))
        try:
            ah.ARCHIVE_BATCH_MAX_FILES = 2
            ah.ARCHIVE_BATCH_MAX_BYTES = 1024 * 1024
            self.pending(5)
            self.assertEqual(ah.commit_pending_archives(self.dot, time.monotonic() + 60), 5)
            self.assertEqual(self.archive_commits(), 3, "5 files, at most 2 per git add")
            ah.ARCHIVE_BATCH_MAX_FILES = 100
            ah.ARCHIVE_BATCH_MAX_BYTES = 10
            self.sessions = self.dot / "sessions" / "q"
            self.pending(3, '{"x":1}\n')  # 8 bytes each: one file per batch
            self.assertEqual(ah.commit_pending_archives(self.dot, time.monotonic() + 60), 3)
            self.assertEqual(self.archive_commits(), 6)
        finally:
            for attr, value in zip(("ARCHIVE_BATCH_MAX_FILES", "ARCHIVE_BATCH_MAX_BYTES"), saved):
                if value is None:
                    if hasattr(ah, attr):
                        delattr(ah, attr)
                else:
                    setattr(ah, attr, value)
        self.assertEqual(git(self.dot, "status", "--porcelain", "--", "sessions"), "")

    def test_deletions_and_renames_committed(self) -> None:
        """Pending deletions and renames (staged, or in the worktree column
        after `git add -N`) never make a batch fail: a removed path is staged
        with git rm --cached, not given to git add (review of PR #294)."""
        base = self.dot / "sessions" / "r"
        for name in ("gone.jsonl", "moved.jsonl", "wt-moved.jsonl", "unstaged-gone.jsonl"):
            write(base / f"2026-10-01_{name}", '{"keep":"' + name + '"}\n')
        git(self.dot, "add", "sessions")
        git(self.dot, "commit", "-q", "-m", "archives")
        git(self.dot, "rm", "-q", "sessions/r/2026-10-01_gone.jsonl")              # staged deletion
        base.mkdir(parents=True, exist_ok=True)
        git(self.dot, "mv", "sessions/r/2026-10-01_moved.jsonl", "sessions/r/2026-10-02_moved.jsonl")
        os.replace(base / "2026-10-01_wt-moved.jsonl", base / "2026-10-02_wt-moved.jsonl")
        git(self.dot, "add", "-N", "sessions/r/2026-10-02_wt-moved.jsonl")      # worktree rename
        (base / "2026-10-01_unstaged-gone.jsonl").unlink()                       # unstaged deletion
        write(base / "2026-10-03_new.jsonl", "{}\n")
        n = ah.commit_pending_archives(self.dot, time.monotonic() + 60)
        self.assertGreaterEqual(n, 5)
        self.assertEqual(git(self.dot, "status", "--porcelain", "--", "sessions"), "")
        self.assertEqual(sorted(git(self.dot, "ls-files", "sessions/r").split()), [
            "sessions/r/2026-10-02_moved.jsonl",
            "sessions/r/2026-10-02_wt-moved.jsonl",
            "sessions/r/2026-10-03_new.jsonl",
        ])

    def test_no_push_while_a_git_left_running(self) -> None:
        if not hasattr(ah, "_ABANDONED_GIT"):
            self.fail("pre-fix helper: no left-running git to check")
        sleeper = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)"])
        ah._ABANDONED_GIT.append(sleeper)
        before = len(harvest_log())
        try:
            ah._pull_and_push(self.dot, "x", time.monotonic() + 10)
        finally:
            sleeper.kill()
            sleeper.wait(10)
            ah._ABANDONED_GIT.remove(sleeper)
        self.assertIn("a git left running", harvest_log()[before:])

    def _run_driver(self) -> subprocess.Popen[bytes]:
        kwargs: dict[str, object] = {}
        if os.name != "nt":
            kwargs["start_new_session"] = True
        return subprocess.Popen([sys.executable, "-c", DRIVER, str(AIT_HARVEST_PY), str(self.dot)],
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, **kwargs)

    def test_harvester_killed_mid_add_leaves_no_lock(self) -> None:
        self.pending(1)
        slow_git_add(self.dot, 3)
        proc = self._run_driver()
        try:
            self.assertTrue(wait_until_exists(self.lock, 30), "git add never started")
        finally:
            proc.kill()
            proc.wait(30)
        self.assertTrue(wait_until_gone(self.lock, 30), "index.lock left after the harvester was killed")
        self.assertEqual(git_rc(self.dot, "status"), 0)

    @unittest.skipIf(os.name == "nt", "POSIX process-group interrupt (Ctrl+C)")
    def test_interrupt_mid_add_leaves_no_lock(self) -> None:
        import signal
        self.pending(1)
        slow_git_add(self.dot, 3)
        proc = self._run_driver()
        try:
            self.assertTrue(wait_until_exists(self.lock, 30), "git add never started")
            os.killpg(proc.pid, signal.SIGINT)
            proc.wait(30)
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait(30)
        self.assertTrue(wait_until_gone(self.lock, 10), "index.lock left after Ctrl+C")
        self.assertEqual(git_rc(self.dot, "status"), 0)


class OneArchivePerSession(unittest.TestCase):
    """#189: a session is archived once, under the date of its first archive."""

    SID2 = "5f0c3b1e-7d2a-4c8e-9b6f-0a1b2c3d4e5f"
    OTHER = "5f0c3b1e-0000-4000-8000-000000000999"  # same 8-character prefix

    def setUp(self) -> None:
        self.dot = make_dotprofile("dotprofile-dup")
        self.tdir = TMP_HOME / ".claude" / "projects" / "-tmp-dup"
        if self.tdir.exists():
            shutil.rmtree(self.tdir)
        self.transcript = write(self.tdir / f"{self.SID2}.jsonl",
                                json.dumps({"cwd": str(TMP / "dup-project"), "sessionId": self.SID2}) + "\n")
        self.subdir = self.tdir / self.SID2 / "subagents"
        self.p8 = self.SID2[:8]
        self.d1 = ah.transcript_date(self.transcript)
        self.dest = self.dot / "sessions" / "dup-project"

    def committed(self) -> list[str]:
        return sorted(git(self.dot, "ls-files", "sessions").split())

    def archive(self) -> bool:
        return ah.archive_claude_session(self.transcript, None, None,
                                         user_repo=self.dot, deadline=time.monotonic() + 30)

    def next_day(self) -> str:
        os.utime(self.transcript, (OLD + 86400, OLD + 86400))
        d2 = ah.transcript_date(self.transcript)
        self.assertNotEqual(d2, self.d1)
        return d2

    def test_same_session_two_dates_one_copy_newest_content(self) -> None:
        self.assertTrue(self.archive())
        d2 = self.next_day()
        self.assertFalse(self.archive(), "unchanged session on a later date: nothing to archive")
        self.assertEqual(self.committed(), [f"sessions/dup-project/{self.d1}_{self.p8}.jsonl"])
        # The session grows the next day and gains a subagent.
        with open(self.transcript, "a", encoding="utf-8") as f:
            f.write(json.dumps({"resumed": True}) + "\n")
        os.utime(self.transcript, (OLD + 86400, OLD + 86400))
        write(self.subdir / "agent-ddd.jsonl", '{"d":1}\n')
        self.assertTrue(self.archive())
        self.assertEqual(self.committed(), [
            f"sessions/dup-project/{self.d1}_{self.p8}.jsonl",
            f"sessions/dup-project/{self.d1}_{self.p8}_agent-ddd.jsonl",
        ])
        self.assertIn('"resumed": true',
                      (self.dest / f"{self.d1}_{self.p8}.jsonl").read_text(encoding="utf-8"))
        self.assertFalse(any(p.name.startswith(d2) for p in self.dest.iterdir()))

    def test_other_session_with_same_prefix_never_overwritten(self) -> None:
        other = write(self.dest / f"{self.d1}_{self.p8}.jsonl",
                      json.dumps({"sessionId": self.OTHER, "pad": "y" * 8}) + "\n")
        git(self.dot, "add", "sessions")
        git(self.dot, "commit", "-q", "-m", "other session")
        other_text = other.read_text(encoding="utf-8")
        # Same date: the name is taken by another session; nothing is written.
        self.assertFalse(self.archive())
        self.assertEqual(other.read_text(encoding="utf-8"), other_text)
        # A later date: archived under its own name; the other archive is untouched.
        d2 = self.next_day()
        self.assertTrue(self.archive())
        self.assertEqual(other.read_text(encoding="utf-8"), other_text)
        self.assertIn(f"sessions/dup-project/{d2}_{self.p8}.jsonl", self.committed())

    def test_existing_duplicates_left_and_newest_copy_updated(self) -> None:
        older = write(self.dest / f"{self.d1}_{self.p8}.jsonl", self.transcript.read_text(encoding="utf-8"))
        d2 = self.next_day()
        newer = write(self.dest / f"{d2}_{self.p8}.jsonl", self.transcript.read_text(encoding="utf-8"))
        git(self.dot, "add", "sessions")
        git(self.dot, "commit", "-q", "-m", "two copies from before the fix")
        with open(self.transcript, "a", encoding="utf-8") as f:
            f.write(json.dumps({"more": 1}) + "\n")
        os.utime(self.transcript, (OLD + 2 * 86400, OLD + 2 * 86400))
        self.assertTrue(self.archive())
        self.assertTrue(older.exists(), "existing duplicates are not removed here")
        self.assertIn('"more": 1', newer.read_text(encoding="utf-8"))
        self.assertNotIn('"more": 1', older.read_text(encoding="utf-8"))
        self.assertEqual(len(self.committed()), 2, "no third copy")

    def test_own_earlier_archive_used_when_dated_name_is_another_session(self) -> None:
        self.assertTrue(self.archive())  # first archive, date d1
        d2 = self.next_day()
        other = write(self.dest / f"{d2}_{self.p8}.jsonl",
                      json.dumps({"sessionId": self.OTHER}) + "\n")
        with open(self.transcript, "a", encoding="utf-8") as f:
            f.write(json.dumps({"later": True}) + "\n")
        os.utime(self.transcript, (OLD + 86400, OLD + 86400))
        self.assertTrue(self.archive())
        self.assertIn('"later": true',
                      (self.dest / f"{self.d1}_{self.p8}.jsonl").read_text(encoding="utf-8"))
        self.assertNotIn("later", other.read_text(encoding="utf-8"))

    def test_empty_dated_archive_is_reused(self) -> None:
        empty = write(self.dest / f"{self.d1}_{self.p8}.jsonl", "")
        self.assertTrue(self.archive())
        self.assertEqual(empty.read_text(encoding="utf-8"),
                         self.transcript.read_text(encoding="utf-8"))

    def test_cursor_session_two_dates_one_copy(self) -> None:
        cid = "c0de1234-5678-4abc-8def-0123456789ab"
        tx = write(TMP / "cursor-dup" / f"{cid}.jsonl", json.dumps({"role": "user", "text": "hi"}) + "\n")
        proj = str(TMP / "cursor-dup-proj")
        d1 = ah.transcript_date(tx)
        self.assertTrue(ah.archive_cursor_session(tx, proj, cid, user_repo=self.dot,
                                                  deadline=time.monotonic() + 30))
        with open(tx, "a", encoding="utf-8") as f:
            f.write(json.dumps({"role": "assistant", "text": "later"}) + "\n")
        os.utime(tx, (OLD + 86400, OLD + 86400))
        self.assertTrue(ah.archive_cursor_session(tx, proj, cid, user_repo=self.dot,
                                                  deadline=time.monotonic() + 30))
        self.assertEqual(self.committed(), [f"sessions/cursor-dup-proj/{d1}_{cid[:8]}.jsonl"])


class GrokArchive(unittest.TestCase):
    """Grok Build subagents: <top>/subagents/<id>/<id>.jsonl, archived with the parent."""

    TOP = "91343f5b-12d7-4e87-aad4-000000000001"
    C1 = "48303ccc-e158-481f-a608-000000000002"
    C2 = "39dbea25-4542-493b-b687-000000000003"
    C3 = "ca32456e-bc75-4d23-be23-000000000004"
    C4 = "0d1b375b-d9a7-4e31-b1ef-000000000005"

    def setUp(self) -> None:
        self.dot = make_repo("dotprofile-grok")
        write(self.dot / "README.md", "dotprofile\n")
        git(self.dot, "add", "README.md")
        git(self.dot, "commit", "-q", "-m", "init")
        root = TMP_HOME / ".grok" / "agent-host" / "projects" / "-tmp-proj" / "agent-transcripts"
        if root.exists():
            shutil.rmtree(root)
        self.top_dir = root / self.TOP
        self.transcript = write(self.top_dir / f"{self.TOP}.jsonl",
                                json.dumps({"cwd": str(TMP / "grok-gone")}) + "\n")
        self.subs = self.top_dir / "subagents"
        self.nested_c1 = write(self.subs / self.C1 / f"{self.C1}.jsonl", '{"nested":"c1"}\n')
        write(self.subs / self.C2 / f"{self.C2}.jsonl", '{"nested":"c2"}\n')
        # A flat copy of c1, larger than the nested one: the nested file must still win.
        write(self.subs / f"{self.C1}.jsonl", '{"flat":"c1","pad":"' + "x" * 64 + '"}\n')
        self.date = ah.transcript_date(self.transcript)
        self.p8 = self.TOP[:8]
        self.dest = self.dot / "sessions" / "grok-gone"

    def name(self, child: str) -> str:
        return f"{self.date}_{self.p8}_{child}.jsonl"

    def committed(self) -> list[str]:
        return sorted(git(self.dot, "ls-files", "sessions").split())

    def test_children_archived_once_nested_wins(self) -> None:
        write(self.subs / f"{self.C4}.jsonl", '{"flat":"c4"}\n')  # flat only: still archived
        self.assertTrue(ah.archive_claude_session(self.transcript, None, None,
                                                  user_repo=self.dot, deadline=time.monotonic() + 30))
        self.assertEqual(self.committed(), sorted([
            f"sessions/grok-gone/{self.date}_{self.p8}.jsonl",
            f"sessions/grok-gone/{self.name(self.C1)}",
            f"sessions/grok-gone/{self.name(self.C2)}",
            f"sessions/grok-gone/{self.name(self.C4)}",
        ]))
        self.assertEqual((self.dest / self.name(self.C1)).read_text(encoding="utf-8"),
                         '{"nested":"c1"}\n')

    def test_grown_nested_recopied(self) -> None:
        self.dest.mkdir(parents=True)
        first = ah._archive_subagents(self.transcript, self.TOP, self.dest, self.date, self.p8)
        self.assertEqual(sorted(first), sorted([self.name(self.C1), self.name(self.C2)]))
        self.assertEqual(ah._archive_subagents(self.transcript, self.TOP, self.dest,
                                               self.date, self.p8), [])
        with open(self.nested_c1, "a", encoding="utf-8") as f:
            f.write('{"nested":"c1 more"}\n')
        self.assertEqual(ah._archive_subagents(self.transcript, self.TOP, self.dest,
                                               self.date, self.p8), [self.name(self.C1)])
        self.assertIn("c1 more", (self.dest / self.name(self.C1)).read_text(encoding="utf-8"))

    def test_nested_file_not_named_after_dir_ignored(self) -> None:
        write(self.subs / self.C3 / "other.jsonl", '{"stray":1}\n')
        self.dest.mkdir(parents=True)
        got = ah._archive_subagents(self.transcript, self.TOP, self.dest, self.date, self.p8)
        self.assertEqual(sorted(got), sorted([self.name(self.C1), self.name(self.C2)]))
        self.assertFalse((self.dest / self.name(self.C3)).exists())
        self.assertFalse((self.dest / self.name("other")).exists())

    def test_symlink_subagent_ignored(self) -> None:
        ext = write(TMP / "outside-secret.jsonl", '{"secret":1}\n')
        ext_dir = TMP / "outside-subagent-dir"
        write(ext_dir / f"{self.C4}.jsonl", '{"secret_dir":1}\n')
        (self.subs / self.C3).mkdir(parents=True, exist_ok=True)
        try:
            (self.subs / self.C3 / f"{self.C3}.jsonl").symlink_to(ext)
            (self.subs / self.C4).symlink_to(ext_dir)
            (self.subs / "flat-link.jsonl").symlink_to(ext)
        except (OSError, NotImplementedError):
            self.skipTest("symlinks unavailable on this platform")
        self.dest.mkdir(parents=True)
        got = ah._archive_subagents(self.transcript, self.TOP, self.dest, self.date, self.p8)
        self.assertEqual(sorted(got), sorted([self.name(self.C1), self.name(self.C2)]))
        self.assertFalse((self.dest / self.name(self.C3)).exists())
        self.assertFalse((self.dest / self.name(self.C4)).exists())
        self.assertFalse((self.dest / self.name("flat-link")).exists())


class AntigravityArchive(unittest.TestCase):
    """Antigravity transcripts under ~/.gemini/antigravity*/brain/<id>/.system_generated/logs/transcript.jsonl."""

    AG1 = "83f8be3d-b7f9-4fd7-904e-1da3ce7d1d6c"
    AG2 = "934e2219-b508-490b-bfa4-a7041f4b89cc"
    AG_LIVE = "11112222-3333-4444-5555-666677778888"
    AG_OWN = "aaaa1111-bbbb-2222-cccc-333344445555"

    def setUp(self) -> None:
        self.dot = make_repo("dotprofile-agy")
        write(self.dot / "README.md", "dotprofile\n")
        git(self.dot, "add", "README.md")
        git(self.dot, "commit", "-q", "-m", "init")
        self.proj = make_repo("agy-proj")
        self.gemini = TMP_HOME / ".gemini"
        if self.gemini.exists():
            shutil.rmtree(self.gemini)
        # Point isolated ~/.aitools/config.json to self.dot for catchup() E2E
        cfg_path = TMP_HOME / ".aitools" / "config.json"
        cfg_path.parent.mkdir(parents=True, exist_ok=True)
        cfg_path.write_text(json.dumps({"userRepoPath": str(self.dot)}), encoding="utf-8")

    def committed(self) -> list[str]:
        return sorted(git(self.dot, "ls-files", "sessions").split())

    def test_catchup_archives_antigravity_skips_active_and_own_and_handles_growth(self) -> None:
        # 1. Idle Antigravity transcript with explicit cwd -> archived under project name
        tx1 = write(
            self.gemini / "antigravity" / "brain" / self.AG1 / ".system_generated" / "logs" / "transcript.jsonl",
            json.dumps({"step_index": 0, "cwd": str(self.proj)}) + "\n",
            mtime=OLD,
        )
        # 2. Idle variant directory (~/.gemini/antigravity-canary) with no cwd -> archived under 'antigravity'
        tx2 = write(
            self.gemini / "antigravity-canary" / "brain" / self.AG2 / ".system_generated" / "logs" / "transcript.jsonl",
            json.dumps({"step_index": 0, "type": "USER_INPUT", "content": "hi"}) + "\n",
            mtime=OLD,
        )
        # 3. Active transcript (mtime = now, < 30 min) -> must be skipped
        tx_live = write(
            self.gemini / "antigravity" / "brain" / self.AG_LIVE / ".system_generated" / "logs" / "transcript.jsonl",
            json.dumps({"step_index": 0, "cwd": str(self.proj)}) + "\n",
            mtime=None,
        )
        # 4. Own running session -> must be skipped even when idle
        write(
            self.gemini / "antigravity" / "brain" / self.AG_OWN / ".system_generated" / "logs" / "transcript.jsonl",
            json.dumps({"step_index": 0, "cwd": str(self.proj)}) + "\n",
            mtime=OLD,
        )

        # Ensure no stale Claude transcripts interfere
        claude_dir = TMP_HOME / ".claude" / "projects"
        if claude_dir.exists():
            shutil.rmtree(claude_dir)

        n = ah.catchup(str(self.proj), self.AG_OWN, deadline_seconds=30.0)
        self.assertGreaterEqual(n, 2)

        d1 = ah.transcript_date(tx1)
        d2 = ah.transcript_date(tx2)
        d_live = ah.transcript_date(tx_live)
        committed = self.committed()
        self.assertIn(f"sessions/{self.proj.name}/{d1}_{self.AG1[:8]}.jsonl", committed)
        self.assertIn(f"sessions/antigravity/{d2}_{self.AG2[:8]}.jsonl", committed)
        self.assertNotIn(f"sessions/{self.proj.name}/{d_live}_{self.AG_LIVE[:8]}.jsonl", committed)
        self.assertNotIn(f"sessions/{self.proj.name}/{d1}_{self.AG_OWN[:8]}.jsonl", committed)

        # Idempotent when unchanged
        self.assertEqual(
            ah.archive_antigravity_sessions(TMP_HOME, self.dot, session_id=self.AG_OWN, deadline=time.monotonic() + 30),
            0,
        )

        # Re-archives when transcript grows
        with open(tx1, "a", encoding="utf-8") as fh:
            fh.write(json.dumps({"step_index": 1, "type": "PLANNER_RESPONSE"}) + "\n")
        os.utime(tx1, (OLD, OLD))
        self.assertEqual(
            ah.archive_antigravity_sessions(TMP_HOME, self.dot, session_id=self.AG_OWN, deadline=time.monotonic() + 30),
            1,
        )
        archived_text = (self.dot / "sessions" / self.proj.name / f"{d1}_{self.AG1[:8]}.jsonl").read_text(encoding="utf-8")
        self.assertIn("PLANNER_RESPONSE", archived_text)

    def test_antigravity_symlink_safety(self) -> None:
        ext_file = write(TMP / "outside-agy-data.jsonl", '{"external":true}\n', mtime=OLD)
        ext_brain = TMP / "outside-agy-brain"
        write(ext_brain / ".system_generated" / "logs" / "transcript.jsonl", '{"external_dir":true}\n', mtime=OLD)
        link_logs = self.gemini / "antigravity" / "brain" / "symfile1-0000" / ".system_generated" / "logs"
        link_logs.mkdir(parents=True, exist_ok=True)
        try:
            (link_logs / "transcript.jsonl").symlink_to(ext_file)
            (self.gemini / "antigravity" / "brain" / "symdir01-0000").symlink_to(ext_brain)
            (self.gemini / "antigravity-link").symlink_to(ext_brain)
        except (OSError, NotImplementedError):
            self.skipTest("symlinks unavailable on this platform")

        n = ah.archive_antigravity_sessions(TMP_HOME, self.dot, deadline=time.monotonic() + 30)
        self.assertEqual(n, 0)
        self.assertEqual(self.committed(), [])


class CursorArchive(unittest.TestCase):
    """Cursor transcript archiver (archive_cursor_session + cmd_archive --harness cursor)."""

    CID = "c0ffee12-3456-7890-abcd-ef0123456789"

    def setUp(self) -> None:
        self.dot = make_repo("dotprofile-cursor")
        write(self.dot / "README.md", "dotprofile\n")
        git(self.dot, "add", "README.md")
        git(self.dot, "commit", "-q", "-m", "init")
        self.proj = make_repo("cursor-proj")
        self.tx = write(
            TMP / "cursor-tx" / f"{self.CID}.jsonl",
            json.dumps({"role": "user", "cwd": str(self.proj), "text": "hello"}) + "\n",
            mtime=OLD,
        )

    def committed(self) -> list[str]:
        return sorted(git(self.dot, "ls-files", "sessions").split())

    def test_archive_cursor_session_archives_grows_and_skips_symlinks(self) -> None:
        # Calling with no args stays a safe no-op
        self.assertFalse(ah.archive_cursor_session())

        # Archives valid Cursor transcript into <dotprofile>/sessions/<project>/<date>_<p8>.jsonl
        self.assertTrue(
            ah.archive_cursor_session(
                self.tx,
                str(self.proj),
                self.CID,
                user_repo=self.dot,
                deadline=time.monotonic() + 30,
            )
        )
        date = ah.transcript_date(self.tx)
        rel = f"sessions/{self.proj.name}/{date}_{self.CID[:8]}.jsonl"
        self.assertIn(rel, self.committed())

        # Idempotent when unchanged
        self.assertFalse(
            ah.archive_cursor_session(
                self.tx,
                str(self.proj),
                self.CID,
                user_repo=self.dot,
                deadline=time.monotonic() + 30,
            )
        )

        # Re-archives when grown
        with open(self.tx, "a", encoding="utf-8") as fh:
            fh.write(json.dumps({"role": "assistant", "text": "done"}) + "\n")
        os.utime(self.tx, (OLD, OLD))
        self.assertTrue(
            ah.archive_cursor_session(
                self.tx,
                str(self.proj),
                self.CID,
                user_repo=self.dot,
                deadline=time.monotonic() + 30,
            )
        )
        self.assertIn('"done"', (self.dot / rel).read_text(encoding="utf-8"))
        self.assertEqual(self.committed(), [rel])

        # Rejects symlinked transcript path
        ext = write(TMP / "outside-cursor.jsonl", '{"ext":1}\n', mtime=OLD)
        sym_tx = TMP / "cursor-tx" / "sym-cursor.jsonl"
        if sym_tx.exists() or sym_tx.is_symlink():
            sym_tx.unlink()
        try:
            sym_tx.symlink_to(ext)
        except (OSError, NotImplementedError):
            self.skipTest("symlinks unavailable on this platform")
        self.assertFalse(
            ah.archive_cursor_session(
                sym_tx,
                str(self.proj),
                "symcurs1",
                user_repo=self.dot,
                deadline=time.monotonic() + 30,
            )
        )
        self.assertFalse((self.dot / "sessions" / self.proj.name / f"{ah.transcript_date(ext)}_symcurs1.jsonl").exists())

    def test_cmd_archive_dispatches_cursor_harness_flag(self) -> None:
        cfg_path = TMP_HOME / ".aitools" / "config.json"
        cfg_path.parent.mkdir(parents=True, exist_ok=True)
        cfg_path.write_text(json.dumps({"userRepoPath": str(self.dot)}), encoding="utf-8")
        cli_cid = "deadbeef-1111-2222-3333-444455556666"
        cli_tx = write(
            TMP / "cursor-tx" / f"{cli_cid}.jsonl",
            json.dumps({"role": "user", "text": "cli test"}) + "\n",
            mtime=OLD,
        )
        rc = ah.main([
            "archive",
            "--harness", "cursor",
            "--session", cli_cid,
            "--cwd", str(self.proj),
            "--transcript", str(cli_tx),
        ])
        self.assertEqual(rc, 0)
        date = ah.transcript_date(cli_tx)
        self.assertIn(f"sessions/{self.proj.name}/{date}_{cli_cid[:8]}.jsonl", self.committed())


class HarnessDbLookup(unittest.TestCase):
    """harness-db.py process-events finds full-id and legacy scratch dirs."""

    def test_full_then_legacy(self) -> None:
        spec = importlib.util.spec_from_file_location(
            "harness_db", REPO_ROOT / "scripts" / "harness-db.py")
        assert spec is not None and spec.loader is not None
        hdb = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(hdb)
        proj = make_repo("proj-hdb")
        self.assertIsNone(hdb.find_session_scratch_dir(proj, SID))
        legacy = proj / ".scratch" / f"session-{SID[:10]}"
        legacy.mkdir(parents=True)
        self.assertEqual(hdb.find_session_scratch_dir(proj, SID), legacy)
        full = proj / ".scratch" / f"session-{SID}"
        full.mkdir()
        self.assertEqual(hdb.find_session_scratch_dir(proj, SID), full)
        # A delegate's dir name (what find_active_session_id returns) is used as is.
        named = proj / ".scratch" / "session-s3maverify99"
        named.mkdir()
        self.assertEqual(hdb.find_session_scratch_dir(proj, "s3maverify99"), named)


def main() -> int:
    if shutil.which("git") is None:
        print("FAIL: git not on PATH")
        return 1
    suite = unittest.defaultTestLoader.loadTestsFromModule(sys.modules[__name__])
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    if result.testsRun == 0:
        print("FAIL: no test ran")
        return 1
    return 0 if result.wasSuccessful() else 1


if __name__ == "__main__":
    sys.exit(main())
