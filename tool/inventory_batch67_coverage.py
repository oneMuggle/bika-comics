#!/usr/bin/env python3
"""Batch 67 -- desktop->mobile feature inventory (WHAT IS STILL MISSING).

The cron task asks for "完整迁移清单：桌面端有什么 → 移动端现在有什么 →
还缺什么".  Prior batches answered that from a FILE MANIFEST, which cannot
see inside a file (the MANIFEST BLIND SPOT).  This script instead works at
the level of **DESKTOP SOURCE FUNCTIONS**: for every `view/` module of the
desktop reference, it extracts the request classes it actually calls, and
asks whether the mobile app has a counterpart endpoint.

Output is a table, and the script exits non-zero if a desktop endpoint has
no mobile counterpart.

Must collect samples or exit 2 (pitfall #35).
"""
import os
import re
import sys

DESK = "/home/ubuntu/project/picacg-qt-temp"
MOB = "/home/ubuntu/project/bika-comics"

# ---------------------------------------------------------------------------
# 1. desktop: which request classes does each view module use?
# ---------------------------------------------------------------------------
REQ_PY = os.path.join(DESK, "src", "server", "req.py")
if not os.path.exists(REQ_PY):
    print("missing %s" % REQ_PY)
    sys.exit(2)

req_txt = open(REQ_PY, encoding="utf-8").read()

# class XxxReq(ServerReq): ... url = config.Url + "path"
req_url = {}
for m in re.finditer(
        r"class\s+(\w+Req)\s*\(ServerReq\):(.*?)(?=\nclass\s|\Z)",
        req_txt, re.S):
    name, body = m.group(1), m.group(2)
    u = re.search(r'config\.Url\s*\+\s*"([^"]+)"', body)
    if u:
        req_url[name] = u.group(1)

if not req_url:
    print("NO SAMPLES: could not extract any request URL from req.py")
    sys.exit(2)

# ---------------------------------------------------------------------------
# 2. desktop: which req classes does each view module reference?
# ---------------------------------------------------------------------------
view_root = os.path.join(DESK, "src", "view")
if not os.path.isdir(view_root):
    print("missing %s" % view_root)
    sys.exit(2)

desktop_modules = {}
for dirpath, _dirs, files in os.walk(view_root):
    rel = os.path.relpath(dirpath, DESK)
    used = set()
    for fn in files:
        if not fn.endswith(".py"):
            continue
        txt = open(os.path.join(dirpath, fn), encoding="utf-8",
                   errors="ignore").read()
        for cls in req_url:
            if re.search(r"\b%s\b" % re.escape(cls), txt):
                used.add(cls)
    if used:
        desktop_modules[rel] = used

if not desktop_modules:
    print("NO SAMPLES: no desktop view module referenced any request class")
    sys.exit(2)

# ---------------------------------------------------------------------------
# 3. mobile: normalize every endpoint-ish string found in lib/
# ---------------------------------------------------------------------------
mob_txt = ""
for root, _d, fs in os.walk(os.path.join(MOB, "lib")):
    for fn in fs:
        if fn.endswith(".dart"):
            mob_txt += open(os.path.join(root, fn), encoding="utf-8",
                            errors="ignore").read()


def norm(p):
    """Normalize an endpoint path for comparison.

    Desktop:  comics/{}/eps?page={}      mobile: /comics/{id}/eps?page=$page
    """
    p = p.split("?")[0].strip().strip("/")
    p = re.sub(r"\{\}", "{x}", p)
    p = re.sub(r"\{[^}]*\}", "{x}", p)
    p = re.sub(r"\$\{?\w+\}?", "{x}", p)
    p = re.sub(r"\{x\}", "{x}", p)
    return p


mobile_paths = set()
for m in re.finditer(r"['\"](/[^'\"\s]*)['\"]", mob_txt):
    mobile_paths.add(norm(m.group(1)))
# also endpoints built as '/comics/$id/...' inside interpolation
for m in re.finditer(r"['\"](/[a-z0-9\-_]+(?:/[^'\"\s]*)?)['\"]", mob_txt):
    mobile_paths.add(norm(m.group(1)))


def covered(path):
    """Is this desktop endpoint represented on the mobile side?"""
    n = norm(path)
    if n in mobile_paths:
        return True
    # /comics/{x}/eps -> mobile /comics/$comicId/eps (normalized to {x})
    # also accept a prefix match for query-only differences
    for mp in mobile_paths:
        if n and (mp.endswith(n) or n.endswith(mp)) and len(n) > 4:
            return True
    return False


# ---------------------------------------------------------------------------
# 4. report
# ---------------------------------------------------------------------------
print("=" * 92)
print("第六十七批：桌面端 -> 移动端 端点覆盖盘点")
print("=" * 92)
print("desktop request classes parsed : %d" % len(req_url))
print("desktop view modules scanned   : %d" % len(desktop_modules))
print("mobile endpoint strings        : %d" % len(mobile_paths))
print()

missing = []
rows = []
for rel in sorted(desktop_modules):
    for cls in sorted(desktop_modules[rel]):
        path = req_url.get(cls)
        if not path:
            continue
        ok = covered(path)
        rows.append((rel, cls, path, ok))
        if not ok:
            missing.append((rel, cls, path))

print("%-34s %-26s %-34s %s" % ("DESKTOP MODULE", "REQ CLASS", "ENDPOINT", "MOBILE"))
print("-" * 92)
for rel, cls, path, ok in rows:
    print("%-34s %-26s %-34s %s"
          % (rel.replace("src/view/", ""), cls, path,
             "OK" if ok else "MISSING"))

print()
print("=" * 92)
print("TOTAL desktop endpoints referenced by views : %d" % len(rows))
print("COVERED by mobile                            : %d" % (len(rows) - len(missing)))
print("MISSING                                     : %d" % len(missing))
if missing:
    print("\nMISSING ENDPOINTS:")
    for rel, cls, path in missing:
        print("  - %-30s %-24s %s" % (rel.replace("src/view/", ""), cls, path))
print("=" * 92)

if not rows:
    print("NO SAMPLES -- vacuous pass")
    sys.exit(2)

sys.exit(1 if missing else 0)
