#!/usr/bin/env bats

setup() {
  REPO="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  FAST="$REPO/skills/fast-feature/SKILL.md"
  HANDOFF="$REPO/skills/phase-handoff/SKILL.md"
}

@test "fast-feature accepts a ticketless brief in a verified feature worktree" {
  grep -q 'ticketless task brief' "$FAST"
  grep -q 'do not invent a ticket' "$FAST"
  grep -q 'git worktree list --porcelain' "$FAST"
}

@test "fast-feature keeps reviewer and mandatory human approval gates" {
  grep -q 'independent reviewer' "$FAST"
  grep -q 'explicit human approval' "$FAST"
  grep -q 'dirty tree' "$FAST"
}

@test "handoff uses the OpenCode session API and checks prompt admission" {
  grep -q 'opencode api post /api/session ' "$HANDOFF"
  grep -q '/api/session/\$session_id/prompt' "$HANDOFF"
  grep -q '/api/session/active' "$HANDOFF"
  grep -q 'prompt admission' "$HANDOFF"
}

@test "handoff preserves staged and uncommitted work without committing docs" {
  grep -q 'Do not stage or commit' "$HANDOFF"
  grep -q 'uncommitted test' "$HANDOFF"
  if grep -q 'git commit --no-verify' "$HANDOFF"; then return 1; fi
  if grep -q 'git add "\$a"' "$HANDOFF"; then return 1; fi
}

@test "fast-feature suppresses the lock-tests terminal handoff after its approval" {
  grep -q 'suppress lock-tests Phase 2' "$FAST"
}

@test "ticketless mode checks the exact requested worktree and moves the session" {
  grep -q 'user-supplied worktree' "$FAST"
  grep -q 'opencode.session_move' "$FAST"
}

@test "already verified target does not request a session move" {
  for name in fast-feature writing-plans lock-tests executing-plans; do
    grep -q 'already at the verified target' "$REPO/skills/$name/SKILL.md"
  done
  grep -q '# BEGIN SESSION LOCATION CHECK' "$REPO/skills/executing-plans/SKILL.md"
}

@test "location check selects no-op for the current worktree and move for another" {
  local script="$BATS_TEST_TMPDIR/location.sh"
  awk '/# BEGIN SESSION LOCATION CHECK/{found=1} found {print} /# END SESSION LOCATION CHECK/{exit}' "$REPO/skills/executing-plans/SKILL.md" > "$script"
  grep -q 'SESSION_ALREADY_AT_TARGET' "$script"
  run env runtime_root=/same feature_wt=/same bash "$script"
  [ "$status" -eq 0 ]
  [ "$output" = SESSION_ALREADY_AT_TARGET ]
  run env runtime_root=/different feature_wt=/same bash "$script"
  [ "$status" -eq 0 ]
  [ "$output" = SESSION_MOVE_REQUIRED ]
}

@test "Claude pinned worktrees do not assume centralized target is enterable" {
  grep -q 'centralized worktree is unverified' "$REPO/skills/executing-plans/SKILL.md"
}

@test "handoff reserves a phase transition once without overwriting user data" {
  local state="$BATS_TEST_TMPDIR/worktree" helper="$REPO/skills/phase-handoff/handoff-state.py"
  mkdir -p "$state"
  run python3 "$helper" reserve "$state" feature lock-tests impl
  [ "$status" -eq 0 ]
  echo 'session-id:existing' > "$state/.devflow/state/feature/handoff-lock-tests-to-impl/receipt"
  run python3 "$helper" reserve "$state" feature lock-tests impl
  [ "$status" -ne 0 ]
  [ "$(cat "$state/.devflow/state/feature/handoff-lock-tests-to-impl/receipt")" = 'session-id:existing' ]
}

