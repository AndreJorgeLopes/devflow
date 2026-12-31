#!/usr/bin/env bats
# Unit tests for eval/lib/pf_summary.py (summarize, compare verdicts, disagree).

setup() {
  load '../helpers/common'
  _common_setup
  load '../helpers/assertions'
  PF="${DEVFLOW_ROOT}/eval/lib/pf_summary.py"
  W="${BATS_TEST_TMPDIR}"
}

teardown() { _common_teardown; }

# _res <file> <passA 0|1> <passB 0|1>: one test case "T1" with two asserts (icontains A, regex B)
_res() {
  local a b; [ "$2" = 1 ] && a=true || a=false; [ "$3" = 1 ] && b=true || b=false
  mkdir -p "$(dirname "$1")"
  printf '{"results":{"results":[{"testCase":{"description":"T1","assert":[{"type":"icontains","value":"A"},{"type":"regex","value":"B"}]},"gradingResult":{"pass":%s,"componentResults":[{"pass":%s,"assertion":{"type":"icontains","value":"A"}},{"pass":%s,"assertion":{"type":"regex","value":"B"}}]}}]}}\n' "$a" "$a" "$b" > "$1"
}

_rate() { python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['asserts'][sys.argv[2]]['rate'])" "$1" "$2"; }

@test "summarize computes the pass rate per assert over the runs" {
  _res "$W/base/run-1/sk.json" 1 1; _res "$W/base/run-2/sk.json" 1 1; _res "$W/base/run-3/sk.json" 1 0
  run python3 "$PF" summarize "$W/base"
  assert_success
  run _rate "$W/base/summary.json" "sk|T1|regex|B"
  assert_output "0.6667"
}

@test "summarize counts a missing run file as a failed run" {
  _res "$W/base/run-1/sk.json" 1 1; mkdir -p "$W/base/run-2"
  run python3 "$PF" summarize "$W/base"
  assert_success
  run _rate "$W/base/summary.json" "sk|T1|icontains|A"
  assert_output "0.5"
}

@test "summarize counts a provider error (no componentResults) as all asserts failed" {
  mkdir -p "$W/base/run-1"
  printf '{"results":{"results":[{"testCase":{"description":"T1","assert":[{"type":"icontains","value":"A"}]},"gradingResult":null,"error":"boom"}]}}\n' > "$W/base/run-1/sk.json"
  run python3 "$PF" summarize "$W/base"
  assert_success
  run _rate "$W/base/summary.json" "sk|T1|icontains|A"
  assert_output "0.0"
}

@test "compare: ok when the candidate matches a stable baseline" {
  for i in 1 2 3; do _res "$W/b/run-$i/sk.json" 1 1; done; _res "$W/c/run-1/sk.json" 1 1
  python3 "$PF" summarize "$W/b" >/dev/null; python3 "$PF" summarize "$W/c" >/dev/null
  run python3 "$PF" compare "$W/b/summary.json" "$W/c/summary.json"
  assert_success
  assert_output --partial "ok"
  refute_output --partial "regressed"
}

@test "compare: regressed when the candidate is below the baseline minimum" {
  for i in 1 2 3; do _res "$W/b/run-$i/sk.json" 1 1; done; _res "$W/c/run-1/sk.json" 1 0
  python3 "$PF" summarize "$W/b" >/dev/null; python3 "$PF" summarize "$W/c" >/dev/null
  run python3 "$PF" compare "$W/b/summary.json" "$W/c/summary.json"
  assert_failure 1
  assert_output --partial "regressed"
}

@test "compare: unstable baseline (below 2/3) does not block" {
  _res "$W/b/run-1/sk.json" 1 1; _res "$W/b/run-2/sk.json" 1 0; _res "$W/b/run-3/sk.json" 1 0
  _res "$W/c/run-1/sk.json" 1 0
  python3 "$PF" summarize "$W/b" >/dev/null; python3 "$PF" summarize "$W/c" >/dev/null
  run python3 "$PF" compare "$W/b/summary.json" "$W/c/summary.json"
  assert_success
  assert_output --partial "unstable"
}

