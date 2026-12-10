# baf2-5-compaction-tests report v1.0: Grok Build compaction and pruning settings, tested

**Intent**: **Purpose**: evidence, by isolated test, for what each Grok Build compaction and
pruning setting does on this Mac, and the recommended TOML block for maximum fidelity and control,
with its cost. **Scope**: the settings in plan finding F-8 (`plans/grok-build-context-management.md`),
tested in isolated `GROK_HOME`/`HOME` runs. NOT the Cursor IDE, NOT harness hooks (baf2-6), NOT
deploying settings (baf2-7). **Audience**: the session commander, then baf2-7-profile-deploy and
baf2-8-governance-docs.

v1.0, 2026-12-10. Mission baf2-5-compaction-tests (agent 2c8e85a3-f01b-4990-a13a-17edc5085929, level 1),
session 91343f5b-12d7-4e87-aad4-8b9cb7b2baf2. Brief:
`.scratch/session-91343f5b-12d7-4e87-aad4-8b9cb7b2baf2/baf2_baf2-5-compaction-tests-brief.md`.
Tested on Grok Build `grok 2.0.15 (f5c6f2a85b5a, public 1.0.106) [unified]`, macOS, model
`claude-haiku-5-5` (hosted) and a local mock model (custom endpoint, zero tokens).

Delegate reports (same directory), with full per-case detail:
`5929-1-threshold-report.md`, `5929-2-pruning-report.md`, `5929-3-modes-report.md` (v1.1),
`5929-4-relaunch-report.md`. Evidence roots (gitignored, this machine only):
`/Users/new-jose/repos/aitools/.scratch/session-baf2-5-cmp/` (mine), `session-5929-1-thr/`,
`session-5929-2-prn/`, `session-5929-3-mod/`, `session-5929-4-rel/`.

## 1. Answer

1. **"thresholds at 100% if it disables auto compact. test it."** It does not. No setting disables
   auto-compaction in Grok Build 2.0.15.
   - **Hosted models** (served through Cursor's backend, which includes Jose's
     `claude-opus-5-5[fast=false,context=1m]`) ignore every threshold key: `[session]`,
     `[model.<id>]` and `GROK_AUTO_COMPACT_THRESHOLD_PERCENT`. Auto-compaction fires at a fixed
     **85%** of the model's window, at the start of a turn. With all three set to 100, the daemon logged
     `"thresholdPercent":85` and compacted at 94% (5929-1 case H8; I re-read the log line myself).
     Only claude-haiku-5-5 was tested. That other hosted models behave the same is inferred from the code path,
     and that a 1M window moves the point to about 850,000 tokens is also inferred.
   - **Custom-endpoint models** (`[model.<id>]` with a `base_url`) honor the threshold. At 100, compaction fires
     when the estimate reaches 100% of `context_window`: it moves, it is not disabled. When the
     provider rejects a request as too long, Grok Build always forces a compaction and retries.
2. **Tool-result pruning (`[compaction.pruning]`)**: the defaults lose nothing on this install. A
   9,989-character tool result was kept in full, both in the request and in storage, through turn 13. The model
   quoted the head, middle and tail canaries exactly. No pruning key changed anything, including
   an aggressive block meant to force loss (5929-2; I re-checked the aggressive case).
3. **`compaction_mode`, `compaction_detail`, `compaction_verbatim_input`, `two_pass_compaction`**
   have no effect on this install, whether set in config.toml or as `GROK_*` variables. Across 11
   manual cases the summarizer input was identical. What a compaction keeps:
   - **Manual `/compact`**:
     - summarizer: gemini-3.7-flash-low, not the session model;
     - keeps: one summary message plus the last *user* message verbatim;
     - fidelity: 7/7 canaries kept at about 27k tokens.
   - **Auto-compaction**:
     - summarizer: the session model, billed in the turn;
     - keeps: one summary and nothing verbatim; the prompt that triggered it is paraphrased;
     - fidelity: 6/7 and 5/7 canaries; the last assistant reply was lost both times (5929-3,
       independent verifier PASS).
4. **When settings take effect**:
   - Each `grok -p` and each window with its own daemon reads config.toml fresh at launch, so a
     change applies on the next launch.
   - On a shared leader service (`features.shared_daemon` / `--leader`), the threshold keys and
     `context_window` are frozen when the service starts and apply only after it restarts.
   - The `[features]` compaction keys and `[compaction.pruning]` never reach the daemon.
   - Jose's machine today runs one daemon per window and no leader (5929-4).