@test "each phase wrapper preserves the existing worktree and verifies its runtime location" {
  for name in writing-plans lock-tests executing-plans; do
    local file="$REPO/skills/$name/SKILL.md"
    grep -q 'WORKTREE VERIFICATION FAILED' "$file"
    grep -q 'verify the runtime working directory' "$file"
    grep -q 'EnterWorktree' "$file"
    if grep -q 'worktree prune' "$file"; then return 1; fi
    if grep -q 'worktree add' "$file"; then return 1; fi
  done
}

@test "implementation blocks on pre-existing staged user changes" {
  grep -q 'pre-existing staged user changes' "$REPO/skills/executing-plans/SKILL.md"
  grep -q 'git diff --cached --quiet' "$REPO/skills/executing-plans/SKILL.md"
}

@test "handoff monitors permissions forms paginated messages and an explicit deadline" {
  grep -q '/permission' "$HANDOFF"
  grep -q '/form' "$HANDOFF"
  grep -q 'cursor.next' "$HANDOFF"
  grep -q 'deadline' "$HANDOFF"
  grep -q '# BEGIN EXECUTABLE MONITOR' "$HANDOFF"
  if grep -q -- '--param limit=100' "$HANDOFF"; then return 1; fi
}

@test "handoff checks inherited settings and treats failed prompt admission as unknown" {
  grep -q 'parent agent, model, variant, and permissions' "$HANDOFF"
  grep -q 'admission is UNKNOWN' "$HANDOFF"
  grep -q '/inbox' "$HANDOFF"
}

@test "implementation handoff stops instead of recreating a missing worktree" {
  local impl="$REPO/skills/executing-plans/SKILL.md"
  grep -q 'WORKTREE VERIFICATION FAILED' "$impl"
  grep -q 'opencode.session_move' "$impl"
  if grep -q 'worktree prune' "$impl"; then return 1; fi
  if grep -q 'worktree add' "$impl"; then return 1; fi
}

@test "wrapper worktree verification rejects a different branch without altering staged files" {
  local repo="$BATS_TEST_TMPDIR/main repo" wt="$BATS_TEST_TMPDIR/feature worktree" verify="$BATS_TEST_TMPDIR/verify.sh"
  mkdir -p "$repo"
  git -C "$repo" init -q
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm init --allow-empty
  git -C "$repo" worktree add -qb feature "$wt"
  wt="$(cd "$wt" && pwd -P)"
  printf 'user data\n' > "$wt/user.txt"
  git -C "$wt" add user.txt
  awk '/^feature_wt="<absolute Feature worktree>"/{found=1} found && /^```/{exit} found {print}' "$REPO/skills/executing-plans/SKILL.md" | sed '1,2d' > "$verify"
  run env feature_wt="$wt" feature_branch=wrong bash "$verify"
  [ "$status" -ne 0 ]
  [[ "$output" == *'WORKTREE VERIFICATION FAILED'* ]]
  run env feature_wt="$wt" feature_branch=feature bash "$verify"
  [ "$status" -eq 0 ]
  [ "$(git -C "$wt" diff --cached --name-only)" = user.txt ]
  [ "$(cat "$wt/user.txt")" = 'user data' ]
}

@test "normal lock-tests keeps approval and one terminal handoff while fast-feature suppresses it" {
  local lock="$REPO/skills/lock-tests/SKILL.md"
  grep -q 'Do NOT proceed to implementation without explicit approval' "$lock"
  grep -q 'when called by fast-feature, return to its Step 6 without invoking phase-handoff' "$lock"
  [ "$(grep -c '^devflow:phase-handoff --phase lock-tests --next-phase impl$' "$FAST")" -eq 1 ]
}

