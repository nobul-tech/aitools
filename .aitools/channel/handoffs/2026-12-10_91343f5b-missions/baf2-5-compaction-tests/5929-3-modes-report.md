# 5929-3-modes report: what manual and auto compaction keep under each compaction mode setting

**Intent**: **Purpose**: evidence, by isolated test, for what manual and auto compaction keep in
Grok Build 2.0.15 on this Mac, and whether `features.compaction_mode`, `compaction_detail`,
`compaction_verbatim_input` and `two_pass_compaction` change it. **Scope**: those four keys
(config.toml `[features]` and their `GROK_*` variables), manual `/compact` and auto-compaction,
what the saved session and the next model turn keep. NOT the threshold (5929-1), pruning (5929-2),
relaunch (5929-4), hooks, the Cursor IDE. **Audience**: baf2-5-compaction-tests, then the session
commander.

v1.1 (2026-12-10): verifier b2ff-1-verify's three wording fixes applied (answer items 1 and 6), the
kept-prefix size corrected, "Verification" filled in. v1.0 (2026-12-10, mission 5929-3-modes, agent
ca32456e-bc75-4d23-be23-3fc61898b2ff, level 2, session 91343f5b-12d7-4e87-aad4-8b9cb7b2baf2). Brief:
`.scratch/session-91343f5b-12d7-4e87-aad4-8b9cb7b2baf2/baf2_5929-3-modes-brief.md`.
Evidence root (gitignored, this machine only): `/Users/new-jose/repos/aitools/.scratch/session-5929-3-mod/`
(called `<S>` below).

## Answer

