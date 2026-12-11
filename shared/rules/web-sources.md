## Web Source Reading

**Intent**: **Purpose**: Make every coding agent read web content through a
real browser (Chrome DevTools MCP via `chrome-devtools-mcp` / `chrome-devtools`
skill, or Antigravity's `browser` subagent) instead of non-browser fetch or
search-summary tools (`WebFetch` in Claude Code, `search_web` in Antigravity),
so what the agent acts on is what the page actually says.
**Scope**: Which tool reads web pages, the fallback when no real browser is
available, and how to disclose a fallback. NOT web search (finding pages).
NOT browser automation for testing or debugging (`chrome-devtools` skill).
NOT tool evaluation (`/tool-eval` skill). **Audience**: Every agent, in every
repo, on every platform and environment.

### The rule

When you read any web page — official docs, API references, release notes,
changelogs, READMEs, issues, blog posts, tutorials, Stack Overflow, anything
— strongly prefer a real browser over non-browser fetch or search-summary
tools (`WebFetch` in Claude Code, `search_web` in Antigravity). There is no
"low-stakes" exemption: the cost of a browser read is a few tool calls; the
cost of acting on a wrong summary is unbounded.

Real-browser paths:

- **Primary (all harnesses)**: Chrome DevTools MCP (`chrome-devtools-mcp`).
  Load the `chrome-devtools` skill and follow its guidance/instructions.
- **Antigravity secondary real-browser path**: Antigravity's built-in
  `browser` subagent (`invoke_subagent` with `TypeName: "browser"`) when
  `chrome-devtools-mcp` is unavailable or fails on the page, before falling
  back to `search_web`.

Expand tabs, platform toggles and collapsed sections (`click`) before reading
content that hides behind them. Quote what you record verbatim from the page,
never from memory.

### Why

Non-browser fetch or search-summary tools (`WebFetch` in Claude Code,
`search_web` in Antigravity) convert HTML to markdown or search snippets and
summarize them through a smaller model: two layers of information loss. They
do not run JavaScript, so they miss SPAs, tabbed install instructions,
platform toggles and lazy-loaded content, and they can paraphrase commands,
versions and flags. A real browser renders the page the way a human sees it
and returns the text unchanged.

### Fallback (only when no real browser can be used)

Use non-browser fetch or search-summary tools (`WebFetch` in Claude Code,
`search_web` in Antigravity) only when no real-browser path
(`chrome-devtools-mcp`, and in Antigravity the `browser` subagent) is
available in the session, or fails on the page after a retry (crash, timeout,
a block the browser cannot pass). When you fall back:

- Say so in your response: which URL, which fallback tool was used, and why no
  real browser was used
- Treat the result as a lead, not a fact; do not record output from
  non-browser fetch or search-summary tools (`WebFetch`, `search_web`)
  verbatim in a source-of-truth file — re-read it in a real browser first
- If `chrome-devtools-mcp` is missing or broken, surface that so it can be
  fixed

### Cross-references

- Browser tools and patterns: `chrome-devtools` skill
- How to read a tool's docs: `/tool-ops` skill
- Antigravity browser and doc-access specifics: aitools
  `reference/tool-ops-antigravity.md`
- Before reading a managed tool's docs: `/tool-registry` skill (it may
  already hold verified information)
