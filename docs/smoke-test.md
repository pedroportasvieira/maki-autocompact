# Live smoke test

This is a manual procedure, not evidence by itself. Record the Maki
version, plugin revision, OS, model and the actual results in
[validation.md](validation.md). Mark a step PASS, FAIL or BLOCKED; never
mark a step you did not run.

The procedure spends model tokens. Use an inexpensive model with tool
support. It lowers the threshold to 30% and caps the session window with
`/context`, so compaction happens after a few file reads instead of after
hundreds of thousands of tokens.

## Setup

1. Create a disposable project directory with a few large text files, for
   example six Markdown files of about 50 KB each (`part1.md` …
   `part6.md`). Any non-sensitive text works.
2. Load the plugin, either as an installed package (see the README) or,
   for an unreleased revision, from the project config:

   ```text
   <project>/.maki/init.lua       require("maki_autocompact").setup()
   <project>/.maki/lua/           symlink or copy of this repository's lua/
   <project>/.maki/plugin.toml    copy of this repository's plugin.toml
   ```

   Start Maki in the project with `maki --trust -m <model>`. `--trust`
   loads the project config for this run only.
3. Back up `<state dir>/maki-autocompact/settings.json` if it exists.

## Checks

1. **Load.** Run `/compact-threshold`. Expect one notice:
   `on · threshold 78% (30-98) · subagents off · instructions none · context 0% of …`.
   Check the Maki log for plugin errors.
2. **Arguments.** Run `/compact-threshold 99` and
   `/compact-threshold 50 60`. Expect usage warnings and no file change.
3. **Lower the threshold.** Run `/compact-threshold 30` and
   `/context 60000`. Expect `auto-compaction threshold set to 30%` and the
   settings file containing `{"threshold":30}`.
4. **Long tool-using run.** Ask the agent to read the files one per
   response, stating each file's topic, until all are done, without asking
   questions. While it runs:
   - when usage crosses 30%, the status bar shows `[ ctx N% · compact queued ]`;
   - the Maki log shows `maki-autocompact: requested compaction of session … at N%`
     right after an `API response received` line;
   - the next `compaction produced` log line comes before the next
     `API response received`, that is, compaction happened mid-run;
   - a notice `compacted X → Y tokens` appears and the status segment
     disappears;
   - the run continues with further tool calls and ends normally
     (`agent run completed`), with no cancellation.
   Record the number of compactions and whether the agent finished the task.
5. **No loop.** Confirm each plugin request is followed by exactly one
   `compaction produced` line, and that no request follows a compaction
   whose result stayed within 5 points of the threshold.
6. **Preflight.** With the session idle above the threshold (for example
   `/context 30000` after step 4), send a short prompt. Record whether the
   compaction happened before the first `API response received` of the
   turn or after its first tool batch.
7. **Status transitions.** With usage above a threshold you set by
   command, check `[ ctx N% ≥ T% ]` appears, `/compact-threshold off` removes
   it, `/compact-threshold on` restores it, and `/new` leaves the new session
   without it.
8. **Manual `/compact`.** With usage above the threshold and the session
   idle, run `/compact`. Expect a single compaction and no extra plugin
   request in the log.
9. **Optional.** Turn on `subagents` in the settings file and run a task
   that spawns a subagent with a long context; open a second tab and switch
   between sessions; set the threshold above 80% and let Maki's own
   compaction trigger (`AutoCompacting`).

## Cleanup

Exit Maki, restore or delete the settings file, and delete the disposable
project. Sessions created by the test stay in Maki's session list until you
delete them.
