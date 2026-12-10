# 5929-2-pruning report v1.0: tool-result pruning in Grok Build 2.0.15 (daemon route), by isolated test

Mission 5929-2-pruning (agent 9341e1f6-4e6a-4d8f-8869-f0394f4a26ab, level 2), for baf2-5-compaction-tests.
Written 2026-12-10. Evidence root: `/Users/new-jose/repos/aitools/.scratch/session-5929-2-prn/` (below: `$S`).

## Answer

**On this install, the defaults lose nothing.** A 9,989-character shell tool result was kept in full, both in
the request sent to the model and in the stored session, through turn 13. Turn 13 is past both documented
limits: `keep_last_n_turns` 3 and `hard_clear_age_turns` 10. The model quoted the head, middle and tail
canaries verbatim at turns 2, 5 and 13.

**No `[compaction.pruning]` setting changed anything measurable.** Each of the seven alternatives, and an
aggressive block meant to force loss (keep 1 turn, trim above 1,000 characters to 100+100, clear after
2 turns), gave the same result as the defaults. Every canary was kept, prompt sizes were the same within
about 150 tokens, and storage was unchanged.

**What this establishes:** `[compaction.pruning]` is parsed by the config loader but has no observable effect
on the daemon route, which is the route this install runs. This holds at low context fill (about 23k of
300k tokens) with `claude-haiku-5-5`.

**Verification:** an independent re-run of the defaults with fresh canaries and a fresh GROK_HOME (13 turns)
reproduced the result. A negative control showed that the probe reports NOT VISIBLE rather than inventing
values, and that the measure would detect a missing result: the 10k result adds about 4,125 tokens to every
later prompt, and a soft-trim would remove about 2,900 of them.

## Method

- Wrapper: every grok call went through `/Users/new-jose/repos/aitools/.scratch/session-baf2-5-cmp/gb-run.sh`
  (`env -i`, isolated HOME and GROK_HOME under `$S/gh-<case>/`, temp project `$S/proj-<case>/`, its own git repo).
  No grok call ran outside it, `inspect` included.
- Config per case: `$S/gh-<case>/config.toml` = `[models] default = "claude-haiku-5-5"`, `[ui] permission_mode =
  "always-approve"`, plus the case's `[compaction.pruning]` block (`$S/blk-<case>.toml`). Set up by `$S/setup-case.sh`.
- File: `$S/gen-canary.py` writes `canary.txt` (9,989 chars) with three canary sets K1..K3 of random 12-hex values:
  HEAD-Kn at offsets 177-221 (inside the first 1,500), MID-Kn at 4,609-4,651 (inside 4,000-6,000, outside
  head 1,500 and tail 1,500), TAIL-Kn at 9,746-9,790 (inside the last 1,500). Answer key `$S/runs/<case>/key.json`.
- Driver: `$S/run-case.py <case> [--turns N] [--probes t:k,...]`. Each turn is one headless run:
  - turn 1: `-p "Run exactly one Shell command: cat canary.txt . After it finishes, reply with only the word DONE. ..."`
    with the default tools;
  - later turns: `-r <session> --tools todo_write` (probe-turn tool list observed: `todo_write, search_tool, use_tool`),
    filler `"Do not use any tool. Reply with exactly: OK"`, probe at turn t asks for HEAD-Kk, MID-Kk, TAIL-Kk
    verbatim or `NOT VISIBLE`;
  - all turns: `--output-format streaming-json --no-memory -m claude-haiku-5-5`.
  Each probe asks for a different canary set, so an earlier answer cannot leak into a later probe, and one
  13-turn session covers the turn-2, turn-5 and turn-13 probes.
- Measured per turn (in `$S/runs/<case>/turns.json`, table via `$S/store-table.py <case>`):
  (a) recall score per canary (KEPT / LOST); (b) prompt size of the turn's request (input + cache read +
  cache creation, from the stream's `end.usage`, cross-checked against the daemon log's `inputTokens`);
  (c) stored history: occurrences of each canary value in every `session.sqlite` blob (`ItemTable`,
  `cursorDiskKV`) and in `agent-transcripts`, the size of each blob holding the file, and any trim or
  placeholder marker (`prun|trimm|omitted|truncat|elided|placeholder|[...|cleared`) in those blobs.
  A count of 4 means the four full copies stored at turn 1; 9 means those plus the probe's question and answer.
