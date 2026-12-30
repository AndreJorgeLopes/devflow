#!/usr/bin/env bash
# promptfoo exec provider for the routing eval. promptfoo passes the rendered prompt as $1.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "${here}/../lib/run-routing.sh" "$1"
