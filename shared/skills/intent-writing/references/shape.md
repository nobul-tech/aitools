# Intent shape

## Intent

### Purpose

Hold the markdownlint-cli2-compliant intent-block shapes, file-kind
placement, and one live example for each markdown, JSON, and code
form.

### Scope

Placement and shape only. Process, quality checks, and when to load
the skill stay in `../SKILL.md`.

### Audience

An agent drafting or revising an intent after `/intent-writing` loads.

Read this file when writing or checking an intent block. markdownlint
rules cited here were read from
`https://github.com/DavidAnson/markdownlint/blob/main/doc/Rules.md`
(MD001 heading increment, MD013 line length, MD022 blanks around
headings, MD025 single top-level heading, MD036 emphasis used instead
of a heading, MD041 first-line heading).

## Markdown files

Use ATX headings. Surround every heading with a blank line. Do not
use a bold label as a heading. Wrap prose at 80 characters.

A file whose title is `#`:

```markdown
# File title

## Intent

### Purpose

What this file exists to deliver.

### Scope

What this file covers.

### Audience

Who consumes it and what they expect to find.
```

A skill `SKILL.md` has YAML frontmatter, then:

```markdown
# Skill title

## Intent

### Purpose

What this skill exists to deliver.

### Scope

What this skill covers.

### Audience

Who consumes it and what they expect to find.
```

A rule whose title is `##`:

```markdown
## Rule title

### Intent

#### Purpose

What this rule exists to deliver.

#### Scope

What this rule covers.

#### Audience

Who consumes it and what they expect to find.
```

A section intent uses the next heading levels under that section,
with the same three subheadings.

Heading levels increment by one (MD001). A `##` title is followed by
`### Intent`, not `## Intent`.

MD041 does not apply to a rule file whose title is `##`. Keep the
`##` title. Do not add a `#` title to satisfy MD041.

## JSON files

When the schema has `meta`:

```json
"intent": {
  "purpose": "What this file exists to deliver",
  "scope": "What this file covers",
  "audience": "Who consumes it"
}
```

When the schema has no `meta`, keep the three components in the
nearest allowed place and say so. Do not invent a `meta` block.

## Code files

Use the language comment syntax. Label the three components.
Markdown heading syntax is for markdown files.

```python
"""dispatch.py -- multiplexed CLI entry point for aitools
harness-agnostic hooks.

Intent:
    Purpose: Serve as the single Python 3.10+ stdlib CLI invoked by
    every supported AI coding harness for hook events.
    Scope: CLI argument parsing, pipeline orchestration, and
    BrokenPipeError-safe stdout/stderr writing.
    Audience: Native harness hook runners, register-hooks.py, and tests.
"""
```

Read `~/.aitools/hooks/dispatch.py` for the live full text
(`%USERPROFILE%\.aitools\hooks\dispatch.py` on Windows).

Comment syntax: `#` bash, PowerShell, Python, Ruby, Perl, YAML, TOML;
`//` TypeScript, JavaScript, Go, Rust, C/C++; `--` SQL, Lua, Haskell;
`/* */` CSS, Java (or Javadoc `/** */`).
