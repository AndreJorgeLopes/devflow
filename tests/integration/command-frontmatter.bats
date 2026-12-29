#!/usr/bin/env bats

load '../helpers/common'
load '../helpers/assertions'

setup() {
  _common_setup
  WORK="${BATS_TEST_TMPDIR}/repo"
  mkdir -p "$WORK/lib" "$WORK/devflow-plugin/.claude-plugin" "$WORK/skills/example"
  cp -R "$DEVFLOW_ROOT/scripts" "$WORK/scripts"
  cp "$DEVFLOW_ROOT/lib/"{utils,release,watch}.sh "$DEVFLOW_ROOT/lib/command-frontmatter.rb" "$WORK/lib/"
  printf '{"name": "devflow", "version": "0.30.0"}\n' > "$WORK/devflow-plugin/.claude-plugin/plugin.json"
  printf 'VERSION := 0.30.0\n' > "$WORK/Makefile"
  printf 'review|example\n' > "$WORK/scripts/flows.manifest"
}

teardown() { _common_teardown; }

generate() { bash "$WORK/scripts/build-skills.sh"; }
flows() { bash "$WORK/scripts/build-flows.sh"; }
description() {
  ruby -ryaml -e 'text = File.read(ARGV[0]); match = text.match(/\A---\s*\n(.*?)^---\s*$\n/m) or abort "missing frontmatter"; print YAML.safe_load(match[1]).fetch("description")' "$WORK/$1"
}
snapshot() {
  git -C "$WORK" init -q
  git -C "$WORK" add .
  git -C "$WORK" -c user.name=Test -c user.email=test@example.com commit -qm fixture
}

@test "generator decodes punctuation and quotes before adding a YAML badge" {
  cat > "$WORK/skills/example/SKILL.md" <<'EOF'
---
name: example
description: "A quote: \"yes\", #tag and a \\ path"
---

Body without changes.
EOF
  run generate
  assert_success
  run description devflow-plugin/commands/example.md
  assert_success
  assert_output '[0.30.0] A quote: "yes", #tag and a \ path'
  run tail -n 2 "$WORK/devflow-plugin/commands/example.md"
  assert_output $'\nBody without changes.'
}

@test "generator explains how to install a missing Ruby dependency" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  ln -s "$(command -v dirname)" "$BATS_TEST_TMPDIR/bin/dirname"
  ln -s "$(command -v jq)" "$BATS_TEST_TMPDIR/bin/jq"
  run env PATH="$BATS_TEST_TMPDIR/bin" /bin/bash "$WORK/scripts/build-skills.sh"
  assert_failure
  assert_output --partial 'ruby is required'
  assert_output --partial 'brew install ruby'
}

@test "generator keeps YAML 1.2 plain strings that resemble YAML 1.1 types" {
  for value in No Off 12:34 1e2e3 0b10; do
    printf '%s\n' '---' 'name: example' "description: $value" '---' '' 'Body.' > "$WORK/skills/example/SKILL.md"
    run generate
    assert_success
    run description devflow-plugin/commands/example.md
    assert_success
    assert_output "[0.30.0] $value"
  done
}

@test "generator accepts the explicit YAML string tag" {
  printf '%s\n' '---' 'name: example' 'description: ! Off' '---' '' 'Body.' > "$WORK/skills/example/SKILL.md"
  run generate
  assert_success
  run description devflow-plugin/commands/example.md
  assert_success
  assert_output '[0.30.0] Off'
}

@test "generator rejects an unresolved alias in the skill name" {
  printf '%s\n' '---' 'name: *missing' 'description: Original' '---' '' 'Body.' > "$WORK/skills/example/SKILL.md"
  run generate
  assert_failure
  assert_output --partial 'alias'
  assert [ ! -f "$WORK/devflow-plugin/skills/example/SKILL.md" ]
}

