#!/usr/bin/env bats
# run-skill.sh can stage an external skill dir (SKILL_EVAL_SKILL_DIR).

setup() {
  load '../helpers/common'
  _common_setup
  load '../helpers/mocks'
  load '../helpers/assertions'
  export SKILL_EVAL_HARNESS=claude
}

teardown() { _common_teardown; }

@test "SKILL_EVAL_SKILL_DIR stages an external skill and invokes it by name" {
  mock_cmd_with_args claude 0 "ok"
  X="${BATS_TEST_TMPDIR}/extskill"; mkdir -p "$X"; printf -- '---\nname: extskill\ndescription: d\n---\nbody\n' > "$X/SKILL.md"
  SKILL_EVAL_SKILL_DIR="$X" run bash "${DEVFLOW_ROOT}/eval/lib/run-skill.sh" "/extskill hello"
  assert_success
  run cat "${BATS_TEST_TMPDIR}/claude.args"
  assert_output --partial "invocation: /extskill hello"
  [ ! -e "${DEVFLOW_ROOT}/.claude/skills/extskill" ]
}