- A probe turn with any tool call is void. None were void: 0 tool calls in every probe turn.

## Results per case

The token costs below count every token (input, cache read, cache creation and output). Prompt sizes are the
whole request at that turn. "Stored" means each canary's count in `session.sqlite` and the size of the blobs
that hold the file.

### 1. Defaults (no `[compaction.pruning]` table)
- Config: none beyond the base block. Session `05ababda-a4f1-4f9a-82e9-8dfa202bb193`, 13 turns.
- Turn 2 (control, age 1): HEAD-K1 KEPT, MID-K1 KEPT, TAIL-K1 KEPT. Prompt 21,086.
- Turn 5 (soft-trim zone, age 4 > keep_last_n_turns 3): HEAD-K2, MID-K2, TAIL-K2 all KEPT. Prompt 21,874.
- Turn 13 (hard-clear zone, age 12 > hard_clear_age_turns 10): HEAD-K3, MID-K3, TAIL-K3 all KEPT. Prompt 23,502.
- Prompt grew about 169 tokens per filler turn (21,437 → 23,234), with no drop at any turn. A soft trim of the 4,232-token
  result to 3,000 characters would have dropped about 2,900 tokens, and a hard clear about 4,100.
- Stored: K3 at 4 copies (full) through turn 12; the file blobs (21,094 and 20,356 bytes) unchanged through turn 13;
  0 markers.
- Evidence: `$S/runs/c1-default/` (driver.log, turns.json, t01..t13.jsonl). Cost 319,677 tokens.

### 2. `enabled = false` (short form, turns 1-5)
- Session `51ed5fa5-04eb-4bc1-bce4-fc7eb1bf19b7`. Turn 2 and turn 5: all canaries KEPT. Prompts 21,088 / 21,887.
  Stored: full, unchanged, 0 markers. Same as defaults.
- Evidence: `$S/runs/c2-disabled/`. Cost 136,977.

### 3. `keep_last_n_turns = 1000` (short form)
- Session `7521d7e2-6ec3-48d8-af0b-6f8d25624561`. Turn 2 and turn 5: all KEPT. Prompts 21,109 / 21,895. Stored full.
- Evidence: `$S/runs/c3-keeplast/`. Cost 136,989.

### 4. `soft_trim_threshold = 1000000` (short form)
- Session `85b78e07-db0b-4efb-b52f-36d66b325486`. Turn 2 and turn 5: all KEPT. Prompts 21,086 / 21,799. Stored full.
- Evidence: `$S/runs/c4-softthr/`. Cost 136,564.

### 5. `soft_trim_head = 1000000`, `soft_trim_tail = 1000000` (short form)
- Session `beb6edd7-1c59-4e3a-ad98-b1ae486ade93`. Turn 2 and turn 5: all KEPT. Prompts 21,086 / 21,817. Stored full.
- Evidence: `$S/runs/c5-headtail/`. Cost 136,687.

### 6. `hard_clear_age_turns = 1000` (short form)
- Session `5b60da71-ddbc-4dea-a441-faa4e18f7f64`. Turn 2 and turn 5: all KEPT. Prompts 21,115 / 21,953. Stored full.
- Not run to turn 13: the defaults already kept everything at turn 13, so this setting has nothing to preserve there
  (brief: "If case 1 shows no loss at all, cases 2-7 still run, but a short form (soft-trim probe only) is enough").
- Evidence: `$S/runs/c6-hardclear/`. Cost 137,229.

### 7. `retained = "after_request"` (short form)
- Session `151df3fd-2f52-4c0d-ab31-b80f219d73ca`. Turn 2 and turn 5: all KEPT. Prompts 21,054 / 21,784. Stored full.
- Evidence: `$S/runs/c7-retained/`. Cost 136,509.