5. **Recommended block**: section 4. In short: keep the 1M-context model, set the threshold to 100
   (it controls only custom-endpoint models), and set `[compaction.pruning] enabled = false` as a
   guard. Leave the four `[features]` compaction keys out: they are no-ops. The real fidelity levers
   are outside config.toml: a file-based handoff before compaction, and a manual `/compact` before
   the 85% point.

## 2. Why the documented keys mostly do nothing here

This unified build runs every turn on the "daemon route": a Cursor agent-host (node bundle under
`~/.grok/runtime/<hash>/host-dist/`), one per process. Sessions are stored as
`$GROK_HOME/agent-host/sessions/<id>/session.sqlite`. The documented `updates.jsonl` and
`compaction_checkpoints/` are not written. Static and tested evidence:

- **Static:** the daemon bundle has no pruning code (no `soft_trim`, `keep_last_n_turns` or
  `hard_clear` identifiers). Its compaction telemetry hardcodes `compaction_mode:"summary"` and
  `two_pass:"disabled"`. It applies `autoCompactThresholdPercent` only on the private-inference
  (custom-endpoint) path; hosted models use a built-in `AUTO_COMPACT_THRESHOLD_PERCENT=85`
  (recon `baf2-5-compaction-tests-recon.md` R4; 5929-1 code reading).
- **Mechanism (5929-4):** for a custom-endpoint model, the launching process writes
  `$GROK_HOME/agent-host/private-inference-<pid>.toml` with the resolved threshold and window. It
  passes the file as `CURSOR_PRIVATE_INFERENCE_CONFIG` and the daemon reads it once at start. For hosted
  models no channel carries these keys. Remote overrides for all of them are `null`.
- The keys may act on Grok's "native route". Whether that route can be selected on this unified
  build is unknown.

## 3. Per-setting results

Every run used `/Users/new-jose/repos/aitools/.scratch/session-baf2-5-cmp/gb-run.sh <GROK_HOME>
<project> [VAR=value ...] -- -p "<prompt>" --output-format streaming-json --no-memory -m <model>`
(`env -i`, isolated `HOME` and `GROK_HOME`, a temp project with its own git repo; `-r <id>` to
continue). Signals: the stream events `auto_compact_started` / `auto_compact_completed`, and the daemon log line
`[summarization-trigger] ... "thresholdPercent":T`.

