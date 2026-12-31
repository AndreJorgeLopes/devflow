# devflow Skill Observability

Two layers, decoupled:

1. **Eval (promptfoo)** — runs a skill headlessly, asserts on output, judges,
   compares versions. **This is the primary "is v2 better than v1" loop.** Works
   now, no external setup.
2. **Tracing (Langfuse)** — optional persistent run history. Blocked on manual
   setup (see below).

## 1. Eval harness (promptfoo) — WORKING

```bash
cd eval
npx -y promptfoo@latest eval        # run all tests
npx -y promptfoo@latest view        # visual side-by-side matrix in browser
```

- `exec: bash lib/run-skill.sh` tests the skill from the current checkout. It uses `SKILL_EVAL_HARNESS`, then `DEVFLOW_AGENT`, then an active session marker. In a standalone shell it prefers `omp` when installed. Supported runners: `omp`, `claude` (`claude-code`), `opencode`, `codex`, and `pi`. A selected runner's error does not trigger a different runner.
- Set `SKILL_EVAL_MODEL` only to override the selected runner's model. Claude defaults to `sonnet`; other runners use their configured defaults. `SKILL_EVAL_TIMEOUT` defaults to 300 seconds. Each runner requires its own authentication. For example, `SKILL_EVAL_HARNESS=omp make determinism SKILL=verify-first` does not require Claude login.
- `SKILL_EVAL_PINNED=1` loads one CLAUDE.md snapshot and no user context files or MCP. `make determinism` and `baseline.sh` set it. It works with `claude`, `omp`, and `pi`; `opencode` and `codex` stop with an error, so use `SKILL_EVAL_PINNED=0 make determinism` for them.
- A skill with side effects requires `DEVFLOW_EVAL=1`. The runner uses a disposable repository and restricts tools. The epic eval uses synthetic issues and runs the candidate scheduler before passing its output to the agent. Isolated OpenCode runs do not load user configuration. Supply a supported model and its credentials if there is no default in that environment. If inherited session markers conflict and the process tree does not identify a harness, set `SKILL_EVAL_HARNESS`.
- Assertions: deterministic (`is-json`, `regex`, `contains`, `json-schema`,
  `javascript`) + LLM-judge (`llm-rubric`, `g-eval`).
- **Version compare (vN vs vN+1):** add a second provider that runs the prior
  skill version (e.g. a worktree checked out at the previous tag), give each a
  `label`; `view` renders them as side-by-side columns. Keep both as columns in
  ONE config — promptfoo's cross-run *saved* diff is weak (issue #1025).

