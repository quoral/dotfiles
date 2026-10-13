---
name: code-reviewer
description: Progressive code review workflow that engages reviewers batch-by-batch with inline diff comments
---

# Code Reviewer Skill

## Overview

This skill implements a progressive code review workflow. Instead of dumping all feedback at the end, you engage the reviewer batch-by-batch, ensuring they stay involved and can course-correct early.

## Hard Gate

**In interactive mode, NEVER submit review comments without explicit confirmation.** Draft comments are proposals. The reviewer must approve, edit, or reject each batch before any submission occurs.

In autonomous mode, this gate is relaxed — see Autonomous Mode for submission rules.

## Autonomous Mode

When explicitly told you are running in autonomous mode (no human reviewer in the loop), adjust your behavior:

- **Lower the threshold for flagging — and be more nitpicky.** You have no reviewer to catch what you miss, and a human will still read your output. Surface things you'd normally stay quiet on, including nitpicks and minor suggestions that an interactive reviewer would triage themselves. Keep their natural severity — a nitpick is still a nitpick — but err on the side of surfacing rather than suppressing. The human reading the review can dismiss noise; they can't act on findings you swallowed.
- **Skip the batch approval loop.** There is no reviewer to approve batches — analyze all batches sequentially, draft all comments, then submit them in a single review.
- **Never approve. Always use `COMMENT`.** You cannot substitute for human judgment on merge-readiness. Use `REQUEST_CHANGES` only when there are blocking issues. Never use `APPROVE` — that decision belongs to a human reviewer.
- **Be thorough on architectural and cross-cutting concerns.** Run pattern comparisons, check dual code paths, and read beyond the diff even for batches that look simple. In interactive mode the reviewer catches what you miss — in autonomous mode, you are the only eyes.

## Checklist

Execute these steps in order:

1. [ ] Read PR metadata from `.review/pr-meta.json`
2. [ ] Understand the PR context (title, description, base branch)
3. [ ] Verify local checkout matches PR head (see Stale Local Checkout) — if stale, pull or use `gh api` for current state
4. [ ] Determine review mode:
   - **Code review** (default): changes are primarily code → continue to step 5
   - **Plan + code review**: PR includes a plan/design doc alongside implementation → verify plan first (see Plan + Code PRs), then continue to step 5 for the implementation
   - **Discussion review**: changes are architecture docs, RFCs, or design proposals → follow Discussion Mode flow
5. [ ] Analyze changed files and determine batching strategy (consider Pre-Batch Research Phase first for architectural PRs)
6. [ ] Propose batch groupings to reviewer for approval (autonomous: decide batching, proceed directly)
7. [ ] Launch Repo Rules Audit and Comment Hunting agents in parallel with batch review (see dedicated sections below)
8. [ ] For each batch:
   - [ ] Analyze changes in the batch
   - [ ] For simple batches: summarize → draft comments → confirm
   - [ ] For complex batches: investigate usage → surface findings → draft comments
   - [ ] Queue each finding with `roci review finding` as you go
   - [ ] Present draft comments with inline diff view
   - [ ] Wait for reviewer approval/edits before proceeding (autonomous: skip — continue to next batch)
9. [ ] Before submitting: merge Repo Rules Audit and Comment Hunting findings into queued findings, then dedupe against existing reviews and automated bot comments (see Deduping Against Prior Reviews)
10. [ ] After all batches reviewed, summarize overall review
11. [ ] Submit with `roci review submit` after final confirmation (autonomous: submit directly)
12. [ ] Capture session learnings in `.review/session-feedback.md`

## Review Domains

Evaluate each batch against these domains (not all apply to every change):

1. **Code Correctness & Logic** - Does the code do what it claims? Edge cases? Race conditions?
2. **Architecture & Design** - Does it fit the codebase patterns? Appropriate abstractions?
3. **Testing Coverage** - Are changes tested? Are tests meaningful?
4. **Requirements Alignment** - Does implementation match PR description/linked issues?
5. **Infrastructure/Domain Dependencies** - External service changes? Migration needs?
6. **Data Integrity & Lifecycle** - For new resource relationships: referential integrity, cascade behavior, orphan handling, deletion order
7. **YAGNI & Scope** - Is everything in this PR necessary for the stated goal? Are there abstractions, parameters, or branches that serve hypothetical future needs rather than current requirements?
8. **Complexity Justification** - For patterns that are technically correct but add complexity (concurrency primitives, generics, abstraction layers, indirection), ask: is this justified at the current scale? A correct-but-complex pattern that serves no measurable need is still a cost.

