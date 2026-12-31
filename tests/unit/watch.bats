#!/usr/bin/env bats
# tests/unit/watch.bats — Unit tests for lib/watch.sh

setup() {
  load '../helpers/common'
  _common_setup
  load '../helpers/mocks'
  load '../helpers/assertions'
  source_lib utils.sh
  source_lib watch.sh

  # Create a temp config file for tests
  CONF_DIR="${BATS_TEST_TMPDIR}/.devflow"
  mkdir -p "$CONF_DIR"
  CONF_FILE="${CONF_DIR}/sensitive-files.conf"
}

teardown() {
  _common_teardown
}

# ── parse_sensitive_config ─────────────────────────────────────

@test "parse_sensitive_config parses mechanical entry correctly" {
  cat > "$CONF_FILE" <<'EOF'
mechanical | lib/utils.sh | Makefile | devflow check-version
EOF
  run parse_sensitive_config "$CONF_FILE"
  assert_success
  assert_output --partial "mechanical|lib/utils.sh|Makefile|devflow check-version"
}

@test "parse_sensitive_config skips comments and blank lines" {
  cat > "$CONF_FILE" <<'EOF'
# This is a comment

mechanical | lib/utils.sh | Makefile | devflow check-version
  # indented comment
EOF
  run parse_sensitive_config "$CONF_FILE"
  assert_success
  # Should only produce 1 entry
  local line_count
  line_count="$(echo "$output" | wc -l | tr -d ' ')"
  assert [ "$line_count" -eq 1 ]
}

