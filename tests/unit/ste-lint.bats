#!/usr/bin/env bats
# Unit tests for scripts/ste-lint.py and eval/lib/ste-assert.py.

setup() {
  load '../helpers/common'
  _common_setup
  load '../helpers/assertions'
  LINT="${DEVFLOW_ROOT}/scripts/ste-lint.py"
  FX="${DEVFLOW_ROOT}/tests/fixtures/ste"
}

teardown() { _common_teardown; }

# _get <json> <python-expr on d>
_get() { python3 -c "import json,sys; d=json.loads(sys.argv[1]); print($2)" "$1"; }

@test "good STE text passes with exit 0" {
  run python3 "$LINT" "$FX/good.md"
  assert_success
  run _get "$output" 'd["pass"]'
  assert_output "True"
}

@test "output has the six checks, each with value, limit, pass, examples" {
  run python3 "$LINT" "$FX/good.md"
  run _get "$output" 'sorted(k for k,v in d["checks"].items() if set(v)=={"value","limit","pass","examples"})'
  assert_output "['british_spelling', 'dashes', 'idioms', 'passive_rate', 'sentence_length', 'telegraphic_rate']"
}

@test "caveman text fails the telegraphic check with exit 1" {
  run python3 "$LINT" "$FX/caveman.md"
  assert_failure 1
  run _get "$output" 'd["checks"]["telegraphic_rate"]["pass"]'
  assert_output "False"
}

@test "em-dash and en-dash are counted" {
  printf 'The gate runs once \xe2\x80\x94 then it stops. Run it 2\xe2\x80\x935 times.\n' > "$BATS_TEST_TMPDIR/dash.md"
  run python3 "$LINT" "$BATS_TEST_TMPDIR/dash.md"
  assert_failure 1
  run _get "$output" 'd["checks"]["dashes"]["value"]'
  assert_output "2"
}

@test "a dash inside fenced code or inline code is ignored" {
  printf 'The tool reads the file.\n\n```\nx \xe2\x80\x94 y\n```\n\nThe value is `a \xe2\x80\x94 b` in code.\n' > "$BATS_TEST_TMPDIR/codedash.md"
  run python3 "$LINT" "$BATS_TEST_TMPDIR/codedash.md"
  run _get "$output" 'd["checks"]["dashes"]["value"]'
  assert_output "0"
}

@test "british spellings are counted" {
  run python3 "$LINT" "$FX/british.md"
  assert_failure 1
  run _get "$output" 'd["checks"]["british_spelling"]["value"]'
  assert_output "3"
}

@test "british spelling inside inline code is ignored" {
  run python3 "$LINT" "$FX/good.md"
  run _get "$output" 'd["checks"]["british_spelling"]["value"]'
  assert_output "0"
}

@test "idioms are counted" {
  run python3 "$LINT" "$FX/idioms.md"
  run _get "$output" 'd["checks"]["idioms"]["value"]'
  assert_output "3"
}

@test "passive sentences fail the passive check" {
  run python3 "$LINT" "$FX/passive.md"
  assert_failure 1
  run _get "$output" 'd["checks"]["passive_rate"]["value"]'
  assert_output "1.0"
}

@test "an active sentence is not passive" {
  run bash -c "printf 'The team runs the tests every day.\n' | python3 '$LINT'"
  run _get "$output" 'd["checks"]["passive_rate"]["value"]'
  assert_output "0.0"
}

@test "a 44-word sentence fails the length check" {
  run python3 "$LINT" "$FX/long.md"
  assert_failure 1
  run _get "$output" 'd["checks"]["sentence_length"]["value"]["max"]'
  assert_output "44"
}

@test "--max-words and --p90 change the limits" {
  run python3 "$LINT" "$FX/long.md" --max-words 50 --p90 50
  run _get "$output" 'd["checks"]["sentence_length"]["pass"]'
  assert_output "True"
}

@test "table rows are ignored" {
  run python3 "$LINT" "$FX/table.md"
  assert_success
}

@test "the approved voice sample passes" {
  run python3 "$LINT" "$FX/voice.md"
  assert_success
}

@test "a short label bullet is not telegraphic" {
  run bash -c "printf -- '- Owner: platform team lead today\n' | python3 '$LINT'"
  run _get "$output" 'd["checks"]["telegraphic_rate"]["value"]'
  assert_output "0.0"
}

@test "stdin input works" {
  run bash -c "cat '$FX/good.md' | python3 '$LINT'"
  assert_success
}

@test "a missing file exits 2" {
  run python3 "$LINT" "$BATS_TEST_TMPDIR/nope.md"
  assert_failure 2
  assert_output --partial "ste-lint:"
}

@test "empty input passes" {
  run bash -c "printf '' | python3 '$LINT'"
  assert_success
}

@test "ste-assert returns pass for good text and fail for caveman text" {
  run python3 -c "
import importlib.util, sys
spec = importlib.util.spec_from_file_location('sa', '${DEVFLOW_ROOT}/eval/lib/ste-assert.py')
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
good = m.get_assert(open('$FX/good.md').read(), {})
bad = m.get_assert(open('$FX/caveman.md').read(), {})
print(good['pass'], bad['pass'], 'telegraphic_rate' in bad['reason'])"
  assert_output "True False True"
}

@test "imperative sentences found in real STE text are not telegraphic" {
  run python3 "$LINT" "$FX/imperatives.md"
  run _get "$output" 'd["checks"]["telegraphic_rate"]["value"]'
  assert_output "0.0"
}

@test "in a short text one sentence under the max does not fail the p90 limit" {
  run python3 "$LINT" "$FX/short-long.md"
  run _get "$output" 'd["checks"]["sentence_length"]["pass"]'
  assert_output "True"
}
