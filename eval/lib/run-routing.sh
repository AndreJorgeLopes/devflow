#!/usr/bin/env bash
# run-routing.sh "<prompt>": stage ALL repo skills as project skills in a throwaway dir (so they
# compete, as in real use), send a natural-language prompt in pinned mode, and print the name of
# the first skill the model fires, or `none`. The pipe closes after the first Skill call, so the
# skill body never runs to completion. Write tools are disabled as a second guard.
set -euo pipefail
PROMPT="${1:?usage: run-routing.sh <prompt>}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MODEL="${ROUTING_MODEL:-claude-haiku-4-5-20251001}"
export SKILL_EVAL_PINNED=1 SKILL_EVAL_OUTPUT=stream-json
# shellcheck source=pinned-args.sh
source "${ROOT}/eval/lib/pinned-args.sh"
pinned_claude_args || exit 2
FIX="$(mktemp -d)"; trap 'rm -rf "$FIX"' EXIT
mkdir -p "$FIX/.claude/skills"
for d in "${ROUTING_SKILLS_DIR:-$ROOT/skills}"/*/; do
  n="$(basename "$d")"; [[ -f "$d/SKILL.md" ]] || continue
  cp -RL "$d" "$FIX/.claude/skills/$n"
  rm -f "$FIX/.claude/skills/$n/determinism.promptfooconfig.yaml" "$FIX/.claude/skills/$n/eval-run.sh"
done
( cd "$FIX" && git init -q )
cd "$FIX"
out="$(env CLAUDECODE="" timeout "${ROUTING_TIMEOUT:-120}" claude --model "$MODEL" \
  ${PINNED_ARGS[@]+"${PINNED_ARGS[@]}"} --disallowedTools "Bash Edit Write NotebookEdit WebFetch WebSearch" \
  --print "$PROMPT" < /dev/null 2>/dev/null | python3 "$ROOT/eval/lib/first-skill.py")" || true
echo "${out:-none}"
