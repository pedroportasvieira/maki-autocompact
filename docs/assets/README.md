# Visual assets

All images in this directory are real captures of Maki running the plugin
in an interactive TUI. They were recorded in a private Xvfb display with
[maki-demo-recorder](#how-they-were-made), not on the desktop.

| File | Capture |
| --- | --- |
| `banner.gif` | Animated banner: project name and tagline, plus a terminal recording. `/autocompact 30` sets the threshold, a tool-using prompt runs, the status bar shows `ctx 59% · compact queued`, Maki compacts (`Compacted in 6.8s · context 50.1k → 8.9k tokens`), the plugin reports `compacted 50k → 9k tokens`, and the run continues until a second request is queued at 60% |
| `status-threshold.webp` | Full terminal during the run: two `read` calls, `Compacting...`, and the status bar with `[ctx 59% · compact queued]` next to Maki's `35.5k/60.0k (59%)` |
| `compaction-done.webp` | Bottom of the terminal right after the compaction: Maki's `Compacted in …` line, the plugin's `compacted 50k → 9k tokens` notice, no status segment, usage `8.9k/60.0k (14%)` |
| `autocompact-command.webp` | Two strips from one session stacked: `/autoc` typed with `/autocompact` in the command palette, then the settings notice `on · threshold 78% (20-98) · subagents off · instructions none · context 20% of 60k` |

## Capture provenance

| Metadata | `banner.gif`, `status-threshold.webp`, `compaction-done.webp` | `autocompact-command.webp` |
| --- | --- | --- |
| Date | 2026-12-21 | 2026-12-21 |
| Maki version | 0.8.0 (shown on the welcome screen) | 0.8.0 |
| Plugin revision | `efda575ab6db8461b1e17cc795e311af21a02ab6` (branch `bugfix/fewer-session-read-warnings`), loaded from a project `.maki/` with `--trust` | Same |
| OS | Fedora Linux 44, Xvfb, xterm 116×32, DejaVu Sans Mono 16 | Fedora Linux 44, Xvfb, xterm 150×32, DejaVu Sans Mono 15 |
| Theme | Maki `gruvbox` | Maki `gruvbox` |
| Model | `claude/claude-sonnet-5-5-1m`, window capped with `/context 60000` | Same |
| Plugin settings | Threshold set to 30% on camera | Defaults (78%) |

The workspace held copies of non-sensitive Markdown files (parts of Maki's
Lua API reference). A temporary Maki configuration directory loaded only
the model provider package, so the installed copy of the plugin did not
run alongside the captured revision. The plugin settings file was backed up
before each recording and restored afterwards.

Before recording started, an off-camera warm-up prompt and `/compact` ran,
followed by `/new`. Without `session_read`, Maki shows one brief warning per
event type and process (see the [FAQ](../../README.md#faq)); the warm-up
moves those warnings out of the recording. Nothing else was set up off
camera besides `/context 60000`.

## Editing

The screenshots are single frames of the raw recording, cropped, with no
other change. The banner was edited from the same raw recording:

- xterm's scrollbar strip on the left was cropped.
- Animated zooms follow the action, as in the recorder.
- Time was remapped: typing the prompt plays at 4×, waiting for the model
  at 1.5× and for the compaction at 3×, and the two short-lived status bar
  notices (about 1.4 s in Maki) play at 0.4–0.5× so they can be read.
  Nothing was cut or reordered.
- The terminal was composited at 1760×630 over a background that follows the
  maki-agents banner style, then encoded at 12 fps with 128 colors (31.7 s, about 7.4 MiB).

## How they were made

The recording used the maintainer's local maki-demo-recorder (Xvfb, xterm,
XTest keyboard input, FFmpeg x11grab and zoompan) with a scenario for this
plugin. The scenario waits for real UI states (`compact queued`, the
`compacted … tokens` notice, a `read` call after the compaction) instead of
fixed delays, so its timing depends on the model.

## Refresh the captures

Use an up-to-date Maki build, an approved plugin revision, a disposable
workspace with non-sensitive files and a model with tool support. Follow
the [live smoke procedure](../smoke-test.md): a 30% threshold and a capped
window (`/context 60000`) make compaction happen after a few file reads.

Capture at a readable terminal size. Crop to the relevant area, remove
personal paths and sensitive information without changing the demonstrated
behavior. Use PNG or WebP for static screenshots, and animated GIF or
animated WebP for demonstrations. Check animation size before publishing.
Keep the file names above, or update the README links and alternative text.
Record the provenance above at capture time; do not infer it from the
current repository revision. Refresh the captures whenever the displayed
interaction changes.