@test "executable monitor follows pages and distinguishes waiting, terminal, and timeout" {
  local tmp="$BATS_TEST_TMPDIR/monitor"
  mkdir -p "$tmp"
  awk '/# BEGIN EXECUTABLE MONITOR/{found=1} found {sub(/^      /, ""); print} /# END EXECUTABLE MONITOR/{exit}' "$HANDOFF" > "$tmp/monitor.sh"
  cat > "$tmp/opencode" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CALLS"
case "$3" in
  /api/session/active) echo '{"data":{}}' ;;
  /api/session/ses_mock) if [ "$CASE" = terminal ]; then echo '{"data":{"id":"ses_mock","outcome":"succeeded"}}'; else echo '{"data":{"id":"ses_mock"}}'; fi ;;
  /api/session/ses_mock/permission) if [ "$CASE" = permission ]; then echo '{"data":[{"id":"p1"}]}'; else echo '{"data":[]}'; fi ;;
  /api/session/ses_mock/form) if [ "$CASE" = form ]; then echo '{"data":[{"id":"f1"}]}'; else echo '{"data":[]}'; fi ;;
  /api/session/ses_mock/inbox) echo '{"data":[]}' ;;
  /api/session/ses_mock/message\?*) case "$*" in *cursor=page2*) echo '{"data":[{"id":"second"}],"cursor":{"next":null}}' ;; *) echo '{"data":[{"id":"first"}],"cursor":{"next":"page2"}}' ;; esac ;;
  *) exit 1 ;;
esac
EOF
  cat > "$tmp/date" <<'EOF'
#!/usr/bin/env bash
if [ "$CASE" = timeout ] && [ -e "$CLOCK" ]; then echo 1000; else touch "$CLOCK"; echo 1; fi
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' > "$tmp/sleep"
  chmod +x "$tmp/opencode" "$tmp/date" "$tmp/sleep"
  export CALLS="$tmp/calls" CLOCK="$tmp/clock" session_id=ses_mock
  for kind in permission form terminal; do
    rm -f "$CLOCK" "$CALLS"
    run env CASE="$kind" PATH="$tmp:$PATH" bash "$tmp/monitor.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *'"id":"second"'* ]]
    grep -q 'cursor=page2' "$CALLS"
    case "$kind" in
      permission) [[ "$output" == *'Waiting for permission'* ]] ;;
      form) [[ "$output" == *'Waiting for user input'* ]] ;;
      terminal) [[ "$output" == *'Session ses_mock: succeeded'* ]] ;;
    esac
  done
  rm -f "$CLOCK" "$CALLS"
  run env CASE=timeout PATH="$tmp:$PATH" bash "$tmp/monitor.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *'Monitoring deadline reached'* ]]
}

