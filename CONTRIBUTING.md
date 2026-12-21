# Contributing

Keep the plugin focused on threshold-based automatic compaction through
Maki's native compaction. Use the [Maki Lua API](https://maki.sh/docs/lua-api/),
[hooks guide](https://maki.sh/docs/hooks/),
[plugin guide](https://maki.sh/docs/plugins/) and
[package guide](https://maki.sh/docs/packages/) as the integration contracts.

- Use local variables, small modules and explicit `(value, err)` returns.
  Prefer standard Lua 5.4 compatible with Luau (no `goto`, no `<const>`).
- Check every fallible host call; wrap gated or UI calls that may raise.
  Never log conversation content or secrets.
- Keep host-specific behavior (controller, settings, status) separate from
  the pure policy and configuration logic so it stays unit-testable.
- Request only necessary permissions; do not bypass native authorization.
  Do not add `session_read`, `session_settings`, `net`, `run` or `env`.
- Never cancel or block active work, and never write Maki's configuration.
- Add regression tests for changed behavior and maintain the smoke checklist.
  Review the PR's LuaCov report for untested paths; coverage is measured in CI.
- Keep visual previews accurate. Placeholders must stay labeled as such until
  replaced by real captures following [the asset guidelines](docs/assets/README.md).
- Keep user documentation accurate about what is implemented and verified.
- Keep commits scoped, open PRs for review, and do not claim live validation
  without evidence. Do not introduce agent-, project- or workflow-specific behavior.
- Increment `VERSION` using the [release policy](docs/releases.md) in every PR.
  CI validates PRs; merging to `main` authorizes automated tagging and publishing.

## Branch naming (required)

Every contribution, including agent-generated changes and fork PRs, must use
`<type>/<description>`. Branch names use lowercase ASCII letters, digits and
single hyphens in the description, with exactly one slash. Choose the type
that reflects the main purpose of the change.

| Type | Purpose | Example |
| --- | --- | --- |
| `feature/` | New functionality | `feature/threshold-presets` |
| `bugfix/` | Defect correction | `bugfix/status-clearing` |
| `hotfix/` | Urgent production correction | `hotfix/startup-crash` |
| `chore/` | Maintenance, dependencies, CI/CD and releases | `chore/semver-releases` |
| `docs/` | Documentation-only changes | `docs/install-guide` |
| `refactor/` | Internal restructuring without behavior changes | `refactor/policy-states` |
| `test/` | Test-only changes | `test/session-reset` |

Do not use abbreviations such as `feat/`, `fix/`, `ci/`, agent names,
uppercase letters, underscores, nested slashes or generic descriptions.
Create work branches from the current main and target main through a PR.
`main` is the permanent integration branch, not a work branch.

CI checks the PR source branch name, including forks, and fails invalid names
before running version checks and tests. The main ruleset must require the
`lua` CI check (and up-to-date branches) to prevent merging failed PRs.
Do not bypass the check. Repository rulesets are configured separately by
maintainers; this convention does not prevent local branch creation.