@test "parse_sensitive_config parses semantic entry with prompt" {
  cat > "$CONF_FILE" <<'EOF'
semantic | CLAUDE.md | lib/*.sh,Makefile | Compare the Project Structure section against the actual file tree.
EOF
  run parse_sensitive_config "$CONF_FILE"
  assert_success
  assert_output --partial "semantic|CLAUDE.md|lib/*.sh,Makefile|Compare the Project Structure section against the actual file tree."
}

@test "parse_sensitive_config returns empty for missing file" {
  run parse_sensitive_config "/nonexistent/file.conf"
  assert_success
  assert_output ""
}

@test "parse_sensitive_config handles multiple entries" {
  cat > "$CONF_FILE" <<'EOF'
mechanical | lib/utils.sh | Makefile | devflow check-version
mechanical | plugin.json | Makefile | devflow check-version
semantic | README.md | install.sh | Check install instructions.
EOF
  run parse_sensitive_config "$CONF_FILE"
  assert_success
  local line_count
  line_count="$(echo "$output" | wc -l | tr -d ' ')"
  assert [ "$line_count" -eq 3 ]
}

# ── match_sources ──────────────────────────────────────────────

@test "match_sources matches exact filename" {
  local changed_files="Makefile
lib/utils.sh"
  local sources="Makefile"
  run match_sources "$sources" "$changed_files"
  assert_success
}

@test "match_sources matches glob pattern" {
  local changed_files="lib/watch.sh
lib/utils.sh"
  local sources="lib/*.sh"
  run match_sources "$sources" "$changed_files"
  assert_success
}

@test "match_sources matches comma-separated sources" {
  local changed_files="install.sh"
  local sources="Makefile,install.sh"
  run match_sources "$sources" "$changed_files"
  assert_success
}

@test "match_sources returns failure when no match" {
  local changed_files="README.md
docs/plan.md"
  local sources="lib/*.sh,Makefile"
  run match_sources "$sources" "$changed_files"
  assert_failure
}

@test "match_sources handles nested glob patterns" {
  local changed_files="lib/hooks/prompt-fetch-rebase.sh"
  local sources="lib/hooks/*.sh"
  run match_sources "$sources" "$changed_files"
  assert_success
}

# ── get_flagged_targets ────────────────────────────────────────

@test "get_flagged_targets returns targets with matching sources" {
  cat > "$CONF_FILE" <<'EOF'
mechanical | lib/utils.sh | Makefile | devflow check-version
mechanical | plugin.json | Makefile | devflow check-version
semantic | README.md | install.sh | Check instructions.
EOF
  local changed_files="Makefile"
  run get_flagged_targets "$CONF_FILE" "$changed_files"
  assert_success
  assert_output --partial "lib/utils.sh"
  assert_output --partial "plugin.json"
  refute_output --partial "README.md"
}

@test "get_flagged_targets returns empty when no sources match" {
  cat > "$CONF_FILE" <<'EOF'
mechanical | lib/utils.sh | Makefile | devflow check-version
EOF
  local changed_files="README.md"
  run get_flagged_targets "$CONF_FILE" "$changed_files"
  assert_success
  assert_output ""
}

# ── check_version_consistency ──────────────────────────────────

@test "check_version_consistency passes when all versions match" {
  # Create a mock project structure in tmp
  local proj="${BATS_TEST_TMPDIR}/project"
  mkdir -p "$proj/lib" "$proj/devflow-plugin/.claude-plugin" "$proj/devflow-plugin/commands"

  cat > "$proj/Makefile" <<'EOF'
VERSION := 1.2.3
EOF
  cat > "$proj/lib/utils.sh" <<'EOF'
DEVFLOW_VERSION="1.2.3"
EOF
  cat > "$proj/devflow-plugin/.claude-plugin/plugin.json" <<'EOF'
{ "version": "1.2.3" }
EOF
  cat > "$proj/devflow-plugin/.claude-plugin/marketplace.json" <<'EOF'
{ "version": "1.2.3" }
EOF
  cat > "$proj/devflow-plugin/commands/test.md" <<'EOF'
---
description: "[1.2.3] Test command"
---
EOF

  run check_version_consistency "$proj"
  assert_success
}

@test "check_version_consistency fails when utils.sh version differs" {
  local proj="${BATS_TEST_TMPDIR}/project2"
  mkdir -p "$proj/lib" "$proj/devflow-plugin/.claude-plugin" "$proj/devflow-plugin/commands"

  cat > "$proj/Makefile" <<'EOF'
VERSION := 1.2.3
EOF
  cat > "$proj/lib/utils.sh" <<'EOF'
DEVFLOW_VERSION="1.0.0"
EOF
  cat > "$proj/devflow-plugin/.claude-plugin/plugin.json" <<'EOF'
{ "version": "1.2.3" }
EOF
  cat > "$proj/devflow-plugin/.claude-plugin/marketplace.json" <<'EOF'
{ "version": "1.2.3" }
EOF

  run check_version_consistency "$proj"
  assert_failure
  assert_output --partial "lib/utils.sh"
  assert_output --partial "1.0.0"
}

# ── devflow_watch (dry-run) ────────────────────────────────────

@test "devflow_watch exits 0 when config file is missing" {
  # Ensure no config file exists
  rm -f "${BATS_TEST_TMPDIR}/.devflow/sensitive-files.conf"
  run devflow_watch --dry-run --project "${BATS_TEST_TMPDIR}"
  assert_success
  assert_output --partial "No sensitive-files.conf"
}

# ── _detect_install_mode ───────────────────────────────────────

@test "detect_install_mode returns link for symlinked devflow" {
  # `command -v` skips dangling symlinks, so the target must actually exist
  # — otherwise the lookup falls through to a real devflow on PATH.
  local target="${BATS_TEST_TMPDIR}/real-devflow"
  printf '#!/bin/sh\n' > "$target"
  chmod +x "$target"
  ln -sf "$target" "${MOCK_DIR}/devflow"
  run _detect_install_mode
  assert_success
  assert_output "link"
}

@test "detect_install_mode returns install for regular file" {
  echo '#!/bin/bash' > "${MOCK_DIR}/devflow"
  chmod +x "${MOCK_DIR}/devflow"
  run _detect_install_mode
  assert_success
  assert_output "install"
}

@test "detect_install_mode returns brew for homebrew path" {
  mkdir -p "${BATS_TEST_TMPDIR}/opt/homebrew/Cellar/devflow/bin"
  echo '#!/bin/bash' > "${BATS_TEST_TMPDIR}/opt/homebrew/Cellar/devflow/bin/devflow"
  chmod +x "${BATS_TEST_TMPDIR}/opt/homebrew/Cellar/devflow/bin/devflow"
  ln -sf "${BATS_TEST_TMPDIR}/opt/homebrew/Cellar/devflow/bin/devflow" "${MOCK_DIR}/devflow"
  run _detect_install_mode
  assert_success
  assert_output "brew"
}

@test "detect_install_mode returns none when devflow not found anywhere" {
  # none now requires BOTH: not on PATH AND no launcher at any known location
  # (the pathless fallback resolves ~/.local/bin etc.), so use a clean empty HOME.
  export HOME="${BATS_TEST_TMPDIR}/empty-home"; mkdir -p "$HOME"
  rm -f "${MOCK_DIR}/devflow"
  DEVFLOW_ROOT="" PATH="${MOCK_DIR}" run _detect_install_mode
  assert_success
  assert_output "none"
}

# ── _auto_reinstall_check ─────────────────────────────────────

@test "auto_reinstall_check skips when not opted in" {
  local proj="${BATS_TEST_TMPDIR}/reinstall-test"
  mkdir -p "$proj/.devflow"
  echo "setup_at=2026-01-01" > "$proj/.devflow/.dev-setup"
  run _auto_reinstall_check "$proj" "" ""
  assert_success
  refute_output --partial "auto-updated"
}

@test "auto_reinstall_check skips when SHA matches" {
  local proj="${BATS_TEST_TMPDIR}/reinstall-match"
  mkdir -p "$proj/.devflow"
  echo "auto_reinstall=true" > "$proj/.devflow/.dev-setup"
  mkdir -p "${HOME}/.devflow"
  echo "abc1234" > "${HOME}/.devflow/.last-installed-sha"
  run _auto_reinstall_check "$proj" "abc1234" ""
  assert_success
  refute_output --partial "auto-updated"
  rm -f "${HOME}/.devflow/.last-installed-sha"
}

@test "auto_reinstall_check warns for brew install mode" {
  local proj="${BATS_TEST_TMPDIR}/reinstall-brew"
  mkdir -p "$proj/.devflow"
  echo "auto_reinstall=true" > "$proj/.devflow/.dev-setup"
  mkdir -p "${BATS_TEST_TMPDIR}/opt/homebrew/Cellar/devflow/bin"
  echo '#!/bin/bash' > "${BATS_TEST_TMPDIR}/opt/homebrew/Cellar/devflow/bin/devflow"
  chmod +x "${BATS_TEST_TMPDIR}/opt/homebrew/Cellar/devflow/bin/devflow"
  ln -sf "${BATS_TEST_TMPDIR}/opt/homebrew/Cellar/devflow/bin/devflow" "${MOCK_DIR}/devflow"
  run _auto_reinstall_check "$proj" "new-sha-123" ""
  assert_success
  assert_output --partial "Homebrew"
}

@test "auto_reinstall_check install mode: dry-run installs from a clean origin export" {
  local proj="${BATS_TEST_TMPDIR}/reinstall-install"
  mkdir -p "$proj/.devflow"
  echo "auto_reinstall=true" > "$proj/.devflow/.dev-setup"
  echo '#!/bin/bash' > "${MOCK_DIR}/devflow"      # regular file -> install (copy) mode
  chmod +x "${MOCK_DIR}/devflow"
  run _auto_reinstall_check "$proj" "new-sha-789" "" "1"
  assert_success
  assert_output --partial "clean export of origin/main"
}

@test "auto_reinstall_check install mode: a DIRTY source tree still installs (export ignores it, no staleness)" {
  local proj="${BATS_TEST_TMPDIR}/reinstall-install-dirty"
  mkdir -p "$proj/.devflow"
  echo "auto_reinstall=true" > "$proj/.devflow/.dev-setup"
  echo '#!/bin/bash' > "${MOCK_DIR}/devflow"
  chmod +x "${MOCK_DIR}/devflow"
  ( cd "$proj" && git init -q && git config user.email t@t && git config user.name t \
    && git add -A && git commit -qm init )
  echo "uncommitted junk" > "$proj/dirty.txt"     # dirty tree must NOT block or taint install
  run _auto_reinstall_check "$proj" "new-sha-789" "" "1"
  assert_success
  assert_output --partial "clean export of origin/main"   # installs from origin, not the dirty tree
  refute_output --partial "SKIP"
}

@test "auto_reinstall_check link mode: skips when tree is dirty (symlink can't be decoupled)" {
  local proj="${BATS_TEST_TMPDIR}/reinstall-link-dirty"
  mkdir -p "$proj/.devflow"
  echo "auto_reinstall=true" > "$proj/.devflow/.dev-setup"
  # symlink -> link (dev) mode; target is a plain file (not a brew path)
  echo '#!/bin/bash' > "${proj}/devflow-real"; chmod +x "${proj}/devflow-real"
  ln -sf "${proj}/devflow-real" "${MOCK_DIR}/devflow"
  ( cd "$proj" && git init -q && git config user.email t@t && git config user.name t \
    && git add -A && git commit -qm init )
  local sha; sha="$(git -C "$proj" rev-parse HEAD)"
  echo "uncommitted" > "$proj/dirty.txt"          # dirty -> link mode skips + notifies
  run _auto_reinstall_check "$proj" "$sha" "" "1"
  assert_success
  assert_output --partial "Would SKIP make link"
}

# ── anycron scheduler integration ──────────────────────────────

@test "anycron job name is stable per project, distinct across projects, and valid for anycron" {
  local a b c
  a="$(_watch_anycron_job_name /tmp/projA)"
  b="$(_watch_anycron_job_name /tmp/projA)"
  c="$(_watch_anycron_job_name /tmp/projB)"
  [ "$a" = "$b" ] || fail "job name not stable for same project ($a != $b)"
  [ "$a" != "$c" ] || fail "job names not distinct across projects"
  [[ "$a" =~ ^devflow-watch-[0-9a-f]{8}$ ]] || fail "unexpected anycron job name: $a"
}

@test "legacy LaunchAgent label keeps the old dev.devflow.watch prefix for cleanup" {
  local label
  label="$(_watch_legacy_launchd_label /tmp/projA)"
  [[ "$label" =~ ^dev\.devflow\.watch\.[0-9a-f]{8}$ ]] || fail "unexpected legacy label: $label"
}

@test "install_schedule calls anycron add with a 5-minute project watcher command" {
  local proj="${BATS_TEST_TMPDIR}/anycron-proj"
  mkdir -p "$proj"
  mock_cmd_with_args anycron 0 "added test"
  local dfbin="${BATS_TEST_TMPDIR}/bin/devflow"
  mkdir -p "$(dirname "$dfbin")"; printf '#!/bin/bash\n' > "$dfbin"; chmod +x "$dfbin"

  run _watch_install_schedule "$proj" "$dfbin"
  assert_success
  assert_output --partial "anycron job installed"
  local job; job="$(_watch_anycron_job_name "$proj")"
  assert_mock_called_with anycron "add ${job} --every 5m --command"
  assert_mock_called_with anycron "${dfbin} watch --headless --project ${proj}"
}

@test "install_schedule fails when anycron add fails" {
  local proj="${BATS_TEST_TMPDIR}/anycron-fail"
  mkdir -p "$proj"
  mock_cmd_with_args anycron 1 "backend error"
  local dfbin="${BATS_TEST_TMPDIR}/bin/devflow"
  mkdir -p "$(dirname "$dfbin")"; printf '#!/bin/bash\n' > "$dfbin"; chmod +x "$dfbin"

  run _watch_install_schedule "$proj" "$dfbin"
  assert_failure
  assert_output --partial "anycron add failed"
}

@test "install_schedule fails when anycron is not installed" {
  local empty="${BATS_TEST_TMPDIR}/emptybin"; mkdir -p "$empty"
  PATH="$empty" run _watch_install_schedule "/tmp/proj" "/bin/devflow"
  assert_failure
  assert_output --partial "anycron is required"
}

@test "remove_schedule calls anycron remove for the project job" {
  mock_cmd_with_args anycron 0 "removed test"
  local proj="/tmp/remove-proj"
  local job; job="$(_watch_anycron_job_name "$proj")"
  run _watch_remove_schedule "$proj"
  assert_success
  assert_output --partial "anycron job removed"
  assert_mock_called_with anycron "status ${job}"
  assert_mock_called_with anycron "remove ${job}"
}

@test "remove_schedule skips anycron remove when the job does not exist" {
  cat > "${MOCK_DIR}/anycron" <<EOF
#!/usr/bin/env bash
echo "\$@" >> "${BATS_TEST_TMPDIR}/anycron.args"
if [[ "\$1" == "status" ]]; then exit 1; fi
exit 0
EOF
  chmod +x "${MOCK_DIR}/anycron"
  export HOME="${BATS_TEST_TMPDIR}/remove-home"; mkdir -p "$HOME"

  run _watch_remove_schedule "/tmp/missing-proj"
  assert_success
  assert_output --partial "No anycron job found"
  run grep -q '^remove ' "${BATS_TEST_TMPDIR}/anycron.args"
  assert_failure
}

@test "remove_schedule removes a legacy LaunchAgent plist" {
  export HOME="${BATS_TEST_TMPDIR}/legacy-home"; mkdir -p "$HOME/Library/LaunchAgents"
  printf '#!/usr/bin/env bash\necho "$@" >> "${BATS_TEST_TMPDIR}/launchctl.args"\nexit 0\n' > "${MOCK_DIR}/launchctl"
  chmod +x "${MOCK_DIR}/launchctl"
  local plist; plist="$(_watch_legacy_launchd_plist /tmp/legacy-proj)"
  echo '<plist/>' > "$plist"

  run _watch_remove_legacy_schedule "/tmp/legacy-proj"
  assert_success
  assert_output --partial "Legacy LaunchAgent removed"
  [ ! -f "$plist" ] || fail "legacy plist not removed"
  run grep -F "bootout" "${BATS_TEST_TMPDIR}/launchctl.args"
  assert_success
}

@test "remove_legacy_cron removes the marker and command lines only for the project" {
  export HOME="${BATS_TEST_TMPDIR}/legacy-home2"; mkdir -p "$HOME"
  local proj="/tmp/legacy-cron-proj"
  printf '0 1 * * * /bin/true\n0 2 * * * cd %s && /bin/other-job\n# devflow-watch:%s\n*/5 * * * * cd %s && /bin/devflow watch --headless --project %s\n' "$proj" "$proj" "$proj" "$proj" > "${BATS_TEST_TMPDIR}/crontab.txt"
  cat > "${MOCK_DIR}/crontab" <<EOF
#!/usr/bin/env bash
if [[ "\$1" == "-l" ]]; then cat "${BATS_TEST_TMPDIR}/crontab.txt"; exit 0; fi
tmp="\$(mktemp "${BATS_TEST_TMPDIR}/crontab.next.XXXXXX")"
cat > "\$tmp"
mv "\$tmp" "${BATS_TEST_TMPDIR}/crontab.txt"
EOF
  chmod +x "${MOCK_DIR}/crontab"

  run _watch_remove_legacy_cron "$proj"
  assert_success
  run cat "${BATS_TEST_TMPDIR}/crontab.txt"
  assert_output --partial "0 1 * * * /bin/true"
  assert_output --partial "0 2 * * * cd ${proj} && /bin/other-job"
  refute_output --partial "devflow-watch:${proj}"
  refute_output --partial "watch --headless --project ${proj}"
}

