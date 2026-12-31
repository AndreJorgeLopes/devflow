"""promptfoo `python` assert: run scripts/ste-lint.py on the output under test.

Use in a config:  - type: python
                    value: file://../../eval/lib/ste-assert.py
"""
import json
import os
import subprocess
import sys

_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
_LINT = os.path.join(_ROOT, "scripts", "ste-lint.py")


def get_assert(output, context):
    proc = subprocess.run([sys.executable, _LINT], input=output or "", capture_output=True, text=True)
    if proc.returncode == 2:
        return {"pass": False, "score": 0.0, "reason": "ste-lint usage error: " + proc.stderr.strip()}
    result = json.loads(proc.stdout)
    checks = result["checks"]
    failed = [k for k, v in checks.items() if not v["pass"]]
    score = (len(checks) - len(failed)) / len(checks)
    if not failed:
        return {"pass": True, "score": score, "reason": "ste-lint: all checks pass"}
    detail = ", ".join(f"{k}={checks[k]['value']} (limit {checks[k]['limit']})" for k in failed)
    return {"pass": False, "score": score, "reason": "ste-lint failed: " + detail}
