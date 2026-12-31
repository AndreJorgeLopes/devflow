---
name: phase-handoff
description: Use at a devflow phase boundary to hand off to a fresh Claude Desktop or OpenCode session while preserving the feature worktree.
---

You are at a phase boundary in devflow's new-feature pipeline. Capture the current state to disk, preserve the feature worktree, mark the transition in the current session, then start a new session for the next phase.

**Critical fact about `spawn_task` — the spawned session does NOT land on this branch.** `spawn_task` ALWAYS forks a *fresh throwaway worktree off the default branch*; there is no parameter to pin it to an existing worktree or branch. So the new session starts cold, in the wrong worktree, on the wrong branch. Two consequences drive this skill's design:

1. **The prompt must be fully self-contained AND tell the new session to re-establish the feature worktree as its very first action.** Every wrapper it can land in (`writing-plans`, `lock-tests`, `executing-plans`) has a matching **Step 0 — Re-establish the feature worktree** that consumes the machine-readable `devflow handoff context` block this prompt provides.
2. **Local files must survive.** The existing worktree carries the spec, plan, inventory, and possibly uncommitted test files. Do not remove it or assume the branch contains these files. A missing worktree is a blocker, not permission to recreate it and lose uncommitted work. This currently also blocks the former automatic committed-artefact recovery in Claude phases; do not silently claim that recovery is preserved. A recovery design needs a separate decision that proves all required local and ignored inputs are durable.

When Claude Desktop's spawn tool is unavailable and the current runtime is OpenCode, create the new session at the existing worktree via the OpenCode API in step 12. Do not assume the Claude Desktop worktree behavior applies to OpenCode.

**Arguments expected (parse `$ARGUMENTS`):**
- `--phase <current-phase>` (required): one of `spec`, `plan`, `lock-tests`
- `--next-phase <next>` (required): one of `plan`, `lock-tests`, `impl`
- `--no-handoff` (optional): skip everything, return immediately (escape hatch)
- `--unattended` (optional): skip only this skill's step 10 gate when higher-priority instructions permit it. It never overrides other approval requirements.

If `--no-handoff` is present, print "phase-handoff skipped" and exit.

## Steps

1. **Detect context:**
   ```bash
   branch="$(git branch --show-current)"
   worktree_root="$(git rev-parse --show-toplevel)"
   # Main clone root (shared object DB). git-common-dir points at the ONE real .git even from a
   # linked worktree; its parent identifies the main clone for the handoff context.
   main_repo="$(cd "$(dirname "$(git rev-parse --git-common-dir)")" && pwd)"
   # BEGIN BRANCH STATE ID
   branch_slug="branch-$(printf '%s' "$branch" | python3 -c 'import hashlib,sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())')" || exit 1
   # END BRANCH STATE ID
   legacy_branch_slug="$(printf '%s' "$branch" | tr '/' '-')"
   ```
   Extract ticket ID from `$branch` (regex `[A-Z]+-[0-9]+`); if none, identify the task by its branch slug. Never fabricate a ticket ID.

   > **You must be in the feature worktree when this skill runs.** If `$branch` is the default branch, empty, or otherwise not the feature branch you expect, STOP.

2. **Compute target paths:**
   - State dir: `<worktree-root>/.devflow/state/${branch_slug}/`
   - State file: `<state-dir>/handoff-<current-phase>-to-<next-phase>/frozen.md`
   - Source-of-truth artefacts (paths exist if their phase ran). Scan BOTH locations below and use whichever exists; prefer `docs/superpowers/` if both exist (superpowers default since v5.x):
     - Spec: `docs/superpowers/specs/<feature>.md` OR `docs/specs/<feature>.md`
     - Plan: `docs/superpowers/plans/<feature>.md` OR `docs/plans/<feature>-plan.md` OR `docs/plans/YYYY-MM-DD-<feature>-plan.md`
     - Test inventory: `docs/superpowers/specs/<feature>-test-inventory.md` OR `docs/specs/<feature>-test-inventory.md`

3. **Prepare, but do not write, state.** Locate `handoff-state.py` in the loaded `skills/phase-handoff/` bundle. For a plugin command, use `${CLAUDE_PLUGIN_ROOT}/skills/phase-handoff/handoff-state.py`, not the generated `commands/` directory. For a source or CLI install, use the corresponding `skills/phase-handoff/` directory. Set `state_tool` to its absolute path and `frozen_text` to the filled template below. Do not create or modify any state file before the runtime preflight and handoff gate succeed. Python 3 is required; if the helper is unavailable, stop.

