#!/usr/bin/env python3
"""rule-diff <base.json> <cand.json> [--judge-cmd CMD]: match two atomic-rule lists.

Exact matches (normalized text) are kept first. The judge maps each remaining base rule to one
candidate rule id or null. It gets the unmatched rules in batches of BATCH, so one reply never
has to hold hundreds of entries. Output JSON: kept, merged, dropped, added, dropped_hard.
Exit 1 when a rule of kind "hard" is dropped, 2 when the judge reply is not valid JSON."""
import json
import re
import shlex
import subprocess
import sys

BATCH = 40


def norm(s):
    return re.sub(r"\s+", " ", re.sub(r"[^\w\s]", "", s.lower())).strip()


def judge_prompt(unmatched, cand):
    lines = ["Match each BASE rule to the one CANDIDATE rule that keeps its meaning, or null if no",
             "candidate rule keeps it. A candidate rule can keep several base rules. Reply with ONLY",
             'JSON: {"matches": {"<base id>": "<candidate id or null>"}}.', "", "BASE:"]
    lines += [f"{r['id']}: {r['rule']}" for r in unmatched]
    lines += ["", "CANDIDATE:"] + [f"{r['id']}: {r['rule']}" for r in cand]
    return "\n".join(lines)


def main(argv):
    base = json.load(open(argv[0]))
    cand = json.load(open(argv[1]))
    judge_cmd = argv[argv.index("--judge-cmd") + 1] if "--judge-cmd" in argv else "bash eval/lib/judge.sh"
    by_text = {norm(r["rule"]): r["id"] for r in cand}
    mapping, unmatched = {}, []
    for r in base:
        cid = by_text.get(norm(r["rule"]))
        if cid:
            mapping[r["id"]] = cid
        else:
            unmatched.append(r)
    for start in range(0, len(unmatched), BATCH):
        batch = unmatched[start:start + BATCH]
        proc = subprocess.run(shlex.split(judge_cmd), input=judge_prompt(batch, cand), capture_output=True, text=True)
        try:
            reply = json.loads(re.search(r"\{.*\}", proc.stdout, re.S).group(0))["matches"]
        except (AttributeError, ValueError, KeyError):
            print(f"rule-diff: judge reply is not valid JSON: {proc.stdout[:200]!r}", file=sys.stderr)
            return 2
        for r in batch:
            mapping[r["id"]] = reply.get(r["id"])
    groups = {}
    for bid, cid in mapping.items():
        if cid:
            groups.setdefault(cid, []).append(bid)
    kept = sorted(b for c, bs in groups.items() if len(bs) == 1 for b in bs)
    merged = [{"cand": c, "base": sorted(bs)} for c, bs in sorted(groups.items()) if len(bs) > 1]
    dropped = sorted(b for b, c in mapping.items() if not c)
    added = sorted(r["id"] for r in cand if r["id"] not in groups)
    kinds = {r["id"]: r.get("kind") for r in base}
    dropped_hard = sum(1 for b in dropped if kinds.get(b) == "hard")
    print(json.dumps({"kept": kept, "merged": merged, "dropped": dropped, "added": added,
                      "dropped_hard": dropped_hard}))
    return 1 if dropped_hard else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