@test "watch_setup installs the schedule through anycron" {
  local proj="${BATS_TEST_TMPDIR}/setup-proj"
  mkdir -p "$proj"
  export HOME="${BATS_TEST_TMPDIR}/setup-home"; mkdir -p "$HOME"
  mock_cmd_with_args anycron 0 "added test"

  run bash -c "source '${DEVFLOW_ROOT}/lib/utils.sh'; source '${DEVFLOW_ROOT}/lib/watch.sh'; printf 'y\n' | _watch_setup '${proj}'"
  assert_success
  assert_output --partial "anycron job installed"
  assert [ -f "$proj/.devflow/.dev-setup" ]
  local job; job="$(_watch_anycron_job_name "$proj")"
  assert_mock_called_with anycron "add ${job} --every 5m"
}

# ── _detect_install_mode under a minimal PATH ──────────────────

@test "detect_install_mode resolves WITHOUT PATH: copy install (regular file at BINDIR)" {
  export HOME="${BATS_TEST_TMPDIR}/dh-copy"; mkdir -p "$HOME/.local/bin"
  printf '#!/bin/bash\n' > "$HOME/.local/bin/devflow"; chmod +x "$HOME/.local/bin/devflow"
  PATH="/usr/bin:/bin" run _detect_install_mode
  assert_success
  assert_output "install"
}

