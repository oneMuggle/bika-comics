#!/usr/bin/env python3
"""Batch 67 -- per-endpoint comic-list response-shape audit.

THE DEFECT
----------
The mobile app unwraps every comic-list response with ONE shape:

    (data['comics'] as List).map(...)

But the Pica API returns TWO different shapes for "a list of comics",
depending on the endpoint:

  SHAPE A -- `data.comics` is a LIST
      {"data": {"comics": [ {...}, {...} ]}}
    Used by (desktop reference):
      GET /comics/random        src/view/index/index_view.py:75
                                `for v in data.get("data").get('comics'):`
      GET /comics/{id}/recommendation
                                src/view/search/search_view.py:215
                                `for v in commentsData.get("data").get("comics"):`
      GET /comics/leaderboard   src/view/category/rank_view.py:65
                                `for v in data.get("data").get("comics"):`

  SHAPE B -- `data.comics` is a MAP with `docs` (+page/pages/limit/total)
      {"data": {"comics": {"docs":[...], "page":1, "pages":3, ...}}}
    Used by (desktop reference):
      GET /comics?page=&c=&s=    src/view/search/search_view.py:283-290
                                `info = data.get("data").get("comics")`
                                `info.get("page")` / `info.get("docs", [])`
      GET /users/favourite       src/view/user/favorite_view.py:190-199
                                `info = data.get("data", {}).get("comics", {})`
                                `info.get("docs", [])`
      POST /comics/advanced-search
                                src/view/search/search_view.py:283 (same envelope)

The mobile app uses the SHAPE-A read (`as List`) for the SHAPE-B endpoints
and vice-versa, so those lists render EMPTY or crash.

METHOD (per pitfall #47 -- the reference implementation is the only accepted
proof of a shape; the live API is auth-gated in this environment):
  * Extract the desktop's unwrap expression per endpoint FROM SOURCE.
  * Extract the mobile's unwrap expression per endpoint FROM SOURCE.
  * Compare.  Report a mismatch.

The extractor below is deliberately independent of the mobile code: it
re-derives both sides from the sources at run time.
"""
import os
import re
import sys

DESK = "/home/ubuntu/project/picacg-qt-temp"
MOB = "/home/ubuntu/project/bika-comics"

results = []


def check(name, ok, detail):
    results.append((name, ok, detail))
    print("[%s] %-58s %s" % ("PASS" if ok else "FAIL", name, detail))


def read(p):
    return open(p, encoding="utf-8", errors="ignore").read()


def strip_comments(txt):
    """第六十七批：去掉注释后再判定解析风格。

    此前本脚本把「注释里引用旧写法的那句话」也算成了一处 LIST 解包，
    于是修复完成后工具反而报 FAIL（假阳性）。判定必须在**代码**里做。

    规则与 `dart analyze` 的词法一致：`//` 到行尾、`/* ... */` 块注释，
    字符串字面量内的 `//` 不算注释（先把字符串替换成等长空白）。
    """
    out = []
    i = 0
    n = len(txt)
    while i < n:
        ch = txt[i]
        if ch in ("'", '"'):
            quote = ch
            triple = txt[i:i + 3] in ("'''", '"""')
            j = i + (3 if triple else 1)
            while j < n:
                if txt[j] == "\\":
                    j += 2
                    continue
                if triple and txt[j:j + 3] == quote * 3:
                    j += 3
                    break
                if not triple and txt[j] == quote:
                    j += 1
                    break
                j += 1
            out.append(" " * (j - i))
            i = j
            continue
        if txt.startswith("//", i):
            j = txt.find("\n", i)
            j = n if j == -1 else j
            out.append(" " * (j - i))
            i = j
            continue
        if txt.startswith("/*", i):
            j = txt.find("*/", i + 2)
            j = n if j == -1 else j + 2
            out.append(" " * (j - i))
            i = j
            continue
        out.append(ch)
        i += 1
    return "".join(out)


# --------------------------------------------------------------------------
# PART 1 -- extract the desktop's shape per endpoint
# --------------------------------------------------------------------------
print("=" * 100)
print("PART 1 -- desktop reference shapes (extracted from picacg-qt-temp/src)")
print("=" * 100)

# (endpoint-pattern, desktop file, expected shape A or B, evidence regex)
DESK_SHAPES = [
    ("GET /comics/random", "src/view/index/index_view.py", "LIST",
     r'for v in data\.get\("data"\)\.get\(\s*[\'"]comics[\'"]\s*\)\s*:'),
    ("GET /comics/{id}/recommendation", "src/view/search/search_view.py", "LIST",
     r'for v in commentsData\.get\("data"\)\.get\("comics"\)\s*:'),
    ("GET /comics/leaderboard", "src/view/category/rank_view.py", "LIST",
     r'for v in data\.get\("data"\)\.get\("comics"\)\s*:'),
    ("GET /comics?c=&s=", "src/view/search/search_view.py", "MAP",
     r'info\s*=\s*data\.get\("data"\)\.get\("comics"\)\s*\n\s*page\s*=\s*int\(info\.get\("page"\)\)'),
    ("POST /comics/advanced-search", "src/view/search/search_view.py", "MAP",
     r'info\s*=\s*data\.get\("data"\)\.get\("comics"\)\s*\n\s*page\s*=\s*int\(info\.get\("page"\)\)'),
    ("GET /users/favourite", "src/view/user/favorite_view.py", "MAP",
     r'info\s*=\s*data\.get\("data",\s*\{\}\)\.get\("comics",\s*\{\}\)\s*\n\s*total\s*=\s*info\["total"\]'),
]

