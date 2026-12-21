<div align="center">

<img src="docs/assets/banner.gif" alt="maki-autocompact — compact at the percentage you choose, with an animated demonstration of a run compacting mid-way and continuing" width="100%">

[![CI](https://github.com/pedroportasvieira/maki-autocompact/actions/workflows/ci.yml/badge.svg?event=pull_request)](https://github.com/pedroportasvieira/maki-autocompact/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/pedroportasvieira/maki-autocompact?sort=semver)](https://github.com/pedroportasvieira/maki-autocompact/releases)
[![License](https://img.shields.io/github/license/pedroportasvieira/maki-autocompact)](LICENSE)
[![Maki](https://img.shields.io/badge/Maki-plugin-689d6a)](https://maki.sh/)
[![Lua](https://img.shields.io/badge/Lua-Luau-617dc1)](https://maki.sh/docs/lua-api/)

**Compact the conversation at the percentage you choose, between tool batches, without stopping the run.**

*Inspired by [pi-auto-compact](https://github.com/Chasen-Liao/pi-auto-compact) by Chasen Liao, an auto-compaction extension for the Pi coding agent. See [Credits](#credits).*

[Features](#features) · [Installation](#installation) · [Quick start](#quick-start) · [Configuration](#configuration) · [How it works](#how-it-works) · [FAQ](#faq) · [Contributing](#contributing) · [Credits](#credits)

</div>

## What is maki-autocompact?

> [!NOTE]
> maki-autocompact brings the behavior of
> [pi-auto-compact](https://github.com/Chasen-Liao/pi-auto-compact)
> ([pi.dev package](https://pi.dev/packages/pi-auto-compact), MIT) to Maki.
> The idea and behavior come from that project; the code was written
> from scratch for Maki's plugin API.

[maki-autocompact](https://github.com/pedroportasvieira/maki-autocompact) is a
small plugin for [Maki](https://maki.sh/) that asks Maki to compact a
session when its context reaches a percentage of the active model's
context window, 78% by default. The compaction happens between a model
response's tool batch and the next model request, so a long tool-using run
keeps going on a smaller context instead of running into the window.

It does not write summaries itself. It uses Maki's own compaction, the same
one `/compact` runs, with Maki's summary prompt, compaction model and
transcript archive. Maki's built-in automatic compaction stays active as
the safety net.

The plugin knows nothing about your agents, prompts or workflows. It works
for any session and any model that reports a context window.

## Features

- **Percentage threshold** — 20–98% of the active model's window. The same
  setting works across models with different window sizes.
- **Mid-run compaction** — requested at a completed model response; Maki
  compacts after that tool batch, before the next model request. The run
  is never cancelled.
- **One request at a time** — at most one pending request per session, no
  loops: re-arming takes a finished compaction and a new crossing.
- **Status segment** — `[ ctx 46% · compact queued ]` while a compaction is
  pending or running, or usage is past the threshold. Cleared when the
  compaction is done or usage drops.
- **`/autocompact`** — show the settings, set a threshold, reset, or
  turn the plugin on and off. Changes apply on the next check, no restart.
- **Optional extras** — custom summary instructions and subagent
  compaction, both off by default.
- **Small footprint** — no network, no telemetry, no conversation reading,
  no model calls besides Maki's own compaction.

### A look at the interface

The animated banner shows a run compacting and continuing. The screenshots
below show each step in more detail.

| Screenshot | What it shows |
| --- | --- |
| <img src="docs/assets/status-threshold.webp" alt="Maki run reading files, with the status bar showing ctx 59% · compact queued next to Maki's 35.5k/60.0k usage" width="540"> | **1. Context past the threshold**<br>During a run, the status bar shows `ctx 59% · compact queued` once usage crosses the threshold (30% in this example). Maki then compacts after the current tool batch. |
| <img src="docs/assets/compaction-done.webp" alt="Maki transcript line Compacted in 7.9s · context 50.1k → 9.1k tokens, with the status bar notice maki-autocompact: compacted 50k → 9k tokens" width="540"> | **2. Compaction done**<br>Maki's transcript reports the compaction, the plugin's notice reports the drop (`compacted 50k → 9k tokens`) and the status segment is gone. The run then continues on the smaller context. |
| <img src="docs/assets/autocompact-command.webp" alt="/autocompact in Maki's command palette, and its settings notice: on · threshold 78% (20-98) · subagents off · instructions none · context 20% of 60k" width="540"> | **3. Check or change the threshold**<br>`/autocompact` appears in the command palette. Run without arguments, it shows the current settings and the focused session's usage. |

## Installation

### 1. Prerequisites

- [Maki 0.8.0+](https://maki.sh/) (provisional floor, see
  [validation](docs/validation.md)).
- A model whose context window Maki knows.

### 2. Add the package

Open Maki's global configuration file (usually
`~/.config/maki/init.lua`). Add this declaration, or add its entry to your
existing `maki.pack.add` list.

~~~lua
maki.pack.add({
    {
        src = "https://github.com/pedroportasvieira/maki-autocompact",
        version = "main",
    },
})
~~~

Restart Maki and review the package installation and permission prompts.
The plugin requests `agent` and `session_write` (to queue a compaction,
like `/compact`) and filesystem read/write (for its own settings file). It
does not request conversation reading, session settings, shell execution,
network access or environment variables. See
[permissions](docs/architecture.md#permissions).

### 3. Update or pin a release

To update a package tracking main, run:

~~~text
/packupdate maki-autocompact
~~~

For reproducible installations, replace main with an exact tag from
[GitHub Releases](https://github.com/pedroportasvieira/maki-autocompact/releases)
(e.g. `v0.1.0`). Maki's lockfile takes precedence over version: when changing a
pin, remove only this package's entry from `pack-lock.json`, then restart.
See [Maki's package documentation](https://maki.sh/docs/packages/) for
installation, locking and permission details.

## Quick start

Nothing to configure: after installation, every session compacts at 78% of
its window. Check the settings:

~~~text
/autocompact
~~~

~~~text
on · threshold 78% (20-98) · subagents off · instructions none · context 12% of 200k
~~~

| Command | Action |
| --- | --- |
| `/autocompact` | Show the settings and the focused session's usage |
| `/autocompact 60` | Compact at 60% (`60%` works too) |
| `/autocompact reset` | Back to the default 78% |
| `/autocompact off` | Stop requesting compactions |
| `/autocompact on` | Start again |

Values outside 20–98 are rejected: below 20 the compacted context itself
can sit near the threshold, and 99–100 leave no room for the compaction.

Low thresholds only suit large windows. After a compaction the context
still holds the system prompt, tools and summary, about 9k–17k tokens in
live tests. With a 1M window that is about 2%, so 20% works well. With a
64k window it is 14–26%: at 20% the plugin either compacts again after a
few thousand tokens or, if the compacted context stays at or above 15%,
waits with a warning and leaves compaction to Maki's built-in trigger.
For windows around 64k, use about 45–60%.
The command has no argument completion; Maki's command API does not offer
one.

## Configuration

Settings are stored in the plugin's own file,
`<Maki state dir>/maki-autocompact/settings.json` (usually
`~/.local/state/maki/maki-autocompact/settings.json`). The command writes it
for you; your Maki configuration is never modified.

| Key | Default | Meaning |
| --- | --- | --- |
| `threshold` | `78` | Integer percentage of the context window, 20–98 |
| `enabled` | `true` | Master switch, same as `on` / `off` |
| `subagents` | `false` | Also compact subagents that cross the threshold |
| `instructions` | `""` | Guidance for each summary, like `/compact <text>` (max 4096 bytes) |

<details>
<summary>Advanced: edit the settings file</summary>

`subagents` and `instructions` have no command; edit the file:

~~~json
{
  "threshold": 70,
  "subagents": true,
  "instructions": "Keep failing test names and file paths."
}
~~~

The file is read on every check, so edits apply on the next model response.
An invalid file is ignored with a warning and the last valid settings stay in
effect; the command refuses to overwrite it until you fix or delete it. The
command merges its change into the existing keys and replaces the file
atomically. Separate Maki processes writing at the same moment are not
locked against each other.

When `instructions` is empty, Maki's own summary prompt is used unchanged
(plus `agent.compaction_instructions`, if you configured it).

</details>

## How it works

1. After each model response, Maki fires `TurnComplete` with the context
   size and window. At or above the threshold, the plugin calls
   `maki.session.request_compact` for that session.
2. The response's tool calls run. Before the next model request, Maki
   compacts: older turns become a summary, recent context is kept.
3. The run continues on the smaller context. `CompactionDone` reports the
   sizes; the plugin shows `compacted 45k → 9k tokens` and clears its status.
4. The plugin re-arms once usage is more than 5 points below the threshold,
   so a compaction that cannot shrink the context enough never repeats.

A request is also made when a session starts working (a preflight attempt)
and as each tool starts, from `maki.session.read`. When usage or the window is unknown the
check is skipped. Failures produce one warning and never stop the run.
Subagents are ignored unless `subagents` is on. The full event mapping,
state machine and permission rationale are in
[architecture](docs/architecture.md).

## FAQ

**How is this different from Maki's built-in auto-compaction?** Maki
compacts automatically when the context reaches the window minus
`agent.compaction_buffer` (20% by default, so about 80%). That setting is
global and lives in your configuration. This plugin adds a per-user
percentage you can change at runtime with a command, a status segment, a
size report, optional summary instructions and optional subagent handling.
Both use the same compaction. If your threshold is above Maki's trigger,
Maki compacts first and the plugin rarely acts. Live, one compaction
answered both a queued plugin request and Maki's own check.

**Why not `/context` or `maki.model.set({ context_window_override })`?**
A window cap makes Maki's built-in compaction trigger earlier too, and needs
no plugin. But it changes the window itself: the cap is a token count, not a
percentage, so it does not follow a model switch; it lowers the room left for
a single large request; and setting it from a plugin needs
`session_settings`. This plugin leaves the window alone and only decides when
to ask for a compaction. The two combine: the plugin's percentage applies to
the window the session uses, cap included.

**Does it compact before my prompt is sent?** Not reliably. The plugin
requests compaction when the session starts working, but on Maki 0.8.0 that request
landed after the first response's tool batch, not before the first model
request. A later run, with the check moved to the session's change to working,
compacted before the first response once. Holding a prompt back would need the `agent.user_message` hook and
the `session_read` permission, which this plugin does not take. The
compaction still happens at the earliest boundary.

**Will it interrupt or cancel my run?** No. A request only queues a
compaction; Maki performs it between model requests. A failed request shows
a warning and the run continues.

**Why does Maki say an event "arrives without" a field that "needs
session_read"?** The plugin deliberately does not read conversation content.
Maki warns once per event type and process when a plugin without
`session_read` listens to an event that can carry content, even when the
plugin only uses its metadata; in the TUI the warning flashes briefly in the
status bar. The plugin listens to `ToolStart` and `SessionStatusChanged`
instead of `ToolDone` and `TurnStart` to avoid two of these warnings. It
still needs the sizes from `TurnComplete` and `CompactionDone`, so expect
one warning for each, at the first response and the first compaction. The
warning is harmless; do not grant the permission.

**Does `off` cancel a compaction that is already queued?** No. Maki has no
API to withdraw a request; `off` only stops new ones.

**How do I uninstall?** Remove the package declaration from the global
`init.lua`, reload Maki, and run `/packdel maki-autocompact`. Delete
`<Maki state dir>/maki-autocompact/` if you no longer want the settings.

## Project status

The plugin is pre-1.0. A fake-host test suite covers threshold gating,
bounds, the single pending request, re-arming, subagent and summary-event
filtering, failures, session reset guarding, settings persistence and the
command. One live run on Maki 0.8.0 (Linux, TUI) observed mid-run
compactions with the run continuing, the size report and the status
clearing. Subagent compaction, session switching across tabs and Maki's own
`AutoCompacting` path have not been observed live. See the
[validation status](docs/validation.md) and the
[live smoke procedure](docs/smoke-test.md).

Coverage is measured for Lua plugin source in pull-request CI using
[LuaCov](https://lunarmodules.github.io/luacov/). Open the CI badge to find
the latest PR run, its summary and downloadable report. It is not a percentage
badge for the main branch and does not measure native Maki execution.

## Contributing

Issues, bug reports, documentation improvements and focused pull requests are
welcome. For a bug report, include the Maki version, plugin version/commit,
OS, model, reproduction steps and relevant redacted logs or screenshots.

1. Fork and clone the repository.
2. Branch from main using the required `type/description` convention (for example,
   `feature/threshold-presets`, `bugfix/status-clearing`, or `docs/install-guide`).
3. Make a focused change, add tests and update documentation as needed.
4. Run the tests and increment `VERSION` according to the release policy.
5. Open a pull request targeting main.

Run from the repository root with Lua 5.4 and Python 3:

~~~sh
lua5.4 tests/run.lua
python3 -m unittest discover -s tests -p 'test_version.py'
find lua plugin tests -name '*.lua' -exec sh -c 'for f do luac5.4 -p "$f" || exit 1; done' sh {} +
~~~

Read [CONTRIBUTING.md](CONTRIBUTING.md) for branch naming, review and release rules,
and [validation.md](docs/validation.md) for coverage and live test instructions.

[Report a bug](https://github.com/pedroportasvieira/maki-autocompact/issues/new) ·
[Browse issues](https://github.com/pedroportasvieira/maki-autocompact/issues) ·
[Open a pull request](https://github.com/pedroportasvieira/maki-autocompact/pulls)

## Documentation

| Guide | Description |
| --- | --- |
| [Architecture](docs/architecture.md) | Behavior mapping, modules, state machine, permissions |
| [Validation](docs/validation.md) | Automated checks, coverage and live evidence |
| [Live smoke test](docs/smoke-test.md) | Reproduce mid-run compaction in a real Maki session |
| [Contributing](CONTRIBUTING.md) | Contributor and branch rules |
| [Releases](docs/releases.md) | Versioning, updates and publishing |
| [Visual assets](docs/assets/README.md) | Capture provenance and screenshot guidelines |

## Credits

The behavior is a re-implementation of
[pi-auto-compact](https://github.com/Chasen-Liao/pi-auto-compact)
by Chasen Liao ([pi.dev package](https://pi.dev/packages/pi-auto-compact)),
an MIT-licensed extension for the Pi coding agent. No code or text was
copied; the design was re-derived for Maki's plugin API. See the
[behavior mapping](docs/architecture.md#behavior-mapping) for what differs.

## License

[maki-autocompact](https://github.com/pedroportasvieira/maki-autocompact) is open source
under the [MIT License](LICENSE).

This is an independent community plugin for Maki.

[Back to top](#what-is-maki-autocompact)
