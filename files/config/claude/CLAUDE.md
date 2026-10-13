# Planning Rules

- When writing plans that include database migrations, never hardcode migration file numbers (e.g., `000004_`). Use a placeholder like `NNNNNN_` and resolve the next available number at implementation time by checking existing files in the `migrations/` directory.

# Shell Scripts

- Always use `set -euo pipefail` at the top of bash scripts (`.bash`/`.sh` files). Without `pipefail`, a failed command piped into another can silently succeed and clobber files with empty output.
- Mise task `run` blocks use `sh` (not bash) — `pipefail` is unavailable there. For non-trivial logic that needs pipefail, use a `.tools/*.bash` script and call it from the mise task.

# Roci CLI

- `roci inbox add --yes "description"` — add a todo/inbox item for follow-up work. The `--yes` flag is required in non-interactive terminals. Add `--skip-triage` to bypass LLM triage and insert directly as triaged — use this when you already know what the item is and don't need discovery/research.

## Self-review

Self-review runs are hosted by the roci daemon. Two modes over the same engine — persistent Claude Code + Codex reviewer sessions that are re-prompted each round instead of respawned:

**Chat mode (preferred for agents)** — you adjudicate and fix; the daemon only runs the reviewers. `roci self-review start`, then loop: `roci self-review wait --timeout-secs 300` (exit 2 = still reviewing, call again; exit 0 = JSON with findings or a finished run), apply/reject each finding yourself, `roci self-review rereview --note "..." --reject <fingerprint>...` — until clean. `roci self-review stop --reason "..."` ends early. Exit codes: 0 payload, 2 wait-timeout, 13 daemon unreachable, 14 rejected at start. The run idles out (default 15 min between your calls) and is recorded as abandoned. The ship-this skill drives this loop.

**Autonomous mode** — `roci self-review --harness all` as before: a Codex adjudicator merges both reviewers' findings AND applies the fixes in one session, repeating until it converges. It runs from the repo root whatever directory you invoke it in, and terminates on its own.

- **Scope is the whole branch, not just uncommitted work**: it diffs from the merge-base with the branch's base — the open PR's base via `gh` when there is one, else `origin/main` — so committed and uncommitted changes are both in scope. On the base branch itself that degrades to the working tree. Override with `--base <ref>`.
- **Exit code is the result**: `0` clean, `10` hit the round cap, `11` stopped making progress, `12` the fixer changed nothing, `15` chat caller went silent, `16` stopped early by the caller. Anything non-zero means work is still outstanding — the command prints the items and the path to `report.json`.
- Run it plain, or with `--detach` to background it. `--max-rounds N` caps the rounds (default 3). **Never use `--attach`** — it hands the terminal to a full-screen split view, which a non-interactive session cannot drive or escape from.
- **It closes its own rmux panel when it finishes**, so nothing is left running. Findings, verdicts, and the run log stay under `~/.config/roci/run/self-review/<slug>/`. Pass `--keep-panes` to leave the split view up instead, but then remember to kill the session.
- **One silent reviewer no longer sinks the run**: it proceeds on whoever reported and refuses to call that round clean. Only a wholly silent panel is a failure.
- **Its fixer edits the working tree**, and a round takes many minutes. Run it when a change is complete, not while still editing, and never in parallel with your own edits to the same files.
- Prefer it over reviewing by hand when the diff is large or about to become a PR. For a quick look at your own work, the `self-review` skill in this session is cheaper.
- Requires `nono` (`brew install nono`) so reviewers can be held read-only. Without it, fall back to a single interactive session: `roci self-review --harness claude-code`.
