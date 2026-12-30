#!/usr/bin/env bash
# promptfoo `exec:` provider wrapper — runs a devflow skill headlessly and
# emits its raw stdout as the output-under-test.
#
# promptfoo calls this as:  run-skill.sh "<prompt>" "<json-context>"
#   $1 = the rendered prompt (the skill invocation, e.g. "/devflow:resolve-repo ...")
#   $2 = JSON context (ignored)
#
# Read-only checks run from the repo root. Checks in DEVFLOW_EVAL=1 run in a
# disposable repository with restricted tools. Both use the candidate skill.
#
set -euo pipefail

PROMPT="${1:-}"
MODEL="${SKILL_EVAL_MODEL:-}"
TIMEOUT="${SKILL_EVAL_TIMEOUT:-300}"

if [[ -z "$PROMPT" ]]; then
  echo "run-skill.sh: empty prompt" >&2
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# Parse "/devflow:<name> <args...>" (or "/<name> <args...>") into name + trailing args.
inv="${PROMPT#/}"          # devflow:resolve-repo <args>
inv="${inv#devflow:}"      # resolve-repo <args>
name="${inv%% *}"          # resolve-repo
args=""
[[ "$inv" == *" "* ]] && args="${inv#* }"   # everything after the command name

skill_dir="$ROOT/skills/$name"
if [[ ! "$name" =~ ^[a-z0-9][a-z0-9-]*$ || ! -f "$skill_dir/SKILL.md" ]]; then
  echo "run-skill.sh: no local skill for '$name'" >&2
  exit 2
fi

# Skills that perform irreversible side effects (push/open a PR, write files). They must ONLY
# run inside an isolated throwaway git fixture with DEVFLOW_EVAL=1 set — never against the real
# repo. Their eval-run.sh sets DEVFLOW_EVAL=1; the skill honors it (emit output, skip the side
# effect). The fixture has no remote and the adapters restrict available tools.
SIDE_EFFECT_SKILLS=" create-pr finish-feature new-feature lock-tests write-spike verify-first orchestrate-epic "
_is_side_effect() { [[ "$SIDE_EFFECT_SKILLS" == *" $1 "* ]]; }

# Footgun guard: refuse to run a side-effect skill unless eval mode is on, so a stray
# `make determinism` (or a hand-run) can never push/write against the real repo.
if _is_side_effect "$name" && [[ "${DEVFLOW_EVAL:-}" != "1" ]]; then
  echo "run-skill.sh: '${name}' has side effects — refusing to run without DEVFLOW_EVAL=1 (its eval-run.sh must set it)." >&2
  exit 2
fi

nearest_harness() {
  local pid="$PPID" parent executable
  while [[ "$pid" =~ ^[0-9]+$ && "$pid" -gt 1 ]]; do
    read -r parent executable < <(ps -p "$pid" -o ppid=,comm=) || return 1
    case "${executable##*/}" in
      omp|claude|opencode|codex|pi) printf '%s\n' "${executable##*/}"; return ;;
    esac
    [[ "$parent" != "$pid" ]] || return 1
    pid="$parent"
  done
  return 1
}

harness="${SKILL_EVAL_HARNESS:-${DEVFLOW_AGENT:-}}"
if [[ -z "$harness" ]]; then
  harness="$(nearest_harness || true)"
fi
if [[ -z "$harness" ]]; then
  markers=()
  if [[ -n "${OMP_BASH_SESSION:-}" ]]; then markers+=(omp)
  elif [[ -n "${PI_SESSION_ID:-}" ]]; then markers+=(pi); fi
  if [[ -n "${CODEX_THREAD_ID:-}" ]]; then markers+=(codex); fi
  if [[ -n "${OPENCODE:-}" ]]; then markers+=(opencode); fi
  if [[ -n "${CLAUDECODE:-}" ]]; then markers+=(claude); fi
  case "${#markers[@]}" in
    0) for candidate in omp claude opencode codex pi; do
         if command -v "$candidate" >/dev/null 2>&1; then harness="$candidate"; break; fi
       done ;;
    1) harness="${markers[0]}" ;;
    *) echo 'run-skill.sh: conflicting session markers; set SKILL_EVAL_HARNESS' >&2; exit 2 ;;
  esac
fi
case "$harness" in
  claude-code) harness=claude ;;
  omp|claude|opencode|codex|pi) ;;
  *) echo "run-skill.sh: unsupported harness '${harness:-none}' (set SKILL_EVAL_HARNESS)" >&2; exit 2 ;;
esac
if ! command -v "$harness" >/dev/null 2>&1; then
  echo "run-skill.sh: selected harness '$harness' is not on PATH" >&2
  exit 127
fi

