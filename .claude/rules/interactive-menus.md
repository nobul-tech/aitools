## Interactive Deploy Menus (this repo)

### Intent

#### Purpose

Govern interactive review menus, cross-platform menu parity, return-value
handling, non-interactive/EOF fallbacks, `[x]abort`, console I/O, encoding, and
JSON field-level review in aitools setup scripts.

#### Scope

Interactive review menus and prompt contracts in `scripts/aitools-lib.{sh,ps1}`
and their setup-script callers. Detailed state machine lives in
`@reference/managed-file-deployment.md`.

#### Audience

Agents and maintainers writing, editing, or auditing interactive menus and
managed-file deployment callers in `scripts/`.

### Pattern

Setup scripts that write managed files use `Deploy-ManagedFile` /
`deploy_managed_file` (aitools-lib) for interactive deployment with diff
review. The full state machine is documented in
`@reference/managed-file-deployment.md`; the choices are governed by
`@.claude/rules/agentic-standards.md` "Managed-file review choices and merge".

There is one review menu: `[o]verwrite` / `[a]ccept & adopt` /
`[m]erge & adopt` / `[s]kip` / `[x]abort`. `[a]` and `[m]` appear only when
the caller passed an adopt target. JSON files get the same choices per
field, without `[m]`.

### Cross-platform parity

PS1 and bash menus MUST show identical options in identical order. When
modifying a menu in one language, update the other immediately. Check scripts
validate this (`check-post-push` step 29: Menu parity audit).

### Return value contract

Every return value from `Deploy-ManagedFile` / `deploy_managed_file` MUST be
handled at **every call site**: `created`, `updated`, `verified`,
`accept & adopt`, `skipped`, `failed`. On `failed` the library has restored
its backups and recorded the error once (`write_error` under the tool name
the caller passed: WHAT the failed step, REASON the write, AI merge, adopt
filter or validation error); on `skipped` it has recorded the
warning once (`@reference/logging.md` section 8). The caller records the
outcome with the deploy tracker, writes no second WARN or ERROR record, and
continues. Scripts with multiple call sites (e.g.,
setup-user-claude deploys both CLAUDE.md and rules) must handle all return
values at each site independently.

**Known limitation:** Step 30 (return value coverage audit) validates at
file level, not call-site level. It can miss incomplete handlers when the
same file has another call site that does handle the value. Manual audit
is required for multi-deployment scripts.

Adding a new return value requires updating:

1. The function itself (both PS1 and bash)
2. `Record-DeployOutcome` / `deploy_tracker_record` (both)
3. Every caller's switch/case block (both)
4. `@reference/managed-file-deployment.md` (spec)

Check scripts validate caller completeness (`check-post-push` step 30).

### Answers: only an offered answer counts

Every choice menu (a fixed set of answers: the review menus, the AI merge
preview, the user-init menus and confirms, reverse discovery) reads its
answer with `read_menu_choice` / `Read-MenuChoice` in
`@scripts/aitools-lib.sh` / `@scripts/aitools-lib.ps1` (commander,
2026-11-13: "no default or other characters should re-ask"):

- Only an offered answer is accepted, in any case, surrounding whitespace
  ignored. Each menu lists its answers (usually the bracketed letters; a
  `[y/n]` confirm also takes `yes` / `no`).
- An empty line (bare Enter), a word, or a letter the menu does not offer
  asks again: the menu prints `  please type one of <a/b/c>` and the prompt
  line again. Nothing is applied until an offered answer arrives.
- EOF (input ended) takes the menu's documented default with a warning:
  input that has ended cannot be asked again.
- Every answer is logged to deploy.log at `detail`
  (`menu answer (<context>): "<typed>" -> <answer>`, `-> not one of ...,
  asked again`, or `EOF -> <default>`).
- A `[y/n]` prompt has no Enter default, so its text has no capital letter.

`shared/shell/aliases.*` cannot load the library: it re-asks the same way with a
local loop and does not log. Free-text prompts, where an empty answer is itself
a value (an alias, a name, `Enter = hostname`, the repos path), are not choice
menus and keep their defaults.

### Non-interactive fallback

Every menu function (`prompt_diff_review`, `review_json_fields`,
`prompt_json_field_review` and their PS1 twins) MUST handle:

- `AITOOLS_FORCE` env var (`--force` / `-Force` on `aitools` and
  `aitools install`): auto-select `overwrite` (including removing `local-only`
  JSON keys in `review_json_fields` / `Review-JsonFields` so LOCAL converges to
  SOURCE, logged at `info`)
- Non-terminal stdin (without `--force`): auto-select `overwrite` on text files
  and differing/source-only JSON fields; safely keep `local-only` JSON fields
  (`keep`, no warning)
- EOF at a prompt (interactive, input ended): log a warning and take that
  prompt's documented default: `overwrite` at the text review menu
  (`prompt_diff_review` / `Prompt-DiffReview`) and at JSON field prompts
  for differing or source-only fields (`prompt_json_field_review` /
  `Prompt-JsonFieldReview`, including the settings.json sync); `skip` at a
  JSON field only in LOCAL (safe non-destructive default even though
  `[o]verwrite` is offered interactively; LOCAL kept); `n` (reject, back to
  the review menu) at the AI merge preview (`_invoke_ai_merge` /
  `Invoke-AiMerge`); empty feedback at the `[r]efine` feedback read, so the
  merge is refined once more (one more AI merge attempt), then EOF at the
  preview rejects it and EOF at the review menu overwrites

