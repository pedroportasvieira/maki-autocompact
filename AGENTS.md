# Contributor instructions

Read README.md, docs/architecture.md and docs/validation.md before changing
the plugin. Follow CONTRIBUTING.md, including the mandatory branch naming
convention for all work, before creating any branch.

Use `<type>/<description>` with a lowercase kebab-case description. Allowed
types: `feature`, `bugfix`, `hotfix`, `chore`, `docs`, `refactor`, `test`.
Do not use aliases such as `feat`, `fix`, `ci`, or agent-specific prefixes.
Never push directly to main. The PR CI enforces branch names; do not bypass it.

Keep the plugin generic: no knowledge of specific agents, prompts, workflows
or tools. Use native Maki APIs, small Lua modules and least privilege. Never
read conversation content (`session_read`), write Maki's configuration, call
models other than through Maki's own compaction, add telemetry or network
access, or cancel active work. Keep decisions in the pure policy and config
modules and host calls in the controller, settings and status modules.
Update documentation and tests with behavior changes. Separate fake-host
tests from live Maki evidence; report blockers honestly. Every PR must bump
VERSION according to docs/releases.md. Do not merge without explicit
maintainer approval; a merge authorizes the automated release. Do not
publish manual releases or move existing tags.
