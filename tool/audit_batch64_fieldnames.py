#!/usr/bin/env python3
"""Refined field-name parity audit.

The first pass (tool/audit_batch64_fieldnames.py) only scanned DICT-STYLE
reads (.get("x") / ["x"]) and therefore produced FALSE POSITIVES for fields
the desktop reads as ATTRIBUTES (info.totalViews, info.isFavourite) - those
are set by ToolUtil.ParseFromData / DbBook.CopyFromJson from the live API
JSON, so the API key IS the attribute name.

This version scans ALL THREE read styles:
  1. dict  .get("x")
  2. dict  ["x"]
  3. attribute  .x          (after ParseFromData / CopyFromJson)

and additionally treats a key as PROVEN-REAL if the desktop's own round-trip
DB schema has a column with that exact name (sql_server.py writes
book.<attr> into column "<attr>"), because that column is populated from
live API JSON keys.
"""
import os
import re
import sys

DESKTOP = "/home/ubuntu/project/picacg-qt-temp/src"
MOBILE_MODEL = "/home/ubuntu/project/bika-comics/lib/features/comic/domain/comic_model.dart"
REAL_DB = "/home/ubuntu/extract_db/book.db"

py_files = []
for dp, _dn, fn in os.walk(DESKTOP):
    for f in fn:
        if f.endswith(".py"):
            py_files.append(os.path.join(dp, f))
blob = "\n".join(open(p, encoding="utf-8", errors="ignore").read() for p in py_files)

dict_keys = set(re.findall(r'\.get\(\s*["\']([A-Za-z_][A-Za-z0-9_]*)["\']', blob))
dict_keys |= set(re.findall(r'\[\s*["\']([A-Za-z_][A-Za-z0-9_]*)["\']\s*\]', blob))

# attribute reads:  info.foo / v.foo / data.foo   (foo is an API-parsed object)
attr_keys = set(re.findall(r'\b(?:info|v|data|book|epsInfo|dc|res)\.([a-z_][A-Za-z0-9_]*)\b', blob))

# the desktop DB schema (columns populated from live API JSON keys)
db_cols = set()
if os.path.exists(REAL_DB):
    import sqlite3
    con = sqlite3.connect(REAL_DB)
    cur = con.cursor()
    cur.execute("PRAGMA table_info(book)")
    db_cols = {r[1] for r in cur.fetchall()}
    con.close()

desktop_known = dict_keys | attr_keys

msrc = open(MOBILE_MODEL, encoding="utf-8").read()
reads = re.findall(
    r"(\w+):\s*(json\['[A-Za-z_][A-Za-z0-9_]*'\]"
    r"(?:\s*\?\?\s*json\['[A-Za-z_][A-Za-z0-9_]*'\])*)", msrc)

print("=" * 96)
print("FIELD-NAME PARITY AUDIT v2 - mobile Comic.fromJson vs desktop (dict + attribute + DB columns)")
print("=" * 96)
print("desktop dict-style keys : %d" % len(dict_keys))
print("desktop attribute keys  : %d" % len(attr_keys))
print("desktop DB columns      : %d  %s" % (len(db_cols), sorted(db_cols)))
print()

hdr = "%-14s %-30s %-9s %-9s %s"
print(hdr % ("MODEL FIELD", "MOBILE READS", "DICT", "ATTR", "VERDICT"))
print("-" * 96)
defects = []
for target, expr in reads:
    keys = re.findall(r"json\['([A-Za-z_][A-Za-z0-9_]*)'\]", expr)
    d_hit = [k for k in keys if k in dict_keys]
    a_hit = [k for k in keys if k in attr_keys]
    proven = [k for k in keys if k in db_cols]
    if d_hit or a_hit or proven:
        verdict = "OK"
    else:
        verdict = "*** DEFECT ***"
        defects.append((target, keys))
    print(hdr % (target, ",".join(keys),
                 "yes" if d_hit else "NO",
                 "yes" if a_hit else "NO",
                 verdict + (" (db_col)" if proven and not (d_hit or a_hit) else "")))

print("\n" + "=" * 96)
print("CONFIRMED DEFECTS (mobile reads only field names the desktop never reads):")
if not defects:
    print("  (none)")
for target, keys in defects:
    print("  - %-14s reads %s" % (target, keys))
    # find the desktop's real name for this value slot
    fam = sorted(k for k in (dict_keys | attr_keys)
                 if re.search(r'(like|Like|view|View|count|Count)$', k))
    print("      desktop '...like/...view/...count' family: %s" % fam)
print("=" * 96)
print("RESULT: %d defect(s) in the mobile Comic model" % len(defects))
sys.exit(1 if defects else 0)
