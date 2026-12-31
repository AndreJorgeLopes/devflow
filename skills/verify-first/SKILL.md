---
name: verify-first
description: Use when asked to verify, stress-test, or prove a design assumption, requirement, or generated configuration before merge. Probes live APIs and browser state, checks rendered CI jobs, and records evidence and blockers in a plan's verification ledger.
---

# Verify First

**Core principle:** Verify each technical claim with a fresh test against the real system. Report only what the test proves. Documentation and prior knowledge help select the test; they are not test evidence.

> **Eval mode (`$DEVFLOW_EVAL`).** If `DEVFLOW_EVAL` is set, use only the throwaway fixture and follow the unattended path for blocked checks. Produce the normal verification ledger on stdout. Do not write the ledger into any spec or plan or run destructive or state-changing probes. Stop after printing the ledger.

## When to Use

- The user wants to stress-test a plan, design, or set of assumptions against reality.
- Before locking any architectural or technical decision.
- Before merging a change to generated or inherited configuration, including delivery pipelines and database migrations.
- The user says "verify first", "verify with practical tests", "prove it", "ground-truth this", or "test, don't assume".
- You catch yourself about to rely on "I already know this lib does X" / "this endpoint returns Y" / "FB no longer exposes Z" without having just tested it.

**Override:** If the user asks for practical tests, run the applicable checks even when you are sure of the answer. Use Step 3 if a check cannot run safely.

## Workflow

Turn this checklist into TodoWrite items at the start (one todo per step, plus one todo per `[B]` claim once enumerated). Do not skip a step because the claim "looks obvious".

- [ ] Step 1 — Enumerate every discrete technical claim
- [ ] Step 2 — Classify each claim into exactly one bucket: `[V]` / `[B]` / `[R]`
- [ ] Step 3 — Run the `[B]` tests now (BLOCKING) and capture real output as evidence
- [ ] Step 4 — Record the verification ledger in the spec/plan
- [ ] Step 5 — Maintain a library inventory for any well-solved-utility decision
- [ ] Step 6 — Never lock a decision without its classification visible

---

## Step 1 — Enumerate claims

From the current design / plan / assumption set, extract EVERY discrete technical claim as its own line. Examples of the granularity wanted:

- "FB uses Relay."
- "This lib supports streaming."
- "This endpoint returns a `nextToken`."
- "This CSS selector is stable across renders."
- "Node 25 has a prebuilt for `canvas@2`."

One claim per row. If a sentence bundles two claims, split it.

**Also enumerate requirement-coverage claims, not only technical ones.** A plan that silently drops a requirement living in the original design doc or ticket is the same failure mode as trusting an untested API — an unverified claim, here *"the plan captures everything the sources asked for."* Verify these against the ORIGINAL design doc + ticket ACs, **never against the plan** (the plan is a lossy compression of those sources, so checking the plan against itself proves nothing). Examples:

- "The plan covers every requirement in the design doc's *detail* sections, not just its summary / migration checklist."
- "Every acceptance criterion on the ticket maps to a task or a test."
- "This behavioral rule stated only in design prose (a batching / scoping / ordering constraint) is captured somewhere downstream."

Classify these with the same buckets: `[B]` = diff the plan/spec against the design doc and ticket section by section now; `[V]` only when the mapping supports the specific coverage claim. Record missing requirements as gaps, not as evidence of full coverage.

## Step 2 — Classify each claim

Tag each claim with EXACTLY ONE bucket:

| Tag | Bucket | Meaning |
|---|---|---|
| `[V]` | **VERIFIED** | A real test was JUST run and the expected behaviour was observed (browser exec, curl, REPL, unit spike, shell probe). Evidence is in hand. |
| `[B]` | **NEEDS-TEST-NOW** | The test is required now. It blocks reliance on the claim and becomes a TodoWrite item. If access or safety blocks the test, keep it `[B]` and use the blocked-check procedure. |
| `[R]` | **NEEDS-RUNTIME-DATA** | Only observable once the system is partially built (e.g. a specific error code seen only under load). Becomes a logged ledger item carrying: the test, the trigger, and the success criterion. |

Reading a doc, a blog, or recalling training knowledge does NOT move a claim to `[V]`. Only a freshly-run test does. A doc citation stays `[B]` until the probe runs.

## Step 3 — Run the `[B]` tests now

For each `[B]` claim, prefer the most direct real-system probe available:

- Browser JS exec (the FB/Relay case) over reading the framework's docs.
- `curl` / API call against the actual endpoint over reading the OpenAPI spec.
- A REPL or a throwaway unit spike over reasoning about the type signatures.
- A shell one-liner against the real binary / file over assuming flag behaviour.

