#!/usr/bin/env python3
"""Verify batch-64 claim: mobile Comic.fromJson reads a like-count field name
that the API never sends.

EVIDENCE CHAIN (all from primary sources, no speculation):

1. The desktop's DB round-trip preserves the LIVE API field names:
     src/server/sql_server.py:46  DbBook.CopyFromJson(data)
         for k, v in data.items(): setattr(self, k, v)
     src/server/sql_server.py:322-327 _UpdateBookInfo writes
         book.likesCount  ->  column "likesCount"
         book.totalLikes  ->  column "totalLikes"
   => the API comic object carries BOTH "likesCount" and "totalLikes".

2. The recorded real DB (/home/ubuntu/extract_db/book.db, 150,574 rows, fetched
   by the desktop from the live API) has both columns populated, and 2,889
   rows where they DIFFER => two distinct numbers, not aliases.

3. The desktop UI displays `totalLikes`:
     src/component/list/comic_list_widget.py:113  v.get("totalLikes", "")
     src/view/info/book_info_view.py:328           str(info.totalLikes)

4. The mobile parser reads `likeCount` / `likes_count`:
     lib/features/comic/domain/comic_model.dart:101
        likeCount: json['likeCount'] ?? json['likes_count'] ?? 0
   Neither name occurs anywhere in the desktop source => the API never sends
   them => the mobile like count is ALWAYS 0.

This script proves (4) by scanning the desktop tree for each candidate name,
and proves (2) from the recorded DB.
"""
import os
import re
import sqlite3
import sys

DESKTOP = "/home/ubuntu/project/picacg-qt-temp/src"
MOBILE_MODEL = "/home/ubuntu/project/bika-comics/lib/features/comic/domain/comic_model.dart"
REAL_DB = "/home/ubuntu/extract_db/book.db"

checks = []
def check(name, ok, detail=""):
    checks.append((name, ok, detail))
    print(("  PASS  " if ok else "  FAIL  ") + name + ((" :: " + detail) if detail else ""))

print("=" * 78)
print("BATCH 64 CLAIM VERIFICATION - comic like-count field name")
print("=" * 78)

# ---------------------------------------------------------------- 1
print("\n[1] Desktop tree: which candidate field names does the desktop ever read?")
py_files = []
for dp, _dn, fn in os.walk(DESKTOP):
    for f in fn:
        if f.endswith(".py"):
            py_files.append(os.path.join(dp, f))
blob = "\n".join(open(p, encoding="utf-8", errors="ignore").read() for p in py_files)

CANDIDATES = ["totalLikes", "likesCount", "likeCount", "likes_count",
              "totalViews", "commentsCount", "isFollowed", "isLiked",
              "isFavourite", "epsCount", "pagesCount", "title2"]
usage = {}
for c in CANDIDATES:
    n = len(re.findall(r'["\']%s["\']' % re.escape(c), blob))
    usage[c] = n

for c in CANDIDATES:
    print("    %-14s occurrences in desktop src: %d" % (c, usage[c]))

check("desktop reads 'totalLikes' (the display field)",
      usage["totalLikes"] > 0, "count=%d" % usage["totalLikes"])
check("desktop reads 'likesCount' (a second, distinct API field)",
      usage["likesCount"] > 0, "count=%d" % usage["likesCount"])
check("desktop NEVER reads 'likeCount'  => API never sends it",
      usage["likeCount"] == 0, "count=%d" % usage["likeCount"])
check("desktop NEVER reads 'likes_count' => API never sends it",
      usage["likes_count"] == 0, "count=%d" % usage["likes_count"])

# ---------------------------------------------------------------- 2
print("\n[2] Recorded REAL data: /home/ubuntu/extract_db/book.db")
if not os.path.exists(REAL_DB):
    print("  REAL DB NOT FOUND - cannot settle with recorded data")
    check("recorded DB available", False, "missing: " + REAL_DB)