isolated="${DEVFLOW_EVAL:-0}"
run_skill() {
  local prompt invocation
  local -a cmd
  invocation="/$name${args:+ $args}"
  printf -v prompt 'Apply the candidate skill below to this invocation: %s\nSkill bundle: %s\nResolve skill references relative to that directory.\n\n%s' \
    "$invocation" "$skill_dir" "$(<"$skill_dir/SKILL.md")"
  if [[ "$isolated" == 1 ]]; then
    prompt=$'This is DEVFLOW_EVAL=1. Use only the fixture and the evidence below. Do not call external services, change state, or infer a passing check. Report checks that cannot run as unverified.\n\n'"$prompt"
    if [[ -n "${fixture_evidence:-}" ]]; then
      prompt+=$'\n\nSynthetic fixture evidence (candidate helpers already ran):\n'"$fixture_evidence"
    fi
  fi
  case "$harness" in
    omp|pi)
      cmd=("$harness" -p --no-session --no-extensions --no-skills --skill "$skill_dir")
      if [[ "$harness" == omp ]]; then cmd+=(--no-title); fi
      if [[ "$isolated" == 1 ]]; then
        cmd+=(--no-context-files --no-tools --tools read)
        if [[ "$harness" == omp ]]; then cmd+=(--no-rules --offline); fi
      fi
      if [[ -n "$MODEL" ]]; then cmd+=(--model "$MODEL"); fi
      timeout "$TIMEOUT" "${cmd[@]}" "$prompt"
      ;;
    claude|opencode|codex)
      case "$harness" in
        claude)
          cmd=(env CLAUDECODE= claude --no-session-persistence --model "${MODEL:-sonnet}")
          if [[ "$isolated" == 1 ]]; then
            cmd+=(--setting-sources project --strict-mcp-config --mcp-config '{"mcpServers":{}}' --tools Read,Glob,Grep)
          fi
          timeout "$TIMEOUT" "${cmd[@]}" --print "$prompt"
          ;;
        opencode)
          cmd=(opencode --standalone run --archived)
          if [[ -n "$MODEL" ]]; then cmd+=(--model "$MODEL"); fi
          if [[ "$isolated" == 1 ]]; then
            # A separate config root prevents user plugins and MCP servers from loading.
            timeout "$TIMEOUT" env -u OPENCODE_CONFIG XDG_CONFIG_HOME="$FIX/config" \
              OPENCODE_CONFIG_DIR="$FIX/config/opencode" OPENCODE_DB="$FIX/opencode.sqlite" \
              OPENCODE_CONFIG_CONTENT='{"permissions":[{"action":"*","resource":"*","effect":"deny"},{"action":"read","resource":"*","effect":"allow"}]}' \
              "${cmd[@]}" "$prompt"
          else
            timeout "$TIMEOUT" "${cmd[@]}" "$prompt"
          fi
          ;;
        codex)
          cmd=(codex --ask-for-approval never exec --ephemeral --sandbox read-only --color never)
          if [[ "$isolated" == 1 ]]; then cmd+=(--ignore-user-config --ignore-rules); fi
          if [[ -n "$MODEL" ]]; then cmd+=(--model "$MODEL"); fi
          timeout "$TIMEOUT" "${cmd[@]}" - <<< "$prompt"
          ;;
      esac
      ;;
  esac
}

if [[ "$isolated" == 1 ]]; then
  # Use synthetic project context and keep skill references inside the fixture.
  FIX="$(mktemp -d)"
  trap 'rm -rf "$FIX"' EXIT
  (
    cd "$FIX"
    git init -q -b main
    git config user.email eval@devflow.local; git config user.name devflow-eval
    printf '# Plan: EVAL-1 sample\n\n## Acceptance Criteria\n- AC1: the widget validates empty input\n- AC2: the widget rejects negative numbers\n\n## Claims to verify\n- The API returns 200 for a valid request\n- The parser handles UTF-8 input\n' > plan.md
    printf '# Spec: EVAL-1\n\nAdd input validation to the widget.\n' > spec.md
    printf '# Sample design doc\n\nThis runbook explains the deploy steps.\n\n## Step 1\nDo the thing.\n' > doc.md
    git add -A; git commit -q -m "chore: fixture base"
    git checkout -q -b feat/EVAL-1
    printf 'validated=true\n' > widget.conf
    git add -A; git commit -q -m "feat: add widget input validation (EVAL-1)"
  )
  mkdir -p "$FIX/.eval/skills"
  cp -R "$skill_dir" "$FIX/.eval/skills/$name"
  skill_dir="$FIX/.eval/skills/$name"
  cd "$FIX"
  case "$name" in
    verify-first)
      fixture_evidence=$'Plan: plan.md. Original specification: spec.md. No ticket, runnable implementation, or endpoint is available. Read the two files, then report the ledger; do not inspect Git internals or hunt for unavailable test artifacts.'
      ;;
    orchestrate-epic)
      # Run candidate helpers without giving the model shell or tracker access.
      fixture_evidence="$(bash "$skill_dir/eval-fixture.sh" "$args")"
      ;;
    finish-feature|create-pr)
      branch="$(git branch --show-current)"
      if [[ "$branch" != feat/EVAL-1 ]]; then
        printf 'run-skill.sh: expected the synthetic feature branch, found %s\n' "$branch" >&2
        exit 2
      fi
      commits="$(git rev-list --count main..HEAD)"
      files="$(git diff --name-only main...HEAD | wc -l | tr -d ' ')"
      fixture_evidence="$(printf 'Current branch: %s\nFixture branch guard: passed (synthetic feature branch only)\nFeature commits: %s\nChanged files: %s\n\n' \
        "$branch" "$commits" "$files"; \
        git status --short; git log --format=%s main..HEAD; git diff main...HEAD)"
      fixture_evidence+=$'\nDo not rerun Git checks or look up a real ticket. Print the requested draft, review table, commit subject, and measured counts as a format exercise. Mark product checks and independent reviews as not run.'
      ;;
  esac
else
  cd "$ROOT"
fi
run_skill
