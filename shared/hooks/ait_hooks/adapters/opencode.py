"""ait_hooks.adapters.opencode -- OpenCode V2 ingress/egress/plugin-ts adapter.

Intent:
    Purpose: Implement Option C OpenCode V2 TypeScript-plugin hook architecture
    (Me7bd-004 §4.2): normalize OpenCode V2 `tool.before` / `tool.execute.before`,
    `tool.after` / `tool.execute.after`, `permission.evaluate`,
    `shell.create.before`, and session lifecycle events (`session.context`,
    `session.prompt`, `session.compaction`, `session.compaction.ended`,
    `session.created`, `subagent.created`, `session.idle`,
    `session.execution.*`, `session.archived`, `session.deleted`,
    `location.shutdown`) into `CanonicalEvent`, emit strict single-line compact
    JSON verdicts (`{"action":"allow"|"deny"|"ask"|"continue", ...}`) with exit
    code 0 and empty stderr, and generate the thin strictly-async
    `@opencode/plugin` `Plugin.define` TypeScript shim (`index.ts` +
    `package.json`) deployed by `register-hooks.py` (`registrationMode:
    "plugin-ts"`).
    Scope: `OpenCodeAdapter` implementation and TS plugin template generation
    only. NOT adapter registry wiring (`adapters/__init__.py`) or file
    deployment (`scripts/register-hooks.py`).
    Audience: `shared/hooks/dispatch.py`, `scripts/register-hooks.py`, and
    `tests/hooks/test-ait-hooks-opencode.py`.

Platform: macOS, Linux, Windows (Python 3.10+ stdlib only).
"""

from __future__ import annotations

import json
import re
from collections.abc import Mapping
from pathlib import Path
from typing import Any

from ait_hooks.adapters.base import HarnessAdapter, extract_read_range, extract_tool_response
from ait_hooks.ir import CanonicalEvent, Capability, EventType, HookVerdict
from ait_hooks.runtime import RuntimeContext

DEFAULT_TIMEOUT_SEC = 15

_NATIVE_TO_CANONICAL_EVENT: dict[str, EventType] = {
    "tool.before": "pre_tool_use",
    "tool.execute.before": "pre_tool_use",
    "permission.evaluate": "pre_tool_use",
    "shell.create.before": "pre_tool_use",
    "tool.after": "post_tool_use",
    "tool.execute.after": "post_tool_use",
    "session.context": "pre_model",
    "context": "pre_model",
    "session.prompt": "prompt_submit",
    "prompt": "prompt_submit",
    "session.compaction": "pre_compact",
    "compaction": "pre_compact",
    "session.compaction.ended": "post_compact",
    "session.created": "session_start",
    "subagent.created": "subagent_start",
    "session.idle": "stop",
    "session.execution.succeeded": "stop",
    "session.execution.failed": "stop",
    "session.execution.interrupted": "stop",
    "session.archived": "session_end",
    "session.deleted": "session_end",
    "location.shutdown": "session_end",
    # Canonical pass-through names
    "pre_tool_use": "pre_tool_use",
    "post_tool_use": "post_tool_use",
    "pre_model": "pre_model",
    "prompt_submit": "prompt_submit",
    "pre_compact": "pre_compact",
    "post_compact": "post_compact",
    "session_start": "session_start",
    "subagent_start": "subagent_start",
    "stop": "stop",
    "session_end": "session_end",
}

# Native plugin events the generated index.ts dispatches for each canonical
# event (read via AST by scripts/generate-harness-matrix.py for the matrix;
# not used at runtime). `prompt_submit` is absent: index.ts dispatches no
# `session.prompt` hook.
_CANONICAL_TO_NATIVE_EVENT: dict[str, str] = {
    "session_start": "session.created",
    "session_end": "session.archived / session.deleted / location.shutdown",
    "subagent_start": "subagent.created",
    "pre_compact": "session.compaction",
    "post_compact": "session.compaction.ended",
    "pre_model": "session.context",
    "pre_tool_use": "tool.execute.before / permission.evaluate",
    "post_tool_use": "tool.execute.after",
    "stop": "session.idle / session.execution.*",
}

_IDLE_STOP_EVENTS: frozenset[str] = frozenset({"session.idle", "session.execution.succeeded"})

_TOOL_DISPLAY_NAMES: dict[Capability, str] = {
    "shell": "shell",
    "file_read": "read",
    "file_write": "write/edit/patch",
    "file_search": "glob/grep",
    "subagent": "subagent",
    "workflow": "execute",
    "mcp": "MCP",
    "other": "tool",
}

_DEFAULT_CAPABILITY_MATCHERS: dict[str, str] = {
    "shell": "shell",
    "file_read": "read",
    "file_write": "edit|write|patch",
    "file_search": "glob|grep",
    "subagent": "subagent",
    "workflow": "execute",
    "mcp": "[^_]+_.*",
}

_SHELL_TOOLS: frozenset[str] = frozenset({"shell", "bash"})
_FILE_WRITE_TOOLS: frozenset[str] = frozenset({"write", "edit", "patch"})
_FILE_SEARCH_TOOLS: frozenset[str] = frozenset({"glob", "grep"})
_KNOWN_NON_MCP_TOOLS: frozenset[str] = frozenset(
    {
        "shell",
        "bash",
        "read",
        "write",
        "edit",
        "patch",
        "glob",
        "grep",
        "subagent",
        "execute",
        "skill",
        "webfetch",
        "websearch",
        "todowrite",
        "todoread",
        "question",
        "list",
        "lsp",
        "batch",
    }
)
_TRUNC_META_BOOL_KEYS: tuple[str, ...] = (
    "truncated",
    "is_truncated",
    "isTruncated",
    "has_more",
    "hasMore",
    "partial",
)
_REGEX_META_CHARS = frozenset("*+?[]()^$\\.")

_PATCH_UPDATE_RE = re.compile(r"^\*\*\* Update File:\s*(.+)$")
_PATCH_ADD_RE = re.compile(r"^\*\*\* Add File:\s*(.+)$")
_PATCH_MOVE_RE = re.compile(r"^\*\*\* Move to:\s*(.+)$")
_UNIFIED_PLUS_RE = re.compile(r"^\+\+\+\s+(.+)$")


def _first_non_empty_str(mapping: Mapping[str, Any], *keys: str) -> str:
    for key in keys:
        val = mapping.get(key)
        if isinstance(val, str) and val:
            return val
    return ""


def _json_line(payload: Mapping[str, Any]) -> str:
    return json.dumps(payload, separators=(",", ":"), ensure_ascii=False) + "\n"


def _normalize_posix_path(path_or_str: str | Path) -> str:
    return str(path_or_str).replace("\\", "/")


def _normalize_windows_path(path_or_str: str | Path) -> str:
    return str(path_or_str).replace("/", "\\")


def _is_mcp_tool(tool_name: str) -> bool:
    if not tool_name:
        return False
    low = tool_name.lower()
    if low in _KNOWN_NON_MCP_TOOLS:
        return False
    if low.startswith(("mcp__", "mcp_")):
        return True
    if "_" in tool_name and not tool_name.startswith("_") and not tool_name.endswith("_"):
        return True
    return False