@test "generator rejects an alias nested inside the skill name" {
  printf '%s\n' '---' 'name: [*missing]' 'description: Original' '---' '' 'Body.' > "$WORK/skills/example/SKILL.md"
  run generate
  assert_failure
  assert [ ! -f "$WORK/devflow-plugin/skills/example/SKILL.md" ]
}

@test "generator rejects numeric YAML 1.2 descriptions" {
  for value in +0x20 -0o7 1e2; do
    printf '%s\n' '---' 'name: example' "description: $value" '---' '' 'Body.' > "$WORK/skills/example/SKILL.md"
    run generate
    assert_failure
    assert_output --partial 'description must be a string'
  done
}

@test "generator escapes control characters accepted through YAML escapes" {
  cat > "$WORK/skills/example/SKILL.md" <<'EOF'
---
name: example
description: "before\u007F\u0085\u009Fafter"
---

Body.
EOF
  run generate
  assert_success
  run description devflow-plugin/commands/example.md
  assert_success
  assert_output $'[0.30.0] before\x7f\xc2\x85\xc2\x9fafter'
}

@test "guard preserves escaped YAML noncharacters during reverse sync" {
  printf '%s\n' '---' 'name: example' 'description: Original' '---' '' 'Body.' > "$WORK/skills/example/SKILL.md"
  run generate
  assert_success
  run flows
  assert_success
  snapshot
  printf '%s\n' '---' 'description: "[0.30.0] before\uFFFE\uFFFFafter"' '---' '' 'Changed.' > "$WORK/devflow-plugin/commands/example.md"
  run bash "$WORK/scripts/skills-guard.sh"
  assert_success
  run description skills/example/SKILL.md
  assert_success
  assert_output $'before\xef\xbf\xbe\xef\xbf\xbfafter'
  run description devflow-plugin/commands/example.md
  assert_success
  assert_output $'[0.30.0] before\xef\xbf\xbe\xef\xbf\xbfafter'
}

@test "generator preserves multiline descriptions in flow copies" {
  cat > "$WORK/skills/example/SKILL.md" <<'EOF'
---
name: example
description: |-
  First: line
  Second # line
---

Body.
EOF
  run generate
  assert_success
  run flows
  assert_success
  for file in devflow-plugin/commands/example.md devflow-plugin/flows/review/commands/example.md; do
    run description "$file"
    assert_success
    assert_output $'[0.30.0] First: line\nSecond # line'
  done
}

@test "version bump and regeneration preserve valid badges in commands and flows" {
  cat > "$WORK/skills/example/SKILL.md" <<'EOF'
---
name: example
description: 'A colon: and "quoted" text'
---

Body.
EOF
  run generate
  assert_success
  run flows
  assert_success
  run bash "$WORK/scripts/bump-version.sh" 0.31.0 "$WORK"
  assert_success
  for file in devflow-plugin/commands/example.md devflow-plugin/flows/review/commands/example.md; do
    run description "$file"
    assert_success
    assert_output '[0.31.0] A colon: and "quoted" text'
  done
  run generate
  assert_success
  run description devflow-plugin/commands/example.md
  assert_output '[0.31.0] A colon: and "quoted" text'
}

@test "version bump leaves YAML examples in the command body unchanged" {
  cat > "$WORK/skills/example/SKILL.md" <<'EOF'
---
name: example
description: Original
---

```yaml
description: "[0.29.0] An example"
```
EOF
  run generate
  assert_success
  run flows
  assert_success
  run bash "$WORK/scripts/bump-version.sh" 0.31.0 "$WORK"
  assert_success
  for file in devflow-plugin/commands/example.md devflow-plugin/flows/review/commands/example.md; do
    run grep -F 'description: "[0.29.0] An example"' "$WORK/$file"
    assert_success
  done
}

