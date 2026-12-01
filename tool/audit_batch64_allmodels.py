#!/usr/bin/env python3
"""Field-name parity audit across ALL mobile models (batch 64).

For every `json['X']` read in every mobile model file, decide whether the
API actually sends X, using the desktop reference as the authority:

  PROVEN-REAL if X appears in the desktop as
     - a dict read  .get("X") / ["X"]      (desktop parses it off a payload)
     - an attribute read  info.X           (set by ParseFromData/CopyFromJson
                                            from live API JSON => API key == X)
     - a DB column name (sql_server.py writes book.X into column "X",
                         populated from live API JSON keys)

  DEFECT if X is in NONE of those.

False-positive control: a key may legitimately exist in the API even if the
desktop never reads it (the desktop may simply not display that field). Such
keys are reported as "UNVERIFIED" - a candidate, not a defect - UNLESS the
model ALSO fails to read the field the desktop DOES use for the same slot.
"""
import os
import re
import sys

DESKTOP = "/home/ubuntu/project/picacg-qt-temp/src"
MOBILE_LIB = "/home/ubuntu/project/bika-comics/lib"
REAL_DB = "/home/ubuntu/extract_db/book.db"

py_files = []
for dp, _dn, fn in os.walk(DESKTOP):
    for f in fn:
        if f.endswith(".py"):
            py_files.append(os.path.join(dp, f))
blob = "\n".join(open(p, encoding="utf-8", errors="ignore").read() for p in py_files)

dict_keys = set(re.findall(r'\.get\(\s*["\']([A-Za-z_][A-Za-z0-9_]*)["\']', blob))
dict_keys |= set(re.findall(r'\[\s*["\']([A-Za-z_][A-Za-z0-9_]*)["\']\s*\]', blob))
attr_keys = set(re.findall(
    r'\b(?:info|v|data|book|epsInfo|dc|res|user|comment|doc|item)\.([a-z_][A-Za-z0-9_]*)\b', blob))

db_cols = set()
if os.path.exists(REAL_DB):
    import sqlite3
    con = sqlite3.connect(REAL_DB)
    cur = con.cursor()
    cur.execute("SELECT name FROM sqlite_master WHERE type='table'")
    for (t,) in cur.fetchall():
        cur.execute("PRAGMA table_info(%s)" % t)
        db_cols |= {r[1] for r in cur.fetchall()}
    con.close()

known = dict_keys | attr_keys | db_cols

dart_files = []
for dp, _dn, fn in os.walk(MOBILE_LIB):
    for f in fn:
        if f.endswith(".dart") and not f.endswith(".g.dart"):
            dart_files.append(os.path.join(dp, f))

print("=" * 100)
print("ALL-MODEL FIELD-NAME PARITY AUDIT (batch 64)")
print("=" * 100)
print("desktop dict keys=%d  attribute keys=%d  db columns=%d"
      % (len(dict_keys), len(attr_keys), len(db_cols)))
print("mobile model files scanned: %d\n" % len(dart_files))

# key -> [locations]
unverified = {}
proven_total = 0
for p in sorted(dart_files):
    rel = os.path.relpath(p, "/home/ubuntu/project/bika-comics")
    src = open(p, encoding="utf-8", errors="ignore").read()
    if "json[" not in src:
        continue
    hits = []
    for i, line in enumerate(src.splitlines(), 1):
        for k in re.findall(r"json\['([A-Za-z_][A-Za-z0-9_]*)'\]", line):
            if k in known:
                proven_total += 1
            else:
                hits.append((k, i, line.strip()))
    if hits:
        unverified[rel] = hits

print("PROVEN-REAL json keys read across mobile lib: %d\n" % proven_total)
print("-" * 100)
print("UNVERIFIED json keys (never read by the desktop anywhere):")
print("-" * 100)
if not unverified:
    print("  (none)")
for rel, hits in sorted(unverified.items()):
    print("\n  %s" % rel)
    for k, i, line in hits:
        print("      line %-5d %-24s | %s" % (i, k, line[:78]))
print("\n" + "=" * 100)
print("SUMMARY: %d file(s) contain unverified keys" % len(unverified))
print("=" * 100)
