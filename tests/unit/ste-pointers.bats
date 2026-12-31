#!/usr/bin/env bats
# The STE register pointer is present exactly once in the template and in each doc-producing skill.

setup() {
  load '../helpers/common'
  _common_setup
  load '../helpers/assertions'
}

teardown() { _common_teardown; }

@test "template carries the STE line once" {
  run grep -c "in ASD-STE100 Simplified Technical English with American spelling" "${DEVFLOW_ROOT}/templates/CLAUDE.md.tmpl"
  assert_output "1"
}

@test "each doc-producing skill carries the register pointer once" {
  for s in write-spike create-pr review-document review spec-feature readable-doc readable-doc-spike; do
    n="$(grep -c 'Output register: ASD-STE100 (long-form: `orwell-writing`).' "${DEVFLOW_ROOT}/skills/${s}/SKILL.md")"
    [ "$n" = "1" ] || { echo "$s has $n pointers"; return 1; }
  done
}

@test "no new em-dash or en-dash in the STE lines" {
  run bash -c "grep -h 'ASD-STE100' '${DEVFLOW_ROOT}/templates/CLAUDE.md.tmpl' '${DEVFLOW_ROOT}'/skills/*/SKILL.md | grep -c \$'\xe2\x80\x94\|\xe2\x80\x93'"
  assert_output "0"
}
