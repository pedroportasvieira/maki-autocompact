# Architecture

maki-autocompact asks Maki to compact a session when its context usage
reaches a configurable percentage of the active model's context window. It
does not summarize anything itself. It does not replace Maki's agent loop,
compaction prompt, summarizer, compaction model or built-in auto-compaction.
Its only effect on a conversation is a call to
`maki.session.request_compact`, the same request `/compact` makes.

The plugin is a functional re-implementation of the Pi extension
[pi-auto-compact](https://github.com/Chasen-Liao/pi-auto-compact) (MIT) on
Maki's native Lua plugin API. Behavior was re-derived from its README and
source; no code or text was ported.

## Boundaries

| Module | Responsibility | Host calls |
| --- | --- | --- |
| `config` | Defaults, bounds (20–98, default 78), settings validation, argument parsing | none (pure) |
| `policy` | Per-scope state machine: when to request, single pending request, re-arming, error classification | none (pure) |
| `status` | Status text and style, de-duplicated status segment writes | `maki.ui.status_segment`, `maki.ui.theme_style` |
| `settings` | Locate, read, validate and atomically merge the settings file | `maki.env.state_dir`, `maki.fs.*`, `maki.json.*` |
| `state` | Per-session records, generation guard for stale callbacks | none (pure) |
| `controller` | Event handlers: read usage, apply policy, request compaction, notify | `maki.session.read`, `maki.session.request_compact`, `maki.notify`, `maki.log` |
| `commands` | `/autocompact` parsing and actions | through `settings`, `status`, `maki.session.*` |
| `maki_autocompact` | Register autocmds and the command once | `maki.api.create_autocmd`, `maki.api.register_command` |

`plugin/maki-autocompact.lua` is a thin entry point that calls
`require("maki_autocompact").setup()`. Every module receives the host table
(`maki`) as an argument, so the fake-host test suite can replace it. The
policy and configuration modules never touch the host and are unit-tested
directly.

## Behavior mapping

How each pi-auto-compact behavior maps onto Maki. "Not applicable" means
Maki already covers it or the concept does not exist; "not possible" means
the documented Maki API offers no way to do it within this plugin's
permissions.

| Pi behavior | Maki mechanism | Status |
| --- | --- | --- |
| Threshold as a percentage of the active model's window, default 78 | `context_size` / `context_window` from `TurnComplete`, `TurnEnd` and `maki.session.read` | Implemented. Range 20–98 (Pi: 30 to below 99); low values only suit large windows, see the README |
| Re-read the threshold before each check | Settings file re-read on every check, no cache | Implemented |
| Mid-run compaction at `turn_end` through a `CompactionEntryDraft` and Pi's `compact()` | `maki.session.request_compact` at a `TurnComplete` or `ToolStart` boundary. Maki compacts before the next model request, with its own summarizer, and the run continues | Implemented with a different mechanism. Maki, not the plugin, picks what to keep and summarize |
| Status check before every tool call (`tool_call`) | `ToolStart` plus `maki.session.read`; it can also request | Implemented as each tool starts. Live, `context_size` did not include a tool's result until the next response, so this check mostly repeats the `TurnComplete` one. `ToolStart` is used instead of `ToolDone` because it carries no tool input, so Maki does not warn about withheld content |
| Preflight on `input`: estimate current context plus the new prompt, compact before sending | `SessionStatusChanged` to `"working"` plus `maki.session.read`, then `request_compact`. The documented contract is that a running agent compacts before its next model request | Partial. No estimate of the new prompt (its text needs `session_read`). In the live run on Maki 0.8.0 the request was queued 40 ms after the run started but landed after the first response's tool batch, not before the first model request. With `SessionStatusChanged`, one live run logged the request before the run started and the compaction finished before the first model response. Documented as a limitation; compaction happens at the earliest boundary. See [validation](validation.md) |
| Fail-closed preflight (prompt not sent when compaction fails) | Would need the `agent.user_message` slot | Not possible without `session_read`, and against the "never block" rule. Not implemented |
| Soft errors "Nothing to compact" / "Already compacted" | Error text of `request_compact` | Implemented by classification: already-queued counts as pending, nothing-to-compact waits quietly |
| Mid-run failure: warn and continue | `maki.notify` warning; nothing is cancelled | Implemented |
| Footer status (`setStatus`), cleared on `session_compact` | `maki.ui.status_segment` per session, cleared on `CompactionDone` or when usage drops | Implemented |
| `sessionGeneration` guard for stale callbacks | Per-session record identity, dropped on `SessionReset` / `SessionEnd` | Implemented |
| Shared in-flight preflight | At most one pending request per session (and per subagent) | Implemented |
| `/compact-threshold [n] \| reset`, show settings | `maki.api.register_command` as `/autocompact` | Implemented, plus `on` / `off` |
| Argument completion | `register_command` has no completion hook; the `completion.sources` slot needs `session_read` | Not possible. Documented |
| `align on\|off`: write Pi's own `settings.json` reserve | Equivalent would be editing `agent.compaction_buffer` or calling `maki.model.set({ context_window_override })` | Not implemented by design: the plugin never writes Maki configuration and does not request `session_settings`. See the README FAQ |
| Cut-point selection, `keepRecentTokens`, file-operation tracking | Maki's compaction and the `agent.compact.*` slots | Not applicable: Maki owns the summary |
| Image prompt projection | Prompt content needs `session_read` | Not applicable |
| Subagents | `TurnComplete` with `data.id`, `request_compact({ task })` | Added, opt-in (`subagents`, default off) |
| Ignore the compaction summary's own response | `TurnComplete` also fires for the summary request, unmarked | Implemented by state: events are ignored while a compaction is pending or running |

## Events and decisions

| Event | Use |
| --- | --- |
| `TurnComplete` (main) | Check `context_size` / `context_window`; request when at or above the threshold. Fires before the response's tool calls, so the compaction lands after that tool batch, before the next model request |
| `TurnComplete` with `data.id` | Ignored unless `subagents` is on; then the same check for that task, with `task = data.id` |
| `ToolStart` | Check via `maki.session.read`; tool events fire for the main session only |
| `SessionStatusChanged` with `status = "working"` | Preflight: check via `maki.session.read` when the session starts working; other statuses are ignored. A turn that starts while the session is still working fires no change and relies on the other checks |
| `TurnEnd` | Status only ("compacts before next prompt"); never requests |
| `AutoCompacting` | Maki's built-in compaction started; stop requesting until it finishes |
| `CompactionDone` | Clear pending state and status; report the size drop for the plugin's own request |
| `TaskStatusChanged` | Forget a subagent's state when it is done, failed or cancelled |
| `SessionReset`, `SessionEnd` | Forget the session and remove its status segment |

### Per-scope state machine

A scope is the main context of a session, or one subagent of it.

| Phase | Meaning | Leaves on |
| --- | --- | --- |
| `idle` | Armed; a crossing requests compaction | Usage at or above the threshold → request |
| `pending` | The plugin's request is queued | `CompactionDone`; or 3 model responses without one (treated as unanswered → `cooldown`) |
| `compacting` | Maki's built-in compaction is running | `CompactionDone` |
| `cooldown` | Not allowed to request | Usage observed more than 5 points below the threshold, or `CompactionDone` that ends there |

After `CompactionDone`, a scope returns to `idle` only when the reported
`context_size_after` is more than `REARM_MARGIN` (5) percentage points below
the threshold. Otherwise it waits in `cooldown` until usage is observed
there, so a compaction that cannot shrink the context enough never loops.
A failed request, a "nothing to compact" answer, or an unanswered request
also lead to `cooldown`. Re-arming therefore always takes a new crossing.

The margin comes from the live smoke test: with a 30,000-token window and a
30% threshold, each compaction left about 29.6% (system prompt, tools and
summary), and the next response crossed 30% again, so the plugin compacted
four times in one turn. With the margin, a compaction that lands between
25% and 30% stops further requests until usage falls below 25%; Maki's
built-in compaction still applies.

`TurnComplete` also fires for the compaction summary request, with nothing
marking it. While the scope is `pending` or `compacting` those events
cannot request. A summary fired by a user's `/compact` arrives while the
scope may be `idle`; a request queued then is answered by that compaction
("any compaction that lands also answers a queued request", per Maki's
hook documentation).

Unknown `context_size` or `context_window` (absent, zero or negative) skips
the check. Maki's built-in compaction remains the safety net.

## Settings

Settings live in `<state_dir>/maki-autocompact/settings.json`, where
`state_dir` is `maki.env.state_dir()` (usually `~/.local/state/maki`).

| Key | Type | Default | Meaning |
| --- | --- | --- | --- |
| `threshold` | integer 20–98 | 78 | Percentage of the context window |
| `enabled` | boolean | `true` | Master switch (`on` / `off`) |
| `subagents` | boolean | `false` | Also watch subagent contexts |
| `instructions` | string, ≤ 4096 bytes | `""` | Passed to `request_compact` when not empty |

The file is read on every check. A missing file means defaults. An invalid
file is ignored with one warning, the last valid settings stay in effect,
and the command refuses to overwrite it. Writes reload the file, merge the
changed key over the existing keys (unknown keys survive), validate the
result and replace the file with `maki.fs.atomic_write`. The plugin never
writes Maki's own configuration (`init.lua`, `providers.toml` and so on).
Concurrent writers from separate Maki processes are not locked.

## Permissions

`plugin.toml` lists every permission explicitly.

| Permission | Granted | Why |
| --- | --- | --- |
| `agent` | yes | `maki.session.request_compact` requires it |
| `session_write` | yes | `maki.session.request_compact` requires it |
| `fs_read` | yes | `maki.env.state_dir()` and reading the settings file |
| `fs_write` | yes | Creating the settings directory and the atomic settings write |
| `session_read` | no | No conversation content is read. `TurnComplete` and `CompactionDone` arrive without `data.message` and `data.summary`. Maki warns once per event type and process about the omitted field, even when only metadata is used; in the TUI the warning also appears briefly in the status bar. `ToolStart` and `SessionStatusChanged` replace `ToolDone` and `TurnStart`, which carry no needed metadata, to avoid two of these warnings. The warning suggests granting `session_read`; do not, the plugin does not need it |
| `session_settings` | no | The plugin never changes model, window cap, mode or title |
| `input` | no | The chat input is never touched |
| `net` | no | No network access, no telemetry |
| `run` | no | No processes |
| `env` | no | No environment variables or credentials |

`maki.session.read`, `maki.session.current`, `maki.notify`,
`maki.ui.status_segment` and the autocmd and command registration need no
permission. File writes are restricted by implementation to the plugin's
settings directory; this is not a sandbox claim. The only model calls that
happen are Maki's own compaction summaries.

## Failure behavior

- `request_compact` errors are classified by text: "already" / "queued" /
  "pending" means a request is already queued (the scope becomes
  `pending`), "nothing to compact" means waiting quietly, anything else is a
  failure. A failure shows one warning, sets an error status and lets the
  run continue. Nothing is cancelled.
- Every host call that can fail is checked or wrapped with `pcall`; a
  missing UI (headless runs) only disables the status segment.
- Callbacks capture the session record before any call that may park and
  stop if `SessionReset` or `SessionEnd` replaced it meanwhile.
- A request that is already queued cannot be withdrawn. `off` stops new
  requests only.

## Non-goals

Writing summaries, choosing what to keep, blocking or rewriting prompts,
changing the model or its window, reading transcript content, telemetry,
and agent- or workflow-specific behavior.
