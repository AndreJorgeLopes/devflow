#!/usr/bin/env bats
# tests/unit/release.bats — Unit tests for lib/release.sh

setup() {
  load '../helpers/common'
  _common_setup
  load '../helpers/mocks'
  load '../helpers/assertions'
  source_lib utils.sh
  source_lib release.sh

  # Create a temp git repo for testing
  TEST_REPO="${BATS_TEST_TMPDIR}/test-repo"
  mkdir -p "$TEST_REPO"
  git -C "$TEST_REPO" init --quiet
  git -C "$TEST_REPO" config user.email "test@test.com"
  git -C "$TEST_REPO" config user.name "Test"
  # Initial commit
  echo "init" > "$TEST_REPO/file.txt"
  git -C "$TEST_REPO" add .
  git -C "$TEST_REPO" commit -m "chore: initial commit" --quiet
  git -C "$TEST_REPO" tag v0.1.0
}

teardown() {
  _common_teardown
}

# ── _parse_conventional_commits ────────────────────────────────

@test "parse_conventional_commits returns minor for feat: commits" {
  echo "feature" > "$TEST_REPO/feature.txt"
  git -C "$TEST_REPO" add . && git -C "$TEST_REPO" commit -m "feat: add new feature" --quiet
  run _parse_conventional_commits "$TEST_REPO"
  assert_success
  assert_line --index 0 "minor"
}

@test "parse_conventional_commits returns patch for fix: commits" {
  echo "fix" > "$TEST_REPO/fix.txt"
  git -C "$TEST_REPO" add . && git -C "$TEST_REPO" commit -m "fix: resolve a bug" --quiet
  run _parse_conventional_commits "$TEST_REPO"
  assert_success
  assert_line --index 0 "patch"
}

@test "parse_conventional_commits returns patch for impr: commits" {
  echo "impr" > "$TEST_REPO/impr.txt"
  git -C "$TEST_REPO" add . && git -C "$TEST_REPO" commit -m "impr: tighten a gate" --quiet
  run _parse_conventional_commits "$TEST_REPO"
  assert_success
  assert_line --index 0 "patch"
}

@test "parse_conventional_commits returns minor when feat outranks impr" {
  echo "a" > "$TEST_REPO/a.txt"
  git -C "$TEST_REPO" add . && git -C "$TEST_REPO" commit -m "impr: small tweak" --quiet
  echo "b" > "$TEST_REPO/b.txt"
  git -C "$TEST_REPO" add . && git -C "$TEST_REPO" commit -m "feat: bigger thing" --quiet
  run _parse_conventional_commits "$TEST_REPO"
  assert_success
  assert_line --index 0 "minor"
}

@test "parse_conventional_commits returns major for feat!: commits" {
  echo "breaking" > "$TEST_REPO/break.txt"
  git -C "$TEST_REPO" add . && git -C "$TEST_REPO" commit -m "feat!: breaking API change" --quiet
  run _parse_conventional_commits "$TEST_REPO"
  assert_success
  assert_line --index 0 "major"
}

@test "parse_conventional_commits returns major for BREAKING CHANGE footer" {
  echo "breaking2" > "$TEST_REPO/break2.txt"
  git -C "$TEST_REPO" add .
  git -C "$TEST_REPO" commit -m "feat: new api

BREAKING CHANGE: removes old endpoint" --quiet
  run _parse_conventional_commits "$TEST_REPO"
  assert_success
  assert_line --index 0 "major"
}

@test "parse_conventional_commits returns none for only chore: commits" {
  echo "chore" > "$TEST_REPO/chore.txt"
  git -C "$TEST_REPO" add . && git -C "$TEST_REPO" commit -m "chore: update deps" --quiet
  run _parse_conventional_commits "$TEST_REPO"
  assert_success
  assert_line --index 0 "none"
}

@test "parse_conventional_commits returns none for [skip release]" {
  echo "feat" > "$TEST_REPO/feat.txt"
  git -C "$TEST_REPO" add . && git -C "$TEST_REPO" commit -m "feat: add thing [skip release]" --quiet
  run _parse_conventional_commits "$TEST_REPO"
  assert_success
  assert_line --index 0 "none"
}

