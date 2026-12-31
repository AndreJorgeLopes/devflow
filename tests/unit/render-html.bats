#!/usr/bin/env bats
# tests/unit/render-html.bats — the terminal HTML fallback for render-diagram.

setup() {
  REPO="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  GEN="${REPO}/skills/render-diagram/html-diagram.py"
  WORK="${BATS_TEST_TMPDIR}/diagram"; mkdir -p "$WORK"
}

@test "renders a valid spec to a standalone HTML file and prints its path" {
  cat > "$WORK/spec.json" <<'JSON'
{"title":"t","nodes":[{"id":"a","label":"A","kind":"client"},{"id":"b","label":"B","kind":"service"}],
 "edges":[{"from":"a","to":"b","label":"HTTP"}]}
JSON
  run python3 "$GEN" "$WORK/spec.json"
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | tail -n 1)" = "HTML $WORK/spec.html" ]
  [ -f "$WORK/spec.html" ]
  grep -q '<svg' "$WORK/spec.html"
  grep -q 'data-from="a" data-to="b"' "$WORK/spec.html"
}

@test "rejects an edge that points at an unknown node" {
  cat > "$WORK/bad.json" <<'JSON'
{"nodes":[{"id":"a","label":"A"}],"edges":[{"from":"a","to":"zz"}]}
JSON
  run python3 "$GEN" "$WORK/bad.json" "$WORK/bad.html"
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown node"* ]]
  [ ! -f "$WORK/bad.html" ]
}

@test "rejects a duplicate node id" {
  cat > "$WORK/dup.json" <<'JSON'
{"nodes":[{"id":"a","label":"A"},{"id":"a","label":"A2"}]}
JSON
  run python3 "$GEN" "$WORK/dup.json" "$WORK/dup.html"
  [ "$status" -eq 1 ]
  [[ "$output" == *"duplicate node id"* ]]
}

@test "escapes labels so markup in a spec cannot inject HTML" {
  cat > "$WORK/esc.json" <<'JSON'
{"nodes":[{"id":"a","label":"<script>x</script>"}]}
JSON
  run python3 "$GEN" "$WORK/esc.json" "$WORK/esc.html"
  [ "$status" -eq 0 ]
  ! grep -q '<script>x' "$WORK/esc.html"
  grep -q '&lt;script&gt;x' "$WORK/esc.html"
}

@test "a cycle does not hang layout" {
  cat > "$WORK/cycle.json" <<'JSON'
{"nodes":[{"id":"a","label":"A"},{"id":"b","label":"B"}],
 "edges":[{"from":"a","to":"b"},{"from":"b","to":"a"}]}
JSON
  run timeout 20 python3 "$GEN" "$WORK/cycle.json" "$WORK/cycle.html"
  [ "$status" -eq 0 ]
}
