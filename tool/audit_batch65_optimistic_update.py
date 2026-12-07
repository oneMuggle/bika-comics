#!/usr/bin/env python3
"""Batch 65 -- hunt for MORE 'optimistic update' defects across the whole app.

Batch 65 fixed the comic-detail screen's three toggles (favourite / follow /
like): the API call was fired but the local state was never written, so the
icon never flipped.

The SAME defect class may exist elsewhere.  This script scans every Dart file
for the signature of the bug:

    an onPressed / action handler that
      (a) awaits a repository/API call, AND
      (b) does NOT write any local state afterwards
          (no setState, no provider/notifier update, no copyWith)

It also cross-checks that every stateful flag read in a widget is written
somewhere (read-without-write heuristic).

Output is a CANDIDATE list -- each candidate must be confirmed by reading the
code before being called a defect.
"""
import os
import re
import sys

LIB = "/home/ubuntu/project/bika-comics/lib"

WRITE_PAT = re.compile(
    r"setState\s*\(|copyWith\s*\(|"
    r"\.state\s*=|invalidate\s*\(|refresh\s*\(|"
    r"state\s*=\s*Async|notifyListeners\s*\(|"
    r"_is|_has|_count|_selected|_active",
)

files = []
for root, _d, fs in os.walk(LIB):
    for fn in fs:
        if fn.endswith(".dart"):
            files.append(os.path.join(root, fn))

print("scanned %d dart files\n" % len(files))

candidates = []
for path in files:
    txt = open(path, encoding="utf-8").read()
    lines = txt.split("\n")

    # find async handlers that call a repository verb
    for i, line in enumerate(lines):
        if not re.search(r"onPressed:\s*\(\)\s*async|onTap:\s*\(\)\s*async|async\s*\{", line):
            continue
        # take a window: the handler body
        start = i
        window = lines[start:start + 28]
        body = "\n".join(window)

        # does it call a repo/API verb?
        if not re.search(r"await\s+\w*(repo|repository|Repo|_api|api)\.\w+\(", body):
            continue
        # does it write local state?
        if WRITE_PAT.search(body):
            continue
        candidates.append((path, i + 1, line.strip()[:90]))

print("=" * 100)
print("CANDIDATE 'fires API but never writes local state' sites: %d" % len(candidates))
print("=" * 100)
for p, ln, l in candidates:
    print("  %s:%d" % (p.replace("/home/ubuntu/project/bika-comics/", ""), ln))
    print("      %s" % l)

# ---------------------------------------------------------------- read/write
print("\n" + "=" * 100)
print("WRITE-COVERAGE CHECK: stateful flags read in a widget but never written")
print("=" * 100)

flag_reads = {}
for path in files:
    txt = open(path, encoding="utf-8").read()
    for m in re.finditer(r"\b(isFavourite|isFavorite|isFollowed|isLiked|isDownloaded|isCollected)\b", txt):
        flag_reads.setdefault(m.group(1), []).append(path)

for flag, paths in sorted(flag_reads.items()):
    writes = 0
    for path in set(paths):
        txt = open(path, encoding="utf-8").read()
        # a write = copyWith(<flag>: ...) or a local assignment
        #
        # 第六十七批修复：原式
        #     re.search(r"=\s*true\b[^;]*%s|%s\s*=\s*" % flag, txt)
        # 里有**两个** `%s` 占位符却只传了一个参数 ——
        # Python 的 `%` 格式化会抛
        #     TypeError: not enough arguments for format string
        # 导致本脚本在跑完 CANDIDATE 列表后**崩溃退出**，
        # 下方的 WRITE-COVERAGE CHECK 从来没有真正执行过。
        # 现改为一个命名占位符组 + 两个实参。
        if re.search(r"copyWith\([^)]*\b%s\b" % flag, txt, re.S) or \
           re.search(r"=\s*true\b[^;]*\b%s\b|\b%s\s*=\s*" % (flag, flag), txt):
            writes += 1
    print("  %-14s read in %d file(s), written in %d file(s)" % (flag, len(set(paths)), writes))

if not candidates:
    print("\n  (no candidates found)")
sys.exit(0)