@test "parse_conventional_commits picks highest bump (feat > fix)" {
  echo "fix" > "$TEST_REPO/fix.txt"
  git -C "$TEST_REPO" add . && git -C "$TEST_REPO" commit -m "fix: bug fix" --quiet
  echo "feat" > "$TEST_REPO/feat.txt"
  git -C "$TEST_REPO" add . && git -C "$TEST_REPO" commit -m "feat: new feature" --quiet
  run _parse_conventional_commits "$TEST_REPO"
  assert_success
  assert_line --index 0 "minor"
}

@test "parse_conventional_commits handles first release (no previous tag)" {
  # Create a repo with no tags
  local fresh_repo="${BATS_TEST_TMPDIR}/fresh-repo"
  mkdir -p "$fresh_repo"
  git -C "$fresh_repo" init --quiet
  git -C "$fresh_repo" config user.email "test@test.com"
  git -C "$fresh_repo" config user.name "Test"
  echo "init" > "$fresh_repo/file.txt"
  git -C "$fresh_repo" add .
  git -C "$fresh_repo" commit -m "feat: initial feature" --quiet
  run _parse_conventional_commits "$fresh_repo"
  assert_success
  assert_line --index 0 "minor"
}

# ── _semver_bump ───────────────────────────────────────────────

@test "semver_bump minor: 0.1.0 → 0.2.0" {
  run _semver_bump "0.1.0" "minor"
  assert_success
  assert_output "0.2.0"
}

@test "semver_bump patch: 0.1.0 → 0.1.1" {
  run _semver_bump "0.1.0" "patch"
  assert_success
  assert_output "0.1.1"
}

@test "semver_bump major: 0.1.0 → 1.0.0" {
  run _semver_bump "0.1.0" "major"
  assert_success
  assert_output "1.0.0"
}

@test "semver_bump minor: 1.9.3 → 1.10.0" {
  run _semver_bump "1.9.3" "minor"
  assert_success
  assert_output "1.10.0"
}

@test "semver_bump returns error for none" {
  run _semver_bump "0.1.0" "none"
  assert_failure
}

# ── bump_all_versions (scripts/bump-version.sh) ───────────────

@test "bump_all_versions updates all version files" {
  local proj="${BATS_TEST_TMPDIR}/bump-project"
  mkdir -p "$proj/lib" "$proj/devflow-plugin/.claude-plugin" "$proj/devflow-plugin/commands"

  cat > "$proj/Makefile" <<'MF'
VERSION := 0.1.0
TARBALL := devflow-$(VERSION).tar.gz
MF
  cat > "$proj/lib/utils.sh" <<'US'
DEVFLOW_VERSION="0.1.0"
US
  cat > "$proj/devflow-plugin/.claude-plugin/plugin.json" <<'PJ'
{
  "name": "devflow",
  "version": "0.1.0"
}
PJ
  cat > "$proj/devflow-plugin/.claude-plugin/marketplace.json" <<'MJ'
{
  "version": "0.1.0"
}
MJ
  cat > "$proj/devflow-plugin/commands/test-cmd.md" <<'CMD'
---
description: "[0.1.0] Test command"
---
CMD

  run bump_all_versions "0.2.0" "$proj"
  assert_success

  # Verify each file was updated
  run grep 'VERSION := 0.2.0' "$proj/Makefile"
  assert_success
  run grep 'DEVFLOW_VERSION="0.2.0"' "$proj/lib/utils.sh"
  assert_success
  run grep '"version": "0.2.0"' "$proj/devflow-plugin/.claude-plugin/plugin.json"
  assert_success
  run grep '"version": "0.2.0"' "$proj/devflow-plugin/.claude-plugin/marketplace.json"
  assert_success
  run grep '\[0.2.0\]' "$proj/devflow-plugin/commands/test-cmd.md"
  assert_success
}