@test "version bump repairs historical unquoted badges without altering body examples" {
  printf '%s\n' '---' 'name: example' 'description: Original' '---' '' 'Body.' > "$WORK/skills/example/SKILL.md"
  run generate
  assert_success
  printf '%s\n' '---' 'description: [0.30.0] Historical command' '---' '' 'description: "[0.29.0] Body example"' > "$WORK/devflow-plugin/commands/example.md"
  run bash "$WORK/scripts/bump-version.sh" 0.31.0 "$WORK"
  assert_success
  run description devflow-plugin/commands/example.md
  assert_success
  assert_output '[0.31.0] Historical command'
  run grep -F 'description: "[0.29.0] Body example"' "$WORK/devflow-plugin/commands/example.md"
  assert_success
}

@test "version bump repairs a legacy CRLF badge and preserves the body" {
  printf '%s\n' '---' 'name: example' 'description: Original' '---' '' 'Body.' > "$WORK/skills/example/SKILL.md"
  run generate
  assert_success
  printf '%s\r\n' '---' 'description: [0.30.0] Historical command' '---' '' 'description: "[0.29.0] Body example"' > "$WORK/devflow-plugin/commands/example.md"
  run bash "$WORK/scripts/bump-version.sh" 0.31.0 "$WORK"
  assert_success
  run description devflow-plugin/commands/example.md
  assert_success
  assert_output '[0.31.0] Historical command'
  run ruby -e 'abort "body changed" unless File.binread(ARGV[0]).end_with?("\r\ndescription: \"[0.29.0] Body example\"\r\n")' "$WORK/devflow-plugin/commands/example.md"
  assert_success
}

@test "version bump refuses missing frontmatter fence before changing any files" {
  printf '%s\n' '---' 'name: example' 'description: Original' '---' '' 'Body.' > "$WORK/skills/example/SKILL.md"
  run generate
  assert_success
  printf '%s\n' '---' 'description: "[0.30.0] Original"' '' '```yaml' 'description: "[0.29.0] Example"' '```' > "$WORK/devflow-plugin/commands/example.md"
  cp "$WORK/devflow-plugin/commands/example.md" "$BATS_TEST_TMPDIR/malformed"
  run bash "$WORK/scripts/bump-version.sh" 0.31.0 "$WORK"
  assert_failure
  run cmp "$BATS_TEST_TMPDIR/malformed" "$WORK/devflow-plugin/commands/example.md"
  assert_success
  run grep -Fx 'VERSION := 0.30.0' "$WORK/Makefile"
  assert_success
  run bash -c 'source "$1/lib/watch.sh"; check_version_consistency "$1"' _ "$WORK"
  assert_failure
}

@test "version checks and bumps use the block description rather than body examples" {
  printf '%s\n' '---' 'name: example' 'description: Original' '---' '' 'Body.' > "$WORK/skills/example/SKILL.md"
  run generate
  assert_success
  cat > "$WORK/devflow-plugin/commands/example.md" <<'EOF'
---
description: |-
  [0.29.0] Old badge
  Next line
---

```yaml
description: "[0.30.0] An example"
```
EOF
  run bash -c 'source "$1/lib/watch.sh"; check_version_consistency "$1"' _ "$WORK"
  assert_failure
  assert_output --partial 'example.md badge has 0.29.0'
  run bash "$WORK/scripts/bump-version.sh" 0.31.0 "$WORK"
  assert_success
  run description devflow-plugin/commands/example.md
  assert_success
  assert_output $'[0.31.0] Old badge\nNext line'
  run grep -F 'description: "[0.30.0] An example"' "$WORK/devflow-plugin/commands/example.md"
  assert_success
}

@test "version consistency detects a stale quoted command badge" {
  printf '%s\n' '---' 'name: example' 'description: Example' '---' '' 'Body.' > "$WORK/skills/example/SKILL.md"
  run generate
  assert_success
  printf 'VERSION := 0.31.0\n' > "$WORK/Makefile"
  run bash -c 'source "$1/lib/watch.sh"; check_version_consistency "$1"' _ "$WORK"
  assert_failure
  assert_output --partial 'example.md badge has 0.30.0'
}