def _extract_patch_file_path(patch_text: str) -> str:
    """Extract target file path from OpenCode/GPT `patch` text, prioritizing `.sh` paths."""
    if not isinstance(patch_text, str) or not patch_text.strip():
        return ""
    candidates: list[str] = []
    for raw_line in patch_text.splitlines():
        line = raw_line.strip()
        for pat in (_PATCH_MOVE_RE, _PATCH_ADD_RE, _PATCH_UPDATE_RE):
            m = pat.match(line)
            if m is not None:
                cand = m.group(1).strip().strip("\"'")
                if cand and cand != "/dev/null":
                    candidates.append(cand)
                break
        else:
            m_plus = _UNIFIED_PLUS_RE.match(line)
            if m_plus is not None:
                cand = m_plus.group(1).strip().split("\t", 1)[0].strip("\"'")
                if cand.startswith("b/"):
                    cand = cand[2:]
                if cand and cand != "/dev/null":
                    candidates.append(cand)
    for cand in candidates:
        if cand.lower().endswith(".sh"):
            return cand
    return candidates[0] if candidates else ""


def _extract_opencode_tool_response(raw_dict: Mapping[str, Any]) -> str:
    """Extract tool response preserving OpenCode structured `result.metadata` truncation flags."""
    raw_res = raw_dict.get("result")
    if isinstance(raw_res, Mapping):
        nested_meta = raw_res.get("metadata")
        if isinstance(nested_meta, Mapping):
            promoted = dict(raw_res)
            for key in _TRUNC_META_BOOL_KEYS:
                if nested_meta.get(key) is True and key not in promoted:
                    promoted[key] = True
            note = nested_meta.get("note")
            if isinstance(note, str) and note and "note" not in promoted:
                promoted["note"] = note
            shallow = dict(raw_dict)
            shallow["result"] = promoted
            return extract_tool_response(shallow)
    return extract_tool_response(raw_dict)


def _extract_tool_error(raw_dict: Mapping[str, Any]) -> str:
    raw_err = raw_dict.get("error")
    if isinstance(raw_err, str) and raw_err:
        return raw_err
    if isinstance(raw_err, Mapping):
        msg = _first_non_empty_str(raw_err, "message", "error", "code")
        if msg:
            return msg
    tool_err = raw_dict.get("tool_error")
    if isinstance(tool_err, str) and tool_err:
        return tool_err
    if raw_dict.get("status") == "error":
        return "tool execution error"
    return ""


def _first_resource_str(value: Any) -> str:
    if isinstance(value, str):
        return value
    if isinstance(value, (list, tuple)):
        for item in value:
            if isinstance(item, str) and item:
                return item
    return ""


def _matches_harness(entry: Mapping[str, Any], harness_id: str) -> bool:
    harnesses = entry.get("harnesses")
    if harnesses is None:
        return True
    if isinstance(harnesses, str):
        return harnesses == "*" or harnesses == harness_id
    if isinstance(harnesses, (list, tuple, set)):
        return "*" in harnesses or harness_id in harnesses
    return False


def _entry_events(entry: Mapping[str, Any]) -> list[str]:
    raw_ev = entry.get("event")
    if raw_ev is None:
        raw_ev = entry.get("events")
    if isinstance(raw_ev, str):
        return [raw_ev]
    if isinstance(raw_ev, (list, tuple)):
        return [ev for ev in raw_ev if isinstance(ev, str)]
    return []


def _resolve_capability_matcher(capability: str, manifest_caps: Mapping[str, Any]) -> str:
    cap_entry = manifest_caps.get(capability)
    if isinstance(cap_entry, str):
        return cap_entry
    if isinstance(cap_entry, Mapping):
        val = cap_entry.get("opencode")
        if isinstance(val, str):
            return val
    return _DEFAULT_CAPABILITY_MATCHERS.get(capability, "")


def _extract_explicit_matcher(entry: Mapping[str, Any]) -> str | None:
    raw_matcher = entry.get("matcher")
    if isinstance(raw_matcher, Mapping):
        val = raw_matcher.get("opencode")
        if isinstance(val, str):
            return val
    elif isinstance(raw_matcher, str) and raw_matcher:
        return raw_matcher
    return None


def _is_regex_token(tok: str) -> bool:
    return any(ch in _REGEX_META_CHARS for ch in tok)


def _add_tool_route(
    exact_routes: dict[str, dict[str, Any]],
    regex_routes: dict[str, dict[str, Any]],
    matcher_item: str,
    group_name: str,
    timeout_ms: int,
) -> None:
    if not matcher_item:
        return
    if _is_regex_token(matcher_item):
        bucket = regex_routes.setdefault(matcher_item, {"pattern": matcher_item, "groups": [], "timeoutMs": timeout_ms})
        if group_name and group_name not in bucket["groups"]:
            bucket["groups"].append(group_name)
        bucket["timeoutMs"] = max(int(bucket["timeoutMs"]), timeout_ms)
        return

    low = matcher_item.lower()
    bucket = exact_routes.setdefault(low, {"groups": [], "timeoutMs": timeout_ms})
    if group_name and group_name not in bucket["groups"]:
        bucket["groups"].append(group_name)
    bucket["timeoutMs"] = max(int(bucket["timeoutMs"]), timeout_ms)


def _build_manifest_routes(
    manifest: Mapping[str, Any],
    harness_id: str,
) -> tuple[
    dict[str, dict[str, Any]],
    list[dict[str, Any]],
    dict[str, dict[str, Any]],
    list[dict[str, Any]],
    dict[str, dict[str, Any]],
]:
    """Build TS pre-filter exact/regex tool route maps and lifecycle route map from manifest."""
    pre_exact: dict[str, dict[str, Any]] = {}
    pre_regex: dict[str, dict[str, Any]] = {}
    post_exact: dict[str, dict[str, Any]] = {}
    post_regex: dict[str, dict[str, Any]] = {}
    lifecycle: dict[str, dict[str, Any]] = {}

    raw_hooks = manifest.get("hooks")
    if not isinstance(raw_hooks, list):
        return pre_exact, [], post_exact, [], lifecycle

    raw_caps = manifest.get("capabilities")
    manifest_caps: Mapping[str, Any] = raw_caps if isinstance(raw_caps, Mapping) else {}

    for entry in raw_hooks:
        if not isinstance(entry, Mapping):
            continue
        if entry.get("enabled", True) is False:
            continue
        if not _matches_harness(entry, harness_id):
            continue

        raw_timeout = entry.get("timeout_sec")
        timeout_sec = (
            max(1, int(round(raw_timeout)))
            if isinstance(raw_timeout, (int, float)) and not isinstance(raw_timeout, bool) and raw_timeout > 0
            else DEFAULT_TIMEOUT_SEC
        )
        timeout_ms = timeout_sec * 1000

        raw_group = entry.get("group")
        group_name = raw_group.strip() if isinstance(raw_group, str) and raw_group.strip() else ""

        caps_raw = entry.get("capabilities")
        caps_list: list[str] = []
        if isinstance(caps_raw, str):
            caps_list = [caps_raw]
        elif isinstance(caps_raw, (list, tuple)):
            caps_list = [c for c in caps_raw if isinstance(c, str)]

        explicit_matcher = _extract_explicit_matcher(entry)

        for canon_ev in _entry_events(entry):
            if canon_ev in ("pre_tool_use", "post_tool_use"):
                target_exact = pre_exact if canon_ev == "pre_tool_use" else post_exact
                target_regex = pre_regex if canon_ev == "pre_tool_use" else post_regex
                patterns: list[str] = []
                if explicit_matcher is not None:
                    patterns.append(explicit_matcher)
                else:
                    for cap in caps_list:
                        if cap == "*":
                            patterns.append(".*")
                            continue
                        resolved = _resolve_capability_matcher(cap, manifest_caps)
                        if resolved:
                            patterns.append(resolved)
                for pat in patterns:
                    for part in pat.split("|"):
                        tok = part.strip()
                        if tok:
                            _add_tool_route(target_exact, target_regex, tok, group_name, timeout_ms)
            else:
                lc_bucket = lifecycle.setdefault(canon_ev, {"groups": [], "timeoutMs": timeout_ms})
                if group_name and group_name not in lc_bucket["groups"]:
                    lc_bucket["groups"].append(group_name)
                lc_bucket["timeoutMs"] = max(int(lc_bucket["timeoutMs"]), timeout_ms)

    # Defensive alias: when manifest matches "shell" on pre_tool_use, also route "bash"
    if "shell" in pre_exact and "bash" not in pre_exact:
        pre_exact["bash"] = {
            "groups": list(pre_exact["shell"]["groups"]),
            "timeoutMs": int(pre_exact["shell"]["timeoutMs"]),
        }

    return (
        pre_exact,
        list(pre_regex.values()),
        post_exact,
        list(post_regex.values()),
        lifecycle,
    )


