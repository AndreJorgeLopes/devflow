#!/usr/bin/env bash
# compare.sh <baseline-label> <candidate-label> [--skill NAME]: verdict table per assert.
# Exit 1 if any assert is regressed or removed. See pf_summary.py for the verdict rules.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; root="$(cd "$here/../.." && pwd)"
b="${root}/eval/results/${1:?usage: compare.sh <baseline-label> <candidate-label> [--skill NAME]}/summary.json"
c="${root}/eval/results/${2:?usage: compare.sh <baseline-label> <candidate-label> [--skill NAME]}/summary.json"
shift 2
exec python3 "$here/pf_summary.py" compare "$b" "$c" "$@"
