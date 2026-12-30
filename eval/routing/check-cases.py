#!/usr/bin/env python3
"""check-cases <cases.yaml> <skills-dir>: every skill needs >= 2 `equals` and >= 1 `not-equals` case.
Parses the flat YAML list with a small reader (stdlib only): it reads `type:` and `value:` pairs."""
import os
import re
import sys


def main(cases_path, skills_dir):
    text = open(cases_path, encoding="utf-8").read()
    pairs = re.findall(r"type:\s*(not-equals|equals)\s*,?\s*\n?\s*value:\s*['\"]?([A-Za-z0-9_-]+)", text)
    pos, neg = {}, {}
    for kind, skill in pairs:
        (neg if kind == "not-equals" else pos)[skill] = (neg if kind == "not-equals" else pos).get(skill, 0) + 1
    skills = sorted(n for n in os.listdir(skills_dir) if os.path.isfile(os.path.join(skills_dir, n, "SKILL.md")))
    bad = [s for s in skills if pos.get(s, 0) < 2 or neg.get(s, 0) < 1]
    for s in bad:
        print(f"{s}: equals={pos.get(s, 0)} not-equals={neg.get(s, 0)}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1], sys.argv[2]))