@test "version consistency detects a stale flow badge" {
  printf '%s\n' '---' 'name: example' 'description: Example' '---' '' 'Body.' > "$WORK/skills/example/SKILL.md"
  run generate
  assert_success
  run flows
  assert_success
  sed 's/\[0\.30\.0\]/[0.29.0]/' "$WORK/devflow-plugin/flows/review/commands/example.md" > "$BATS_TEST_TMPDIR/edited"
  cp "$BATS_TEST_TMPDIR/edited" "$WORK/devflow-plugin/flows/review/commands/example.md"
  run bash -c 'source "$1/lib/watch.sh"; check_version_consistency "$1"' _ "$WORK"
  assert_failure
  assert_output --partial 'example.md badge has 0.29.0'
}

@test "guard reverse sync preserves multiline descriptions and removes the badge" {
  printf '%s\n' '---' 'name: example' 'description: Original' '---' '' 'Body.' > "$WORK/skills/example/SKILL.md"
  run generate
  assert_success
  run flows
  assert_success
  snapshot
  cat > "$WORK/devflow-plugin/commands/example.md" <<'EOF'
---
description: |-
  [0.30.0] Updated: "yes"
  More # details
---

Changed body.
EOF
  run bash "$WORK/scripts/skills-guard.sh"
  assert_success
  run description skills/example/SKILL.md
  assert_output $'Updated: "yes"\nMore # details'
  for file in devflow-plugin/commands/example.md devflow-plugin/flows/review/commands/example.md; do
    run description "$file"
    assert_output $'[0.30.0] Updated: "yes"\nMore # details'
  done
  run tail -n 2 "$WORK/skills/example/SKILL.md"
  assert_output $'\nChanged body.'
}

@test "guard preserves leading description whitespace after the badge" {
  printf '%s\n' '---' 'name: example' 'description: "  Original"' '---' '' 'Body.' > "$WORK/skills/example/SKILL.md"
  run generate
  assert_success
  run flows
  assert_success
  snapshot
  printf '\nEdited.\n' >> "$WORK/devflow-plugin/commands/example.md"
  run bash "$WORK/scripts/skills-guard.sh"
  assert_success
  run description skills/example/SKILL.md
  assert_output '  Original'
  run description devflow-plugin/commands/example.md
  assert_output '[0.30.0]   Original'
}

@test "guard validates all edits before writing any source and permits a retry" {
  for skill in example other; do
    mkdir -p "$WORK/skills/$skill"
    printf '%s\n' '---' "name: $skill" 'description: Original' '---' '' 'Body.' > "$WORK/skills/$skill/SKILL.md"
  done
  run generate
  assert_success
  run flows
  assert_success
  snapshot
  cp "$WORK/skills/example/SKILL.md" "$BATS_TEST_TMPDIR/example"
  cp "$WORK/skills/other/SKILL.md" "$BATS_TEST_TMPDIR/other"
  printf '%s\n' '---' 'description: |-' '  [0.30.0] Valid edit' '---' '' 'Changed.' > "$WORK/devflow-plugin/commands/example.md"
  printf '%s\n' '---' 'description: [0.30.0] Invalid: edit' '---' '' 'Changed.' > "$WORK/devflow-plugin/commands/other.md"
  run bash "$WORK/scripts/skills-guard.sh"
  assert_failure
  run cmp "$BATS_TEST_TMPDIR/example" "$WORK/skills/example/SKILL.md"
  assert_success
  run cmp "$BATS_TEST_TMPDIR/other" "$WORK/skills/other/SKILL.md"
  assert_success
  printf '%s\n' '---' 'description: "[0.30.0] Valid other edit"' '---' '' 'Changed.' > "$WORK/devflow-plugin/commands/other.md"
  run bash "$WORK/scripts/skills-guard.sh"
  assert_success
  run description skills/example/SKILL.md
  assert_output 'Valid edit'
  run description skills/other/SKILL.md
  assert_output 'Valid other edit'
}

