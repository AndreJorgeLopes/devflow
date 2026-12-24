# Feature: ASD-STE100 output register + writing-for-agents pass

Design: `docs/plans/2026-09-28-ste-writing-style-design.md` (local only, approved 2026-09-28).

## Problem Statement

Agent output has no defined register. At present one plugin (caveman, level ultra) forces a telegraphic register on every turn. That register is short but not clear: it drops articles, premises and connectives. We want human-facing output to use **ASD-STE100 Simplified Technical English** as the base, with André's personal voice on top where a voice rule applies.

Separately, the documents that agents read (devflow skills, `~/.claude/CLAUDE.md`, hand-written skills) contain no-ops, duplicated rules and old incident stories. These cost context on every turn. We want to prune them with the **writing-for-agents** method (mattpocock/skills) without losing behavior.

Both changes can silently make results worse. The current eval gates cannot detect this, because every gate run loads the full user config (caveman hooks and the 1304-line CLAUDE.md). So a skill change and a config change cannot be told apart.

## Proposed Solution

1. **Isolate the eval gates** so that each run loads exactly one known CLAUDE.md snapshot and no user hooks or plugins. Record a baseline.
2. **Add the STE output layer**: one leading-word line in CLAUDE.md and in the devflow template, a token pointer in the doc-producing skills, two vendored MIT skills (`orwell-writing`, `writing-for-agents`), and a deterministic `ste-lint` checker plus an `llm-rubric`. Turn off caveman auto-activation.
3. **Run the writing-for-agents pass** on devflow skills, on `~/.claude/CLAUDE.md` and on hand-written `~/.claude` skills. Each file is gated before and after, and reverted if a gate regresses.
4. **Clean up Hindsight memories** about writing style, with André's approval for each removal.

## Architecture Impact

devflow has no domain/application/infrastructure layers. The equivalent layers here:

- **Eval layer** (`eval/`, `scripts/`, `tests/unit/`): the pinned mode in `run-skill.sh`, `ste-lint`, the routing eval, the CLAUDE.md scenario probes, and the Langfuse tags.
- **Skill layer** (`skills/`, generated `devflow-plugin/`): 2 vendored skills, token pointers in 7 doc-producing skills, and pruned descriptions and bodies.
- **Template layer** (`templates/CLAUDE.md.tmpl`): one STE line.
- **User config layer** (outside the repo, yadm): `~/.claude/CLAUDE.md`, `~/.claude/settings.json` (caveman hooks), 25 hand-written skills, `andrejorgelopes-plugin`, the Obsidian vault, Hindsight.

![STE writing style architecture](./ste-writing-style-architecture.png)

## Diagram (plain language)

![STE writing style explained simply](./ste-writing-style-architecture-eli5.png)

## Technical Design

### T-A. Gate isolation (`eval/lib/run-skill.sh`)

- New env knob `SKILL_EVAL_PINNED=1` (default off, so current behavior stays the same until the gates opt in).
- When it is on, the `claude` invocation adds `--setting-sources project,local` and `--append-system-prompt-file "$SKILL_EVAL_CLAUDE_MD"`.
- `SKILL_EVAL_CLAUDE_MD` defaults to `eval/snapshots/claude-md/current.md`. Snapshots are gitignored because they copy a private file. A helper `eval/lib/snapshot-claude-md.sh <label>` copies `~/.claude/CLAUDE.md` to `eval/snapshots/claude-md/<label>.md`. The devflow template is available as a public snapshot: `templates/CLAUDE.md.tmpl`.
- The `determinism` Make target exports `SKILL_EVAL_PINNED=1`.
- Fallback, if the verify-first probes fail: build a temporary `CLAUDE_CONFIG_DIR` that holds only the auth material and the snapshot, and point the run at it.
- New knob `SKILL_EVAL_OUTPUT=stream-json` adds `--output-format stream-json --verbose`. The routing eval uses it.

Verify-first probes (they block T-A):

| # | Claim | Probe | Pass condition |
|---|---|---|---|
| P1 | `--setting-sources project,local` does not load the user CLAUDE.md | Pinned run: "print the value of the marker in your instructions". The marker exists only in a test snapshot. | Marker present with the snapshot, absent without it. A marker unique to `~/.claude/CLAUDE.md` is absent. |
| P2 | User hooks do not run | Pinned run, inspect stdout | No `CAVEMAN MODE` or `hindsight recall` hook text. |
| P3 | Auth works | Same run | Exit 0 with a model reply. |
| P4 | A fired skill is visible in the stream | Stage skill X, send a natural-language prompt that must fire X, use `stream-json` | A `tool_use` with `name: "Skill"` and `input.skill` equal to X. |
| P5 | promptfoo `skill-used` works with an exec provider | Minimal config | The assert passes on P4 output, or we record that it does not and use a `javascript` assert that parses the stream. |