4. **Prepare the frozen-state content** for the new handoff-owned `frozen.md`:

   ```markdown
   # Phase Handoff: <current-phase> → <next-phase>

   **Ticket:** <TICKET-ID or "none">
   **Branch:** <branch-name>
   **Worktree:** <absolute-path>
   **Completed phase:** <current-phase> at <ISO-8601 timestamp>
   **Next phase:** <next-phase>

   ## Source-of-truth artefacts (read these, ignore prior session context)
   - Spec: <worktree-relative path, or "not yet produced">
   - Plan: <worktree-relative path, or "not yet produced">
   - Test inventory: <worktree-relative path, or "not yet produced">

   ## Locked decisions (one-line each)
   - <decision 1>
   - <decision 2>

   ## Open questions for next phase
   - <question 1 or "none">

   ## Todo state at handoff
   <task list snapshot from TaskList tool, or "no tasks tracked">
   ```

   Do not append to or overwrite an existing user file. The helper creates the new frozen file exclusively after preflight and reservation.

4b. **Preserve the worktree.** Do not stage or commit any files for handoff. Respect repository and user policies on local docs. Keep the index and all existing changes intact. Record the paths of the uncommitted test files as well as the docs in the handoff prompt; the next session reads them in this same worktree. Tell the user not to remove the worktree while the handoff is in use. No automatic `git show` recovery can restore uncommitted or ignored files; if the worktree is missing, stop and report the loss of local inputs.

5. **Mark chapter in the CURRENT session** (Claude Code). Map `<current-phase>` to a human-readable chapter title to mark the phase you are LEAVING:

   | `<current-phase>` | Chapter title for the current session |
   |---|---|
   | `spec` | `Spec complete` |
   | `plan` | `Plan complete` |
   | `lock-tests` | `Lock Tests complete` |

   Call `mark_chapter` with `{title: "<mapped-title> — <TICKET>", summary: "Handing off to <next-phase> phase"}`.

   If `mark_chapter` is unavailable (e.g. running outside Claude Code), skip silently.

6. **Set terminal window title for the CURRENT session (CLI Claude Code only — silent no-op in Claude Desktop):**

   ```bash
   [ -t 1 ] && printf '\e]2;%s — %s\007' "<TICKET>" "<current-phase mapped title>" || true
   ```

   In Claude Desktop there is no controlling terminal (stdout is captured by the harness, `/dev/tty` is unavailable), so the escape would never reach a window manager. The visible phase signal in Claude Desktop comes from `mark_chapter` + the spawned-session sidebar entry (step 9).

7. **Resolve next-phase metadata.** Map `<next-phase>` to its display label and invocation form:

   | `<next-phase>` | Display label (for spawn_task title) | Skill invocation in the new session |
   |---|---|---|
   | `plan` | `Plan` | `/devflow:writing-plans` |
   | `lock-tests` | `Lock Tests` | `/devflow:lock-tests` |
   | `impl` | `Implementation` | `/devflow:executing-plans` |

   **Why every entry uses a `/devflow:` wrapper:** devflow's policy is that no skill in the pipeline ever invokes an upstream skill directly — all calls go through a devflow wrapper. `/devflow:executing-plans` is the wrapper for the upstream executing-plans skill; it delegates the per-task red-green-refactor loop to the upstream flow AND intercepts the terminal handoff so it goes to `/devflow:finish-feature` instead of the upstream default. If the wrapper is missing on a given install, the user can fall back to invoking the upstream skill directly — but the wrapper is the canonical entry point.

8. **Detect MR/PR number for the current branch.** Optional — included in the spawned-session title when available:

   ```bash
   # Pick CLI by git remote — prefer gh if remote is github.com, glab if gitlab. Try both as fallback.
   if git remote -v | grep -q "github.com"; then
     mr_num="$(gh pr list --head "$branch" --json number -q '.[0].number' 2>/dev/null)"
     [ -z "$mr_num" ] && mr_num="$(glab mr list --source-branch "$branch" --output json 2>/dev/null | jq -r '.[0].iid // empty' 2>/dev/null)"
   else
     mr_num="$(glab mr list --source-branch "$branch" --output json 2>/dev/null | jq -r '.[0].iid // empty' 2>/dev/null)"
     [ -z "$mr_num" ] && mr_num="$(gh pr list --head "$branch" --json number -q '.[0].number' 2>/dev/null)"
   fi
   ```

   If neither CLI returns a number, `mr_num` stays empty — the title just omits the `[MR#N]` slot.

