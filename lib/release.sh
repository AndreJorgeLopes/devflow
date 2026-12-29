#!/usr/bin/env bash
# devflow/lib/release.sh — Release pipeline functions
# Conventional commit parsing, semver arithmetic, version bumping.
# Sourced by bin/devflow.

# ── Conventional Commit Parser ───────────────────────────────────────────────

# _parse_conventional_commits [project_dir]
# Parses commits since last tag to determine version bump type.
# Output line 1: bump type (major/minor/patch/none)
# Output lines 2+: categorized commit messages (CATEGORY|message)
_parse_conventional_commits() {
  local project_dir="${1:-.}"

  # Get last tag
  local last_tag
  last_tag="$(git -C "$project_dir" describe --tags --abbrev=0 2>/dev/null || echo "")"

  # Determine log target
  local log_target
  if [[ -n "$last_tag" ]]; then
    log_target="${last_tag}..HEAD"
  else
    # No previous tag — scan all commits reachable from HEAD, including root
    log_target="HEAD"
  fi

  # Bail early if the commit range is empty
  if ! git -C "$project_dir" log "$log_target" --format='%H' 2>/dev/null | grep -q .; then
    echo "none"
    return 0
  fi

  # Honor the skip-release marker on the HEAD commit only — and ONLY when it
  # appears in the subject line or as a standalone trailer line, NOT mid-prose.
  # (A commit whose body merely mentions the marker while explaining the release
  # logic must not skip its own release — that footgun silently skipped PR #38.)
  local head_msg head_subject
  head_msg="$(git -C "$project_dir" log -1 --format='%B' 2>/dev/null || echo "")"
  head_subject="$(echo "$head_msg" | head -1)"
  if echo "$head_subject" | grep -qiF '[skip release]' \
     || echo "$head_msg" | grep -qiE '^[[:space:]]*\[skip release\][[:space:]]*$'; then
    echo "none"
    return 0
  fi

  local bump="none"
  local feat_msgs=""
  local fix_msgs=""
  local impr_msgs=""
  local other_msgs=""

  # Parse each commit. Stream NUL-delimited blocks directly from git log via
  # process substitution — bash command substitution strips NUL bytes, so we
  # cannot capture the output into a variable first.
  local IFS_SAVE="$IFS"
  while IFS= read -r -d '' commit_block; do
    [[ -z "$commit_block" ]] && continue
    local subject
    # The subject is the first NON-EMPTY line. git log --format='%B%x00'
    # separates records with a newline, so every commit after the newest carries
    # a leading blank line — `head -1` would return "" and misclassify it as
    # "other" (this silently bumped a feat-containing range as patch, not minor).
    subject="$(echo "$commit_block" | awk 'NF{print; exit}')"

    # Check for breaking changes (major)
    if [[ "$subject" == *"!"*":"* ]] || echo "$commit_block" | grep -q "^BREAKING CHANGE:"; then
      bump="major"
    fi

    # Categorize by prefix (including breaking ! variants)
    case "$subject" in
      feat:*|feat!:*|feat\(*)
        [[ "$bump" != "major" ]] && bump="minor"
        feat_msgs+="feat|${subject}\n"
        ;;
      fix:*|fix!:*|fix\(*)
        [[ "$bump" == "none" ]] && bump="patch"
        fix_msgs+="fix|${subject}\n"
        ;;
      impr:*|impr!:*|impr\(*)
        [[ "$bump" == "none" ]] && bump="patch"
        impr_msgs+="impr|${subject}\n"
        ;;
      docs:*|docs!:*|chore:*|chore!:*|refactor:*|refactor!:*|test:*|test!:*|ci:*|ci!:*|style:*|style!:*|perf:*|perf!:*)
        other_msgs+="other|${subject}\n"
        ;;
    esac
  done < <(git -C "$project_dir" log "$log_target" --format='%B%x00' 2>/dev/null)
  IFS="$IFS_SAVE"

  # No patch floor: docs/chore/refactor/test/ci/style/perf-only ranges yield
  # "none" (no release), matching conventional-commit rules and the documented
  # release process. Only feat (minor), fix/impr (patch), and breaking (major)
  # cut a release — `impr` is this repo's improvement convention and bumps patch.
  # To force a release for an otherwise-non-releasable range, dispatch release.yml
  # with bump_override.

  # Output
  echo "$bump"
  [[ -n "$feat_msgs" ]] && printf "%b" "$feat_msgs"
  [[ -n "$fix_msgs" ]] && printf "%b" "$fix_msgs"
  [[ -n "$impr_msgs" ]] && printf "%b" "$impr_msgs"
  [[ -n "$other_msgs" ]] && printf "%b" "$other_msgs"
  return 0
}

# ── Semver Arithmetic ────────────────────────────────────────────────────────

# _semver_bump <current_version> <bump_type>
# Returns the new version after applying the bump.
# Exit 1 if bump_type is "none".
_semver_bump() {
  local current="$1"
  local bump_type="$2"

  if [[ "$bump_type" == "none" ]]; then
    echo "No version bump needed" >&2
    return 1
  fi

  local major minor patch
  IFS='.' read -r major minor patch <<< "$current"

  case "$bump_type" in
    major) echo "$((major + 1)).0.0" ;;
    minor) echo "${major}.$((minor + 1)).0" ;;
    patch) echo "${major}.${minor}.$((patch + 1))" ;;
    *)     echo "Unknown bump type: $bump_type" >&2; return 1 ;;
  esac
}