| Setting | Value(s) tested | Observed | Evidence |
|---|---|---|---|
| `[session] auto_compact_threshold_percent` | 100, hosted | ignored; compacted at 85% (94% at turn start) | 5929-1 H8: `session-5929-1-thr/out/hf100-*`, `gh-hf100/agent-host/daemon-logs/` |
| same | 100, custom endpoint | no compaction at 86.5%; compacts at 100%+ | 5929-1 M1, M4; my re-run `session-baf2-5-cmp/verify1.sh`, `v1/` |
| same | 0 / 50 / 99 | 0: compacts every turn, turn 1 included; 50, 99: exact (`>=`) | 5929-1 sv0, mv50, mv99a/b |
| same | 101-255 | treated as 100 | 5929-1 sv101c, sv255 |
| same | 256, -1, "x" | **startup error, exit 1**: `invalid value: integer \`256\`, expected u8 in \`session.auto_compact_threshold_percent\`` | 5929-1 sv256, svneg, svstr |
| `[model.<id>] auto_compact_threshold_percent` | 100, hosted | ignored (85) | 5929-1 H4, H8 |
| same | 100 / 101 / -1, "x", 99.5, custom | 100 honored; 101 = 100; invalid **silently ignored** (85) | 5929-1 M2, mv101c, mvneg/mvstr/mvflt |
| `GROK_AUTO_COMPACT_THRESHOLD_PERCENT` (undocumented) | 10/100 hosted; 0-100 and invalid custom | hosted: ignored; custom: honored, out-of-range silently ignored | 5929-1 H5, M3, ev* |
| Precedence (custom endpoint) | combinations | env > `[model.<id>]` > `[session]` > 85 | 5929-1 ps*, pe* |
| `[model.<id>] context_window` | 40000 / 30000 hosted; 40000-100000 custom | hosted: ignored (window stays 300,000 for haiku); custom: honored | 5929-1 H1; 5929-4 c-cw30k, m6 |
| `GROK_DEBUG_CONTEXT_WINDOW` | 40000 hosted; 100000 custom | hosted: no effect; custom: honored | 5929-1 H2; 5929-4 m7 |
| `compaction_at_tokens` / `compactions_remaining` / `compaction_at_percent` | false, 30000 / 0 / 100 | none stops compaction; the first two only set `x-compaction-at` / `x-compactions-remaining` request headers | 5929-1 alt1-alt4 |
| Context fills past the window at 100 | hosted 314,477-token request; custom provider rejection | hosted: accepted, compaction only at the next turn start; custom: forced compaction (`input_token_limit_error`) and retry; fails after 20 retries if compaction cannot shrink it | 5929-1 H9, M5, M6 |
| `[compaction.pruning]` all 7 keys + aggressive block | defaults; enabled=false; keep_last_n_turns 1000; soft_trim_threshold 1e6; head/tail 1e6; hard_clear_age_turns 1000; retained after_request; keep 1/trim 100+100/clear 2 | no change in recall, prompt size or storage; nothing pruned by default | 5929-2 `session-5929-2-prn/runs/<case>/` |
| `[compaction.pruning]` type errors | `enabled = "notabool"` | the whole config.toml fails to load; `retained = "bogus"` is accepted silently | 5929-2 `runs/i-*/inspect.json` |
| `[features] compaction_mode` | summary, transcript, segments | no effect (identical summarizer input, `fullPromptLength` 14,937) | 5929-3 `session-5929-3-mod/compare-manual.log` |
| `[features] compaction_detail` | none, minimal, balanced, verbose (under segments) | no effect | 5929-3 m-detail-* |
| `[features] compaction_verbatim_input` / `two_pass_compaction` | false | no effect | 5929-3 m-verbatim-false, m-twopass-false |
| the four `GROK_COMPACTION_*` / `GROK_TWO_PASS_COMPACTION` env vars | all non-default | no effect (inherited by the daemon, never read) | 5929-3 m-env-segments; 5929-4 row 11 |
| `GROK_CONFIG_PATH` overlay | `[session]` and `[model.mock]` threshold | ignored | 5929-4 m3, m4 |

Relaunch versus restart (5929-4 section 3; mock model, 0 tokens):

| Setting | New process (`grok -p`, own daemon) | Shared leader, no restart | After restart |
|---|---|---|---|
| `[session]` threshold (config.toml) | applies | does not apply | applies |
| `GROK_AUTO_COMPACT_THRESHOLD_PERCENT` | applies | does not apply (the window joins the running service) | by mechanism |
| `[model.<id>]` threshold | applies | does not apply | applies |
| `[model.<id>] context_window` | applies | does not apply | by mechanism (not tested) |
| `[features]` compaction keys, `[compaction.pruning]` | never reach the daemon | n/a | n/a |

RFI 2730-4-1 (from baf2-4, relayed by the session commander): on a shared service, both threshold
keys need a service restart. A changed value does not reach the next session until the service
restarts (5929-4 rows 1 and 4, verified in both directions).

## 4. Recommended max-fidelity block

For baf2-7 to merge into `$GROK_HOME/config.toml`. Every test here used that file, and baf2-4 owns the final answer on which file Grok Build reads:

```toml
# Grok Build 2.0.15 [unified], daemon route. baf2-5-compaction-tests v1.0 (2026-12-10).
[models]
default = "claude-opus-5-5[fast=false,context=1m]"  # already live; the 1M window is the only lever that delays hosted auto-compaction

[session]
auto_compact_threshold_percent = 100  # hosted models ignore it (fixed 85%); custom-endpoint models compact only at the full window

[compaction.pruning]
enabled = false  # no effect on this route today (nothing is pruned); guards a future build or the native route
```

Each choice, with evidence and cost:

