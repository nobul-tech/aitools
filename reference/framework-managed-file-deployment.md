# Managed File Deployment

## Intent

### Purpose

Document the framework for deploying and reconciling harness content across
machines.

### Scope

What configuration management principles we adopted and why. NOT the state
machine, menu options, or return value contracts (those are in
`@reference/managed-file-deployment.md` and
`@.claude/rules/managed-file-deployment.md`).

### Audience

Agents working on deployment scripts, framework adoption work.

## Source Discipline

Configuration management — drift detection, reconciliation, and state
machines. Managed configurations deployed to multiple machines drift
from source. The system must detect drift, present reconciliation
options, and track outcomes.

## How We Adopted It

- **Deployment types** → markdown, JSON config, scripts and hook modules
  (including Python hook packages in `@shared/hooks/ait_hooks/`) — each
  with an appropriate merge strategy across supported harnesses (Claude
  Code, Cursor / Grok Build, Antigravity native `AGENTS.md`, rules and
  `skills.json`, and native hook configs)
- **Interactive review** → diff display for text, field-level review
  for JSON. User sees what changes before it happens.
- **Adoption flow** → user modifications flow back to source (adopt),
  preventing fork divergence
- **Backup before write** → every deployment backs up the target
- **Outcome tracking** → every deployment resolves to one governed
  outcome (`created`, `updated`, `verified`, `accept & adopt`, `skipped`,
  `failed`), recorded by the deploy tracker; `failed` is one error,
  recorded with `write_error` and the write or merge error as its reason
  (`@reference/logging.md` section 8), and the run continues
- **Non-interactive fallback** → `AITOOLS_FORCE` and non-terminal stdin
  select overwrite with no menu (SOURCE wins; a JSON field only in LOCAL is
  kept); EOF at a prompt takes that prompt's default with a warning
  (`@.claude/rules/interactive-menus.md` "Non-interactive fallback")

## How It's Maintained

- Deployment type table updated when new file types are onboarded
- Menu parity audit (check-post-push step 29) verifies PS1 and bash
  menus match
- Return value coverage audit (step 30) verifies all callers handle
  all outcomes
- `@reference/managed-file-deployment.md` is the state machine spec

## Implementing Artifacts

- `@.claude/rules/managed-file-deployment.md` (deployment type rule)
- `@reference/managed-file-deployment.md` (state machine spec)
- `@.claude/rules/interactive-menus.md` (menu patterns)
- `@.claude/rules/config-file-safety.md` (JSON write safety)
- `scripts/deploy-harness.sh/.ps1` (deployed harness staging to `~/.aitools/`)
- `scripts/setup-user-antigravity.sh/.ps1` (Antigravity Option AGY-Direct:
  `~/.gemini/config/{AGENTS.md,rules/*.md,skills.json}`; removes the retired
  `~/.gemini/config/plugins/aitools/`)
- `scripts/setup-user-hooks.sh/.ps1` and `scripts/register-hooks.py`
  (cross-harness native hook registration)
- `deploy_managed_file()` / `Deploy-ManagedFile` in aitools-lib

## Cross-References

- Framework registry: `/frameworks` skill
- Three-layer governance: `@reference/framework-three-layer-governance.md`
