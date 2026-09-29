#!/usr/bin/env bats
setup() {
  load '../helpers/common'
  _common_setup
  load '../helpers/assertions'
  IN="${DEVFLOW_ROOT}/eval/lib/incidents.py"; W="$BATS_TEST_TMPDIR"
  cat > "$W/claude.md" <<'EOF'
## Never force-push to keep an MR at a single commit

Always add new commits.

**Failure mode this rule prevents (MES-4483, 2026-06-18):** twice amended and force-pushed.
The user flagged it.

## GitLab API cannot rename an MR's source branch

No incident here.

### Posting drafts

**Failure modes this rule prevents:**
- **(A, 2026-07-22):** first story.
- **(B, 2026-07-22):** second story.

Next paragraph.
EOF
}
teardown() { _common_teardown; }

@test "extract finds every incident paragraph with its section heading" {
  run python3 "$IN" extract "$W/claude.md"
  assert_success
  assert_output --partial "## Never force-push to keep an MR at a single commit"
  assert_output --partial "The user flagged it."
  assert_output --partial "second story."
  refute_output --partial "No incident here."
  refute_output --partial "Next paragraph."
}

@test "verify passes when the vault file holds every paragraph" {
  python3 "$IN" extract "$W/claude.md" > "$W/vault.md"
  run python3 "$IN" verify "$W/claude.md" "$W/vault.md"
  assert_success
}

@test "verify fails when a paragraph is changed" {
  python3 "$IN" extract "$W/claude.md" | sed 's/twice amended/amended/' > "$W/vault.md"
  run python3 "$IN" verify "$W/claude.md" "$W/vault.md"
  assert_failure 1
}

@test "anchors prints a lowercase dash slug per section" {
  run python3 "$IN" anchors "$W/claude.md"
  assert_output --partial "never-force-push-to-keep-an-mr-at-a-single-commit"
}
