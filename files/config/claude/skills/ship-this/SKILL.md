---
name: ship-this
description: "End-to-end ship pipeline: roci self-review until clean, adversarial verification with /self-review, draft PR creation, and Greptile loop until CI is green."
---

# Ship This

## Overview

Takes the current branch from "done coding" to "PR ready for human review" — fully automated. Runs the external multi-harness self-review, adversarially verifies its changes, creates a draft PR, and loops until CI and Greptile are green.

## When to Use

- You're done with implementation and want to ship the branch
- User says "ship it", "ship this", "get this ready for PR"
- After a feature is complete and tests pass locally

## Prerequisites

Before starting, verify:
1. `nono` is installed (`brew install nono`)
2. Check the current branch and working tree state:

```bash
git branch --show-current
git status --short
```

### Branch handling

- **On a feature branch with uncommitted changes:** Commit everything before proceeding — `roci self-review` diffs from the merge-base, so uncommitted work must be committed for it to see the full scope. Stage and commit with a descriptive message.
- **On a feature branch, clean tree:** Good to go.
- **On `main`/`master` with uncommitted changes:** Create a new branch first (`git checkout -b <branch-name>`), then commit. Ask the user for a branch name if the intent is unclear.
- **On `main`/`master`, clean tree:** Stop and tell the user — there's nothing to ship.

All changes **must** be committed before Phase 1 starts. `roci self-review` tracks its scope from the merge-base commit, so uncommitted work is invisible to it and will not be reviewed.

## Phase 1: Roci Self-Review Loop (chat mode)

**You are the adjudicator and fixer.** The daemon runs two reviewers (Claude
Code + Codex) in a persistent panel; you consume their findings, decide what's
real, apply the fixes yourself with your full session context, and ask for a
re-review — looping until a round surfaces nothing new worth blocking on.

Every subcommand prints JSON on stdout and uses a fixed exit-code contract:
`0` payload delivered, `2` wait timed out (call it again), `13` daemon
unreachable, `14` rejected (a run is already going, or the session cap is hit).

### Procedure

1. **Start the run:**
   ```bash
   roci self-review start
   ```
   - Exit `14`: check `roci self-review status` — a leftover run may be
     waiting; `roci self-review stop` it if it's stale, then start again.
   - Exit `13`: the daemon is down. Fall back to the autonomous panel:
     run `roci self-review --harness all` in the background and treat its
     exit code as before (`0` clean, `10` round cap, `11` no progress,
     `12` fixer changed nothing), then skip to step 5.

2. **Wait for findings:**
   ```bash
   roci self-review wait --timeout-secs 300
   ```
   - Exit `2`: reviewers still working — run the same command again.
     A round takes several minutes; do NOT edit the tree while it reviews.
   - Exit `0` with `"phase": "awaiting_caller"`: the JSON carries
     `findings[]`, each with `file`, `severity`, `summary`, `reviewers`
     (who raised it), and `fingerprint`.
   - Exit `0` with `"phase": "done"`: the run finished — `exit_code` 0 means
     clean; go to step 5.

3. **Adjudicate and fix.** For each finding, read the code and decide:
   - **Real defect** → fix it now, in this session.
   - **Not a real issue** (speculative, stylistic, already handled) → keep its
     `fingerprint`; you'll reject it rather than fix it. Don't silently drop
     findings — every one is either fixed or explicitly rejected.

4. **Request the next round:**
   ```bash
   roci self-review rereview \
     --note "<one paragraph: what you fixed and why the rejected ones are non-issues>" \
     --reject <fingerprint> --reject <fingerprint>
   ```
   The note reaches the reviewers' re-review prompt; rejected fingerprints are
   never raised again. Then go back to step 2. If you conclude the remaining
   findings are acceptable without more rounds, `roci self-review stop
   --reason "<why>"` ends the run honestly.

   The run has an idle timeout (default 15 min between your calls) — if you
   wander off, the daemon tears it down and records it as abandoned, so don't
   start a run before you're ready to drive it.

5. **Commit the fixes:**
   ```bash
   git add -A
   git diff --cached --stat
   ```
   Review what's staged. Commit with a message like: `fix: apply self-review findings`

## Phase 2: Adversarial Verification

In chat mode you applied the fixes yourself and the reviewers re-checked them
each round, so this phase is a lighter final gate than it used to be — but it
still catches what the round-loop can't: fixes applied in the last round that
nobody re-reviewed, and drift across the branch as a whole. It is mandatory
after an autonomous fallback run, whose fixer worked without your context.

### Procedure

1. **Invoke the `/self-review` skill** to independently review the full branch diff, including the self-review's own fixes. This runs inside this Claude session with full codebase context.