@test "bump_all_versions is idempotent" {
  local proj="${BATS_TEST_TMPDIR}/bump-idem"
  mkdir -p "$proj/lib" "$proj/devflow-plugin/.claude-plugin" "$proj/devflow-plugin/commands"
  cat > "$proj/Makefile" <<'MF'
VERSION := 0.2.0
MF
  cat > "$proj/lib/utils.sh" <<'US'
DEVFLOW_VERSION="0.2.0"
US
  cat > "$proj/devflow-plugin/.claude-plugin/plugin.json" <<'PJ'
{ "version": "0.2.0" }
PJ
  cat > "$proj/devflow-plugin/.claude-plugin/marketplace.json" <<'MJ'
{ "version": "0.2.0" }
MJ

  run bump_all_versions "0.2.0" "$proj"
  assert_success
  run grep 'VERSION := 0.2.0' "$proj/Makefile"
  assert_success
}

# ── formula update ─────────────────────────────────────────────

@test "formula_update_replaces_url_and_sha" {
  local proj="${BATS_TEST_TMPDIR}/formula-test"
  mkdir -p "$proj/Formula"
  cat > "$proj/Formula/devflow.rb" <<'FORMULA'
class Devflow < Formula
  url "https://github.com/AndreJorgeLopes/devflow/archive/refs/tags/v0.1.0.tar.gz"
  version "0.1.0"
  sha256 "PLACEHOLDER"
end
FORMULA
  local new_url="https://github.com/AndreJorgeLopes/devflow/releases/download/v0.2.0/devflow-0.2.0.tar.gz"
  local new_sha="abc123def456"
  sed "s|url \".*\"|url \"${new_url}\"|" "$proj/Formula/devflow.rb" > "$proj/Formula/devflow.rb.tmp" && mv "$proj/Formula/devflow.rb.tmp" "$proj/Formula/devflow.rb"
  sed "s|sha256 \".*\"|sha256 \"${new_sha}\"|" "$proj/Formula/devflow.rb" > "$proj/Formula/devflow.rb.tmp" && mv "$proj/Formula/devflow.rb.tmp" "$proj/Formula/devflow.rb"
  sed "s|version \".*\"|version \"0.2.0\"|" "$proj/Formula/devflow.rb" > "$proj/Formula/devflow.rb.tmp" && mv "$proj/Formula/devflow.rb.tmp" "$proj/Formula/devflow.rb"

  run grep 'url' "$proj/Formula/devflow.rb"
  assert_output --partial "releases/download/v0.2.0"
  run grep 'sha256' "$proj/Formula/devflow.rb"
  assert_output --partial "abc123def456"
  run grep 'version' "$proj/Formula/devflow.rb"
  assert_output --partial "0.2.0"
}

# ── bump_all_versions: flow plugin.json stamping (Phase A: A3) ─────

@test "bump_all_versions stamps flow plugin.json files" {
  # Minimal standalone fixture (mirrors the existing bump tests) plus a generated flow
  # mini-plugin that must ALSO be stamped. Asserts only .version (sidesteps the
  # [devflow v…] vs [X.Y.Z] command-badge format question, out of scope for this test).
  local proj="${BATS_TEST_TMPDIR}/flow-bump"
  mkdir -p "$proj/lib" "$proj/devflow-plugin/.claude-plugin" "$proj/devflow-plugin/commands" \
           "$proj/devflow-plugin/flows/review/.claude-plugin" "$proj/devflow-plugin/flows/review/commands"
  cat > "$proj/Makefile" <<'MF'
VERSION := 0.1.0
MF
  cat > "$proj/lib/utils.sh" <<'US'
DEVFLOW_VERSION="0.1.0"
US
  cat > "$proj/devflow-plugin/.claude-plugin/plugin.json" <<'PJ'
{ "name": "devflow", "version": "0.1.0" }
PJ
  cat > "$proj/devflow-plugin/.claude-plugin/marketplace.json" <<'MJ'
{ "version": "0.1.0" }
MJ
  cat > "$proj/devflow-plugin/flows/review/.claude-plugin/plugin.json" <<'FPJ'
{ "name": "devflow-review", "version": "0.1.0" }
FPJ

  run bump_all_versions "9.9.9" "$proj"
  assert_success
  run jq -r .version "$proj/devflow-plugin/flows/review/.claude-plugin/plugin.json"
  assert_output "9.9.9"
}