| Choice | Effect on this install | Cost |
|---|---|---|
| Keep `context=1m` | Hosted auto-compaction moves from about 255k (300k window) to about 850k tokens (inferred from the fixed 85%, not tested) | Each later turn re-sends up to about 850k tokens, mostly as cache reads. The auto-compaction turn re-reads the whole context through the session model: about 293k tokens at a 300k window (5929-3), so about 850k at 1M. Latency grows with context size |
| Threshold 100 | None on hosted models. On custom-endpoint models: compaction only at the full window, and a provider overflow is handled by forced compaction and retry (5929-1 M6) | None on hosted. On custom endpoints, no headroom for the reply: the first oversize request is rejected, then forced compaction runs. The u8 range is 0-255; 256, negative or a string stops Grok from starting |
| `pruning enabled = false` | None today; protects against pruning appearing in a future build or the native route | None today. If pruning ever became active, keeping old results would cost about 4,125 tokens per 10k-char result in every later request (5929-2 negative control). Values must be type-correct: a type error stops the whole config loading |
| Omit `compaction_mode`, `compaction_detail`, `compaction_verbatim_input`, `two_pass_compaction` | They do nothing here (5929-3) | Setting them is harmless but would document a control that does not exist |
| Do not set `[model.<hosted id>] context_window` | Ignored for hosted models (5929-1 H1) | n/a |

Fidelity levers outside config.toml, from the evidence (for baf2-6 and the commander):

- **Handoff in a file, before compaction.** Neither pipeline keeps the last assistant reply verbatim,
  so the Claude Code practice "the handoff is the last reply before `/compact`" fails on Grok Build. A
  PreCompact hook (matcher `manual`/`auto`) that writes or points to a handoff file is the only way
  that survives (5929-3 answer item 5; baf2-6 owns the hook).
- **Manual `/compact` before 85%.** At equal input, manual compaction kept 7/7 canaries and the last
  user message verbatim; auto kept 5-6/7 and nothing verbatim. Manual is also cheaper: a 6-7 s
  gemini-3.7-flash-low call whose tokens do not appear in the session usage, against the session model
  re-reading the whole context (5929-3). It runs headless with `-p "/compact" -r <id>`.
