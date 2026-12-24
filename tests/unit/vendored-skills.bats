#!/usr/bin/env bats
# Vendored skills carry the upstream MIT license, a pinned-SHA UPSTREAM.md, a frontmatter that
# build-skills.sh accepts (name + description only), and a registry entry.

setup() {
  load '../helpers/common'
  _common_setup
  load '../helpers/assertions'
}

teardown() { _common_teardown; }

# _vendored <skill> <sha> <files...>
_vendored() {
  local n="$1" d="${DEVFLOW_ROOT}/skills/$1" sha="$2"; shift 2
  for f in "$@" LICENSE UPSTREAM.md; do [ -f "$d/$f" ] || { echo "missing $n/$f"; return 1; }; done
  /usr/bin/grep -q "$sha" "$d/UPSTREAM.md" || { echo "UPSTREAM.md lacks $sha"; return 1; }
  /usr/bin/grep -qi "MIT" "$d/LICENSE" || { echo "LICENSE is not MIT"; return 1; }
}

@test "writing-for-agents is vendored with LICENSE, UPSTREAM.md and the pinned SHA" {
  run _vendored writing-for-agents c55ee46073ed923f86ce59a5eb3b6d895095d1b7 SKILL.md SKILL-MECHANICS.md
  assert_success
}

@test "orwell-writing is vendored with LICENSE, UPSTREAM.md and the pinned SHA" {
  run _vendored orwell-writing 1be9984bdafbb68eaff400bdd82773a1d41ee7ec SKILL.md
  assert_success
}

@test "vendored SKILL.md frontmatter has only name and description" {
  for s in writing-for-agents orwell-writing; do
    f="${DEVFLOW_ROOT}/skills/$s/SKILL.md"
    [ -f "$f" ] || { echo "missing $f"; return 1; }
    keys="$(awk '/^---[[:space:]]*$/{n++; next} n==1 && /^[a-zA-Z_-]+:/{sub(/:.*/,""); print}' "$f" | sort | tr '\n' ' ')"
    [ "$keys" = "description name " ] || { echo "$s keys: $keys"; return 1; }
  done
}

@test "registry lists both vendored skills in category writing" {
  run python3 -c "import json; d = json.load(open('${DEVFLOW_ROOT}/skills/registry.json')); print(sorted(s['name'] for s in d['skills'] if s.get('category') == 'writing'))"
  assert_output "['orwell-writing', 'writing-for-agents']"
}
