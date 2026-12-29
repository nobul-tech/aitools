## Web Source Reading

### Intent

#### Purpose

Read web pages in a real browser so actions rest on rendered text, not
summaries.

#### Scope

Browser preference, fallback disclosure, and verification gates.

#### Audience

Every agent reading web pages in any repo or harness.

### The rule

Read every web page in a real browser instead of fetch/search tools
(`WebFetch`, `search_web`), which drop JS and summarize. No low-stakes
exemption.

- **Primary**: `chrome-devtools-mcp` (`chrome-devtools` and
  `chrome-devtools-aitools` skills).
- **Antigravity secondary**: `browser` subagent (`TypeName: "browser"`) when
  `chrome-devtools-mcp` is unavailable or fails.

Expand collapsed tabs, toggles, and accordions before reading; quote verbatim.

### Fallback

Use `WebFetch`/`search_web` only when no browser works after a retry:

- Disclose URL, fallback tool, and why no browser was used.
- Treat as a lead; never record verbatim in source-of-truth files before
  browser verification.
- Surface missing or broken `chrome-devtools-mcp`.

### Cross-references

- `chrome-devtools`, `chrome-devtools-aitools`, `/tool-ops`, `/tool-registry`,
  `~/.aitools/reference/tool-ops-antigravity.md`