9. **Build the spawn_task parameters.** Required fields:

   - `title`: deterministic format `[<TICKET>] [MR#<N>] <next-phase-label>`. Examples:
     - With MR: `[MES-4282] [MR#29] Implementation`
     - Without MR: `[MES-4282] Lock Tests`
     - Ticketless flow: `[<branch-slug>] Plan`. Shorten the slug if needed; do not invent a ticket.

     If `<mr_num>` is empty, OMIT the `[MR#…]` slot entirely (do NOT emit `[MR#]` with no number). Title must be ≤60 chars — the format above stays well within the budget for typical ticket/MR sizes.

   - `tldr`: 1-2 sentence tooltip. Format: `Continue <feature-area-from-branch>: <next-phase-label> phase. Reads <frozen-state-relpath> + <N> artefact path(s).` Keep under 200 chars.

   - `prompt`: self-contained initial message for the new session. The new session has ZERO conversational memory; the prompt must include everything it needs.

     **The FIRST LINE must be the next-phase slash command** for Claude Desktop. For OpenCode, the API sends text, not a slash-command event: also explicitly instruct the agent to invoke the corresponding devflow skill with its Skill tool. If that skill is unavailable, stop and report instead of improvising.

     **The prompt must be self-contained.** Include the verified branch and absolute worktree, task brief or ticket, artefact paths, locked decisions, open questions, and the paths of all locked tests, including uncommitted test files. Keep the worktree in place. If the worktree or any required local input is missing, the new session must STOP rather than reconstructing a clean checkout or assuming `git show` contains uncommitted changes.

     ```
     <invocation slash command from step 7's table>

     Invoke the <next-phase devflow skill> with the Skill tool, then continue <ticket or task brief> at <next-phase-label>. If the skill is unavailable, stop and report. Verify the feature worktree and branch below before reading or changing files. Do not recreate a missing worktree or replace local inputs. Stop and report if any required input is missing.

     --- devflow handoff context (authoritative; ignore prior-session assumptions) ---
     Ticket: <ticket ID or none>
     Feature branch: <branch-name>
     Feature worktree: <absolute-worktree-root>
     Main repo (shared .git): <main-repo-root>
     <If mr_num: MR/PR: #<mr_num>>
     Spec: <relative path or not yet produced>
     Plan: <relative path or not yet produced>
     Test inventory: <relative path or not yet produced>
     Locked test files: <relative paths including uncommitted files>
     Frozen state: .devflow/state/<branch_slug>/handoff-<current-phase>-to-<next-phase>/frozen.md
     Locked decisions: <decisions>
     Open questions: <questions or none>
     --- end devflow handoff context ---

     Preserve all existing staged, unstaged, untracked, and ignored files. Follow the required approval gates and repository policies.
     ```

     For Claude Desktop, verify that a spawned session can enter the existing feature worktree before spawning; stop if that is unverified or prohibited. For OpenCode, create it in the feature worktree and still verify the branch. In both cases the local files, not an assumed commit, are the inputs.

10. **Preflight, then handoff gate (`AskUserQuestion`).** If the selected runtime is OpenCode, run only the read-only `OPENCODE PREFLIGHT` block from step 12 first. If it fails, stop without creating state or asking a handoff question. After any required approval, run the complete step 12 block, which repeats preflight before reservation so changed settings cannot be missed. Skip the question only when `--unattended` was passed AND no higher-priority instruction requires this confirmation. Otherwise ask the user:

    - Question: `Phase \`<current-phase>\` complete. Spawn a new session for the \`<next-phase>\` phase? Title will be: \`<computed-title>\``
    - Header: `Handoff`
    - Single-select. Options:
      - Label: `Spawn new session (Recommended)` — Description: `Creates a fresh session using the available runtime with the title above.`
      - Label: `Stay in this session` — Description: `Skip the spawn. Risk: stale <current-phase> context biases the next phase. Re-invoke phase-handoff later if you change your mind.`

    If user picks `Stay in this session`: print `Phase-handoff completed but new-session NOT spawned. Re-invoke phase-handoff later to spawn when ready.` and exit.

    If user picks `Spawn new session`: continue to step 11.

