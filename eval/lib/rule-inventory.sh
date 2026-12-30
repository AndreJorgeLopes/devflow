#!/usr/bin/env bash
# rule-inventory.sh <claude-md> <out.json>: split the file into sections at "#" and "##"
# headings (outside code fences), extract atomic rules from each section with a fixed prompt
# (sonnet, pinned, empty snapshot), and write one JSON array with ids r001, r002, ...
set -euo pipefail
src="${1:?usage: rule-inventory.sh <claude-md> <out.json>}"; out="${2:?usage: rule-inventory.sh <claude-md> <out.json>}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; root="$(cd "$here/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
awk -v dir="$tmp" '
  /^```/ { fence = !fence }
  !fence && /^#{1,2} / { n++ }
  { f = sprintf("%s/%04d.md", dir, n + 0); print > f }' "$src"
: > "$tmp/all.jsonl"
for chunk in "$tmp"/*.md; do
  section="$(grep -m1 -E '^#{1,2} ' "$chunk" | sed -E 's/^#{1,2} //' || echo preamble)"
  reply="$( { cat "$root/eval/claude-md-probes/extract-rules.md"; cat "$chunk"; } | JUDGE_MODEL=claude-sonnet-5 bash "$here/judge.sh")"
  SECTION="$section" REPLY="$reply" python3 - "$tmp/all.jsonl" <<'PY'
import json, os, re, sys
m = re.search(r"\[.*\]", os.environ["REPLY"], re.S)
if not m:
    sys.exit(f"rule-inventory: no JSON array for section {os.environ['SECTION']!r}")
with open(sys.argv[1], "a") as fh:
    for item in json.loads(m.group(0)):
        item["section"] = os.environ["SECTION"]
        fh.write(json.dumps(item) + "\n")
PY
done
python3 - "$tmp/all.jsonl" "$out" <<'PY'
import json, sys
items = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
for i, it in enumerate(items, 1):
    it["id"] = f"r{i:03d}"
json.dump(items, open(sys.argv[2], "w"), indent=2)
print(f"rule-inventory: {len(items)} rules -> {sys.argv[2]}")
PY
