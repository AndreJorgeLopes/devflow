#!/usr/bin/env bats
# The doc-producing skills ship ste-lint.py and a register-check step (D7, reopened 2026-09-30).

setup() {
  load '../helpers/common'
  _common_setup
  load '../helpers/assertions'
  SKILLS="write-spike create-pr review-document review spec-feature readable-doc readable-doc-spike"
}

teardown() { _common_teardown; }

@test "each doc skill ships a ste-lint.py identical to scripts/ste-lint.py" {
  for s in $SKILLS; do
    cmp -s "${DEVFLOW_ROOT}/scripts/ste-lint.py" "${DEVFLOW_ROOT}/skills/${s}/ste-lint.py" || { echo "$s: ste-lint.py missing or drifted"; return 1; }
  done
}

@test "each doc skill has one register-check step that points at its own ste-lint.py" {
  for s in $SKILLS; do
    f="${DEVFLOW_ROOT}/skills/${s}/SKILL.md"
    n="$(grep -c '^### Register check (before the text leaves the session)$' "$f")"
    [ "$n" = "1" ] || { echo "$s has $n register-check headings"; return 1; }
    grep -q "skills/${s}/ste-lint.py" "$f" || { echo "$s: step does not name its own ste-lint.py"; return 1; }
  done
}
