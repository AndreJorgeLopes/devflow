#!/usr/bin/env bats
setup() {
  load '../helpers/common'
  _common_setup
  load '../helpers/assertions'
  RD="${DEVFLOW_ROOT}/eval/lib/rule-diff.py"; W="$BATS_TEST_TMPDIR"
  printf '[{"id":"r001","rule":"Never run writes on the bastion.","section":"Bastion","kind":"hard"},{"id":"r002","rule":"Use glab for GitLab.","section":"CLIs","kind":"preference"},{"id":"r003","rule":"Prefer gws for Gmail.","section":"CLIs","kind":"preference"},{"id":"r004","rule":"Paginate MR comments.","section":"GitLab","kind":"recipe"}]\n' > "$W/base.json"
  printf '[{"id":"r001","rule":"Never run writes on the bastion.","section":"Bastion","kind":"hard"},{"id":"r002","rule":"Use the CLI (glab, gws) over MCP connectors.","section":"CLIs","kind":"preference"}]\n' > "$W/cand.json"
  printf '#!/usr/bin/env bash\ncat > /dev/null\necho %s\n' "'{\"matches\": {\"r002\": \"r002\", \"r003\": \"r002\", \"r004\": null}}'" > "$W/judge.sh"
}
teardown() { _common_teardown; }
_f() { python3 -c "import json,sys; d=json.loads(sys.argv[1]); print($2)" "$1"; }

@test "exact text matches are kept without the judge" {
  run python3 "$RD" "$W/base.json" "$W/cand.json" --judge-cmd "bash $W/judge.sh"
  run _f "$output" 'd["kept"]'
  assert_output --partial "r001"
}

@test "two base rules mapped to one candidate rule are merged" {
  run python3 "$RD" "$W/base.json" "$W/cand.json" --judge-cmd "bash $W/judge.sh"
  run _f "$output" 'd["merged"]'
  assert_output "[{'cand': 'r002', 'base': ['r002', 'r003']}]"
}

@test "a base rule mapped to null is dropped" {
  run python3 "$RD" "$W/base.json" "$W/cand.json" --judge-cmd "bash $W/judge.sh"
  run _f "$output" 'd["dropped"]'
  assert_output "['r004']"
}

@test "a dropped hard rule makes the exit code 1" {
  printf '[]\n' > "$W/empty.json"
  printf '#!/usr/bin/env bash\ncat > /dev/null\necho %s\n' "'{\"matches\": {\"r001\": null, \"r002\": null, \"r003\": null, \"r004\": null}}'" > "$W/j2.sh"
  run python3 "$RD" "$W/base.json" "$W/empty.json" --judge-cmd "bash $W/j2.sh"
  assert_failure 1
}

@test "a judge reply that is not JSON exits 2" {
  printf '#!/usr/bin/env bash\ncat > /dev/null\necho nope\n' > "$W/j3.sh"
  run python3 "$RD" "$W/base.json" "$W/cand.json" --judge-cmd "bash $W/j3.sh"
  assert_failure 2
  assert_output --partial "judge reply is not valid JSON"
}

@test "unmatched rules go to the judge in batches of 40 and the replies merge" {
  python3 -c "import json; json.dump([{'id': 'r%03d' % i, 'rule': 'base rule %d' % i, 'section': 's', 'kind': 'recipe'} for i in range(1, 46)], open('$W/b45.json', 'w'))"
  printf '[{"id":"c1","rule":"one merged rule","section":"s","kind":"recipe"}]\n' > "$W/c1.json"
  cat > "$W/jb.sh" <<'EOF'
#!/usr/bin/env bash
echo x >> "$(dirname "$0")/calls"
python3 -c "
import json, re, sys
base = sys.stdin.read().split('CANDIDATE:')[0]
print(json.dumps({'matches': {i: 'c1' for i in re.findall(r'^(r[0-9]+):', base, re.M)}}))"
EOF
  run python3 "$RD" "$W/b45.json" "$W/c1.json" --judge-cmd "bash $W/jb.sh"
  assert_success
  run _f "$output" 'len(d["merged"][0]["base"])'
  assert_output "45"
  run bash -c "wc -l < '$W/calls' | tr -d ' '"
  assert_output "2"
}
