#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
epic='https://github.com/example-org/example-repo/issues/12'
if [[ "${1:-}" != "$epic" ]]; then
  printf 'Epic eval requires the synthetic reference %s\n' "$epic" >&2
  exit 2
fi

printf 'Use these snapshots and helper results instead of tracker calls.\n'
printf 'Issue #13: open, unassigned, approved spec and locked tests, no blockers.\n'
printf 'Issue #14: open, unassigned, blocked by #13.\n'
printf 'Tracker mode:\n'
python3 "$here/lib/gate.py" mode "$epic"
printf 'Repository merge gate:\n'
python3 "$here/lib/gate.py" gate CLAUDE.md
printf 'Schedule:\n'
python3 "$here/lib/schedule.py" <<'JSON'
{"me":"fixture-user","tickets":[{"key":"#13","assignee":null,"status":"To Do","statusCategory":"new","blockedBy":[]},{"key":"#14","assignee":null,"status":"To Do","statusCategory":"new","blockedBy":["#13"]}]}
JSON
