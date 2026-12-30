"""ait_hooks.lib.path_walk -- component-wise symlink-aware path resolution.

Intent:
    Purpose: Resolve hook target paths component-by-component left-to-right,
    anchored strictly to payload `raw_cwd` (never `os.getcwd()`), expanding
    every intermediate symlink before processing `..` so lexical collapse
    cannot bypass path-based hooks (`viewsesh#450/#455`), and failing closed
    (`None`) on NUL bytes, symlink cycles, or more than `max_hops` (default 40)
    symlink expansions.
    Scope: `DEFAULT_MAX_HOPS` and `resolve_safe_path()`. Supports synthetic
    non-existent paths and dangling symlinks (`must_exist=False`), real path
    verification (`must_exist=True`), Windows backslash/drive paths across
    platforms, and native POSIX filenames containing literal backslashes.
    NOT hook policy matching (`ait_hooks/hooks/`).
    Audience: Hook evaluators (`sh_file_fixup`, `glossary_skill_guard`,
    `delegation_duty_guard`, `partial_read_guard`) and core hook tests.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import os
import re
import stat
from collections import deque
from dataclasses import dataclass
from pathlib import Path

DEFAULT_MAX_HOPS = 40

_WIN_DRIVE_RE = re.compile(r"^([A-Za-z]:)(?:/(.*))?$")
_WIN_UNC_RE = re.compile(r"^//([^/]+)/([^/]+)(?:/(.*))?$")


@dataclass(frozen=True)
class _EndLink:
    """Worklist sentinel marking completion of one active symlink expansion."""

    key: str


def _strip_win_extended_prefix(path_str: str) -> str:
    """Strip Windows `\\\\?\\` / `\\\\?\\UNC\\` extended-length prefixes."""
    if os.name != "nt":
        return path_str
    if path_str.startswith("\\\\?\\UNC\\"):
        return "\\\\" + path_str[8:]
    if path_str.startswith("\\\\?\\"):
        return path_str[4:]
    return path_str


def _is_symlink_stat(st: os.stat_result) -> bool:
    """Return True if `st` represents a symlink (or Windows directory junction)."""
    if stat.S_ISLNK(st.st_mode):
        return True
    mount_tag = getattr(stat, "IO_REPARSE_TAG_MOUNT_POINT", 0)
    if mount_tag and getattr(st, "st_reparse_tag", 0) == mount_tag:
        return True
    return False


def _split_native(path_str: str) -> tuple[str, str, list[str]]:
    """Split `path_str` into `(drive, root, segments)` using native OS semantics."""
    if os.name != "nt":
        root = "/" if path_str.startswith("/") else ""
        segs = [seg for seg in path_str.split("/") if seg]
        return "", root, segs

    cleaned = _strip_win_extended_prefix(path_str)
    drive, tail = os.path.splitdrive(cleaned)
    root = "\\" if (tail and tail[0] in ("\\", "/")) else ""
    segs = [seg for seg in re.split(r"[\\/]+", tail) if seg]
    return drive, root, segs


def _collapse_lexical_relative(segs: list[str]) -> list[str]:
    """Lexically collapse `.` and `..` segments in a relative path without dropping leading `..`."""
    out: list[str] = []
    for seg in segs:
        if not seg or seg == ".":
            continue
        if seg == "..":
            if out and out[-1] != "..":
                out.pop()
            else:
                out.append("..")
        else:
            out.append(seg)
    return out


def _collapse_lexical_rooted(segs: list[str]) -> list[str]:
    """Lexically collapse `.` and `..` segments under a fixed root without popping above root."""
    out: list[str] = []
    for seg in segs:
        if not seg or seg == ".":
            continue
        if seg == "..":
            if out:
                out.pop()
        else:
            out.append(seg)
    return out


def _normalize_windows_lexical_on_posix(norm_path: str) -> Path | None:
    """Normalize a forward-slash Windows drive or UNC path lexically on POSIX."""
    m_drive = _WIN_DRIVE_RE.match(norm_path)
    if m_drive:
        drive = m_drive.group(1)
        rest = m_drive.group(2) or ""
        collapsed = _collapse_lexical_rooted([seg for seg in rest.split("/") if seg])
        if collapsed:
            return Path(f"{drive}/" + "/".join(collapsed))
        return Path(f"{drive}/")

    m_unc = _WIN_UNC_RE.match(norm_path)
    if m_unc:
        server, share, rest = m_unc.group(1), m_unc.group(2), m_unc.group(3) or ""
        collapsed = _collapse_lexical_rooted([seg for seg in rest.split("/") if seg])
        prefix = f"//{server}/{share}"
        if collapsed:
            return Path(f"{prefix}/" + "/".join(collapsed))
        return Path(prefix)

    return None


def _walk_anchored(
    anchor: Path,
    start_parts: list[str],
    segments: list[str],
    *,
    max_hops: int,
    must_exist: bool,
) -> tuple[Path | None, bool, bool, int]:
    """Walk `segments` left-to-right from `(anchor, start_parts)`, expanding symlinks before `..`.

    Returns `(resolved_path, hit_fs_leaf_or_bs_symlink, failed_closed, hops_used)`.
    """
    resolved_parts = list(start_parts)
    pending: deque[str | _EndLink] = deque(segments)
    active_links: set[str] = set()
    hops = 0
    followed_bs_symlink = False
    last_was_nondir = False

    if segments and must_exist:
        start_path = anchor.joinpath(*resolved_parts) if resolved_parts else anchor
        try:
            start_st = os.lstat(start_path)
            last_was_nondir = not stat.S_ISDIR(start_st.st_mode)
        except (FileNotFoundError, NotADirectoryError):
            return None, False, False, hops
        except (OSError, ValueError):
            return None, False, True, hops

    while pending:
        item = pending.popleft()
        if isinstance(item, _EndLink):
            active_links.discard(item.key)
            continue

        if not item or item == ".":
            if must_exist and last_was_nondir:
                return None, False, True, hops
            continue

        if item == "..":
            if must_exist and last_was_nondir:
                return None, False, True, hops
            if resolved_parts:
                resolved_parts.pop()
            last_was_nondir = False
            continue

        if must_exist and last_was_nondir:
            return None, False, True, hops

        candidate = anchor.joinpath(*resolved_parts, item)
        try:
            st = os.lstat(candidate)
        except (FileNotFoundError, NotADirectoryError):
            st = None
        except (OSError, ValueError):
            return None, False, True, hops

        if st is not None and _is_symlink_stat(st):
            hops += 1
            if hops > max_hops:
                return None, False, True, hops
            link_key = os.path.normcase(str(candidate))
            if link_key in active_links:
                return None, False, True, hops
            try:
                target_str = os.readlink(candidate)
            except OSError:
                return None, False, True, hops
            if not target_str or "\x00" in target_str:
                return None, False, True, hops

            if "\\" in item:
                followed_bs_symlink = True

            active_links.add(link_key)
            t_drive, t_root, t_segs = _split_native(target_str)
            pending.appendleft(_EndLink(link_key))
            for seg in reversed(t_segs):
                pending.appendleft(seg)

            if os.name != "nt":
                if t_root:
                    anchor = Path("/")
                    resolved_parts.clear()
            else:
                if t_drive and t_root:
                    anchor = Path(t_drive + t_root)
                    resolved_parts.clear()
                elif t_root and not t_drive:
                    anchor = Path(anchor.drive + t_root) if anchor.drive else Path(t_root)
                    resolved_parts.clear()
                elif t_drive and not t_root:
                    if anchor.drive.lower() != t_drive.lower():
                        return None, False, True, hops

            last_was_nondir = False
            continue

        if st is None and must_exist:
            return None, False, False, hops

        resolved_parts.append(item)
        last_was_nondir = st is not None and not stat.S_ISDIR(st.st_mode)

    final_path = anchor.joinpath(*resolved_parts) if resolved_parts else anchor
    try:
        os.lstat(final_path)
        leaf_exists = True
    except (FileNotFoundError, NotADirectoryError):
        leaf_exists = False
    except (OSError, ValueError):
        return None, False, True, hops

    if must_exist and not leaf_exists:
        return None, False, False, hops

    return final_path, (leaf_exists or followed_bs_symlink), False, hops


def _resolve_native_pass(
    path_str: str,
    cwd_str: str,
    *,
    max_hops: int,
    must_exist: bool,
) -> tuple[Path | None, bool, bool]:
    """Run one native component-wise resolution pass without touching `os.getcwd()`."""
    p_drive, p_root, p_segs = _split_native(path_str)

    # 1. Absolute native path: ignore raw_cwd completely.
    if (os.name != "nt" and p_root) or (os.name == "nt" and p_drive and p_root):
        anchor = Path(p_drive + p_root) if os.name == "nt" else Path("/")
        res_path, hit_fs, failed_closed, _ = _walk_anchored(
            anchor, [], p_segs, max_hops=max_hops, must_exist=must_exist
        )
        return res_path, hit_fs, failed_closed

    # 2. Windows root-only path (e.g. `/x/registries/glossary.json` on Windows):
    #    inherit drive from raw_cwd if available, otherwise resolve lexically when must_exist=False.
    if os.name == "nt" and p_root and not p_drive:
        if cwd_str:
            c_drive, _, _ = _split_native(cwd_str)
            if c_drive:
                res_path, hit_fs, failed_closed, _ = _walk_anchored(
                    Path(c_drive + "\\"),
                    [],
                    p_segs,
                    max_hops=max_hops,
                    must_exist=must_exist,
                )
                return res_path, hit_fs, failed_closed
        if must_exist:
            return None, False, False
        collapsed = _collapse_lexical_rooted(p_segs)
        return Path("/" + "/".join(collapsed)), False, False

    # 3. Relative path (or Windows drive-relative path): anchor strictly to raw_cwd.
    if not cwd_str:
        if must_exist:
            return None, False, False
        collapsed = _collapse_lexical_relative(p_segs)
        if os.name == "nt" and p_drive:
            return Path(p_drive + ("\\".join(collapsed) if collapsed else "")), False, False
        return (Path(*collapsed) if collapsed else Path(".")), False, False

    c_drive, c_root, c_segs = _split_native(cwd_str)
    cwd_is_abs = bool(c_root) if os.name != "nt" else bool(c_drive and c_root)
    if not cwd_is_abs:
        if must_exist:
            return None, False, False
        if os.name == "nt" and p_drive and c_drive and p_drive.lower() != c_drive.lower():
            return None, False, False
        collapsed = _collapse_lexical_relative([*c_segs, *p_segs])
        return (Path(*collapsed) if collapsed else Path(".")), False, False

    if os.name == "nt" and p_drive and c_drive.lower() != p_drive.lower():
        if must_exist:
            return None, False, False
        collapsed = _collapse_lexical_relative(p_segs)
        return Path(p_drive + ("\\".join(collapsed) if collapsed else "")), False, False

    cwd_anchor = Path(c_drive + c_root) if os.name == "nt" else Path("/")
    resolved_cwd, _, cwd_failed_closed, cwd_hops = _walk_anchored(
        cwd_anchor,
        [],
        c_segs,
        max_hops=max_hops,
        must_exist=must_exist,
    )
    if cwd_failed_closed:
        return None, False, True
    if resolved_cwd is None:
        return None, False, False

    remaining_hops = max_hops - cwd_hops
    rc_drive, rc_root, rc_segs = _split_native(str(resolved_cwd))
    base_anchor = Path(rc_drive + rc_root) if os.name == "nt" else Path("/")
    res_path, hit_fs, failed_closed, _ = _walk_anchored(
        base_anchor,
        rc_segs,
        p_segs,
        max_hops=remaining_hops,
        must_exist=must_exist,
    )
    return res_path, hit_fs, failed_closed


def resolve_safe_path(
    raw_path: str,
    raw_cwd: str = "",
    *,
    max_hops: int = DEFAULT_MAX_HOPS,
    must_exist: bool = False,
) -> Path | None:
    """Resolve `raw_path` component-wise anchored to `raw_cwd` without consulting `os.getcwd()`.

    - Expands every intermediate symlink left-to-right BEFORE evaluating `..`.
    - Fails closed (`None`) on empty `raw_path`, NUL bytes, symlink cycles,
      `> max_hops` symlink expansions, or non-ENOENT stat/readlink errors.
    - When `must_exist=False`, supports synthetic non-existent paths and
      dangling symlinks (expanding any real symlink prefixes first).
    - When `must_exist=True`, returns `None` if the resolved target does not
      exist on disk, traverses a non-directory file, is relative with no
      absolute `raw_cwd`, or is a Windows drive path on POSIX.
    - On POSIX, preserves literal `\\` in real filenames when the native path
      exists, and falls back to Windows backslash normalization otherwise.
    """
    if not isinstance(raw_path, str) or not raw_path or "\x00" in raw_path:
        return None
    if not isinstance(raw_cwd, str) or "\x00" in raw_cwd:
        return None
    if max_hops < 0:
        return None

    native_path, hit_fs, failed_closed = _resolve_native_pass(
        raw_path,
        raw_cwd,
        max_hops=max_hops,
        must_exist=must_exist,
    )
    if failed_closed:
        return None

    if os.name == "nt":
        return native_path

    # On POSIX: if the native path exists (or followed a literal-backslash symlink),
    # return it directly so literal `\` filenames remain intact.
    if hit_fs and native_path is not None:
        return native_path

    # Cross-platform Windows path handling on POSIX (backslash paths or forward-slash `C:/...`).
    has_backslash = "\\" in raw_path or "\\" in raw_cwd
    norm_path = raw_path.replace("\\", "/") if "\\" in raw_path else raw_path
    norm_cwd = raw_cwd.replace("\\", "/") if "\\" in raw_cwd else raw_cwd
    is_win_drive = bool(_WIN_DRIVE_RE.match(norm_path))
    is_win_unc = raw_path.startswith("\\\\") and bool(_WIN_UNC_RE.match(norm_path))

    if is_win_drive or is_win_unc:
        if must_exist:
            return None
        return _normalize_windows_lexical_on_posix(norm_path)

    cwd_win_drive = _WIN_DRIVE_RE.match(norm_cwd) if norm_cwd else None
    cwd_win_unc = (
        _WIN_UNC_RE.match(norm_cwd) if (raw_cwd.startswith("\\\\") or norm_cwd.startswith("//")) else None
    )
    if (cwd_win_drive is not None or cwd_win_unc is not None) and (
        raw_path.startswith("\\") or not norm_path.startswith("/")
    ):
        if must_exist:
            return None
        if raw_path.startswith("\\"):
            if cwd_win_drive is not None:
                return _normalize_windows_lexical_on_posix(f"{cwd_win_drive.group(1)}{norm_path}")
            assert cwd_win_unc is not None
            return _normalize_windows_lexical_on_posix(
                f"//{cwd_win_unc.group(1)}/{cwd_win_unc.group(2)}{norm_path}"
            )
        return _normalize_windows_lexical_on_posix(f"{norm_cwd.rstrip('/')}/{norm_path}")

    if has_backslash:
        fb_path, _, fb_failed_closed = _resolve_native_pass(
            norm_path,
            norm_cwd,
            max_hops=max_hops,
            must_exist=must_exist,
        )
        if fb_failed_closed:
            return None
        return fb_path

    return native_path


__all__ = ["DEFAULT_MAX_HOPS", "resolve_safe_path"]
