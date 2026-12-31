#!/usr/bin/env bash
# context-load.sh [--claude-md FILE] DIR...: size of the always-loaded text.
# Counts the words of every skills-dir/*/SKILL.md frontmatter `description` (single-line or
# folded/literal block) plus, optionally, a CLAUDE.md. est_tokens = characters / 4 (an estimate).
set -euo pipefail
md=""
if [[ "${1:-}" == "--claude-md" ]]; then md="${2:?--claude-md needs a file}"; shift 2; fi
[[ $# -gt 0 ]] || { echo "usage: context-load.sh [--claude-md FILE] DIR..." >&2; exit 2; }
desc_text=""; skills=0
for dir in "$@"; do
  for f in "$dir"/*/SKILL.md; do
    [[ -f "$f" ]] || continue
    d="$(awk '
      /^---[[:space:]]*$/ { n++; if (n >= 2) exit; next }
      n == 1 && /^description:/ { sub(/^description:[[:space:]]*/, ""); if ($0 !~ /^[>|][-+]?$/) print; on = 1; next }
      n == 1 && on && /^[[:space:]]+/ { sub(/^[[:space:]]+/, ""); print; next }
      n == 1 && on { on = 0 }' "$f")"
    [[ -n "$d" ]] || continue
    skills=$((skills + 1)); desc_text+="$d"$'\n'
  done
done
md_text=""; [[ -n "$md" ]] && md_text="$(cat "$md")"
DESC="$desc_text" MDT="$md_text" SKILLS="$skills" python3 - <<'PY'
import json, os
d, m = os.environ["DESC"], os.environ["MDT"]
dw, mw = len(d.split()), len(m.split())
print(json.dumps({"skills": int(os.environ["SKILLS"]), "description_words": dw, "claude_md_words": mw,
                  "total_words": dw + mw, "est_tokens": round((len(d) + len(m)) / 4)}))
PY
