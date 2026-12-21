# Validation

This implementation targets the documented Maki Lua and package APIs. The
declared minimum version (0.8.0) is a provisional compatibility floor: it is
the version whose generated Lua API reference was used and the only version
run live. Older versions may lack `maki.session.request_compact` or the
events used; they were not tested.

Evidence is kept in two separate kinds: fake-host tests, which exercise the
plugin's own logic, and live Maki runs, which exercise the real host.

## Automated checks

CI runs on pull requests to main, not on release pushes. See the
[release policy](releases.md). From the repository root with Lua 5.4 and Python 3:

```sh
lua5.4 tests/run.lua
python3 -m unittest discover -s tests -p 'test_version.py'
find lua plugin tests -name '*.lua' -exec sh -c 'for f do luac5.4 -p "$f" || exit 1; done' sh {} +
```

`tests/run.lua` runs the plugin against a fake Maki host (in-memory files,
a minimal JSON codec, recorded `request_compact`, status and notice calls).
It covers configuration bounds and validation, argument parsing, threshold
gating, unknown usage, the single pending request, re-arming after
`CompactionDone` and a new crossing, the re-arm margin, error
classification ("already queued", "nothing to compact", failures),
unanswered requests, subagent filtering and `task` requests, built-in
compaction (`AutoCompacting`), session reset and end including callbacks
made stale while a call parks, settings persistence (merge, atomic write,
refusal to overwrite an invalid file), the command, status de-duplication
and handler error containment.

It does not exercise Maki's JSON codec, file system, permission checks,
event timing, compaction or TUI. Those need the live checks below.

### Line coverage

