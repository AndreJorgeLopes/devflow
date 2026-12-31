#!/usr/bin/env bats

setup() {
  fixture="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$fixture/eval/lib" "$fixture/skills/verify-first" "$fixture/devflow-plugin/commands" "$BATS_TEST_TMPDIR/bin"
  cp "$BATS_TEST_DIRNAME/../../eval/lib/run-skill.sh" "$BATS_TEST_DIRNAME/../../eval/lib/pinned-args.sh" "$fixture/eval/lib/"
  runner="$fixture/eval/lib/run-skill.sh"
  printf '%s\n' '---' 'name: verify-first' 'description: Test fixture' '---' 'candidate skill' > "$fixture/skills/verify-first/SKILL.md"
  cp "$fixture/skills/verify-first/SKILL.md" "$fixture/devflow-plugin/commands/verify-first.md"
  mkdir -p "$fixture/skills/finish-feature"
  cp "$fixture/skills/verify-first/SKILL.md" "$fixture/skills/finish-feature/SKILL.md"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  export DEVFLOW_EVAL=1
  unset SKILL_EVAL_HARNESS DEVFLOW_AGENT SKILL_EVAL_MODEL OMP_BASH_SESSION OMP_PROFILE PI_SESSION_ID CLAUDECODE CODEX_THREAD_ID OPENCODE SKILL_EVAL_PINNED SKILL_EVAL_CLAUDE_MD SKILL_EVAL_OUTPUT
  export SKILL_EVAL_FAILLOG="$BATS_TEST_TMPDIR/fail.log"
  printf '%s\n' '#!/usr/bin/env bash' 'shift' 'exec "$@"' > "$BATS_TEST_TMPDIR/bin/timeout"
  cat > "$BATS_TEST_TMPDIR/bin/ps" <<'SH'
#!/usr/bin/env bash
if [[ "$2" != 900000 ]]; then
  printf '900000 bash\n'
elif [[ -n "${FAKE_PARENT_AGENT:-}" ]]; then
  printf '1 /usr/local/bin/%s\n' "$FAKE_PARENT_AGENT"
else
  printf '1 bash\n'
fi
SH
  chmod +x "$BATS_TEST_TMPDIR/bin/timeout" "$BATS_TEST_TMPDIR/bin/ps"
  for name in omp claude opencode codex pi; do
    cat > "$BATS_TEST_TMPDIR/bin/$name" <<'SH'
#!/usr/bin/env bash
set -eu
printf 'runner:%s\n' "${0##*/}"
printf 'cwd:%s\n' "$PWD"
printf 'origin:%s\n' "$(git remote)"
printf 'claudecode:%s\n' "${CLAUDECODE:-}"
printf 'opencode-config:%s\n' "${OPENCODE_CONFIG:-}"
printf 'opencode-config-dir:%s\n' "${OPENCODE_CONFIG_DIR:-}"
printf 'opencode-db:%s\n' "${OPENCODE_DB:-}"
printf 'arg:%s\n' "$@"
for arg; do
  if [[ "$arg" == */.eval/skills/* && -d "$arg" ]]; then
    printf 'bundle:%s\n' "$(<"$arg/SKILL.md")"
  fi
done
exit "${FAKE_EXIT:-0}"
SH
    chmod +x "$BATS_TEST_TMPDIR/bin/$name"
  done
}

@test "standalone uses omp and the candidate in an isolated fixture" {
  run bash "$runner" '/devflow:verify-first plan.md'
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\nrunner:omp\n'* || "$output" == runner:omp$'\n'* ]]
  [[ "$output" == *'.eval/skills/verify-first'* && "$output" == *'candidate skill'* && "$output" == *'This is DEVFLOW_EVAL=1'* ]]
  [[ "$output" != *'arg:/skill:verify-first'* ]]
  [[ "$output" == *$'\norigin:\n'* && "$output" != *"cwd:$fixture"* ]]
}

@test "the nearest harness wins over inherited markers in both nesting directions" {
  export OMP_BASH_SESSION=fixture PI_SESSION_ID=fixture CODEX_THREAD_ID=fixture CLAUDECODE=1 FAKE_PARENT_AGENT=codex
  run bash "$runner" '/devflow:verify-first plan.md'
  [ "$status" -eq 0 ]
  [[ "$output" == runner:codex$'\n'* ]]
  export FAKE_PARENT_AGENT=omp
  run bash "$runner" '/devflow:verify-first plan.md'
  [ "$status" -eq 0 ]
  [[ "$output" == runner:omp$'\n'* ]]
}

@test "conflicting markers without a harness ancestor require an override" {
  export OMP_BASH_SESSION=fixture CODEX_THREAD_ID=fixture
  run bash "$runner" '/devflow:verify-first plan.md'
  [ "$status" -eq 2 ]
  [[ "$output" == *'set SKILL_EVAL_HARNESS'* && "$output" != *'runner:'* ]]
}

@test "explicit Claude uses its model and clears the nested Claude marker" {
  export OMP_BASH_SESSION=fixture CLAUDECODE=1 SKILL_EVAL_HARNESS=claude-code SKILL_EVAL_MODEL=haiku
  run bash "$runner" '/devflow:verify-first plan.md'
  [ "$status" -eq 0 ]
  [[ "$output" == *'runner:claude'* && "$output" == *$'\nclaudecode:\n'* && "$output" == *'arg:haiku'* ]]
}

@test "an explicit unsupported harness fails instead of using another agent" {
  export SKILL_EVAL_HARNESS=missing-runner
  run bash "$runner" '/devflow:verify-first plan.md'
  [ "$status" -eq 2 ]
  [[ "$output" == *'missing-runner'* && "$output" != *'runner:claude'* ]]
}

@test "the selected harness exit status is not hidden by fallback" {
  export SKILL_EVAL_HARNESS=omp FAKE_EXIT=23
  run bash "$runner" '/devflow:verify-first plan.md'
  [ "$status" -eq 23 ]
  [[ "$output" == *'runner:omp'* && "$output" != *'runner:claude'* ]]
}

@test "Claude loads the candidate text without a generated command" {
  export CLAUDECODE=1
  rm "$fixture/devflow-plugin/commands/verify-first.md"
  run bash "$runner" '/devflow:verify-first plan.md'
  [ "$status" -eq 0 ]
  [[ "$output" == runner:claude$'\n'* && "$output" == *'candidate skill'* ]]
}

@test "OpenCode session selects its standalone runner rather than Claude" {
  export OPENCODE=1 OPENCODE_CONFIG=/user/preferences.json OPENCODE_CONFIG_DIR=/user/agent-config OPENCODE_DB=/user/opencode.db
  run bash "$runner" '/devflow:verify-first plan.md'
  [ "$status" -eq 0 ]
  [[ "$output" == runner:opencode$'\n'* && "$output" == *'arg:--standalone'* && "$output" == *'candidate skill'* ]]
  [[ "$output" == *$'\nopencode-config:\n'* && "$output" == *'/config/opencode'* && "$output" != *'/user/'* ]]
  [[ "$output" == *$'\nopencode-db:'*'/opencode.sqlite'$'\n'* ]]
}

@test "Codex and Pi session markers select their own runners" {
  export CODEX_THREAD_ID=fixture
  run bash "$runner" '/devflow:verify-first plan.md'
  [ "$status" -eq 0 ]
  [[ "$output" == runner:codex$'\n'* && "$output" == *'arg:read-only'* ]]
  unset CODEX_THREAD_ID
  export PI_SESSION_ID=fixture
  run bash "$runner" '/devflow:verify-first plan.md'
  [ "$status" -eq 0 ]
  [[ "$output" == runner:pi$'\n'* && "$output" == *'candidate skill'* && "$output" == *'This is DEVFLOW_EVAL=1'* ]]
}

@test "finish-feature gets measured branch and diff evidence without shell access" {
  export SKILL_EVAL_HARNESS=omp
  run bash "$runner" '/devflow:finish-feature'
  [ "$status" -eq 0 ]
  [[ "$output" == *'Current branch: feat/EVAL-1'* && "$output" == *'Fixture branch guard: passed (synthetic feature branch only)'* ]]
  [[ "$output" == *'Feature commits: 1'* && "$output" == *'Changed files: 1'* && "$output" == *'widget.conf'* ]]
  [[ "$output" == *'arg:--no-tools'* && "$output" != *'arg:bash'* ]]
}

@test "a skill with side effects refuses to run outside evaluation mode" {
  unset DEVFLOW_EVAL
  run bash "$runner" '/devflow:verify-first plan.md'
  [ "$status" -eq 2 ]
  [[ "$output" == *'refusing to run without DEVFLOW_EVAL=1'* && "$output" != *'runner:'* ]]
}

@test "pinned omp and pi load the snapshot without user context or MCP" {
  unset DEVFLOW_EVAL
  mkdir -p "$fixture/skills/resolve-repo"
  cp "$fixture/skills/verify-first/SKILL.md" "$fixture/skills/resolve-repo/SKILL.md"
  export SKILL_EVAL_PINNED=1 SKILL_EVAL_CLAUDE_MD="$BATS_TEST_TMPDIR/snapshot.md"
  printf 'rules\n' > "$SKILL_EVAL_CLAUDE_MD"
  SKILL_EVAL_HARNESS=omp run bash "$runner" '/devflow:resolve-repo probe'
  [ "$status" -eq 0 ]
  [[ "$output" == *"arg:$SKILL_EVAL_CLAUDE_MD"* && "$output" == *'arg:--no-context-files'* && "$output" == *'arg:--no-tools'* ]]
  SKILL_EVAL_HARNESS=pi run bash "$runner" '/devflow:resolve-repo probe'
  [ "$status" -eq 0 ]
  [[ "$output" == *"arg:$SKILL_EVAL_CLAUDE_MD"* && "$output" == *'arg:--no-context-files'* && "$output" == *'arg:--no-mcp'* ]]
}

@test "a harness that cannot run pinned refuses instead of running unpinned" {
  export SKILL_EVAL_PINNED=1
  for harness in codex opencode; do
    SKILL_EVAL_HARNESS=$harness run bash "$runner" '/devflow:verify-first plan.md'
    [ "$status" -eq 2 ]
    [[ "$output" == *'cannot run pinned'* && "$output" != *'runner:'* ]]
  done
}

@test "a failed run is logged for a non-Claude harness" {
  export SKILL_EVAL_HARNESS=codex FAKE_EXIT=7
  run bash "$runner" '/devflow:verify-first plan.md'
  [ "$status" -eq 7 ]
  [[ "$(<"$SKILL_EVAL_FAILLOG")" == *'harness=codex skill=verify-first rc=7'* ]]
}
