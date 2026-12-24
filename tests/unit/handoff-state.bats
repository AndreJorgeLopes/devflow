#!/usr/bin/env bats

setup() {
  REPO="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  HELPER="$REPO/skills/phase-handoff/handoff-state.py"
  ROOT="$BATS_TEST_TMPDIR/worktree"
  mkdir -p "$ROOT"
}

@test "reservation and dispatch each have exactly one concurrent owner" {
  local one="$BATS_TEST_TMPDIR/one" two="$BATS_TEST_TMPDIR/two" token
  python3 "$HELPER" reserve "$ROOT" feature lock-tests impl >"$one" 2>/dev/null & p1=$!
  python3 "$HELPER" reserve "$ROOT" feature lock-tests impl >"$two" 2>/dev/null & p2=$!
  wait "$p1" && r1=0 || r1=$?
  wait "$p2" && r2=0 || r2=$?
  [ "$(( (r1 == 0) + (r2 == 0) ))" -eq 1 ]
  token="$(cat "$one" "$two")"
  [ -n "$token" ]
  run env HANDOFF_OWNER_TOKEN=wrong python3 "$HELPER" claim "$ROOT" feature lock-tests impl
  [ "$status" -ne 0 ]
  env HANDOFF_OWNER_TOKEN="$token" python3 "$HELPER" claim "$ROOT" feature lock-tests impl >"$one" 2>/dev/null & p1=$!
  env HANDOFF_OWNER_TOKEN="$token" python3 "$HELPER" claim "$ROOT" feature lock-tests impl >"$two" 2>/dev/null & p2=$!
  wait "$p1" && r1=0 || r1=$?
  wait "$p2" && r2=0 || r2=$?
  [ "$(( (r1 == 0) + (r2 == 0) ))" -eq 1 ]
}

@test "reservation fsyncs every ancestor before reporting success" {
  run python3 - "$HELPER" "$ROOT" <<'PY'
import contextlib, importlib.util, io, os, sys
spec = importlib.util.spec_from_file_location('handoff_state', sys.argv[1])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
root = sys.argv[2]
seen = set()
original = os.fsync
def checked(fd):
    info = os.fstat(fd)
    seen.add((info.st_dev, info.st_ino))
    original(fd)
module.os.fsync = checked
sys.argv = ['handoff-state.py', 'reserve', root, 'feature', 'lock-tests', 'impl']
with contextlib.redirect_stdout(io.StringIO()):
    module.main()
for suffix in ('', '.devflow', '.devflow/state', '.devflow/state/feature'):
    info = os.stat(os.path.join(root, suffix))
    assert (info.st_dev, info.st_ino) in seen, f'not fsynced: {suffix or "root"}'
PY
  [ "$status" -eq 0 ]
}

@test "reservation fails closed if ancestor fsync fails" {
  run python3 - "$HELPER" "$ROOT" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location('handoff_state', sys.argv[1])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
root = sys.argv[2]
def fail(fd):
    raise OSError('injected-fsync-failure')
module.os.fsync = fail
sys.argv = ['handoff-state.py', 'reserve', root, 'feature', 'lock-tests', 'impl']
module.main()
PY
  [ "$status" -ne 0 ]
  [[ "$output" == *'injected-fsync-failure'* ]]
  [ ! -e "$ROOT/.devflow/state/feature/handoff-lock-tests-to-impl" ]
}

@test "branch IDs support valid special characters and avoid path collisions" {
  local script="$BATS_TEST_TMPDIR/branch.sh" first second
  awk '/# BEGIN BRANCH STATE ID/{found=1} found {sub(/^   /, ""); print} /# END BRANCH STATE ID/{exit}' "$REPO/skills/phase-handoff/SKILL.md" > "$script"
  grep -q 'branch_slug=' "$script"
  echo 'printf "%s" "$branch_slug"' >> "$script"
  git check-ref-format --branch 'feat/+@safe' >/dev/null
  run env branch='feat/+@safe' bash "$script"
  [ "$status" -eq 0 ]
  first="$output"
  [[ "$first" =~ ^branch-[a-f0-9]{64}$ ]]
  run env branch='feat-+@safe' bash "$script"
  [ "$status" -eq 0 ]
  second="$output"
  [ "$first" != "$second" ]
  run python3 "$HELPER" reserve "$ROOT" "$first" lock-tests impl
  [ "$status" -eq 0 ]
}