Proven on first run: `resolve-repo` PASS; a raw-JSON test FAIL because the model
wraps output in ```json fences — a genuine determinism finding, exactly what the
audit targets.

## 2. Langfuse tracing — REQUIRES MANUAL SETUP (cannot be automated)

The running container is **`langfuse/langfuse:2`** (verified). Empirically:
- `POST /api/public/otel/v1/traces` → **404** — v2 has **no OTLP receiver**.
  Native Claude Code OTel-trace ingestion needs **Langfuse v3** (adds
  ClickHouse + Redis + MinIO — a 6-service stack).
- `POST /api/public/ingestion` → **401** — present, but needs project API keys
  that can ONLY be created in the web UI.

### As built (v3 stack + OTel collector)

`docker/docker-compose.yml` now runs **Langfuse v3** (`langfuse/langfuse:3` web +
worker + ClickHouse + Redis + MinIO) plus an **OTel Collector**. Secrets live in
`docker/.env` (gitignored); the compose uses `${VAR:-dev-default}`.

Passive wiring (no per-session manual steps, works from terminal AND the desktop app):
```
Claude Code ── OTLP ──▶ otel-collector :4318 ── +Basic auth ──▶ langfuse-web /api/public/otel ──▶ ClickHouse
```
- `~/.claude/settings.json` `env` sets `CLAUDE_CODE_ENABLE_TELEMETRY=1`,
  `CLAUDE_CODE_ENHANCED_TELEMETRY_BETA=1`, `OTEL_TRACES_EXPORTER=otlp`,
  `OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf`, `OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4318`,
  + the `OTEL_LOG_*` content flags. **No secret in settings.json** — the collector
  ([docker/otel-collector-config.yaml](../docker/otel-collector-config.yaml)) holds
  the Basic-auth header, read from `docker/.env` (`LANGFUSE_OTEL_BASIC_AUTH`).
- Project + keys are seeded on a fresh DB via `LANGFUSE_INIT_*` (docker/.env), so the
  existing `pk-lf-…`/`sk-lf-…` keep working.
- `restart: unless-stopped` on every service → always-on across reboots.

### ✅ Working — verified end-to-end
A trace pushed to the collector lands in ClickHouse AND is returned by the read API:
`otel=200`, `read=200`, ClickHouse + `/api/public/traces` both show it. Images pinned
to **`langfuse/langfuse:3.200.0`** (web + worker, identical).

### Hard-won gotchas (do NOT regress)
1. **Inline the shared env on `langfuse-web` — do NOT use the `<<: *langfuse-env`
   merge.** Docker Compose silently dropped the merged vars (incl. `CLICKHOUSE_URL`)
   from web when mixed with explicit keys + `${}` interpolation. Without
   `CLICKHOUSE_URL`, web falls back to the legacy postgres `observations_view` (DROPPED
   in v3 by migration `20250221…`) → every read 500s. That single missing var caused
   ALL the "observations_view does not exist" + no-data symptoms — NOT a version bug.
2. **Project-name collision.** The main repo `~/dev/devflow/docker/` (original
   `langfuse:2` compose) and a worktree `docker/` both default to compose project
   **`docker`** → docker mixes their containers. Run compose with an explicit
   `-f <path> --project-directory <path>`, and once this branch merges to main the
   main compose IS v3 so the collision disappears.
3. **Recreate-rename race.** `docker compose up`/`restart` on `langfuse-web` (it has
   `container_name` + `depends_on: service_healthy`) can fail with
   `No such container <hash>_devflow-langfuse-web`, leaving the OLD container serving
   stale env. Fix: a **full `down` then fresh `up`** (a fresh CREATE has no rename), not
   a partial recreate.
4. **A blank `LANGFUSE_OTEL_BASIC_AUTH` in `docker/.env` fails SILENTLY and drops ALL
   Claude Code telemetry** (found 2026-07-30, after ~27 days of missing traces went
   unnoticed). If that var is unset/empty, `otel-collector` sends `Authorization: Basic `
   (nothing after it) to `langfuse-web`, which rejects every batch with HTTP 401 -
   `otel-collector` logs `Exporting failed. Dropping data.` and the CLI-facing symptom is
   `devflow trace-review run` quietly showing `"observations": 0` and zero attribution,
   with NO error surfaced anywhere the user would see. Diagnose: `docker logs
   devflow-langfuse-otel-collector-1 --since 1h | grep 401`. Fix: recompute the value
   (`base64("$LANGFUSE_PUBLIC_KEY:$LANGFUSE_SECRET_KEY")`, sourcing keys from
   `~/.config/zsh/secrets`) into `docker/.env`, then `docker compose up -d
   --force-recreate otel-collector` (env vars are baked at container creation - a plain
   `restart` does NOT re-read a changed `.env`). Verify by re-querying
   `/api/public/observations?name=claude_code.tool&orderBy=startTime.desc` for a
   just-now timestamp, not just by the absence of new 401s.

### Score-push bridge (feeds `devflow trace-review`'s score column)
Push a skill's quality score as a `devflow-eval` trace so trace-review can key it by
skill + timestamp (a per-skill-version score has no production trace id to join to):
```bash
# promptfoo pass-rate (varies only if the skill's config has a quality/judge assert)
cd eval && npx -y promptfoo@latest eval --output results.json
bash lib/langfuse-push.sh results.json <skill> [version]   # tags devflow-eval + skill:<name>

# tessl review score (varies with real quality — the signal that makes score-down meaningful)
score=$(tessl review run --workspace <ws> --json | python3 -c 'import sys,json;print(json.load(sys.stdin)["review"]["reviewScore"])')
bash lib/tessl-push.sh <skill> "$score" [version]          # normalises 0..100 -> 0..1
```
Both stamp `devflow-eval` + `skill:<name>` + metadata.skill_name; trace-review excludes
those eval traces from production cost/latency aggregation and only uses their scores.

**One-command pump** — `eval/lib/eval-and-push.sh <skill> [skill-dir] [version]` runs BOTH
evaluators and pushes BOTH scores (tessl review + promptfoo, each best-effort), so the
score column fills in one call. Call it from wherever a skill is reviewed
(create-skill / optimize-skill / a pre-PR gate) to keep the column fed automatically
instead of by hand.

**Recommendation:** promptfoo stays the primary deterministic eval gate; push the tessl
review score for the trace-review quality trend (shape-only promptfoo asserts sit at 1.0
and never flag). Langfuse gives passive run-history + the UI. Browse at http://localhost:3100.
