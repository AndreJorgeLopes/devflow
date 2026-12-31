#!/usr/bin/env bash
# promptfoo `exec:` provider for this skill's determinism asserts.
# promptfoo runs the exec command from THIS config's directory and validates the file
# locally, so it must be a local file — it then execs the shared headless runner with an
# absolute path (no CWD assumptions). Dev-only: excluded from the shipped plugin.
# DEVFLOW_EVAL=1 runs review in the throwaway fixture (a feature branch one commit ahead of
# main), so every run reviews the same small diff. Run from the repo root, it saw either an empty
# tree or this whole branch, and its output shape changed with that input.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export DEVFLOW_EVAL=1
exec bash "${here}/../../eval/lib/run-skill.sh" "$@"
