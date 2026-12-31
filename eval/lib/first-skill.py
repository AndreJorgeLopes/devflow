#!/usr/bin/env python3
"""first-skill: read `claude --output-format stream-json` on stdin and print the bare name of the
first skill fired through the Skill tool (a `devflow:` style prefix is removed), or `none`."""
import json
import sys


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line.startswith("{"):
            continue
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if event.get("type") != "assistant":
            continue
        for item in (event.get("message") or {}).get("content") or []:
            if isinstance(item, dict) and item.get("type") == "tool_use" and item.get("name") == "Skill":
                skill = str((item.get("input") or {}).get("skill") or "").split(":")[-1]
                print(skill or "none")
                return 0
    print("none")
    return 0


if __name__ == "__main__":
    sys.exit(main())
