#!/usr/bin/env python3
"""test-generate-harness-matrix.py -- TDD tests for scripts/generate-harness-matrix.py.

Intent:
    Purpose: Verify all CLI contracts, deterministic Markdown generation,
    manifest/tool-ops/adapter joining, empirical status honesty (T/D/U),
    governed-data-access compliance, Markdown lint/intent compliance, atomic
    symlink-safe writing, idempotency, drift diagnostics, and future-harness
    readiness of scripts/generate-harness-matrix.py via RED -> GREEN TDD.
    Scope: Subprocess end-to-end CLI tests against isolated temporary output
    paths and synthetic repository fixtures on macOS, Linux, and Windows.
    Audience: Maintainers, 3-OS CI workflows, and reviewers.

Usage:
    macOS / Linux (bash):
        python3 tests/hooks/test-generate-harness-matrix.py -v
    Windows (PowerShell):
        python tests/hooks/test-generate-harness-matrix.py -v

Exit status: 0 all tests pass, 1 any failure.
Platform: macOS, Linux, Windows (Python 3.10+ stdlib only, no OS guard).
"""

from __future__ import annotations

import ast
import importlib.util
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from typing import Any
from unittest import mock

REPO_ROOT = Path(__file__).resolve().parents[2]
SCRIPT_PATH = REPO_ROOT / "scripts" / "generate-harness-matrix.py"
CHECK_MD_PATH = REPO_ROOT / "scripts" / "check-markdown.py"
WORKFLOW_PATH = REPO_ROOT / ".github" / "workflows" / "check.yml"
PRE_PUSH_SH_PATH = REPO_ROOT / "scripts" / "check-pre-push.sh"
PRE_PUSH_PS1_PATH = REPO_ROOT / "scripts" / "check-pre-push.ps1"
CROSS_PLATFORM_RULE_PATH = REPO_ROOT / ".claude" / "rules" / "cross-platform.md"
MANIFEST_PATH = REPO_ROOT / "shared" / "hooks" / "hooks-manifest.json"
TOOL_OPS_PATH = REPO_ROOT / "registries" / "tool-ops.json"
HOOKS_DIR = REPO_ROOT / "shared" / "hooks"
if str(HOOKS_DIR) not in sys.path:
    sys.path.insert(0, str(HOOKS_DIR))

from ait_hooks.ir import EVENT_TYPES  # noqa: E402
from ait_hooks.lib.path_walk import DEFAULT_MAX_HOPS, resolve_safe_path  # noqa: E402


def _load_generator_module() -> Any:
    """Load scripts/generate-harness-matrix.py once as a module (its file name has hyphens).

    The oracles below reuse the generator's own constants and join function, so
    the test and the generator read one source instead of two copies.
    """
    spec = importlib.util.spec_from_file_location("generate_harness_matrix", SCRIPT_PATH)
    if spec is None or spec.loader is None:
        raise AssertionError(f"cannot load generator module: {SCRIPT_PATH}")
    module = importlib.util.module_from_spec(spec)
    # dataclasses look the module up in sys.modules while building its classes.
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


GEN = _load_generator_module()

TOP_DIRS = (
    "registries/",
    "reference/",
    "scripts/",
    "shared/",
    ".claude/",
    ".cursor/",
    "plans/",
    "tests/",
    "rfcs/",
    "harvesting/",
    ".github/",
    "generated/",
)
BACKTICK_RE = re.compile(r"`([^`\n]+)`")
BAD_PATH_CHARS = set("<>{}*?$| ")
GOVERNED_JSON_RE = re.compile(r"registries/[A-Za-z0-9._-]+\.json")
LINE_NUMBER_CITE_RE = re.compile(
    r"(?:(?::L\d+)|(?:#L\d+)|\blines?\s+\d+(?:\s*[-–]\s*\d+)?\b)",
    re.IGNORECASE,
)
ISO_TIMESTAMP_RE = re.compile(r"\b\d{4}-\d{2}-\d{2}T\d{2}:\d{2}")


def _run_generator(
    args: list[str],
    *,
    cwd: Path | None = None,
) -> subprocess.CompletedProcess[str]:
    """Run scripts/generate-harness-matrix.py as a subprocess with UTF-8 decoding."""
    if not SCRIPT_PATH.is_file():
        raise AssertionError(f"Missing generator script: {SCRIPT_PATH}")
    proc = subprocess.run(
        [sys.executable, str(SCRIPT_PATH), *args],
        cwd=str(cwd) if cwd is not None else str(REPO_ROOT),
        capture_output=True,
        timeout=30,
        check=False,
    )
    return subprocess.CompletedProcess(
        args=proc.args,
        returncode=proc.returncode,
        stdout=proc.stdout.decode("utf-8", errors="replace"),
        stderr=proc.stderr.decode("utf-8", errors="replace"),
    )


def _run_check_markdown(args: list[str]) -> subprocess.CompletedProcess[str]:
    """Run scripts/check-markdown.py as a subprocess with UTF-8 decoding."""
    proc = subprocess.run(
        [sys.executable, str(CHECK_MD_PATH), *args],
        cwd=str(REPO_ROOT),
        capture_output=True,
        timeout=30,
        check=False,
    )
    return subprocess.CompletedProcess(
        args=proc.args,
        returncode=proc.returncode,
        stdout=proc.stdout.decode("utf-8", errors="replace"),
        stderr=proc.stderr.decode("utf-8", errors="replace"),
    )


def _combined(proc: subprocess.CompletedProcess[str]) -> str:
    return f"{proc.stdout}\n{proc.stderr}"


def _write_json(path: Path, payload: Any) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes((json.dumps(payload, indent=2) + "\n").encode("utf-8"))
    return path


def _make_minimal_repo(
    root: Path,
    manifest: dict[str, Any],
    tool_ops: dict[str, Any],
) -> tuple[Path, Path, Path]:
    """Create a minimal synthetic repo layout under root."""
    manifest_p = _write_json(root / "shared" / "hooks" / "hooks-manifest.json", manifest)
    tool_ops_p = _write_json(root / "registries" / "tool-ops.json", tool_ops)
    output_p = root / "reference" / "harness-matrix.md"
    return manifest_p, tool_ops_p, output_p


def _symlink_or_skip(
    testcase: unittest.TestCase,
    target: Path | str,
    link_path: Path,
    *,
    target_is_directory: bool = False,
) -> None:
    """Create symlink; skipTest ONLY on Windows privilege errors, re-raise all other OSErrors."""
    try:
        os.symlink(target, link_path, target_is_directory=target_is_directory)
    except OSError as exc:
        if os.name == "nt" and (
            getattr(exc, "winerror", None) == 1314 or isinstance(exc, PermissionError)
        ):
            testcase.skipTest(f"Windows host lacks symlink creation privilege: {exc}")
        raise


def _extract_table_rows(markdown_text: str, heading: str) -> list[list[str]]:
    """Extract parsed table rows (excluding header and separator) under a level-2 heading."""
    lines = markdown_text.splitlines()
    in_section = False
    table_lines: list[str] = []
    for line in lines:
        if line.startswith("## "):
            if in_section:
                break
            if line.strip() == f"## {heading}":
                in_section = True
            continue
        if in_section and line.lstrip().startswith("|"):
            table_lines.append(line.strip())
    if len(table_lines) < 3:
        return []
    rows: list[list[str]] = []
    for raw in table_lines[2:]:
        # Split on unescaped pipe separators.
        inner = raw.strip("|")
        cells = [cell.strip() for cell in re.split(r"(?<!\\)\|", inner)]
        rows.append(cells)
    return rows


def _load_tool_ops_tools() -> dict[str, Any]:
    """Load the `tools` map of the real /tool-ops registry (read-only test oracle input)."""
    data = json.loads(TOOL_OPS_PATH.read_text(encoding="utf-8"))
    tools = data.get("tools")
    if not isinstance(tools, dict):
        raise AssertionError("/tool-ops registry has no `tools` object")
    return tools


# The only `versionDeps.platforms` keys and values the generator reads.
PLATFORM_STATUS_KEYS = frozenset({"macos", "windows", "linux"})
PLATFORM_STATUS_VALUES = frozenset({"tested", "untested"})


def _platforms_typos(tools: dict[str, Any]) -> list[str]:
    """Return one message per bad `versionDeps.platforms` key, value or shape.

    Entries without `versionDeps.platforms` are skipped: the generator then
    falls back to the `verifiedOn` prose.
    """
    problems: list[str] = []
    for key in sorted(tools):
        entry = tools[key]
        if not isinstance(entry, dict):
            continue
        version_deps = entry.get("versionDeps")
        if not isinstance(version_deps, dict) or "platforms" not in version_deps:
            continue
        platforms = version_deps["platforms"]
        if not isinstance(platforms, dict):
            problems.append(f"{key}: versionDeps.platforms is not an object")
            continue
        for plat in sorted(platforms):
            if plat not in PLATFORM_STATUS_KEYS:
                problems.append(f"{key}: unknown platform key {plat!r}")
            value = platforms[plat]
            if not isinstance(value, str) or value not in PLATFORM_STATUS_VALUES:
                problems.append(f"{key}: {plat}={value!r} is not 'tested' or 'untested'")
    return problems


def _join_tool_ops_entry(tools: dict[str, Any], harness_id: str) -> dict[str, Any] | None:
    """Join a manifest harness id to a /tool-ops entry, in the generator's order.

    Direct key, then the generator module's own HARNESS_TOOL_OPS_ALIASES table
    (one source, not a copy), then formerKeys, then synonyms.
    """
    direct = tools.get(harness_id)
    if isinstance(direct, dict):
        return direct
    alias_key = GEN.HARNESS_TOOL_OPS_ALIASES.get(harness_id)
    if alias_key is not None:
        aliased = tools.get(alias_key)
        if isinstance(aliased, dict):
            return aliased
    for key in sorted(tools):
        entry = tools[key]
        if isinstance(entry, dict) and harness_id in (entry.get("formerKeys") or []):
            return entry
    lowered = harness_id.lower()
    for key in sorted(tools):
        entry = tools[key]
        if not isinstance(entry, dict):
            continue
        synonyms = entry.get("synonyms") or []
        if any(isinstance(s, str) and s.lower() == lowered for s in synonyms):
            return entry
    return None


def _expected_status_from_tool_ops(entry: dict[str, Any] | None) -> str | None:
    """Expected Empirical Status for a harness, derived from its /tool-ops data.

    Follows the matrix's Empirical Status Key:
    - U: no /tool-ops entry joins the harness, so no verification record exists.
    - T (macOS runtime) / D (hooks) / U (<platforms>): the entry has
      verification records, its live real-home hooks canary is pending, and
      its structured `versionDeps.platforms` records macOS as tested and at
      least one of Windows (Win) or Linux as untested, listed in that order.
    - D: the entry has verification records but its live real-home hooks
      canary is still pending (documented and unit-tested, not live-tested),
      and the rule above does not apply.
    - None: no rule applies (an entry with no verification records, or
      records without a pending live canary); such a harness needs a
      hand-written expectation.
    A manifest `empiricalStatus` override is not read here: a harness that
    declares one also needs a hand-written expectation.
    """
    if entry is None:
        return "U"
    records = [v for v in entry.get("verifications") or [] if isinstance(v, dict)]
    if not records:
        return None
    blob = " ".join(
        [str(entry.get("hooksStatus") or "")] + [str(v.get("target") or "") for v in records]
    ).lower()
    if "pending" not in blob:
        return None
    version_deps = entry.get("versionDeps")
    platforms = version_deps.get("platforms") if isinstance(version_deps, dict) else None
    if isinstance(platforms, dict) and platforms.get("macos") == "tested":
        untested = [
            label
            for key, label in (("windows", "Win"), ("linux", "Linux"))
            if platforms.get(key) == "untested"
        ]
        if untested:
            return f"T (macOS runtime) / D (hooks) / U ({', '.join(untested)})"
    return "D"


def _expected_registration_mode_from_manifest(harness_cfg: dict[str, Any]) -> str | None:
    """Expected Registration Mode cell for a harness, read from its manifest entry.

    - The harness's explicit `registrationMode` when the manifest declares one
      (e.g. `plugin-ts`).
    - Otherwise `json-config` when its POSIX `configPath` is a `.json` or
      `.jsonc` file (the native JSON hook config every other harness uses).
    - None when neither applies; such a harness needs a hand-written
      expectation.
    """
    explicit = harness_cfg.get("registrationMode")
    if isinstance(explicit, str) and explicit.strip():
        return explicit.strip()
    cfg = harness_cfg.get("configPath")
    posix = cfg.get("posix") if isinstance(cfg, dict) else cfg
    if isinstance(posix, str) and posix.strip().lower().endswith((".json", ".jsonc")):
        return "json-config"
    return None


def _extract_table_header(markdown_text: str, heading: str) -> list[str]:
    """Extract header column labels under a level-2 heading."""
    lines = markdown_text.splitlines()
    in_section = False
    for line in lines:
        if line.startswith("## "):
            if in_section:
                break
            if line.strip() == f"## {heading}":
                in_section = True
            continue
        if in_section and line.lstrip().startswith("|"):
            inner = line.strip().strip("|")
            return [cell.strip() for cell in re.split(r"(?<!\\)\|", inner)]
    return []


