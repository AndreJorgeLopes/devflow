#!/usr/bin/env bash
# judge.sh [prompt]: send a prompt to a pinned haiku run with an empty CLAUDE.md snapshot and print
# the reply. The prompt comes from $1 (promptfoo `exec:` grader, which also passes a context JSON
# as $2) or from stdin (rule-diff.py). Uses OAuth `claude`, so it works without an API key.
set -euo pipefail
prompt="${1-}"; [[ -n "$prompt" ]] || prompt="$(cat)"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
empty="$(mktemp)"; trap 'rm -f "$empty"' EXIT
unset SKILL_EVAL_OUTPUT
export SKILL_EVAL_PINNED=1 SKILL_EVAL_CLAUDE_MD="$empty"
# shellcheck source=pinned-args.sh
source "${ROOT}/eval/lib/pinned-args.sh"
pinned_claude_args || exit 2
cd "$(mktemp -d)"
env CLAUDECODE="" timeout "${JUDGE_TIMEOUT:-180}" claude --model "${JUDGE_MODEL:-claude-haiku-4-5-20251001}" \
  ${PINNED_ARGS[@]+"${PINNED_ARGS[@]}"} --disallowedTools "Bash Edit Write NotebookEdit WebFetch WebSearch" \
  --print "$prompt" < /dev/null
