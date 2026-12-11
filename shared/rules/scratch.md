## Session Scratch Files

**Intent**: **Purpose**: Govern where every agent puts the temporary files a
session produces — temp scripts, captured logs, commit messages, PR and
issue bodies — so they land in one session scratch directory instead of
being inlined in tool calls or scattered across the repo. **Scope**: The
governing principle, when to invoke the `/scratch` skill, the delegating
agent's duty to name a delegate's scratch directory, and the enforcement
layers. NOT directory layout, file naming or the commit and PR patterns
(`/scratch` skill). NOT harvest classification, promotion or pruning
(`/harvest` skill; aitools `reference/artifact-harvesting.md`). NOT the
Bash command limits themselves (USO "Simple Bash commands only", enforced
by the standing-order-guard hook). **Audience**: Every agent in every repo,
and every agent that writes a delegation prompt.

### Governing principle

A session's temporary repo files live in its session scratch directory,
`<root>/.scratch/session-<id>/`, and nowhere else:

- every script longer than about three lines, or that needs `&&`, `||`,
  `;`, `$(...)` or backticks;
- every captured command or check output;
- every commit message (`git commit -F`);
- every PR, issue or comment body (`gh ... --body-file`).

Scratch directory names `<root>/.scratch/session-<id>/` are used
**verbatim** — `<id>` is the full session id (or a delegate's mission
name) with **no 10-character cap** (`session_start_init.py` and
`scripts/ait-harvest.py` use a 10-character prefix only as a read-only
fallback for pre-2026-10-31 legacy directories and never consult
`.current-session` when `session_id` is known).

In Antigravity, `shared/hooks/ait_hooks/hooks/session_start_init.py`
(via `shared/hooks/dispatch.py`, `~/.gemini/config/hooks.json`) creates
`<root>/.scratch/session-<Conversation ID>/` when deployed and active,
and never writes `.current-session`. If no `Session scratch directory:`
line is in your context, create `<root>/.scratch/session-<id>/` manually
and **NEVER create or overwrite `<root>/.scratch/.current-session`** —
it is written only for live Claude Code sessions in the same checkout.
Keep Antigravity's built-in `~/.gemini/antigravity/brain/<id>/scratch/`
for **non-repo** work only; repo temporary files always go in
`<root>/.scratch/session-<id>/`.

Nothing that must carry forward lives there. Handoff files, plans,
mission reports, decisions and versions for review go to a tracked path
and are committed. (By default `/handoff` prints the handoff in the
terminal and writes no file: tested on Claude Code, other harnesses not
yet tested.) Scratch never leaves the machine, and in a git worktree it is
deleted with the worktree.

Files go in with your file-write tool (`Write` in Claude Code,
`write_file` in Antigravity), not with heredocs or `echo` redirects in a
shell call. Agents do not delete scratch files; the harvester decides
what to keep.

### When to invoke /scratch

Invoke the `/scratch` skill when ANY of these arise:

- Writing a temp script, a commit message, or a PR or issue body
- Capturing a command's or check's output to a file
- The standing-order-guard blocks a long or compound shell command
- You need your session scratch directory and no `Session scratch
  directory:` line is in your context (hooks not deployed, subagent, or
  post-compaction)
- You are a delegate, or you work in a git worktree
- Choosing a file name whose harvest outcome matters
- User says `/scratch`

### Delegation duty

A delegate gets no SessionStart hook and so has no scratch directory.
Every delegation prompt states, by absolute path, the scratch directory the
delegate creates and uses: `<the delegate's repo or worktree
root>/.scratch/session-<name>/` (used verbatim — no 10-character cap;
the 10-character prefix is only a read-only fallback for pre-2026-10-31
legacy directories). The prompt tells the delegate to invoke `/scratch`,
and names the tracked path for anything it hands back. This is part of
the Access / Mission manifest delegation element (user rule
`delegation.md` and `/delegate` skill).

### Enforcement

| Layer | Mechanism | State |
|-------|-----------|-------|
| Prevention | This rule; the `/scratch` skill; USO "Scratch files for complex scripting" | Auto-loaded in Claude Code / Cursor / Grok Build once deployed; read explicitly via Option (b) read list in Antigravity |
| Detection | `standing-order-guard` (`shared/hooks/ait_hooks/hooks/standing_order_guard.py` via `shared/hooks/dispatch.py`): checks shell commands of 4+ lines and `&&`, `\|\|`, `;`, `$(...)`, backticks | Enforce in Claude Code; observe in Antigravity / Cursor / Tier-2 harnesses (self-enforce while in observe or when hooks are not deployed) |
| Detection | `delegation-duty-guard` (`shared/hooks/ait_hooks/hooks/delegation_duty_guard.py` via `shared/hooks/dispatch.py`): checks the delegation elements | Observe across supported harnesses (does not yet check for a scratch path); self-enforce when hooks are not deployed |
| Audit | `SessionEnd` (`shared/hooks/ait_hooks/hooks/harvest_session.py`) and `SessionStart` catch-up (`shared/hooks/ait_hooks/hooks/session_catchup.py`) harvest `.scratch/session-*` via installed `~/.aitools/bin/ait-harvest.py` into `harvesting/` (aitools) | `SessionEnd` + `SessionStart` catch-up on Claude Code / Cursor / Grok Build; `SessionStart` catch-up + `Stop` DB checkpoint (`harness_db_sessionend.py`) on Antigravity (no `SessionEnd` event), or manual `/harvest`. Copies only; never deletes |

### Cross-references

- Directory, naming, patterns, lifecycle: `/scratch` skill
- Hook dispatcher & scratch lifecycle modules: `shared/hooks/dispatch.py`, `shared/hooks/ait_hooks/hooks/session_start_init.py`, `shared/hooks/ait_hooks/hooks/session_catchup.py`, `shared/hooks/ait_hooks/hooks/harvest_session.py`
- Antigravity scratch and commit attribution specifics: aitools `reference/tool-ops-antigravity.md`
- Harvesting process: `/harvest` skill
- Delegation prompts: `/delegate` skill; user rule `delegation.md`
- Hook rollout states: aitools `.claude/rules/hook-rollout.md`
- Workspace namespaces: aitools `.claude/rules/aitools-workspace.md`