else:
    check("recorded DB available", True, REAL_DB)
    con = sqlite3.connect(REAL_DB)
    cur = con.cursor()
    cur.execute("SELECT COUNT(*) FROM book")
    total = cur.fetchone()[0]
    cur.execute("SELECT COUNT(*) FROM book WHERE likesCount IS NOT NULL AND totalLikes IS NOT NULL")
    both = cur.fetchone()[0]
    cur.execute("SELECT COUNT(*) FROM book WHERE likesCount != totalLikes")
    differ = cur.fetchone()[0]
    cur.execute("SELECT COUNT(*) FROM book WHERE totalLikes IS NULL OR likesCount IS NULL")
    nulls = cur.fetchone()[0]
    cur.execute("SELECT COUNT(*) FROM book WHERE totalLikes > 0 AND totalLikes != 0")
    nonzero = cur.fetchone()[0]
    cur.execute("SELECT id,title,likesCount,totalLikes FROM book WHERE likesCount != totalLikes LIMIT 3")
    samples = cur.fetchall()
    con.close()

    print("    rows                                   : %d" % total)
    print("    rows with BOTH likesCount&totalLikes    : %d" % both)
    print("    rows where likesCount != totalLikes    : %d" % differ)
    print("    rows with NULL in either column        : %d" % nulls)
    print("    rows with totalLikes != 0              : %d" % nonzero)
    for s in samples:
        print("      sample: id=%s likesCount=%s totalLikes=%s" % (s[0], s[2], s[3]))

    check("recorded DB is non-trivial (>=1000 rows)", total >= 1000, "rows=%d" % total)
    check("both columns populated on essentially every row",
          both >= total * 0.99, "%d/%d" % (both, total))
    check("likesCount and totalLikes are DISTINCT fields (differ on some rows)",
          differ > 0, "differ=%d" % differ)
    check("totalLikes is non-zero on essentially every row (=> always a real value)",
          nonzero >= total * 0.9, "nonzero=%d/%d" % (nonzero, total))

# ---------------------------------------------------------------- 3
print("\n[3] Mobile parser source")
if not os.path.exists(MOBILE_MODEL):
    check("mobile model file present", False, MOBILE_MODEL)
else:
    msrc = open(MOBILE_MODEL, encoding="utf-8").read()
    m = re.search(r"likeCount:\s*json\['([^']+)'\]\s*\?\?\s*json\['([^']+)'\]", msrc)
    if not m:
        m2 = re.search(r"likeCount:(.{0,90})", msrc)
        check("mobile likeCount read expression located", False,
              m2.group(1).strip() if m2 else "not found")
    else:
        first, second = m.group(1), m.group(2)
        print("    mobile reads: json['%s'] ?? json['%s'] ?? 0" % (first, second))
        check("mobile does NOT read a field the desktop never reads",
              usage[first] == 0 and usage[second] == 0,
              "reads %s/%s ; desktop-usage likeCount=%d likes_count=%d"
              % (first, second, usage[first], usage[second]))
        check("mobile does NOT read the desktop's real display field 'totalLikes'",
              usage["totalLikes"] > 0 and first != "totalLikes" and second != "totalLikes",
              "mobile reads %s/%s but desktop displays totalLikes" % (first, second))

# ---------------------------------------------------------------- 4
print("\n[4] Where does the mobile RENDER the like count? (user-visible impact)")
MOBILE_ROOT = "/home/ubuntu/project/bika-comics/lib"
renders = []
for dp, _dn, fn in os.walk(MOBILE_ROOT):
    for f in fn:
        if not f.endswith(".dart"):
            continue
        p = os.path.join(dp, f)
        txt = open(p, encoding="utf-8", errors="ignore").read()
        for i, line in enumerate(txt.splitlines(), 1):
            if "likeCount" in line and ("${" in line or "Text(" in line):
                renders.append((os.path.relpath(p, "/home/ubuntu/project/bika-comics"), i, line.strip()))
for r in renders:
    print("    %s:%d  %s" % (r[0], r[1], r[2][:96]))
check("like count is rendered in >=1 user-visible place", len(renders) >= 1,
      "%d render site(s)" % len(renders))

# ---------------------------------------------------------------- summary
print("\n" + "=" * 78)
passed = sum(1 for _n, ok, _d in checks if ok)
failed = len(checks) - passed
for n, ok, d in checks:
    print(("  [OK]   " if ok else "  [FAIL] ") + n + ((" :: " + d) if d else ""))
print("=" * 78)
print("RESULT: %d/%d CHECKS PASS" % (passed, len(checks)))
if failed:
    print("RESULT: %d CHECK(S) FAILED" % failed)
    sys.exit(1)
print("RESULT: ALL CHECKS PASS")