@test "state creation refuses pre-existing symlinks and leaves unrelated files intact" {
  local outside="$BATS_TEST_TMPDIR/outside" token
  mkdir -p "$outside"
  echo original > "$outside/sentinel"
  ln -s "$outside" "$ROOT/.devflow"
  run python3 "$HELPER" reserve "$ROOT" feature lock-tests impl
  [ "$status" -ne 0 ]
  [ "$(cat "$outside/sentinel")" = original ]
  [ ! -e "$outside/state" ]
  rm "$ROOT/.devflow"
  mkdir "$ROOT/.devflow"
  ln -s "$outside" "$ROOT/.devflow/state"
  run python3 "$HELPER" reserve "$ROOT" feature lock-tests impl
  [ "$status" -ne 0 ]
  [ "$(cat "$outside/sentinel")" = original ]
  [ ! -e "$outside/feature" ]
  rm "$ROOT/.devflow/state"
  mkdir -p "$ROOT/.devflow/state/feature"
  echo user-content > "$ROOT/.devflow/state/feature/lock-tests.md"
  run python3 "$HELPER" reserve "$ROOT" feature lock-tests impl
  [ "$status" -eq 0 ]
  token="$output"
  [ "$(cat "$ROOT/.devflow/state/feature/lock-tests.md")" = user-content ]
  run env HANDOFF_OWNER_TOKEN="$token" python3 "$HELPER" freeze "$ROOT" feature lock-tests impl <<< 'first'
  [ "$status" -eq 0 ]
  run env HANDOFF_OWNER_TOKEN="$token" python3 "$HELPER" freeze "$ROOT" feature lock-tests impl <<< 'second'
  [ "$status" -ne 0 ]
  [ "$(cat "$ROOT/.devflow/state/feature/handoff-lock-tests-to-impl/frozen.md")" = first ]
}

@test "event append refuses a symlink instead of changing its target" {
  local token record="$ROOT/.devflow/state/feature/handoff-lock-tests-to-impl"
  run python3 "$HELPER" reserve "$ROOT" feature lock-tests impl
  [ "$status" -eq 0 ]
  token="$output"
  echo original > "$BATS_TEST_TMPDIR/sentinel"
  rm "$record/events"
  ln -s "$BATS_TEST_TMPDIR/sentinel" "$record/events"
  run env HANDOFF_OWNER_TOKEN="$token" python3 "$HELPER" event "$ROOT" feature lock-tests impl 'test-event'
  [ "$status" -ne 0 ]
  [ "$(cat "$BATS_TEST_TMPDIR/sentinel")" = original ]
}

@test "null permissions stop in preflight without creating a state directory" {
  local script="$BATS_TEST_TMPDIR/preflight.sh" mock="$BATS_TEST_TMPDIR/opencode"
  awk '/# BEGIN OPENCODE PREFLIGHT/{found=1} found {sub(/^      /, ""); print} /# END OPENCODE PREFLIGHT/{exit}' "$REPO/skills/phase-handoff/SKILL.md" > "$script"
  grep -q 'OPENCODE_SESSION_ID' "$script"
  cat > "$mock" <<'EOF'
#!/usr/bin/env bash
echo '{"data":{"id":"ses_parent","projectID":"p","agent":"a","model":{"id":"m","providerID":"p"},"permissions":null}}'
EOF
  chmod +x "$mock"
  echo 'python3 "$HELPER" reserve "$ROOT" feature lock-tests impl' >> "$script"
  run env PATH="$BATS_TEST_TMPDIR:$PATH" OPENCODE_SESSION_ID=ses_parent HELPER="$HELPER" ROOT="$ROOT" bash "$script"
  [ "$status" -ne 0 ]
  [[ "$output" == *'effective permissions are unverified'* ]]
  [ ! -e "$ROOT/.devflow" ]
}