@test "detect_install_mode resolves WITHOUT PATH: link (symlink at BINDIR)" {
  export HOME="${BATS_TEST_TMPDIR}/dh-link"; mkdir -p "$HOME/.local/bin"
  printf '#!/bin/bash\n' > "$HOME/real-df"; chmod +x "$HOME/real-df"
  ln -sf "$HOME/real-df" "$HOME/.local/bin/devflow"
  PATH="/usr/bin:/bin" run _detect_install_mode
  assert_success
  assert_output "link"
}

@test "detect_install_mode resolves WITHOUT PATH via DEVFLOW_ROOT for a custom prefix" {
  export HOME="${BATS_TEST_TMPDIR}/dh-none"; mkdir -p "$HOME"   # no ~/.local/bin/devflow
  local pfx="${BATS_TEST_TMPDIR}/opt/df"; mkdir -p "$pfx/bin" "$pfx/share/devflow"
  printf '#!/bin/bash\n' > "$pfx/bin/devflow"; chmod +x "$pfx/bin/devflow"
  DEVFLOW_ROOT="$pfx/share/devflow" PATH="/usr/bin:/bin" run _detect_install_mode
  assert_success
  assert_output "install"
}

# ── _devflow_launcher: absolute + stable scheduler target ──────

@test "devflow_launcher derives the copy-install BINDIR launcher from DEVFLOW_ROOT" {
  local pfx="${BATS_TEST_TMPDIR}/pref"; mkdir -p "$pfx/bin" "$pfx/share/devflow"
  printf '#!/bin/bash\n' > "$pfx/bin/devflow"; chmod +x "$pfx/bin/devflow"
  DEVFLOW_ROOT="$pfx/share/devflow" run _devflow_launcher
  assert_success
  assert_output "$pfx/bin/devflow"
}

@test "devflow_launcher always returns an absolute path" {
  # copy-install derivation (the common path) must be absolute
  local pfx="${BATS_TEST_TMPDIR}/pref2"; mkdir -p "$pfx/bin" "$pfx/share/devflow"
  printf '#!/bin/bash\n' > "$pfx/bin/devflow"; chmod +x "$pfx/bin/devflow"
  DEVFLOW_ROOT="$pfx/share/devflow" run _devflow_launcher
  assert_success
  [[ "$output" == /* ]] || fail "not absolute: $output"
}
