#!/usr/bin/env python3
"""ste-lint: deterministic register checks for human-facing text (ASD-STE100 style).

These are project limits, not strict ASD-STE100 conformance: there is no controlled dictionary.
Code, tables, headings, URLs, HTML and long quotes are removed before any check.

Usage: ste-lint.py [FILE] [--p90 N] [--max-words N] [--passive R] [--telegraphic R]
Reads stdin when FILE is absent. Prints JSON. Exit 0 pass, 1 fail, 2 usage error.
"""
import argparse
import json
import math
import re
import sys

# Checked 2026-09-30: the asd-ste100.org About and FAQ pages (Issue 8, April 2021) give no
# sentence-length numbers, and the Issue 8 text itself is available only on request.
LIMITS_SOURCE = "project limits, not ASD-STE100 limits: no primary source states them"

BE = {"am", "is", "are", "was", "were", "be", "been", "being"}
AUX = BE | {"do", "does", "did", "have", "has", "had", "can", "could", "will", "would",
            "shall", "should", "may", "might", "must"}
ARTICLES = {"a", "an", "the"}
PRONOUNS = {"i", "you", "he", "she", "it", "we", "they", "me", "him", "her", "us", "them",
            "my", "your", "his", "its", "our", "their", "this", "that", "these", "those",
            "which", "who", "what"}
IMPERATIVE_STARTS = {"add", "ask", "call", "change", "check", "clean", "commit", "compare",
                     "confirm", "copy", "create", "delete", "edit", "fix", "give", "install",
                     "keep", "load", "make", "move", "open", "pass", "print", "prune", "push",
                     "put", "read", "remove", "return", "run", "see", "send", "set", "show",
                     "start", "stop", "take", "test", "turn", "update", "use", "verify", "write"}
IRREGULAR = {"begun", "bought", "broken", "brought", "built", "caught", "chosen", "cut",
             "done", "drawn", "driven", "forgotten", "found", "frozen", "given", "gone",
             "got", "gotten", "grown", "held", "hidden", "hit", "kept", "known", "left",
             "lost", "made", "met", "paid", "put", "read", "run", "said", "seen", "sent",
             "set", "shown", "sold", "spent", "split", "spoken", "stolen", "taken", "taught",
             "thought", "thrown", "told", "written"}
BRITISH = [
    r"\b(?:real|recogn|optim|custom|initial|normal|serial|minim|maxim|final|standard|util|apolog"
    r"|author|categor|emphas|visual|synchron|priorit|summar|organ|special|capital|general|local"
    r"|character|memor|sanit|token)is(?:e|ed|es|ing|ation|ations|er|ers)\b",
    r"\banalys(?:e|ed|es|ing)\b",
    r"\b(?:behavio|colo|favo|hono|labo|neighbo|flavo|humo|rumo)ur\w*\b",
    r"\bcentre(?:s|d)?\b",
    r"\blicences?\b",
    r"\bprogrammes?\b",
    r"\b(?:travell|cancell|labell|modell|signall|fuell)(?:ed|ing)\b",
]
IDIOMS = ["at the end of the day", "low-hanging fruit", "moving forward", "going forward",
          "circle back", "deep dive", "game changer", "game-changer", "touch base", "ballpark",
          "on the same page", "in the loop", "boil the ocean", "move the needle",
          "out of the box", "best of both worlds", "silver bullet", "heavy lifting",
          "double down", "rule of thumb", "no-brainer", "pain point", "it goes without saying",
          "needless to say", "at this point in time"]

# Below this many sentences the 90th percentile is the longest sentence, so one long sentence
# would fail the text. Short texts are held to the max limit only.
P90_MIN_SENTENCES = 10

WORD_RE = re.compile(r"[A-Za-z][A-Za-z'\u2019-]*")
LIST_RE = re.compile(r"^(?:[-*+]|\d+[.)])\s+")


def words(s):
    return WORD_RE.findall(s)


def strip_markup(text):
    text = re.sub(r"(?ms)^[ \t]*(```|~~~)[^\n]*\n.*?^[ \t]*\1[^\n]*$", " ", text)
    text = re.sub(r"(?ms)^[ \t]*(```|~~~).*\Z", " ", text)
    text = re.sub(r"<!--.*?-->", " ", text, flags=re.S)
    text = re.sub(r"<[^>\n]+>", " ", text)
    text = re.sub(r"`[^`\n]+`", " code ", text)
    text = re.sub(r"!\[[^\]]*\]\([^)]*\)", " ", text)
    text = re.sub(r"\[([^\]]+)\]\([^)]*\)", r"\1", text)
    text = re.sub(r"https?://\S+", " link ", text)
    text = re.sub(r"[\"\u201c]([^\"\u201d\n]*)[\"\u201d]",
                  lambda m: m.group(0) if len(m.group(1).split()) <= 3 else " quote ", text)
    out = []
    for line in text.split("\n"):
        s = line.strip()
        if s.startswith("|") or re.match(r"^#{1,6}\s", s) or re.match(r"^[-*_]{3,}$", s):
            out.append("")
            continue
        out.append(re.sub(r"\*+", "", re.sub(r"^>\s?", "", s)))
    return "\n".join(out)