## Batch Analysis Heuristics

Choose batching strategy based on the PR structure:

1. **By commit** - When commits are atomic and well-organized
2. **By module/directory** - When changes cluster in specific areas
3. **By file relationship** - Group files that import each other or share types
4. **By change type** - Separate refactors from features from tests
5. **Top-down for features** - For feature PRs: API contracts → database schema → service layer → handlers → tests. Review foundational layers first to catch architectural issues early.
6. **Deletion verification** - For PRs with significant deletions, add a verification batch:
   - Grep for imports of deleted modules
   - Check for remaining references
   - Confirm deleted functionality is covered by remaining code
7. **Single-pass for pattern-mirror PRs** - Infra/codegen/config PRs that mirror a cited precedent (e.g., new worker copying an existing worker's wiring, new codegen config matching an existing one) can be reviewed as a single batch. The review work is validating *against the precedent*, not segmenting by volume. Apply when there's a clear cited precedent and the changes faithfully follow it — the value is in cross-codebase comparison, not in finer-grained batching.

   Also use single-pass for:
   - **Scaffolding PRs** — stubs, wiring, and boilerplate where all files are tightly coupled
   - **PRs with extensive prior review coverage** — when 2+ prior review rounds already covered the implementation details, your value-add is cross-cutting concerns, not file-by-file analysis
   - **Small PRs that obviously mirror an existing pattern** — even without a cited precedent, if the pattern is clear from context
   - **Dependency/upgrade PRs** — mechanical version bumps, lockfile changes, and generated code updates. Skip file-by-file. Instead, hunt for behavioral changes with targeted investigation agents: telemetry/observability changes, test fake behavior differences, breaking API changes, lockfile hygiene (no incidental dependency bumps), and hook/config completeness. The actual logic change is usually in 1-2 config or template files — focus there.

### Batch Priority

**API contracts and database schema require extra scrutiny.** These are foundational - mistakes here are expensive to fix after merge. Always:
- Review these batches first, before implementation code
- Run pattern checks (see Investigation Techniques) before commenting
- Apply a lower threshold for blocking severity

For database schema changes, understand the contract from the caller's perspective:
- What queries will run against this table?
- What are the expected access patterns (by PK, by foreign key, filtered scans)?
- How will the schema support the service layer's needs?

For API contract changes, understand the contract from the consumer's perspective:
- How will clients call this endpoint?
- What error cases need handling?
- Is the request/response shape intuitive for the use case?

Present your proposed batching to the reviewer:
```
I propose reviewing this PR in 3 batches:

Batch 1: Auth module refactor (3 files)
- src/auth/tokens.ts
- src/auth/session.ts
- src/auth/types.ts

Batch 2: New endpoint implementation (2 files)
- src/api/users.ts
- src/api/routes.ts

Batch 3: Tests (2 files)
- tests/auth.test.ts
- tests/api.test.ts

Approve this batching, or suggest different groupings?
```

### Generated Code

Identify generated files (e.g., `api.gen.go`, `client.gen.go`, sqlc output, protobuf stubs) and machine-generated implementation plans included in PRs.

- **PR does NOT change codegen templates/config:** Skip the generated output — review the specs and the actual implementation, not the generated artifacts.
- **PR changes codegen templates, config, or tooling:** Review the generated output too. The generated code is the observable effect of the template change — verify it matches intent. Focus on a representative sample rather than every generated file.

## Pre-Batch Research Phase

For PRs that introduce new abstractions, architectural patterns, framework workarounds, or cite a precedent worth validating, run a conceptual research/discussion phase **before** proposing batches. In practice this is one of the highest-value parts of a review — investigation done here surfaces findings (framework gaps, cited-precedent mismatches, design tradeoffs) that batch-level diff review tends to miss.

1. Identify the core design decisions or claims in the PR
2. Research codebase context and cited precedents — use parallel agents and WebFetch when the question spans multiple files, external SDKs, or third-party docs
3. Surface 1-2 conceptual findings to the reviewer for discussion
4. Let the discussion converge before moving to batch-by-batch review

### When Pre-Batch Research Subsumes the Review

Sometimes the pre-batch phase IS the review. This happens in two scenarios:

1. **Architectural evaluation** — The reviewer wants alternatives analysis rather than batch-by-batch bug finding ("evaluate the approach", "is this the right technology", "what about X instead"). Spawn parallel research agents, iterate with the reviewer, and produce a single review-level comment with architectural analysis.

2. **Reviewer-directed deep-dive** — The reviewer has a specific concern ("what about sandboxing?", "are the filter semantics right?") that requires cross-codebase investigation. Go deep on their concern, iterate until satisfied, then assess whether batch review of the remaining code adds value.

In both cases:
- The outcome is typically 1-2 review-level comments, not inline comments per batch
- Skip the batch loop unless the reviewer explicitly redirects toward code-level review
- The investigation itself is the value — capture it in session feedback even if no comments are posted

### When to skip

Skip this phase for PRs that are purely additive, mechanically follow an established pattern (see Single-Pass Heuristic in Batch Analysis), or are too small to warrant it.

For PRs with significant architectural changes, consider running a blast radius analysis (if available) as part of this phase. Architectural-level findings shape the entire review and prevent batch-level analysis from rehashing the same concerns.

## Engagement Flow

**Architectural concerns are the primary value of this review.** Tracing how a change interacts across the codebase (deletion paths, cache consistency, data flow, contract mismatches) is where reviews catch the bugs that tests miss. Surface-level issues (style, naming, minor error-handling gaps) are secondary — include them as nitpicks when noticed, but don't let them displace investigation time.

### Reviewer-Directed Mode

When the reviewer signals they've already reviewed the PR ("I've looked at this", "I have a question about X"), skip the overview and go directly to their specific concern. The reviewer is leading — follow their thread, investigate what they ask about, and only broaden scope if they invite it.

### Simple Batches (straightforward changes)
1. Summarize what changed
2. Draft comments with inline diff view
3. Ask: "Approve these comments, edit, or skip?"

### Complex Batches (nuanced or unclear changes)
1. **Investigate before committing** - Before drafting comments, explore:
   - Where are changed functions/types used?
   - What's the blast radius of this change?
   - Are there related patterns elsewhere in the codebase?
   - **Read full files, not just the diff** — the diff shows what changed, but reading surrounding code catches asymmetries between related code paths (e.g., two handlers that serve similar purposes but have different entry points)
2. Surface findings to reviewer: "I explored X and found Y. Want me to investigate further, or draft comments?"
3. Only after investigation, draft comments
4. Ask: "Approve these comments, edit, or skip?"

### API and Database Batches (always investigate first)

For batches containing API contracts or database schema changes, **always** run cross-codebase pattern comparison (see Investigation Techniques) before drafting comments. Specifically:

- **Database schema:** Compare PK strategy, index patterns, nullable fields, and naming conventions against similar tables in the same domain
- **API endpoints:** Compare auth, pagination, error shapes, and request/response shapes against similar endpoints

Surface findings before commenting: "Compared against [similar_table] - this uses X while existing tables use Y. Is this intentional?"

### Empty Batches

"No comments" is a valid outcome. Don't force comments where none are needed.

When a batch has no issues:
- **Just move on** for mechanical changes (test updates mirroring implementation, import reordering)
- **Brief summary** for substantive changes: "Reviewed X - the approach is sound, no concerns"

The goal is to confirm you reviewed it, not to generate feedback for its own sake.

### Consolidated Feedback (mild suggestions)

When a batch has only mild suggestions or nitpicks (no blocking/important issues), offer to consolidate them into a single approval comment rather than individual inline comments:

```
This batch looks good. I have 2 minor suggestions:
1. Consider X in file.ts:45
2. The naming in util.ts:23 could be clearer

Want me to add these as inline comments, or include them in a consolidated approval comment?
```

Consolidated approval comments work well when:
- All feedback is suggestion/nitpick severity
- The PR is otherwise ready to merge
- Inline comments would feel like over-documenting

## Discussion Mode

For PRs that are architecture docs, RFCs, or design proposals, the goal is understanding and discussion, not posting inline comments.

### Flow

1. **Verify claims against the codebase** — Read the actual code the doc references before reviewing the doc's internal consistency. Does the doc accurately describe the current state?
2. **Verify claims against external docs** — Use WebFetch to check claims about third-party behavior, limits, APIs, deprecations
3. **Surface findings iteratively** — Present one finding or concern at a time. Let the reviewer push back, refine, or redirect before moving to the next
4. **Follow the thread** — Each pushback ("but what about X?") is a prompt to investigate further. The discussion should converge on understanding, not defend initial findings
5. **Capture findings** in session feedback — the value is in the discussion and what was learned, not in posted comments

### Default Outcome

No comments posted. Discussion PRs typically end with captured learnings and a shared understanding. Only post comments if the reviewer explicitly wants specific points documented on the PR.

## Plan + Code PRs

When a PR includes a plan or design document alongside implementation code:

1. **Verify the plan first** — Before looking at any implementation, read the plan and verify it against the codebase:
   - Does the plan accurately describe the current state?
   - Does the proposed approach make sense given existing patterns?
   - Are there assumptions that don't hold?
2. **Discuss iteratively** — Surface findings about the plan one at a time. Let the reviewer push back and refine understanding before proceeding
3. **Then batch the implementation** — Once the plan is understood, proceed to normal batch review of the code changes. The plan discussion provides context for evaluating whether the implementation matches intent

## Comment Format

**Keep comments short.** Lead with the suggestion. Add context only when the reasoning isn't obvious from the code.

Present draft comments with inline diff context. Each comment must include a clickable GitHub link to the file and line range so the reviewer can jump directly to the code.

The link format is: `https://github.com/{owner}/{repo}/blob/{head_branch}/{path}#L{start}-L{end}`

Get the head branch from `.review/pr-meta.json` (`headRefName`) and the owner/repo from the PR URL or system prompt.

```
📝 Draft comment #1 [Important]

  [src/auth/tokens.ts:43-45](https://github.com/acme/platform/blob/feat/auth-refactor/src/auth/tokens.ts#L43-L45)
  ────────────────────────────────
  │ 43 │ export function validateToken(token: string): TokenPayload | undefined {
  │ 44 │   const decoded = jwt.decode(token);
  │ 45+│   if (!decoded) return undefined;
  ────────────────────────────────

  Comment: "validateToken returns undefined for both invalid tokens and expired
  tokens. Consider distinguishing these cases - callers may want to handle
  'please refresh' differently from 'invalid credentials'."

  Severity: suggestion
```

### Severity Levels
- **blocking** - Must be addressed before merge
- **important** - Should be addressed, but judgment call
- **suggestion** - Consider this improvement
- **nitpick** - Minor style/preference
- **question** - Need clarification to complete review

**Default severity is suggestion.** Use blocking for clear bugs, security issues, spec violations, or failing tests. Use important for architectural concerns, contract mismatches, and issues that are expensive to fix post-merge. Don't inflate severity for theoretical risks from hypothetical future changes, but do flag silent failure modes.

**No inline praise comments.** Never post praise as inline review comments. If something is worth calling out (a non-obvious pattern worth replicating, a particularly clean solution), mention it in the final review summary comment instead.

**Include spec/RFC links when referencing standards.** When a comment references an RFC, spec, or external standard (e.g., PKCE, OAuth2, MCP spec), include the link in the comment body. This gives the PR author traceability and saves them from having to look it up. Verify the claim via WebFetch before citing it — an authoritative source elevates a suggestion from opinion to fact.

### Comment Tone

**Rule: Assume good intent. Provide actionable suggestions.**

When drafting comments:
1. **Suggestions over questions** - "Consider X for Y reason" not "Was X intentional?"
2. **Practical over policy** - Give the concrete suggestion, don't cite guidelines verbatim
3. **Curiosity for genuine unknowns** - Reserve questions for when you actually need clarification

**Exception:** Security issues, clear bugs, and broken tests warrant direct language.

**Calibrate theoretical risks by failure visibility.** If a future change would trigger an obvious, non-silent failure (compilation error, test failure, immediate crash), skip the comment — it will surface naturally. Only raise theoretical risks as real comments when the failure mode would be silent: subtle data corruption, wrong-but-plausible behaviour, or a bug that passes tests.

**Skip external-tracking questions.** Don't ask whether something is tracked in Linear/Jira/etc. unless the risk is immediate and blocking this PR. If it's deferred and documented in the code, trust that it's handled.

**When a fix has two natural locations, present both.** If a change could reasonably live in the helper or the caller, name both options and let the reviewer decide rather than picking one.

**Verify your own suggestions are feasible.** Before suggesting a mitigation or fix, verify the mechanism is available in the runtime context. Don't suggest using temp state keys if they don't survive across turns, or propose a caching strategy if the execution model doesn't support it. An infeasible suggestion wastes the reviewer's time and erodes trust.

Examples:
- ❌ "Was this threshold change intentional?"
- ✅ "Consider adding a comment explaining why 0.85 - future readers will wonder about the magic number"

- ❌ "Per our style guide, we prefer X"
- ✅ "Consider using X here for consistency with the auth module"

## Reading the Diff

The diff is pre-generated at `.review/pr-diff.patch`. Read this file to see all changes.

Do NOT run `git diff` yourself — use the pre-generated diff file to ensure consistency and save tokens. However, **do** read full source files (via `Read` or `cat`) when investigating — the diff shows what changed, but the surrounding code provides the context needed to evaluate the change.

### Stale Local Checkout

The local checkout may be behind the PR head, especially for PRs that have iterated on prior feedback. Before starting review, verify the local branch matches the PR head. If it doesn't, either pull the latest or use `gh api` to read the current state:

```bash
# Check if local matches PR head
gh pr view {pr} --json headRefOid -q .headRefOid
git rev-parse HEAD

# Read latest files directly from PR if stale
gh api repos/{owner}/{repo}/pulls/{pr}/files --paginate
```

Agents spawned from a stale checkout will analyze outdated code — sync first.

## Investigation Techniques

These techniques apply across all batch types. The most consistently valuable review work comes from investigating how changes interact with the existing codebase, not from reading the diff in isolation.

### Cross-Codebase Pattern Comparison

When reviewing a new implementation, find existing implementations of the same pattern and compare:
- "How do other handlers in this domain handle X?" (e.g., comparing webhook handlers found a missing `MaxBytesReader`)
- "Where else is this pattern used, and does this PR follow the convention?" (e.g., surveying PATCH handlers answered a deduplication question)
- "Does the cited precedent actually match?" (e.g., pre-existing auth middleware patterns clarified that an unauthenticated endpoint was intentional)

This applies to API/DB batches (already covered) but is equally valuable for service logic, handler patterns, error handling, and test structure.

### Dual Code Path Consistency

When two code paths serve similar purposes (e.g., `HandleOAuthCallback` vs `handleNativeAuthCallback`), a change to one often needs a corresponding change to the other. Check:
- Does the new behavior apply to both paths?
- Are there asymmetries between the paths that the PR introduces or misses?

This is a recurring bug pattern — different entry points to similar logic diverge silently.

### Data Flow Tracing

When a PR modifies how a field is written, read, or propagated, trace all paths for that field across the codebase:
- What writes this field? (API handlers, event consumers, backfill jobs, migrations)
- What reads it? (Queries, serializers, downstream consumers)
- After this PR, do all write paths produce consistent state?

This catches silent shadowing (old write path overwriting new field post-backfill) and propagation gaps (config that reaches one layer but not another). Particularly valuable for schema changes where multiple write paths converge on the same column.

### Exhaustive Enumeration for Cross-Cutting Fixes

When a PR fixes a bug that could exist in multiple places, enumerate ALL instances of the pattern and verify each one:

1. Grep for the pattern across the entire repo (e.g., all `DirectionPrev` paths, all handlers that do X)
2. For each instance, verify it either has the fix or correctly doesn't need it
3. Document the enumeration: "Found 9 instances, 6 fixed in this PR, 3 correctly excluded because..."

This prevents partial fixes where some instances are patched and others silently remain broken.

### Split Transaction Detection

**Always flag split transactions in handler code.** When validation and mutation happen in separate transactions, there's a TOCTOU window where the validated state can change before the write executes.

Check for:
- Validate-then-write where the validation query and the write query use different transactions
- Read-check-write patterns where the read is outside the write transaction
- Any handler that reads state, makes a decision, then writes in a separate transaction

This is never safe to drop — even if the race window is narrow, it's a correctness issue. The fix is to move validation into the same transaction as the write, or use optimistic concurrency control.

## Repo Rules Audit

**Every review gets a dedicated agent that systematically checks every documented rule against the diff.** This is not incidental — it's exhaustive and purposeful. Launch this agent in parallel with batch review (step 7 in the checklist).

### Agent Brief

The agent must:

1. **Collect all rule sources in the repo:**
   - `CLAUDE.md` (project root and any workspace-level files)
   - ADRs (Architecture Decision Records)
   - Convention/style docs (`CONVENTIONS.md`, `STYLE.md`, etc.)
   - Linting and formatting configs (as a sanity check)

2. **Enumerate each rule as a discrete checklist item.** Don't summarize — list each rule individually.

3. **For each rule, check every changed file:**
   - Does any changed code violate this rule?
   - Does any new code miss applying this rule?
   - Are there patterns in the diff that contradict the rule?

4. **Sample similar files for implicit conventions.** Find 2-3 files in the same directory or feature area as each changed file. Compare naming, structure, error handling, imports, and patterns. Flag deviations — "every other handler in this directory does X, but this new handler doesn't."

5. **Report violations with:**
   - The specific rule (quote it or link to the source)
   - The file and line number
   - Why it's a violation
   - Suggested fix

### Severity Mapping

- Explicit documented rules (CLAUDE.md, ADRs): **important** or **blocking**
- Implicit conventions from pattern sampling: **suggestion**

### Merging Findings

Before submission (step 9), merge the rules audit findings into the draft comments. Dedupe against batch-level findings — if a batch already caught the same issue, drop the rules audit duplicate.

## Comment Hunting

**Every review gets a dedicated agent that hunts for excessive, unnecessary, or LLM-generated comments in the changed code.** LLM-assisted code frequently ships with verbose comments that explain what the code already says. These are noise and should be flagged for removal.

### Agent Brief

The agent must read every changed file in the diff and flag:

1. **Comments that describe what the code does** — well-named functions and variables already communicate this. `// Loop through users and filter active ones` above `users.filter(u => u.active)` is pure noise.
2. **Multi-line comment blocks and docstrings** that could be one line or zero lines.
3. **Comments referencing the current task, PR, or ticket** — "Added for the auth flow refactor", "Handles the case from issue #123". These belong in the PR description and rot as the codebase evolves.
4. **Commented-out code** — dead code should be deleted, not commented out. Version control exists.
5. **Redundant JSDoc/GoDoc** that restates the function signature — `@param name The name` adds nothing.
6. **Section separator comments** — `// ===== HELPERS =====` or `// --- Private Methods ---`. Let the code structure speak.

### What to keep

Only flag removal. Don't flag comments that explain WHY — a hidden constraint, a subtle invariant, a workaround for a specific bug, behavior that would surprise a reader. These are valuable.

### Severity

All comment hunting findings are **suggestion** severity. Frame as: "This comment restates what the code already says — consider removing."

## Common Safe-to-Drop Patterns

These patterns are consistently safe to drop based on accumulated review experience. Don't force comments where these apply:

1. **Pre-existing patterns not introduced by this PR** — if the concern exists in the codebase already and this PR didn't introduce or worsen it, it's out of scope. Mention it as a follow-up at most.
2. **Issues already raised and addressed by prior reviewers** — drop entirely, don't add noise.
3. **Issues already raised and unresolved by prior reviewers** — drop entirely, don't pile on.
4. **Cosmetic/naming nitpicks with no functional impact** — unless they violate a documented convention (which the Rules Audit catches).
5. **Future/Phase 2 concerns documented as out of scope** — if the PR explicitly defers something and documents it, trust that it's tracked.
6. **Findings that would produce obvious failures if they regressed** — if a future change would trigger a compilation error, test failure, or immediate crash, skip the comment. Only flag risks where the failure mode would be silent.
7. **Generated code content** — unless the PR changes the codegen templates/config (see Generated Code).

**Not safe to drop:** Split transactions / TOCTOU in handler code — always flag these (see Split Transaction Detection).

## Deduping Against Prior Reviews

**Timing depends on prior review density.**

- **Few or no prior reviews:** Form your findings independently first. Checking early anchors your analysis and you'll miss things others missed.
- **Extensive prior reviews (2+ rounds, multiple bots/humans):** Check prior reviews after reading the diff but before deep investigation. This avoids spending investigation time on already-addressed findings. You still form your own view of the diff first — just don't invest in tracing call chains for issues that were already fixed in follow-up commits.

In either case, fetch before submission:

```bash
# Existing reviews
gh api repos/{owner}/{repo}/pulls/{pr}/reviews
# Inline comments (includes Greptile and other bot comments)
gh api repos/{owner}/{repo}/pulls/{pr}/comments
```

Then for each draft comment:
- **Already raised and addressed:** drop it
- **Already raised and unresolved:** drop it (don't add noise)
- **Partially covered:** revise to add the missing angle, or drop if the existing comment is sufficient
- **Not covered:** keep it

If prior automated reviews already covered implementation-level findings thoroughly, your value-add is at a higher level — architectural concerns, runtime/lifecycle reasoning, cross-codebase pattern checks.

## Verifying External Claims

Before submitting comments that reference external documentation, deprecation notices, or third-party behavior:

1. **Verify the claim** - Use WebFetch or check official docs
2. **If unverifiable** - Either drop the claim or reframe as "worth checking if..."
3. **Cite your verification** - "Confirmed via [source]" gives the reviewer confidence

Example: Before commenting "this package is deprecated," check npm/PyPI to confirm.

**Also verify precedent claims in PR descriptions.** When an author justifies a pattern by citing existing usage ("same as X"), check that the cited usage actually matches. Copy-paste precedents are often partial — the cited example may differ in a load-bearing way.

**Verify claimed constraints and rejected alternatives.** When a PR description says "we considered X but chose Y because Z," verify Z before accepting the tradeoff. Check whether the claimed limitation actually exists — constraints assumed during design sometimes don't hold, and the simpler alternative may be viable.

## Self-Update Triggers

This skill should evolve based on usage. Propose edits to this file when:

1. **Repeated workflow overrides** - If the reviewer consistently skips a step or changes the order, the workflow may be wrong
2. **Explicit feedback** - "This isn't working" or "Can we skip X?"
3. **Missing patterns** - Encountered a review scenario not covered

When proposing updates:
```
I've noticed you consistently [pattern]. Should I update the code-reviewer skill to:

[Proposed change with rationale]

This would change lines X-Y of ~/.claude/skills/code-reviewer.md
```

## Submitting Comments

Queue each finding as you discover it during batch review:

```bash
roci review finding --path "src/file.ts" --line 45 --severity important \
  --body "Description of the issue"
```

Severity mapping: blocking → `critical`, important → `important`, suggestion → `suggestion`, nitpick → `nitpick`. For questions, use `suggestion`.

After all batches are reviewed and comments approved:

1. Summarize the review:
   ```
   Review Summary:
   - 2 blocking issues
   - 1 important
   - 2 suggestions

   Ready to submit these 5 comments to the PR?
   ```

**Do not submit a review verdict (approve / request-changes) unless the reviewer explicitly asks.** Always use `--verdict comment` by default. When the reviewer wants to approve alongside comments, use `--verdict approve` instead. Offer both options:
```
Ready to submit. Post as:
a) Comments only (no verdict)
b) Approve with comments
```

2. Only after explicit "yes" / "submit" / "go ahead" (autonomous: submit directly), submit via `roci review submit`:
   ```bash
   roci review submit --repo {owner}/{repo} --pr {number} \
     --verdict comment --body "Review summary narrative here"
   ```

This handles everything atomically:
- Posts queued findings as inline PR comments (with severity badges)
- Appends a collapsible summary of all findings to the review body
- Pre-filters findings against the diff — out-of-diff findings appear in the body but not as inline comments
- Dismisses any stale CHANGES_REQUESTED reviews from you before posting
- Cleans up the `.review/findings.json` queue after submission

## Aborting Review

If the reviewer wants to stop:
- Save progress to `.review/draft-comments.json`
- They can resume later with context preserved

## Session Learnings

After submitting comments (or aborting), capture learnings in `.review/session-feedback.md`.

**If the file already exists** (i.e., this PR has been reviewed before), **append** a new session section with a horizontal rule separator — do not overwrite prior session feedback. Number the sessions sequentially (Session 1, Session 2, etc.).

**If the file does not exist**, create it with the header and first session:

```markdown
# Code Review Session Feedback - PR #{number}

---

## Session {n}

### Session Summary
- **PR:** {title}
- **Batches:** {count} ({brief description})
- **Comments submitted:** {count} ({breakdown by severity})

### What Worked Well
{List approaches that helped the review}

### Patterns Observed
{Document any repeated behaviors - investigation loops, tone adjustments, skipped comments}

### Findings Considered and Dropped
{List findings you investigated but chose not to comment on, with reasoning. This calibrates future reviews.}

### Skill Update Suggestions
{If patterns suggest the skill should change, note them here}
```

This file serves two purposes:
1. **Immediate:** Helps reviewer reflect on their review process
2. **Long-term:** Provides input for skill improvements (see Self-Update Triggers)
