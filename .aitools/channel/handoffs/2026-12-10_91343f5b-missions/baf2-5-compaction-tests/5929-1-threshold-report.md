# 5929-1-threshold report v1.0: does a 100% auto-compact threshold disable auto-compaction?

**Intent**: **Purpose**: Evidence, by isolated test, for whether a 100% auto-compact threshold
disables auto-compaction in Grok Build 2.0.15 on this Mac, what happens when the context then
fills, and what 0 and other edge values do. **Scope**: `[session] auto_compact_threshold_percent`,
`[model.<id>] auto_compact_threshold_percent`, `[model.<id>] context_window`,
`GROK_AUTO_COMPACT_THRESHOLD_PERCENT`, and the closest alternative controls
(`compaction_at_tokens`, `compactions_remaining`, `compaction_at_percent`). NOT pruning, compaction
modes, relaunch behaviour (sibling missions 5929-2, 5929-3, 5929-4). NOT hooks, NOT deploying settings.
**Audience**: baf2-5-compaction-tests, then the session commander.

v1.0, 2026-12-10, mission 5929-1-threshold (level 2, delegated by baf2-5-compaction-tests,
agent 2c8e85a3-f01b-4990-a13a-17edc5085929; session 91343f5b-12d7-4e87-aad4-8b9cb7b2baf2).
Objective (commander, GB-3, verbatim): "thresholds at 100% if it disables auto compact.  test it."

## Answer

**No. No threshold setting disables auto-compaction in Grok Build 2.0.15.** What 100 does depends
on how the model is served:

1. **Hosted models** (served through Cursor's backend, e.g. `claude-haiku-5-5`; daemon log turn
   routing `"reason":"eligible"`): all three threshold settings are **ignored**. Auto-compaction
   fires at a fixed **85%** of the model's context window (300,000 for claude-haiku-5-5), at the
   start of a turn. With `[session]`, `[model.claude-haiku-5-5]` and the env var all set to 100,
   the daemon logged `"thresholdPercent":85` and compacted at 94% (case H8).
2. **Custom-endpoint models** (`[model.<id>]` with a `base_url`; turn routing
   `"reason":"private-inference-eligible"`): the threshold is honored. **100 means "compact when
   the estimate reaches 100% of `context_window`"**: compaction still fires (case M4). On top of
   that, when the provider rejects a request as too long, Grok Build always runs a forced
   compaction (`triggerReason: input_token_limit_error`) and retries (cases M5, M6).

The commander's order was conditional ("if it disables auto compact"). The condition is false.

