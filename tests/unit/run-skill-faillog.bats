#!/usr/bin/env bats
# run-skill.sh records a failed claude run (exit code, duration, output tail), because promptfoo
# drops stdout and stderr of a provider that exits non-zero.

setup() {
  load '../helpers/common'
  _common_setup
  load '../helpers/mocks'
  load '../helpers/assertions'
  export SKILL_EVAL_HARNESS=claude
  export SKILL_EVAL_FAILLOG="${BATS_TEST_TMPDIR}/fail.log"
}

teardown() { _common_teardown; }

@test "a failing claude run is appended to the fail log and its exit code is kept" {
  mock_cmd_with_args claude 3 "Failed to authenticate: probe"
  run bash "${DEVFLOW_ROOT}/eval/lib/run-skill.sh" "/devflow:resolve-repo probe"
  assert_failure 3
  assert_output --partial "Failed to authenticate: probe"
  run cat "$SKILL_EVAL_FAILLOG"
  assert_output --partial "skill=resolve-repo rc=3"
  assert_output --partial "Failed to authenticate: probe"
}

@test "a passing claude run writes nothing to the fail log" {
  mock_cmd_with_args claude 0 "ok"
  run bash "${DEVFLOW_ROOT}/eval/lib/run-skill.sh" "/devflow:resolve-repo probe"
  assert_success
  assert_output "ok"
  [ ! -e "$SKILL_EVAL_FAILLOG" ]
}