- **If leader mode is ever enabled**, deploying a threshold or window change also requires restarting the
  service (`grok leader kill`, the commander's action only) (5929-4).

## 5. Verification

- Each delegate verified its central finding independently:
  - 5929-1: re-ran 7 mock cases on fresh homes;
  - 5929-2: re-ran the defaults with new canaries, plus a negative control;
  - 5929-3: verifier b2ff-1-verify, VERDICT: PASS;
  - 5929-4: a reverse-direction re-run in a fresh home.
- Mine (baf2-5):
  - **5929-1, re-run.** `session-baf2-5-cmp/verify1.sh`, copied mock, 0 model tokens. Default config:
    turn 2 compacted, `"thresholdPercent":85`. `[session] = 100`: no compaction at about 86.5%.
  - **5929-1, hosted evidence.** The H8 daemon log holds `"estimatedTokens":282784,
    "contextWindow":300000,"thresholdPercent":85`, with `cfg-hf100.toml` setting both keys to 100;
    its stream holds `auto_compact_started` `percentage 94`.
  - **5929-2.** In the aggressive case, the turn-5 answer matches `key.json` exactly (HEAD-K3
    d3f2a66d981b, MID-K3 f67bd276d98d, TAIL-K3 63055f81abe8), the probe made 0 tool calls, and the
    config holds the aggressive block.
  - **5929-3.** `compare-manual.log` shows the same summarizer and `fullPromptLength` 14937 across modes.
  - **5929-4.** `out/verify-reverse.log` meets all four expectations.
- Isolation audit (requested by the session commander, relaying baf2-4 2730-2):
  - Every result in this report comes from runs started with `env -i HOME=<iso> GROK_HOME=<iso>`, through `gb-run.sh`. `audit-envi.sh` found every delegate script that starts `grok` calling `gb-run.sh`. `audit-envi-tx.py` found no Shell command in any delegate transcript (5929-3's verifier included) that starts `grok`/`agent` outside the wrapper.
  - The only non-`env -i` runs were my recon `smoke0.sh` and `inspect0.sh` (09:42; plain `env HOME= GROK_HOME=`, inheriting the live `GROK_*` variables). Every fact they supported was re-established by `env -i` runs: the auth check (my `gb-run.sh` smoke at 09:45), the `session.sqlite` storage (all delegate runs), and the 300k haiku window (5929-1 `maxTokens 300000`). No result depends on them alone.
- Process check: no process with any mission scratch path in its command line remains. The live service
  (pids 53579/53581/53582) was never touched.

## 6. Unknown or not run

- Hosted models other than claude-haiku-5-5. Compaction at about 850k for a 1M window is inferred,
  not tested (RFI 5929-1-1 recommends not spending about 2-3M tokens on it).
- The native route: whether it can be selected on this build, and whether the documented keys act
  there.
- Pruning at high context fill. Tool results other than shell. Interactive TUI (non-leader) across
  launches. A change while a per-window daemon is open. `GROK_CONFIG_PATH` for `context_window` and the
  `[features]` keys.
- A second auto-compaction sample per config (one each).
- Whether Cursor's backend acts on `x-compaction-at` / `x-compactions-remaining` for hosted models.
- `features.compaction_tool_choice` (documented, not tested).

## 7. Observations for baf2-8 and the incident process

- INCIDENT (docs vs behaviour): docs `04-slash-commands.md` line 33 says to "tune it with `[session]
  auto_compact_threshold_percent`", and `26-config-reference.md` lists the `[features]` compaction
  keys with no "Daemon route only" note. On this route the hosted threshold and all four
  feature keys have no effect.
- INCIDENT (harness): the `/handoff` skill relies on the last reply surviving `/compact`. That is false
  on Grok Build (5929-3).
- Each compaction summary carries a "Transcript location" pointing at an `agent-transcripts/`
  JSONL that headless runs never write. Its text also says "Currently tool calls and results are
  excluded."
- Invalid per-model and env threshold values are ignored with no warning. A type error in
  `[compaction.pruning]` stops the whole config file loading.
- `26-config-reference.md` `features.shared_daemon` says a joining window must have the same
  "environment". A window with an extra `GROK_*` variable still joined (5929-4).
- The workspace memory note `topics/grok-build-tool-result-pruning.md` says pruning drops context
  silently. On this route that is contradicted by test (5929-2).
- The real `~/.grok/docs/user-guide` was rewritten at 09:49 (22 files) and 09:52:23 (29 files) by grok
  processes run with the real home. Verbatim pre-rewrite quotes are in the recon, R6.

## 7a. Open RFIs carried up from delegates

- **RFI baf2-5-1:** should the threshold be 100 or 95 for custom-endpoint models? Suggest 100: it matches "max fidelity", and the forced-compaction fallback worked in 5929-1 M6.
- **RFI 5929-1-1:** spend about 2-3M tokens to confirm that a 1M-context hosted model compacts at about 850k? Suggest no: record it as inferred, and confirm it when a real long session reaches it.
- **RFI 5929-2-1:** re-test pruning near high context fill, or on the native route if a way to select it is found? Suggest: fold one early 10k tool result into the next near-full hosted run, if one is run for another reason. Do not schedule a dedicated run.
- **RFI 5929-3-2:** should the `/handoff` incident go to the session commander now, or into baf2-8's governance pass? Suggest baf2-8, with 5929-3's evidence.

## 8. Files and cost

- Mine, all under `session-baf2-5-cmp/`:
  - recon `baf2-5-compaction-tests-recon.md` (v1.1) and notes `baf2-5-compaction-tests-notes.md`;
  - scripts `smoke0.sh`, `inspect0.sh`, `sqlite0-peek.py`, `strings0.sh`, `bundle0.pl`, `bundle1.pl`,
    `gb-run.sh` (the shared clean-environment wrapper), `verify1.sh`, `extract-aar.py`,
    `wait-reports.sh`, `cleanup-creds.sh`;
  - outputs `smoke0-*.log`, `inspect0.json`, `strings0-*.log`, `bundle0-counts.log`, `v1/`,
    `cleanup-creds.log`;
  - delegate prompts `prompt-t1..t4.txt` and AAR extracts `5929-*-aar.txt`.
- Delegate briefs: `.scratch/session-91343f5b-12d7-4e87-aad4-8b9cb7b2baf2/baf2_5929-{1-threshold,2-pruning,3-modes,4-relaunch}-brief.md`.
- Model tokens, as reported by each run's usage:

  | Who | Tokens |
  |---|---|
  | 5929-1 | 2,087,524 |
  | 5929-2 | 1,733,049 |
  | 5929-3 | 2,442,060 (excluding 12 unreported gemini summarizer calls) |
  | 5929-4 | about 115,000 |
  | baf2-5 smoke runs | about 46,000 |
  | **Total** | **about 6.42 million**, mostly cache reads on claude-haiku-5-5 |

  All mock runs cost 0.
- Credential copies: 107 copies of `~/.grok/auth.json` made in isolated homes were removed by
  `cleanup-creds.sh` (list in `cleanup-creds.log`). The live file is unchanged.