Scope of the hosted claim: tested on claude-haiku-5-5 only. That other hosted models (for example
the commander's live default `claude-opus-5-5[fast=false,context=1m]`) behave the same is an
inference from the code path (every hosted model goes through the same managed-local client, R4
below), not a test. That a `context=1m` variant moves the fixed 85% point to 850,000 tokens is also
inferred, not tested.

## How the threshold works (code reading, then confirmed by test)

Daemon bundle `/Users/new-jose/.grok/runtime/2ed51747.../host-dist/bin/xai-grok-agent-host.cjs`,
searched with `bundle-thr.pl` (outputs `bundle-thr-{a..f}.log` in the scratch dir below):

- `var AUTO_COMPACT_THRESHOLD_PERCENT=85` and `function inference(...)` set
  `compactionCheck:{kind:"estimated-request",thresholdPercent:AUTO_COMPACT_THRESHOLD_PERCENT,...}`
  for every turn (offset 27314226).
- The hosted-model client (`createManagedLocalAgentClient`, offset 23109382-23111349) passes that
  check on unchanged (`compactionCheckForWindow`); it never reads a configured threshold.
- Only the private-inference client merges the model's value:
  `const thresholdPercent=model?.autoCompactThresholdPercent; ... {...compactionCheck,thresholdPercent}`
  (offset 23546576).
- `function reachesThreshold(estimate,thresholdPercent){return estimate.estimatedTokens*100>=estimate.contextWindow*thresholdPercent}`
  (offset 18029798): at 100 it fires when the estimate is at or above the full window; at 0 it
  always fires.
- The env var and `[session]` key are not in the JS bundle; the Rust launcher reads them (strings
  in the binary, recon R4) and, as the precedence tests show, feeds them into the same per-model
  value.

## Cases

Scratch directory (all evidence): `/Users/new-jose/repos/aitools/.scratch/session-5929-1-thr/`
(below: `<S>`). Every grok call ran through
`/Users/new-jose/repos/aitools/.scratch/session-baf2-5-cmp/gb-run.sh` with an isolated GROK_HOME
`<S>/gh-<case>` and HOME `<S>/home-gh-<case>`. The exact command line of every call is in
`<S>/out/<case>-<label>.cmd`; its stdout (streaming-json) in `.jsonl`, stderr in `.err.log`, exit
code in `.exit`; the case's daemon logs in `<S>/gh-<case>/agent-host/daemon-logs/`.

Signals used for "auto-compaction fired": the stream events
`{"type":"auto_compact_started","percentage":N}` and `{"type":"auto_compact_completed"}`, and the
daemon log line `[summarization-trigger] The next request's estimate reached the threshold
{... "estimatedTokens":E,"contextWindow":W,"thresholdPercent":T}`. No `compact_boundary` event
appeared in any run.

### Hosted model: claude-haiku-5-5 (real tokens)

Base command (per run, prompt varies): `gb-run.sh <S>/gh-<case> <S>/proj-<case> [VAR=value] --
-p "<prompt>" --output-format streaming-json --no-memory --always-approve -m claude-haiku-5-5`
(turn 2+ add `-r <session id>`).

| Case | Config | What was done | Result | Tokens |
|---|---|---|---|---|
| H1 w40 | `[model.claude-haiku-5-5] context_window = 40000` | read 2 files (request 2 at 58k) | daemon `"maxTokens":300000`; no compaction. **Per-model `context_window` is ignored for a hosted model** (A4 falsified) | 81,294 |
| H2 dbg | env `GROK_DEBUG_CONTEXT_WINDOW=40000` | same | `"maxTokens":300000`; no compaction; env has no effect | 81,353 |
| H3 s10 | `[session] auto_compact_threshold_percent = 10` | t1: read 2 files; t2 (`-r`): PONG at 58k (19%) | no compaction in either turn | 139,395 |
| H4 m10 | `[model.claude-haiku-5-5] auto_compact_threshold_percent = 10` | same two turns | no compaction | 139,375 |
| H5 e10 | env `GROK_AUTO_COMPACT_THRESHOLD_PERCENT=10` | same two turns | no compaction | 139,441 |
| H6 cal | none | `--prompt-file` 71,268 bytes | calibration: ~28.0k tokens (2.54 bytes/token) | 51,100 |
| H7 hf100 t1 | H8 config | `--prompt-file` 627 KB | prompt **offloaded**: message keeps lines 1-1324 (~100 KB) and points to `gh-hf100/sessions/<cwd>/<id>/prompts/offloaded_prompt_0.txt` ("Lines of that file not in this message: user query lines 1325–8748") | 62,593 |
| H8 hf100 b1-b3 | `[session]` 100 + `[model.claude-haiku-5-5]` 100 + env 100 | b1: read big-1..6 (217,712 used, 72.6%); b2: read big-7..8, second request sent at 282,749 (94.2%) with no compaction mid-turn; b3: PONG | **b3 compacted at turn start**: stream `auto_compact_started` `percentage 94`; daemon `"estimatedTokens":282784,"contextWindow":300000,"thresholdPercent":85`; self-summary of 15 of 17 messages; next request 25,018 tokens | 241,533 + 500,966 + 311,597 |
| H9 hf100 ov1 | as H8 | new session: read big-1..9 in one request | request of **314,477 input tokens accepted** (daemon `"maxTokens":300000`); no error, no compaction, reply `ACK9`, exit 0 | 338,877 |

Hosted total: 2,087,524 tokens in 14 runs (`perl <S>/sum-tokens.pl ...`), under the ~3M budget.
Whether the end-event total of H8 b3 includes the self-summary call is unknown (its
`cache_read_input_tokens` 305,892 is about the 282.8k summary input plus the 23.2k next request,
which suggests it does).

What hosted compaction left (H8 b3, `<S>/hf100-summary-blob.log`): one user message flagged
`"providerOptions":{"cursor":{"isSummary":true}}` with a `<summary>` in nine sections (Primary
Request and Intent; Key Technical Concepts; Files and Code Sections; Errors and fixes; Problem
Solving; All user messages, quoted verbatim; Pending Tasks; Current Work; Optional Next Step) and a
`<transcript_location>` pointing to the full JSONL transcript under
`gh-hf100/agent-host/projects/.../agent-transcripts/<id>/<id>.jsonl`, whose text says "Currently
tool calls and results are excluded."

### Custom-endpoint model: local mock (no model tokens)

Why a mock: no hosted model has a window under 200,000 (`<S>/model-limits.pl` over
`models_cache.json`: smallest `contextTokenLimit` 200000), and hosted models ignore
`context_window` (H1), so each hosted case costs a real ~255k+ fill. `<S>/mock-llm.py` is an
OpenAI-compatible chat-completions server on 127.0.0.1:18431 that answers every request with a
short text and reports `prompt_tokens = body bytes / 4 + offset`, the offset set per request, so
the daemon's turn-start estimate is controlled exactly. Model config
(`<S>/gen-cfg.pl`): `[model.mock] model = "mock-model"`, `base_url = "http://127.0.0.1:18431/v1"`,
`api_backend = "chat_completions"`, `context_window = 40000`. The daemon honored the window
(`"maxTokens":40000`). Each case is two turns (`<S>/two-turn.sh`): turn 1 "Say hello" with an
offset, turn 2 "Say bye" with `-r`, so turn 2's estimate is about (21,100 + offset) / 40,000:
offset 0 = 53%, 3000 = 60%, 13500 = 86.5%, 18300 = 98.5%, 18700 = 99.5%, 19250 = 100.9%,
19500 = 101.5%. Logs: `<S>/out/<case>.log` (summary lines: `perl <S>/table.pl <case>`), except
kdef, which ran before `two-turn.sh` existed: `<S>/out/kdef-t1.*` and `<S>/out/kdef-t2.*`; request
bodies and `requests.jsonl` in `<S>/mock-b/`. Token cost of every mock case: 0 model tokens.

| Case | Setting | Turn-2 estimate | Result |
|---|---|---|---|
| M0 kdef, rdef (re-run) | none | 86.5% | compacted: `percentage 87`, `thresholdPercent 85` |
| M1 ks100, rs100lo | `[session]` 100 | 86.5% | no compaction |
| M2 km100, rm100lo | `[model.mock]` 100 | 86.5% | no compaction |
| M3 ke100b, re100lo | env 100 | 86.5% | no compaction |
| M4 km100o, rm100hi, rs100hi, re100hi | each surface at 100 | 101.5% | **compacted**: `percentage 100`, `thresholdPercent 100` |
| M5 kmrej | `[model.mock]` 100; provider rejects every request over 30,000 | 86.5%, then a turn-2 request reported 36,136 | `InputTokenLimitError will trigger blocking summarization`; forced compaction (`triggerReason: input_token_limit_error`, stream `percentage null`) and retry, 20 times; then stream `{"type":"error","message":"Internal error: {\n  \"message\": \"Failed to run step, exceeded max retries\",\n  \"http_status\": 400\n}"}`, exit 1. (The mock inflated every retry, so this is the "compaction cannot shrink it" outcome.) |
| M6 rej1 | as M5, provider rejects once | same | one forced compaction (`percentage null`), retry accepted, exit 0 |
| mv0, sv0, ev0 | 0 on each surface | 53% | compacted on **every** turn, turn 1 included (turn 1: `"estimatedTokens":5086`, `percentage 13`) |
| mv50 | `[model.mock]` 50 | 53% | compacted, `thresholdPercent 50` |
| mv99a / mv99b | `[model.mock]` 99 | 98.5% / 99.5% | no / compacted (`thresholdPercent 99`): the comparison is exactly `>=` |
| mv101, mv101c | `[model.mock]` 101 | 86.5% / 100.9% | no / compacted with `thresholdPercent 100`: **clamped to 100** |
| sv101, sv101c, sv255 | `[session]` 101, 101, 255 | 86.5%, 100.9%, 101.5% | none / compacted, `thresholdPercent 100` / compacted, `thresholdPercent 100`: clamped to 100 |
| sv256, svneg, svstr | `[session]` 256, -1, "x" | - | **startup error, exit 1**: `Error: Failed to create agent config: invalid value: integer \`256\`, expected u8 in \`session.auto_compact_threshold_percent\`` (same text with `-1`; for "x": `invalid type: string "x", expected u8`) |
| mvneg, mvstr, mvflt | `[model.mock]` -1, "x", 99.5 | 86.5% | **silently ignored**: compacted at the default (`thresholdPercent 85`); no warning on stderr, in the stream or in the daemon log |
| ev101, evneg, evstr | env 101, -1, abc | 86.5% | silently ignored: compacted at 85 |
| ps100m50 | `[session]` 100 + `[model.mock]` 50 | 60% | compacted at 50: model beats session |
| ps50m100 | `[session]` 50 + `[model.mock]` 100 | 60% | none: model beats session |
| pe100m50 | env 100 + `[model.mock]` 50 | 60% | none: env beats model |
| pe50s100 / pe100s50 | env 50 + `[session]` 100 / env 100 + `[session]` 50 | 60% | compacted at 50 / none: env beats session |
| alt1 | `compaction_at_tokens = false` | 86.5% | compacted at 85; no `x-compaction-at` header |
| alt2 | `compactions_remaining = 0` | 86.5% | compacted at 85; header `x-compactions-remaining: 0` sent |
| alt3 | `compaction_at_percent = 100` | 86.5% | compacted at 85; no header seen |
| alt4 | `compaction_at_tokens = 30000` | 86.5% | compacted at 85; header `x-compaction-at: 30000` sent |

Precedence (custom-endpoint models): **env var > `[model.<id>]` > `[session]` > built-in 85.**

Accepted values:

| Surface | 0-100 | 101-255 | 256, negative, string, float |
|---|---|---|---|
| `[session] auto_compact_threshold_percent` | honored | treated as 100 | startup error, exit 1 |
| `[model.<id>] auto_compact_threshold_percent` | honored | 101 treated as 100 (102-255 not tested) | ignored, no warning |
| `GROK_AUTO_COMPACT_THRESHOLD_PERCENT` (undocumented) | honored | 101 ignored | ignored, no warning |

None of the alternative controls (case 7) disables client auto-compaction on the custom-endpoint
path; `compaction_at_tokens` and `compactions_remaining` only set request headers meant for a
server that compacts itself. Whether hosted models send those headers or whether Cursor's backend
acts on them: unknown (not tested on hosted).

## When the check runs

Observed: before the first request of a turn (M0, H8 b3). Observed on hosted: a mid-turn request at
94.2% went out without compaction (H8 b2), and a mid-turn request at 105% was accepted (H9). Not
tested: mid-turn behaviour on the custom-endpoint path (the mock never made tool calls).

## Verification of the central finding

Independent re-run, not the check skill: `<S>/batch-2.sh` re-ran the default and each surface at 100
below and above the full window on fresh homes and sessions (rdef, rs100lo/hi, rm100lo/hi,
re100lo/hi). All seven reproduced M0-M4. On hosted, H8's daemon line `"thresholdPercent":85` with
all three keys at 100 is the direct evidence; it was not re-run (about 1.05M tokens per run).

## Unknown or not run

- Hosted baseline with no keys at all: not run separately (about 1.05M tokens). H8 is
  behaviourally that baseline: the keys were ignored and the logged threshold was 85.
- Hosted models other than claude-haiku-5-5, and `context=1m` variants: not tested (compaction at
  850,000 for a 1M window is inferred).
- The hosted point where an oversized request is finally rejected: unknown (314,477 was accepted).
- `[model.<id>]` 102-255: not tested.
- Native route (non-daemon) behaviour: unknown; every run here used the daemon route.

## Files

Scripts in `<S>`: `setup-case.sh`, `make-filler.pl`, `make-big.pl`, `make-big2.sh`,
`make-big9.sh`, `make-prompt.pl`, `run-case.sh`, `check-run.sh`, `summ.pl`, `mock-llm.py`,
`mock-case.sh`, `two-turn.sh`, `gen-cfg.pl`, `batch-edge.sh`, `batch-2.sh`, `verdict.pl`,
`table.pl`, `sum-tokens.pl`, `bundle-thr.pl`, `model-entry.pl`, `model-limits.pl`,
`blob-tail.py`, `find-blob.py`. Configs: `cfg-*.toml`. Outputs: `out/`, `mock-b/`,
`bundle-thr-*.log`, `hf100-summary-blob.log`, `hf100-sqlite-peek.log`, `model-haiku.log`,
`models-cache-pretty.json`, `w40-inspect.json`, `w40-models.log`, `grok-help.log`.
Each `gh-<case>/auth.json` is a copy of `~/.grok/auth.json` (chmod 600); baf2-5's notes plan to
remove these copies at cleanup.
