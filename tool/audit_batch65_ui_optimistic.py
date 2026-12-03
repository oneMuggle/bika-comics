#!/usr/bin/env python3
"""Batch 65 -- precise scan for the 'optimistic update' defect class in UI code.

Previous scan produced 48 hits, almost all false positives (repository methods,
FutureProvider bodies).  This version:
  * only considers files under a `presentation/` directory (UI layer)
  * finds real `onPressed:` / `onTap:` async handlers
  * brace-matches to get the ACTUAL handler body
  * flags a handler only if it calls a repo/API verb AND writes no local state
    (setState / copyWith / provider state write / notifyListeners)

Every candidate is printed with the handler body so it can be judged by
reading, not by trusting the regex.
"""
import os
import re
import sys

LIB = "/home/ubuntu/project/bika-comics/lib"

CALL = re.compile(r"await\s+[\w\.]*(repo|repository|Repo)\.\w+\(|"
                  r"await\s+_api\.\w+\(|await\s+api\.\w+\(")
WRITE = re.compile(r"setState\s*\(|copyWith\s*\(|\.state\s*=|"
                   r"invalidate\s*\(|refresh\s*\(|notifyListeners\s*\(|"
                   r"state\s*=\s*Async|update[A-Z]\w*\(\)")

HANDLER_START = re.compile(
    r"(onPressed|onTap|onLongPress|on\w+)\s*:\s*\(\s*\)\s*async\s*\{")


def brace_body(txt, open_idx):
    """Return the body inside the {...} starting at open_idx (the '{')."""
    depth = 0
    i = open_idx
    while i < len(txt):
        c = txt[i]
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return txt[open_idx + 1:i]
        i += 1
    return ""


files = []
for root, _d, fs in os.walk(LIB):
    if "presentation" not in root.replace(os.sep, "/"):
        continue
    for fn in fs:
        if fn.endswith(".dart"):
            files.append(os.path.join(root, fn))

print("scanned %d presentation-layer dart files\n" % len(files))

flagged = []
for path in sorted(files):
    txt = open(path, encoding="utf-8").read()
    for m in HANDLER_START.finditer(txt):
        body = brace_body(txt, m.end() - 1)
        if not body:
            continue
        if not CALL.search(body):
            continue
        if WRITE.search(body):
            continue
        line = txt[:m.start()].count("\n") + 1
        # find the enclosing method name
        ctx = txt[:m.start()]
        mm = None
        for mm2 in re.finditer(r"[\w\.]+\s+([\w]+)\s*\([^)]*\)\s*(?:async\s*)?\{", ctx):
            mm = mm2
        meth = mm.group(1) if mm else "?"
        flagged.append((path, line, meth, body))

print("=" * 100)
print("FLAGGED UI handlers that call the API but write no local state: %d" % len(flagged))
print("=" * 100)
for path, line, meth, body in flagged:
    rel = path.replace("/home/ubuntu/project/bika-comics/", "")
    print("\n--- %s:%d  (in %s) ---" % (rel, line, meth))
    for l in body.split("\n"):
        if l.strip():
            print("    " + l.strip()[:110])

if not flagged:
    print("  (none)")
sys.exit(0)
