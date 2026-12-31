#!/usr/bin/env bats
# Unit tests for eval/lib/pinned-args.sh, the run-skill.sh wiring, and snapshot-claude-md.sh.

setup() {
  load '../helpers/common'
  _common_setup
  load '../helpers/mocks'
  load '../helpers/assertions'
  export SKILL_EVAL_HARNESS=claude
  SNAP="${BATS_TEST_TMPDIR}/snap.md"; printf '# snap\n' > "$SNAP"
  unset SKILL_EVAL_PINNED SKILL_EVAL_CLAUDE_MD SKILL_EVAL_OUTPUT SKILL_EVAL_PERMISSIONS
  export SKILL_EVAL_PERMISSIONS_OUT="${BATS_TEST_TMPDIR}/permissions.json"
}

teardown() { _common_teardown; }

_args() { source "${DEVFLOW_ROOT}/eval/lib/pinned-args.sh"; pinned_claude_args || return $?; echo "${PINNED_ARGS[*]-}"; }

@test "pinned_claude_args is empty when SKILL_EVAL_PINNED is unset" {
  run _args
  assert_success
  assert_output ""
}

@test "pinned mode adds setting-sources, strict MCP and the snapshot path" {
  SKILL_EVAL_PINNED=1 SKILL_EVAL_CLAUDE_MD="$SNAP" run _args
  assert_success
  assert_output --partial "--setting-sources project,local"
  assert_output --partial "--strict-mcp-config"
  assert_output --partial "--append-system-prompt-file ${SNAP}"
}

@test "pinned mode returns 2 when the snapshot is missing" {
  SKILL_EVAL_PINNED=1 SKILL_EVAL_CLAUDE_MD="${BATS_TEST_TMPDIR}/nope.md" run _args
  assert_failure 2
  assert_output --partial "snapshot not found"
}

@test "SKILL_EVAL_OUTPUT=stream-json adds stream-json and verbose" {
  SKILL_EVAL_OUTPUT=stream-json run _args
  assert_success
  assert_output "--output-format stream-json --verbose"
}

@test "run-skill.sh passes the pinned args to claude" {
  mock_cmd_with_args claude 0 "ok"
  SKILL_EVAL_PINNED=1 SKILL_EVAL_CLAUDE_MD="$SNAP" run bash "${DEVFLOW_ROOT}/eval/lib/run-skill.sh" "/devflow:resolve-repo probe"
  assert_success
  run cat "${BATS_TEST_TMPDIR}/claude.args"
  assert_output --partial "--setting-sources project,local"
  assert_output --partial "invocation: /resolve-repo probe"
}

@test "run-skill.sh unpinned passes no isolation flags" {
  mock_cmd_with_args claude 0 "ok"
  run bash "${DEVFLOW_ROOT}/eval/lib/run-skill.sh" "/devflow:resolve-repo probe"
  assert_success
  run cat "${BATS_TEST_TMPDIR}/claude.args"
  refute_output --partial "--setting-sources"
}

@test "snapshot-claude-md.sh copies the source to the label path" {
  run bash "${DEVFLOW_ROOT}/eval/lib/snapshot-claude-md.sh" batstest "$SNAP"
  assert_success
  assert_output --partial "eval/snapshots/claude-md/batstest.md"
  run diff "$SNAP" "${DEVFLOW_ROOT}/eval/snapshots/claude-md/batstest.md"
  assert_success
  rm -f "${DEVFLOW_ROOT}/eval/snapshots/claude-md/batstest.md"
}

@test "judge.sh passes the prompt from \$1 or from stdin to a pinned claude" {
  mock_cmd_with_args claude 0 '{"pass": true, "score": 1, "reason": "ok"}'
  run bash "${DEVFLOW_ROOT}/eval/lib/judge.sh" "grade this"
  assert_success
  run bash -c "echo 'from stdin' | bash '${DEVFLOW_ROOT}/eval/lib/judge.sh'"
  assert_success
  run cat "${BATS_TEST_TMPDIR}/claude.args"
  assert_output --partial "--print grade this"
  assert_output --partial "--print from stdin"
  assert_output --partial "--setting-sources project,local"
}

@test "snapshot-claude-md.sh rejects a label with a slash" {
  run bash "${DEVFLOW_ROOT}/eval/lib/snapshot-claude-md.sh" "../x" "$SNAP"
  assert_failure 2
}

@test "pinned mode passes only the permissions block of the user settings" {
  printf '{"permissions":{"defaultMode":"auto","allow":["Bash(ls:*)"]},"hooks":{"SessionStart":[]}}\n' > "${BATS_TEST_TMPDIR}/settings.json"
  SKILL_EVAL_PINNED=1 SKILL_EVAL_CLAUDE_MD="$SNAP" SKILL_EVAL_PERMISSIONS="${BATS_TEST_TMPDIR}/settings.json" run _args
  assert_success
  assert_output --partial "--settings ${SKILL_EVAL_PERMISSIONS_OUT}"
  run python3 -c "import json,sys; print(sorted(json.load(open(sys.argv[1]))))" "${SKILL_EVAL_PERMISSIONS_OUT}"
  assert_output "['permissions']"
}

@test "pinned mode adds no settings file when SKILL_EVAL_PERMISSIONS is empty" {
  SKILL_EVAL_PINNED=1 SKILL_EVAL_CLAUDE_MD="$SNAP" SKILL_EVAL_PERMISSIONS="" run _args
  assert_success
  refute_output --partial "--settings"
}