### T-B. Baseline

- `eval/lib/baseline.sh <label> [N]` runs `make determinism` N times (default 3) with `SKILL_EVAL_PINNED=1`, writes promptfoo JSON results to `eval/results/<label>/run-<i>.json` (gitignored), and computes the pass rate per assert into `eval/results/<label>/summary.json`.
- `eval/lib/compare.sh <baseline-label> <candidate-label>` prints a table per skill and assert: baseline rate, candidate rate, flap band (max minus min over the baseline runs), and verdict `ok` or `regressed`. `regressed` = candidate rate lower than the baseline minimum. Exit code 1 if any assert regressed.
- Every run pushes scores to Langfuse through the existing `eval/lib/eval-and-push.sh`, with tags `workstream:<w>` and `variant:<label>`.

### T-C. `ste-lint` (`scripts/ste-lint.py`)

- Python 3 standard library only (`readable-doc/textstyle.py` sets the precedent for Python in this repo).
- Input: a file path or stdin. Output: JSON `{"pass": bool, "checks": {<name>: {"value", "limit", "pass", "examples": [...]}}}`. Exit 0 when it passes, 1 when it fails, 2 on a usage error.
- It strips fenced code, inline code, URLs, markdown tables, headings, link targets and HTML tags before it checks anything.
- Sentence split: on `.`, `?`, `!` or a newline followed by a list marker. Each list item is one sentence.
- Checks and defaults (all limits can be changed with flags):

| Check | Default limit | Note |
|---|---|---|
| `sentence_length` | 90th percentile 25 words or less, max 35 | The STE limits (20 procedural, 25 descriptive) are checked against the current ASD-STE100 issue in T-C.0. The percentile form avoids a hard fail on one long sentence. |
| `passive_rate` | 15% of sentences or less | Heuristic: a form of "be" followed by a word that ends in `-ed`/`-en` or is on an irregular-participle list. |
| `dashes` | 0 em-dashes (U+2014), 0 en-dashes (U+2013) | Hard rule. |
| `british_spelling` | 0 hits | Word list: `-ise/-ising/-isation` stems from a curated list, `behaviour`, `colour`, `favour`, `organisation`, `summarise`, `prioritise`, `analyse`, `centre`, `licence` (noun is allowed only in British). |
| `idioms` | 0 hits | Curated list, for example "at the end of the day", "low-hanging fruit", "moving forward", "circle back", "deep dive", "game changer". |
| `telegraphic_rate` | 20% of sentences or less | A sentence of 4 or more words that has no article and no auxiliary verb and no pronoun, or that uses `→` inside prose. This detects caveman output. |

- T-C.0: before the limits are fixed, confirm the ASD-STE100 sentence-length rules from a primary source (ASD-STE100 issue text or the official ASD summary). Record the source in a comment in the script. If no primary source is available, keep the defaults above and write that they are project limits, not STE limits.
- bats tests in `tests/unit/ste-lint.bats`: one passing and one failing fixture for each check; code blocks and inline code are ignored; the JSON shape; the exit codes.
- promptfoo integration: `eval/lib/ste-assert.py`, a promptfoo `python` assert that calls `ste-lint` on the output and returns `{pass, score, reason}`.

### T-D. STE `llm-rubric`

A shared rubric file `eval/rubrics/ste.txt` that the doc-producing gates reference with `type: llm-rubric` and `value: file://../../eval/rubrics/ste.txt`. Judge: haiku. It checks: one term for one thing, instructions as direct commands, the premise stated, and no telegraphic fragments. The rubric does not check tone. The voice layer is allowed.

### T-E. Vendored skills

- `skills/writing-for-agents/SKILL.md` + `SKILL-MECHANICS.md`, from `mattpocock/skills` at `c55ee46073ed923f86ce59a5eb3b6d895095d1b7`.
- `skills/orwell-writing/SKILL.md`, from `tamdogood/builder-essential-skills` at `1be9984bdafbb68eaff400bdd82773a1d41ee7ec`.
- Each directory gets `LICENSE` (the upstream MIT text) and `UPSTREAM.md` (source URL, commit SHA, date, and the list of local changes, which must be empty at first).
- The frontmatter has only `name` + `description`, so `scripts/build-skills.sh` accepts it without changes.
- `skills/registry.json` gets 2 entries (category `writing`, layer 4).
- `make skills-sync`, then `make skills-check`.

