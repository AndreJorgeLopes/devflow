#!/usr/bin/env bash
# snapshot-claude-md.sh <label> [source]: copy a CLAUDE.md into eval/snapshots/claude-md/<label>.md
# (gitignored, because the default source is the private ~/.claude/CLAUDE.md). Prints the path.
set -euo pipefail
label="${1:?usage: snapshot-claude-md.sh <label> [source-file]}"
src="${2:-$HOME/.claude/CLAUDE.md}"
[[ "$label" =~ ^[A-Za-z0-9._-]+$ && "$label" != .* ]] || { echo "snapshot-claude-md: bad label '$label'" >&2; exit 2; }
[[ -f "$src" ]] || { echo "snapshot-claude-md: source not found: $src" >&2; exit 2; }
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
dst="${root}/eval/snapshots/claude-md/${label}.md"
mkdir -p "$(dirname "$dst")"
cp "$src" "$dst"
echo "$dst"
