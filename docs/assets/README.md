# Visual assets

**All images in this directory are placeholders.** They are generated
cards with a description and a "PLACEHOLDER — not a screenshot" label,
not captures of Maki. The README marks them as placeholders. Replace each one
with a real capture from a running Maki session and update this file.

| File | Status | Capture required |
| --- | --- | --- |
| `banner.gif` | Placeholder | Animated banner: project name and tagline, plus a short terminal recording of a tool-using run where the status bar shows `ctx N% · compact queued`, Maki compacts, the `compacted X → Y tokens` notice appears and the run continues |
| `status-threshold.webp` | Placeholder | Status bar during a run with the `[ ctx N% · compact queued ]` segment visible next to Maki's own usage indicator |
| `compaction-done.webp` | Placeholder | Transcript line `Compacted in … · context X → Y tokens` and the plugin's `compacted X → Y tokens` notice, with the status segment gone and the agent continuing |
| `threshold-command.webp` | Placeholder | `/compact-threshold` in the command palette and its settings notice, e.g. `on · threshold 78% (30-98) · subagents off · instructions none · context 12% of 200k` |

## Capture provenance

Fill in at capture time. Do not infer unrecorded metadata from the current
repository revision.

| Metadata | `banner.gif` | `status-threshold.webp` | `compaction-done.webp` | `threshold-command.webp` |
| --- | --- | --- | --- | --- |
| Maki version | — | — | — | — |
| Plugin revision (tag or commit) | — | — | — | — |
| OS | — | — | — | — |
| Theme | — | — | — | — |
| Model | — | — | — | — |

## Refresh the captures

Use an up-to-date Maki build, an approved plugin release, a disposable
workspace with non-sensitive files and an inexpensive model. Follow the
[live smoke procedure](../smoke-test.md): a 30% threshold and a capped
window (`/context 60000`) make compaction happen after a few file reads.

Capture at a readable terminal size, using your preferred theme. Crop to
the relevant area, remove personal paths and sensitive information without
changing the demonstrated behavior. Use PNG or WebP for static screenshots,
and animated GIF or animated WebP for demonstrations. Preserve terminal text
legibility and check animation size before publishing. Keep the file names
above, or update the README links and alternative text, and remove the
placeholder wording from the README once every image is real.
Only label captures as screenshots when taken from a real running Maki
session. Refresh them whenever the displayed interaction changes.