Pull-request CI runs the same Lua suite under [LuaCov](https://lunarmodules.github.io/luacov/)
and publishes the measured summary and `lua-coverage-<run_attempt>` report artifact. Coverage
includes `lua/` and `plugin/`, including untested source files; it excludes
tests and development tooling. This is line coverage under the fake host,
not branch coverage or native Maki coverage. There is no minimum threshold yet.
The one-line entry point `plugin/maki-autocompact.lua` uses the global
`maki` and is only executed by a real host.

To reproduce locally with Lua 5.4, LuaRocks and its development headers:

```sh
luarocks --lua-version=5.4 --local install luafilesystem 1.8.0-1
luarocks --lua-version=5.4 --local install luacov 0.17.0-1
eval "$(luarocks --lua-version=5.4 --local path)"
export PATH="$(luarocks --lua-version=5.4 --local path --lr-bin):$PATH"
rm -f luacov.stats.out luacov.report.out
lua5.4 -lluacov tests/run.lua
luacov
```

Open `luacov.report.out` for line counts and the summary. CI attaches the
report to each successful PR run; the README links to those runs rather than
claiming a continuously updated main-branch percentage. No external coverage
account, token, or extra runtime dependency is required.

## Live evidence

Follow the [live smoke procedure](smoke-test.md).

### Run 1 — 2026-12-21

| Metadata | Value |
| --- | --- |
| Maki | 0.8.0 (Homebrew build), interactive TUI in tmux |
| Plugin | branch `feature/initial-plugin`, uncommitted working tree before the first commit, loaded from a project `.maki/` with `--trust` |
| OS | Fedora Linux |
| Model | `claude/claude-haiku-4-5-20251001`; also the compaction model (no compaction tier set) |
| Windows | capped per session with `/context` (80,000, 30,000, 60,000, 40,000 tokens) |

| Check | Result | Evidence |
| --- | --- | --- |
| Load, command registered, show settings | PASS | Notice `on · threshold 78% (30-98) · subagents off · instructions none · context 0% of 200k` |
| Argument errors (`99`, two arguments) | PASS | Usage warnings, file unchanged |
| Set threshold, persistence | PASS | `{"threshold":30}` written to `~/.local/state/maki/maki-autocompact/settings.json` |
| Mid-run compaction | PASS | Window 60,000, threshold 30%: 4 plugin requests in a 13-response run (at 46%, 50%, 52%, 52%). Each request was logged right after a tool-using response, and Maki's `compaction produced` followed before the next model response |
| Run continues | PASS | Same run kept calling tools after each compaction and ended with `agent run completed` (`end_turn`); nothing was cancelled |
| Size report | PASS | Notices such as `compacted 45k → 9k tokens`, `compacted 32k → 9k tokens`; Maki's transcript showed `Compacted in 9.5s · context 31.7k → 9.4k tokens` |
| Status | PASS | `[ ctx 46% · compact queued ]` while pending, removed after `CompactionDone`; `[ ctx 60% ≥ 40% ]` when idle above the threshold; removed by `off`, restored by `on`, absent after `/new` |
| Preflight at `TurnStart` | Limitation confirmed | Request queued 40 ms after `agent run started`, but the compaction ran after the first response's tool batch, not before the first model request |
| No loop | PASS after a fix | Before the re-arm margin existed, a 30,000 window at 30% compacted 4 times in one turn because each compaction left ~29.6%; the third `CompactionDone` reported 30% and stopped it. The 5-point margin was added after this observation and is covered by fake-host tests; the 60,000-window run above used the margin |
| Manual `/compact` above the threshold | PASS | One compaction, no plugin request |
| Threshold above Maki's built-in trigger | Observed | Threshold 98%, window 30,000: one response jumped from 31% to 98%; the plugin's request and Maki's check were answered by a single compaction. No `AutoCompacting` status was observed |
| `session_read` warnings | Observed | Maki warned once each for `TurnStart`, `TurnComplete`, `ToolDone` and `CompactionDone`; the `ToolDone` warning flashed in the status bar. Reduced to two in Run 3 |
| Subagents, tab switching, `AutoCompacting`, headless `maki -p` | NOT RUN | — |

Run 1 used the command's earlier name, `/compact-threshold`. After it was
renamed to `/autocompact` (same arguments), the same Maki 0.8.0 setup was
started again to check the rename only: `/autocompact` appeared in the command
palette, showed the settings notice, and rejected `99` with the usage
message. The compaction checks were not repeated, because the
rename changed no other code.

Side observation, not a plugin result: in the first 80,000-window run the
model (Haiku 4.5) asked for clarification after a compaction although
Maki's summary listed the remaining files. Summary quality and the agent's
behavior after a compaction belong to Maki and the model.

`context_size` from `maki.session.read` did not include a tool result until
the next model response, so the `ToolDone` check rarely adds information
beyond `TurnComplete`.

### Run 3 — 2026-12-21

| Metadata | Value |
| --- | --- |
| Maki | 0.8.0, interactive TUI in tmux |
| Plugin | branch `bugfix/fewer-session-read-warnings`, uncommitted working tree based on `74ce4a2`, loaded from a project `.maki/` with `--trust`. A temporary config directory loaded only the provider package, so the installed `main` copy of the plugin was not loaded |
| OS | Fedora Linux |
| Model | `claude/claude-haiku-4-5-20251001` |
| Window | capped with `/context 30000`; threshold 25%, then 30% |

This run checks the event change only: `ToolStart` and `SessionStatusChanged`
replace `ToolDone` and `TurnStart`.

| Check | Result | Evidence |
| --- | --- | --- |
| `session_read` warnings | PASS | Over three prompts with tool calls and two compactions, Maki warned exactly twice: once for `TurnComplete` (missing `message`) and once for `CompactionDone` (missing `summary`). No warning for `ToolStart` or `SessionStatusChanged` |
| Mid-run compaction | PASS | Request at 31% logged in the same millisecond as the `TurnComplete` warning; `compaction produced` 4.4 s later; the run continued and completed |
| Preflight when the session starts working | PASS | After `/autocompact 50` re-armed the session and `/autocompact 30` lowered the threshold below the idle 33%, the next prompt logged the request 1 ms before `agent run started`. `compaction produced` came before the run's first API response, and the bash call and the answer followed. One observation, so the README still describes the preflight as not reliable |
| Re-arm margin | PASS | A prompt at 33% with threshold 25%, after a compaction that left 29%, made no request |

The model again asked for clarification after a compaction, as in Run 1.
That behavior belongs to Maki's summary and the model.

## Not yet validated

- Subagent compaction (`subagents = true`, `task` requests, subagent
  `CompactionDone`).
- Several tabs and session switching while a request is pending.
- Maki's own `AutoCompacting` event with the status segment.
- Headless (`maki -p`), SDK and ACP drivers. Under ACP plugins get no turn
  events, so the plugin has no effect there.
- Maki versions other than 0.8.0, other operating systems and themes.
- Separate Maki processes writing the settings file concurrently.

If behavior differs from the docs, fix it or document the limitation rather
than masking it.