@test "guard validates edited plugin skills before applying any staged edits" {
  for skill in example other; do
    mkdir -p "$WORK/skills/$skill"
    printf '%s\n' '---' "name: $skill" 'description: Original' '---' '' 'Body.' > "$WORK/skills/$skill/SKILL.md"
  done
  run generate
  assert_success
  run flows
  assert_success
  snapshot
  cp "$WORK/skills/example/SKILL.md" "$BATS_TEST_TMPDIR/example"
  cp "$WORK/skills/other/SKILL.md" "$BATS_TEST_TMPDIR/other"
  printf '%s\n' '---' 'description: "[0.30.0] Valid edit"' '---' '' 'Changed.' > "$WORK/devflow-plugin/commands/example.md"
  printf '%s\n' '---' 'name: other' 'description: Invalid: YAML' '---' '' 'Changed.' > "$WORK/devflow-plugin/skills/other/SKILL.md"
  run bash "$WORK/scripts/skills-guard.sh"
  assert_failure
  run cmp "$BATS_TEST_TMPDIR/example" "$WORK/skills/example/SKILL.md"
  assert_success
  run cmp "$BATS_TEST_TMPDIR/other" "$WORK/skills/other/SKILL.md"
  assert_success
}

@test "guard refuses an unresolved alias in an edited plugin skill" {
  printf '%s\n' '---' 'name: example' 'description: Original' '---' '' 'Body.' > "$WORK/skills/example/SKILL.md"
  run generate
  assert_success
  run flows
  assert_success
  snapshot
  cp "$WORK/skills/example/SKILL.md" "$BATS_TEST_TMPDIR/source"
  printf '%s\n' '---' 'name: *missing' 'description: Edited' '---' '' 'Body.' > "$WORK/devflow-plugin/skills/example/SKILL.md"
  run bash "$WORK/scripts/skills-guard.sh"
  assert_failure
  run cmp "$BATS_TEST_TMPDIR/source" "$WORK/skills/example/SKILL.md"
  assert_success
}

@test "guard refuses an alias nested inside an edited plugin skill name" {
  printf '%s\n' '---' 'name: example' 'description: Original' '---' '' 'Body.' > "$WORK/skills/example/SKILL.md"
  run generate
  assert_success
  run flows
  assert_success
  snapshot
  cp "$WORK/skills/example/SKILL.md" "$BATS_TEST_TMPDIR/source"
  printf '%s\n' '---' 'name: [*missing]' 'description: Edited' '---' '' 'Body.' > "$WORK/devflow-plugin/skills/example/SKILL.md"
  run bash "$WORK/scripts/skills-guard.sh"
  assert_failure
  run cmp "$BATS_TEST_TMPDIR/source" "$WORK/skills/example/SKILL.md"
  assert_success
}

@test "guard refuses malformed YAML and preserves both source and edited command" {
  printf '%s\n' '---' 'name: example' 'description: Original' '---' '' 'Body.' > "$WORK/skills/example/SKILL.md"
  run generate
  assert_success
  run flows
  assert_success
  snapshot
  cp "$WORK/skills/example/SKILL.md" "$BATS_TEST_TMPDIR/source"
  printf '%s\n' '---' 'description: [0.30.0] Broken: value' '---' '' 'Changed body.' > "$BATS_TEST_TMPDIR/edited"
  cp "$BATS_TEST_TMPDIR/edited" "$WORK/devflow-plugin/commands/example.md"
  run bash "$WORK/scripts/skills-guard.sh"
  assert_failure
  assert_output --partial 'refusing to fold'
  run cmp "$BATS_TEST_TMPDIR/source" "$WORK/skills/example/SKILL.md"
  assert_success
  run cmp "$BATS_TEST_TMPDIR/edited" "$WORK/devflow-plugin/commands/example.md"
  assert_success
}