### T-F. STE layer text

- `templates/CLAUDE.md.tmpl`: add under Process Discipline one line: "Write human-facing output (docs, tickets, PR/MR text, chat replies, code comments) in ASD-STE100 Simplified Technical English with American spelling. For long-form drafting or revision, use the `orwell-writing` skill."
- 7 doc-producing skills (`write-spike`, `readable-doc`, `readable-doc-spike`, `create-pr`, `review-document`, `review`, `spec-feature`): add or merge one line in the style section: "Output register: ASD-STE100 (long-form: `orwell-writing`)." When a skill already has a style section (for example `readable-doc` "Style"), the line merges into it. Existing voice or format rules stay.
- `~/.claude/CLAUDE.md` (Implementation Plan step 9, outside the repo): an "Output register" block near the top, with the exact text from the design. One pointer line in the MR/PR review voice section and in `~/.claude/skills/self-review/SKILL.md`.

### T-G. Caveman auto-activation off (`~/.claude/settings.json`)

- Remove the SessionStart hook entry that runs `caveman-activate.js` and the UserPromptSubmit entry that runs `caveman-mode-tracker.js`.
- Set the caveman default level or always-on flag to off, wherever the plugin reads it (the `caveman` block in `settings.json`).
- Keep `caveman@caveman` enabled, so `/caveman` still works when typed. If the plugin registers its own hooks from the plugin manifest (and not from `settings.json`), disable the plugin and keep the bare `~/.claude/skills/caveman*` skills. Check this with a fresh session.
- Take a backup of `settings.json` first. Commit with yadm.

### T-H. Routing eval (description edits)

- `eval/routing/cases.yaml`: for each devflow skill, 2 or 3 natural-language prompts that must fire it, and 1 near-miss that must not fire it.
- `eval/lib/run-routing.sh`: stage ALL devflow skills at once as project skills (so they compete, the same as in real use), run the prompt with `SKILL_EVAL_PINNED=1` and `SKILL_EVAL_OUTPUT=stream-json`, and print the name of the first fired skill, or `none`.
- `eval/routing/promptfooconfig.yaml`: an `equals` assert on the printed name (or `skill-used` if P5 passes).
- Cost control: haiku for routing (routing does not depend on format adherence). Verify this against sonnet on the baseline. If the two disagree on more than 10% of cases, use sonnet.

### T-I. writing-for-agents pass: devflow skills (W2a)