An empty or unrecognised answer at an interactive prompt is not a
non-interactive case: it re-asks (see "Answers" above). No AI merge starts
in a run with no terminal or `--force`: no menu is shown. EOF reaches the
merge prompts only after `[m]` was chosen at an interactive review menu.

### Abort

`[x]abort` logs an error and exits 2; a bare exit 2 is a user abort
(D-TS13). Abort ends this setup script. What the runner does next depends
on the script (commander, 2026-10-26: keep this behaviour):

- **`deploy-harness`** (installer Step 23; the first script of the `aitools`
  sync, `deploy_configs` / `Deploy-Configs`): the run stops. The runner
  records one warning, `write_warn "harness files" "aborted by user"`, runs
  no further step, renders the summary and exits 2.
- **Any other setup script** (the `setup-user-*` / `setup-cursor-*` deploy
  scripts, the tool setup scripts): exit 2 is handled like any failure.
  The runner's relay records one error, WHAT `<label> failed (exit 2)`,
  REASON `aborted by user`, counted in the runner's error count, and the
  run continues with the next script.

The script's own abort line is logged and counted, not recorded. Detail:
`@reference/logging.md` 8.3 ("A user abort") and
`@reference/managed-file-deployment.md` "[x]abort".

The installers apply the same rule to their own prompts (gh login, repos path):
terminal and not forced = prompt; otherwise use the default.

### Console I/O

- PS1: `[Console]::ReadLine()` / `[Console]::WriteLine()` -- NOT `Read-Host`
  (adds prompts) or `Write-Host` (can't redirect)
- Bash: `read -r < /dev/tty` / `printf ... > /dev/tty` -- NOT bare `read`
  (conflicts with piped input)
- Choice menus read through `read_menu_choice` / `Read-MenuChoice`, which
  read through `read_tty_choice` / `Read-ConsoleChoice`; free-text prompts
  call `read_tty_choice` / `Read-ConsoleChoice` directly

### Encoding

PS1 menus displaying content from external commands (git, pandoc, etc.) MUST
read via temp file + `[IO.File]::ReadAllText(..., UTF8)`. Never capture
external command stdout through the PowerShell pipeline for display -- OEM
codepage (CP437) mangles non-ASCII. See `@reference/cross-platform-detail.md`
PowerShell pipeline encoding.

### JSON field-level review

JSON config deployments use field-level review rather than text diff
review. There are two regimes.

**SOURCE owns every field** (JSON deployed through `deploy_managed_file`
without `MANAGED_NO_REVIEW=true`, reviewed by `review_json_fields` /
`Review-JsonFields`): each field that differs between SOURCE and LOCAL (key
path; a whole array is one field) is one review with `[o]verwrite` /
`[a]ccept & adopt` / `[s]kip` / `[x]abort` (`[a]` only with an adopt target;
no `[m]erge`). An adopted value is written to the adopt target immediately.
A field only in LOCAL is never written to SOURCE without a review:
interactively it offers `[o]verwrite : remove from local (not in source)` /
`[a]dopt` (when an adopt target exists) / `[s]kip` / `[x]abort` (`[o/a/s/x]`
or `[o/s/x]`), with safe EOF default `s` (skip); non-interactive runs
without `--force` keep it safely (`keep`); explicit `--force` removes it so
LOCAL converges to SOURCE (RFIs `1d6c-26`, `1d6c-27`, Incident `#185`). Key
order is preserved.

**Profile mirror** (unchanged): `settings.json`, mirrored at `profile.json`
`claude.settings`. Only managed fields are shown; preserved fields are never
displayed or changed. Implemented by `prompt_json_field_review` /
`Prompt-JsonFieldReview` (one prompt per leaf), driven by
`sync_managed_json` / `Sync-ManagedJson` in `@scripts/aitools-lib.sh` / `.ps1`.

**Granularity**: review is per-leaf — one independent prompt per divergent
setting, and per rule string for `permissions.{allow,ask,deny}`. When the
live file has a leaf that `profile.json` lacks, that leaf is auto-adopted
into `profile.json` with no prompt. `overwrite`/`adopt`/`skip` are per-leaf; only
`abort` is not: it ends the script (exit 2) and nothing is applied.

**Review display** (when a managed leaf differs):

```text
  <field>: "current" → "proposed"  (source: profile.json)
```

**Menu** (profile mirror):

```text
  [o]verwrite : profile.json value -> settings.json
  [a]dopt     : keep settings.json value -> write to profile.json
  [s]kip      : leave this setting unchanged
  [x]abort    : stop the run
```

(`[x]abort` ends `setup-user-settings` with exit 2. Despite the menu text,
the run does not stop: the runner records ERROR `<label> failed (exit 2)`
with the reason `aborted by user` and continues with the next script; see
"Abort" above.)

- **Adopt** available for every managed leaf (the settings sync mirrors all
  of settings.json in `profile.json`, including permission rules)
- **No `[m]erge`** — JSON fields are discrete values, not text blocks
- **Non-interactive / `--force`**: auto-select overwrite (same as text types)

Cross-ref: `@reference/managed-file-deployment.md` "JSON Config Review
Detail"