### Extra: aggressive block meant to force loss (turns 1-5, probes at turns 2, 3 and 5)
- Config `$S/blk-c0-aggressive.toml`: `enabled = true`, `keep_last_n_turns = 1`, `soft_trim_threshold = 1000`,
  `soft_trim_head = 100`, `soft_trim_tail = 100`, `hard_clear_age_turns = 2`, `retained = "every_prompt"`.
- Session `fb25b104-9e1b-4423-9bb4-afbd141b3f59`. Turn 2 (age 1), turn 3 (age 2) and turn 5 (age 4, past hard clear):
  all nine canaries KEPT. Prompts 21,111 / 21,555 / 22,167: no drop. Stored full, 0 markers.
- This is the strongest single piece of evidence. If any pruning ran, this block would have cut the result to
  about 200 characters by turn 3 and cleared it by turn 5.
- Evidence: `$S/runs/c0-aggressive/`. Cost 137,862.

## Verification

- **Independent re-run of the central finding.** Does pruning lose the middle canary by default? Not with
  the check skill: its verifier assumes it inherits the parent conversation, which a Grok Build `Task`
  subagent does not (plan F-3). Instead, a fresh case `c1-verify` with new random canaries, a new GROK_HOME
  and session `f3acc589-5baf-415b-b02c-25e5e44b2a19` ran 13 turns. All canaries were KEPT at turns 2, 5 and
  13. Prompts were 21,066, 21,792 and 23,533. Storage was full.
  - I checked the scorer by hand: the raw turn-13 text `HEAD-K3: bd51067a31a7\nMID-K3: f669ddc4b921\nTAIL-K3: 4bc66157cfa5`
    matches `key.json` exactly.
  - Evidence: `$S/runs/c1-verify/`. Cost 319,592.
- **Negative control** `cneg-control`, session `3bccd8e6-246b-42ad-a69e-058d00771dad`. Turn 1 runs `cat` on a
  one-line file with no labels (`$S/proj-cneg-control/canary.txt`), and turn 2 probes K1.
  - All three labels came back `NOT VISIBLE`, so the model doesn't invent values.
  - The turn-2 prompt was 16,941 tokens, against 21,066-21,115 with the 10k file. The file is about 4,125 tokens
    of every later prompt, so the prompt-size signal would show a soft-trim (about -2,900) or a hard clear
    (about -4,100).
  - Evidence: `$S/runs/cneg-control/`. Cost 63,490.
- **Format probe** `p0` (2 turns; `$S/runs/p0/`; 71,473 tokens): confirmed the stream format, that `-r` resumes, and
  that turn-2 recall works.

## Config parsing (no model tokens)

`gb-run.sh ... -- inspect --json` was run under isolated GROK_HOMEs (`$S/runs/i-*/inspect.json`):

- Valid non-default block (`$S/blk-inspect-valid.toml`): no `configWarnings`.
- `enabled = "notabool"`, `keep_last_n_turns = "three"`, `retained = "bogus_value"`: `configWarnings`
  `invalid-value`, reason `"the config does not load: invalid type: string \"notabool\", expected a boolean\nin
  `compaction.pruning.enabled`\n"`. A type error in this table stops the whole config file loading.
- `retained = "bogus_value"` plus `unknown_key_xyz = 5`: only `compaction.pruning.?.unknown_key_xyz` "unrecognized
  config key". `retained` is a recognized key, but a bad value isn't flagged at load.

## Static and environmental evidence

- The binary embeds a newer copy of the docs. `$S/doc-extract.pl` extracts the full pruning table with these
  defaults: `enabled` true, `keep_last_n_turns` 3, `soft_trim_threshold` 4000, `soft_trim_head` 1500,
  `soft_trim_tail` 1500, `hard_clear_age_turns` 10, `retained` "every_prompt". It describes `retained` as
  "When the saved session replaces old tool results with a placeholder".
- The on-disk `~/.grok/docs/user-guide/13-memory.md` matched this table again after the 09:52 rewrite (lines 381-393).
  My read at about 09:50 got a stripped version with only three keys, all defaulting to "varies", because I
  read it during the docs rewrite the session commander reported.
