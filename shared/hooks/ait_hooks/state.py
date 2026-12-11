"""ait_hooks.state -- hardened temporary state-directory helper (PR #205 B-1/B-2).

Intent:
    Purpose: Provide one security-hardened temp state helper shared by
    compaction_handoff and subagent_skills_list under
    `${TMPDIR:-/tmp}/aitools-hooks-<sanitized_user>/<subdir>/`, enforcing
    `os.lstat` symlink rejection, effective-UID and POSIX `0o700` checks,
    exclusive `O_EXCL` atomic writes with UTF-8 LF bytes and `0o600` mode,
    exclusive marker creation, and non-symlink age pruning.
    Scope: Token sanitization, state directory validation/creation, atomic file
    writes, exclusive marker claims, and age-based regular-file pruning.
    NOT session scratch directories or hook telemetry (`runtime.py`).
    Audience: Stateful hook evaluators (`compaction_handoff`, `subagent_skills_list`)
    and `runtime.py`.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import os
import re
import stat
import tempfile
import time
from pathlib import Path

_UNSAFE_TOKEN_RE = re.compile(r"[^A-Za-z0-9._-]+", re.ASCII)


def sanitize_token(raw: str, default: str = "") -> str:
    """Map characters outside [A-Za-z0-9._-] to '_'; reject '', '.', '..'."""
    if not isinstance(raw, str) or not raw:
        return default
    cleaned = _UNSAFE_TOKEN_RE.sub("_", raw)
    if cleaned in ("", ".", ".."):
        return default
    return cleaned


def _current_user_token() -> str:
    raw_user = (
        os.environ.get("USER")
        or os.environ.get("USERNAME")
        or os.environ.get("LOGNAME")
        or "user"
    )
    return sanitize_token(raw_user, default="user")


def state_dir_path(subdir: str, tmp_root: Path | None = None) -> Path:
    """Return `<tmp>/aitools-hooks-<sanitized_user>/<sanitized_subdir>`."""
    safe_subdir = sanitize_token(subdir, default="")
    if not safe_subdir:
        raise ValueError(f"Invalid state subdir: {subdir!r}")

    if tmp_root is not None:
        base = Path(tmp_root)
    else:
        env_tmp = os.environ.get("TMPDIR", "").strip()
        if env_tmp:
            base = Path(env_tmp)
        else:
            base = Path(tempfile.gettempdir())

    return base / f"aitools-hooks-{_current_user_token()}" / safe_subdir


def dir_is_safe(path: Path) -> bool:
    """Check via os.lstat on the final component only that path is a safe dir.

    Checking only the final component preserves macOS `/tmp -> /private/tmp`
    while still rejecting symlinks, non-directories, foreign-owned directories,
    and POSIX group/other permission bits (`st_mode & 0o077 != 0`).
    """
    try:
        st = os.lstat(path)
    except OSError:
        return False

    if stat.S_ISLNK(st.st_mode):
        return False
    if not stat.S_ISDIR(st.st_mode):
        return False

    if os.name != "nt":
        if st.st_uid != os.geteuid():
            return False
        if (st.st_mode & 0o077) != 0:
            return False

    return True


def state_is_safe(state_dir: Path) -> bool:
    """Validate BOTH parent (`aitools-hooks-<user>`) and child subdir."""
    parent = state_dir.parent
    if parent == state_dir:
        return False
    return dir_is_safe(parent) and dir_is_safe(state_dir)


def ensure_state_dir(subdir: str, tmp_root: Path | None = None) -> Path:
    """Create parent and child state dirs with mode 0o700 and verify safety.

    Raises PermissionError if either parent or child is a symlink, non-dir,
    foreign-owned, or group/world accessible on POSIX.
    """
    target = state_dir_path(subdir, tmp_root=tmp_root)
    parent = target.parent
    tmp_base = parent.parent

    if not tmp_base.exists() and not tmp_base.is_symlink():
        tmp_base.mkdir(parents=True, exist_ok=True)

    for directory in (parent, target):
        try:
            st = os.lstat(directory)
        except FileNotFoundError:
            try:
                os.mkdir(directory, 0o700)
            except FileExistsError:
                pass
        else:
            if stat.S_ISLNK(st.st_mode):
                raise PermissionError(f"Refusing symlink state directory: {directory}")
            if not stat.S_ISDIR(st.st_mode):
                raise PermissionError(f"State path is not a directory: {directory}")

    if not state_is_safe(target):
        raise PermissionError(f"Unsafe state directory: {target}")

    return target


def write_atomic(path: Path, data: bytes | str) -> None:
    """Atomically write UTF-8 LF bytes through an O_EXCL 0o600 temp file.

    Any pre-existing regular file or dangling symlink at `<path>.tmp.<pid>` is
    unlinked before opening with `O_WRONLY | O_CREAT | O_EXCL`. Line endings
    are normalized to LF so Windows never writes CRLF.
    """
    if isinstance(data, str):
        payload = data.replace("\r\n", "\n").encode("utf-8")
    else:
        payload = bytes(data).replace(b"\r\n", b"\n")

    tmp_path = path.parent / f"{path.name}.tmp.{os.getpid()}"
    try:
        os.lstat(tmp_path)
    except FileNotFoundError:
        pass
    else:
        os.unlink(tmp_path)

    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL
    if hasattr(os, "O_BINARY"):
        flags |= os.O_BINARY
    if hasattr(os, "O_NOFOLLOW"):
        flags |= os.O_NOFOLLOW

    fd = os.open(tmp_path, flags, 0o600)
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(payload)
        if os.name != "nt":
            os.chmod(tmp_path, 0o600)
        os.replace(tmp_path, path)
    except BaseException:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
        raise


def claim_exclusive_marker(path: Path) -> bool:
    """Create an exclusive 0o600 marker file.

    Returns True if created, False if it already exists, and re-raises any
    other OSError.
    """
    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL
    if hasattr(os, "O_BINARY"):
        flags |= os.O_BINARY
    if hasattr(os, "O_NOFOLLOW"):
        flags |= os.O_NOFOLLOW

    try:
        fd = os.open(path, flags, 0o600)
    except FileExistsError:
        return False

    try:
        os.close(fd)
        if os.name != "nt":
            os.chmod(path, 0o600)
    except OSError:
        raise
    return True


def prune_old_files(
    state_dir: Path,
    max_age_days: int = 7,
    suffixes: tuple[str, ...] | None = None,
) -> list[str]:
    """Unlink regular files older than max_age_days; never follow/delete symlinks.

    Returns a list of non-fatal warning strings if any entry fails to inspect
    or unlink.
    """
    warnings: list[str] = []
    cutoff = time.time() - (max_age_days * 86400)

    try:
        entries = list(state_dir.iterdir())
    except OSError as exc:
        warnings.append(f"cannot list state dir {state_dir}: {exc}")
        return warnings

    for entry in entries:
        try:
            st = os.lstat(entry)
        except OSError as exc:
            warnings.append(f"cannot stat {entry}: {exc}")
            continue

        if stat.S_ISLNK(st.st_mode):
            continue
        if not stat.S_ISREG(st.st_mode):
            continue
        if suffixes is not None and not any(entry.name.endswith(sfx) for sfx in suffixes):
            continue
        if st.st_mtime < cutoff:
            try:
                os.unlink(entry)
            except FileNotFoundError:
                pass
            except OSError as exc:
                warnings.append(f"cannot unlink {entry}: {exc}")

    return warnings