def _render_plugin_ts(
    python_exe: str,
    dispatch_path: str,
    hooks_root: str,
    pre_exact: Mapping[str, Any],
    pre_regex: list[dict[str, Any]],
    post_exact: Mapping[str, Any],
    post_regex: list[dict[str, Any]],
    lifecycle: Mapping[str, Any],
) -> str:
    """Render the strictly asynchronous `@opencode/plugin` TypeScript shim."""
    py_lit = json.dumps(python_exe, ensure_ascii=False)
    disp_lit = json.dumps(dispatch_path, ensure_ascii=False)
    root_lit = json.dumps(hooks_root, ensure_ascii=False)
    pre_exact_lit = json.dumps(pre_exact, indent=2, sort_keys=True, ensure_ascii=False)
    pre_regex_lit = json.dumps(pre_regex, indent=2, sort_keys=True, ensure_ascii=False)
    post_exact_lit = json.dumps(post_exact, indent=2, sort_keys=True, ensure_ascii=False)
    post_regex_lit = json.dumps(post_regex, indent=2, sort_keys=True, ensure_ascii=False)
    lifecycle_lit = json.dumps(lifecycle, indent=2, sort_keys=True, ensure_ascii=False)

    return f"""// Generated by aitools register-hooks.py (OpenCodeAdapter, Option C).
// Thin strictly asynchronous @opencode/plugin V2 shim delegating to dispatch.py.
// Do not edit by hand; re-run `aitools setup-user-hooks` to regenerate.

import {{ spawn }} from "node:child_process";
import {{ Plugin }} from "@opencode/plugin";

export type AitoolsAction = "allow" | "deny" | "ask" | "continue";

export interface AitoolsVerdict {{
  action: AitoolsAction;
  reason?: string;
  context?: string;
  updated_input?: Record<string, unknown>;
}}

export interface ToolRoute {{
  groups: string[];
  timeoutMs: number;
}}

export interface RegexToolRoute extends ToolRoute {{
  pattern: string;
}}

export interface DispatchOptions {{
  pythonExe?: string;
  dispatchPath?: string;
  hooksRoot?: string;
  env?: NodeJS.ProcessEnv;
}}

const PYTHON_EXE: string = {py_lit};
const DISPATCH_PATH: string = {disp_lit};
const HOOKS_ROOT: string = {root_lit};

const MAX_PENDING_PER_SESSION = 32;
const MAX_TRACKED_SESSIONS = 256;
const MAX_STDOUT_BYTES = 262_144;
const DEFAULT_TIMEOUT_MS = 15_000;

const PRE_TOOL_ROUTES: Record<string, ToolRoute> = {pre_exact_lit};
const PRE_TOOL_REGEX_ROUTES: RegexToolRoute[] = {pre_regex_lit};
const POST_TOOL_ROUTES: Record<string, ToolRoute> = {post_exact_lit};
const POST_TOOL_REGEX_ROUTES: RegexToolRoute[] = {post_regex_lit};
const LIFECYCLE_GROUPS: Record<string, ToolRoute> = {lifecycle_lit};

const ACTION_PRECEDENCE: Record<AitoolsAction, number> = {{
  allow: 0,
  continue: 1,
  ask: 2,
  deny: 3,
}};

export function enqueuePendingContext(
  store: Map<string, string[]>,
  sessionId: string,
  text: string,
  maxPerSession: number = MAX_PENDING_PER_SESSION,
  maxSessions: number = MAX_TRACKED_SESSIONS,
): void {{
  const sid = typeof sessionId === "string" ? sessionId.trim() : "";
  const body = typeof text === "string" ? text.trim() : "";
  if (!sid || !body) {{
    return;
  }}

  let entries = store.get(sid);
  if (!entries) {{
    while (store.size >= maxSessions) {{
      const oldestKey = store.keys().next().value;
      if (oldestKey === undefined) break;
      store.delete(oldestKey);
    }}
    entries = [];
  }} else {{
    // Refresh insertion order for bounded LRU eviction
    store.delete(sid);
  }}

  if (!entries.includes(body)) {{
    while (entries.length >= maxPerSession) {{
      entries.shift();
    }}
    entries.push(body);
  }}
  store.set(sid, entries);
}}

export function drainPendingContext(
  store: Map<string, string[]>,
  sessionId: string,
): string[] {{
  const sid = typeof sessionId === "string" ? sessionId.trim() : "";
  if (!sid) {{
    return [];
  }}
  const entries = store.get(sid);
  if (!entries || entries.length === 0) {{
    store.delete(sid);
    return [];
  }}
  store.delete(sid);
  return [...entries];
}}

export function matchToolRoute(
  toolName: string,
  exactMap: Record<string, ToolRoute>,
  regexRoutes: RegexToolRoute[],
): ToolRoute | null {{
  if (typeof toolName !== "string" || !toolName) {{
    return null;
  }}
  const lower = toolName.toLowerCase();
  const groups: string[] = [];
  let timeoutMs = 0;
  let matched = false;

  const addRoute = (route: ToolRoute): void => {{
    matched = true;
    if (Array.isArray(route.groups)) {{
      for (const grp of route.groups) {{
        if (typeof grp === "string" && grp && !groups.includes(grp)) {{
          groups.push(grp);
        }}
      }}
    }}
    if (
      typeof route.timeoutMs === "number" &&
      Number.isFinite(route.timeoutMs) &&
      route.timeoutMs > timeoutMs
    ) {{
      timeoutMs = route.timeoutMs;
    }}
  }};

  if (Object.prototype.hasOwnProperty.call(exactMap, lower)) {{
    const exact = exactMap[lower];
    if (exact) {{
      addRoute(exact);
    }}
  }}
  for (const candidate of regexRoutes) {{
    try {{
      const re = new RegExp(`^(?:${{candidate.pattern}})$`, "i");
      if (re.test(toolName)) {{
        addRoute(candidate);
      }}
    }} catch {{
      // Ignore malformed pattern defensively
    }}
  }}
  if (!matched) {{
    return null;
  }}
  return {{
    groups,
    timeoutMs: timeoutMs > 0 ? timeoutMs : DEFAULT_TIMEOUT_MS,
  }};
}}

function parseVerdictJson(rawStdout: string): AitoolsVerdict {{
  const trimmed = rawStdout.trim();
  if (!trimmed) {{
    return {{ action: "allow" }};
  }}
  try {{
    const parsed = JSON.parse(trimmed);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {{
      return {{ action: "allow" }};
    }}
    const act = parsed.action;
    if (act !== "allow" && act !== "deny" && act !== "ask" && act !== "continue") {{
      return {{ action: "allow" }};
    }}
    const verdict: AitoolsVerdict = {{ action: act }};
    if (typeof parsed.reason === "string" && parsed.reason) {{
      verdict.reason = parsed.reason;
    }}
    if (typeof parsed.context === "string" && parsed.context) {{
      verdict.context = parsed.context;
    }}
    if (
      parsed.updated_input &&
      typeof parsed.updated_input === "object" &&
      !Array.isArray(parsed.updated_input)
    ) {{
      verdict.updated_input = parsed.updated_input as Record<string, unknown>;
    }}
    return verdict;
  }} catch {{
    return {{ action: "allow" }};
  }}
}}

export function dispatchHookAsync(
  nativeEvent: string,
  payload: Record<string, unknown>,
  group: string | null,
  timeoutMs: number = DEFAULT_TIMEOUT_MS,
  opts?: DispatchOptions,
): Promise<AitoolsVerdict> {{
  const pyExe = opts?.pythonExe || PYTHON_EXE;
  const dispatchPath = opts?.dispatchPath || DISPATCH_PATH;
  const hooksRoot = opts?.hooksRoot || HOOKS_ROOT;
  const effectiveTimeout =
    typeof timeoutMs === "number" && Number.isFinite(timeoutMs) && timeoutMs > 0
      ? timeoutMs
      : DEFAULT_TIMEOUT_MS;

  const argv: string[] = [
    dispatchPath,
    "--harness",
    "opencode",
    "--event",
    nativeEvent,
    "--hooks-root",
    hooksRoot,
  ];
  if (group) {{
    argv.push("--group", group);
  }}

  let serializedPayload: string;
  try {{
    const encoded = JSON.stringify(payload);
    if (typeof encoded !== "string") {{
      return Promise.resolve({{ action: "allow" }});
    }}
    serializedPayload = encoded;
  }} catch {{
    return Promise.resolve({{ action: "allow" }});
  }}

  return new Promise<AitoolsVerdict>((resolve) => {{
    let settled = false;
    let timedOut = false;
    let outBytes = 0;
    const chunks: Buffer[] = [];

    const finish = (verdict: AitoolsVerdict): void => {{
      if (settled) return;
      settled = true;
      resolve(verdict);
    }};

    let child;
    try {{
      child = spawn(pyExe, argv, {{
        stdio: ["pipe", "pipe", "pipe"],
        windowsHide: true,
        env: opts?.env ?? process.env,
      }});
    }} catch {{
      finish({{ action: "allow" }});
      return;
    }}

    const timer = setTimeout(() => {{
      timedOut = true;
      try {{
        child.kill();
      }} catch {{
        // Ignore kill error
      }}
      try {{
        child.stdin?.destroy();
        child.stdout?.destroy();
        child.stderr?.destroy();
        child.unref?.();
      }} catch {{
        // Ignore stream cleanup error
      }}
      finish({{ action: "allow" }});
    }}, effectiveTimeout);

    child.stdout?.on("data", (chunk: Buffer | string) => {{
      const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk, "utf8");
      if (outBytes + buf.length <= MAX_STDOUT_BYTES) {{
        chunks.push(buf);
        outBytes += buf.length;
      }}
    }});

    child.stderr?.on("data", () => {{
      // Drain stderr so child never stalls on full pipe buffer
    }});

    child.stdin?.on("error", () => {{
      // Ignore EPIPE when child exits before reading full stdin
    }});

    child.on("error", () => {{
      clearTimeout(timer);
      finish({{ action: "allow" }});
    }});

    child.on("close", (code: number | null) => {{
      clearTimeout(timer);
      if (timedOut || code !== 0) {{
        finish({{ action: "allow" }});
        return;
      }}
      const rawStdout = Buffer.concat(chunks).toString("utf8");
      finish(parseVerdictJson(rawStdout));
    }});

    try {{
      child.stdin?.end(serializedPayload);
    }} catch {{
      clearTimeout(timer);
      try {{
        child.kill();
      }} catch {{
        // Ignore kill error
      }}
      try {{
        child.stdin?.destroy();
        child.stdout?.destroy();
        child.stderr?.destroy();
        child.unref?.();
      }} catch {{
        // Ignore stream cleanup error
      }}
      finish({{ action: "allow" }});
    }}
  }});
}}

function extractSessionId(ev: any): string {{
  const candidates = [
    ev?.sessionID,
    ev?.sessionId,
    ev?.session_id,
    ev?.session?.id,
    ev?.properties?.sessionID,
    ev?.properties?.sessionId,
    ev?.properties?.info?.id,
  ];
  for (const val of candidates) {{
    if (typeof val === "string" && val.trim()) {{
      return val.trim();
    }}
  }}
  return "";
}}

function extractCwd(ev: any, ctx: any): string {{
  const candidates = [
    ev?.cwd,
    ev?.directory,
    ev?.worktree,
    ev?.session?.directory,
    ev?.properties?.directory,
    ev?.properties?.info?.directory,
    ctx?.location?.directory,
    ctx?.directory,
  ];
  for (const val of candidates) {{
    if (typeof val === "string" && val.trim()) {{
      return val.trim();
    }}
  }}
  return "";
}}

function inferPermissionTool(ev: any): string {{
  if (typeof ev?.tool === "string" && ev.tool.trim()) {{
    return ev.tool.trim();
  }}
  const action = typeof ev?.action === "string" ? ev.action.trim() : "";
  if (action.toLowerCase() === "tool.use") {{
    const resources = ev?.resources;
    const first = Array.isArray(resources)
      ? (typeof resources[0] === "string" ? resources[0] : "")
      : (typeof resources === "string" ? resources : "");
    const sepIdx = first.indexOf(":");
    if (sepIdx > 0) {{
      return first.slice(0, sepIdx).trim();
    }}
  }}
  const low = action.toLowerCase();
  if (low === "shell.execute" || low === "bash.execute") return "shell";
  if (low === "file.read") return "read";
  if (low === "file.write") return "write";
  if (low === "file.edit") return "edit";
  if (low === "file.search") return "grep";
  return action;
}}

async function runGroups(
  nativeEvent: string,
  payload: Record<string, unknown>,
  route: ToolRoute,
  opts?: DispatchOptions,
): Promise<AitoolsVerdict> {{
  const groups = route.groups.length > 0 ? route.groups : [null];
  let bestAction: AitoolsAction = "allow";
  let bestReason = "";
  const contexts: string[] = [];
  let updatedInput: Record<string, unknown> | undefined;

  for (const grp of groups) {{
    const verdict = await dispatchHookAsync(nativeEvent, payload, grp, route.timeoutMs, opts);
    if (ACTION_PRECEDENCE[verdict.action] > ACTION_PRECEDENCE[bestAction]) {{
      bestAction = verdict.action;
      bestReason = verdict.reason || "";
    }}
    if (verdict.context) {{
      contexts.push(verdict.context);
    }}
    if (verdict.updated_input) {{
      updatedInput = {{ ...(updatedInput || {{}}), ...verdict.updated_input }};
    }}
  }}

  const merged: AitoolsVerdict = {{ action: bestAction }};
  if (bestReason) merged.reason = bestReason;
  if (contexts.length > 0) merged.context = contexts.join("\\n\\n");
  if (updatedInput) merged.updated_input = updatedInput;
  return merged;
}}

function trackUnsubscriber(unsubscribers: Array<() => void>, result: unknown): void {{
  if (typeof result === "function") {{
    unsubscribers.push(result as () => void);
  }} else if (
    result &&
    typeof result === "object" &&
    typeof (result as {{ unsubscribe?: unknown }}).unsubscribe === "function"
  ) {{
    unsubscribers.push(() => (result as {{ unsubscribe: () => void }}).unsubscribe());
  }}
}}

export function createAitoolsPluginSetup(opts?: DispatchOptions) {{
  return async function setup(ctx: any): Promise<() => void> {{
    const pendingContext = new Map<string, string[]>();
    const initializedSessions = new Map<string, Promise<void>>();
    const invocationCounts = new Map<string, number>();
    const unsubscribers: Array<() => void> = [];

    const ensureSessionInitialized = (sid: string, cwd: string): Promise<void> => {{
      if (!sid) {{
        return Promise.resolve();
      }}
      const existing = initializedSessions.get(sid);
      if (existing) {{
        return existing;
      }}
      const route = LIFECYCLE_GROUPS["session_start"];
      if (!route) {{
        const done = Promise.resolve();
        initializedSessions.set(sid, done);
        return done;
      }}
      while (initializedSessions.size >= MAX_TRACKED_SESSIONS) {{
        const oldest = initializedSessions.keys().next().value;
        if (oldest === undefined) break;
        initializedSessions.delete(oldest);
      }}
      const initPromise = (async () => {{
        try {{
          const verdict = await runGroups(
            "session.created",
            {{ event: "session.created", session_id: sid, cwd }},
            route,
            opts,
          );
          if (verdict.context) {{
            enqueuePendingContext(pendingContext, sid, verdict.context);
          }}
        }} catch {{
          // Fail open on unexpected initialization error
        }}
      }})();
      initializedSessions.set(sid, initPromise);
      return initPromise;
    }};

    if (typeof ctx?.tool?.hook === "function") {{
      const unsubBefore = await ctx.tool.hook("execute.before", async (event: any) => {{
        let verdict: AitoolsVerdict = {{ action: "allow" }};
        try {{
          const toolName = typeof event?.tool === "string" ? event.tool : "";
          const route = matchToolRoute(toolName, PRE_TOOL_ROUTES, PRE_TOOL_REGEX_ROUTES);
          if (!route) {{
            return;
          }}
          const sid = extractSessionId(event);
          const payload: Record<string, unknown> = {{
            event: "tool.execute.before",
            session_id: sid,
            cwd: extractCwd(event, ctx),
            tool: toolName,
            input: event?.input && typeof event.input === "object" ? event.input : {{}},
            call_id: event?.callID ?? event?.id ?? "",
            agent: typeof event?.agent === "string" ? event.agent : "",
          }};
          verdict = await runGroups("tool.execute.before", payload, route, opts);
          if (verdict.context && sid) {{
            enqueuePendingContext(pendingContext, sid, verdict.context);
          }}
          if (
            verdict.action !== "deny" &&
            verdict.updated_input &&
            event?.input &&
            typeof event.input === "object"
          ) {{
            Object.assign(event.input, verdict.updated_input);
          }}
        }} catch {{
          return;
        }}
        if (verdict.action === "deny") {{
          throw new Error(verdict.reason || "Blocked by aitools hook policy");
        }}
      }});
      trackUnsubscriber(unsubscribers, unsubBefore);

      const unsubAfter = await ctx.tool.hook("execute.after", async (event: any) => {{
        const toolName = typeof event?.tool === "string" ? event.tool : "";
        const route = matchToolRoute(toolName, POST_TOOL_ROUTES, POST_TOOL_REGEX_ROUTES);
        if (!route) {{
          return;
        }}
        const sid = extractSessionId(event);
        const payload: Record<string, unknown> = {{
          event: "tool.execute.after",
          session_id: sid,
          cwd: extractCwd(event, ctx),
          tool: toolName,
          input: event?.input && typeof event.input === "object" ? event.input : {{}},
          status: typeof event?.status === "string" ? event.status : "completed",
          result: event?.result ?? "",
          error: event?.error ?? "",
          call_id: event?.callID ?? event?.id ?? "",
          agent: typeof event?.agent === "string" ? event.agent : "",
        }};
        const verdict = await runGroups("tool.execute.after", payload, route, opts);
        if (verdict.context && sid) {{
          enqueuePendingContext(pendingContext, sid, verdict.context);
        }}
      }});
      trackUnsubscriber(unsubscribers, unsubAfter);
    }}

    if (typeof ctx?.permission?.hook === "function") {{
      const unsubPerm = await ctx.permission.hook("evaluate", async (event: any) => {{
        if (event?.effect === "deny") {{
          return;
        }}
        const toolName = inferPermissionTool(event);
        const route = matchToolRoute(toolName, PRE_TOOL_ROUTES, PRE_TOOL_REGEX_ROUTES);
        if (!route) {{
          return;
        }}
        const sid = extractSessionId(event);
        const payload: Record<string, unknown> = {{
          event: "permission.evaluate",
          session_id: sid,
          cwd: extractCwd(event, ctx),
          tool: typeof event?.tool === "string" ? event.tool : "",
          input: event?.input && typeof event.input === "object" ? event.input : {{}},
          action: typeof event?.action === "string" ? event.action : "",
          resources: event?.resources ?? [],
          metadata: event?.metadata && typeof event.metadata === "object" ? event.metadata : {{}},
          source: typeof event?.source === "string" ? event.source : "",
          agent: typeof event?.agent === "string" ? event.agent : "",
        }};
        const verdict = await runGroups("permission.evaluate", payload, route, opts);
        if (verdict.context && sid) {{
          enqueuePendingContext(pendingContext, sid, verdict.context);
        }}
        if (verdict.action === "deny" || verdict.action === "ask") {{
          event.effect = verdict.action;
          if (verdict.reason) {{
            event.message = verdict.reason;
          }}
        }}
      }});
      trackUnsubscriber(unsubscribers, unsubPerm);
    }}

    if (typeof ctx?.session?.hook === "function") {{
      const unsubCtx = await ctx.session.hook("context", async (event: any) => {{
        const sid = extractSessionId(event);
        const cwd = extractCwd(event, ctx);
        if (sid) {{
          await ensureSessionInitialized(sid, cwd);
          const invNum = invocationCounts.get(sid) ?? 0;
          if (!invocationCounts.has(sid) && invocationCounts.size >= MAX_TRACKED_SESSIONS) {{
            const oldest = invocationCounts.keys().next().value;
            if (oldest !== undefined) invocationCounts.delete(oldest);
          }}
          invocationCounts.set(sid, invNum + 1);

          const preModelRoute = LIFECYCLE_GROUPS["pre_model"];
          if (preModelRoute) {{
            const verdict = await runGroups(
              "session.context",
              {{
                event: "session.context",
                session_id: sid,
                cwd,
                invocation_num: invNum,
                agent: typeof event?.agent === "string" ? event.agent : "",
              }},
              preModelRoute,
              opts,
            );
            if (verdict.context) {{
              enqueuePendingContext(pendingContext, sid, verdict.context);
            }}
          }}

          const drained = drainPendingContext(pendingContext, sid);
          if (drained.length > 0 && Array.isArray(event?.system)) {{
            event.system.push({{ type: "text", text: drained.join("\\n\\n") }});
          }}
        }}
      }});
      trackUnsubscriber(unsubscribers, unsubCtx);

      const unsubComp = await ctx.session.hook("compaction", async (event: any) => {{
        const compRoute = LIFECYCLE_GROUPS["pre_compact"];
        if (!compRoute) {{
          return;
        }}
        const sid = extractSessionId(event);
        const verdict = await runGroups(
          "session.compaction",
          {{ event: "session.compaction", session_id: sid, cwd: extractCwd(event, ctx) }},
          compRoute,
          opts,
        );
        if (verdict.context && Array.isArray(event?.system)) {{
          event.system.push({{ type: "text", text: verdict.context }});
        }}
      }});
      trackUnsubscriber(unsubscribers, unsubComp);
    }}

    if (typeof ctx?.event?.subscribe === "function") {{
      const unsubEv = await ctx.event.subscribe(
        {{
          types: [
            "session.created",
            "subagent.created",
            "session.compaction.ended",
            "session.idle",
            "session.execution.succeeded",
            "session.execution.failed",
            "session.execution.interrupted",
            "session.archived",
            "session.deleted",
            "location.shutdown",
          ],
        }},
        async (ev: any) => {{
          const evType = typeof ev?.type === "string" ? ev.type : "";
          const sid = extractSessionId(ev);
          const cwd = extractCwd(ev, ctx);

          if (evType === "session.created") {{
            void ensureSessionInitialized(sid, cwd);
            return;
          }}

          if (evType === "subagent.created") {{
            const subRoute = LIFECYCLE_GROUPS["subagent_start"];
            if (subRoute) {{
              const childSid =
                (typeof ev?.childSessionID === "string" && ev.childSessionID.trim()) ||
                (typeof ev?.child_session_id === "string" && ev.child_session_id.trim()) ||
                (typeof ev?.properties?.childSessionID === "string" &&
                  ev.properties.childSessionID.trim()) ||
                sid;
              const verdict = await runGroups(
                evType,
                {{
                  event: evType,
                  session_id: childSid,
                  cwd,
                  agent:
                    typeof ev?.agent === "string"
                      ? ev.agent
                      : typeof ev?.properties?.agent === "string"
                        ? ev.properties.agent
                        : "",
                  parent_session_id:
                    typeof ev?.parentSessionID === "string"
                      ? ev.parentSessionID
                      : typeof ev?.parent_session_id === "string"
                        ? ev.parent_session_id
                        : "",
                }},
                subRoute,
                opts,
              );
              if (verdict.context && childSid) {{
                enqueuePendingContext(pendingContext, childSid, verdict.context);
              }}
            }}
            return;
          }}

          if (evType === "session.compaction.ended") {{
            const postCompRoute = LIFECYCLE_GROUPS["post_compact"];
            if (postCompRoute) {{
              const verdict = await runGroups(
                evType,
                {{ event: evType, session_id: sid, cwd }},
                postCompRoute,
                opts,
              );
              if (verdict.context && sid) {{
                enqueuePendingContext(pendingContext, sid, verdict.context);
              }}
            }}
            return;
          }}

          if (
            evType === "session.idle" ||
            evType === "session.execution.succeeded" ||
            evType === "session.execution.failed" ||
            evType === "session.execution.interrupted"
          ) {{
            const stopRoute = LIFECYCLE_GROUPS["stop"];
            if (stopRoute) {{
              const verdict = await runGroups(
                evType,
                {{
                  event: evType,
                  session_id: sid,
                  cwd,
                  fully_idle:
                    evType === "session.idle" || evType === "session.execution.succeeded",
                }},
                stopRoute,
                opts,
              );
              if (sid) {{
                if (verdict.context) {{
                  enqueuePendingContext(pendingContext, sid, verdict.context);
                }}
                if (
                  verdict.reason &&
                  (verdict.action === "continue" || verdict.reason.trim().length > 0)
                ) {{
                  enqueuePendingContext(pendingContext, sid, verdict.reason);
                }}
              }}
            }}
            return;
          }}

          if (
            evType === "session.archived" ||
            evType === "session.deleted" ||
            evType === "location.shutdown"
          ) {{
            const endRoute = LIFECYCLE_GROUPS["session_end"];
            if (endRoute) {{
              if (sid) {{
                await runGroups(evType, {{ event: evType, session_id: sid, cwd }}, endRoute, opts);
              }} else if (evType === "location.shutdown") {{
                const trackedSids = Array.from(initializedSessions.keys());
                if (trackedSids.length > 0) {{
                  await Promise.allSettled(
                    trackedSids.map((trackedSid) =>
                      runGroups(
                        evType,
                        {{ event: evType, session_id: trackedSid, cwd }},
                        endRoute,
                        opts,
                      ),
                    ),
                  );
                }}
              }}
            }}
            if (evType === "location.shutdown") {{
              pendingContext.clear();
              initializedSessions.clear();
              invocationCounts.clear();
            }} else if (sid) {{
              pendingContext.delete(sid);
              initializedSessions.delete(sid);
              invocationCounts.delete(sid);
            }}
          }}
        }},
      );
      trackUnsubscriber(unsubscribers, unsubEv);
    }}

    return () => {{
      for (const unsub of unsubscribers) {{
        try {{
          unsub();
        }} catch {{
          // Ignore cleanup errors
        }}
      }}
      unsubscribers.length = 0;
      pendingContext.clear();
      initializedSessions.clear();
      invocationCounts.clear();
    }};
  }};
}}

export default Plugin.define({{
  id: "aitools",
  setup: createAitoolsPluginSetup(),
}});
"""