- `26-config-reference.md` has no `compaction.pruning` entry.
- The native addon `grok-host-server.node` holds the `PruningSettings` struct field names and the
  `RetainedPruning` enum (`every_prompt`, `after_request`) (`$S/addon-strings.sh`, `$S/addon-strings.tmp`).
  It also holds the remote-setting names `pruning_enabled`, `pruning_keep_last_n_turns`,
  `pruning_soft_trim_threshold` and `pruning_retained`. It contains no trim or placeholder text that I found.
- Remote overrides on the live daemon (read-only, `~/.grok/agent-host/daemon-53579-...remote-settings.json`): `pruning_enabled`,
  `pruning_keep_last_n_turns`, `pruning_soft_trim_threshold`, `pruning_retained` are all `null`. No server-side override.
- Daemon log of an isolated run: turns run as `"runtime":"managed-local"`, `loop":"local_loop"`, context `maxTokens` 300,000.

## Assumptions (from the brief)

- A1 (each headless run starts and stops its own daemon): **verified**. After all runs,
  `ps -axo pid,command | grep session-5929-2-prn | grep -v grep` counted 0 processes.
- A2 (`-r` continues a session headlessly, so the turn-1 result is still in the history at turn 12+): **verified**.
  The same session id came back on every turn, and the canaries were recalled at turn 13.
- A3 (the daemon route may not implement `[compaction.pruning]`): **verified by test** on this route at low
  context fill. No case changed the request, the storage or recall.
- A4 (the model can be kept from re-reading the file): **verified**. `--tools todo_write` left only `todo_write`,
  `search_tool` and `use_tool`, and no probe turn made a tool call. No sample was discarded.

## Unknown, or not tested

- **Shell or native route.** The docs describe a "shell route". I found no documented switch to select it on
  this unified build (recon R3). Pruning may be implemented there; unknown.
- **High context fill.** All runs stayed near 23k of 300k tokens. Whether pruning (or anything else) trims old
  tool results as context nears the compaction point is untested here. That overlaps 5929-1-threshold's scope.
- **Other tools and models.** Only a shell (`run_terminal_command`) result was tested, not `read_file` or
  others, and only `claude-haiku-5-5`.
- **What "turn" means for pruning.** I tested user-prompt turns (one `-p` run each, 13 turns, 14 model
  requests). Even counted per request, the age passed 10.
- **Effect on the live service.** None of this applies to the live Grok Build service; it was not touched.

## Recommendation input for baf2-5 (the TOML block is baf2-5's decision)

- For "max fidelity and control" (GB-3), the measured behaviour already loses nothing on this route.
- An explicit `[compaction.pruning] enabled = false` would cost nothing today and would guard against a future
  build, or the other route, turning pruning on.
- Values must be type-correct: a type error stops the whole config file from loading.
- `retained` isn't validated, so a typo there passes silently.

## Token total

These runs total 1,733,049 tokens of the 3M budget: p0 71,473; c1 319,677; c0 137,862; c2 136,977; c3 136,989;
c4 136,564; c5 136,687; c6 137,229; c7 136,509; c1-verify 319,592; cneg 63,490. Mostly cache reads and writes.

## Files

- Scripts: `$S/gen-canary.py`, `$S/setup-case.sh`, `$S/run-case.py`, `$S/scan-now.py`, `$S/store-table.py`, `$S/show-all.sh`,
  `$S/make-blocks.sh`, `$S/batch.sh`, `$S/batch2.sh`, `$S/doc-extract.pl`, `$S/addon-strings.sh`.
- Config blocks: `$S/blk-*.toml`. Per-case runs: `$S/runs/<case>/`.
- Credential copies: `$S/gh-*/auth.json` (chmod 600), 14 directories (p0, c0-aggressive, c1-default, c1-verify,
  c2..c7, cneg-control, i-valid, i-invalid, i-invalid2). Left for baf2-5's planned cleanup
  (baf2-5 notes "remove auth.json copies from every isolated GROK_HOME").