1. **Test the failure that matters.** An HTTP 2xx, HTML title, bound port, startup log, or exit code 0 does not establish correct behavior. Check the rendered page and its console, response data, or another effect the consumer depends on. For browser selectors, use a stable role, ID, class, or DOM structure, not localized labels.
2. **Prove the detector works.** A checker that prints zero problems can look the same as one that did not run. Keep a known-bad input and observe the same check fail for the intended fault before trusting a clean result.
3. **Test absence independently.** Before refuting a claim from a negative result, run a probe that uses a different path to the feature. For example, if a browser global is absent, check the module loader for the module and inspect its live state. Leave the claim unverified if the probes cannot establish absence.
4. **Record the evidence and its limits.** Paste the actual output into the ledger: count, response body, exit code, or error. State only the claim that the probe can distinguish.

For worked probes, read [Verification examples](references/verification-examples.md) from the installed `verify-first` skill. If only the slash command is installed, resolve its real path (follow symlinks). From its `commands` directory, read `../skills/verify-first/references/verification-examples.md`.

### Verify the effective configuration

When a tool combines, renders, or generates configuration, use that tool to produce the exact candidate output. Assert the fields or commands the consumer uses in each affected context. Observe the same assertion fail for the intended fault on a known-bad revision or fixture. If the change has defaults, compare the results for unchanged inputs with the baseline. Report rendering, execution, and deployment as separate claims.

Inspect generated child output separately from its parent. In GitLab, static lint at the candidate SHA checks the configuration it expands in that context. If include or job rules depend on the pipeline source, ref, or inputs, require the effective configuration in the target context. For an affected child, get its generated YAML from the same revision and verify its expansion separately. Assert the intended step and preserved setup, rules, and dry-run or apply mode in the relevant jobs. See the GitLab commands in the verification examples.

### Handle a check that cannot run safely

- **High priority, the user or their decision owner is available, and interaction is permitted:** stop at the blocked gate. In your next message, address the available person directly. Lead with the blocked check and why it matters. Give the recommended option and its reason, then ask a direct question for the needed access, owner-run evidence, or decision. Wait for the answer before proceeding past the gate. A ledger row or a statement about what someone should do is not a request.
- **Otherwise, including unattended runs:** continue independent work. Leave the claim unverified and record the exact check, responsible owner or role, trigger, and success criterion.

Neither path approves a merge or deployment past the gate. A decision about the blocker is not verification evidence.

## Step 4 — Record the verification ledger

Write this table into the spec / plan. It is the durable artifact:

```markdown
## Verification Ledger

| Claim | Bucket | Test / probe | Evidence (or Trigger + Success criterion for [R]) |
|---|---|---|---|
| FB Marketplace exposes Relay | [V] | `CometRelayEnvironment...getRecordIDs()` in browser | 2488 records, 24 car listings w/ price+location+seller |
| Endpoint returns `nextToken` | [B] | `curl -s $URL \| jq .nextToken` | <paste real output> |
| Carrier emits error 131048 under throttle | [R] | grep Datadog for the code | Trigger: ≥1 prod hit in 30d. Success: the code appears. Until then: NOT relied on. |
```

Every claim from Step 1 appears in exactly one row with its bucket visible. For effective configuration, record the candidate revision and observed result, the known-bad result, and the unchanged default result when applicable. For an unavailable check, record the owner, trigger, and success criterion in the same row.

## Step 5 — Library inventory (anti "roll-your-own")

When the design needs a well-solved utility (fuzzy match, debounce, retry, date parsing, deep-equal), DO NOT hand-roll it. Pick a battle-tested library and record the choice in a library inventory table alongside the ledger:

```markdown
## Library Inventory

| Need | Chosen library | Why over hand-rolling |
|---|---|---|
| fuzzy match | fuse.js | edge cases (diacritics, scoring) already solved + tested |
| debounce | lodash.debounce | leading/trailing/maxWait semantics are subtle |
```

A hand-rolled utility for a solved problem is an unverified claim that "my version handles all the edge cases" — and you have not tested it.

## Step 6 — Lock nothing without its classification visible

A decision may NOT be locked, written into the plan as settled, or built upon while any claim it depends on is unclassified or still `[B]`-unrun. The ledger row must show `[V]` (with evidence) or `[R]` (with trigger + success criterion) before the decision is final. `[B]` is a blocker, not a state you ship.

`[R]` claims are deferred verifications, not closed ones. Carry each forward as an open item so it reaches `finish-feature`'s deferral-closure gate — it must be confirmed, explicitly accepted, or pulled in before the feature ships. An `[R]` that silently never closes is the same silent-deferral failure that gate exists to catch.

## When NOT to use this skill

- Pure brainstorming with no technical claims to ground yet — use `grill-me` first to surface the decision tree, then `verify-first` to ground each branch.
- The work is prose-only (a memo, a non-technical doc) with no testable system behavior.