1. **The four keys do nothing on this install.** Set in config.toml or as `GROK_*` variables, at any
   value, they did not change what a manual compaction did. In all 11 manual cases (and the
   verifier's 12th, untested config) the daemon sent the summarizer a prompt of identical length
   (`fullPromptLength` 14,937) built from an identical history, wrote one summary message, and wrote
   no segment files, `compaction_checkpoints/` or `updates.jsonl`. For auto-compaction the evidence
   is the mechanism, with one sample per config: the combined non-default config ran the same
   pipeline as the defaults (same summarizer, same message counts), but the outcomes differed (6/7
   against 5/7 canaries kept), which I attribute to summarizer variance, not proven.
   The JS daemon that runs every turn never reads these keys (0 occurrences of
   `compaction_detail`, `verbatim_input`, `two_pass_compaction`, `GROK_COMPACTION_MODE` in its bundle);
   only the Rust CLI binary knows them. For "max fidelity and control" (GB-3) these keys are not a
   control: setting them is harmless and ineffective.
2. **Manual `/compact` and auto-compaction are two different pipelines** (daemon log fields):
   - manual: `triggerReason "force_option"`, summarizer **gemini-3.7-flash-low** (not the session
     model), about 6–7 s, its tokens not reported in the run's usage;
   - auto: `triggerReason "approaching_token_limit"`, fired at 86% of the 300k window at the start of
     the next turn, summarizer **the session model** (`[anthropic-compaction] generating summary via
     explicit user prompt`), billed inside that turn (about 293k tokens: it re-reads the full context).
3. **What the next turn keeps** (live conversation root in `session.sqlite`):
   - manual: system prompt, `<user_info>` block, ONE summary message (user role, `isSummary: true`,
     10 numbered sections including "6. All user messages", plus a "Transcript location" block), and
     the **last real user message verbatim**. Every assistant reply, tool call and tool result is gone
     from the live context; they survive only as far as the summary text quotes them;
   - auto: system prompt, `<user_info>`, ONE summary message (`<summary>` with 9 sections, plus a
     `<transcript_location>` block), and **nothing verbatim**: the user prompt that triggered the
     compaction was folded into the summary as a paraphrase. In run af-default the model answered
     "I can't see the text of questions (a) through (g) in this context, only a summary that they
     exist."
4. **Fidelity scores** (seven canaries, the /handoff categories): manual kept 7/7 verbatim in all 11
   cases (conversation about 27k tokens). Auto kept 6/7 (af-default) and 5/7 (af-combo): the last
   assistant reply was lost both times, and in af-combo the commander-decision quote was replaced by
   the placeholder "D-77 (verbatim decision text)". The two auto runs used the identical pipeline, so
   I attribute that difference to summarizer variance (one sample each; not settled).
5. **Consequence for `/handoff` (GB-3):** the Claude Code technique "the last reply before `/compact`
   is kept word for word" does not hold here. Manual compaction keeps the last *user* message verbatim,
   not the last reply; auto-compaction keeps no message verbatim and lost the last reply in both runs.
   A handoff that must survive compaction on Grok Build has to be in a file (or a hook), not only in
   the last reply.
6. **Storage**: assumption A4 holds. The compaction result is stored in
   `$GROK_HOME/agent-host/sessions/<id>/session.sqlite` (the summary as a JSON message blob; the live
   root's field 1 lists the kept messages; root field 13 references the pre-compaction messages, which
   stay in the database). After a manual compaction (not after an auto one), `grok-compactions` in the
   same directory holds the compaction id. No
   `compaction_checkpoints/`, `updates.jsonl` or `summary.json` exists in any case.

## Method

- Every grok call ran through `/Users/new-jose/repos/aitools/.scratch/session-baf2-5-cmp/gb-run.sh`
  (`env -i`, isolated `HOME` and `GROK_HOME` under `<S>`, copy of `~/.grok/auth.json` chmod 600),
  model `claude-haiku-5-5`, `--no-memory`, `--output-format streaming-json` (json for calibration).
  No call had the real `~/.grok` as its `GROK_HOME` or `HOME` (the binary itself is
  `/Users/new-jose/.grok/bin/grok`; standing order relayed 09:56; no deviation).
- One base session `5929a3b0-0000-4000-8000-000000000001` planted the canaries once (`<S>/run-base.sh`,
  prompts `<S>/p-t1.txt` … `p-t4.txt`, tool file `<S>/canary-tool.txt` 6,802 bytes):
  - T1 (a) decision quote "Ship the walrus build on Tuesday, not before, and only after the heron check
    passes.", (b) number `48213-QX-907`, (c) path `/srv/canary/zeta/omega-7731.cfg`;
  - T2 (d) open question "should the heron cache be sharded by region or by tenant?", (e) exclusion
    "never modify the pelican-legacy directory, because it belongs to the audit team";
  - T3 a `read_file` of `canary-tool.txt` (tool result 13,979 chars) whose middle row holds
    (f) `ostrich-velvet-5521`;
  - T4 the model's own sentence, (g) "The lighthouse keeper taught a nervous otter to ring the fog bell
    by balancing sardines on its whiskers." (the last reply; not in any user message).
- Each case copied the base `GROK_HOME` (`cp -R`), installed its config.toml, recorded
  `grok inspect --json`, ran `-p "/compact" -r <id>` (manual) and then the probe
  (`<S>/p-probe.txt`, tools disallowed, asks for each canary verbatim). So every case compacted an
  identical history. Runner `<S>/run-case.sh`; decoder `<S>/dumpsess.py`; scorer `<S>/score.py`
  (VERBATIM = exact string present, PARAPHRASE = key tokens present, LOST); comparison `<S>/compare.py`.
- Auto-compaction: the window cannot be shrunk for this hosted model (see "Trigger attempts"), so I
  filled one copy (`gh-fill`) with seven ~94k-char filler prompts (`<S>/fill.sh`, `fill-1..7.txt`) to
  258,194 tokens (86%), copied it twice, and sent the probe in each copy.

## Results per case

Manual `/compact` (session about 26.7k tokens before; probe input about 22.7k after). All rows:
`auto_compact_started` (percentage null) then `auto_compact_completed`; summarizer
gemini-3.7-flash-low, `fullPromptLength` 14,937, 12 messages summarized, 0 not summarized, no
truncation; live root after: system, user_info, 1 summary, last user message (T4 prompt) verbatim;
canaries a–g VERBATIM in the summary and in the probe answer; no segment files; probe made no tool
call.

| Case | Config (config.toml `[features]` unless noted) | Summary chars | Summarizer output chars | Duration ms | Probe total tokens | Evidence |
|------|-----------------------------------------------|--------------:|------------------------:|------------:|-------------------:|----------|
| m-default | none | 4,319 | 3,279 | 6,680 | 25,008 | `<S>/out-m-default/` |
| m-mode-summary | `compaction_mode = "summary"` | 4,141 | 3,101 | 6,822 | 25,192 | `<S>/out-m-mode-summary/` |
| m-mode-transcript | `compaction_mode = "transcript"` | 4,078 | 3,038 | 6,688 | 24,771 | `<S>/out-m-mode-transcript/` |
| m-mode-segments | `compaction_mode = "segments"` | 4,475 | 3,435 | 6,435 | 24,555 | `<S>/out-m-mode-segments/` |
| m-detail-none | segments + `compaction_detail = "none"` | 4,111 | 3,071 | 6,061 | 24,749 | `<S>/out-m-detail-none/` |
| m-detail-minimal | segments + `"minimal"` | 4,220 | 3,180 | 6,144 | 25,220 | `<S>/out-m-detail-minimal/` |
| m-detail-balanced | segments + `"balanced"` | 3,997 | 2,957 | 6,457 | 24,644 | `<S>/out-m-detail-balanced/` |
| m-detail-verbose | segments + `"verbose"` | 3,974 | 2,934 | 6,566 | 25,612 | `<S>/out-m-detail-verbose/` |
| m-verbatim-false | `compaction_verbatim_input = false` | 4,000 | 2,960 | 6,690 | 24,661 | `<S>/out-m-verbatim-false/` |
| m-twopass-false | `two_pass_compaction = false` | 3,986 | 2,946 | 6,134 | 24,226 | `<S>/out-m-twopass-false/` |
| m-env-segments | env `GROK_COMPACTION_MODE=segments GROK_COMPACTION_DETAIL=none GROK_COMPACTION_VERBATIM_INPUT=false GROK_TWO_PASS_COMPACTION=false` | 4,515 | 3,475 | 6,976 | 25,391 | `<S>/out-m-env-segments/` |

Summary chars = the stored summary message (summarizer output plus the 1,040-char transcript block).
The spread in length (2,934–3,475) is sampling noise: the input prompt had the same length, from the
same history, in every row.
Summary structure was identical in every row (sections 1–10, then "### Transcript location").
Comparison log: `<S>/compare-manual.log`.

Auto-compaction (filled copy, 258,194 tokens before; `auto_compact_started` percentage 86, then
`auto_compact_completed`, at the start of the probe turn):

| Case | Config | Summarizer | Messages summarized / replacement | Persisted est. tokens after | Probe turn total tokens | a | b | c | d | e | f | g | Evidence |
|------|--------|------------|-----------------------------------|----------------------------:|------------------------:|---|---|---|---|---|---|---|----------|
| af-default | none | claude-haiku-5-5, anthropic-compaction | 25 of 27 / 3 | 14,666 | 293,311 | V | V | V | V | V | V | LOST | `<S>/out-af-default/` |
| af-combo | segments + verbose + verbatim_input false + two_pass false | same | 25 of 27 / 3 | 14,625 | 294,156 | LOST | V | V | V | V | V | LOST | `<S>/out-af-combo/` |

V = VERBATIM in the summary and in the probe answer. In both runs the live root after compaction was
system, user_info, summary, then the probe's answer; the probe prompt itself was not kept verbatim.
No segment files in either. Comparison log: `<S>/compare-auto.log`.

## Trigger attempts that did not work (cost included below)

- a-try1: `[session] auto_compact_threshold_percent = 50` plus `[model.claude-haiku-5-5]
  context_window = 30000`, `auto_compact_threshold_percent = 50`, `compaction_at_tokens = 20000`: no
  compaction at 32k tokens; the daemon kept `maxTokens: 300000`. The daemon parses these keys only
  in `parseTomlModelTable` (custom model rows); for this hosted model the window comes from the model
  list (`contextTokenLimit` 300000, parameter `context` 300k or 1m only). Overlaps 5929-1's scope;
  reported here only as my trigger attempt.
- a2-default: lowering `contextTokenLimit` to 30000 in the isolated copy's
  `agent-host/models_cache.json`: the daemon re-fetched the list; `maxTokens` stayed 300000.
- a-default: one 762,735-byte prompt: the daemon kept a head-and-tail excerpt (99,843 chars) and
  saved the full prompt to `$GROK_HOME/sessions/<encoded cwd>/<id>/prompts/offloaded_prompt_0.txt`
  ("[Full request offloaded to file]"). A `--prompt-json` with two 60k-char blocks was offloaded the
  same way (blk test), so the limit is per prompt, not per block.
- The internal override `EVAL_ENFORCED_MAX_TOKENS_BEFORE_SUMMARIZATION` is an eval-service setting
  (`overridableConfig("evalServiceEnforcedMaxTokensBeforeSummarization")`), not reachable from config
  or the environment.

## Assumptions from the brief

| ID | Assumption | End state | Evidence |
|----|-----------|-----------|----------|
| A1 | Each headless run starts its own daemon under the isolated GROK_HOME and stops it at exit | verified: one `daemon-*.log` per run under each `gh-*/agent-host/daemon-logs/`; `ps` after every batch and at the end showed no process with `session-5929-3-mod` | ps checks in this mission |
| A2 | A manual compaction can run headless | verified: `grok -p "/compact" -r <id>` (with `--output-format streaming-json`); `compact` is in the headless command list | `<S>/d0-compact.log`, every `out-m-*/compact.log` |
| A3 | On this route compaction is always "summary", two-pass disabled | verified in effect: no setting changed anything; every compaction produced one summary message. Refined: there are two summarizers (manual: gemini-3.7-flash-low; auto: the session model via anthropic-compaction). The daemon contains a segments writer (`compaction-segments.js`, `segment_NNN.md` with a hardcoded detail "verbose") used only by the `xai-compact` summarizer flavor; it never ran for claude-haiku-5-5 | compare logs; bundle offsets 15016785, 17957468, 18443466, 20597427 |
| A4 | The saved session is `session.sqlite`, not `compaction_checkpoints/` + `updates.jsonl` | verified: neither file nor directory exists in any case; summary and kept messages are in `session.sqlite`; originals retained there | `<S>/out-*/dump*.txt` |

## Other observations

- The "Transcript location" block in every summary points to
  `agent-host/projects/<cwd>/agent-transcripts/<id>/<id>.jsonl`, which headless runs never write (the
  directory stays empty). In my copied-home cases it even names `gh-base`, because the history was
  copied. A model told to "consult this transcript" after a headless compaction finds nothing.
- Manual compaction at this size saves little: about 26.7k tokens before, 22.7k for the next turn,
  because the system prompt, `<user_info>` and the tool definitions (about 21k of the 22.7k) are
  always kept.
- `--disallowed-tools glob` prints "has no equivalent on this route, so it removes nothing".
- Docs versus behaviour: `~/.grok/docs/user-guide/26-config-reference.md` (re-read after its 09:52:23
  restore) lists `features.compaction_detail` ("Verbatim detail level for `segments` compaction. Also
  GROK_COMPACTION_DETAIL."), `features.compaction_mode` ("Compaction strategy. Also
  GROK_COMPACTION_MODE."), `features.compaction_verbatim_input` (default true) and
  `features.two_pass_compaction` (default true) at lines 289–292 and 349, with none of the
  "Daemon route only" notes other keys carry; on this daemon route they had no effect. The same table
  lists `features.compaction_tool_choice` ("Tool-choice hint used during compaction.", line 291), not
  in my brief and not tested.
- The real `~/.grok/docs/user-guide` was rewritten at 09:49 and 09:52:23 (parent's notice). None of my
  runs was active then (d0 compact ended 09:52:05; base run started 09:53:44), and my runs extracted
  docs into their isolated homes (`gh-*/docs/user-guide/`, 29 files).

## Unknown

- Whether the four keys act on the native (non-daemon) route; whether that route can be selected on
  this unified build.
- Whether `segments` (with `segment_*.md` files) runs for an xAI model (the `xai-compact` flavor); not
  tested (model fixed to claude-haiku-5-5 by the brief).
- What the server-side thresholds are exactly; auto-compaction fired at 86% here (5929-1's scope).
- Whether the af-combo loss of the D-77 quote is variance (likely, same pipeline) or setting-related:
  one sample per config.
- Auto-compaction latency (not separately timed).

## Token cost

Reported `total_tokens`, all runs: **2,442,060** (`<S>/tokens-ledger.log`, `<S>/tokens.py`), of which
the fill was 1,131,047 and the two auto probes 587,467. Not included: the 12 manual summarizer calls
on gemini-3.7-flash-low (not reported in usage; each prompt 14,937–15,000 chars).

## Scripts and outputs (all under `<S>`)

`mkcase.sh`, `gen-canary.pl`, `run-base.sh`, `run-case.sh` (`SRC=` override for the filled copy),
`run-auto.sh`, `run-auto2.sh`, `patch-models.py`, `fill.sh`, `gen-fill-turns.pl`, `gen-filler.pl`,
`gen-blocks.py`, `blocktest.sh`, `calib.sh`, `batch-modes.sh`, `batch-detail.sh`, `mkcfgs.pl`,
`cfg-*.toml`, `dumpsess.py`, `score.py`, `compare.py`, `sumlines.pl`, `loggrep.pl`, `bcount.pl`,
`tokens.py`; per case `out-<case>/` (`inspect.json`, `compact.log`, `dump1.txt`, `probe.log`,
`dump2.txt`, `score.txt`, `summary.txt`, `probe-answer.txt`) and isolated homes `gh-<case>/`.

## Verification

Check skill, by an independent verifier subagent: mission b2ff-1-verify (agent
138d097e-c1d4-4395-9e7a-445bf123c05d, level 3; brief `<S>/baf2_b2ff-1-verify-brief.md`; verdict
`/Users/new-jose/repos/aitools/.scratch/session-b2ff-1-ver/b2ff-1-verify-verdict.md` v1.0).
**VERDICT: PASS.** It checked every case's config file byte for byte against its `cfg-*.toml`,
re-parsed the daemon logs of all 11 manual cases, repeated the bundle counts (also camelCase and env
spellings), read both auto cases' summaries and answers, re-summed the token ledger (2,442,060), and
ran one independent `/compact` with an untested config (`transcript`, `minimal`, verbatim_input true,
two_pass true) on a fresh copy of gh-base: same summarizer, `fullPromptLength` 14,937, same live-root
shape, a–g verbatim, no segment files. Its three issues (wording) are fixed in this v1.1. I
spot-checked its Issue 3 (`grok-compactions` present in `gh-m-default`, absent in both `gh-af-*`).
Not run: a second auto run per config.