2. **Focus the review adversarially on the self-review's changes:**
   - Did any fix introduce a new bug?
   - Did the fixer remove code that was actually needed?
   - Are the fixes semantically correct, not just syntactically satisfying the finding?
   - Did the fixer miss applying a fix consistently across all relevant sites?
   - Did it introduce unnecessary complexity or abstraction?

3. **If `/self-review` finds must-fix items:**
   - Fix them
   - Commit: `fix: address adversarial review findings`
   - Re-run `/self-review` once more to confirm the verdict is READY TO PR
   - Do NOT re-run `roci self-review` — that would be circular. The adversarial check is the final quality gate within this session.

4. **If `/self-review` verdict is READY TO PR**, proceed to Phase 3.

## Phase 3: Draft PR Creation

### Procedure

1. **Push the branch:**
   ```bash
   git push -u origin HEAD
   ```

2. **Gather context for the PR:**
   - Read the full diff against the base branch: `git log main..HEAD --oneline` and `git diff main...HEAD --stat`
   - Identify the purpose from commit messages and the diff
   - Look for any linked issues (commit messages, branch name patterns like `feat/ABC-123-...`)

3. **Create the draft PR:**
   ```bash
   gh pr create --draft --title "<title>" --body "$(cat <<'EOF'
   ## Summary
   <bullet points summarizing the change>

   ## Test plan
   - [ ] CI passes
   - [ ] Greptile review clean
   <additional test items based on the change>

   🤖 Generated with [Claude Code](https://claude.com/claude-code)
   EOF
   )"
   ```

4. **Record the PR URL** — you'll need it for Phase 4.

## Phase 4: Greptile Loop

Wait for CI to pass and Greptile to review. Loop until both are green.

### Procedure

1. **Wait for CI to start:**
   ```bash
   sleep 30
   gh pr checks <PR_NUMBER> --watch
   ```
   If `--watch` isn't available, poll with:
   ```bash
   gh pr checks <PR_NUMBER>
   ```

2. **Check CI status:**
   - If CI fails, read the failing check logs:
     ```bash
     gh run list --branch $(git branch --show-current) --limit 5
     gh run view <RUN_ID> --log-failed
     ```
   - Fix the failure, commit, push, and wait for CI again.

3. **Check for Greptile review:**
   ```bash
   gh pr view <PR_NUMBER> --json reviews,comments
   ```
   - If Greptile hasn't reviewed yet, wait and re-check.
   - If Greptile left comments, read them:
     ```bash
     gh api repos/{owner}/{repo}/pulls/<PR_NUMBER>/comments
     ```

4. **Address Greptile findings:**
   - For each finding, evaluate whether it's a real issue or a false positive.
   - Fix real issues, commit, push.
   - Resolve addressed comments if the `gh` CLI supports it.

5. **Loop until both CI and Greptile are green.**

6. **Once clean, mark PR as ready for review:**
   ```bash
   gh pr ready <PR_NUMBER>
   ```

## Reporting

At the end, report:
- How many `roci self-review` rounds it took
- Summary of adversarial findings (if any)
- PR URL
- CI status
- Greptile status
- Any items that needed manual attention

## Failure Modes

| Situation | Action |
|-----------|--------|
| `wait` reports done with exit_code 10/11/15 | Read the last round's findings in the JSON/report, fix what's real, start a fresh run; cap at 3 runs total |
| `start` exits 13 (daemon down) | Fall back to autonomous `roci self-review --harness all` |
| `start` exits 14 repeatedly | `roci self-review status`, stop a stale run, or report the cap holders to the user |
| `roci self-review` fails 3 times | Report remaining items, ask user |
| Adversarial review finds critical issues | Fix and re-verify |
| CI fails on infrastructure (flaky tests) | Retry once, then ask user |
| Greptile review has > 5 findings | Fix and re-push, but cap at 3 cycles |
| Branch conflicts with base | Rebase, resolve, then continue |
| Not on a feature branch | Stop immediately, tell the user |

## Important

- **Never run `roci self-review` with `--attach`** — it takes over the terminal and can't be escaped from a non-interactive session.
- **Never edit files while a round is reviewing** — only between `wait`
  returning `awaiting_caller` and your `rereview` call. In the autonomous
  fallback, never edit at all while it runs: its fixer owns the tree.
- **The adversarial check is not optional** — it catches real regressions from the automated fixer.
- **Commit self-review fixes separately** from adversarial fixes — keeps the history auditable.
- **Evidence before claims** — don't say CI is green without checking. Don't say Greptile is clean without reading the comments.