# ── Version Bump ─────────────────────────────────────────────────────────────

# bump_all_versions <new_version> [project_dir]
# Updates all version-bearing files to the new version using sed.
# This is the write-side counterpart to check_version_consistency (read-side).
bump_all_versions() {
  local new_version="$1"
  local proj="${2:-.}"
  local cmd_file frontend="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/command-frontmatter.rb"

  # Validate every command before changing any version file.
  for cmd_file in "$proj"/devflow-plugin/commands/*.md "$proj"/devflow-plugin/flows/*/commands/*.md; do
    [[ -f "$cmd_file" ]] || continue
    ruby "$frontend" badge "$cmd_file" >/dev/null || return 1
  done

  # Portable sed -i wrapper (works on both macOS and GNU/Linux)
  _sed_inplace() {
    local pattern="$1" file="$2"
    sed "$pattern" "$file" > "${file}.tmp" && mv "${file}.tmp" "$file"
  }

  # Makefile: VERSION := X.Y.Z
  if [[ -f "$proj/Makefile" ]]; then
    _sed_inplace "s/^VERSION := .*/VERSION := ${new_version}/" "$proj/Makefile"
  fi

  # lib/utils.sh: DEVFLOW_VERSION="X.Y.Z"
  if [[ -f "$proj/lib/utils.sh" ]]; then
    _sed_inplace "s/DEVFLOW_VERSION=\"[^\"]*\"/DEVFLOW_VERSION=\"${new_version}\"/" "$proj/lib/utils.sh"
  fi

  # plugin.json: "version": "X.Y.Z"
  if [[ -f "$proj/devflow-plugin/.claude-plugin/plugin.json" ]]; then
    _sed_inplace "s/\"version\": \"[^\"]*\"/\"version\": \"${new_version}\"/" "$proj/devflow-plugin/.claude-plugin/plugin.json"
  fi

  # marketplace.json: "version": "X.Y.Z"
  if [[ -f "$proj/devflow-plugin/.claude-plugin/marketplace.json" ]]; then
    _sed_inplace "s/\"version\": \"[^\"]*\"/\"version\": \"${new_version}\"/" "$proj/devflow-plugin/.claude-plugin/marketplace.json"
  fi

  # Command and flow badges are parsed inside verified frontmatter only.
  for cmd_file in "$proj"/devflow-plugin/commands/*.md "$proj"/devflow-plugin/flows/*/commands/*.md; do
    [[ -f "$cmd_file" ]] || continue
    ruby "$frontend" bump "$cmd_file" "$new_version" > "${cmd_file}.tmp" && mv "${cmd_file}.tmp" "$cmd_file" || return 1
  done

  # Flow mini-plugin plugin.json files (generated). Empty glob stays literal, so the
  # guard skips it — projects without a flows/ dir (e.g. the bump-version fixtures) are untouched.
  local flow_pj
  for flow_pj in "$proj"/devflow-plugin/flows/*/.claude-plugin/plugin.json; do
    [[ -f "$flow_pj" ]] || continue
    _sed_inplace "s/\"version\": \"[^\"]*\"/\"version\": \"${new_version}\"/" "$flow_pj"
  done

  echo "All version files updated to ${new_version}"
}

# ── CLI Commands ─────────────────────────────────────────────────────────────

# devflow_version_bump <new_version>
# CLI wrapper for bump_all_versions with validation.
devflow_version_bump() {
  local new_version="${1:?Usage: devflow version-bump <new_version>}"
  local proj
  proj="$(project_root)"

  section "Bumping version to ${new_version}"
  bump_all_versions "$new_version" "$proj"
  check_version_consistency "$proj" && ok "Version consistency validated"
}

# devflow_release_preview
# Shows what the next release would look like without creating it.
devflow_release_preview() {
  local proj
  proj="$(project_root)"

  section "Release Preview"

  # Current version
  local current_version
  current_version="$(grep '^VERSION' "$proj/Makefile" | head -1 | cut -d= -f2 | tr -d ' ')"
  info "Current version: v${current_version}"

  # Parse commits
  local parse_output
  parse_output="$(_parse_conventional_commits "$proj")"
  local bump_type
  bump_type="$(echo "$parse_output" | head -1)"

  if [[ "$bump_type" == "none" ]]; then
    info "No releasable commits since last tag. Nothing to release."
    return 0
  fi

  # Compute new version
  local new_version
  new_version="$(_semver_bump "$current_version" "$bump_type")"
  ok "Next version: v${new_version} (${bump_type} bump)"

  # Show categorized commits
  echo ""
  info "Commits to include:"
  echo "$parse_output" | tail -n +2 | while IFS='|' read -r category msg; do
    case "$category" in
      feat)  echo "  ${GREEN}feat${RESET}: $msg" ;;
      fix)   echo "  ${YELLOW}fix${RESET}: $msg" ;;
      impr)  echo "  ${CYAN}impr${RESET}: $msg" ;;
      other) echo "  ${DIM}$msg${RESET}" ;;
    esac
  done

  # Validate current version consistency
  echo ""
  if check_version_consistency "$proj" >/dev/null 2>&1; then
    ok "Version files are consistent"
  else
    status_fail "Version files are inconsistent — run 'devflow check-version' for details"
  fi
}