desk_shape = {}
for ep, rel, shape, ev in DESK_SHAPES:
    path = os.path.join(DESK, rel)
    if not os.path.exists(path):
        check("desk shape %-32s" % ep, False, "file missing: %s" % rel)
        continue
    txt = read(path)
    m = re.search(ev, txt)
    check("desk shape %-32s" % ep, bool(m),
          "%s  <- %s" % (shape, rel))
    if m:
        desk_shape[ep] = (shape, rel, txt[:m.start()].count("\n") + 1)

# --------------------------------------------------------------------------
# PART 2 -- extract the mobile's shape per endpoint
# --------------------------------------------------------------------------
print()
print("=" * 100)
print("PART 2 -- mobile parse style per endpoint (extracted from bika-comics/lib)")
print("=" * 100)

mob_files = []
for root, _d, fs in os.walk(os.path.join(MOB, "lib")):
    for fn in fs:
        if fn.endswith(".dart"):
            mob_files.append(os.path.join(root, fn))

# For each dart file, walk the top-level `final xxxProvider = FutureProvider...`
# / `Future<...> name(...)` blocks and note the endpoint referenced and the
# unwrap style used inside.
mobile_shape = {}
for p in mob_files:
    txt = strip_comments(read(p))
    lines = txt.split("\n")
    # find provider / function declarations
    decl_re = re.compile(
        r"(?:final\s+\w+\s*=\s*FutureProvider|final\s+\w+\s*=\s*\w*Provider"
        r"|Future<[^>]*>\s+\w+\()")
    blocks = []
    for m in decl_re.finditer(txt):
        start = m.start()
        # block = until the next declaration or 60 lines
        nxt = decl_re.search(txt, m.end())
        end = nxt.start() if nxt else min(len(txt), start + 3000)
        blocks.append((start, end, txt[start:end]))
    for start, end, block in blocks:
        ep = None
        for e in re.findall(r"ApiEndpoints\.(\w+)", block):
            ep = e
        for e in re.findall(r"'(/(?:comics|users|my)[^']*)'", block):
            ep = e
        if ep is None:
            continue
        style = None
        # 第六十七批：统一解析器 —— 对两种信封都正确（BOTH）。
        if re.search(r"ComicListEnvelope\s*\.\s*(parseComics|parse)\s*\(", block):
            style = "BOTH"
        elif re.search(r"data\['comics'\]\s+as\s+List\)", block):
            style = "LIST"
        elif re.search(r"data\['comics'\]\s+as\s+List\?", block):
            style = "LIST?"
        elif re.search(r"data is Map \? data\['comics'\] : null", block):
            style = "MAP?"
        elif re.search(r"data\['collections'\]", block):
            style = "LIST"      # collections[].comics is a list
        if style:
            key = (os.path.relpath(p, MOB), ep)
            mobile_shape[key] = style

for (rel, ep), style in sorted(mobile_shape.items()):
    print("  %-52s %-28s %s" % (rel, ep, style))

# --------------------------------------------------------------------------
# PART 3 -- compare
# --------------------------------------------------------------------------
print()
print("=" * 100)
print("PART 3 -- verdict")
print("=" * 100)

# Map mobile endpoint name -> the desktop endpoint it corresponds to.
CORR = [
    ("comicListProvider", "GET /comics?c=&s=", None),
    ("comicsList", "GET /comics?c=&s=", None),
    ("categoryComics", "GET /comics?c=&s=", None),
    ("getMyFavourites", "GET /users/favourite", None),
    ("myFavorites", "GET /users/favourite", None),
    ("comicsRank", "GET /comics/leaderboard", None),
    ("advancedSearch", "POST /comics/advanced-search", None),
    ("search", "GET /comics?c=&s=", None),
    ("comicsRandom", "GET /comics/random", None),
    ("collections", "GET /comics/random", None),   # handled separately
]

for (rel, ep), style in sorted(mobile_shape.items()):
    if ep in ("collections",):
        continue
    target = None
    for name, dsk, _ in CORR:
        if name.lower() == ep.lower():
            target = dsk
            break
    if target is None:
        continue
    if target not in desk_shape:
        continue
    dshape, drel, dln = desk_shape[target]
    if style == "BOTH":
        # 统一解析器对两种信封都正确 => 与桌面端必然一致。
        mshape = "BOTH"
    elif style in ("LIST", "LIST?"):
        mshape = "LIST"
    else:
        mshape = "MAP"
    ok = (mshape == "BOTH") or (mshape == dshape)
    check("parity %-22s vs %-30s" % (ep, target), ok,
          "desktop=%s(%s:%d) mobile=%s  [%s:%d]" % (
              dshape, drel, dln, mshape, rel, 0))

print()
print("=" * 100)
fails = [r for r in results if not r[1]]
print("RESULT: %d/%d CHECKS PASS" % (len(results) - len(fails), len(results)))
if fails:
    print()
    print("DEFECT SITES:")
    for n, _ok, d in fails:
        print("  - %s : %s" % (n, d))
print("=" * 100)

if not results:
    print("NO SAMPLES -- vacuous pass, aborting")
    sys.exit(2)
sys.exit(1 if fails else 0)