@test "documented OpenCode API commands preserve JSON data and reject prompt failure" {
  local tmp="$BATS_TEST_TMPDIR/mock"
  mkdir -p "$tmp"
  awk '/# title, worktree_root, prompt, branch_slug/{found=1} found && /^      ```/{exit} found {sub(/^      /, ""); print}' "$HANDOFF" > "$tmp/handoff.sh"
  grep -q 'BEGIN OPENCODE PREFLIGHT' "$tmp/handoff.sh"
  cat > "$tmp/opencode" <<'EOF'
#!/usr/bin/env bash
set -e
[ -z "${HANDOFF_OWNER_TOKEN:-}" ] || { echo 'owner token leaked to opencode' >&2; exit 1; }
printf '%s %s\n' "$2" "$3" >> "$CALLS"
if [ "$2" = get ] && [ "$3" = /api/session/ses_parent ]; then
  [ "${MISSING_PERMISSIONS:-0}" != 1 ] || { echo '{"data":{"id":"ses_parent","projectID":"project","agent":"executor","model":{"id":"model","providerID":"provider","variant":"default"}}}'; exit 0; }
  echo '{"data":{"id":"ses_parent","projectID":"project","agent":"executor","model":{"id":"model","providerID":"provider","variant":"default"},"permissions":[]}}' | jq --arg a "${MISSING_AGENT:-0}" --arg v "${MISSING_VARIANT:-0}" 'if $a == "1" then del(.data.agent) else . end | if $v == "1" then del(.data.model.variant) else . end'
elif [ "$2" = get ] && [[ "$3" == /api/session/ses_parent/message\?* ]]; then
  [ "${NO_EFFECTIVE:-0}" != 1 ] || { echo '{"data":[]}'; exit 0; }
  echo '{"data":[{"type":"assistant","agent":"executor","model":{"id":"model","providerID":"provider","variant":"default"}}]}' | jq --arg missing "${ASSISTANT_NO_VARIANT:-0}" 'if $missing == "1" then del(.data[0].model.variant) else . end'
elif [ "$2" = get ] && [ "$3" = /api/session/active ]; then
  echo '{"data":{"ses_parent":{"type":"running"}}}'
elif [ "$2" = get ] && [ "$3" = /api/session/ses_mock ]; then
  [ "${BAD_SETTINGS:-0}" != 1 ] || { echo '{"data":{"agent":"other"}}'; exit 0; }
  echo '{"data":{"projectID":"project","agent":"executor","model":{"id":"model","providerID":"provider","variant":"default"},"permissions":[]}}' | jq --arg bad "${BAD_PROJECT:-0}" --arg dir "$EXPECTED_ROOT" --arg missing "${CHILD_NO_VARIANT:-0}" ' .data.location.directory = $dir | if $bad == "1" then .data.projectID = "other" else . end | if $missing == "1" then del(.data.model.variant) else . end'
elif [ "$2" = get ]; then
  echo '{"data":[]}'
elif [ "$3" = /api/session ]; then
  printf '%s' "$5" | jq -e --arg dir "$EXPECTED_ROOT" --arg missing "${ASSISTANT_NO_VARIANT:-0}" '.title == "Title \"quoted\"" and .location.directory == $dir and .agent == "executor" and (if $missing == "1" then (.model | has("variant") | not) else .model.variant == "default" end) and (.permissions == [] or .permissions == null)' >/dev/null
  [ "${FAIL_CREATE:-0}" != 1 ] || exit 1
  [ "${BAD_ID:-0}" != 1 ] || { echo '{"data":{}}'; exit 0; }
  echo '{"data":{"id":"ses_mock"}}'
elif [ "$3" = /api/session/ses_mock/prompt ]; then
  printf '%s' "$5" | jq -e '.text == "line one\nline \"two\""' >/dev/null
  [ "${FAIL_PROMPT:-0}" != 1 ] || exit 1
  [ "${BAD_ADMISSION:-0}" != 1 ] || { echo '{"data":{"id":"msg_mock","sessionID":"ses_other"}}'; exit 0; }
  echo '{"data":{"id":"msg_mock","sessionID":"ses_mock"}}'
else
  exit 1
fi
EOF
  chmod +x "$tmp/opencode"
  export OPENCODE_SESSION_ID=ses_parent CALLS="$tmp/calls"
  export current_phase=lock-tests next_phase=impl legacy_branch_slug=legacy state_tool="$REPO/skills/phase-handoff/handoff-state.py"
  export frozen_text='frozen test state' title='Title "quoted"' prompt=$'line one\nline "two"'
  export worktree_root="$tmp/worktree" EXPECTED_ROOT="$tmp/worktree"
  mkdir -p "$worktree_root"
  run_case() {
    export branch_slug="$1"
    shift
    run env PATH="$tmp:$PATH" "$@" bash "$tmp/handoff.sh"
  }
  run_case success
  [ "$status" -eq 0 ]
  run_case prompt-fail FAIL_PROMPT=1
  [ "$status" -ne 0 ]
  [[ "$output" == *'admission is UNKNOWN for ses_mock'* ]]
  grep -q 'get /api/session/ses_mock/inbox' "$CALLS"
  grep -q 'get /api/session/active' "$CALLS"
  run_case create-fail FAIL_CREATE=1
  [ "$status" -ne 0 ]
  [[ "$output" == *'session creation failed'* ]]
  run_case bad-id BAD_ID=1
  [ "$status" -ne 0 ]
  [[ "$output" == *'no OpenCode session ID returned'* ]]
  run_case bad-admission BAD_ADMISSION=1
  [ "$status" -ne 0 ]
  [[ "$output" == *'admission is UNKNOWN for ses_mock'* ]]
  run_case bad-settings BAD_SETTINGS=1
  [ "$status" -ne 0 ]
  [[ "$output" == *'child ses_mock settings differ'* ]]
  : > "$CALLS"
  run_case bad-project BAD_PROJECT=1
  [ "$status" -ne 0 ]
  [ "$(grep -c 'post /api/session/ses_mock/prompt' "$CALLS" || true)" -eq 0 ]
  : > "$CALLS"
  run_case missing-permissions MISSING_PERMISSIONS=1
  [ "$status" -ne 0 ]
  [[ "$output" == *'effective permissions are unverified'* ]]
  [ ! -e "$worktree_root/.devflow/state/missing-permissions" ]
  [ "$(grep -c 'post /api/session' "$CALLS" || true)" -eq 0 ]
  run_case optional MISSING_AGENT=1 MISSING_VARIANT=1
  [ "$status" -eq 0 ]
  grep -q 'get /api/session/ses_parent/message' "$CALLS"
  run_case no-variant MISSING_VARIANT=1 ASSISTANT_NO_VARIANT=1 CHILD_NO_VARIANT=1
  [ "$status" -eq 0 ]
  : > "$CALLS"
  run_case normalized-variant MISSING_VARIANT=1 ASSISTANT_NO_VARIANT=1
  [ "$status" -ne 0 ]
  [[ "$output" == *'child ses_mock settings differ'* ]]
  [ "$(grep -c 'post /api/session/ses_mock/prompt' "$CALLS" || true)" -eq 0 ]
  : > "$CALLS"
  run_case no-effective MISSING_AGENT=1 NO_EFFECTIVE=1
  [ "$status" -ne 0 ]
  [[ "$output" == *'effective settings unavailable'* ]]
  [ "$(grep -c 'post /api/session' "$CALLS" || true)" -eq 0 ]

  mkdir -p "$worktree_root/.devflow/state/legacy/handoff-lock-tests-to-impl"
  : > "$CALLS"
  run_case legacy-record
  [ "$status" -ne 0 ]
  [[ "$output" == *'previous legacy handoff exists'* ]]
  [ "$(grep -c '^post /api/session$' "$CALLS" || true)" -eq 0 ]
  rmdir "$worktree_root/.devflow/state/legacy/handoff-lock-tests-to-impl"

  : > "$CALLS"
  run_case duplicate
  [ "$status" -eq 0 ]
  run_case duplicate
  [ "$status" -ne 0 ]
  [ "$(grep -c '^post /api/session$' "$CALLS")" -eq 1 ]
  grep -q 'session-id: ses_mock' "$worktree_root/.devflow/state/duplicate/handoff-lock-tests-to-impl/events"

  : > "$CALLS"
  run_case unknown FAIL_CREATE=1
  [ "$status" -ne 0 ]
  run_case unknown
  [ "$status" -ne 0 ]
  [ "$(grep -c '^post /api/session$' "$CALLS")" -eq 1 ]
  grep -q 'create-dispatching' "$worktree_root/.devflow/state/unknown/handoff-lock-tests-to-impl/events"

  : > "$CALLS"
  export branch_slug=concurrent
  env PATH="$tmp:$PATH" bash "$tmp/handoff.sh" >"$tmp/race1" 2>&1 & p1=$!
  env PATH="$tmp:$PATH" bash "$tmp/handoff.sh" >"$tmp/race2" 2>&1 & p2=$!
  wait "$p1" && r1=0 || r1=$?
  wait "$p2" && r2=0 || r2=$?
  [ "$(( (r1 == 0) + (r2 == 0) ))" -eq 1 ]
  [ "$(grep -c '^post /api/session$' "$CALLS")" -eq 1 ]
}