@test "optional assistant variant stays absent without inventing a default" {
  local script="$BATS_TEST_TMPDIR/preflight.sh" mock="$BATS_TEST_TMPDIR/opencode"
  awk '/# BEGIN OPENCODE PREFLIGHT/{found=1} found {sub(/^      /, ""); print} /# END OPENCODE PREFLIGHT/{exit}' "$REPO/skills/phase-handoff/SKILL.md" > "$script"
  grep -q 'OPENCODE_SESSION_ID' "$script"
  cat > "$mock" <<'EOF'
#!/usr/bin/env bash
case "$3" in
  /api/session/ses_parent) echo '{"data":{"id":"ses_parent","projectID":"p","agent":"a","model":{"id":"m","providerID":"p"},"permissions":[]}}' ;;
  /api/session/active) echo '{"data":{"ses_parent":{"type":"running"}}}' ;;
  /api/session/ses_parent/message\?*) echo '{"data":[{"type":"assistant","agent":"a","model":{"id":"m","providerID":"p"}}]}' ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$mock"
  echo 'printf "%s" "$parent"' >> "$script"
  run env PATH="$BATS_TEST_TMPDIR:$PATH" OPENCODE_SESSION_ID=ses_parent bash "$script"
  [ "$status" -eq 0 ]
  printf '%s' "$output" | jq -e '.data.model.id == "m" and (.data.model | has("variant") | not)' >/dev/null
}

@test "monitor emits only new messages on a second pass" {
  local script="$BATS_TEST_TMPDIR/monitor.sh"
  awk '/# BEGIN EXECUTABLE MONITOR/{found=1} found {sub(/^      /, ""); print} /# END EXECUTABLE MONITOR/{exit}' "$REPO/skills/phase-handoff/SKILL.md" > "$script"
  cat > "$BATS_TEST_TMPDIR/opencode" <<'EOF'
#!/usr/bin/env bash
case "$3" in
  /api/session/active) echo '{"data":{"ses_child":{"type":"running"}}}' ;;
  /api/session/ses_child) echo '{"data":{"id":"ses_child"}}' ;;
  /api/session/ses_child/permission) if [ -f "$COUNT" ]; then echo '{"data":[{"id":"p"}]}'; else touch "$COUNT"; echo '{"data":[]}'; fi ;;
  /api/session/ses_child/form|/api/session/ses_child/inbox) echo '{"data":[]}' ;;
  /api/session/ses_child/message\?*) echo '{"data":[{"id":"message-1","type":"assistant"}],"cursor":{"next":null}}' ;;
  *) exit 1 ;;
esac
EOF
  printf '#!/usr/bin/env bash\necho 1\n' > "$BATS_TEST_TMPDIR/date"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$BATS_TEST_TMPDIR/sleep"
  chmod +x "$BATS_TEST_TMPDIR/opencode" "$BATS_TEST_TMPDIR/date" "$BATS_TEST_TMPDIR/sleep"
  run env PATH="$BATS_TEST_TMPDIR:$PATH" COUNT="$BATS_TEST_TMPDIR/seen" session_id=ses_child bash "$script"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -c 'message-1')" -eq 1 ]
  [[ "$output" == *'Waiting for permission'* ]]
}

