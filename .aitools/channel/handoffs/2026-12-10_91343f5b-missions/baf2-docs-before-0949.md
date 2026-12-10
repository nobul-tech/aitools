# Grok Build user-guide quotes read before the 09:49 docs rewrite (v1.0)

**Intent**: **Purpose**: Preserve, verbatim, the Grok Build user-guide text
the session commander read before every file in
`~/.grok/docs/user-guide/` was rewritten at 2026-12-10 09:49 local (29 files
became 22; `23-dashboard.md` to `29-amazon-bedrock.md` removed; `10-hooks.md`
127,128 to 11,741 bytes), so missions can cite it. v1.1: at 09:52:23 a second
rewrite restored the 29-file set with the same sizes as before (verified by
`ls -la`); grok/agent CLI calls run with the real home by the missions are
the likely writers of both, and the two sets flip with whichever entry point
runs last. **Scope**: Only the
lines the session commander read with Grep/Read between 08:52 and 09:23
local in session 91343f5b-12d7-4e87-aad4-8b9cb7b2baf2. NOT the whole earlier
docs (not preserved). **Audience**: Missions baf2-4 to baf2-8 and the
commander.

Source of every quote: the session commander's tool results in its
transcript. Long table rows the Grep tool cut are marked `[... cut by the
tool]`. Runtime unchanged across the rewrite: `~/.grok/runtime/2ed51747...`
(dated 2026-12-09 17:26).

## 26-config-reference.md (file no longer exists)

```
289:| `features.compaction_detail` | `none / minimal / balanced / verbose` | `yes` | `user` | Verbatim detail level for `segments` compaction. Also GROK_COMPACTION_DETAIL. |
290:| `features.compaction_mode` | `summary / transcript / segments` | `yes` | `user` | Compaction strategy. Also GROK_COMPACTION_MODE. |
291:| `features.compaction_tool_choice` | `string` | `yes` | `user` | Tool-choice hint used during compaction. |
292:| `features.compaction_verbatim_input` | `boolean` | `pin` | `user` | Enable or disable `compaction_verbatim_input`. Default true. Also `GROK_COMPACTION_VERBATIM_INPUT`. |
349:| `features.two_pass_compaction` | `boolean` | `pin` | `user` | Enable or disable `two_pass_compaction`. Default true. Also `GROK_TWO_PASS_COMPACTION`. |
519:| `model.<id>.auto_compact_threshold_percent` | `integer` | `yes` | `user` | Per-model auto-compact threshold (0-100). |
521:| `model.<id>.compaction_at_tokens` | `boolean / integer` | `yes` | `user` | Sets the `x-compaction-at` request header to this token count. `true` sends `auto_compact_threshold_percent` of `context_window`. `false` sends none. Compaction itself starts at `auto_compact_threshold_percent`. |
522:| `model.<id>.compactions_remaining` | `boolean / integer` | `yes` | `user` | Sets the `x-compactions-remaining` request header. `true` sends `1` until the conversation's first summary and `0` after it. An integer from 0 to 255 sends that count. `false` sends none. Alias `send_compactions_remaining`. |
523:| `model.<id>.context_window` | `number` | `yes` | `user` | Context window tokens; drives auto-compact timing. |
535:| `model.<id>.model_family` | `string` | `yes` | `user` | Family id used for compaction and capability grouping. |
656:| `session.auto_compact_threshold_percent` | `integer` | `yes` | `user` | Auto-compact when context usage reaches this percent (0–100). |
686:| `subagents.enabled` | `boolean` | `pin` | `user` | Subagent / task tool master switch, default true even when other `subagents.*` keys are set. Also GROK_SUBAGENTS or `--no-subagents`. |
687:| `subagents.limit_behavior` | `queue / fail` | `yes` | `user` | What to do when the concurrent subagent cap is hit. |
688:| `subagents.max_concurrent` | `integer` | `yes` | `user` | Max concurrent subagents. |
689:| `subagents.max_depth` | `integer` | `yes` | `user` | Max nested subagent depth (default 5 on the daemon route and 1 on the shell route, clamped ≥1; 1 lets only the top-level session spawn). Also GROK_SUBAGENTS_MAX_DEPTH. |
690:| `subagents.models.<name>` | `string` | `yes` | `user` | Per-subagent model id override. |
691:| `subagents.toggle.<name>` | `boolean` | `yes` | `user` | Enable or disable an individual subagent type. Omitted agents default on. |
765:| `ui.compact_mode` | `boolean` | `yes` | `user` | Denser message padding. Also `/compact-mode`. |
```

