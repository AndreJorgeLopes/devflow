# Test Inventory: ste-writing-style

**Generated:** 2026-09-29
**Ticket:** TICKET-000
**Spec:** docs/specs/ste-writing-style.md
**Plan:** docs/plans/2026-09-28-ste-writing-style-plan.md

69 unit tests in 12 bats files. 67 are RED. 2 are GREEN guards (see the Status column). Every RED test fails for the right reason: the script under test does not exist yet (exit 127, or Python exit 2 with "can't open file"), or a real assertion mismatch. No test fails on a syntax, fixture-loading or framework error.

The ACs that need live runs (probes, baselines, user approvals) have no unit test. The last table lists the plan step that verifies each one.

## Coverage map (AC -> test)

| AC / spec item | Test file | Tests | Status |
|---|---|---|---|
| AC1, T-A: pinned mode builds the isolation argv | `tests/unit/pinned-args.bats` | "pinned_claude_args is empty when SKILL_EVAL_PINNED is unset"; "pinned mode adds setting-sources, strict MCP and the snapshot path"; "pinned mode returns 2 when the snapshot is missing"; "SKILL_EVAL_OUTPUT=stream-json adds stream-json and verbose"; "run-skill.sh passes the pinned args to claude" | RED |
| AC1, T-A: no regression of the default (unpinned) run | `tests/unit/pinned-args.bats` | "run-skill.sh unpinned passes no isolation flags" | GREEN (guard: it proves today's behavior, and it must stay green) |
| T-A: CLAUDE.md snapshot helper | `tests/unit/pinned-args.bats` | "snapshot-claude-md.sh copies the source to the label path"; "snapshot-claude-md.sh rejects a label with a slash" | RED |
| T-D (P7 fallback): exec judge for llm-rubric and rule-diff | `tests/unit/pinned-args.bats` | "judge.sh passes the prompt from $1 or from stdin to a pinned claude" | RED |
| AC2, AC5, T-B: per-assert summary over N runs | `tests/unit/pf-summary.bats` | "summarize computes the pass rate per assert over the runs"; "summarize counts a missing run file as a failed run"; "summarize counts a provider error (no componentResults) as all asserts failed"; "summarize exits 2 when the label dir has no runs" | RED |
| AC5, T-B: compare verdicts | `tests/unit/pf-summary.bats` | "compare: ok when the candidate matches a stable baseline"; "compare: regressed when the candidate is below the baseline minimum"; "compare: unstable baseline (below 2/3) does not block"; "compare: an assert absent from the baseline is new and does not block"; "compare: an assert dropped from a gate that ran is removed and blocks"; "compare: a gate the candidate did not run is not-run and does not block"; "compare --skill filters the table to one name" | RED |
| T-H: haiku vs sonnet routing agreement | `tests/unit/pf-summary.bats` | "disagree prints the share of keys whose rates differ" | RED |
| AC3, T-C: ste-lint checks | `tests/unit/ste-lint.bats` + `tests/fixtures/ste/*.md` | "good STE text passes with exit 0"; "output has the six checks, each with value, limit, pass, examples"; "caveman text fails the telegraphic check with exit 1"; "em-dash and en-dash are counted"; "a dash inside fenced code or inline code is ignored"; "british spellings are counted"; "british spelling inside inline code is ignored"; "idioms are counted"; "passive sentences fail the passive check"; "an active sentence is not passive"; "a 44-word sentence fails the length check"; "--max-words and --p90 change the limits"; "table rows are ignored"; "the approved voice sample passes"; "a short label bullet is not telegraphic"; "stdin input works"; "a missing file exits 2"; "empty input passes" | RED |
| AC4, T-C: promptfoo python assert | `tests/unit/ste-lint.bats` | "ste-assert returns pass for good text and fail for caveman text" | RED |
| AC4, T-I: new side-effect gates are guarded | `tests/unit/run-skill-side-effects.bats` | "run-skill.sh refuses readable-doc without DEVFLOW_EVAL"; "run-skill.sh refuses spec-feature without DEVFLOW_EVAL" | RED |
| AC6, T-E: vendored skills | `tests/unit/vendored-skills.bats` | "writing-for-agents is vendored with LICENSE, UPSTREAM.md and the pinned SHA"; "orwell-writing is vendored with LICENSE, UPSTREAM.md and the pinned SHA"; "vendored SKILL.md frontmatter has only name and description"; "registry lists both vendored skills in category writing" | RED |
| T-F: STE line in the template and 7 token pointers | `tests/unit/ste-pointers.bats` | "template carries the STE line once"; "each doc-producing skill carries the register pointer once" | RED |
| Global constraint: no new dashes in STE lines | `tests/unit/ste-pointers.bats` | "no new em-dash or en-dash in the STE lines" | GREEN (guard: trivially true until Task 8 adds the lines, then it checks them) |
| AC8, AC13, T-I: always-loaded size | `tests/unit/context-load.bats` | "counts single-line and folded descriptions, not bodies"; "counts skills that have a description"; "adds the CLAUDE.md words to the total" | RED |
| AC8, T-H: fired skill from stream-json | `tests/unit/first-skill.bats` | "prints the first fired skill, prefix removed"; "prints none when no skill fires"; "ignores non-JSON lines" | RED |
| AC8, T-H: routing cases cover every skill with a near-miss | `tests/unit/routing-cases.bats` | "passes when a skill has 2 equals and 1 not-equals case"; "fails when a skill has no near-miss"; "the real cases file covers every repo skill" | RED |
| AC10, T-J: rule diff | `tests/unit/rule-diff.bats` | "exact text matches are kept without the judge"; "two base rules mapped to one candidate rule are merged"; "a base rule mapped to null is dropped"; "a dropped hard rule makes the exit code 1"; "a judge reply that is not JSON exits 2"; "unmatched rules go to the judge in batches of 40 and the replies merge" | RED |
| AC11, T-J: incident stories move word for word | `tests/unit/incidents.bats` | "extract finds every incident paragraph with its section heading"; "verify passes when the vault file holds every paragraph"; "verify fails when a paragraph is changed"; "anchors prints a lowercase dash slug per section" | RED |
| T-K: gate an external skill dir | `tests/unit/run-skill-ext-dir.bats` | "SKILL_EVAL_SKILL_DIR stages an external skill and invokes it by name" | RED |

### ACs verified by live runs (no unit test)

| AC | Verified by |
|---|---|
| AC1 (probes P1 to P3 in the ledger) | Plan Task 1 (P0a to P7, with positive controls), Task 2 Step 8 smoke run |
| AC2 (baseline N=3, Langfuse `variant:baseline`) | Plan Task 4 Steps 3 to 5 |
| AC4 (STE asserts pass after W1) | Plan Task 8 Step 5 |
| AC5 (`compare.sh baseline w1` has no regressed row) | Plan Task 8 Step 5, Task 9 Step 6 |
| AC6 (`make skills-check`, `make test`) | Plan Task 7 Step 5 (contract checks that already exist) |
| AC7 (no caveman text in a fresh session, ste-lint pass, `/caveman` still works) | Plan Task 9 Steps 3 and 4b |
| AC8 (routing pass rate does not drop) | Plan Task 10 Step 9, Task 11 Step 2 |
| AC9 (every W2a body edit is gated and reviewed) | Plan Task 12 (PROC-LOOP) |
| AC10 (André approves the dropped and merged lists, probes pass) | Plan Task 13 Step 7 (extraction control), Task 14 Steps 4 and 5 |
| AC11 (vault commit pushed, pointers present) | Plan Task 14 Steps 1 and 2 |
| AC12 (memory table approved, invalidated, canonical retained) | Plan Task 16 |
| AC13 (token count before and after) | Plan Task 17 Step 2 |

## Considered but not added

- **`langfuse-push.sh` appends `LANGFUSE_EXTRA_TAGS`**: the script posts to a live Langfuse and has no dry-run seam. Adding one only for a test would be new flexibility that nobody asked for. Plan Task 4 Step 5 checks the tags through the Langfuse API instead.
- **`baseline.sh` and `compare.sh` end to end**: both are thin shells over `pf_summary.py`, which is fully unit-tested. A bats test would have to mock `npx promptfoo`, which tests the mock and not the behavior. Plan Task 4 runs them for real.
- **`run-routing.sh` end to end**: it needs a live `claude` run. Its parsing half (`first-skill.py`) is unit-tested, and probe P4 proves that the stream shows the fired skill.
- **`rule-inventory.sh` extraction quality**: an LLM step, so a unit test cannot assert it deterministically. Plan Task 13 Step 7 runs a control (two extractions of the same file must drop 0 hard rules).
- **promptfoo parsing a `judge.sh` reply**: this depends on promptfoo's grader parser. Probe P7 in Task 1 tests it against the real promptfoo.
- **`Makefile` `determinism` exports `SKILL_EVAL_PINNED=1`**: a one-line recipe change. The Task 2 Step 8 smoke run exercises it.
- **Every idiom and British word in the curated lists**: the tests cover one sample per pattern family (`-ise`, `-our`, `-isation`, 3 idioms). A test for each list entry would only repeat the list.
- **Telegraphic false positives on imperatives that are not in `IMPERATIVE_STARTS`**: calibration in Task 5 Step 8 adds a fixture when real text shows one. Predicting them now would be speculative.
- **Incident paragraphs of the kinds "Origin", "Empirical" and "Verified"**: the spec moves only "Failure mode ... prevents" paragraphs. The W2b pass handles the others as ordinary text.
- **`settings.json` caveman hook removal, yadm commits, the vault push, Hindsight invalidation**: these are outside the repo and each needs André's approval. They are verified by the AC7 fresh-session check and by the approval gates, not by unit tests.
- **The minimal gates added in W2a (Task 12)**: which skills get a gate is decided per skill during W2a. Each one is a promptfoo config that the task runs, not a bats test.

## Framework

bats-core 1.14.0 (`/opt/homebrew/bin/bats`), with `bats-support` and `bats-assert` in `tests/lib/` and shared helpers in `tests/helpers/{common,mocks,assertions}.bash`. Python 3 standard library for the scripts under test. GNU `timeout` at `/opt/homebrew/bin/timeout` (`run-skill.sh` needs it).

## Verification command

```bash
bats tests/unit/pinned-args.bats tests/unit/run-skill-side-effects.bats tests/unit/run-skill-ext-dir.bats \
  tests/unit/pf-summary.bats tests/unit/ste-lint.bats tests/unit/vendored-skills.bats tests/unit/ste-pointers.bats \
  tests/unit/context-load.bats tests/unit/first-skill.bats tests/unit/routing-cases.bats tests/unit/rule-diff.bats \
  tests/unit/incidents.bats
```

Each task in the plan runs only its own files plus the ones before it and the pre-existing suite (`$OLD_BATS` in the plan). The whole `make test-unit` is green only after Task 17.