11. **Check the target and reserve only after preflight.** If Claude Desktop may pin the new session to its throwaway worktree, verify that runtime permits entering the exact feature worktree. If a centralized target is unverified or prohibited, STOP without reserving or spawning. Do not substitute OpenCode without an explicit user decision. For OpenCode, run its read-only preflight in step 12 before creating any state.

    Before either runtime reserves, check the old `<worktree-root>/.devflow/state/<legacy_branch_slug>/handoff-<current-phase>-to-<next-phase>` path too. If it exists or is a symlink, STOP and ask for a decision rather than spawning a duplicate. The OpenCode block repeats this check.

    The state helper creates a private transition record without following symlinks. Reservation returns an owner token to this session only. The helper checks that token and atomically claims dispatch exactly once. Never expose the token in the handoff prompt or event log. If any reservation, freeze, or claim fails, STOP; do not dispatch. On re-entry, inspect the existing record and any named session, then stop for an explicit user decision. Never overwrite, delete, or reuse an existing record automatically, even after a lost response.

12. **Start and monitor the new session.**

    - If `mcp__ccd_session__spawn_task` is available and the target was verified in step 11, reserve, freeze and claim with `handoff-state.py` using the same commands as the OpenCode block below. Then record `spawn-dispatching: claude` with its `event` action and call the tool with `title`, `tldr`, and `prompt` from step 9. Record a returned session ID immediately using `event` and the owner token. If a helper operation or the response fails, stop; keep the record and report an unknown outcome if the call was dispatched. Only report a spawn after success. Do not assume a centralized worktree move is supported.
    - Otherwise, if this is OpenCode and `opencode api` is available, use the running OpenCode service. Read the parent session first. If its session-level permissions are absent or null, effective permissions are unverified: STOP before creating a session. Resolve absent agent or model-variant fields from the current running assistant turn, only if its settings match every specified parent field; otherwise stop. Create a fresh session at the **absolute existing feature worktree**, then send the full step 9 prompt. Use JSON encoding, not shell interpolation into JSON:

      ```bash
      # title, worktree_root, prompt, branch_slug, legacy_branch_slug, current_phase, next_phase, state_tool, and frozen_text are the actual values from the prior steps.
      # BEGIN OPENCODE PREFLIGHT
      parent_id="${OPENCODE_SESSION_ID:-}"
      [ -n "$parent_id" ] || { echo "Handoff blocked: current OpenCode session ID is unavailable." >&2; exit 1; }
      parent="$(opencode api get "/api/session/$parent_id")" || {
        echo "Handoff blocked: parent settings unavailable." >&2; exit 1;
      }
      printf '%s' "$parent" | jq -e --arg id "$parent_id" \
        '.data.id == $id and (.data.projectID | type == "string") and ((.data.agent | type) == "string" or .data.agent == null) and
         ((.data.model == null) or ((.data.model.id | type) == "string" and (.data.model.providerID | type) == "string")) and
         ((.data.model.variant | type) == "string" or .data.model.variant == null) and
         ((.data.permissions | type) == "array" or .data.permissions == null)' >/dev/null || {
        echo "Handoff blocked: cannot verify parent agent, model, variant, and permissions before starting." >&2; exit 1;
      }
      if printf '%s' "$parent" | jq -e '.data.permissions == null' >/dev/null; then
        echo "Handoff blocked: effective permissions are unverified; do not start a session." >&2; exit 1
      fi
      if ! printf '%s' "$parent" | jq -e '.data.agent != null and .data.model != null and .data.model.variant != null' >/dev/null; then
        active_parent="$(opencode api get /api/session/active)" || { echo "Handoff blocked: effective settings unavailable." >&2; exit 1; }
        printf '%s' "$active_parent" | jq -e --arg id "$parent_id" '.data[$id].type == "running"' >/dev/null || {
          echo "Handoff blocked: effective settings unavailable for an inactive parent." >&2; exit 1;
        }
        # The current running session's latest assistant turn, not a guessed default.
        latest="$(opencode api get "/api/session/$parent_id/message?type=assistant&order=desc&limit=1")" || {
          echo "Handoff blocked: effective settings unavailable." >&2; exit 1;
        }
        parent="$(jq -ne --argjson p "$parent" --argjson m "$latest" '
          ($m.data[0] // {}) as $turn |
          if ($turn.type == "assistant" and ($turn.agent | type) == "string" and
              ($turn.model.id | type) == "string" and ($turn.model.providerID | type) == "string" and
              (($turn.model.variant | type) == "string" or $turn.model.variant == null) and
              ($p.data.agent == null or $p.data.agent == $turn.agent) and
              ($p.data.model == null or ($p.data.model.id == $turn.model.id and $p.data.model.providerID == $turn.model.providerID)) and
              ($p.data.model.variant == null or $turn.model.variant == null or $p.data.model.variant == $turn.model.variant))
          then $p | .data.agent = $turn.agent |
            .data.model = (if $p.data.model == null then $turn.model
                           elif $p.data.model.variant != null or $turn.model.variant == null then $p.data.model
                           else $p.data.model + {variant:$turn.model.variant} end)
          else empty end')" || {
          echo "Handoff blocked: effective settings unavailable or inconsistent." >&2; exit 1;
        }
      fi
      # END OPENCODE PREFLIGHT
      [ -n "$branch_slug" ] && [ -n "$legacy_branch_slug" ] || { echo "Handoff blocked: branch state IDs unavailable." >&2; exit 1; }
      legacy_record="$worktree_root/.devflow/state/$legacy_branch_slug/handoff-${current_phase}-to-${next_phase}"
      if [ -e "$legacy_record" ] || [ -L "$legacy_record" ]; then
        echo "Handoff blocked: previous legacy handoff exists at $legacy_record; inspect it and ask the user for a decision." >&2; exit 1
      fi
      owner_token="$(python3 "$state_tool" reserve "$worktree_root" "$branch_slug" "$current_phase" "$next_phase")" || {
        echo "Handoff blocked: reservation exists or is unsafe. Inspect it and ask the user for a decision." >&2; exit 1;
      }
      printf '%s' "$frozen_text" | HANDOFF_OWNER_TOKEN="$owner_token" python3 "$state_tool" freeze "$worktree_root" "$branch_slug" "$current_phase" "$next_phase" || exit 1
      HANDOFF_OWNER_TOKEN="$owner_token" python3 "$state_tool" claim "$worktree_root" "$branch_slug" "$current_phase" "$next_phase" || exit 1
      create_body="$(printf '%s' "$parent" | jq --arg title "$title" --arg directory "$worktree_root" \
        '{title:$title, location:{directory:$directory}, agent:.data.agent, model:.data.model, permissions:.data.permissions}')"
      HANDOFF_OWNER_TOKEN="$owner_token" python3 "$state_tool" event "$worktree_root" "$branch_slug" "$current_phase" "$next_phase" 'create-dispatching: opencode' || exit 1
      created="$(opencode api post /api/session --data "$create_body")" || {
        echo "Handoff failed: OpenCode session creation failed; its outcome may be unknown." >&2; exit 1;
      }
      session_id="$(printf '%s' "$created" | jq -er '.data.id | select(type == "string" and startswith("ses_"))')" || {
        echo "Handoff failed: no OpenCode session ID returned; creation outcome may be unknown." >&2; exit 1;
      }
      HANDOFF_OWNER_TOKEN="$owner_token" python3 "$state_tool" event "$worktree_root" "$branch_slug" "$current_phase" "$next_phase" "session-id: $session_id" || { echo "Handoff blocked: cannot record session $session_id; outcome is unknown." >&2; exit 1; }
      child="$(opencode api get "/api/session/$session_id")" || {
        echo "Handoff blocked: cannot verify child $session_id settings." >&2; exit 1;
      }
      jq -ne --argjson parent "$parent" --argjson child "$child" --arg dir "$worktree_root" \
        '$child.data.location.directory == $dir and $child.data.projectID == $parent.data.projectID and $child.data.agent == $parent.data.agent and
         $child.data.model == $parent.data.model and $child.data.permissions == $parent.data.permissions' >/dev/null || {
        echo "Handoff blocked: child $session_id settings differ from parent." >&2; exit 1;
      }
      prompt_body="$(jq -n --arg text "$prompt" '{text:$text}')"
      HANDOFF_OWNER_TOKEN="$owner_token" python3 "$state_tool" event "$worktree_root" "$branch_slug" "$current_phase" "$next_phase" "prompt-dispatching: $session_id" || exit 1
      if ! admitted="$(opencode api post "/api/session/$session_id/prompt" --data "$prompt_body")" ||
         ! printf '%s' "$admitted" | jq -e --arg id "$session_id" \
           '.data.id and (.data.sessionID == $id)' >/dev/null; then
        echo "Handoff prompt admission is UNKNOWN for $session_id; inspect inbox, messages, and active status before any retry." >&2
        opencode api get "/api/session/$session_id/inbox" || true
        opencode api get /api/session/active || true
        cursor=""; pages=0
        while :; do
          if [ -z "$cursor" ]; then
            page="$(opencode api get "/api/session/$session_id/message?limit=100&order=asc")" || break
          else
            page="$(opencode api get "/api/session/$session_id/message?limit=100&cursor=$(jq -rn --arg c "$cursor" '$c | @uri')")" || break
          fi
          printf '%s' "$page" | jq -c '.data[] | {id,type,completed:(.time.completed != null),finish:(.finish // null),tools:[(.content // [])[] | select(.type == "tool") | {id,status:.state.status}]}' || break
          next="$(printf '%s' "$page" | jq -r '.cursor.next // empty')" || break
          pages=$((pages + 1))
          [ -z "$next" ] && break
          [ "$next" != "$cursor" ] && [ "$pages" -lt 100 ] || break
          cursor="$next"
        done
        exit 1
      fi
      HANDOFF_OWNER_TOKEN="$owner_token" python3 "$state_tool" event "$worktree_root" "$branch_slug" "$current_phase" "$next_phase" "prompt-admitted: $(printf '%s' "$admitted" | jq -r '.data.id')" || { echo "Handoff blocked: cannot record prompt receipt for $session_id; outcome is unknown." >&2; exit 1; }
      unset owner_token
      ```

      Only now report the session ID, title, confirmed prompt admission, and that the child matched the parent's session-level settings. Effective server or project policy is not proven by these fields. Admission schedules execution; it does not prove completion.

      **Monitor until a terminal state or a human gate, with a finite deadline.** For up to 10 minutes, repeat every 5 seconds: GET `/api/session/active`, `/api/session/$session_id`, `/api/session/$session_id/permission`, `/api/session/$session_id/form`, and `/api/session/$session_id/message`. Follow every message `cursor.next` page using the API's `cursor` query parameter; do not combine `order` with a cursor. Emit only sanitized status when a message changes; never print raw reasoning, text, or tool content. Report a pending permission or form by ID and tell the user to inspect and answer it in OpenCode. Report `succeeded`, `failed`, or `interrupted` only from the session outcome or clear terminal message; inactive alone is not proof of completion. If an API read fails, stop and report monitoring as unknown. If the deadline expires, report the last observed state and the session ID as a monitoring blocker, not success. Never open a desktop window.

      ```bash
      # BEGIN EXECUTABLE MONITOR
      deadline=$(( $(date +%s) + 600 ))
      finished=0
      seen_status='{}'
      while [ "$(date +%s)" -lt "$deadline" ]; do
        active="$(opencode api get /api/session/active)" || { echo "Monitoring unknown: active request failed" >&2; exit 1; }
        info="$(opencode api get "/api/session/$session_id")" || { echo "Monitoring unknown: session request failed" >&2; exit 1; }
        perms="$(opencode api get "/api/session/$session_id/permission")" || { echo "Monitoring unknown: permission request failed" >&2; exit 1; }
        forms="$(opencode api get "/api/session/$session_id/form")" || { echo "Monitoring unknown: form request failed" >&2; exit 1; }
        inbox="$(opencode api get "/api/session/$session_id/inbox")" || { echo "Monitoring unknown: inbox request failed" >&2; exit 1; }
        printf '%s' "$active" | jq -e '.data | type == "object"' >/dev/null && \
          printf '%s' "$info" | jq -e --arg id "$session_id" '.data.id == $id' >/dev/null && \
          printf '%s' "$perms" | jq -e '.data | type == "array"' >/dev/null && \
          printf '%s' "$forms" | jq -e '.data | type == "array"' >/dev/null && \
          printf '%s' "$inbox" | jq -e '.data | type == "array"' >/dev/null || {
            echo "Monitoring unknown: invalid response" >&2; exit 1;
          }
        cursor=""; pages=0
        while :; do
          if [ -z "$cursor" ]; then
            page="$(opencode api get "/api/session/$session_id/message?limit=100&order=asc")" || { echo "Monitoring unknown: messages request failed" >&2; exit 1; }
          else
            page="$(opencode api get "/api/session/$session_id/message?limit=100&cursor=$(jq -rn --arg c "$cursor" '$c | @uri')")" || { echo "Monitoring unknown: messages request failed" >&2; exit 1; }
          fi
          printf '%s' "$page" | jq -e '.data | type == "array"' >/dev/null || { echo "Monitoring unknown: invalid messages" >&2; exit 1; }
          messages="$(printf '%s' "$page" | jq -c '.data[]')" || exit 1
          while IFS= read -r message; do
            [ -n "$message" ] || continue
            message_id="$(printf '%s' "$message" | jq -er '.id | select(type == "string" and test("^[A-Za-z0-9_-]+$"))')" || { echo "Monitoring unknown: invalid message ID" >&2; exit 1; }
            message_status="$(printf '%s' "$message" | jq -c '{id,type,completed:(.time.completed != null),finish:(.finish // null),tools:[(.content // [])[] | select(.type == "tool") | {id,status:.state.status}]}')" || exit 1
            revision="$(printf '%s' "$message" | jq -cS . | python3 -c 'import hashlib,sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())')" || exit 1
            previous="$(printf '%s' "$seen_status" | jq -r --arg id "$message_id" '.[$id] // empty')" || exit 1
            if [ "$revision" != "$previous" ]; then
              printf '%s\n' "$message_status"
              seen_status="$(printf '%s' "$seen_status" | jq -c --arg id "$message_id" --arg revision "$revision" '.[$id] = $revision')" || exit 1
            fi
          done <<< "$messages"
          next="$(printf '%s' "$page" | jq -r '.cursor.next // empty')" || exit 1
          pages=$((pages + 1))
          [ -z "$next" ] && break
          [ "$next" != "$cursor" ] && [ "$pages" -lt 100 ] || { echo "Monitoring unknown: invalid pagination" >&2; exit 1; }
          cursor="$next"
        done
        if printf '%s' "$perms" | jq -e '.data | type == "array" and length > 0' >/dev/null; then
          printf 'Waiting for permission: %s\n' "$(printf '%s' "$perms" | jq -c '[.data[] | {id,action}]')"; finished=1; break
        fi
        if printf '%s' "$forms" | jq -e '.data | type == "array" and length > 0' >/dev/null; then
          printf 'Waiting for user input: %s\n' "$(printf '%s' "$forms" | jq -c '[.data[] | {id}]')"; finished=1; break
        fi
        running="$(printf '%s' "$active" | jq -r --arg id "$session_id" '.data[$id].type // empty')"
        outcome="$(printf '%s' "$info" | jq -r '.data.outcome // empty')"
        queued="$(printf '%s' "$inbox" | jq -r '.data | length')"
        if [ -z "$running" ] && [ "$queued" = 0 ]; then
          case "$outcome" in succeeded|failed|interrupted) echo "Session $session_id: $outcome"; finished=1; break ;; esac
        fi
        echo "Session $session_id: running or awaiting a confirmed state"
        sleep 5
      done
      if [ "$finished" != 1 ]; then
        echo "Monitoring deadline reached for $session_id; last state is unconfirmed." >&2; exit 1
      fi
      # END EXECUTABLE MONITOR
      ```

    - If neither path is available, or either API call fails, report that the handoff did not complete. Keep the current worktree and all files intact. If a session was created but prompt response failed, admission is UNKNOWN. Inspect its `/inbox`, paginated messages, and active status before any retry. Report its ID and uncertainty; do not claim it is running or create another session automatically.

## Important

- The frozen state and all local artefacts remain in the existing feature worktree. No staging, commit, push, stash, or clean is part of this skill.
- Verify the intended non-default branch before handing off. Preserve local test files and do not remove the worktree.
- Re-entry never appends to or overwrites existing state. `--no-handoff` does nothing.
- The current session remains open. Claude Desktop may create an extra throwaway worktree; never remove an active or dirty worktree automatically.
- All next phases use the `/devflow:` wrapper shown in step 7. The OpenCode prompt is sent as text; do not assume Claude Desktop sidebar or group behavior.

$ARGUMENTS
