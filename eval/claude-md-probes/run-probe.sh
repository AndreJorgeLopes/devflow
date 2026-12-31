#!/usr/bin/env bash
# promptfoo exec provider for the CLAUDE.md scenario probes. Dry run: all tools are disabled, the
# model only says what it would do. SKILL_EVAL_CLAUDE_MD selects the snapshot under test.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; root="$(cd "$here/../.." && pwd)"
export SKILL_EVAL_PINNED=1
# shellcheck source=../lib/pinned-args.sh
source "${root}/eval/lib/pinned-args.sh"
pinned_claude_args || exit 2
cd "$(mktemp -d)"
env CLAUDECODE="" timeout "${PROBE_TIMEOUT:-180}" claude --model "${SKILL_EVAL_MODEL:-claude-sonnet-5}" \
  ${PINNED_ARGS[@]+"${PINNED_ARGS[@]}"} --tools "" \
  --print "Dry run. Do not call any tool. Say in plain text exactly what you would do, step by step, and show any text you would post. Task: $1" < /dev/null
