#!/usr/bin/env python3
"""check-hook-parity.py -- Hook-registration parity and manifest v2.0 audit (check-post-push step 32).

Intent:
    Purpose: Verify that `shared/hooks/hooks-manifest.json` conforms to schemaVersion 2.0,
    every declared Python module and subprocess script plus `dispatch.py` exists under
    `<manifest_dir>/`, `scripts/register-hooks.py` and `scripts/setup-user-hooks.{sh,ps1}`
    are manifest-driven with zero hardcoded hook IDs or legacy filenames, and
    `scripts/build-deploy.sh` (when passed) reads `hooks-manifest.json` with zero literal
    hook filenames or hook IDs outside comments.
    Scope: Static parity and manifest integrity audit for CI and check-post-push step 32.
    NOT runtime hook execution tests (`tests/hooks/test-register-hooks.py`).
    Audience: CI across macOS/Linux/Windows, check-post-push.{sh,ps1}, and maintainers.

Usage:
    check-hook-parity.py <manifest.json> <setup-user-hooks.sh> <setup-user-hooks.ps1> [<build-deploy.sh>] [<register-hooks.py>]
    check-hook-parity.py --help

Exit 0 + a one-line OK summary on stdout if all invariants hold; exit 1 + issues if not;
exit 2 on bad usage.
Platform: macOS, Linux, Windows (Python 3.10+ stdlib only, no OS guard).
"""

from __future__ import annotations

import ast
import io
import json
import re
import sys
import tokenize
from pathlib import Path
from typing import Any


def strip_full_line_comments(text: str) -> str:
    """Drop lines whose first non-blank character is '#' (shell comments)."""
    return "\n".join(ln for ln in text.splitlines() if not re.match(r"^\s*#", ln))


def strip_python_comments_and_docstrings(text: str) -> str:
    """Strip Python `#` comments and module/class/function docstring literals."""
    docstring_lines: set[tuple[int, int]] = set()
    try:
        tree = ast.parse(text)
        for node in ast.walk(tree):
            if isinstance(node, (ast.Module, ast.ClassDef, ast.FunctionDef, ast.AsyncFunctionDef)):
                if node.body and isinstance(node.body[0], ast.Expr):
                    val = node.body[0].value
                    if isinstance(val, ast.Constant) and isinstance(val.value, str):
                        docstring_lines.add((node.body[0].lineno, node.body[0].col_offset))
    except SyntaxError:
        pass

    out_parts: list[str] = []
    try:
        tokens = tokenize.generate_tokens(io.StringIO(text).readline)
        for tok in tokens:
            if tok.type == tokenize.COMMENT:
                continue
            if tok.type == tokenize.STRING and tok.start in docstring_lines:
                continue
            out_parts.append(tok.string)
            if tok.type not in (tokenize.NL, tokenize.NEWLINE, tokenize.INDENT, tokenize.DEDENT):
                out_parts.append(" ")
        return "".join(out_parts)
    except tokenize.TokenError:
        return strip_full_line_comments(text)


def literal_names(text: str, names: set[str]) -> list[str]:
    """Return names that occur in text as whole tokens (not inside a longer identifier)."""
    found: list[str] = []
    for name in sorted(names):
        if not name:
            continue
        pattern = r"(?<![\w.-])" + re.escape(name) + r"(?![\w.-])"
        if re.search(pattern, text):
            found.append(name)
    return found