@test "compare: an assert absent from the baseline is new and does not block" {
  _res "$W/b/run-1/sk.json" 1 1
  mkdir -p "$W/c/run-1"
  printf '{"results":{"results":[{"testCase":{"description":"T1"},"gradingResult":{"componentResults":[{"pass":true,"assertion":{"type":"icontains","value":"A"}},{"pass":true,"assertion":{"type":"regex","value":"B"}},{"pass":false,"assertion":{"type":"python","value":"file://ste"}}]}}]}}\n' > "$W/c/run-1/sk.json"
  python3 "$PF" summarize "$W/b" >/dev/null; python3 "$PF" summarize "$W/c" >/dev/null
  run python3 "$PF" compare "$W/b/summary.json" "$W/c/summary.json"
  assert_success
  assert_output --partial "new"
}

@test "compare: an assert dropped from a gate that ran is removed and blocks" {
  _res "$W/b/run-1/sk.json" 1 1
  mkdir -p "$W/c/run-1"
  printf '{"results":{"results":[{"testCase":{"description":"T1"},"gradingResult":{"componentResults":[{"pass":true,"assertion":{"type":"icontains","value":"A"}}]}}]}}\n' > "$W/c/run-1/sk.json"
  python3 "$PF" summarize "$W/b" >/dev/null; python3 "$PF" summarize "$W/c" >/dev/null
  run python3 "$PF" compare "$W/b/summary.json" "$W/c/summary.json"
  assert_failure 1
  assert_output --partial "removed"
}

@test "compare: a gate the candidate did not run is not-run and does not block" {
  _res "$W/b/run-1/sk.json" 1 1; _res "$W/b/run-1/other.json" 1 1; _res "$W/c/run-1/sk.json" 1 1
  python3 "$PF" summarize "$W/b" >/dev/null; python3 "$PF" summarize "$W/c" >/dev/null
  run python3 "$PF" compare "$W/b/summary.json" "$W/c/summary.json"
  assert_success
  assert_output --partial "not-run"
}

@test "compare --skill filters the table to one name" {
  _res "$W/b/run-1/sk.json" 1 1; _res "$W/b/run-1/other.json" 1 1; _res "$W/c/run-1/sk.json" 1 1
  python3 "$PF" summarize "$W/b" >/dev/null; python3 "$PF" summarize "$W/c" >/dev/null
  run python3 "$PF" compare "$W/b/summary.json" "$W/c/summary.json" --skill sk
  assert_success
  refute_output --partial "other|"
}

@test "disagree prints the share of keys whose rates differ" {
  _res "$W/a/run-1/sk.json" 1 1; _res "$W/z/run-1/sk.json" 1 0
  python3 "$PF" summarize "$W/a" >/dev/null; python3 "$PF" summarize "$W/z" >/dev/null
  run python3 "$PF" disagree "$W/a/summary.json" "$W/z/summary.json"
  assert_success
  assert_output "0.5"
}

@test "summarize exits 2 when the label dir has no runs" {
  mkdir -p "$W/empty"
  run python3 "$PF" summarize "$W/empty"
  assert_failure 2
  assert_output --partial "no run-* directories"
}

@test "compare: an STE rubric row is tracked and never blocks" {
  mkdir -p "$W/b/run-1" "$W/c/run-1"
  printf '{"results":{"results":[{"testCase":{"description":"T1"},"gradingResult":{"componentResults":[{"pass":true,"assertion":{"type":"llm-rubric","value":"file://../../eval/rubrics/ste.txt"}}]}}]}}\n' > "$W/b/run-1/sk.json"
  printf '{"results":{"results":[{"testCase":{"description":"T1"},"gradingResult":{"componentResults":[{"pass":false,"assertion":{"type":"llm-rubric","value":"file://../../eval/rubrics/ste.txt"}}]}}]}}\n' > "$W/c/run-1/sk.json"
  python3 "$PF" summarize "$W/b" >/dev/null; python3 "$PF" summarize "$W/c" >/dev/null
  run python3 "$PF" compare "$W/b/summary.json" "$W/c/summary.json"
  assert_success
  assert_output --partial "tracked"
  refute_output --partial "regressed"
}
