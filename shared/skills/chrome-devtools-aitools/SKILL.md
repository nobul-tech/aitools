---
name: chrome-devtools-aitools
description: "Use when running Chrome DevTools MCP in an aitools-managed
  harness (Claude Code, Cursor, Antigravity, or Claude Code web), reading web
  pages through a real browser, expanding JS accordions/tabs/FAQs, reading
  vendor docs via raw .md or llms.txt shortcuts, sharing a browser across
  parallel agents, or hitting filePath workspace-root restrictions."
---

# Chrome DevTools MCP (aitools Companion)

## Intent

### Purpose

Supplement the upstream vendored Chrome DevTools MCP skills with
`aitools` browser-first rationale, harness configuration, concurrency
discipline, accordion and FAQ extraction, raw Markdown documentation
shortcuts, and Antigravity file-path constraints without modifying
upstream skill files.

### Scope

`aitools` browser-reading addenda and reusable patterns: browser-first
rationale, `--isolated` and D-CHR2 lifecycle args, shared-browser
`pageId` discipline, expanding accordions/tabs/FAQs, raw `.md` and
`llms.txt` shortcuts, and Antigravity `filePath` workspace-root rules.

### Audience

Every agent reading web sources or operating Chrome DevTools MCP in any
repo, platform, or environment managed by `aitools`.

## Overview

`aitools` vendors the 7 official `chrome-devtools-mcp` skills verbatim so
upstream updates sync with zero merge conflicts. All `aitools` overrides,
multi-agent rules, and documentation shortcuts live here in the non-colliding
`chrome-devtools-aitools` companion skill.

## Why Browser-First Reading

Non-browser fetch or search-summary tools (`WebFetch` in Claude Code,
`search_web` in Antigravity) convert HTML to Markdown or search snippets
and summarize them through a smaller model: two layers of information
loss. They do not run JavaScript, so they miss single-page applications
(SPAs), tabbed install instructions, platform toggles, and lazy-loaded
content, and they can paraphrase commands, versions, and flags. A real
browser renders the page the way a human sees it and returns the text
unchanged.

When `chrome-devtools-mcp` is unavailable or fails on a page in
Antigravity, use Antigravity's built-in `browser` subagent before
falling back to `search_web` (see user rule `web-sources.md` for
fallback disclosure rules).

## Harness Browser Lifecycle (`--isolated` and D-CHR2)

Upstream docs describe a persistent Chrome profile; `aitools` intentionally
overrides that default across all managed harnesses:

| Environment | Managed MCP args | Why |
| --- | --- | --- |
| Local macOS / Linux (Claude Code, Cursor, Antigravity) | `npx [-y] chrome-devtools-mcp@latest --isolated` (`-y` in Cursor and Antigravity) | Fresh temporary `user-data-dir` per server start prevents Chrome profile lock collisions across concurrent sessions. Trade-off: no saved logins across restarts. |
| Local Windows (Claude Code, Cursor, Antigravity) | `cmd /c npx [-y] chrome-devtools-mcp@latest --isolated` (`-y` in Cursor and Antigravity) | Same `--isolated` concurrency guarantee via Windows `cmd /c` launcher. |
| Claude Code web (`AITOOLS_ENVIRONMENT=claude-code-web`) | `npx -y chrome-devtools-mcp@latest --isolated --headless --chromeArg=--no-sandbox` | Decision D-CHR2: Linux container runs as root with no X server; Chrome trusts the root NSS store populated with the agent-proxy CA. |

- **Antigravity server key**: `~/.gemini/config/mcp_config.json` uses key
  `chrome-devtools-mcp` (not `chrome-devtools`) to match Antigravity's native
  registration without spawning duplicate servers.
- **Antigravity plugin coexistence**: When the Antigravity Marketplace
  `chrome-devtools-plugin` is enabled, `setup-user-antigravity` adds an
  anchored `"/.agents/skills/<name>"` entry to `~/.gemini/config/skills.json`
  `"exclude"` for each of the 7 colliding upstream skill names, so
  Antigravity loads the plugin's copies, while `chrome-devtools-aitools`
  stays loaded from `~/.agents/skills/`.

### Inspecting CLI flags

Run the server CLI with `--help` for the full flag reference:

macOS / Linux (bash):

```bash
npx -y chrome-devtools-mcp@latest --help
```

Windows (PowerShell):

```powershell
npx -y chrome-devtools-mcp@latest --help
```

## Shared-Browser `pageId` Discipline (`--pageIdRouting`)

Parallel subagents and sessions can share one Chrome DevTools MCP browser
instance, where the active tab can shift between tool calls.

- Since `chrome-devtools-mcp` `v1.16.0`, `--pageIdRouting` defaults to `true`:
  every page-scoped tool (`take_snapshot`, `take_screenshot`, `navigate_page`,
  `click`, `fill`, `wait_for`, `evaluate_script`, `list_console_messages`,
  `list_network_requests`, etc.) requires an explicit `pageId`.
- **Required sequence**:
  1. Create your own tab with `new_page` and capture its returned `pageId`, or
     discover an existing tab's `pageId` via `list_pages`.
  2. Pass that exact `pageId` on every subsequent tool call. Never rely on
     implicit active-tab state or legacy `select_page` ordering.
- **Extension service workers**: When `--categoryExtensions` is enabled,
  `evaluate_script` accepts `serviceWorkerId` instead of `pageId` to inspect a
  background service worker.
- **Background tabs**: Passing `--backgroundNewPages` at server startup opens
  `new_page` tabs without stealing window focus in a shared headed browser.

## Expanding Accordions, Tabs, and FAQs