class TestCliContract(unittest.TestCase):
    """Verify CLI flags, dual-platform help, and exit code 0/1/2 handling."""

    def test_help_exits_0_and_shows_dual_bash_and_powershell_examples(self) -> None:
        proc = _run_generator(["--help"])
        self.assertEqual(proc.returncode, 0, _combined(proc))
        out = proc.stdout
        for flag in ("--write", "--check", "--root", "--output", "--manifest", "--tool-ops", "--quiet"):
            self.assertIn(flag, out)
        self.assertIn("python3 scripts/generate-harness-matrix.py", out)
        self.assertIn("python scripts/generate-harness-matrix.py", out)
        self.assertIn("PowerShell", out)

    def test_missing_mode_flag_exits_2(self) -> None:
        proc = _run_generator([])
        self.assertEqual(proc.returncode, 2, _combined(proc))
        self.assertTrue(proc.stderr.strip(), "expected usage error on stderr")

    def test_mutually_exclusive_write_and_check_exits_2(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            out_file = Path(td) / "matrix.md"
            proc = _run_generator(["--write", "--check", "--output", str(out_file)])
            self.assertEqual(proc.returncode, 2, _combined(proc))

    def test_missing_root_exits_2(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            missing_root = Path(td) / "does-not-exist"
            proc = _run_generator(["--root", str(missing_root), "--check"])
            self.assertEqual(proc.returncode, 2, _combined(proc))
            self.assertTrue(proc.stderr.strip())

    def test_missing_manifest_exits_2(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            _write_json(root / "registries" / "tool-ops.json", {"tools": {}})
            proc = _run_generator(["--root", str(root), "--check"])
            self.assertEqual(proc.returncode, 2, _combined(proc))
            self.assertTrue(proc.stderr.strip())

    def test_corrupt_manifest_json_exits_2(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            bad = root / "shared" / "hooks" / "hooks-manifest.json"
            bad.parent.mkdir(parents=True, exist_ok=True)
            bad.write_bytes(b"{not valid json\n")
            _write_json(root / "registries" / "tool-ops.json", {"tools": {}})
            proc = _run_generator(["--root", str(root), "--check"])
            self.assertEqual(proc.returncode, 2, _combined(proc))
            self.assertTrue(proc.stderr.strip())

    def test_invalid_manifest_schema_exits_2(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            _make_minimal_repo(root, {"meta": {"schemaVersion": "2.0"}}, {"tools": {}})
            proc = _run_generator(["--root", str(root), "--check"])
            self.assertEqual(proc.returncode, 2, _combined(proc))
            self.assertTrue(proc.stderr.strip())

    def test_missing_tool_ops_exits_2(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            _write_json(
                root / "shared" / "hooks" / "hooks-manifest.json",
                {"meta": {"schemaVersion": "2.0"}, "harnesses": {}, "capabilities": {}, "hooks": []},
            )
            proc = _run_generator(["--root", str(root), "--check"])
            self.assertEqual(proc.returncode, 2, _combined(proc))
            self.assertTrue(proc.stderr.strip())

    def test_corrupt_tool_ops_json_exits_2(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            _write_json(
                root / "shared" / "hooks" / "hooks-manifest.json",
                {"meta": {"schemaVersion": "2.0"}, "harnesses": {}, "capabilities": {}, "hooks": []},
            )
            bad = root / "registries" / "tool-ops.json"
            bad.parent.mkdir(parents=True, exist_ok=True)
            bad.write_bytes(b"[not-an-object]\n")
            proc = _run_generator(["--root", str(root), "--check"])
            self.assertEqual(proc.returncode, 2, _combined(proc))
            self.assertTrue(proc.stderr.strip())

    def test_adapter_syntax_error_exits_2(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            manifest = {
                "meta": {"schemaVersion": "2.0"},
                "harnesses": {
                    "broken-h": {
                        "tier": 2,
                        "configPath": {"posix": "~/.b/hooks.json", "windows": "%USERPROFILE%\\.b\\hooks.json"},
                        "timeoutUnit": "seconds",
                        "supportsSessionEnd": True,
                    }
                },
                "capabilities": {},
                "hooks": [],
            }
            _make_minimal_repo(root, manifest, {"meta": {}, "tools": {}})
            adapter = root / "shared" / "hooks" / "ait_hooks" / "adapters" / "broken_h.py"
            adapter.parent.mkdir(parents=True, exist_ok=True)
            adapter.write_text("def broken(:\n", encoding="utf-8")

            proc_w = _run_generator(["--root", str(root), "--write"])
            self.assertEqual(proc_w.returncode, 2, _combined(proc_w))
            self.assertTrue(proc_w.stderr.strip(), "expected stderr error for adapter syntax error")

            proc_c = _run_generator(["--root", str(root), "--check"])
            self.assertEqual(proc_c.returncode, 2, _combined(proc_c))
            self.assertTrue(proc_c.stderr.strip())

    def test_adapter_non_literal_event_map_exits_2(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            manifest = {
                "meta": {"schemaVersion": "2.0"},
                "harnesses": {
                    "dyn-h": {
                        "tier": 2,
                        "configPath": {"posix": "~/.d/hooks.json", "windows": "%USERPROFILE%\\.d\\hooks.json"},
                        "timeoutUnit": "seconds",
                        "supportsSessionEnd": True,
                    }
                },
                "capabilities": {},
                "hooks": [],
            }
            _make_minimal_repo(root, manifest, {"meta": {}, "tools": {}})
            adapter = root / "shared" / "hooks" / "ait_hooks" / "adapters" / "dyn_h.py"
            adapter.parent.mkdir(parents=True, exist_ok=True)
            adapter.write_text(
                "_CANONICAL_TO_NATIVE_EVENT = dict(pre_tool_use='PreToolUse')\n",
                encoding="utf-8",
            )

            proc = _run_generator(["--root", str(root), "--write"])
            self.assertEqual(proc.returncode, 2, _combined(proc))
            self.assertTrue(proc.stderr.strip(), "expected stderr error for non-literal event map")

    def test_adapter_invalid_utf8_exits_2(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            manifest = {
                "meta": {"schemaVersion": "2.0"},
                "harnesses": {
                    "bad-utf8": {
                        "tier": 2,
                        "configPath": {"posix": "~/.u/hooks.json", "windows": "%USERPROFILE%\\.u\\hooks.json"},
                        "timeoutUnit": "seconds",
                        "supportsSessionEnd": True,
                    }
                },
                "capabilities": {},
                "hooks": [],
            }
            _make_minimal_repo(root, manifest, {"meta": {}, "tools": {}})
            adapter = root / "shared" / "hooks" / "ait_hooks" / "adapters" / "bad_utf8.py"
            adapter.parent.mkdir(parents=True, exist_ok=True)
            adapter.write_bytes(b"\xff\xfe\x00invalid-utf8\n")

            proc = _run_generator(["--root", str(root), "--write"])
            self.assertEqual(proc.returncode, 2, _combined(proc))
            self.assertTrue(proc.stderr.strip(), "expected stderr error for unreadable adapter UTF-8")

    def test_invalid_harness_id_slug_exits_2(self) -> None:
        for bad_id in ("../escape", "bad/slug", "bad slug", "a.b"):
            with tempfile.TemporaryDirectory() as td:
                root = Path(td)
                manifest = {
                    "meta": {"schemaVersion": "2.0"},
                    "harnesses": {
                        bad_id: {
                            "tier": 2,
                            "configPath": {"posix": "~/.x/hooks.json", "windows": "%USERPROFILE%\\.x\\hooks.json"},
                            "timeoutUnit": "seconds",
                            "supportsSessionEnd": True,
                        }
                    },
                    "capabilities": {},
                    "hooks": [],
                }
                _make_minimal_repo(root, manifest, {"meta": {}, "tools": {}})
                proc = _run_generator(["--root", str(root), "--write"])
                self.assertEqual(proc.returncode, 2, f"bad_id={bad_id!r}: {_combined(proc)}")
                self.assertTrue(proc.stderr.strip(), f"expected stderr for bad_id={bad_id!r}")


class TestRealRepoMatrix(unittest.TestCase):
    """Verify generated matrix against real repo hooks-manifest.json and tool-ops metadata."""

    def _generate_to_temp(self, td: str) -> tuple[Path, str, bytes]:
        out_path = Path(td) / "harness-matrix.md"
        proc = _run_generator(
            ["--root", str(REPO_ROOT), "--output", str(out_path), "--write"]
        )
        self.assertEqual(proc.returncode, 0, _combined(proc))
        self.assertTrue(out_path.is_file(), "output markdown file was not created")
        raw_bytes = out_path.read_bytes()
        text = raw_bytes.decode("utf-8")
        return out_path, text, raw_bytes

    def test_encoding_generated_markers_and_dual_regeneration_commands(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            _, text, raw_bytes = self._generate_to_temp(td)
            self.assertFalse(raw_bytes.startswith(b"\xef\xbb\xbf"), "must not contain UTF-8 BOM")
            self.assertNotIn(b"\r", raw_bytes, "must use LF line endings only")
            self.assertTrue(raw_bytes.endswith(b"\n"), "must end with LF")
            self.assertFalse(raw_bytes.endswith(b"\n\n"), "must end with a single trailing LF")
            self.assertIn("GENERATED FILE", text)
            self.assertIn("machine-generated", text.lower())
            self.assertIn("python3 scripts/generate-harness-matrix.py --write", text)
            self.assertIn("python scripts/generate-harness-matrix.py --write", text)
            self.assertIn("python3 scripts/generate-harness-matrix.py --check", text)
            self.assertIn("python scripts/generate-harness-matrix.py --check", text)

    def test_all_harnesses_events_capabilities_and_hook_modes_present(self) -> None:
        manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
        manifest_harnesses = list(manifest["harnesses"].keys())
        manifest_caps = list(manifest["capabilities"].keys())
        manifest_hooks = [h["id"] for h in manifest["hooks"]]

        with tempfile.TemporaryDirectory() as td:
            _, text, _ = self._generate_to_temp(td)

            # Harness Overview table
            overview_header = _extract_table_header(text, "Harness Overview")
            mode_idx = overview_header.index("Registration Mode")
            surfaces_idx = overview_header.index("Surfaces")
            overview_rows = _extract_table_rows(text, "Harness Overview")
            overview_by_id = {row[0].strip("`"): row for row in overview_rows if row}
            for hid in manifest_harnesses:
                self.assertIn(hid, overview_by_id, f"missing harness in overview: {hid}")
                # Registration Mode cell must match what the hook manifest declares
                expected_mode = _expected_registration_mode_from_manifest(
                    manifest["harnesses"][hid]
                )
                self.assertIsNotNone(
                    expected_mode,
                    f"{hid}: its manifest entry declares no registrationMode and "
                    "no .json configPath; add a hand-written expectation for it",
                )
                self.assertEqual(
                    overview_by_id[hid][mode_idx],
                    f"`{expected_mode}`",
                    f"{hid} Registration Mode must match its hook manifest entry",
                )
                # Every real harness names its surfaces (KNOWN_SURFACES or manifest)
                self.assertNotEqual(
                    overview_by_id[hid][surfaces_idx],
                    "unspecified",
                    f"{hid} Surfaces is unspecified",
                )

            # Supported Lifecycle Events table
            event_header = _extract_table_header(text, "Supported Lifecycle Events")
            for hid in manifest_harnesses:
                self.assertIn(f"`{hid}`", event_header)
            event_rows = _extract_table_rows(text, "Supported Lifecycle Events")
            events_by_canon = {row[0].strip("`"): row for row in event_rows if row}
            for canon_ev in EVENT_TYPES:
                self.assertIn(canon_ev, events_by_canon, f"missing canonical event: {canon_ev}")

            agy_idx = event_header.index("`antigravity`")
            cur_idx = event_header.index("`cursor`")
            gem_idx = event_header.index("`gemini-cli`")
            cdx_idx = event_header.index("`codex`")
            self.assertEqual(events_by_canon["session_end"][agy_idx], "\u2014")
            self.assertEqual(events_by_canon["pre_model"][agy_idx], "`PreInvocation`")
            self.assertEqual(events_by_canon["pre_tool_use"][cur_idx], "`preToolUse`")
            self.assertEqual(events_by_canon["pre_tool_use"][gem_idx], "`BeforeTool`")
            self.assertEqual(events_by_canon["stop"][gem_idx], "`AfterAgent`")
            self.assertEqual(events_by_canon["pre_model"][cdx_idx], "`PreModelRequest`")
            # OpenCode cells name the native plugin events index.ts dispatches
            oc_idx = event_header.index("`opencode`")
            self.assertEqual(events_by_canon["session_start"][oc_idx], "`session.created`")
            self.assertEqual(events_by_canon["pre_compact"][oc_idx], "`session.compaction`")
            self.assertEqual(events_by_canon["post_compact"][oc_idx], "`session.compaction.ended`")
            self.assertEqual(events_by_canon["pre_model"][oc_idx], "`session.context`")
            self.assertIn("tool.execute.before", events_by_canon["pre_tool_use"][oc_idx])
            self.assertIn("permission.evaluate", events_by_canon["pre_tool_use"][oc_idx])
            self.assertEqual(events_by_canon["prompt_submit"][oc_idx], "\u2014")

            # Tool Capabilities table
            cap_rows = _extract_table_rows(text, "Tool Capabilities")
            caps_by_name = {row[0].strip("`"): row for row in cap_rows if row}
            for cap in manifest_caps:
                self.assertIn(cap, caps_by_name, f"missing capability: {cap}")
            # Pipe-delimited matchers must be escaped inside table cells.
            cap_header = _extract_table_header(text, "Tool Capabilities")
            cc_cap_idx = cap_header.index("`claude-code`")
            self.assertEqual(caps_by_name["shell"][cc_cap_idx], "`Bash\\|PowerShell`")

            # Hook Rollout Modes table
            hook_header = _extract_table_header(text, "Hook Rollout Modes")
            hook_rows = _extract_table_rows(text, "Hook Rollout Modes")
            hooks_by_id = {row[0].strip("`"): row for row in hook_rows if row}
            for hook_id in manifest_hooks:
                self.assertIn(hook_id, hooks_by_id, f"missing hook in mode table: {hook_id}")

            cc_idx = hook_header.index("`claude-code`")
            agy_h_idx = hook_header.index("`antigravity`")
            cur_h_idx = hook_header.index("`cursor`")
            cdx_h_idx = hook_header.index("`codex`")
            self.assertEqual(hooks_by_id["standing-order-guard"][cc_idx], "`enforce`")
            self.assertEqual(hooks_by_id["standing-order-guard"][agy_h_idx], "`observe`")
            self.assertEqual(hooks_by_id["subagent-skills-list-antigravity"][agy_h_idx], "`gated-off`")
            self.assertEqual(hooks_by_id["subagent-skills-list-antigravity"][cc_idx], "\u2014")
            self.assertEqual(hooks_by_id["session-start-init"][cc_idx], "`active`")
            self.assertEqual(hooks_by_id["blocked-subagent-guard"][cc_idx], "`enforce`")
            self.assertEqual(hooks_by_id["blocked-subagent-guard"][cur_h_idx], "\u2014")
            self.assertEqual(hooks_by_id["partial-read-guard"][agy_h_idx], "`observe`")
            self.assertEqual(hooks_by_id["partial-read-guard"][cdx_h_idx], "\u2014")

    def test_oracle_join_matches_generator_join_for_every_manifest_harness(self) -> None:
        manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
        tools = _load_tool_ops_tools()
        for hid in manifest["harnesses"]:
            gen_key, gen_entry, _ = GEN._resolve_tool_ops_entry(hid, tools)
            oracle_entry = _join_tool_ops_entry(tools, hid)
            oracle_key = next((k for k, v in tools.items() if v is oracle_entry), None)
            self.assertTrue(
                oracle_entry is gen_entry,
                f"{hid}: the test oracle joins /tool-ops key {oracle_key!r}, "
                f"the generator joins {gen_key!r}",
            )

    def test_display_name_prefers_direct_key_tool_ops_display_name(self) -> None:
        manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
        tools = _load_tool_ops_tools()
        with tempfile.TemporaryDirectory() as td:
            _, text, _ = self._generate_to_temp(td)
            header = _extract_table_header(text, "Harness Overview")
            name_idx = header.index("Display Name")
            rows = {r[0].strip("`"): r for r in _extract_table_rows(text, "Harness Overview")}
            for hid, cfg in manifest["harnesses"].items():
                explicit = cfg.get("displayName")
                direct = tools.get(hid)
                direct_name = direct.get("displayName") if isinstance(direct, dict) else None
                if isinstance(explicit, str) and explicit.strip():
                    expected = explicit.strip()
                elif hid == "cursor":
                    # Cursor joins grok-build by formerKeys; the Cursor IDE keeps its name.
                    expected = "Cursor"
                elif isinstance(direct_name, str) and direct_name.strip():
                    expected = direct_name.strip()
                else:
                    self.assertIn(
                        hid,
                        GEN.KNOWN_DISPLAY_NAMES,
                        f"{hid}: no direct-key /tool-ops displayName and no "
                        "KNOWN_DISPLAY_NAMES entry in the generator",
                    )
                    expected = GEN.KNOWN_DISPLAY_NAMES[hid]
                with self.subTest(harness=hid):
                    self.assertEqual(rows[hid][name_idx], expected, f"{hid} Display Name")

    def test_empirical_status_is_honest_against_tool_ops(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            _, text, _ = self._generate_to_temp(td)
            self.assertIn("T (Tested)", text)
            self.assertIn("D (Documented)", text)
            self.assertIn("U (Untested)", text)

            header = _extract_table_header(text, "Harness Overview")
            status_idx = header.index("Empirical Status")
            rows = {row[0].strip("`"): row for row in _extract_table_rows(text, "Harness Overview")}

            self.assertEqual(rows["claude-code"][status_idx], "T")
            self.assertIn("T (macOS runtime)", rows["antigravity"][status_idx])
            self.assertIn("D (hooks)", rows["antigravity"][status_idx])
            self.assertIn("U (Win, Linux)", rows["antigravity"][status_idx])
            self.assertEqual(rows["cursor"][status_idx], "D")
            self.assertIn("T (macOS compat)", rows["grok-tui"][status_idx])
            self.assertIn("D (native)", rows["grok-tui"][status_idx])
            self.assertIn("U (Win, Linux)", rows["grok-tui"][status_idx])

            # Every other harness (codex, gemini-cli, and any harness added
            # later) is checked against its /tool-ops data, not a literal.
            hand_checked = {"claude-code", "antigravity", "cursor", "grok-tui"}
            oracle_checked = sorted(set(rows) - hand_checked)
            self.assertIn("codex", oracle_checked)
            self.assertIn("gemini-cli", oracle_checked)
            tools = _load_tool_ops_tools()
            for hid in oracle_checked:
                expected = _expected_status_from_tool_ops(_join_tool_ops_entry(tools, hid))
                self.assertIsNotNone(
                    expected,
                    f"{hid}: its /tool-ops data fits none of the oracle's rules "
                    "(U: no entry; D or T/D/U: verification records with the live "
                    "canary pending); add a hand-written Empirical Status "
                    "expectation for it",
                )
                self.assertEqual(
                    rows[hid][status_idx],
                    expected,
                    f"{hid} Empirical Status; if the manifest declares an "
                    "empiricalStatus override, add a hand-written expectation",
                )

    def test_zero_governed_json_paths_line_numbers_timestamps_or_host_paths(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            _, text, _ = self._generate_to_temp(td)
            self.assertIsNone(
                GOVERNED_JSON_RE.search(text),
                "generated markdown must never emit raw registries/*.json paths",
            )
            self.assertIn("/tool-ops", text)
            self.assertIsNone(
                LINE_NUMBER_CITE_RE.search(text),
                "generated markdown must never contain line-number citations",
            )
            self.assertIsNone(
                ISO_TIMESTAMP_RE.search(text),
                "generated markdown must be deterministic with zero timestamps",
            )
            self.assertNotIn(str(REPO_ROOT), text)
            self.assertNotIn(str(Path.home()), text)

    def test_generated_matrix_passes_check_markdown_strict_intent(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            out_path, _, _ = self._generate_to_temp(td)
            proc = _run_check_markdown(
                ["--root", str(REPO_ROOT), str(out_path), "--check-intent", "--strict-intent"]
            )
            self.assertEqual(proc.returncode, 0, _combined(proc))
            self.assertIn("0 error(s), 0 warning(s)", proc.stdout)

    def test_generated_matrix_only_backticks_existing_repo_paths(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            _, text, _ = self._generate_to_temp(td)
            dead_paths: list[str] = []
            for raw_tok in BACKTICK_RE.findall(text):
                tok = raw_tok.strip().lstrip("@").split("#", 1)[0].rstrip(".,;:)")
                if not tok or any(ch in BAD_PATH_CHARS for ch in tok):
                    continue
                if "://" in tok or tok.startswith(("~", "/")):
                    continue
                if not tok.startswith(TOP_DIRS):
                    continue
                if not (REPO_ROOT / tok).exists():
                    dead_paths.append(tok)
            self.assertEqual(dead_paths, [], f"dead repo paths in generated matrix: {dead_paths}")

    def test_scope_and_cross_references_cover_notes_and_hook_spec_template(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            _, text, _ = self._generate_to_temp(td)
            scope_sec = _extract_section(text, r"^### Scope$", r"^### Audience$")
            self.assertIsNotNone(scope_sec, "### Scope section missing")
            assert scope_sec is not None
            self.assertIn("verification notes", scope_sec.lower())
            xref_sec = text.split("## Cross-References", 1)[1]
            self.assertIn("`reference/hook-spec-template.md`", xref_sec)


class TestToolOpsPlatformsField(unittest.TestCase):
    """Guard the /tool-ops `versionDeps.platforms` values the matrix generator reads.

    The generator matches only `tested` / `untested` under `macos`, `windows`
    and `linux`; any other spelling silently drops a platform from the
    Empirical Status label instead of failing.
    """

    def test_real_registry_platforms_use_only_known_keys_and_values(self) -> None:
        problems = _platforms_typos(_load_tool_ops_tools())
        self.assertEqual(
            problems, [], "versionDeps.platforms typo(s): " + "; ".join(problems)
        )

    def test_typo_guard_flags_bad_keys_values_and_shapes(self) -> None:
        tools: dict[str, Any] = {
            "good": {
                "versionDeps": {
                    "platforms": {"macos": "tested", "windows": "untested", "linux": "untested"}
                }
            },
            "absent": {"versionDeps": {"verifiedOn": "macOS Darwin arm64"}},
            "bad-value": {"versionDeps": {"platforms": {"macos": "Tested", "linux": "untestd"}}},
            "bad-key": {"versionDeps": {"platforms": {"macOS": "tested", "win": "untested"}}},
            "not-object": {"versionDeps": {"platforms": ["macos"]}},
            "bad-type": {"versionDeps": {"platforms": {"linux": ["tested"]}}},
        }
        problems = _platforms_typos(tools)
        joined = "\n".join(problems)
        for needle in (
            "bad-value: macos='Tested'",
            "bad-value: linux='untestd'",
            "bad-key: unknown platform key 'macOS'",
            "bad-key: unknown platform key 'win'",
            "not-object: versionDeps.platforms is not an object",
            "bad-type: linux=['tested']",
        ):
            self.assertIn(needle, joined)
        self.assertFalse(
            any(p.startswith(("good:", "absent:")) for p in problems), joined
        )


class TestWriteSemantics(unittest.TestCase):
    """Verify determinism, idempotency, atomic writes, and symlink safety."""

    def test_deterministic_identical_bytes_across_runs(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            out_a = Path(td) / "a.md"
            out_b = Path(td) / "b.md"
            p1 = _run_generator(["--root", str(REPO_ROOT), "--output", str(out_a), "--write"])
            p2 = _run_generator(["--root", str(REPO_ROOT), "--output", str(out_b), "--write"])
            self.assertEqual(p1.returncode, 0, _combined(p1))
            self.assertEqual(p2.returncode, 0, _combined(p2))
            self.assertEqual(out_a.read_bytes(), out_b.read_bytes())

    def test_write_is_idempotent_when_unchanged(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            out_path = Path(td) / "harness-matrix.md"
            p1 = _run_generator(["--root", str(REPO_ROOT), "--output", str(out_path), "--write"])
            self.assertEqual(p1.returncode, 0, _combined(p1))
            # Pin mtime into the past so a needless rewrite would bump it.
            past_ns = 1_700_000_000_000_000_000
            os.utime(out_path, ns=(past_ns, past_ns))
            before_stat = out_path.stat()

            p2 = _run_generator(["--root", str(REPO_ROOT), "--output", str(out_path), "--write"])
            self.assertEqual(p2.returncode, 0, _combined(p2))
            after_stat = out_path.stat()
            self.assertEqual(after_stat.st_mtime_ns, before_stat.st_mtime_ns)
            self.assertEqual(after_stat.st_ino, before_stat.st_ino)

    def test_write_leaves_no_temp_sibling_files(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            out_dir = Path(td) / "out"
            out_path = out_dir / "harness-matrix.md"
            proc = _run_generator(["--root", str(REPO_ROOT), "--output", str(out_path), "--write"])
            self.assertEqual(proc.returncode, 0, _combined(proc))
            self.assertEqual([p.name for p in out_dir.iterdir()], ["harness-matrix.md"])

    def test_write_refuses_symlink_and_preserves_target(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            target = Path(td) / "sentinel.txt"
            target.write_bytes(b"DO NOT TOUCH\n")
            link = Path(td) / "harness-matrix.md"
            _symlink_or_skip(self, target, link)

            proc = _run_generator(["--root", str(REPO_ROOT), "--output", str(link), "--write"])
            self.assertEqual(proc.returncode, 2, _combined(proc))
            self.assertIn("symlink", proc.stderr.lower())
            self.assertTrue(link.is_symlink())
            self.assertEqual(target.read_bytes(), b"DO NOT TOUCH\n")

    def test_write_refuses_dangling_symlink(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            missing_target = Path(td) / "never-created.txt"
            link = Path(td) / "harness-matrix.md"
            _symlink_or_skip(self, missing_target, link)

            proc = _run_generator(["--root", str(REPO_ROOT), "--output", str(link), "--write"])
            self.assertEqual(proc.returncode, 2, _combined(proc))
            self.assertFalse(missing_target.exists())

    def test_write_refuses_directory_output_exits_2(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            dir_out = Path(td) / "existing-dir"
            dir_out.mkdir()
            proc = _run_generator(["--root", str(REPO_ROOT), "--output", str(dir_out), "--write"])
            self.assertEqual(proc.returncode, 2, _combined(proc))

    @unittest.skipIf(os.name == "nt", "POSIX permission bits are POSIX-only")
    def test_write_sets_posix_0644_repairs_0600_and_preserves_readable_mode(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            out_path = Path(td) / "harness-matrix.md"
            p1 = _run_generator(["--root", str(REPO_ROOT), "--output", str(out_path), "--write"])
            self.assertEqual(p1.returncode, 0, _combined(p1))
            self.assertEqual(stat.S_IMODE(out_path.stat().st_mode), 0o644)

            # Restricted 0600 file on disk must be repaired to 0644 even when bytes match.
            os.chmod(out_path, 0o600)
            self.assertEqual(stat.S_IMODE(out_path.stat().st_mode), 0o600)
            p2 = _run_generator(["--root", str(REPO_ROOT), "--output", str(out_path), "--write"])
            self.assertEqual(p2.returncode, 0, _combined(p2))
            self.assertEqual(stat.S_IMODE(out_path.stat().st_mode), 0o644)

            # Existing readable mode (e.g. 0664) is preserved across overwrite.
            os.chmod(out_path, 0o664)
            out_path.write_bytes(b"stale\n")
            os.chmod(out_path, 0o664)
            p3 = _run_generator(["--root", str(REPO_ROOT), "--output", str(out_path), "--write"])
            self.assertEqual(p3.returncode, 0, _combined(p3))
            self.assertEqual(stat.S_IMODE(out_path.stat().st_mode), 0o664)


class TestCheckMode(unittest.TestCase):
    """Verify --check exit 0/1/2 behavior, 4-part diagnostics, and concise unified diff."""

    def test_check_exits_0_when_matching_byte_for_byte(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            out_path = Path(td) / "harness-matrix.md"
            w = _run_generator(["--root", str(REPO_ROOT), "--output", str(out_path), "--write"])
            self.assertEqual(w.returncode, 0, _combined(w))
            c = _run_generator(["--root", str(REPO_ROOT), "--output", str(out_path), "--check"])
            self.assertEqual(c.returncode, 0, _combined(c))

    def test_check_exits_1_when_missing_with_four_part_diagnostic(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            missing = Path(td) / "missing-matrix.md"
            proc = _run_generator(["--root", str(REPO_ROOT), "--output", str(missing), "--check"])
            self.assertEqual(proc.returncode, 1, _combined(proc))
            out = _combined(proc)
            for label in ("defect:", "owner:", "repair:", "retest:"):
                self.assertIn(label, out)
            self.assertIn("python3 scripts/generate-harness-matrix.py --write", out)
            self.assertIn("python scripts/generate-harness-matrix.py --write", out)
            self.assertIn("python3 scripts/generate-harness-matrix.py --check", out)
            self.assertIn("python scripts/generate-harness-matrix.py --check", out)
            self.assertIsNone(GOVERNED_JSON_RE.search(out))

    def test_check_exits_1_on_content_drift_with_four_part_diagnostic_and_diff(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            out_path = Path(td) / "harness-matrix.md"
            w = _run_generator(["--root", str(REPO_ROOT), "--output", str(out_path), "--write"])
            self.assertEqual(w.returncode, 0, _combined(w))

            drifted = out_path.read_text(encoding="utf-8").replace(
                "T (Tested)", "T (Manual Drift)", 1
            )
            out_path.write_bytes(drifted.encode("utf-8"))

            proc = _run_generator(["--root", str(REPO_ROOT), "--output", str(out_path), "--check"])
            self.assertEqual(proc.returncode, 1, _combined(proc))
            out = _combined(proc)
            for label in ("defect:", "owner:", "repair:", "retest:"):
                self.assertIn(label, out)
            self.assertIn("---", out)
            self.assertIn("+++", out)
            self.assertIn("@@", out)
            self.assertIn("Manual Drift", out)

    def test_check_exits_1_on_crlf_and_bom_drift(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            out_path = Path(td) / "harness-matrix.md"
            w = _run_generator(["--root", str(REPO_ROOT), "--output", str(out_path), "--write"])
            self.assertEqual(w.returncode, 0, _combined(w))
            clean_bytes = out_path.read_bytes()

            # CRLF drift
            out_path.write_bytes(clean_bytes.replace(b"\n", b"\r\n"))
            c_crlf = _run_generator(["--root", str(REPO_ROOT), "--output", str(out_path), "--check"])
            self.assertEqual(c_crlf.returncode, 1, _combined(c_crlf))
            self.assertIn("defect:", _combined(c_crlf))

            # BOM drift
            out_path.write_bytes(b"\xef\xbb\xbf" + clean_bytes)
            c_bom = _run_generator(["--root", str(REPO_ROOT), "--output", str(out_path), "--check"])
            self.assertEqual(c_bom.returncode, 1, _combined(c_bom))
            self.assertIn("defect:", _combined(c_bom))

    def test_check_refuses_symlink_exits_2(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            target = Path(td) / "real.md"
            w = _run_generator(["--root", str(REPO_ROOT), "--output", str(target), "--write"])
            self.assertEqual(w.returncode, 0, _combined(w))
            link = Path(td) / "link.md"
            _symlink_or_skip(self, target, link)

            c = _run_generator(["--root", str(REPO_ROOT), "--output", str(link), "--check"])
            self.assertEqual(c.returncode, 2, _combined(c))
            self.assertIn("symlink", c.stderr.lower())

    def test_quiet_flag_suppresses_chatter_and_diff(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            out_path = Path(td) / "harness-matrix.md"
            w = _run_generator(
                ["--root", str(REPO_ROOT), "--output", str(out_path), "--write", "--quiet"]
            )
            self.assertEqual(w.returncode, 0, _combined(w))
            self.assertEqual(w.stdout, "")

            c_ok = _run_generator(
                ["--root", str(REPO_ROOT), "--output", str(out_path), "--check", "--quiet"]
            )
            self.assertEqual(c_ok.returncode, 0, _combined(c_ok))
            self.assertEqual(c_ok.stdout, "")

            out_path.write_bytes(out_path.read_bytes() + b"\nextra\n")
            c_drift = _run_generator(
                ["--root", str(REPO_ROOT), "--output", str(out_path), "--check", "--quiet"]
            )
            self.assertEqual(c_drift.returncode, 1, _combined(c_drift))
            self.assertIn("defect:", _combined(c_drift))
            self.assertNotIn("@@", _combined(c_drift))


class TestFutureHarnesses(unittest.TestCase):
    """Verify graceful handling of future Wave 4 harnesses, optional keys, and edge cases."""

    def test_synthetic_opencode_plugin_ts_harness_without_adapter_or_tool_ops(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            manifest = {
                "meta": {"schemaVersion": "2.0"},
                "harnesses": {
                    "opencode": {
                        "tier": 2,
                        "displayName": "OpenCode",
                        "surfaces": ["cli", "tui"],
                        "registrationMode": "plugin-ts",
                        "configPath": {
                            "posix": "~/.config/opencode/plugins/aitools.ts",
                            "windows": "%USERPROFILE%\\.config\\opencode\\plugins\\aitools.ts",
                        },
                        "detectPath": {
                            "posix": "~/.config/opencode",
                            "windows": "%USERPROFILE%\\.config\\opencode",
                        },
                        "timeoutUnit": "seconds",
                        "supportsSessionEnd": True,
                    }
                },
                "capabilities": {
                    "shell": {"opencode": "bash"},
                    "file_write": {"opencode": "edit|write"},
                },
                "hooks": [
                    {
                        "id": "standing-order-guard",
                        "module": "ait_hooks.hooks.standing_order_guard",
                        "event": "pre_tool_use",
                        "group": "shell",
                        "capabilities": ["shell"],
                        "harnesses": ["opencode"],
                        "mode": {"opencode": "observe", "default": "observe"},
                    },
                    {
                        "id": "experimental-guard",
                        "module": "ait_hooks.hooks.experimental_guard",
                        "event": "post_tool_use",
                        "group": "files",
                        "capabilities": ["file_write"],
                        "harnesses": ["opencode"],
                        "enabled": False,
                    },
                ],
            }
            tool_ops = {"meta": {}, "tools": {}}
            _, _, out_path = _make_minimal_repo(root, manifest, tool_ops)

            w = _run_generator(["--root", str(root), "--write"])
            self.assertEqual(w.returncode, 0, _combined(w))
            text = out_path.read_text(encoding="utf-8")

            overview = {
                row[0].strip("`"): row for row in _extract_table_rows(text, "Harness Overview")
            }
            header = _extract_table_header(text, "Harness Overview")
            self.assertIn("opencode", overview)
            row = overview["opencode"]
            self.assertEqual(row[header.index("Display Name")], "OpenCode")
            self.assertEqual(row[header.index("Surfaces")], "cli, tui")
            self.assertEqual(row[header.index("Registration Mode")], "`plugin-ts`")
            self.assertEqual(row[header.index("Empirical Status")], "U")
            self.assertEqual(row[header.index("Ops Reference")], "\u2014")

            hook_header = _extract_table_header(text, "Hook Rollout Modes")
            hooks = {
                r[0].strip("`"): r for r in _extract_table_rows(text, "Hook Rollout Modes")
            }
            oc_idx = hook_header.index("`opencode`")
            self.assertEqual(hooks["standing-order-guard"][oc_idx], "`observe`")
            self.assertEqual(hooks["experimental-guard"][oc_idx], "`gated-off`")

            # Must still pass strict markdownlint + intent check.
            md = _run_check_markdown(
                ["--root", str(root), str(out_path), "--check-intent", "--strict-intent"]
            )
            self.assertEqual(md.returncode, 0, _combined(md))

    def test_inferred_plugin_ts_mode_and_explicit_empirical_status_override(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            manifest = {
                "meta": {"schemaVersion": "2.0"},
                "harnesses": {
                    "future-ts": {
                        "tier": 2,
                        "configPath": {
                            "posix": "~/.future/plugins/hooks.ts",
                            "windows": "%USERPROFILE%\\.future\\plugins\\hooks.ts",
                        },
                        "timeoutUnit": "seconds",
                        "supportsSessionEnd": False,
                        "empiricalStatus": "T",
                        "supportedEvents": {"pre_tool_use": "tool.execute.before"},
                    }
                },
                "capabilities": {"shell": {"future-ts": "bash"}},
                "hooks": [],
            }
            _, _, out_path = _make_minimal_repo(root, manifest, {"meta": {}, "tools": {}})
            w = _run_generator(["--root", str(root), "--write"])
            self.assertEqual(w.returncode, 0, _combined(w))
            text = out_path.read_text(encoding="utf-8")

            header = _extract_table_header(text, "Harness Overview")
            rows = {r[0].strip("`"): r for r in _extract_table_rows(text, "Harness Overview")}
            self.assertEqual(rows["future-ts"][header.index("Registration Mode")], "`plugin-ts`")
            self.assertEqual(rows["future-ts"][header.index("Empirical Status")], "T")

            ev_header = _extract_table_header(text, "Supported Lifecycle Events")
            ev_rows = {
                r[0].strip("`"): r
                for r in _extract_table_rows(text, "Supported Lifecycle Events")
            }
            self.assertEqual(
                ev_rows["pre_tool_use"][ev_header.index("`future-ts`")],
                "`tool.execute.before`",
            )
            self.assertEqual(ev_rows["session_end"][ev_header.index("`future-ts`")], "\u2014")

    def test_missing_or_governed_json_ops_reference_never_emitted(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            manifest = {
                "meta": {"schemaVersion": "2.0"},
                "harnesses": {
                    "alpha": {
                        "tier": 1,
                        "configPath": {"posix": "~/.alpha/hooks.json", "windows": "%USERPROFILE%\\.alpha\\hooks.json"},
                        "timeoutUnit": "seconds",
                        "supportsSessionEnd": True,
                    },
                    "beta": {
                        "tier": 1,
                        "configPath": {"posix": "~/.beta/hooks.json", "windows": "%USERPROFILE%\\.beta\\hooks.json"},
                        "timeoutUnit": "seconds",
                        "supportsSessionEnd": True,
                    },
                },
                "capabilities": {},
                "hooks": [],
            }
            tool_ops = {
                "meta": {},
                "tools": {
                    "alpha": {
                        "displayName": "Alpha",
                        "reference": "reference/nonexistent-ops.md",
                        "hooksStatus": "Reads registries/tool-ops.json internally",
                    },
                    "beta": {
                        "displayName": "Beta",
                        "reference": "registries/tool-ops.json",
                    },
                },
            }
            _, _, out_path = _make_minimal_repo(root, manifest, tool_ops)
            w = _run_generator(["--root", str(root), "--write"])
            self.assertEqual(w.returncode, 0, _combined(w))
            text = out_path.read_text(encoding="utf-8")

            self.assertNotIn("reference/nonexistent-ops.md", text)
            self.assertIsNone(GOVERNED_JSON_RE.search(text))
            header = _extract_table_header(text, "Harness Overview")
            rows = {r[0].strip("`"): r for r in _extract_table_rows(text, "Harness Overview")}
            self.assertEqual(rows["alpha"][header.index("Ops Reference")], "\u2014")
            self.assertEqual(rows["beta"][header.index("Ops Reference")], "\u2014")

    def test_explicit_manifest_and_tool_ops_flags_and_notes_sanitization(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td) / "repo"
            root.mkdir()
            alt_manifest = _write_json(
                Path(td) / "custom-manifest.json",
                {
                    "meta": {"schemaVersion": "2.0"},
                    "harnesses": {
                        "custom-h": {
                            "tier": 2,
                            "configPath": {"posix": "~/.custom/hooks.json", "windows": "%USERPROFILE%\\.custom\\hooks.json"},
                            "timeoutUnit": "seconds",
                            "supportsSessionEnd": True,
                            "empiricalStatus": "D",
                            "empiricalNotes": "Verified from registries/tool-ops.json snapshot.",
                        }
                    },
                    "capabilities": {"shell": {"custom-h": "sh"}},
                    "hooks": [],
                },
            )
            alt_tool_ops = _write_json(Path(td) / "custom-tool-ops.json", {"meta": {}, "tools": {}})
            out_path = Path(td) / "custom-matrix.md"

            w = _run_generator(
                [
                    "--root",
                    str(root),
                    "--manifest",
                    str(alt_manifest),
                    "--tool-ops",
                    str(alt_tool_ops),
                    "--output",
                    str(out_path),
                    "--write",
                ]
            )
            self.assertEqual(w.returncode, 0, _combined(w))
            text = out_path.read_text(encoding="utf-8")
            self.assertIn("`custom-h`", text)
            self.assertIsNone(GOVERNED_JSON_RE.search(text))

            c = _run_generator(
                [
                    "--root",
                    str(root),
                    "--manifest",
                    str(alt_manifest),
                    "--tool-ops",
                    str(alt_tool_ops),
                    "--output",
                    str(out_path),
                    "--check",
                ]
            )
            self.assertEqual(c.returncode, 0, _combined(c))

    def test_ops_reference_rejects_slash_dotdot_escape_symlink_and_preserves_dot_prefix(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            root = base / "repo"
            outside = base / "outside"
            outside.mkdir()
            outside_doc = outside / "outside.md"
            outside_doc.write_text("# Outside\n", encoding="utf-8")

            real_ops = root / "reference" / "ops.md"
            real_ops.parent.mkdir(parents=True)
            real_ops.write_text("# Ops\n", encoding="utf-8")

            dot_doc = root / ".claude" / "rules" / "demo-ops.md"
            dot_doc.parent.mkdir(parents=True)
            dot_doc.write_text("# Dot Ops\n", encoding="utf-8")

            escape_link = root / "reference" / "escape.md"
            _symlink_or_skip(self, outside_doc, escape_link)

            def _hcfg(name: str) -> dict[str, Any]:
                return {
                    "tier": 2,
                    "configPath": {"posix": f"~/.{name}/h.json", "windows": f"%USERPROFILE%\\.{name}\\h.json"},
                    "timeoutUnit": "seconds",
                    "supportsSessionEnd": True,
                }

            manifest = {
                "meta": {"schemaVersion": "2.0"},
                "harnesses": {
                    "h-slash": _hcfg("s"),
                    "h-dotdot": _hcfg("dd"),
                    "h-escape": _hcfg("esc"),
                    "h-dotdir": _hcfg("dot"),
                    "h-relprefix": _hcfg("rel"),
                },
                "capabilities": {},
                "hooks": [],
            }
            tool_ops = {
                "meta": {},
                "tools": {
                    "h-slash": {"reference": "/reference/ops.md"},
                    "h-dotdot": {"reference": "../reference/ops.md"},
                    "h-escape": {"reference": "reference/escape.md"},
                    "h-dotdir": {"reference": ".claude/rules/demo-ops.md"},
                    "h-relprefix": {"reference": "././reference/ops.md"},
                },
            }
            _, _, out_path = _make_minimal_repo(root, manifest, tool_ops)
            w = _run_generator(["--root", str(root), "--write"])
            self.assertEqual(w.returncode, 0, _combined(w))
            text = out_path.read_text(encoding="utf-8")

            header = _extract_table_header(text, "Harness Overview")
            rows = {r[0].strip("`"): r for r in _extract_table_rows(text, "Harness Overview")}
            ref_idx = header.index("Ops Reference")
            self.assertEqual(rows["h-slash"][ref_idx], "\u2014", "leading '/' must be rejected")
            self.assertEqual(rows["h-dotdot"][ref_idx], "\u2014", "leading '../' must be rejected")
            self.assertEqual(rows["h-escape"][ref_idx], "\u2014", "symlink escaping root must be rejected")
            self.assertEqual(rows["h-dotdir"][ref_idx], "`.claude/rules/demo-ops.md`")
            self.assertEqual(rows["h-relprefix"][ref_idx], "`reference/ops.md`")

    def test_compat_tested_native_pending_note_matches_summary_when_win_linux_tested(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            manifest = {
                "meta": {"schemaVersion": "2.0"},
                "harnesses": {
                    "compat-all": {
                        "tier": 2,
                        "configPath": {"posix": "~/.c/h.json", "windows": "%USERPROFILE%\\.c\\h.json"},
                        "timeoutUnit": "seconds",
                        "supportsSessionEnd": True,
                    }
                },
                "capabilities": {},
                "hooks": [],
            }
            tool_ops = {
                "meta": {},
                "tools": {
                    "compat-all": {
                        "displayName": "Compat All",
                        "hooksStatus": "compat hooks verified; native registration pending",
                        "versionDeps": {"verifiedOn": "macOS, Windows, Linux"},
                    }
                },
            }
            _, _, out_path = _make_minimal_repo(root, manifest, tool_ops)
            w = _run_generator(["--root", str(root), "--write"])
            self.assertEqual(w.returncode, 0, _combined(w))
            text = out_path.read_text(encoding="utf-8")

            header = _extract_table_header(text, "Harness Overview")
            rows = {r[0].strip("`"): r for r in _extract_table_rows(text, "Harness Overview")}
            self.assertEqual(rows["compat-all"][header.index("Empirical Status")], "T (compat) / D (native)")
            notes_sec = text.split("## Empirical Verification Notes", 1)[1].split("## Cross-References", 1)[0]
            notes_norm = " ".join(notes_sec.split())
            self.assertNotIn("Windows and Linux untested", notes_norm)
            self.assertNotIn("macOS Claude-compat", notes_norm)
            self.assertIn("Claude-compat hooks verified, native registration pending", notes_norm)

        # Also verify dead EmpiricalStatus.code field is removed from generator source.
        gen_tree = ast.parse(SCRIPT_PATH.read_text(encoding="utf-8"))
        emp_cls = next(
            (n for n in gen_tree.body if isinstance(n, ast.ClassDef) and n.name == "EmpiricalStatus"),
            None,
        )
        self.assertIsNotNone(emp_cls)
        assert emp_cls is not None
        field_names = [
            stmt.target.id
            for stmt in emp_cls.body
            if isinstance(stmt, ast.AnnAssign) and isinstance(stmt.target, ast.Name)
        ]
        self.assertNotIn("code", field_names, "dead EmpiricalStatus.code field must be removed")

    def test_structured_platforms_drive_status_labels_and_prose_is_fallback(self) -> None:
        def _hcfg(name: str) -> dict[str, Any]:
            return {
                "tier": 2,
                "configPath": {"posix": f"~/.{name}/h.json", "windows": f"%USERPROFILE%\\.{name}\\h.json"},
                "timeoutUnit": "seconds",
                "supportsSessionEnd": True,
            }

        pending = "native hooks registered; live real-home canary pending"
        both_prose = "macOS arm64, 2026-12-31; Windows and Linux untested"
        tool_ops = {
            "meta": {},
            "tools": {
                # platforms wins over prose that names both platforms
                "plat-win": {
                    "hooksStatus": pending,
                    "versionDeps": {
                        "verifiedOn": both_prose,
                        "platforms": {"macos": "tested", "windows": "untested", "linux": "tested"},
                    },
                },
                # platforms alone, prose names no untested platform
                "plat-linux": {
                    "hooksStatus": pending,
                    "versionDeps": {
                        "verifiedOn": "macOS arm64, 2026-12-31",
                        "platforms": {"macos": "tested", "windows": "tested", "linux": "untested"},
                    },
                },
                # platforms is the only source for macOS too: untested macOS -> plain D
                "plat-no-macos": {
                    "hooksStatus": pending,
                    "versionDeps": {
                        "verifiedOn": both_prose,
                        "platforms": {"macos": "untested", "windows": "untested", "linux": "untested"},
                    },
                },
                # no platforms field: the prose heuristic still applies
                "prose-only": {
                    "hooksStatus": pending,
                    "versionDeps": {"verifiedOn": both_prose},
                },
                # compat label takes its untested list from platforms as well
                "compat-plat": {
                    "hooksStatus": "compat hooks verified; native registration pending",
                    "versionDeps": {
                        "verifiedOn": "macOS arm64, 2026-12-31",
                        "platforms": {"macos": "tested", "windows": "untested", "linux": "tested"},
                    },
                },
                # live-tested T label takes its untested list from platforms as well
                "t-plat": {
                    "hooks": [{"event": "PreToolUse", "matcher": "Bash", "script": "x", "purpose": "x"}],
                    "verifications": [{"type": "mock-json-pipe", "target": "standing-order-guard"}],
                    "versionDeps": {
                        "verifiedOn": "macOS arm64, 2026-12-31",
                        "platforms": {"macos": "tested", "windows": "tested", "linux": "untested"},
                    },
                },
            },
        }
        manifest = {
            "meta": {"schemaVersion": "2.0"},
            "harnesses": {hid: _hcfg(hid) for hid in tool_ops["tools"]},
            "capabilities": {},
            "hooks": [],
        }
        expected_summary = {
            "plat-win": "T (macOS runtime) / D (hooks) / U (Win)",
            "plat-linux": "T (macOS runtime) / D (hooks) / U (Linux)",
            "plat-no-macos": "D",
            "prose-only": "T (macOS runtime) / D (hooks) / U (Win, Linux)",
            "compat-plat": "T (macOS compat) / D (native) / U (Win)",
            "t-plat": "T (macOS) / U (Linux)",
        }
        expected_note_clause = {
            "plat-win": "live real-home hooks canary pending, Windows untested;",
            "plat-linux": "live real-home hooks canary pending, Linux untested;",
            "prose-only": "live real-home hooks canary pending, Windows and Linux untested;",
            "compat-plat": "native registration pending, Windows untested;",
        }
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            _, _, out_path = _make_minimal_repo(root, manifest, tool_ops)
            w = _run_generator(["--root", str(root), "--write"])
            self.assertEqual(w.returncode, 0, _combined(w))
            text = out_path.read_text(encoding="utf-8")

            header = _extract_table_header(text, "Harness Overview")
            rows = {r[0].strip("`"): r for r in _extract_table_rows(text, "Harness Overview")}
            status_idx = header.index("Empirical Status")
            for hid, summary in expected_summary.items():
                self.assertEqual(rows[hid][status_idx], summary, f"{hid} Empirical Status")

            notes_sec = text.split("## Empirical Verification Notes", 1)[1].split("## Cross-References", 1)[0]
            notes = {
                m.group(1): " ".join(m.group(2).split())
                for m in re.finditer(r"^- \*\*`([^`]+)`\*\*: (.*?)(?=^- |\Z)", notes_sec, re.M | re.S)
            }
            for hid, clause in expected_note_clause.items():
                self.assertIn(clause, notes[hid], f"{hid} note")
            self.assertNotIn("Windows and Linux untested", notes["plat-win"])

    def test_backtick_fencing_windows_path_sanitization_and_post_render_leakage_guard(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            manifest = {
                "meta": {"schemaVersion": "2.0"},
                "harnesses": {
                    "bt-h": {
                        "tier": 2,
                        "configPath": {"posix": "~/.bt/hooks.json", "windows": "%USERPROFILE%\\.bt\\hooks.json"},
                        "timeoutUnit": "seconds",
                        "supportsSessionEnd": True,
                        "empiricalStatus": "D",
                        "empiricalNotes": "Mirrors REGISTRIES\\tool-ops.json metadata.",
                    }
                },
                "capabilities": {
                    "shell": {"bt-h": "foo`bar"},
                    "file_read": {"bt-h": "`edge`"},
                },
                "hooks": [],
            }
            _, _, out_path = _make_minimal_repo(root, manifest, {"meta": {}, "tools": {}})
            w = _run_generator(["--root", str(root), "--write"])
            self.assertEqual(w.returncode, 0, _combined(w))
            text = out_path.read_text(encoding="utf-8")

            self.assertIn("``foo`bar``", text)
            self.assertIn("`` `edge` ``", text)
            self.assertIsNone(re.search(r"registries[\\/][A-Za-z0-9._-]+\.json", text, re.IGNORECASE))
            self.assertIn("`/tool-ops`", text)

        # Post-render leakage guard refuses any raw registries/*.json leaking via unsanitized fields.
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            manifest_leak = {
                "meta": {"schemaVersion": "2.0"},
                "harnesses": {
                    "leak-h": {
                        "tier": 2,
                        "displayName": "Leaks registries/tool-ops.json",
                        "configPath": {"posix": "~/.l/h.json", "windows": "%USERPROFILE%\\.l\\h.json"},
                        "timeoutUnit": "seconds",
                        "supportsSessionEnd": True,
                    }
                },
                "capabilities": {},
                "hooks": [],
            }
            _make_minimal_repo(root, manifest_leak, {"meta": {}, "tools": {}})
            proc = _run_generator(["--root", str(root), "--write"])
            self.assertEqual(proc.returncode, 2, _combined(proc))
            self.assertTrue(proc.stderr.strip(), "expected stderr error on raw governed JSON path leak")


_REQUIRED_CI_JOBS = ("macos", "linux", "windows")
_ALLOWED_ALWAYS_IF = "${{ !cancelled() }}"
_ALLOWED_PR_ONLY_IF = "${{ !cancelled() && github.event_name == 'pull_request' }}"


def _normalize_ws(text: str) -> str:
    return " ".join(text.strip().split())


def _strip_yaml_comment(raw: str) -> str:
    """Strip an unquoted trailing YAML '#' comment from a single-line scalar."""
    in_single = False
    in_double = False
    for idx, ch in enumerate(raw):
        if ch == "'" and not in_double:
            in_single = not in_single
        elif ch == '"' and not in_single:
            in_double = not in_double
        elif ch == "#" and not in_single and not in_double and (idx == 0 or raw[idx - 1].isspace()):
            return raw[:idx].rstrip()
    return raw.rstrip()


def _parse_workflow_jobs(workflow_text: str) -> dict[str, dict[str, Any]]:
    """Parse top-level GitHub Actions jobs (`if:` and `steps[]`) using stdlib only."""
    jobs: dict[str, dict[str, Any]] = {}
    in_jobs = False
    current_job: str | None = None
    in_steps = False
    current_step: dict[str, Any] | None = None
    block_key: str | None = None
    block_indent = 0

    for line_no, raw_line in enumerate(workflow_text.splitlines(), start=1):
        line = raw_line.rstrip("\r\n")
        stripped = line.strip()

        if block_key is not None:
            if not stripped:
                if current_step is not None:
                    current_step[f"{block_key}_body"].append("")
                continue
            indent = len(line) - len(line.lstrip(" "))
            if indent > block_indent:
                if current_step is not None:
                    current_step[f"{block_key}_body"].append(line)
                continue
            block_key = None

        if not stripped or stripped.startswith("#"):
            continue

        indent = len(line) - len(line.lstrip(" "))
        if indent == 0:
            if re.match(r"^jobs:\s*(?:#.*)?$", line):
                in_jobs = True
                current_job = None
                in_steps = False
                current_step = None
            else:
                in_jobs = False
                current_job = None
                in_steps = False
                current_step = None
            continue

        if not in_jobs:
            continue

        if indent == 2:
            m_job = re.match(r"^  ([A-Za-z0-9_-]+):\s*(?:#.*)?$", line)
            if m_job:
                current_job = m_job.group(1)
                jobs[current_job] = {
                    "if": None,
                    "if_line": None,
                    "continue_on_error": None,
                    "continue_on_error_line": None,
                    "steps": [],
                }
                in_steps = False
                current_step = None
            continue

        if current_job is None:
            continue

        if indent == 4:
            if re.match(r"^    steps:\s*(?:#.*)?$", line):
                in_steps = True
                current_step = None
            else:
                in_steps = False
                current_step = None
                m_jif = re.match(r"^    if:\s*(.+)$", line)
                if m_jif:
                    jobs[current_job]["if"] = _strip_yaml_comment(m_jif.group(1)).strip()
                    jobs[current_job]["if_line"] = line_no
                m_jcoe = re.match(r"^    continue-on-error:\s*(.+)$", line)
                if m_jcoe:
                    jobs[current_job]["continue_on_error"] = _strip_yaml_comment(
                        m_jcoe.group(1)
                    ).strip()
                    jobs[current_job]["continue_on_error_line"] = line_no
            continue

        if not in_steps:
            continue

        if indent == 6 and stripped.startswith("- "):
            current_step = {
                "line": line_no,
                "name": "",
                "if": None,
                "if_line": None,
                "continue_on_error": None,
                "continue_on_error_line": None,
                "run_single": None,
                "run_body": [],
            }
            jobs[current_job]["steps"].append(current_step)
            rest = stripped[2:].strip()
            m_kv = re.match(r"^([A-Za-z0-9_-]+):\s*(.*)$", rest)
            if m_kv:
                key, val = m_kv.group(1), _strip_yaml_comment(m_kv.group(2)).strip()
                if key == "name":
                    current_step["name"] = val
                elif key == "if":
                    current_step["if"] = val
                    current_step["if_line"] = line_no
                elif key == "continue-on-error":
                    current_step["continue_on_error"] = val
                    current_step["continue_on_error_line"] = line_no
                elif key == "run":
                    if val in ("|", "|-", "|+", ">", ">-", ">+"):
                        block_key = "run"
                        block_indent = 6
                    else:
                        current_step["run_single"] = val
            continue

        if current_step is not None and indent == 8:
            m_kv = re.match(r"^        ([A-Za-z0-9_-]+):\s*(.*)$", line)
            if m_kv:
                key, val = m_kv.group(1), _strip_yaml_comment(m_kv.group(2)).strip()
                if key == "name":
                    current_step["name"] = val
                elif key == "if":
                    current_step["if"] = val
                    current_step["if_line"] = line_no
                elif key == "continue-on-error":
                    current_step["continue_on_error"] = val
                    current_step["continue_on_error_line"] = line_no
                elif key == "run":
                    if val in ("|", "|-", "|+", ">", ">-", ">+"):
                        block_key = "run"
                        block_indent = 8
                    else:
                        current_step["run_single"] = val

    return jobs


def _is_forbidden_continue_on_error(val: str | None) -> bool:
    """Return True iff continue-on-error is present and not explicitly false."""
    if val is None:
        return False
    return val.strip().strip("'\"").lower() != "false"


def _has_shell_chaining(run_cmd: str) -> bool:
    """Return True if a single-line run command contains shell exit-suppression operators."""
    return re.search(r"(?:\|\||&&|;)", run_cmd) is not None


def _is_allowed_step_if(if_expr: str | None, step: dict[str, Any]) -> bool:
    """Return True iff a CI step `if:` expression is explicitly allowed (no silent platform skips)."""
    if if_expr is None:
        return True
    norm = _normalize_ws(if_expr)
    if norm == _ALLOWED_ALWAYS_IF:
        return True
    if norm == _ALLOWED_PR_ONLY_IF:
        run_blob = (step.get("run_single") or "") + "\n" + "\n".join(step.get("run_body") or [])
        return "check-markdown.py" in run_blob
    return False


def _single_line_runs_python_suite(run_cmd: str, suite_rel: str) -> bool:
    """Return True iff a single-line CI `run:` runs `suite_rel` directly without shell chaining."""
    if _has_shell_chaining(run_cmd):
        return False
    path_pat = r"[\\/]".join(re.escape(part) for part in suite_rel.split("/"))
    pattern = rf"""(?:^|\s)python3?\s+["']?{path_pat}["']?(?:\s|$)"""
    return re.search(pattern, run_cmd) is not None


def _audit_ci_workflow(
    workflow_text: str,
    required_py_suites: list[str],
    *,
    require_matrix_check: bool = True,
) -> list[str]:
    """Audit `.github/workflows/check.yml` for platform-skip `if:` guards, continue-on-error, 3-OS Python coverage, and matrix check."""
    jobs = _parse_workflow_jobs(workflow_text)
    errors: list[str] = []

    for job_name in _REQUIRED_CI_JOBS:
        job = jobs.get(job_name)
        if job is None:
            errors.append(f"missing required CI job: {job_name}")
            continue
        if job["if"] is not None:
            errors.append(
                f"job '{job_name}' (line {job['if_line']}) has forbidden job-level if: {job['if']!r}"
            )
        if _is_forbidden_continue_on_error(job["continue_on_error"]):
            errors.append(
                f"job '{job_name}' (line {job['continue_on_error_line']}) "
                f"has forbidden job-level continue-on-error: {job['continue_on_error']!r}"
            )
        for step in job["steps"]:
            if not _is_allowed_step_if(step["if"], step):
                errors.append(
                    f"job '{job_name}' step {step['name']!r} (line {step['if_line']}) "
                    f"uses forbidden if: {step['if']!r}"
                )
            if _is_forbidden_continue_on_error(step["continue_on_error"]):
                errors.append(
                    f"job '{job_name}' step {step['name']!r} (line {step['continue_on_error_line']}) "
                    f"uses forbidden continue-on-error: {step['continue_on_error']!r}"
                )

    for suite in required_py_suites:
        for job_name in _REQUIRED_CI_JOBS:
            job = jobs.get(job_name)
            if job is None:
                continue
            matched = False
            for step in job["steps"]:
                run_single = step.get("run_single")
                if not run_single:
                    continue
                if _is_forbidden_continue_on_error(step["continue_on_error"]):
                    continue
                if not _is_allowed_step_if(step["if"], step):
                    continue
                if _single_line_runs_python_suite(run_single, suite):
                    matched = True
                    break
            if not matched:
                errors.append(
                    f"Python suite '{suite}' is not run by a single-line run: step in CI job '{job_name}'"
                )

    if require_matrix_check:
        linux_job = jobs.get("linux")
        has_matrix_gate = False
        if linux_job is not None:
            for step in linux_job["steps"]:
                run_single = step.get("run_single") or ""
                if (
                    not _has_shell_chaining(run_single)
                    and not _is_forbidden_continue_on_error(step["continue_on_error"])
                    and "scripts/generate-harness-matrix.py" in run_single
                    and "--check" in run_single
                    and _is_allowed_step_if(step["if"], step)
                ):
                    has_matrix_gate = True
                    break
        if not has_matrix_gate:
            errors.append(
                "CI job 'linux' is missing single-line static check step: "
                "python3 scripts/generate-harness-matrix.py --check"
            )

    return errors


def _discover_python_test_suites(repo_root: Path) -> list[str]:
    """Return all tracked or on-disk `tests/*/test-*.py` suites under `repo_root`."""
    suites: set[str] = set()
    proc = subprocess.run(
        ["git", "-C", str(repo_root), "ls-files", "tests/*/test-*.py"],
        capture_output=True,
        text=True,
        timeout=15,
        check=False,
    )
    if proc.returncode == 0:
        for line in proc.stdout.splitlines():
            rel = line.strip().replace("\\", "/")
            if rel and (repo_root / rel).is_file():
                suites.add(rel)
    tests_dir = repo_root / "tests"
    if tests_dir.is_dir():
        for path in tests_dir.glob("*/test-*.py"):
            if path.is_file():
                suites.add(path.relative_to(repo_root).as_posix())
    return sorted(suites)


def _expr_references_platform(node: ast.AST) -> bool:
    """Return True if an AST expression inspects `os.name`, `sys.platform`, or `platform.system()`."""
    for sub in ast.walk(node):
        if isinstance(sub, ast.Attribute) and isinstance(sub.value, ast.Name):
            if (sub.value.id == "os" and sub.attr == "name") or (
                sub.value.id == "sys" and sub.attr == "platform"
            ):
                return True
        if isinstance(sub, ast.Call) and isinstance(sub.func, ast.Attribute):
            if isinstance(sub.func.value, ast.Name) and (
                sub.func.value.id == "platform" and sub.func.attr == "system"
            ):
                return True
    return False


def _stmt_is_skip_test_call(stmt: ast.stmt) -> bool:
    """Return True if `stmt` explicitly calls `self.skipTest(...)` or raises `SkipTest`."""
    if isinstance(stmt, ast.Expr) and isinstance(stmt.value, ast.Call):
        func = stmt.value.func
        if isinstance(func, ast.Attribute) and func.attr == "skipTest":
            return True
    if isinstance(stmt, ast.Raise) and stmt.exc is not None:
        exc = stmt.exc
        if isinstance(exc, ast.Call):
            exc = exc.func
        if isinstance(exc, ast.Name) and exc.id == "SkipTest":
            return True
        if isinstance(exc, ast.Attribute) and exc.attr == "SkipTest":
            return True
    return False


def _branch_silently_skips(
    stmts: list[ast.stmt],
    *,
    check_bare_pass: bool = True,
) -> tuple[bool, int | None, str]:
    """Check if an `if`/`else` branch silently skips via bare `return` or bare `pass`, recursing into try/if/with."""
    if not stmts:
        return False, None, ""
    if check_bare_pass and all(isinstance(s, ast.Pass) for s in stmts):
        return True, stmts[0].lineno, "bare pass"
    for s in stmts:
        if _stmt_is_skip_test_call(s):
            return False, None, ""
        if isinstance(s, ast.Return) and s.value is None:
            return True, s.lineno, "bare return"
        if isinstance(s, ast.If):
            for sub_branch in (s.body, s.orelse):
                bad, line, kind = _branch_silently_skips(sub_branch, check_bare_pass=False)
                if bad:
                    return True, line, kind
        elif isinstance(s, (ast.With, ast.AsyncWith)):
            bad, line, kind = _branch_silently_skips(
                s.body,
                check_bare_pass=check_bare_pass and len(stmts) == 1,
            )
            if bad:
                return True, line, kind
        elif isinstance(s, ast.Try):
            sub_branches: list[list[ast.stmt]] = [s.body, s.orelse, s.finalbody]
            sub_branches.extend(h.body for h in s.handlers)
            for sub_branch in sub_branches:
                bad, line, kind = _branch_silently_skips(sub_branch, check_bare_pass=False)
                if bad:
                    return True, line, kind
    return False, None, ""


def _iter_function_ifs(stmts: list[ast.stmt]) -> list[ast.If]:
    """Collect all `ast.If` nodes inside `stmts` without crossing nested def/class boundaries."""
    found: list[ast.If] = []
    stack: list[ast.AST] = list(reversed(stmts))
    while stack:
        node = stack.pop()
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
            continue
        if isinstance(node, ast.If):
            found.append(node)
        for child in reversed(list(ast.iter_child_nodes(node))):
            if not isinstance(child, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
                stack.append(child)
    return found


def _find_silent_platform_skips(source: str, filename: str = "<string>") -> list[str]:
    """AST-scan `def test_*`, `setUp`, and `setUpClass` for silent `if` platform-skip `return`/`pass`."""
    tree = ast.parse(source, filename=filename)
    findings: list[str] = []
    for node in ast.walk(tree):
        if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            continue
        if not (node.name.startswith("test_") or node.name in ("setUp", "setUpClass")):
            continue
        for if_node in _iter_function_ifs(node.body):
            if not _expr_references_platform(if_node.test):
                continue
            bad_body, line_b, kind_b = _branch_silently_skips(if_node.body)
            if bad_body:
                findings.append(
                    f"{filename}:{line_b}: {node.name} uses silent platform-skip ({kind_b}); "
                    "call self.skipTest(reason) instead"
                )
            if if_node.orelse and not (
                len(if_node.orelse) == 1 and isinstance(if_node.orelse[0], ast.If)
            ):
                bad_else, line_e, kind_e = _branch_silently_skips(if_node.orelse)
                if bad_else:
                    findings.append(
                        f"{filename}:{line_e}: {node.name} uses silent platform-skip in else "
                        f"({kind_e}); call self.skipTest(reason) instead"
                    )
    return findings


def _extract_section(text: str, start_pattern: str, end_pattern: str) -> str | None:
    """Extract lines from the first line matching `start_pattern` up to `end_pattern`."""
    lines = text.splitlines()
    start_re = re.compile(start_pattern)
    end_re = re.compile(end_pattern)
    start_idx: int | None = None
    for idx, line in enumerate(lines):
        if start_idx is None:
            if start_re.search(line):
                start_idx = idx
        elif end_re.search(line):
            return "\n".join(lines[start_idx:idx]) + "\n"
    return None


def _write_lf(path: Path, text: str) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(text.replace("\r\n", "\n").encode("utf-8"))
    return path


class TestCiPlatformSkipGuards(unittest.TestCase):
    """Verify viewsesh#448/#449 CI platform-skip guards, 3-OS suite coverage, and pre-push Step 12."""

    def test_all_python_suites_run_in_all_three_ci_jobs_without_silent_skips(self) -> None:
        workflow_text = WORKFLOW_PATH.read_text(encoding="utf-8")
        suites = _discover_python_test_suites(REPO_ROOT)
        self.assertIn("tests/hooks/test-generate-harness-matrix.py", suites)
        errors = _audit_ci_workflow(workflow_text, suites, require_matrix_check=True)
        self.assertEqual(errors, [], "CI workflow platform-skip/coverage errors:\n" + "\n".join(errors))

    def test_workflow_auditor_catches_synthetic_silent_skips_and_missing_jobs(self) -> None:
        valid_yml = (
            "name: CI\n"
            "jobs:\n"
            "  macos:\n"
            "    runs-on: macos-15\n"
            "    steps:\n"
            "      - name: Suite A\n"
            "        if: ${{ !cancelled() }}\n"
            "        run: python3 tests/hooks/test-a.py\n"
            "  linux:\n"
            "    runs-on: ubuntu-24.04\n"
            "    steps:\n"
            "      - name: Matrix freshness\n"
            "        if: ${{ !cancelled() }}\n"
            "        run: python3 scripts/generate-harness-matrix.py --check\n"
            "      - name: Markdown PR lint\n"
            "        if: ${{ !cancelled() && github.event_name == 'pull_request' }}\n"
            "        run: |\n"
            "          python3 scripts/check-markdown.py --base origin/main --check-intent\n"
            "      - name: Suite A\n"
            "        if: ${{ !cancelled() }}\n"
            "        run: python3 tests/hooks/test-a.py\n"
            "  windows:\n"
            "    runs-on: windows-2022\n"
            "    steps:\n"
            "      - name: Suite A\n"
            "        if: ${{ !cancelled() }}\n"
            "        run: python tests/hooks/test-a.py\n"
        )
        self.assertEqual(
            _audit_ci_workflow(valid_yml, ["tests/hooks/test-a.py"], require_matrix_check=True),
            [],
        )

        # Synthetic bad 1: if: false hides a test step
        bad_false = valid_yml.replace(
            "      - name: Suite A\n        if: ${{ !cancelled() }}\n        run: python tests/hooks/test-a.py",
            "      - name: Suite A\n        if: false\n        run: python tests/hooks/test-a.py",
        )
        errs_false = _audit_ci_workflow(bad_false, ["tests/hooks/test-a.py"], require_matrix_check=True)
        self.assertTrue(any("forbidden if: 'false'" in e for e in errs_false), errs_false)

        # Synthetic bad 2: runner.os / matrix.os / contains(runner silent platform skip
        for bad_if in (
            "runner.os != 'Windows'",
            "${{ matrix.os == 'ubuntu-latest' }}",
            "${{ contains(runner.os, 'Linux') }}",
        ):
            bad_os = valid_yml.replace(
                "      - name: Suite A\n        if: ${{ !cancelled() }}\n        run: python tests/hooks/test-a.py",
                f"      - name: Suite A\n        if: {bad_if}\n        run: python tests/hooks/test-a.py",
            )
            errs_os = _audit_ci_workflow(bad_os, ["tests/hooks/test-a.py"], require_matrix_check=True)
            self.assertTrue(
                any("forbidden if:" in e for e in errs_os),
                f"expected forbidden if caught for {bad_if!r}, got {errs_os}",
            )

        # Synthetic bad 3: missing suite in windows job + missing matrix freshness step in linux
        bad_missing = (
            "name: CI\n"
            "jobs:\n"
            "  macos:\n"
            "    runs-on: macos-15\n"
            "    steps:\n"
            "      - name: Suite A\n"
            "        run: python3 tests/hooks/test-a.py\n"
            "  linux:\n"
            "    runs-on: ubuntu-24.04\n"
            "    steps:\n"
            "      - name: Suite A\n"
            "        run: python3 tests/hooks/test-a.py\n"
            "  windows:\n"
            "    runs-on: windows-2022\n"
            "    steps:\n"
            "      - name: Placeholder\n"
            "        run: echo ok\n"
        )
        errs_missing = _audit_ci_workflow(bad_missing, ["tests/hooks/test-a.py"], require_matrix_check=True)
        self.assertTrue(any("CI job 'windows'" in e for e in errs_missing), errs_missing)
        self.assertTrue(any("generate-harness-matrix.py --check" in e for e in errs_missing), errs_missing)

    def test_workflow_auditor_catches_continue_on_error_and_shell_exit_suppression(self) -> None:
        valid_yml = (
            "name: CI\n"
            "jobs:\n"
            "  macos:\n"
            "    runs-on: macos-15\n"
            "    steps:\n"
            "      - name: Suite A\n"
            "        if: ${{ !cancelled() }}\n"
            "        run: python3 tests/hooks/test-a.py\n"
            "  linux:\n"
            "    runs-on: ubuntu-24.04\n"
            "    steps:\n"
            "      - name: Matrix freshness\n"
            "        if: ${{ !cancelled() }}\n"
            "        run: python3 scripts/generate-harness-matrix.py --check\n"
            "      - name: Suite A\n"
            "        if: ${{ !cancelled() }}\n"
            "        run: python3 tests/hooks/test-a.py\n"
            "  windows:\n"
            "    runs-on: windows-2022\n"
            "    steps:\n"
            "      - name: Suite A\n"
            "        if: ${{ !cancelled() }}\n"
            "        run: python tests/hooks/test-a.py\n"
        )
        self.assertEqual(_audit_ci_workflow(valid_yml, ["tests/hooks/test-a.py"]), [])

        # 1. Job-level continue-on-error: true
        bad_job_coe = valid_yml.replace(
            "  windows:\n    runs-on: windows-2022\n",
            "  windows:\n    runs-on: windows-2022\n    continue-on-error: true\n",
        )
        errs_job_coe = _audit_ci_workflow(bad_job_coe, ["tests/hooks/test-a.py"])
        self.assertTrue(any("continue-on-error" in e for e in errs_job_coe), errs_job_coe)

        # 2. Step-level continue-on-error: true
        bad_step_coe = valid_yml.replace(
            "      - name: Suite A\n        if: ${{ !cancelled() }}\n        run: python tests/hooks/test-a.py\n",
            "      - name: Suite A\n        if: ${{ !cancelled() }}\n        continue-on-error: true\n        run: python tests/hooks/test-a.py\n",
        )
        errs_step_coe = _audit_ci_workflow(bad_step_coe, ["tests/hooks/test-a.py"])
        self.assertTrue(any("continue-on-error" in e for e in errs_step_coe), errs_step_coe)

        # 3. Shell exit suppression on Python suite via ||, ;, &&
        for bad_run in (
            "python tests/hooks/test-a.py || true",
            "python tests/hooks/test-a.py; true",
            "false && python tests/hooks/test-a.py",
        ):
            bad_cmd_yml = valid_yml.replace("run: python tests/hooks/test-a.py", f"run: {bad_run}")
            errs_cmd = _audit_ci_workflow(bad_cmd_yml, ["tests/hooks/test-a.py"])
            self.assertTrue(
                any("CI job 'windows'" in e for e in errs_cmd),
                f"expected shell suppression rejected for {bad_run!r}, got {errs_cmd}",
            )

        # 4. Shell exit suppression on matrix freshness check
        bad_mat_yml = valid_yml.replace(
            "run: python3 scripts/generate-harness-matrix.py --check",
            "run: python3 scripts/generate-harness-matrix.py --check || true",
        )
        errs_mat = _audit_ci_workflow(bad_mat_yml, ["tests/hooks/test-a.py"])
        self.assertTrue(any("generate-harness-matrix.py --check" in e for e in errs_mat), errs_mat)

    def test_pre_push_step12_and_cross_platform_rule_wiring(self) -> None:
        sh_text = PRE_PUSH_SH_PATH.read_text(encoding="utf-8")
        ps1_bytes = PRE_PUSH_PS1_PATH.read_bytes()
        ps1_text = ps1_bytes.decode("utf-8")
        rule_text = CROSS_PLATFORM_RULE_PATH.read_text(encoding="utf-8")

        # .ps1 raw-byte hygiene: zero UTF-8 BOM and strict CRLF endings.
        self.assertFalse(
            ps1_bytes.startswith(b"\xef\xbb\xbf"),
            "scripts/check-pre-push.ps1 must not have a UTF-8 BOM",
        )
        self.assertIn(b"\r\n", ps1_bytes, "scripts/check-pre-push.ps1 must use CRLF line endings")
        self.assertIsNone(
            re.search(rb"(?<!\r)\n", ps1_bytes),
            "scripts/check-pre-push.ps1 contains bare LF line endings",
        )

        # Early zero-commit skip range updated to 1-12 in both twins.
        self.assertIn('step_skip "1-12"', sh_text)
        self.assertIn('StepSkip "1-12"', ps1_text)

        sh_sec12 = _extract_section(sh_text, r"^# 12\. ", r"^# (?:\d+\. |Summary \+ exit)")
        ps1_sec12 = _extract_section(ps1_text, r"^# 12\. ", r"^# (?:\d+\. |Summary \+ exit)")
        self.assertIsNotNone(sh_sec12, "Step 12 missing in scripts/check-pre-push.sh")
        self.assertIsNotNone(ps1_sec12, "Step 12 missing in scripts/check-pre-push.ps1")
        assert sh_sec12 is not None
        assert ps1_sec12 is not None

        self.assertIn("generate-harness-matrix.py", sh_sec12)
        self.assertIn("--check", sh_sec12)
        self.assertIn("python3 scripts/generate-harness-matrix.py --write", sh_sec12)

        self.assertIn("generate-harness-matrix.py", ps1_sec12)
        self.assertIn("--check", ps1_sec12)
        self.assertIn("python scripts/generate-harness-matrix.py --write", ps1_sec12)
        self.assertIn("-All", ps1_sec12)
        self.assertIn("-CommandType Application", ps1_sec12)
        self.assertIn("WindowsApps|System32|Sysnative", ps1_sec12)
        self.assertIn('$ErrorActionPreference = "Continue"', ps1_sec12)

        # Cross-platform rule documents step 12 explicitly on the generate-harness-matrix.py row.
        matrix_rows = [ln for ln in rule_text.splitlines() if "scripts/generate-harness-matrix.py" in ln]
        self.assertTrue(matrix_rows, "generate-harness-matrix.py row missing in .claude/rules/cross-platform.md")
        self.assertTrue(
            any("step 12" in row.lower() for row in matrix_rows),
            f"generate-harness-matrix.py row must name step 12: {matrix_rows!r}",
        )

    def _run_step12_isolated(
        self,
        repo: Path,
        work_tmp: Path,
        *,
        prepend_path: list[Path] | None = None,
    ) -> tuple[subprocess.CompletedProcess[str], list[str]]:
        (repo / "scripts").mkdir(parents=True, exist_ok=True)
        shutil.copy2(SCRIPT_PATH, repo / "scripts" / "generate-harness-matrix.py")
        iso_home = work_tmp / "iso-home"
        iso_home.mkdir(parents=True, exist_ok=True)
        rec_file = work_tmp / "step12.rec"
        if rec_file.exists():
            rec_file.unlink()

        env = dict(os.environ)
        env["HOME"] = str(iso_home)
        env["USERPROFILE"] = str(iso_home)
        env["STEP_REPO"] = str(repo)
        env["STEP_REC"] = str(rec_file)
        path_parts = [str(p) for p in (prepend_path or [])]
        path_parts.append(str(Path(sys.executable).parent))
        if env.get("PATH"):
            path_parts.append(env["PATH"])
        env["PATH"] = os.pathsep.join(path_parts)

        if sys.platform != "win32":
            sh_text = PRE_PUSH_SH_PATH.read_text(encoding="utf-8")
            sec12 = _extract_section(sh_text, r"^# 12\. ", r"^# (?:\d+\. |Summary \+ exit)")
            self.assertIsNotNone(sec12, "Step 12 missing in scripts/check-pre-push.sh")
            assert sec12 is not None
            sec_file = _write_lf(work_tmp / "step12-sec.sh", sec12)
            runner = _write_lf(
                work_tmp / "run-step12.sh",
                (
                    "set -euo pipefail\n"
                    'step_pass() { printf "PASS %s %s|%s\\n" "$1" "$2" "${3:-}" >> "$STEP_REC"; }\n'
                    'step_fail() { printf "FAIL %s %s|%s\\n" "$1" "$2" "${3:-}" >> "$STEP_REC"; }\n'
                    'step_warn() { printf "WARN %s %s|%s\\n" "$1" "$2" "${3:-}" >> "$STEP_REC"; }\n'
                    'step_skip() { printf "SKIP %s %s|%s\\n" "$1" "$2" "${3:-}" >> "$STEP_REC"; }\n'
                    'REPO_ROOT="$STEP_REPO"\n'
                    'cd "$REPO_ROOT"\n'
                    f'. "{sec_file}"\n'
                ),
            )
            bash_exe = shutil.which("bash") or "/bin/bash"
            proc = subprocess.run(
                [bash_exe, str(runner)],
                env=env,
                capture_output=True,
                timeout=30,
                check=False,
            )
        else:
            pwsh_exe = shutil.which("pwsh")
            self.assertIsNotNone(pwsh_exe, "pwsh is required on Windows to test check-pre-push.ps1")
            assert pwsh_exe is not None
            ps1_text = PRE_PUSH_PS1_PATH.read_text(encoding="utf-8")
            sec12 = _extract_section(ps1_text, r"^# 12\. ", r"^# (?:\d+\. |Summary \+ exit)")
            self.assertIsNotNone(sec12, "Step 12 missing in scripts/check-pre-push.ps1")
            assert sec12 is not None
            runner = _write_lf(
                work_tmp / "run-step12.ps1",
                (
                    '$ErrorActionPreference = "Stop"\n'
                    '$script:RepoRoot = $env:STEP_REPO\n'
                    'function StepPass([string]$n, [string]$label, [string]$detail = "") {\n'
                    '    Add-Content -LiteralPath $env:STEP_REC -Value "PASS $n $label|$detail" -Encoding utf8\n'
                    '}\n'
                    'function StepFail([string]$n, [string]$label, [string]$detail = "") {\n'
                    '    Add-Content -LiteralPath $env:STEP_REC -Value "FAIL $n $label|$detail" -Encoding utf8\n'
                    '}\n'
                    'function StepWarn([string]$n, [string]$label, [string]$detail = "") {\n'
                    '    Add-Content -LiteralPath $env:STEP_REC -Value "WARN $n $label|$detail" -Encoding utf8\n'
                    '}\n'
                    'function StepSkip([string]$n, [string]$label, [string]$detail = "") {\n'
                    '    Add-Content -LiteralPath $env:STEP_REC -Value "SKIP $n $label|$detail" -Encoding utf8\n'
                    '}\n'
                    'Set-Location $script:RepoRoot\n'
                    f"{sec12}\n"
                ),
            )
            proc = subprocess.run(
                [pwsh_exe, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", str(runner)],
                env=env,
                capture_output=True,
                timeout=30,
                check=False,
            )

        res = subprocess.CompletedProcess(
            args=proc.args,
            returncode=proc.returncode,
            stdout=proc.stdout.decode("utf-8", errors="replace"),
            stderr=proc.stderr.decode("utf-8", errors="replace"),
        )
        records = (
            [ln.strip() for ln in rec_file.read_text(encoding="utf-8").splitlines() if ln.strip()]
            if rec_file.is_file()
            else []
        )
        return res, records

    def test_pre_push_step12_live_isolated_pass_drift_and_missing(self) -> None:
        manifest = {
            "meta": {"schemaVersion": "2.0"},
            "harnesses": {
                "demo": {
                    "tier": 1,
                    "configPath": {"posix": "~/.demo/hooks.json", "windows": "%USERPROFILE%\\.demo\\hooks.json"},
                    "timeoutUnit": "seconds",
                    "supportsSessionEnd": True,
                }
            },
            "capabilities": {"shell": {"demo": "bash"}},
            "hooks": [],
        }
        tool_ops = {"meta": {}, "tools": {}}
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            repo = base / "repo"
            _, _, out_path = _make_minimal_repo(repo, manifest, tool_ops)
            (repo / "scripts").mkdir(parents=True, exist_ok=True)
            shutil.copy2(SCRIPT_PATH, repo / "scripts" / "generate-harness-matrix.py")

            # 1. Missing matrix -> FAIL 12 with remediation command
            proc_miss, recs_miss = self._run_step12_isolated(repo, base / "case-miss")
            self.assertEqual(proc_miss.returncode, 0, _combined(proc_miss))
            self.assertEqual(len(recs_miss), 1, recs_miss)
            self.assertTrue(recs_miss[0].startswith("FAIL 12 Harness matrix freshness|"), recs_miss)
            self.assertIn("generate-harness-matrix.py --write", recs_miss[0])
            self.assertIn("defect:", _combined(proc_miss))

            # 2. Freshly generated matrix -> PASS 12
            gen = _run_generator(["--root", str(repo), "--write"])
            self.assertEqual(gen.returncode, 0, _combined(gen))
            proc_ok, recs_ok = self._run_step12_isolated(repo, base / "case-pass")
            self.assertEqual(proc_ok.returncode, 0, _combined(proc_ok))
            self.assertEqual(
                recs_ok,
                ["PASS 12 Harness matrix freshness|reference/harness-matrix.md matches generator output"],
            )

            # 3. Drifted matrix -> FAIL 12 with remediation command and diff output
            out_path.write_bytes(out_path.read_bytes() + b"\nmanual drift\n")
            proc_drift, recs_drift = self._run_step12_isolated(repo, base / "case-drift")
            self.assertEqual(proc_drift.returncode, 0, _combined(proc_drift))
            self.assertEqual(len(recs_drift), 1, recs_drift)
            self.assertTrue(recs_drift[0].startswith("FAIL 12 Harness matrix freshness|"), recs_drift)
            self.assertIn("generate-harness-matrix.py --write", recs_drift[0])
            self.assertIn("manual drift", _combined(proc_drift))

            # 4. Corrupt manifest -> generator exits 2 -> FAIL 12 error (exit 2)
            (repo / "shared" / "hooks" / "hooks-manifest.json").write_bytes(b"{corrupt json\n")
            proc_err, recs_err = self._run_step12_isolated(repo, base / "case-corrupt")
            self.assertEqual(proc_err.returncode, 0, _combined(proc_err))
            self.assertEqual(
                recs_err,
                ["FAIL 12 Harness matrix freshness|generate-harness-matrix.py error (exit 2)"],
            )

    @unittest.skipUnless(sys.platform == "win32", "Windows-only WindowsApps Python shim test")
    def test_pre_push_step12_windows_skips_windowsapps_shim(self) -> None:
        manifest = {
            "meta": {"schemaVersion": "2.0"},
            "harnesses": {
                "demo": {
                    "tier": 1,
                    "configPath": {"posix": "~/.demo/hooks.json", "windows": "%USERPROFILE%\\.demo\\hooks.json"},
                    "timeoutUnit": "seconds",
                    "supportsSessionEnd": True,
                }
            },
            "capabilities": {},
            "hooks": [],
        }
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            repo = base / "repo"
            _make_minimal_repo(repo, manifest, {"meta": {}, "tools": {}})
            (repo / "scripts").mkdir(parents=True, exist_ok=True)
            shutil.copy2(SCRIPT_PATH, repo / "scripts" / "generate-harness-matrix.py")
            gen = _run_generator(["--root", str(repo), "--write"])
            self.assertEqual(gen.returncode, 0, _combined(gen))

            shim_dir = base / "Microsoft" / "WindowsApps"
            shim_dir.mkdir(parents=True)
            for name in ("python.cmd", "python3.cmd"):
                (shim_dir / name).write_bytes(b"@echo off\r\necho SHIM_HIJACK\r\nexit /b 99\r\n")

            proc, recs = self._run_step12_isolated(repo, base / "case-win-shim", prepend_path=[shim_dir])
            self.assertEqual(proc.returncode, 0, _combined(proc))
            self.assertNotIn("SHIM_HIJACK", _combined(proc))
            self.assertEqual(
                recs,
                ["PASS 12 Harness matrix freshness|reference/harness-matrix.md matches generator output"],
            )

    def test_ast_scan_zero_silent_platform_skips_in_all_python_suites(self) -> None:
        suites = _discover_python_test_suites(REPO_ROOT)
        self.assertGreaterEqual(len(suites), 13, f"expected >= 13 Python suites, got {suites}")
        findings: list[str] = []
        for rel in suites:
            src = (REPO_ROOT / rel).read_text(encoding="utf-8")
            findings.extend(_find_silent_platform_skips(src, filename=rel))
        self.assertEqual(
            findings,
            [],
            "Silent platform-skip return/pass detected in Python test suites:\n" + "\n".join(findings),
        )

    def test_ast_scanner_catches_synthetic_silent_skips_and_allows_skiptest_and_os_asserts(self) -> None:
        bad_return_src = (
            "import os, unittest\n"
            "class BadTests(unittest.TestCase):\n"
            "    def test_symlink(self):\n"
            "        if os.name == 'nt':\n"
            "            return\n"
        )
        hits_ret = _find_silent_platform_skips(bad_return_src, "synthetic_ret.py")
        self.assertEqual(len(hits_ret), 1, hits_ret)
        self.assertIn("bare return", hits_ret[0])

        bad_pass_src = (
            "import sys, platform, unittest\n"
            "class BadPassTests(unittest.TestCase):\n"
            "    def test_win_pass(self):\n"
            "        if sys.platform == 'win32':\n"
            "            pass\n"
            "    def test_platform_system_else_return(self):\n"
            "        if platform.system() != 'Windows':\n"
            "            self.assertTrue(True)\n"
            "        else:\n"
            "            return\n"
        )
        hits_pass = _find_silent_platform_skips(bad_pass_src, "synthetic_pass.py")
        self.assertEqual(len(hits_pass), 2, hits_pass)

        good_src = (
            "import os, sys, unittest\n"
            "def _helper():\n"
            "    if os.name == 'nt':\n"
            "        return False\n"
            "    return True\n"
            "class GoodTests(unittest.TestCase):\n"
            "    def test_explicit_skip(self):\n"
            "        if os.name == 'nt':\n"
            "            self.skipTest('Windows lacks privilege')\n"
            "        self.assertTrue(True)\n"
            "    def test_os_specific_assertion(self):\n"
            "        if os.name != 'nt':\n"
            "            self.assertEqual(1, 1)\n"
            "    def test_both_branches_work(self):\n"
            "        if sys.platform == 'win32':\n"
            "            self.assertEqual('win', 'win')\n"
            "        else:\n"
            "            self.assertEqual('posix', 'posix')\n"
        )
        self.assertEqual(_find_silent_platform_skips(good_src, "synthetic_good.py"), [])

    def test_ast_scanner_catches_nested_blocks_and_setup_methods(self) -> None:
        nested_src = (
            "import os, sys, unittest\n"
            "class NestedBadTests(unittest.TestCase):\n"
            "    def setUp(self):\n"
            "        if os.name == 'nt':\n"
            "            return\n"
            "    @classmethod\n"
            "    def setUpClass(cls):\n"
            "        if sys.platform == 'win32':\n"
            "            pass\n"
            '    def test_nested_try(self):\n'
            "        if os.name == 'nt':\n"
            '            try:\n'
            '                do_work()\n'
            '            except OSError:\n'
            '                return\n'
            "    def test_nested_with(self):\n"
            "        if os.name == 'nt':\n"
            "            with open('/dev/null'):\n"
            "                return\n"
            "    def test_nested_if(self):\n"
            "        if os.name == 'nt':\n"
            "            if True:\n"
            "                return\n"
        )
        hits = _find_silent_platform_skips(nested_src, "synthetic_nested.py")
        joined = "\n".join(hits)
        for fn in ("setUp", "setUpClass", "test_nested_try", "test_nested_with", "test_nested_if"):
            self.assertIn(fn, joined, f"expected AST scanner to catch {fn!r}, got: {hits}")


class TestCrossOsSymlinkMatrix(unittest.TestCase):
    """Cross-OS symlink matrix tests for ait_hooks.lib.path_walk and generate-harness-matrix.py."""

    def test_path_walk_parent_symlink_dotdot_expands_before_dotdot(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td).resolve()
            real_parent = root / "nested"
            real_leaf_dir = real_parent / "deep"
            real_leaf_dir.mkdir(parents=True)

            real_target = real_parent / "target.txt"
            real_target.write_text("real\n", encoding="utf-8")
            decoy_target = root / "target.txt"
            decoy_target.write_text("decoy\n", encoding="utf-8")

            link_src = root / "linkSrc"
            _symlink_or_skip(self, real_leaf_dir, link_src, target_is_directory=True)

            resolved = resolve_safe_path("linkSrc/../target.txt", str(root), must_exist=True)
            self.assertEqual(resolved, real_target)
            self.assertNotEqual(resolved, decoy_target)

    def test_path_walk_relative_anchored_to_payload_cwd_ignores_process_getcwd(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td).resolve()
            payload_dir = root / "payload_cwd"
            process_dir = root / "process_cwd"
            payload_dir.mkdir()
            process_dir.mkdir()

            expected = payload_dir / "note.txt"
            expected.write_text("payload\n", encoding="utf-8")
            (process_dir / "note.txt").write_text("process\n", encoding="utf-8")

            orig_cwd = os.getcwd()
            try:
                os.chdir(process_dir)
                resolved = resolve_safe_path("note.txt", str(payload_dir), must_exist=True)
            finally:
                os.chdir(orig_cwd)
            self.assertEqual(resolved, expected)

    def test_path_walk_dangling_symlink_through_intermediate_symlink_prefix(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td).resolve()
            real_dir = root / "real_dir"
            real_dir.mkdir()
            prefix_link = root / "prefix_link"
            _symlink_or_skip(self, real_dir, prefix_link, target_is_directory=True)

            missing_target = real_dir / "nonexistent-leaf.txt"
            dangling = real_dir / "dangling-leaf.txt"
            _symlink_or_skip(self, missing_target, dangling)

            res_synthetic = resolve_safe_path("prefix_link/dangling-leaf.txt", str(root), must_exist=False)
            self.assertEqual(res_synthetic, missing_target)

            res_must_exist = resolve_safe_path("prefix_link/dangling-leaf.txt", str(root), must_exist=True)
            self.assertIsNone(res_must_exist)

    def test_path_walk_cycles_direct_mutual_and_nested_directory_fail_closed(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td).resolve()

            # 1. Direct self-loop
            self_loop = root / "self-loop"
            _symlink_or_skip(self, self_loop, self_loop)
            self.assertIsNone(resolve_safe_path(str(self_loop), must_exist=False))
            self.assertIsNone(resolve_safe_path(str(self_loop), must_exist=True))

            # 2. 2-node mutual loop
            loop_a = root / "loop-a"
            loop_b = root / "loop-b"
            _symlink_or_skip(self, loop_b, loop_a)
            _symlink_or_skip(self, loop_a, loop_b)
            self.assertIsNone(resolve_safe_path(str(loop_a), must_exist=False))
            self.assertIsNone(resolve_safe_path(str(loop_b), must_exist=True))

            # 3. Nested directory cycle (expanding dir_a/cyc enters dir_b/cyc which re-enters dir_a/cyc)
            dir_a = root / "dir_a"
            dir_b = root / "dir_b"
            dir_a.mkdir()
            dir_b.mkdir()
            _symlink_or_skip(self, dir_b / "cyc" / "inner", dir_a / "cyc", target_is_directory=True)
            _symlink_or_skip(self, dir_a / "cyc" / "inner", dir_b / "cyc", target_is_directory=True)
            self.assertIsNone(resolve_safe_path("dir_a/cyc/file.txt", str(root), must_exist=False))
            self.assertIsNone(resolve_safe_path("dir_a/cyc/file.txt", str(root), must_exist=True))

    def test_path_walk_hop_limit_boundary_40_passes_41_fails_closed(self) -> None:
        self.assertEqual(DEFAULT_MAX_HOPS, 40)
        with tempfile.TemporaryDirectory() as td:
            root = Path(td).resolve()
            leaf = root / "leaf.txt"
            leaf.write_text("ok\n", encoding="utf-8")

            prev = leaf
            links: list[Path] = [leaf]
            for idx in range(1, DEFAULT_MAX_HOPS + 2):
                link = root / f"hop_{idx:02d}"
                _symlink_or_skip(self, prev, link)
                links.append(link)
                prev = link

            # Exactly 40 symlink hops resolves cleanly; 41 hops fails closed (None).
            self.assertEqual(resolve_safe_path(str(links[40]), must_exist=True), leaf)
            self.assertIsNone(resolve_safe_path(str(links[41]), must_exist=True))
            self.assertIsNone(resolve_safe_path(str(links[41]), must_exist=False))

    def test_path_walk_nul_byte_injection_fails_closed(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td).resolve()
            self.assertIsNone(resolve_safe_path("safe.txt\x00.md", str(root), must_exist=False))
            self.assertIsNone(resolve_safe_path("safe.txt\x00.md", str(root), must_exist=True))
            self.assertIsNone(resolve_safe_path("safe.txt", f"{root}\x00/evil", must_exist=False))

    def test_generator_symlink_output_refused_and_symlink_manifest_handled(self) -> None:
        manifest = {
            "meta": {"schemaVersion": "2.0"},
            "harnesses": {
                "sym-h": {
                    "tier": 2,
                    "configPath": {"posix": "~/.sym/hooks.json", "windows": "%USERPROFILE%\\.sym\\hooks.json"},
                    "timeoutUnit": "seconds",
                    "supportsSessionEnd": True,
                }
            },
            "capabilities": {"shell": {"sym-h": "sh"}},
            "hooks": [],
        }
        with tempfile.TemporaryDirectory() as td:
            root = Path(td).resolve()
            real_manifest = _write_json(root / "real-manifest.json", manifest)
            real_tool_ops = _write_json(root / "real-tool-ops.json", {"meta": {}, "tools": {}})

            # 1. Existing symlinked --output refused on --write and --check; external sentinel untouched
            sentinel = root / "external-sentinel.txt"
            sentinel.write_bytes(b"SENTINEL_UNTOUCHED\n")
            sym_out_existing = root / "out-link-existing.md"
            _symlink_or_skip(self, sentinel, sym_out_existing)

            w_exist = _run_generator(
                [
                    "--root",
                    str(root),
                    "--manifest",
                    str(real_manifest),
                    "--tool-ops",
                    str(real_tool_ops),
                    "--output",
                    str(sym_out_existing),
                    "--write",
                ]
            )
            self.assertEqual(w_exist.returncode, 2, _combined(w_exist))
            self.assertIn("symlink", w_exist.stderr.lower())
            self.assertEqual(sentinel.read_bytes(), b"SENTINEL_UNTOUCHED\n")

            c_exist = _run_generator(
                [
                    "--root",
                    str(root),
                    "--manifest",
                    str(real_manifest),
                    "--tool-ops",
                    str(real_tool_ops),
                    "--output",
                    str(sym_out_existing),
                    "--check",
                ]
            )
            self.assertEqual(c_exist.returncode, 2, _combined(c_exist))
            self.assertIn("symlink", c_exist.stderr.lower())

            # 2. Dangling symlinked --output refused; target never created
            missing_ext = root / "never-created-target.md"
            sym_out_dangling = root / "out-link-dangling.md"
            _symlink_or_skip(self, missing_ext, sym_out_dangling)
            w_dang = _run_generator(
                [
                    "--root",
                    str(root),
                    "--manifest",
                    str(real_manifest),
                    "--tool-ops",
                    str(real_tool_ops),
                    "--output",
                    str(sym_out_dangling),
                    "--write",
                ]
            )
            self.assertEqual(w_dang.returncode, 2, _combined(w_dang))
            self.assertIn("symlink", w_dang.stderr.lower())
            self.assertFalse(missing_ext.exists())

            # 3. Valid symlinked --manifest resolves cleanly for both --write and --check
            sym_manifest = root / "manifest-link.json"
            _symlink_or_skip(self, real_manifest, sym_manifest)
            out_regular = root / "matrix-from-symlink.md"
            w_sym_man = _run_generator(
                [
                    "--root",
                    str(root),
                    "--manifest",
                    str(sym_manifest),
                    "--tool-ops",
                    str(real_tool_ops),
                    "--output",
                    str(out_regular),
                    "--write",
                ]
            )
            self.assertEqual(w_sym_man.returncode, 0, _combined(w_sym_man))
            self.assertIn("`sym-h`", out_regular.read_text(encoding="utf-8"))

            c_sym_man = _run_generator(
                [
                    "--root",
                    str(root),
                    "--manifest",
                    str(sym_manifest),
                    "--tool-ops",
                    str(real_tool_ops),
                    "--output",
                    str(out_regular),
                    "--check",
                ]
            )
            self.assertEqual(c_sym_man.returncode, 0, _combined(c_sym_man))

            # 4. Dangling symlinked --manifest exits 2 cleanly with stderr diagnostic
            dangling_manifest = root / "dangling-manifest.json"
            _symlink_or_skip(self, root / "no-such-manifest.json", dangling_manifest)
            c_dang_man = _run_generator(
                [
                    "--root",
                    str(root),
                    "--manifest",
                    str(dangling_manifest),
                    "--tool-ops",
                    str(real_tool_ops),
                    "--output",
                    str(out_regular),
                    "--check",
                ]
            )
            self.assertEqual(c_dang_man.returncode, 2, _combined(c_dang_man))
            self.assertTrue(c_dang_man.stderr.strip())

    def test_intermediate_symlink_inside_root_refused_for_write_and_check(self) -> None:
        manifest = {
            "meta": {"schemaVersion": "2.0"},
            "harnesses": {
                "sym-h": {
                    "tier": 2,
                    "configPath": {"posix": "~/.sym/hooks.json", "windows": "%USERPROFILE%\\.sym\\hooks.json"},
                    "timeoutUnit": "seconds",
                    "supportsSessionEnd": True,
                }
            },
            "capabilities": {},
            "hooks": [],
        }
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            root = base / "repo"
            outside = base / "outside"
            outside.mkdir()
            _make_minimal_repo(root, manifest, {"meta": {}, "tools": {}})

            sym_dir = root / "reference"
            _symlink_or_skip(self, outside, sym_dir, target_is_directory=True)
            out_via_sym_dir = sym_dir / "harness-matrix.md"

            w = _run_generator(["--root", str(root), "--output", str(out_via_sym_dir), "--write"])
            self.assertEqual(w.returncode, 2, _combined(w))
            self.assertIn("symlink", w.stderr.lower())
            self.assertFalse((outside / "harness-matrix.md").exists())

            (outside / "harness-matrix.md").write_text("dummy\n", encoding="utf-8")
            c = _run_generator(["--root", str(root), "--output", str(out_via_sym_dir), "--check"])
            self.assertEqual(c.returncode, 2, _combined(c))
            self.assertIn("symlink", c.stderr.lower())

    def test_symlink_helper_is_module_level_and_reraises_non_privilege_errors(self) -> None:
        helper = globals().get("_symlink_or_skip")
        self.assertTrue(callable(helper), "_symlink_or_skip must be hoisted to module level")
        assert callable(helper)

        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            target = base / "target.txt"
            target.write_text("ok\n", encoding="utf-8")
            existing = base / "existing.txt"
            existing.write_text("already-here\n", encoding="utf-8")
            # Existing destination raises FileExistsError (OSError); must NOT skip on POSIX or Windows!
            with self.assertRaises(FileExistsError):
                helper(self, target, existing)

        # Simulate Windows non-privilege OSError -> must re-raise, NOT skip.
        non_priv_err = OSError(2, "No such file or directory")
        with mock.patch.object(os, "name", "nt"), mock.patch.object(os, "symlink", side_effect=non_priv_err):
            with self.assertRaises(OSError):
                helper(self, Path("a"), Path("b"))

        # Simulate Windows privilege error (winerror=1314) -> must skipTest.
        priv_err = OSError("privilege not held")
        priv_err.winerror = 1314  # type: ignore[attr-defined]
        with mock.patch.object(os, "name", "nt"), mock.patch.object(os, "symlink", side_effect=priv_err):
            with self.assertRaises(unittest.SkipTest):
                helper(self, Path("a"), Path("b"))

        # Verify no test method contains an inline except handler calling skipTest directly.
        suite_tree = ast.parse(Path(__file__).read_text(encoding="utf-8"))
        inline_skips: list[str] = []
        for node in ast.walk(suite_tree):
            if isinstance(node, ast.FunctionDef) and node.name.startswith("test_"):
                for sub in ast.walk(node):
                    if isinstance(sub, ast.ExceptHandler):
                        for stmt in ast.walk(sub):
                            if (
                                isinstance(stmt, ast.Call)
                                and isinstance(stmt.func, ast.Attribute)
                                and stmt.func.attr == "skipTest"
                            ):
                                inline_skips.append(f"{node.name}:{sub.lineno}")
        self.assertEqual(inline_skips, [], f"use module-level _symlink_or_skip instead: {inline_skips}")


if __name__ == "__main__":
    unittest.main()
