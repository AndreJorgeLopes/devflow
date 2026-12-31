#!/usr/bin/env bash
# baseline.sh <label> [N] [target ...]: run determinism gates N times in pinned mode, keep the
# promptfoo JSON of every run, write the per-assert summary, and push each run to Langfuse
# (best effort). A target is a skill name (skills/<name>/determinism.promptfooconfig.yaml) or a
# path to a promptfoo config (its name is the config's parent directory). No target = all skills.
#
# Env: SKILL_EVAL_CLAUDE_MD (snapshot, default current.md), SKILL_EVAL_MODEL, SKILL_EVAL_TIMEOUT (600), BASELINE_OVERWRITE=1,
#      EVAL_WORKSTREAM (Langfuse tag, default: the label up to its first '-').
set -euo pipefail
label="${1:?usage: baseline.sh <label> [N] [target ...]}"; shift
n="${1:-3}"; [[ $# -gt 0 ]] && shift
[[ "$label" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "baseline: bad label '$label'" >&2; exit 2; }
[[ "$n" =~ ^[1-9][0-9]*$ ]] || { echo "baseline: N must be a positive integer" >&2; exit 2; }
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; root="$(cd "$here/../.." && pwd)"
out="${root}/eval/results/${label}"
if [[ -d "$out" && "${BASELINE_OVERWRITE:-}" != "1" ]]; then
  echo "baseline: $out exists (set BASELINE_OVERWRITE=1 to replace it)" >&2; exit 2
fi
rm -rf "$out"

if [[ -f "$HOME/.config/zsh/secrets" ]]; then
  set -a; set +e
  # shellcheck disable=SC1091
  source "$HOME/.config/zsh/secrets" 2>/dev/null
  set -e; set +a
fi
# Pinned like the model id: 300 s (the run-skill.sh default) killed about 1 in 4
# finish-feature/review runs, while passing runs took up to 242 s.
export PROMPTFOO_DISABLE_DB=true SKILL_EVAL_PINNED=1 SKILL_EVAL_TIMEOUT="${SKILL_EVAL_TIMEOUT:-600}"
export LANGFUSE_HOST="${LANGFUSE_HOST:-http://localhost:3100}"
workstream="${EVAL_WORKSTREAM:-${label%%-*}}"

targets=("$@")
if [[ ${#targets[@]} -eq 0 ]]; then
  for cfg in "$root"/skills/*/determinism.promptfooconfig.yaml; do targets+=("$(basename "$(dirname "$cfg")")"); done
fi

for i in $(seq 1 "$n"); do
  mkdir -p "$out/run-$i"
  for t in "${targets[@]}"; do
    if [[ -f "$t" ]]; then cfg="$(cd "$(dirname "$t")" && pwd)/$(basename "$t")"; name="$(basename "$(dirname "$cfg")")"
    else cfg="$root/skills/$t/determinism.promptfooconfig.yaml"; name="$t"; fi
    [[ -f "$cfg" ]] || { echo "baseline: skip $t (no gate config)" >&2; continue; }
    echo "=== $label run $i/$n: $name ==="
    # Assert failures make promptfoo exit non-zero; they are data here, not an abort.
    npx -y promptfoo@latest eval -c "$cfg" --no-cache -j 1 --output "$out/run-$i/$name.json" || true
    if [[ -f "$out/run-$i/$name.json" && -n "${LANGFUSE_PUBLIC_KEY:-}" ]]; then
      LANGFUSE_EXTRA_TAGS="workstream:${workstream},variant:${label}" \
        bash "$here/langfuse-push.sh" "$out/run-$i/$name.json" "$name" "$label" \
        || echo "baseline: langfuse push failed for $name (continuing)" >&2
    fi
  done
done
python3 "$here/pf_summary.py" summarize "$out" > /dev/null
echo "baseline: wrote $out/summary.json"
