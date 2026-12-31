#!/usr/bin/env python3
"""incidents: move "Failure mode ... prevents" stories out of CLAUDE.md word for word.

  extract <claude-md>                 print vault markdown: "## <section>" + verbatim paragraphs
  verify <claude-md> <vault-file>     exit 1 if a paragraph from <claude-md> is not in <vault-file>
  anchors <claude-md>                 print "<section>\t<anchor>" for each section with an incident

An incident paragraph starts at a line that begins with "**Failure mode" (this also matches
"Failure modes" and "Failure mode these prevent") and runs to the next
blank line that is followed by a line that is not a list item, or to the next heading.
Code fences are skipped."""
import re
import sys

def slug(heading):
    s = re.sub(r"[^\w\s-]", "", heading.lower())
    return re.sub(r"\s+", "-", s.strip())


def find(text):
    lines = text.split("\n")
    out, section, i, fence = [], "", 0, False
    while i < len(lines):
        line = lines[i]
        if line.lstrip().startswith("```"):
            fence = not fence
        if not fence and re.match(r"^#{1,4}\s", line):
            section = re.sub(r"^#{1,4}\s+", "", line).strip()
        if not fence and line.startswith("**Failure mode"):
            j = i + 1
            while j < len(lines):
                if re.match(r"^#{1,4}\s", lines[j]):
                    break
                if lines[j].strip() == "" and (j + 1 >= len(lines) or not re.match(r"^\s*[-*]\s", lines[j + 1])):
                    break
                j += 1
            out.append((section, "\n".join(lines[i:j]).rstrip()))
            i = j
            continue
        i += 1
    return out


def extract(path):
    items, last = find(open(path, encoding="utf-8").read()), None
    parts = []
    for section, para in items:
        if section != last:
            parts.append(f"## {section}\n")
            last = section
        parts.append(para + "\n")
    print("\n".join(parts))
    return 0


def verify(path, vault):
    have = open(vault, encoding="utf-8").read()
    missing = [p for _, p in find(open(path, encoding="utf-8").read()) if p not in have]
    for p in missing:
        print("MISSING:", p.split("\n")[0][:120])
    return 1 if missing else 0


def anchors(path):
    seen = []
    for section, _ in find(open(path, encoding="utf-8").read()):
        if section not in seen:
            seen.append(section)
            print(f"{section}\t{slug(section)}")
    return 0


if __name__ == "__main__":
    cmd, args = sys.argv[1], sys.argv[2:]
    sys.exit({"extract": extract, "verify": verify, "anchors": anchors}[cmd](*args))
