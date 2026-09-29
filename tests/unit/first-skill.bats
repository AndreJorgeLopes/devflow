#!/usr/bin/env bats
setup() {
  load '../helpers/common'
  _common_setup
  load '../helpers/assertions'
  FS="${DEVFLOW_ROOT}/eval/lib/first-skill.py"
}
teardown() { _common_teardown; }

@test "prints the first fired skill, prefix removed" {
  run bash -c "printf '%s\n' '{\"type\":\"system\",\"subtype\":\"init\"}' '{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Read\",\"input\":{}}]}}' '{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Skill\",\"input\":{\"skill\":\"devflow:review\"}}]}}' '{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"Skill\",\"input\":{\"skill\":\"create-pr\"}}]}}' | python3 '$FS'"
  assert_output "review"
}

@test "prints none when no skill fires" {
  run bash -c "printf '%s\n' '{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"hi\"}]}}' | python3 '$FS'"
  assert_output "none"
}

@test "ignores non-JSON lines" {
  run bash -c "printf 'garbage\n' | python3 '$FS'"
  assert_output "none"
}
