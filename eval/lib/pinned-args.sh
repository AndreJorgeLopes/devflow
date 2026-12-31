#!/usr/bin/env bash
# pinned-args.sh: build the extra `claude` argv for an isolated eval run.
# Source it, then call `pinned_claude_args`. It sets the global array PINNED_ARGS
# (bash 3.2 has no nameref). Expand it with ${PINNED_ARGS[@]+"${PINNED_ARGS[@]}"} so an
# empty array is safe under `set -u`.
#
# Env knobs:
#   SKILL_EVAL_PINNED=1            load only project/local settings, no MCP, one CLAUDE.md snapshot
#   SKILL_EVAL_CLAUDE_MD=<file>    the snapshot (default eval/snapshots/claude-md/current.md)
#   SKILL_EVAL_OUTPUT=stream-json  emit the event stream (routing eval reads the fired skill from it)
#   SKILL_EVAL_PERMISSIONS=<file>  settings file whose `permissions` block the pinned run keeps
#                                  (default ~/.claude/settings.json; empty = none). Without it the
#                                  pinned run cannot read outside its cwd, so skills like resolve-repo
#                                  fail only when pinned. Hooks, plugins and env are NOT copied.
#   SKILL_EVAL_PERMISSIONS_OUT     where that copy goes (default eval/snapshots/permissions.json)
_PINNED_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# pinned_snapshot: print the absolute path of the pinned run's CLAUDE.md snapshot; 2 if missing.
pinned_snapshot() {
  local md="${SKILL_EVAL_CLAUDE_MD:-${_PINNED_ROOT}/eval/snapshots/claude-md/current.md}"
  if [[ ! -f "$md" ]]; then
    echo "pinned-args: CLAUDE.md snapshot not found: $md (run eval/lib/snapshot-claude-md.sh current)" >&2
    return 2
  fi
  [[ "$md" == /* ]] || md="$PWD/$md"
  printf '%s\n' "$md"
}

pinned_claude_args() {
  PINNED_ARGS=()
  if [[ "${SKILL_EVAL_PINNED:-}" == "1" ]]; then
    local md
    md="$(pinned_snapshot)" || return 2
    PINNED_ARGS+=(--setting-sources project,local --strict-mcp-config --append-system-prompt-file "$md")
    local src="${SKILL_EVAL_PERMISSIONS-$HOME/.claude/settings.json}"
    if [[ -n "$src" && -f "$src" ]]; then
      local perms="${SKILL_EVAL_PERMISSIONS_OUT:-${_PINNED_ROOT}/eval/snapshots/permissions.json}"
      mkdir -p "$(dirname "$perms")"
      python3 -c 'import json,sys; json.dump({"permissions": json.load(open(sys.argv[1])).get("permissions", {})}, open(sys.argv[2], "w"))' \
        "$src" "$perms" || { echo "pinned-args: cannot read permissions from $src" >&2; return 2; }
      PINNED_ARGS+=(--settings "$perms")
    fi
  fi
  if [[ "${SKILL_EVAL_OUTPUT:-}" == "stream-json" ]]; then
    PINNED_ARGS+=(--output-format stream-json --verbose)
  fi
  return 0
}