- Order: all descriptions in one commit (gated by the routing eval), then the bodies, one skill per commit.
- For each body: when there is no `determinism.promptfooconfig.yaml`, write a minimal gate first (one test case: the skill's final artifact shape plus 1 or 2 required tokens). This follows the existing pattern and the side-effect rules (`SIDE_EFFECT_SKILLS`, `DEVFLOW_EVAL`).
- The rules given to the pass agent are in the design ("Rules given to every subagent, word for word"). They are copied into `eval/rubrics/w2-pass-rules.md`, so that every subagent reads the same file.
- Keep or revert: `compare.sh` for that skill must show no `regressed` assert. A separate reviewer agent must approve the diff.
- Measure the always-loaded size before and after: the sum of the word counts of all `description` fields (a script prints it: `scripts/context-load.sh`).

### T-J. writing-for-agents pass: `~/.claude/CLAUDE.md` (W2b, outside the repo)

- Rule inventory: `eval/lib/rule-inventory.sh <file>` sends a fixed extraction prompt (sonnet) that returns a JSON list of atomic rules `{id, rule, section, kind: hard|recipe|preference|why}`. It runs on the baseline and on the candidate. `eval/lib/rule-diff.py` matches the rules by meaning (judge assisted) and prints three lists: kept, merged, dropped. André reviews the dropped list and the merged list.
- Scenario probes: `eval/claude-md-probes/cases.yaml`, about 20 prompts, each for one load-bearing rule, with an `llm-rubric` for each. They run with `SKILL_EVAL_PINNED=1` and `SKILL_EVAL_CLAUDE_MD` set to the baseline snapshot, then to the candidate snapshot. The probe prompts ask the model what it would do (a dry run, no tools), so that no probe causes a side effect.
- Stories: each "Failure mode this rule prevents" paragraph becomes 1 or 2 sentences. The full paragraphs move word for word to `~/Documents/obsidian-vault/claude/claude-md-incidents.md` under the same headings. Each compressed rule ends with a pointer: `(incident: vault claude/claude-md-incidents.md#<anchor>)`. Then commit the vault change and push it, after the remote check.
- Constraints: one flat file (no split), managed blocks are not edited, protected rules are never deleted.

### T-K. writing-for-agents pass: hand-written skills (W2c, outside the repo)

- The target list is the 25 directories under `~/.claude/skills` that are not symlinks, have no `.omc-managed` file and have no `.git`. It also includes `~/dev/andrejorgelopes-plugin/skills/{mr-preview,remember}`.
- Gate: a light version of T-I. For each skill, one test case (run the skill with `DEVFLOW_EVAL`-style dry-run inputs where the skill has side effects, or skip the behavior gate and use only the routing and description check when a safe run is not possible). A skill that has no safe gate gets description-only edits.
- The plugin: bump the version in `plugin.json` + `marketplace.json`, run `claude plugin update andrejorgelopes@<marketplace>`, and confirm that the skill appears.

### T-M. Memories (W3)

- `recall` with 4 queries (em-dash, voice, formatting, writing style). Build a table of memory id, text, and a proposed action (keep, merge into canonical, invalidate).
- André approves the table with `AskUserQuestion`. Only then `invalidate_memory` (never `delete`).
- `retain` one canonical memory with tags `hard-rule, writing, convention`.

## Constraints & Decisions

- Human-facing output: STE base plus the voice layer (D2). American spelling for new output (D3). Agent-facing text does not change to STE and is not respelled.
- devflow ships the STE rule. The personal voice stays in `~/.claude` (D4).
- `~/.claude/CLAUDE.md` stays one flat file (D9, from the 2026-08-24 decision).
- Style rules are enforced in code, not only in prompts (Hindsight: `scrub_review_prose` lesson, 2026-07-06).
- Only the repo-root `skills/` is edited. `make skills-sync` generates the plugin copies. `make skills-check` must pass.
- `build-skills.sh` accepts only `name` + `description` in frontmatter. The vendored skills fit this.
- promptfoo: one test case per skill run (each case re-runs the skill), no `(?m)` in regex, `PROMPTFOO_DISABLE_DB=true`, gates run in series only.
- Gate model: sonnet for skill runs, haiku for judges. Haiku for routing only if T-H confirms it.
- Side-effect skills run only with `DEVFLOW_EVAL=1` in the throwaway fixture.
- No write to any shared Aircall resource. The scenario probes are dry runs.
- Commits: devflow in one PR (normal, ready), additive commits, no force-push, "merge" means release. `~/.claude` with yadm. The vault with git after the remote check. No `Co-Authored-By` trailer (André's stated preference).
- No em-dashes in any new text.

## Acceptance Criteria

- [ ] AC1: With `SKILL_EVAL_PINNED=1`, a gate run loads only the chosen CLAUDE.md snapshot: probes P1 to P3 pass and are recorded in the verification ledger.
- [ ] AC2: `eval/results/baseline/summary.json` exists with N=3 runs for each of the 10 existing gates, and the scores are in Langfuse with `variant:baseline`.
- [ ] AC3: `scripts/ste-lint.py` passes its bats suite, ignores code, and fails the caveman sample and the em-dash sample from the fixtures.
- [ ] AC4: The doc-producing gates (`write-spike`, `review-document`, `review`, `create-pr`, plus new gates for `readable-doc`, `spec-feature`) include the `ste-lint` assert and the STE rubric, and they pass after W1.
- [ ] AC5: After W1, `compare.sh baseline w1` shows no `regressed` assert on the pre-existing asserts.
- [ ] AC6: `skills/writing-for-agents/` and `skills/orwell-writing/` exist with `LICENSE` and `UPSTREAM.md` (pinned SHA). `make skills-check` and `make test` pass.
- [ ] AC7: A fresh Claude Code session has no caveman auto-activation text, and it answers a plain question with a `ste-lint` pass. `/caveman` still works when typed.
- [ ] AC8: The routing eval passes on the baseline descriptions (that sets the reference), and after the description edits no skill's routing pass rate goes down. The total description word count is reported before and after.
- [ ] AC9: Every devflow skill body edited in W2a has a gate, shows no `regressed` assert, and has reviewer approval.
- [ ] AC10: The CLAUDE.md rule diff has zero dropped `hard` rules. André approves the dropped and merged lists. All scenario probes pass with the candidate snapshot at a rate no lower than with the baseline snapshot.
- [ ] AC11: Every incident story is present word for word in the vault file, the vault commit is pushed, and each compressed rule has its pointer.
- [ ] AC12: The W3 memory table is approved, the approved rows are invalidated, and one canonical memory exists.
- [ ] AC13: The final report gives the always-loaded token count (descriptions + CLAUDE.md) before and after.

## Non-goals

- Changing agent-facing text to the STE register, or respelling it.
- Strict STE conformance against the controlled dictionary.
- The `messaging-skills` team repo.
- Plugin-managed skills (OMC, superpowers, anthropic-skills, caveman).
- Splitting `~/.claude/CLAUDE.md` into jit-context files.
- Changing the jit-context files. They are non-authoritative copies. Rules removed from CLAUDE.md are not removed there in this pass.
- A `wait-what` skill (out of the approved scope, can come later).

## Edge Cases

- **Tables and bullet fragments**: `ste-lint` skips tables. A bullet item with no verb ("Owner: platform team") is a label, not a telegraphic sentence. The telegraphic check needs 4 or more words and no article, pronoun or auxiliary verb.
- **Quoted text and identifiers**: text in quotes that is longer than 3 words and error strings are left out of the checks. The voice layer (contractions, `:)`, lowercase start) must not fail `ste-lint`.
- **British spelling inside identifiers** (`normalise()` in code) is inside code spans and is skipped.
- **A gate that flaps in the baseline**: when an assert's baseline rate is below 2/3, it is marked `unstable` and does not block. It is listed in the report.
- **A skill that fires a different skill in routing** (for example `readable-doc` vs `readable-doc-spike`): the near-miss cases must include these sibling pairs.
- **Model drift during the work**: all comparisons pin the model id in `SKILL_EVAL_MODEL`. If the model changes, re-run the baseline.
- **Caveman plugin hooks come from the plugin, not from settings.json**: see T-G fallback.
- **`--setting-sources` also drops project settings the skill needs**: use `project,local` (not empty) so repo `.claude/` staging still works (P4 checks this).

## Testing Strategy

| Level | What | Tool |
|---|---|---|
| Unit | `ste-lint` checks, JSON shape, exit codes; `compare.sh` verdict logic; `context-load.sh` count | bats (`make test-unit`) |
| Contract | Plugin copies match the source; YAML frontmatter valid | `make skills-check`, `make test` |
| Behavior | Existing and new determinism gates, pinned, N=3 baseline vs final | promptfoo (`make determinism`) + `compare.sh` |
| Register | `ste-lint` assert + STE rubric on doc-producing gates | promptfoo `python` assert + `llm-rubric` |
| Routing | Right prompt fires the right skill; near-miss does not | promptfoo on stream-json |
| Context retention | CLAUDE.md rule-inventory diff + about 20 scenario probes, baseline vs candidate snapshot | `rule-inventory.sh`, promptfoo |
| History | Scores per workstream and variant | Langfuse |
| Review | A separate reviewer agent for each surface | Agent (code-reviewer / critic) |

## Implementation Plan

### W0: eval isolation + baseline
1. Verify-first probes P1 to P5. Record a verification ledger in this spec (append a section). Choose `--setting-sources` or the `CLAUDE_CONFIG_DIR` fallback from the results.
2. Implement T-A (pinned mode, snapshot helper, stream-json knob) + bats test for the argument building.
3. Implement T-B (`baseline.sh`, `compare.sh` + bats for the verdict logic). Add `eval/results/` and `eval/snapshots/` to `.gitignore`.
4. Take snapshot `baseline` of `~/.claude/CLAUDE.md`. Run the baseline (N=3). Push to Langfuse. Commit the tooling (not the results).

### W1: STE output layer
5. T-C.0 source check for the sentence limits. T-C `ste-lint` + fixtures + bats, and `ste-assert.py`.
6. T-D rubric file. Add the `ste-lint` assert and the rubric to the existing doc-producing gates. Write new minimal gates for `readable-doc` and `spec-feature`. Run them on the baseline to record the "before" STE scores (expected to fail).
7. T-E vendor the 2 skills (+ LICENSE, UPSTREAM.md, registry). `make skills-sync`, `make skills-check`.
8. T-F devflow text (template line + 7 token pointers). `make skills-sync`. Run the gates. `compare.sh baseline w1`.
9. T-G caveman off + T-F CLAUDE.md "Output register" block and the 2 pointer lines (yadm commit). Snapshot `w1`. Fresh-session check (AC7).

### W2a: devflow skills
10. T-H routing eval: cases for all 33 skills + 2 vendored, `run-routing.sh`, config. Record routing baseline. `scripts/context-load.sh` baseline.
11. Description pass (all skills, one commit), routing eval, reviewer approval.
12. Body pass, one skill per commit. Write a missing gate first. Gate, compare, reviewer, keep or revert. Order: the largest bodies first (`phase-handoff`, `write-spike`, `lock-tests`, `resolve-repo`, `review`, `finish-feature`, `orchestrate-epic`, `review-document`, `verify-first`, ...).

### W2b: CLAUDE.md
13. T-J tooling: `rule-inventory.sh`, `rule-diff.py`, the scenario probe cases. Run them on the baseline snapshot.
14. Move the stories to the vault (commit + push). Compress the stories in CLAUDE.md. Prune no-ops and duplicates. Snapshot `w2b`.
15. Rule diff + probes on `w2b`. André reviews. Yadm commit.

### W2c: hand-written skills
16. T-K per skill, light gates, reviewer. Plugin version bump + update + appearance check. Yadm and plugin repo commits.

### W3: memories
17. T-M table, André approval, invalidate, retain canonical.

### Finish
18. Final N=3 run on all gates, `compare.sh baseline final`, context-load report, open the devflow PR through `/devflow:finish-feature`.

## Verification ledger (W0, 2026-09-30)

Claude Code 2.1.246. All probes ran in a throwaway git directory with `env CLAUDECODE=""`.

| # | Claim | Bucket | Probe | Evidence |
|---|---|---|---|---|
| P1 | Pinned run loads only the snapshot | V | Step 2, control + candidate A | control: `PROBE_MARKER: NONE / Line 2: 48151`; pinned: `kestrel-7Q3Z / NONE` |
| P2 | No user hooks, plugins or MCP servers | V | Step 3, stream-json init + hook events | control: 12 plugins (incl. `caveman`), 44 MCP servers, 53 hook events, `caveman_text` True, `hindsight_text` True; pinned: plugins `[]`, mcp `[]`, 0 hook events, both texts False |
| P3 | Auth works | V | exit code of Step 2 | `exit=0` (after a CLI `claude auth login`; the CLI session had expired) |
| P4 | Fired skill visible in stream-json | V | Step 4 | `FIRED {'skill': 'review-document', 'args': 'doc.md'}` |
| P5 | promptfoo `skill-used` on exec output | V | Step 5 | fail: `Missing required skill(s): review-document. Actual skills: (none)`. The routing eval uses `first-skill.py` + `equals` instead. |
| P6 | User skills are not loaded | V | Step 3 `user_skill_defuddle` | control `True`, pinned `False`. The pinned run lists 50 slash commands, all built-in (for example `code-review`, `simplify`, `loop`). |
| P0a | `--append-system-prompt-file` is accepted | V | Step 0 | `kestrel-7Q3Z`, `exit=0` |
| P0b | An ANTHROPIC_API_KEY is available | V | Step 0 | `absent` |
| P7 | An llm-rubric can be graded by OAuth `claude` | V | Step 5b | rubric 1 pass, rubric 2 fail, each with a parsed reason |
| P7b | The real `judge.sh` (empty snapshot, pinned flags) grades an llm-rubric | V | p7.yaml with provider `exec: bash eval/lib/judge.sh` | rubric 1 pass, rubric 2 fail, each with a parsed reason |
| P8 | A pinned run keeps the permissions a skill needs | V | Task 2 smoke `resolve-repo`, pinned vs unpinned | pinned 2/3 (the run could not read `~/dev/aircall`), unpinned 3/3. Cause: `--setting-sources project,local` drops the user `permissions` block (`defaultMode` auto, allow rules). Fix: pinned mode also passes `--settings eval/snapshots/permissions.json`, a copy of only that block. Re-probe: `ls ~/dev/aircall` runs, plugins `[]`, mcp `[]`, 0 hook events. |

Chosen isolation mechanism: **A**, because it passes P1, P2, P3, P4 and P6 with no extra setup.
Judge provider: **exec judge.sh** (`eval/lib/judge.sh`, OAuth `claude`, haiku), because no API key is present and P7 passes.
Note: in read-only mode the gate runs from the repo root, so the repo's own `CLAUDE.md` still loads. It is the same for every variant, so it does not affect comparisons.
Note: `claude --print` waits 3 seconds for stdin when stdin is not a terminal. Runners redirect stdin from `/dev/null`.