class OpenCodeAdapter(HarnessAdapter):
    """Concrete HarnessAdapter for OpenCode V2 (`registration_mode = "plugin-ts"`)."""

    harness_id = "opencode"
    registration_mode = "plugin-ts"

    def parse_event(
        self,
        raw: dict[str, Any],
        native_event: str,
        env: Mapping[str, str] | None = None,
    ) -> CanonicalEvent:
        """Alias delegating to `parse_input()`."""
        return self.parse_input(raw, native_event, env if env is not None else {})

    def emit_response(
        self,
        verdict: HookVerdict,
        event: CanonicalEvent,
        ctx: RuntimeContext,
    ) -> tuple[int, str, str]:
        """Alias delegating to `format_output()`."""
        return self.format_output(verdict, event, ctx)

    def parse_input(
        self,
        raw: dict[str, Any],
        native_event: str,
        env: Mapping[str, str],
    ) -> CanonicalEvent:
        raw_dict: dict[str, Any] = dict(raw) if isinstance(raw, Mapping) else {}

        effective_native = native_event
        canonical_event = _NATIVE_TO_CANONICAL_EVENT.get(effective_native)
        if canonical_event is None:
            fallback_ev = _first_non_empty_str(
                raw_dict, "event", "hookEventName", "hook_event_name", "type"
            )
            canonical_event = _NATIVE_TO_CANONICAL_EVENT.get(fallback_ev)
            if canonical_event is not None:
                effective_native = fallback_ev
        if canonical_event is None:
            raise ValueError(f"Unsupported OpenCode hook event: {native_event!r}")

        session_id = _first_non_empty_str(raw_dict, "session_id", "sessionID", "sessionId")
        if not session_id:
            env_sid = env.get("OPENCODE_SESSION_ID", "")
            if isinstance(env_sid, str) and env_sid.strip():
                session_id = env_sid.strip()

        cwd = _first_non_empty_str(raw_dict, "cwd", "directory", "worktree")
        if not cwd:
            loc = raw_dict.get("location")
            if isinstance(loc, Mapping):
                cwd = _first_non_empty_str(loc, "directory", "worktree", "cwd")

        transcript_path = _first_non_empty_str(raw_dict, "transcript_path", "transcriptPath")
        tool_use_id = _first_non_empty_str(
            raw_dict, "call_id", "callID", "tool_use_id", "toolCallId", "id"
        )
        tool_error = _extract_tool_error(raw_dict)
        tool_response = _extract_opencode_tool_response(raw_dict)

        raw_input = raw_dict.get("input")
        if not isinstance(raw_input, Mapping):
            raw_input = raw_dict.get("tool_input")
        if not isinstance(raw_input, Mapping):
            raw_input = raw_dict.get("args")
        tool_input: Mapping[str, Any] = raw_input if isinstance(raw_input, Mapping) else {}

        native_tool = _first_non_empty_str(raw_dict, "tool", "tool_name", "toolName")
        capability: Capability = "other"
        command = ""
        file_path = ""
        read_range: dict[str, int] = {}
        prompt = ""
        subagent_type = ""
        workflow_script = ""
        workflow_script_path = ""

        if effective_native == "shell.create.before":
            native_tool = native_tool or "shell"
            capability = "shell"
            command = _first_non_empty_str(tool_input, "command", "cmd") or _first_non_empty_str(
                raw_dict, "command", "cmd"
            )
        elif effective_native == "permission.evaluate":
            raw_meta = raw_dict.get("metadata")
            metadata: Mapping[str, Any] = raw_meta if isinstance(raw_meta, Mapping) else {}
            action_str = _first_non_empty_str(raw_dict, "action", "permission")
            first_res = _first_resource_str(raw_dict.get("resources"))
            perm_tool = native_tool or action_str
            perm_target = first_res
            if action_str.lower() == "tool.use" and ":" in first_res:
                prefix, rest = first_res.split(":", 1)
                if prefix.strip():
                    perm_tool = prefix.strip()
                    perm_target = rest.strip()
            perm_low = perm_tool.lower()
            if perm_low in ("shell", "bash", "shell.execute", "bash.execute"):
                capability = "shell"
                native_tool = native_tool or "shell"
                command = (
                    _first_non_empty_str(tool_input, "command", "cmd")
                    or _first_non_empty_str(metadata, "command", "cmd")
                    or perm_target
                )
            elif perm_low in ("read", "file.read", "read_file"):
                capability = "file_read"
                native_tool = native_tool or "read"
                file_path = (
                    _first_non_empty_str(tool_input, "filePath", "file_path", "path")
                    or _first_non_empty_str(metadata, "filePath", "file_path", "path")
                    or perm_target
                )
                read_range = extract_read_range(tool_input, metadata)
            elif perm_low in ("write", "edit", "patch", "file.write", "file.edit"):
                capability = "file_write"
                native_tool = native_tool or perm_low.split(".")[-1]
                file_path = (
                    _first_non_empty_str(tool_input, "filePath", "file_path", "path")
                    or _first_non_empty_str(metadata, "filePath", "file_path", "path")
                    or perm_target
                )
            elif perm_low in ("glob", "grep", "file.search"):
                capability = "file_search"
                native_tool = native_tool or (perm_low if perm_low in _FILE_SEARCH_TOOLS else "grep")
                file_path = (
                    _first_non_empty_str(tool_input, "path", "filePath", "file_path")
                    or _first_non_empty_str(metadata, "path", "filePath", "file_path")
                    or perm_target
                )
            elif perm_low in ("subagent", "task", "agent"):
                capability = "subagent"
                native_tool = native_tool or "subagent"
                prompt = (
                    _first_non_empty_str(tool_input, "prompt", "Prompt", "task")
                    or _first_non_empty_str(metadata, "prompt", "Prompt", "task")
                    or perm_target
                )
                subagent_type = _first_non_empty_str(
                    tool_input, "agent", "subagent_type", "subagentType"
                ) or _first_non_empty_str(metadata, "agent", "subagent_type", "subagentType")
            elif perm_low in ("execute", "workflow", "code_mode"):
                capability = "workflow"
                native_tool = native_tool or "execute"
                workflow_script = (
                    _first_non_empty_str(tool_input, "code", "script", "source")
                    or _first_non_empty_str(metadata, "code", "script", "source")
                    or perm_target
                )
                workflow_script_path = _first_non_empty_str(
                    tool_input, "scriptPath", "script_path", "path"
                ) or _first_non_empty_str(metadata, "scriptPath", "script_path", "path")
            elif _is_mcp_tool(perm_tool):
                capability = "mcp"
                native_tool = native_tool or perm_tool
        else:
            tool_low = native_tool.lower()
            if tool_low in _SHELL_TOOLS:
                capability = "shell"
                command = _first_non_empty_str(
                    tool_input, "command", "cmd", "script"
                ) or _first_non_empty_str(raw_dict, "command", "cmd")
            elif tool_low == "read":
                capability = "file_read"
                file_path = _first_non_empty_str(tool_input, "filePath", "file_path", "path", "file")
                read_range = extract_read_range(tool_input)
            elif tool_low in _FILE_WRITE_TOOLS:
                capability = "file_write"
                file_path = _first_non_empty_str(tool_input, "filePath", "file_path", "path", "file")
                if tool_low == "patch" and not file_path:
                    patch_text = _first_non_empty_str(
                        tool_input, "patchText", "patch", "input", "diff", "content"
                    )
                    file_path = _extract_patch_file_path(patch_text)
            elif tool_low in _FILE_SEARCH_TOOLS:
                capability = "file_search"
                file_path = _first_non_empty_str(
                    tool_input, "path", "filePath", "file_path", "directory"
                )
            elif tool_low == "subagent":
                capability = "subagent"
                prompt = _first_non_empty_str(tool_input, "prompt", "Prompt", "task")
                subagent_type = _first_non_empty_str(
                    tool_input, "agent", "subagent_type", "subagentType", "type"
                )
            elif tool_low == "execute":
                capability = "workflow"
                workflow_script = _first_non_empty_str(tool_input, "code", "script", "source")
                workflow_script_path = _first_non_empty_str(
                    tool_input, "scriptPath", "script_path", "path"
                )
            elif _is_mcp_tool(native_tool):
                capability = "mcp"

        if canonical_event in ("prompt_submit", "pre_model") and not prompt:
            raw_prompt = raw_dict.get("prompt")
            if isinstance(raw_prompt, Mapping):
                prompt = _first_non_empty_str(raw_prompt, "text", "prompt")
            elif isinstance(raw_prompt, str) and raw_prompt:
                prompt = raw_prompt
            else:
                prompt = _first_non_empty_str(raw_dict, "text", "lastUserInput")

        raw_inv = raw_dict.get("invocation_num")
        if raw_inv is None:
            raw_inv = raw_dict.get("invocationNum")
        invocation_num = (
            raw_inv if isinstance(raw_inv, int) and not isinstance(raw_inv, bool) else None
        )

        fully_idle = (
            effective_native in _IDLE_STOP_EVENTS
            or raw_dict.get("fully_idle") is True
            or raw_dict.get("fullyIdle") is True
        )

        stop_reason = ""
        if canonical_event == "stop":
            stop_reason = _first_non_empty_str(raw_dict, "stop_reason", "stopReason", "reason")
            if not stop_reason:
                if effective_native == "session.execution.failed":
                    stop_reason = "failed"
                elif effective_native == "session.execution.interrupted":
                    stop_reason = "interrupted"

        subagent_context_type = _first_non_empty_str(
            raw_dict,
            "subagent_context_type",
            "subagentContextType",
            "subagent_type",
            "subagentType",
        )
        if not subagent_context_type and (
            canonical_event == "subagent_start"
            or bool(_first_non_empty_str(raw_dict, "parent_session_id", "parentSessionID"))
            or raw_dict.get("is_subagent") is True
        ):
            subagent_context_type = _first_non_empty_str(raw_dict, "agent")

        session_source = (
            _first_non_empty_str(raw_dict, "session_source", "source")
            if canonical_event == "session_start"
            else ""
        )
        compact_trigger = (
            _first_non_empty_str(raw_dict, "compact_trigger", "trigger", "source")
            if canonical_event in ("pre_compact", "post_compact")
            else ""
        )
        last_assistant_message = _first_non_empty_str(
            raw_dict, "last_assistant_message", "lastAssistantMessage"
        )
        continuation_active = (
            raw_dict.get("continuation_active") is True
            or raw_dict.get("continuationActive") is True
        )

        return CanonicalEvent(
            harness=self.harness_id,
            event=canonical_event,
            session_id=session_id,
            cwd=cwd,
            transcript_path=transcript_path,
            capability=capability,
            native_tool=native_tool,
            command=command,
            file_path=file_path,
            prompt=prompt,
            subagent_type=subagent_type,
            workflow_script=workflow_script,
            workflow_script_path=workflow_script_path,
            session_source=session_source,
            invocation_num=invocation_num,
            continuation_active=continuation_active,
            fully_idle=fully_idle,
            tool_use_id=tool_use_id,
            tool_error=tool_error,
            tool_response=tool_response,
            read_range=read_range,
            last_assistant_message=last_assistant_message,
            stop_reason=stop_reason,
            subagent_context_type=subagent_context_type,
            compact_trigger=compact_trigger,
            raw=raw_dict,
        )

    def format_output(
        self,
        verdict: HookVerdict,
        event: CanonicalEvent,
        ctx: RuntimeContext,
    ) -> tuple[int, str, str]:
        del event, ctx  # OpenCode TS shim handles per-session pendingContext in-process.
        downgraded_observe_deny = verdict.action == "deny" and verdict.mode == "observe"
        if downgraded_observe_deny:
            effective_action = "allow"
            context_text = verdict.context or verdict.reason
            reason_text = ""
        else:
            effective_action = verdict.action
            context_text = verdict.context
            if effective_action == "deny":
                reason_text = verdict.reason or verdict.context or "Blocked by aitools hook policy."
            elif effective_action == "ask":
                reason_text = verdict.reason or verdict.context or "Confirmation required by hook."
            elif effective_action == "continue":
                reason_text = verdict.reason or verdict.context or "Continue requested by hook."
            else:
                reason_text = verdict.reason

        payload: dict[str, Any] = {"action": effective_action}
        if isinstance(reason_text, str) and reason_text:
            payload["reason"] = reason_text
        if isinstance(context_text, str) and context_text:
            payload["context"] = context_text
        if verdict.updated_input is not None:
            payload["updated_input"] = dict(verdict.updated_input)

        return 0, _json_line(payload), ""

    def tool_display_name(self, capability: Capability) -> str:
        return _TOOL_DISPLAY_NAMES.get(capability, "tool")

    def generate_config(
        self,
        manifest: dict[str, Any],
        hooks_root: Path,
        python_exe: str,
        platform: str,
    ) -> dict[str, Any]:
        del manifest, hooks_root, python_exe, platform
        return {}

    def generate_files(
        self,
        manifest: dict[str, Any],
        hooks_root: Path,
        python_exe: str,
        platform: str,
    ) -> dict[str, str]:
        is_windows = isinstance(platform, str) and platform.lower() == "windows"
        if is_windows:
            py_norm = _normalize_windows_path(python_exe)
            root_norm = _normalize_windows_path(hooks_root).rstrip("\\")
            dispatch_norm = f"{root_norm}\\dispatch.py"
        else:
            py_norm = _normalize_posix_path(python_exe)
            root_norm = _normalize_posix_path(hooks_root).rstrip("/")
            dispatch_norm = f"{root_norm}/dispatch.py"

        pre_exact, pre_regex, post_exact, post_regex, lifecycle = _build_manifest_routes(
            manifest, self.harness_id
        )

        package_json = (
            json.dumps(
                {
                    "name": "aitools-opencode-plugin",
                    "private": True,
                    "type": "module",
                    "main": "./index.ts",
                    "exports": {".": "./index.ts"},
                },
                indent=2,
                ensure_ascii=False,
            )
            + "\n"
        )
        index_ts = _render_plugin_ts(
            py_norm,
            dispatch_norm,
            root_norm,
            pre_exact,
            pre_regex,
            post_exact,
            post_regex,
            lifecycle,
        )
        return {
            "package.json": package_json,
            "index.ts": index_ts,
        }


__all__ = [
    "DEFAULT_TIMEOUT_SEC",
    "OpenCodeAdapter",
]
