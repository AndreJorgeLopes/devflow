#!/usr/bin/env bats
# run-skill.sh refuses side-effect skills unless DEVFLOW_EVAL=1.

setup() {
  load '../helpers/common'
  _common_setup
  load '../helpers/mocks'
  load '../helpers/assertions'
  export SKILL_EVAL_HARNESS=claude
}

teardown() { _common_teardown; }

@test "run-skill.sh refuses readable-doc without DEVFLOW_EVAL" {
  mock_cmd_with_args claude 0 "ok"
  run bash "${DEVFLOW_ROOT}/eval/lib/run-skill.sh" "/devflow:readable-doc doc.md"
  assert_failure 2
  assert_output --partial "has side effects"
}

@test "run-skill.sh refuses spec-feature without DEVFLOW_EVAL" {
  mock_cmd_with_args claude 0 "ok"
  run bash "${DEVFLOW_ROOT}/eval/lib/run-skill.sh" "/devflow:spec-feature x"
  assert_failure 2
  assert_output --partial "has side effects"
}