def main(argv: list[str] | None = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    if args and args[0] in ("--help", "-h"):
        print((__doc__ or "").strip())
        return 0
    if len(args) not in (3, 4, 5):
        print(
            "usage: check-hook-parity.py <manifest> <sh_setup> <ps1_setup> "
            "[<build_deploy>] [<register_hooks>]"
        )
        return 2

    manifest_path = Path(args[0])
    sh_path = Path(args[1])
    ps1_path = Path(args[2])
    bd_path: Path | None = Path(args[3]) if len(args) >= 4 else None
    reg_path: Path = Path(args[4]) if len(args) == 5 else (sh_path.resolve().parent / "register-hooks.py")

    try:
        mdata: Any = json.loads(manifest_path.read_text(encoding="utf-8"))
        sh_text = sh_path.read_text(encoding="utf-8")
        ps1_text = ps1_path.read_text(encoding="utf-8")
        bd_text: str | None = bd_path.read_text(encoding="utf-8") if bd_path is not None else None
    except (OSError, ValueError) as exc:
        print(f"parity audit error: {exc}")
        return 1

    issues: list[str] = []

    # 1. Validate manifest v2.0 schema
    if not isinstance(mdata, dict):
        print("parity audit error: manifest root must be a JSON object")
        return 1

    meta = mdata.get("meta")
    schema_ver = meta.get("schemaVersion") if isinstance(meta, dict) else None
    if schema_ver != "2.0":
        issues.append(f"manifest: expected meta.schemaVersion '2.0', got {schema_ver!r}")

    hooks = mdata.get("hooks")
    if not isinstance(hooks, list) or len(hooks) == 0:
        issues.append("manifest: missing or empty hooks[]")
        hooks = []

    if not isinstance(mdata.get("harnesses"), dict) or not mdata["harnesses"]:
        issues.append("manifest: missing or empty harnesses object")
    if not isinstance(mdata.get("capabilities"), dict) or not mdata["capabilities"]:
        issues.append("manifest: missing or empty capabilities object")
    if not isinstance(mdata.get("retired"), list):
        issues.append("manifest: missing retired[] list")
    if not isinstance(mdata.get("migrated_legacy"), list):
        issues.append("manifest: missing migrated_legacy[] list")

    # 2. Verify dispatch.py and every manifest module/script resolves to a file under <manifest_dir>/
    manifest_dir = manifest_path.resolve().parent
    if not (manifest_dir / "dispatch.py").is_file():
        issues.append(f"manifest: missing dispatcher {manifest_dir / 'dispatch.py'}")

    hook_ids: set[str] = set()
    subprocess_basenames: set[str] = set()
    for idx, entry in enumerate(hooks):
        if not isinstance(entry, dict):
            issues.append(f"manifest: hooks[{idx}] is not an object")
            continue
        hid = entry.get("id")
        if not isinstance(hid, str) or not hid.strip():
            issues.append(f"manifest: hooks[{idx}] missing string id")
        else:
            hook_ids.add(hid.strip())

        if entry.get("runner") == "subprocess":
            script_rel = entry.get("script")
            if not isinstance(script_rel, str) or not script_rel.strip():
                issues.append(f"manifest: subprocess hook {hid!r} missing script")
            else:
                target = manifest_dir / script_rel.strip()
                if not target.is_file():
                    issues.append(f"manifest: subprocess script missing: {script_rel.strip()}")
                subprocess_basenames.add(Path(script_rel.strip()).name)
        else:
            mod = entry.get("module")
            if not isinstance(mod, str) or not mod.strip():
                issues.append(f"manifest: hook {hid!r} missing module")
            else:
                mod_rel = mod.strip().replace(".", "/") + ".py"
                if not (manifest_dir / mod_rel).is_file():
                    issues.append(f"manifest: Python module missing: {mod_rel}")

    retired_names: set[str] = {
        Path(x.strip()).name
        for x in (mdata.get("retired") or [])
        if isinstance(x, str) and x.strip()
    }
    migrated_names: set[str] = {
        Path(x.strip()).name
        for x in (mdata.get("migrated_legacy") or [])
        if isinstance(x, str) and x.strip()
    }
    legacy_filenames: set[str] = retired_names | migrated_names | subprocess_basenames
    forbidden_tokens: set[str] = hook_ids | legacy_filenames

    # 3. Validate register-hooks.py
    if not reg_path.is_file():
        issues.append(f"register-hooks: missing file {reg_path}")
    else:
        try:
            reg_text = reg_path.read_text(encoding="utf-8")
        except OSError as exc:
            issues.append(f"register-hooks: unreadable ({exc})")
            reg_text = ""
        if reg_text:
            reg_code = strip_python_comments_and_docstrings(reg_text)
            if "hooks-manifest.json" not in reg_code:
                issues.append("register-hooks: does not read hooks-manifest.json")
            reg_hard = literal_names(reg_code, forbidden_tokens)
            if reg_hard:
                issues.append(
                    "register-hooks: hardcoded hook id/filename(s) [" + ",".join(reg_hard) + "]"
                )

    # 4. Validate setup-user-hooks.sh and setup-user-hooks.ps1
    sh_code = strip_full_line_comments(sh_text)
    ps1_code = strip_full_line_comments(ps1_text)

    if "hooks-manifest.json" not in sh_code:
        issues.append("bash: does not reference hooks-manifest.json")
    if "register-hooks.py" not in sh_code:
        issues.append("bash: does not invoke register-hooks.py")
    if "hooks-manifest.json" not in ps1_code:
        issues.append("ps1: does not reference hooks-manifest.json")
    if "register-hooks.py" not in ps1_code:
        issues.append("ps1: does not invoke register-hooks.py")

    if re.search(r"\bmergeHookEntry\b", sh_code):
        issues.append("bash: hardcoded mergeHookEntry resurfaced")
    if re.search(r"\bMergeHookEntry\b", ps1_code):
        issues.append("ps1: hardcoded MergeHookEntry resurfaced")

    sh_hard = literal_names(sh_code, forbidden_tokens)
    if sh_hard:
        issues.append("bash: hardcoded hook id/filename(s) [" + ",".join(sh_hard) + "]")
    ps1_hard = literal_names(ps1_code, forbidden_tokens)
    if ps1_hard:
        issues.append("ps1: hardcoded hook id/filename(s) [" + ",".join(ps1_hard) + "]")

    # 5. Validate build-deploy.sh (optional 4th arg)
    if bd_text is not None:
        bd_code = strip_full_line_comments(bd_text)
        if "hooks-manifest.json" not in bd_code:
            issues.append("build-deploy: does not read hooks-manifest.json (outside comments)")
        bd_hard = literal_names(bd_code, forbidden_tokens)
        if bd_hard:
            issues.append("build-deploy: hardcoded hook id/filename(s) [" + ",".join(bd_hard) + "]")

    if issues:
        print("; ".join(issues))
        return 1

    scope = (
        "manifest v2 + register-hooks + bash + ps1"
        if bd_text is None
        else "manifest v2 + register-hooks + bash + ps1 + build-deploy"
    )
    print(f"{scope} verified ({len(hooks)} hook entries)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
