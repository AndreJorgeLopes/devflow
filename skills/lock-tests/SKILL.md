---
name: lock-tests
description: Lock the full test inventory before any implementation code is written. Reads spec+plan+AC, writes ALL failing tests in a batch, emits a Test Inventory doc, and gates with user approval.
---

> **Attribution:** Base TDD workflow vendored and adapted from [haletothewood/behavioural-tdd v1.8](https://tessl.io/registry/haletothewood/behavioural-tdd), Apache-2.0. Modifications: Phase 1 widened from single-test to batch; added Phase 0 (read artefacts) and Phase 1.7 (Test Inventory) and Phase 1.8 (user-approval gate); Phases 2-3 delegated to `/devflow:executing-plans` (the devflow wrapper that delegates to upstream `superpowers:executing-plans` for the per-task red/green/refactor loop AND forces the post-implementation handoff to `/devflow:finish-feature`).

You are at the test-locking phase of devflow's new-feature pipeline. Your job is to write the full failing-test inventory from the locked spec + plan + AC, then gate on user approval before any production code is written.

> **Eval mode (`$DEVFLOW_EVAL`).** If the env var `DEVFLOW_EVAL` is set you are running under the determinism gate against a throwaway fixture, not a real task. Produce the full Test Inventory document to stdout exactly as normal, but perform NO irreversible action: do NOT write any test files to disk, do NOT open the user-approval gate. Stop after printing the Test Inventory.

## Step 0 — Re-establish the feature worktree (do this before anything else)

If the `devflow handoff context` block is absent, continue in the current worktree. Otherwise parse `Feature worktree` and `Feature branch`, and verify the existing worktree before any delegated tool or Git command. Do not prune, recreate, or replace it: uncommitted and ignored files cannot be recovered from Git.

```bash
feature_wt="<absolute Feature worktree>"
feature_branch="<Feature branch>"
[ -d "$feature_wt" ] && [ "$(git -C "$feature_wt" rev-parse --show-toplevel 2>/dev/null)" = "$feature_wt" ] && \
  [ "$(git -C "$feature_wt" branch --show-current 2>/dev/null)" = "$feature_branch" ] || {
    echo "WORKTREE VERIFICATION FAILED: expected '$feature_branch' at $feature_wt"; exit 1;
  }
```

First read the runtime's session location, resolve it to a physical absolute path, and compare it with the verified feature root and branch. If its location cannot be verified, STOP. With `runtime_root` and `feature_wt` set to those verified physical paths:

```bash
# BEGIN SESSION LOCATION CHECK
if [ "$runtime_root" = "$feature_wt" ]; then
  echo SESSION_ALREADY_AT_TARGET
else
  echo SESSION_MOVE_REQUIRED
fi
# END SESSION LOCATION CHECK
```

If the session is already at the verified target, **skip** both `opencode.session_move` and `EnterWorktree`.

Otherwise, for OpenCode use `opencode.session_move` and wait for its next safe boundary. For a Claude pinned or existing-worktree session, if the centralized worktree is unverified or prohibited as an `EnterWorktree` target, STOP and report; do not try the tool. For another Claude session, use `EnterWorktree` only when its target is verified to be permitted, and honor any approval request. If no permitted session-move mechanism is available, STOP and ask the user to start a session in the feature worktree. A shell-only `cd` is not proof that the session moved. After a move, verify the runtime working directory and branch in a separate tool call before delegation. If either differs, STOP. Use absolute paths and explicit `git -C "$feature_wt"` for Git operations. Stop if any required local input is missing.

## Phase 0 — Read artefacts

1. **Detect ticket + branch:**
   ```bash
   branch="$(git branch --show-current)"
   branch_slug="branch-$(printf '%s' "$branch" | python3 -c 'import hashlib,sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())')" || exit 1
   legacy_branch_slug="$(printf '%s' "$branch" | tr '/' '-')"
   ```
   Extract ticket ID from `$branch` (regex `[A-Z]+-[0-9]+`); if none, use `none`.

2. **Mark chapter:**
   Call `mark_chapter` with `{title: "Lock Tests — <TICKET>", summary: "Writing failing test inventory"}`.

   If `mark_chapter` is unavailable (e.g. running outside Claude Code), skip silently.

3. **Set terminal window title (CLI Claude Code only — silent no-op in Claude Desktop):**
   ```bash
   [ -t 1 ] && printf '\e]2;%s — Lock Tests\007' "<TICKET>" || true
   ```
   In Claude Desktop there is no controlling terminal — the visible phase signal comes from `mark_chapter` (step 2).

4. **Read the frozen-state file** from the previous phase:
   `.devflow/state/${branch_slug}/handoff-plan-to-lock-tests/frozen.md` (or the exact path supplied in the handoff context). For older handoffs, also check `.devflow/state/${legacy_branch_slug}/plan.md`.
   Treat its "Source-of-truth artefacts" list as the authoritative inputs. The file is local and not committed by phase-handoff. If missing, use the `devflow handoff context` block, or known spec and plan paths from the current fast-feature session. Stop if a required local input is missing.

5. **Locate inputs from the frozen-state file.** The frozen-state file's "Source-of-truth artefacts" section lists the exact paths to:
   - Spec (e.g. `docs/specs/my-feature.md`)
   - Plan (e.g. `docs/plans/2026-05-19-my-feature-plan.md`)
   - Test inventory if past lock-tests (e.g. `docs/specs/my-feature-test-inventory.md`)

   Read those exact paths — do NOT use a hardcoded `docs/specs/<feature>.md` template. The frozen-state file is the single source of truth for input locations.

   AC extraction: read the spec file's `## Acceptance Criteria` section if present. If absent, fall back to extracting behavioral assertions from `## Edge Cases` + `## Testing Strategy` + `## Implementation Plan` (which the spec template guarantees). Warn the user if the spec has no explicit AC section.

6. **Light-weight escape hatch:** estimate feature size from the plan. If the plan file is < 100 lines OR has ≤ 3 numbered tasks, AND the spec has no new AC, ask via `AskUserQuestion`:
   - Question: "This looks like a trivial change. Skip the lock-tests gate?"
   - Options: "No — keep the gate (Recommended)" / "Yes — skip"
   - Default focus: "No — keep the gate".
   - If user skips: invoke `devflow:phase-handoff --phase lock-tests --next-phase impl --no-handoff`. Then print:

   ```
   Trivial change — lock-tests gate skipped. Context is already small; no new session needed for the implementation phase. Invoke `/devflow:executing-plans` here (devflow's wrapper around the upstream executing-plans skill; the wrapper forces the post-implementation handoff to go to `/devflow:finish-feature` instead of the upstream's `finishing-a-development-branch`).
   ```

   Then exit.

7. **Check git status:**
   ```bash
   git status --porcelain
   ```
   If not clean, warn: "Uncommitted changes detected. Lock-tests works best on a clean tree." Prompt via `AskUserQuestion`:
   - Question: "Continue with dirty tree?"
   - Options: "Yes — continue" / "No — stash and retry"

## Phase 1 — RED (batch)

Constraints carried from haletothewood:

| Rule | Why |
|---|---|
| Public interface only | Tests survive internal rewrites |
| One requirement per test | Fast feedback, clear failure signal |
| No mocking private methods | Avoids coupling tests to implementation |
| No assertions on internal state | Preserves behavioral integrity |
| Shameless Green allowed in Phase 2 | Establishes feedback loop before optimizing |

Mock at **system boundaries only** — external APIs, databases, time, file system. Never mock your own classes, internal collaborators, or anything you control. Use dependency injection to make boundaries explicit and mockable.

For UI components, query by the highest-level user-facing role (`getByRole('button', { name: /submit/i })` over `getByTestId`).

**Steps:**

1. **Detect test framework** from project: look for `jest.config.*`, `vitest.config.*`, `pytest.ini`, `spec/spec_helper.rb`, etc. Match existing patterns.

2. **For each acceptance criterion**, write ONE failing test that:
   - Calls only the public interface
   - Asserts one specific output, return value, rendered element, or observable state change
   - Will fail with a CLEAR assertion error (not a compile/import error preferred, but module-not-found is acceptable for genuinely new code)

3. **Surface edge cases** the spec doesn't explicitly call out but that good judgment demands (boundary values, error cases, concurrency where relevant). For each edge case you ADD, also add a row to the Coverage map in Phase 1.7. For each candidate edge case you CONSIDERED but rejected, add a bullet to the `## Considered but not added` section with the reason for rejection.

4. **Place tests** in the canonical test directory for the framework (e.g. `__tests__/`, `spec/`, `tests/`, `*.test.ts` siblings). Follow existing project conventions.

## Phase 1.5 — Verify each test fails for the RIGHT reason

```bash
# Run the new tests (framework-specific)
# Examples:
#   jest path/to/new.test.ts
#   vitest run path/to/new.test.ts
#   pytest tests/test_new.py -v
#   bundle exec rspec spec/path/spec.rb
```

Each test MUST fail with:
- "X is not defined" / "Cannot find module" (acceptable for new code)
- OR an assertion mismatch (preferred — proves the test setup is wired)

NOT acceptable: syntax errors, fixture-loading errors, framework-misconfig errors. If you see those, fix them before proceeding.

## Phase 1.7 — Emit Test Inventory doc

Write `docs/specs/<feature>-test-inventory.md`:

```markdown
# Test Inventory: <feature>

**Generated:** <ISO-8601 timestamp>
**Ticket:** <TICKET-ID>
**Spec:** docs/specs/<feature>.md
**Plan:** docs/plans/<feature>-plan.md

## Coverage map (AC → test)

| AC | Test file | Test name | Status |
|---|---|---|---|
| AC1: <text> | path/to/file.test.ts | "<test name>" | RED |
| AC2: <text> | path/to/file.test.ts | "<test name>" | RED |
| ... | ... | ... | ... |

## Considered but not added

- **<case description>** — rationale (e.g. "out of scope per spec non-goals §X", "already covered by existing test at <path>", "deferred to follow-up ticket TICKET-Y")
- **<case description>** — rationale
- ...

## Framework
<detected framework + version + config file path>

## Verification command
```bash
<exact command to run only these tests>
```
```

## Phase 1.8 — User approval gate

Use `AskUserQuestion` with:
- Question: "Test inventory written to `docs/specs/<feature>-test-inventory.md`. N tests added, K considered-but-skipped. Approve and proceed to implementation?"
- Options:
  - "Approve & proceed (Recommended)" — proceeds to handoff
  - "Add more tests" — loops back to Phase 1 with the user's additions
  - "Discuss" — opens free-form Q&A; user re-invokes when ready

**Do NOT proceed to implementation without explicit approval.**

## Phase 2 — GREEN (delegated)

After approval, invoke `devflow:phase-handoff --phase lock-tests --next-phase impl`. The handoff preserves the local worktree and passes its paths to `/devflow:executing-plans`. Exception: when called by fast-feature, return to its Step 6 without invoking phase-handoff; fast-feature performs the single handoff. This exception never skips approval.

## Phase 3 — REFACTOR (delegated)

Handled per-task inside `/devflow:executing-plans` (the devflow wrapper, which delegates to the upstream executing-plans flow), not centrally.

## Important

- Read frozen-state file FIRST. Treat its artefacts list as the only inputs.
- Never write production code in this skill — only test code.
- Every test in Phase 1 must fail before exiting Phase 1.5.
- Phase 1.8 gate is mandatory unless the trivial-feature escape hatch (Phase 0 step 6) was taken.

$ARGUMENTS
