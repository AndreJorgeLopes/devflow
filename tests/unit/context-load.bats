#!/usr/bin/env bats
setup() {
  load '../helpers/common'
  _common_setup
  load '../helpers/assertions'
  CL="${DEVFLOW_ROOT}/scripts/context-load.sh"
  D="${BATS_TEST_TMPDIR}/skills"; mkdir -p "$D/a" "$D/b" "$D/c"
  printf -- '---\nname: a\ndescription: one two three\n---\nbody words here\n' > "$D/a/SKILL.md"
  printf -- '---\nname: b\ndescription: >\n  four five\n  six\n---\nbody\n' > "$D/b/SKILL.md"
  printf 'no frontmatter\n' > "$D/c/SKILL.md"
  printf 'alpha beta gamma delta\n' > "${BATS_TEST_TMPDIR}/CLAUDE.md"
}
teardown() { _common_teardown; }
_f() { python3 -c "import json,sys; print(json.loads(sys.argv[1])[sys.argv[2]])" "$1" "$2"; }

@test "counts single-line and folded descriptions, not bodies" {
  run bash "$CL" "$D"
  assert_success
  run _f "$output" description_words
  assert_output "6"
}

@test "counts skills that have a description" {
  run bash "$CL" "$D"
  run _f "$output" skills
  assert_output "2"
}

@test "adds the CLAUDE.md words to the total" {
  run bash "$CL" --claude-md "${BATS_TEST_TMPDIR}/CLAUDE.md" "$D"
  run _f "$output" total_words
  assert_output "10"
}
