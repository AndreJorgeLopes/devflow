#!/usr/bin/env python3
"""pf_summary: per-assert pass rates over N promptfoo runs, and baseline-vs-candidate verdicts.

  summarize <label-dir>                    write <label-dir>/summary.json and print it
  compare <base.json> <cand.json> [--skill NAME]
                                           print a verdict table; exit 1 on regressed/removed
                                           (STE rubric rows are "tracked" and never block)
  disagree <a.json> <b.json>               print the share of shared keys whose rates differ

Layout: <label-dir>/run-<i>/<name>.json, each a promptfoo --output file.
Key: "<name>|<test description>|<assert type>|<assert value>".
"""
import glob
import json
import os
import sys

UNSTABLE_BELOW = 2 / 3
BLOCKING = {"regressed", "removed"}


def _key(name, desc, assertion):
    value = assertion.get("value", "")
    if not isinstance(value, str):
        value = json.dumps(value, sort_keys=True)
    return f"{name}|{desc}|{assertion.get('type', '?')}|{value}"


def read_run(path, name):
    """Return {key: bool} for one promptfoo output file."""
    with open(path, encoding="utf-8") as fh:
        data = json.load(fh)
    out = {}
    for res in (data.get("results") or {}).get("results") or []:
        case = res.get("testCase") or {}
        desc = case.get("description") or res.get("description") or "?"
        comps = (res.get("gradingResult") or {}).get("componentResults") or []
        if not comps:
            for a in case.get("assert") or []:
                out[_key(name, desc, a)] = False
            continue
        for c in comps:
            out[_key(name, desc, c.get("assertion") or {})] = bool(c.get("pass"))
    return out


def summarize(label_dir):
    runs = sorted(d for d in glob.glob(os.path.join(label_dir, "run-*")) if os.path.isdir(d))
    if not runs:
        print(f"pf_summary: no run-* directories in {label_dir}", file=sys.stderr)
        return 2
    names = sorted({os.path.basename(f)[:-5] for r in runs for f in glob.glob(os.path.join(r, "*.json"))})
    per_run = []
    for r in runs:
        got = {}
        for n in names:
            f = os.path.join(r, n + ".json")
            if os.path.isfile(f):
                got.update(read_run(f, n))
        per_run.append(got)
    keys = sorted({k for got in per_run for k in got})
    asserts = {}
    for k in keys:
        vals = [1 if got.get(k) else 0 for got in per_run]
        asserts[k] = {"runs": vals, "rate": round(sum(vals) / len(vals), 4),
                      "min": min(vals), "max": max(vals), "flap": max(vals) - min(vals)}
    summary = {"label": os.path.basename(os.path.normpath(label_dir)), "n_runs": len(runs), "asserts": asserts}
    with open(os.path.join(label_dir, "summary.json"), "w", encoding="utf-8") as fh:
        json.dump(summary, fh, indent=2, sort_keys=True)
    print(json.dumps(summary, indent=2, sort_keys=True))
    return 0


def _load(path):
    with open(path, encoding="utf-8") as fh:
        return json.load(fh)["asserts"]


# Asserts reported but never blocking: the haiku STE rubric flips between runs (2026-10-03).
TRACKED = ("|llm-rubric|file://../../eval/rubrics/ste.txt",)


def verdict(b, c, cand_ran_name, key=""):
    if key.endswith(TRACKED):
        return "tracked"
    if b is None:
        return "new"
    if c is None:
        return "removed" if cand_ran_name else "not-run"
    if b["rate"] < UNSTABLE_BELOW:
        return "unstable"
    if c["rate"] < b["min"]:
        return "regressed"
    return "ok"


def compare(base_path, cand_path, skill=None):
    base, cand = _load(base_path), _load(cand_path)
    cand_names = {k.split("|", 1)[0] for k in cand}
    keys = sorted(set(base) | set(cand))
    if skill:
        keys = [k for k in keys if k.split("|", 1)[0] == skill]
    worst = 0
    print(f"{'verdict':<10} {'base':>6} {'cand':>6} {'flap':>4}  assert")
    for k in keys:
        b, c = base.get(k), cand.get(k)
        v = verdict(b, c, k.split("|", 1)[0] in cand_names, k)
        if v in BLOCKING:
            worst = 1
        fmt = lambda x: "-" if x is None else f"{x['rate']:.2f}"
        flap = "-" if b is None else str(b["flap"])
        print(f"{v:<10} {fmt(b):>6} {fmt(c):>6} {flap:>4}  {k}")
    return worst


def disagree(a_path, b_path):
    a, b = _load(a_path), _load(b_path)
    shared = sorted(set(a) & set(b))
    if not shared:
        print("0.0")
        return 0
    diff = sum(1 for k in shared if a[k]["rate"] != b[k]["rate"])
    print(round(diff / len(shared), 4))
    return 0


def main(argv):
    if len(argv) >= 2 and argv[0] == "summarize":
        return summarize(argv[1])
    if len(argv) >= 3 and argv[0] == "compare":
        skill = argv[argv.index("--skill") + 1] if "--skill" in argv else None
        return compare(argv[1], argv[2], skill)
    if len(argv) >= 3 and argv[0] == "disagree":
        return disagree(argv[1], argv[2])
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