Many documentation and FAQ pages use JS-rendered accordions or tabs whose body
text stays hidden until clicked. In `take_snapshot`, collapsed items appear as
`tab` or `button` elements with `expandable` state and no inner content.

**Pattern:**

1. Call `take_snapshot` (with `pageId`) to locate collapsed `tab` / `button`
   elements (`expandable` without `expanded`).
2. Call `click` (with `pageId` and element `uid`) to expand one item.
3. Call `take_snapshot` again (with `pageId`) — the expanded text now appears
   inline in the element's accessible name or as child nodes.
4. Repeat for each remaining accordion item.

**Operational tips:**

- **Single-open accordions**: Clicking the next item may collapse the previous
  one — snapshot immediately after each click.
- **Accessible name text**: Expanded content often renders directly inside the
  element's accessible name string rather than as separate child nodes.
- **Large extractions**: Pass `filePath` on `take_snapshot` so large snapshots
  do not flood conversation context.
- **User-gesture gates**: If `click` does not expand a control (some sites
  require a trusted user gesture), ask the user to expand it manually, then
  snapshot.

## Raw `.md` and `llms.txt` Documentation Shortcuts

Navigating directly to a raw Markdown or `llms.txt` endpoint in Chrome DevTools
MCP yields clean, verbatim text without parsing a massive rendered DOM (while
staying browser-first per user rule `web-sources.md`):

| Source | Raw Markdown / Index Pattern | Example |
| --- | --- | --- |
| **Claude Code** | `https://code.claude.com/docs/en/<topic>.md` and `https://code.claude.com/docs/llms.txt` | `https://code.claude.com/docs/en/mcp.md` (rendered pages also have a top-right "Copy page" menu: Copy page / View as Markdown / Open in Claude) |
| **Vercel** | Append `.md` to docs path | `https://vercel.com/docs/agent-resources/vercel-mcp.md`, `https://vercel.com/docs/agent-resources/vercel-plugin.md` |
| **Webflow** | Append `.md` to developer docs path; index at `/mcp/llms.txt` | `https://developers.webflow.com/mcp/reference/getting-started.md`, `https://developers.webflow.com/mcp/llms.txt` |
| **Antigravity** | Append `.md` to docs path | `https://antigravity.google/docs/mcp.md`, `https://antigravity.google/docs/plugins.md` |
| **web.dev** | Append `.md.txt` to article path | `https://web.dev/articles/accessible-tap-targets.md.txt` |

## Antigravity `filePath` Workspace-Root Constraint

In `chrome-devtools-mcp` `v1.16.0`, file-writing and file-reading parameters
(such as `filePath` on `take_snapshot`, `take_screenshot`, or performance
traces) are restricted to the MCP client's negotiated workspace roots, falling
back to the OS temp directory when the client does not negotiate roots.

- Explicit server-side overrides are `--filesystemRoot` and `--workspace`
  (`--allowUnrestrictedPaths` is deprecated).
- In Antigravity (and any client negotiating workspace roots), target a
  `filePath` inside an active workspace root — such as the session scratch
  directory `<workspace>/.scratch/session-<id>/` — or the OS temp directory.
  Writing outside allowed roots fails with a path-restriction error.

## Common Mistakes

| Mistake | Fix |
| --- | --- |
| Editing files inside the 7 vendored upstream skill directories | Put `aitools`-specific guidance here in `chrome-devtools-aitools`; upstream directories are overwritten verbatim by `<repoPath>/scripts/sync-vendored-skills.sh` (`repoPath` in `~/.aitools/config.json`, or `%USERPROFILE%\.aitools\config.json` on Windows). |
| Omitting `pageId` or relying on `select_page` in parallel sessions | Capture `pageId` from `new_page` or `list_pages` and pass it on every page-scoped call. |
| Expecting saved browser cookies/logins across restarts | Remember `--isolated` uses a throwaway profile; authenticate in-session when needed. |
| Passing arbitrary `$HOME`, `/Users/...`, or `%USERPROFILE%\...` paths to `filePath` in Antigravity | Write snapshots/screenshots inside an active workspace root (e.g. session scratch) or the OS temp dir. |
| Reading or citing the raw tool registry JSON path | Invoke the `/tool-registry` skill for MCP server versions, flags, and platform configs. |

## Cross-References

**Upstream vendored Chrome DevTools MCP skills** (load by skill name):

- `chrome-devtools` — core page navigation, snapshots, CSS inspection
  (`get_css_styles`), logpoints (`set_logpoints`), network mocks, and
  extension testing
- `a11y-debugging` — accessibility auditing based on web.dev guidelines
- `cookie-debugging` — cookie, session, auth redirect, and consent
  debugging
- `debug-optimize-lcp` — Largest Contentful Paint performance profiling
  and optimization
- `inspect-in-devtools` — interactive Chrome DevTools UI inspection and
  comment threads
- `memory-leak-debugging` — heap snapshots and JS/Node.js memory leak
  diagnosis
- `troubleshooting` — diagnosing connection, target, and server startup
  failures

**Governance and maintenance:**

- MCP server versions, platform commands, and overrides: `/tool-registry`
  skill
- Browser-first web reading rule: user rule `web-sources.md`
- Google Chrome (`chrome-devtools-mcp`) operational reference:
  `~/.aitools/reference/tool-ops-google-chrome.md`
  (`%USERPROFILE%\.aitools\reference\tool-ops-google-chrome.md` on
  Windows)
- Vendored upstream pin and sync tool:
  `<repoPath>/scripts/vendored-skills.json` and
  `<repoPath>/scripts/sync-vendored-skills.sh` (resolve `<repoPath>` from
  `repoPath` in `~/.aitools/config.json`, or
  `%USERPROFILE%\.aitools\config.json` on Windows)