Also read (row 277, cut by the tool): `features.active_agent_messages` ... "On the daemon route, when Grok's background service offers it, agents get `SendToAgent` across the session tree, so a subagent can also message the root session" [... cut by the tool].

## 13-memory.md "Pruning Settings" (lines 381-393 as read)

```
### Pruning Settings (`[compaction.pruning]`)

You configure pruning under `[compaction]`, not `[memory]`, because it is a compaction behavior.

| Key | Default | Description |
|-----|---------|-------------|
| `enabled` | `true` | Enable tool-result pruning |
| `keep_last_n_turns` | `3` | Number of recent turns whose tool results are never pruned |
| `soft_trim_threshold` | `4000` | Character threshold above which old tool results are soft-trimmed |
| `soft_trim_head` | `1500` | Characters kept from the start of a soft-trimmed result |
| `soft_trim_tail` | `1500` | Characters kept from the end of a soft-trimmed result |
| `hard_clear_age_turns` | `10` | Turn age after which tool results are replaced with a placeholder |
| `retained` | `"every_prompt"` | When the saved session replaces old tool results with a placeholder. `"every_prompt"` replaces those `hard_clear_age_turns` old on every prompt. `"after_request"` replaces only the ones a pruned request already sent as the placeholder, so requests below half the context window keep their cached prefix; with a provider that reports no token usage, nothing is replaced until compaction. |
```

## 04-slash-commands.md (lines 29-33 as read)

```
### `/compact`

Compress conversation history to reclaim context-window space.

Grok also auto-compacts once the context window hits 85% (tune it with `[session] auto_compact_threshold_percent`).
```

## 17-sessions.md (lines as read)

```
38:  compaction_checkpoints/ # saved state from compaction (manual or auto)
208:### Auto-Compact
210:Grok automatically compacts the conversation when the context window approaches its limit. You will see a notification when auto-compact triggers. The `context_window` setting on your model configuration controls when this threshold is reached.
```

## 10-hooks.md (lines 62-79 and 96-112 as read)

```
## Hook Locations

Hooks are discovered from several places (all are merged):

| Scope | Path | Trusted? | Notes |
|-------|------|----------|-------|
| Global | `~/.grok/hooks/*.json` | After folder trust | Personal hooks |
| Global | `~/.claude/settings.json` (and `settings.local.json`) | After folder trust | Claude Code compatibility (configurable) |
| Global | `~/.cursor/hooks.json` | After folder trust | Cursor compatibility (configurable) |
| Project | `<project>/.grok/hooks/*.json` | Requires trust | Per-repo automation |
| Project | `<project>/.claude/settings.json` (and `settings.local.json`) | Requires trust | Claude compatibility (configurable) |
| Project | `<project>/.cursor/hooks.json` | Requires trust | Cursor compatibility (configurable) |
| Config | `~/.grok/config.toml` | After folder trust | Your hooks alongside the rest of your config |
| Config | `managed_config.toml` (`$GROK_HOME` and `/etc/grok`) | Always | Organization-distributed hooks (server-synced and on-device) |
| Config | `requirements.toml` (signed cache, and `/etc/grok`) | Always | Organization-enforced hooks; see [Enforced hooks](#enforced-hooks) |
| Config | `~/.grok/requirements.toml` without a matching signature | After folder trust | Loads as your own hooks |
| Plugin | Bundled inside installed plugins | Per-plugin, after folder trust | Shared team hooks |
```

```
| Event | When it fires | Blocking? |
|-------|---------------|-----------|
| `SessionStart` | A session starts, or Grok reopens a saved one. Does not fire for a subagent's own session. Compaction fires only `PreCompact` and `PostCompact`, never `SessionStart`. | No |
| `UserPromptSubmit` | You submit a prompt. | Yes: can block the prompt |
| `PreToolUse` | A tool is about to run. | Yes: can deny |
| `SubagentStart` | A subagent starts. | No |
| `SubagentStop` | A subagent's turn ends (fires once, in the subagent, with stop decision control). | Yes: can block the stop |
| `PreCompact` | Conversation compaction is about to run. A `systemMessage` from its hooks is not shown. | No |
| `PostCompact` | Conversation compaction completes. A `systemMessage` from its hooks is not shown. | No |
| `SessionEnd` | The session ends. Carries `subagentType` for a child session, so a host can tell a child's teardown from its own. A `systemMessage` from its hooks is not shown. | No |
```

(Rows 101-107 of that table were not shown by the search and were not read.)
Also read, line 593-594: "Observe-only events, such as `SessionStart`, `Notification` and `PreCompact`, read only a top-level `systemMessage` from the reply." / "A `StopFailure`, `PreCompact`, `PostCompact` or `SessionEnd` hook's `systemMessage` is dropped, as in Claude Code."
