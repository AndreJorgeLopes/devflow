#!/usr/bin/env bats
setup() {
  load '../helpers/common'
  _common_setup
  load '../helpers/assertions'
  CC="${DEVFLOW_ROOT}/eval/routing/check-cases.py"
  D="${BATS_TEST_TMPDIR}/skills"; mkdir -p "$D/x"; printf -- '---\nname: x\ndescription: d\n---\n' > "$D/x/SKILL.md"
}
teardown() { _common_teardown; }

@test "passes when a skill has 2 equals and 1 not-equals case" {
  printf -- "- vars: {prompt: a}\n  assert: [{type: equals, value: x}]\n- vars: {prompt: b}\n  assert: [{type: equals, value: x}]\n- vars: {prompt: c}\n  assert: [{type: not-equals, value: x}]\n" > "$BATS_TEST_TMPDIR/c.yaml"
  run python3 "$CC" "$BATS_TEST_TMPDIR/c.yaml" "$D"
  assert_success
}

@test "fails when a skill has no near-miss" {
  printf -- "- vars: {prompt: a}\n  assert: [{type: equals, value: x}]\n- vars: {prompt: b}\n  assert: [{type: equals, value: x}]\n" > "$BATS_TEST_TMPDIR/c.yaml"
  run python3 "$CC" "$BATS_TEST_TMPDIR/c.yaml" "$D"
  assert_failure 1
  assert_output --partial "x"
}

@test "the real cases file covers every repo skill" {
  run python3 "$CC" "${DEVFLOW_ROOT}/eval/routing/cases.yaml" "${DEVFLOW_ROOT}/skills"
  assert_success
}
