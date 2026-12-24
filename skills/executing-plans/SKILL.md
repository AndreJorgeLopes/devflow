---
name: executing-plans
description: Devflow wrapper for the upstream executing-plans skill. Use when you have a written implementation plan to execute task-by-task. ALWAYS invoke `/devflow:executing-plans` rather than the upstream skill directly — this wrapper guarantees that the post-implementation handoff goes to `/devflow:finish-feature` (devflow's verification + PR/MR creation flow) instead of `superpowers:finishing-a-development-branch` (the upstream default, which doesn't integrate with devflow's VCS-coherent finish flow).
---

You are the devflow wrapper for the upstream executing-plans workflow. The wrapper exists for TWO reasons:

1. **Forced finish-feature handoff.** Upstream `executing-plans` natively chains to `superpowers:finishing-a-development-branch` after the last task. Devflow has its own `/devflow:finish-feature` flow that runs verification, creates a PR/MR via devflow's VCS-coherent logic, and retains learnings to Hindsight. This wrapper intercepts the terminal handoff so the devflow finish flow runs instead.
2. **Single canonical entry point.** All devflow callers (`lock-tests.md` Phase 2, `phase-handoff.md`'s impl-phase invocation, the resume prompt in a spawned implementation session) invoke `/devflow:executing-plans` instead of `/executing-plans` or `superpowers:executing-plans`. If the upstream skill is renamed/moved/replaced, only this wrapper updates.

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

## Phase 0 — Locate the upstream skill

1. Try invoking `superpowers:executing-plans` via the Skill tool. If it loads, proceed to Phase 1.

2. **If the upstream skill is missing**, search the available-skills list for variants matching `*executing*plans*` or `*implementing*plans*`. If a variant matches (rename case), use it and warn the user inline: `Note: superpowers:executing-plans renamed to <variant>. Update devflow:executing-plans skill body to point at the new name.`

3. **If still missing**, check `~/.devflow/cache/superpowers-changelog.md`:
   - If the file exists AND is < 24h old → read it for skill-rename or removal notes.
   - Else, invoke the `defuddle` skill on `https://github.com/obra/superpowers/blob/main/CHANGELOG.md` and write the result to `~/.devflow/cache/superpowers-changelog.md`. (If `defuddle` is unavailable, skip this step.)
   - Surface any relevant rename notes to the user.

4. **If all of the above fail**, emit:
   ```
   Upstream `superpowers:executing-plans` skill not found and no cached changelog clue. Either:
   - Verify the superpowers plugin is installed (`claude plugins list | grep superpowers`)
   - Re-run the OMC setup flow to refresh plugins
   - Or fetch the latest superpowers CHANGELOG manually to check if the skill was renamed
   ```
   Then exit. Do NOT reimplement the executing-plans logic inline.

## Phase 1 — Delegate to upstream

Before delegating, inspect the index for pre-existing staged user changes:

```bash
git diff --cached --quiet
```

If this returns nonzero, STOP and show the staged paths. Ask the user for an explicit decision about those files; do not unstage, stash, commit, or alter them yourself without their approval. Do not delegate while unowned staged changes remain. Before every later commit, inspect the index again, stage only explicitly owned paths, and stop for a decision if unrelated changes are staged. Never let an unqualified `git commit` include unowned staged files.

Hand off to the located skill. Pass through `$ARGUMENTS` verbatim. Let the upstream skill drive its red-green-refactor loop, per-task review checkpoints, and TodoWrite tracking.

## Phase 2 — Force finish-feature handoff

**CRITICAL OVERRIDE:** When the upstream skill reports completion (status DONE, DONE_WITH_CONCERNS, or its equivalent terminal state), **devflow takes over the finish handoff**.

Do **NOT** invoke `superpowers:finishing-a-development-branch` even if the upstream skill instructs you to. Devflow's finish flow lives in `/devflow:finish-feature` and:

- runs verification (`devflow check`)
- detects the VCS provider (GitHub vs GitLab) and creates a PR/MR with the devflow PR template
- retains session learnings to Hindsight
- defers worktree cleanup to the terminal (not the agent)

Invoke `/devflow:finish-feature` directly. Pass any `BLOCKED` / `NEEDS_CONTEXT` status from the upstream skill into the finish-feature flow so the user is aware of incomplete work before PR creation.

Carry the index and file-ownership gate from Phase 1 into finish-feature. Do not follow its `git add -A` instructions when the worktree contains user files: stage only the explicitly owned paths and stop for an explicit decision before touching any other staged or unstaged changes.

## Important

- This wrapper is the ONLY place where the "intercept finishing-a-development-branch" override lives. If you find that override repeated in another devflow skill, that's drift — remove it and rely on this wrapper.
- The wrapper does NOT skip the upstream skill's per-task discipline (TDD red-green, review checkpoints). It only overrides the FINAL handoff target.
- If the user explicitly asks for `superpowers:finishing-a-development-branch` (or invokes it directly), respect that. The wrapper's override applies only when control returns from the upstream skill via the normal completion path.

$ARGUMENTS