@test "monitor emits updated status for an existing message without private content" {
  local script="$BATS_TEST_TMPDIR/monitor.sh"
  awk '/# BEGIN EXECUTABLE MONITOR/{found=1} found {sub(/^      /, ""); print} /# END EXECUTABLE MONITOR/{exit}' "$REPO/skills/phase-handoff/SKILL.md" > "$script"
  cat > "$BATS_TEST_TMPDIR/opencode" <<'EOF'
#!/usr/bin/env bash
case "$3" in
  /api/session/active) echo '{"data":{"ses_child":{"type":"running"}}}' ;;
  /api/session/ses_child) echo '{"data":{"id":"ses_child"}}' ;;
  /api/session/ses_child/permission) if [ -f "$COUNT" ]; then echo '{"data":[{"id":"p"}]}'; else touch "$COUNT"; echo '{"data":[]}'; fi ;;
  /api/session/ses_child/form|/api/session/ses_child/inbox) echo '{"data":[]}' ;;
  /api/session/ses_child/message\?*) if [ -f "$COUNT" ] && [ ! -f "$READ" ]; then touch "$READ"; status=running; else status=completed; fi; printf '{"data":[{"id":"message-1","type":"assistant","content":[{"type":"reasoning","text":"private-reasoning"},{"type":"tool","id":"tool-1","state":{"status":"%s","input":"private-tool-input"}}]}],"cursor":{"next":null}}\n' "$status" ;;
  *) exit 1 ;;
esac
EOF
  printf '#!/usr/bin/env bash\necho 1\n' > "$BATS_TEST_TMPDIR/date"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$BATS_TEST_TMPDIR/sleep"
  chmod +x "$BATS_TEST_TMPDIR/opencode" "$BATS_TEST_TMPDIR/date" "$BATS_TEST_TMPDIR/sleep"
  run env PATH="$BATS_TEST_TMPDIR:$PATH" COUNT="$BATS_TEST_TMPDIR/count" READ="$BATS_TEST_TMPDIR/read" session_id=ses_child bash "$script"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"status":"running"'* ]]
  [[ "$output" == *'"status":"completed"'* ]]
  [[ "$output" != *'private-reasoning'* ]]
  [[ "$output" != *'private-tool-input'* ]]
}

@test "monitor detects a new revision without printing its text" {
  local script="$BATS_TEST_TMPDIR/monitor.sh"
  awk '/# BEGIN EXECUTABLE MONITOR/{found=1} found {sub(/^      /, ""); print} /# END EXECUTABLE MONITOR/{exit}' "$REPO/skills/phase-handoff/SKILL.md" > "$script"
  cat > "$BATS_TEST_TMPDIR/opencode" <<'EOF'
#!/usr/bin/env bash
case "$3" in
  /api/session/active) echo '{"data":{"ses_child":{"type":"running"}}}' ;;
  /api/session/ses_child) echo '{"data":{"id":"ses_child"}}' ;;
  /api/session/ses_child/permission) if [ -f "$COUNT" ]; then echo '{"data":[{"id":"p"}]}'; else touch "$COUNT"; echo '{"data":[]}'; fi ;;
  /api/session/ses_child/form|/api/session/ses_child/inbox) echo '{"data":[]}' ;;
  /api/session/ses_child/message\?*) if [ -f "$READ" ]; then content=second-private; else touch "$READ"; content=first-private; fi; printf '{"data":[{"id":"message-1","type":"assistant","content":[{"type":"reasoning","text":"%s"}]}],"cursor":{"next":null}}\n' "$content" ;;
  *) exit 1 ;;
esac
EOF
  printf '#!/usr/bin/env bash\necho 1\n' > "$BATS_TEST_TMPDIR/date"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$BATS_TEST_TMPDIR/sleep"
  chmod +x "$BATS_TEST_TMPDIR/opencode" "$BATS_TEST_TMPDIR/date" "$BATS_TEST_TMPDIR/sleep"
  run env PATH="$BATS_TEST_TMPDIR:$PATH" COUNT="$BATS_TEST_TMPDIR/count" READ="$BATS_TEST_TMPDIR/read" session_id=ses_child bash "$script"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -c 'message-1')" -eq 2 ]
  [[ "$output" != *'first-private'* ]]
  [[ "$output" != *'second-private'* ]]
}
