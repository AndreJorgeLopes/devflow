---
name: writing-plans
description: Extends superpowers:writing-plans with devflow's phase-handoff at the end.
---

This skill extends `superpowers:writing-plans`. Follow the superpowers skill completely.
When the following events occur, apply these additions:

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

## Before: First action of the skill

1. Detect ticket ID from current branch name (regex `[A-Z]+-[0-9]+`); if none, use `none`.
2. Call `mark_chapter` with `{title: "Plan — <TICKET>", summary: "Writing implementation plan"}`.
   If `mark_chapter` is unavailable (e.g. running outside Claude Code), skip silently.
3. Set terminal window title (CLI Claude Code only — silent no-op in Claude Desktop):
   ```bash
   [ -t 1 ] && printf '\e]2;%s — Plan\007' "<TICKET>" || true
   ```
   In Claude Desktop there is no controlling terminal — the visible phase signal comes from `mark_chapter` (step 2).

## After: Plan saved to disk

Invoke `devflow:phase-handoff` with arguments `--phase plan --next-phase lock-tests`.
The phase-handoff skill writes the local frozen-state file, preserves the worktree, runs any required approval gate, and starts a new session via the available runtime. Do NOT auto-invoke
`devflow:lock-tests` from here — the next phase must start in a fresh spawned session,
not in this one.

$ARGUMENTS