def sentences(text):
    units, para = [], []

    def flush():
        if para:
            units.append(" ".join(para))
            para.clear()

    for line in text.split("\n"):
        if not line.strip():
            flush()
        elif LIST_RE.match(line):
            flush()
            units.append(LIST_RE.sub("", line))
        else:
            para.append(line.strip())
    flush()
    out = []
    for u in units:
        for s in re.split(r"(?<=[.?!])\s+|(?<=[:;][)(DP])\s+", u):
            if words(s):
                out.append(s.strip())
    return out


def is_label(s, w):
    head, sep, _ = s.partition(":")
    return bool(sep) and len(head.split()) <= 4 and len(w) <= 8


def telegraphic(s):
    if "\u2192" in s:
        return True
    w = [x.lower() for x in words(s)]
    if len(w) < 4 or is_label(s, w):
        return False
    if any("'" in x or "\u2019" in x for x in w):
        return False
    if w[0] in IMPERATIVE_STARTS:
        return False
    return not (set(w) & (ARTICLES | PRONOUNS | AUX))


def passive(s):
    w = [x.lower() for x in words(s)]
    for i, x in enumerate(w):
        if x in BE:
            j = i + 1
            while j < len(w) and (w[j].endswith("ly") or w[j] in {"not", "also", "then", "now"}):
                j += 1
            if j < len(w) and ((w[j].endswith("ed") and len(w[j]) > 3) or w[j] in IRREGULAR):
                return True
    return False


def _rate(hits, n):
    return round(hits / n, 4) if n else 0.0


def lint(text, p90=25, max_words=35, passive_limit=0.15, telegraphic_limit=0.20):
    clean = strip_markup(text)
    sents = sentences(clean)
    n = len(sents)
    lens = sorted(len(words(s)) for s in sents)
    p90_val = lens[max(0, math.ceil(0.9 * n) - 1)] if n else 0
    max_val = lens[-1] if n else 0
    pas = [s for s in sents if passive(s)]
    tel = [s for s in sents if telegraphic(s)]
    dash_lines = [ln.strip() for ln in clean.split("\n") if "\u2014" in ln or "\u2013" in ln]
    dash_count = clean.count("\u2014") + clean.count("\u2013")
    low = clean.lower()
    brit = [m.group(0) for pat in BRITISH for m in re.finditer(pat, clean, flags=re.I)]
    idi = [i for i in IDIOMS for _ in re.finditer(r"\b" + re.escape(i) + r"\b", low)]
    checks = {
        "sentence_length": {"value": {"p90": p90_val, "max": max_val},
                            "limit": {"p90": p90, "max": max_words},
                            "pass": (n < P90_MIN_SENTENCES or p90_val <= p90) and max_val <= max_words,
                            "examples": [s for s in sents if len(words(s)) > p90][:3]},
        "passive_rate": {"value": _rate(len(pas), n), "limit": passive_limit,
                         "pass": _rate(len(pas), n) <= passive_limit, "examples": pas[:3]},
        "dashes": {"value": dash_count, "limit": 0, "pass": dash_count == 0, "examples": dash_lines[:3]},
        "british_spelling": {"value": len(brit), "limit": 0, "pass": not brit, "examples": brit[:5]},
        "idioms": {"value": len(idi), "limit": 0, "pass": not idi, "examples": idi[:5]},
        "telegraphic_rate": {"value": _rate(len(tel), n), "limit": telegraphic_limit,
                             "pass": _rate(len(tel), n) <= telegraphic_limit, "examples": tel[:3]},
    }
    return {"pass": all(c["pass"] for c in checks.values()), "checks": checks}


def main(argv=None):
    ap = argparse.ArgumentParser(description="ASD-STE100-style register checks (JSON output).")
    ap.add_argument("file", nargs="?")
    ap.add_argument("--p90", type=int, default=25)
    ap.add_argument("--max-words", type=int, default=35)
    ap.add_argument("--passive", type=float, default=0.15)
    ap.add_argument("--telegraphic", type=float, default=0.20)
    a = ap.parse_args(argv)
    if a.file:
        try:
            with open(a.file, encoding="utf-8") as fh:
                text = fh.read()
        except OSError as exc:
            print(f"ste-lint: {exc}", file=sys.stderr)
            return 2
    else:
        text = sys.stdin.read()
    result = lint(text, a.p90, a.max_words, a.passive, a.telegraphic)
    print(json.dumps(result, ensure_ascii=False))
    return 0 if result["pass"] else 1


if __name__ == "__main__":
    sys.exit(main())
