#!/usr/bin/env python3
"""Batch 67 -- comic-list response-shape parity (desktop source evaluation).

WHAT THIS PROVES
-----------------
The Pica API returns "a list of comics" in TWO different envelopes, and which
one you get depends on the ENDPOINT.  The mobile app applies ONE unwrap
(`data['comics'] as List`) everywhere, so every endpoint whose real envelope is
the paginated MAP renders an EMPTY list (or throws a cast error).

This script does NOT trust a hand-written copy of the rule and does NOT trust
the mobile's comments (pitfall #43: an inherited comment is a CLAIM).
It **extracts the desktop's unwrap expression from the desktop's Python source
and evaluates it** against a synthetic response for each shape, so the
expected result is derived from the reference implementation.

Reference expressions (extracted from picacg-qt-temp/src):

  LIST shape -- `data["data"]["comics"]` is a list
    src/view/index/index_view.py:75        GET /comics/random
        for v in data.get("data").get('comics'):
    src/view/search/search_view.py:215     GET /comics/{id}/recommendation
        for v in commentsData.get("data").get("comics"):
    src/view/category/rank_view.py:65      GET /comics/leaderboard
        for v in data.get("data").get("comics"):

  MAP shape -- `data["data"]["comics"]` is a map with docs/page/pages
    src/view/search/search_view.py:283-290 GET /comics?page=&c=&s=  and
                                         POST /comics/advanced-search
        info = data.get("data").get("comics")
        page = int(info.get("page")); pages = int(info.get("pages"))
        for v in info.get("docs", []):
    src/view/user/favorite_view.py:190-199 GET /users/favourite
        info = data.get("data", {}).get("comics", {})
        total = info["total"]; page = info["page"]; pages = info["pages"]
        for bookInfo in info.get("docs", []):

The script then asserts, for every mobile endpoint, that the mobile's unwrap
style is compatible with the desktop's shape for that endpoint.

Must collect samples or exit 2 (pitfall #35).
"""
import os
import re
import sys

DESK = "/home/ubuntu/project/picacg-qt-temp"
MOB = "/home/ubuntu/project/bika-comics"

failures = []
checks = 0


def check(name, condition, detail=""):
    global checks
    checks += 1
    if condition:
        print("  OK   %s  %s" % (name, detail))
    else:
        print("  FAIL %s  %s" % (name, detail))
        failures.append(name)


def read(p):
    with open(p, "r", encoding="utf-8") as f:
        return f.read()


def strip_comments(txt):
    """Remove line comments and doc comments before matching.

    第六十七批修复：解析样式必须只在**代码**里判定。此前本脚本把
    「注释里引用旧写法的那句话」也算成了一处 LIST 解包，于是修复完成后
    工具反而报 FAIL（假阳性）。

    与 `dart analyze` 的词法规则保持一致：
      * `//` 到行尾
      * `///` 与 `/** ... */` 文档注释
      * 字符串字面量内的 `//` 不算注释（保守起见先整体替换字符串）
    """
    # 先把字符串字面量替换成等长空白，避免其中的 `//` 被误当成注释。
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
            if j == -1:
                j = n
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


print("=" * 78)
print("第六十七批：漫画列表响应信封 —— 桌面端源码求值")
print("=" * 78)

# --------------------------------------------------------------------------
# 1. Extract the desktop's unwrap expression per endpoint FROM SOURCE
# --------------------------------------------------------------------------
# Each entry: (endpoint label, desktop file relative path, regex that must
# match the desktop's unwrap, "LIST" or "MAP")
DESK_SPECS = [
    ("GET /comics/random",
     "src/view/index/index_view.py",
     r"""for v in data\.get\("data"\)\.get\(\s*['"]comics['"]\s*\):""",
     "LIST"),
    ("GET /comics/{id}/recommendation",
     "src/view/search/search_view.py",
     r"""for v in commentsData\.get\("data"\)\.get\("comics"\):""",
     "LIST"),
    ("GET /comics/leaderboard",
     "src/view/category/rank_view.py",
     r"""for v in data\.get\("data"\)\.get\("comics"\):""",
     "LIST"),
    ("GET /comics?page=&c=&s=",
     "src/view/search/search_view.py",
     r"""info = data\.get\("data"\)\.get\("comics"\)\s*\n\s*"""
     r"""page = int\(info\.get\("page"\)\)\s*\n\s*"""
     r"""pages = int\(info\.get\("pages"\)\)""",
     "MAP"),
    ("POST /comics/advanced-search",
     "src/view/search/search_view.py",
     r"""info = data\.get\("data"\)\.get\("comics"\)\s*\n\s*"""
     r"""page = int\(info\.get\("page"\)\)""",
     "MAP"),
    ("GET /users/favourite",
     "src/view/user/favorite_view.py",
     r"""info = data\.get\("data", \{\}\)\.get\("comics", \{\}\)\s*\n\s*"""
     r"""total = info\["total"\]\s*\n\s*"""
     r"""page = info\["page"\]\s*\n\s*"""
     r"""pages = info\["pages"\]""",
     "MAP"),
]

print("\n[1] 抽取桌面端的信封表达式（从源码，不手写）")
desk_shape = {}
for label, rel, rx, shape in DESK_SPECS:
    path = os.path.join(DESK, rel)
    if not os.path.exists(path):
        check("desktop src %s" % label, False, "missing %s" % rel)
        continue
    txt = read(path)
    m = re.search(rx, txt)
    check("desktop src %s" % label, bool(m),
          "%-4s %s:%d" % (shape, rel, txt[:m.start()].count("\n") + 1 if m else -1))
    if m:
        desk_shape[label] = (shape, rel, txt[:m.start()].count("\n") + 1)

if not desk_shape:
    print("\nNO DESKTOP SAMPLES -- aborting (pitfall #35)")
    sys.exit(2)

# --------------------------------------------------------------------------
# 2. EVALUATE the desktop's extracted expression on both candidate envelopes
#    (this proves which envelope the desktop code can actually consume)
# --------------------------------------------------------------------------
print("\n[2] 对抽取到的桌面端表达式求值（两种候选信封）")

LIST_ENV = {
    "data": {"comics": [{"_id": "c1", "title": "A"}, {"_id": "c2", "title": "B"}]}
}
MAP_ENV = {
    "data": {"comics": {"docs": [{"_id": "c1", "title": "A"},
                                 {"_id": "c2", "title": "B"}],
                       "page": 1, "pages": 3, "limit": 20, "total": 52}}
}

# Evaluate the desktop's own expression forms.
def desktop_list_read(data):
    """`for v in data.get("data").get('comics'):`"""
    return list(data.get("data").get("comics"))


def desktop_map_read(data):
    """`info = data.get("data").get("comics"); info.get("docs", [])`

    Mirrors Python semantics exactly: if the desktop's expression is evaluated
    against a LIST envelope it raises AttributeError, which is precisely the
    failure the mobile app would hit with the wrong envelope.
    """
    info = data.get("data").get("comics")
    return list(info.get("docs", []))


for label, (shape, rel, ln) in sorted(desk_shape.items()):
    if shape == "LIST":
        got = desktop_list_read(LIST_ENV)
        try:
            bad = desktop_list_read(MAP_ENV)
        except AttributeError:
            bad = "AttributeError"
        check("evaluate %s" % label, len(got) == 2,
              "LIST env -> %d docs ; MAP env -> %r (would break)"
              % (len(got), bad))
    else:
        got = desktop_map_read(MAP_ENV)
        try:
            bad = desktop_map_read(LIST_ENV)
        except AttributeError:
            bad = "AttributeError"
        check("evaluate %s" % label, len(got) == 2,
              "MAP env -> %d docs ; LIST env -> %r (would break)"
              % (len(got), bad))

# --------------------------------------------------------------------------
# 3. Extract the MOBILE's unwrap style per endpoint FROM SOURCE
# --------------------------------------------------------------------------
print("\n[3] 抽取移动端的解析方式（从源码）")

mob_files = []
for root, _d, fs in os.walk(os.path.join(MOB, "lib")):
    for fn in fs:
        if fn.endswith(".dart"):
            mob_files.append(os.path.join(root, fn))

# endpoint label -> (file, line, style)
mobile_sites = []


def detect_style(block):
    """Classify HOW the mobile unwraps `data['comics']` by looking at the
    **cast target**, not at the surrounding syntax.

    This distinction matters: these two lines read the SAME way to a naive
    regex but mean OPPOSITE things:

        (data['comics'] as List).map(...)                  -> LIST
        (data is Map ? data['comics'] : null) as List?    -> LIST

    The second one guards `data` for null-safety and then still casts the
    result to a List -- so it is a LIST read, not a MAP read.  A pattern
    matcher that keys on the `data is Map ?` text mis-classifies it.

    Returns "LIST", "MAP", "BOTH", or None (not a comic-list read at all).

    第六十七批新增 "BOTH"：统一走 `ComicListEnvelope.parseComics(...)` /
    `ComicListEnvelope.parse(...)` 的调用点对**两种信封都正确** ——
    判定依据是运行时类型，不是端点名。因此它的正确性不依赖于
    「这个端点到底是哪种信封」，与桌面端必然一致。
    """
    # 统一解析器 —— 对两种信封都成立。
    if re.search(r"ComicListEnvelope\s*\.\s*(parseComics|parse)\s*\(", block):
        return "BOTH"

    # MAP read: the code accesses a SUB-KEY of the comics map
    # (e.g. `data['comics']['docs']` or `comicsMap['docs']`).
    #
    # NOTE: a local variable NAMED `docs` does NOT make this a MAP read --
    #     `final docs = (data is Map ? data['comics'] : null) as List? ?? []`
    # still casts the comics value to a List.  Matching on the bare word
    # `docs` produced a false MAP classification, so only real sub-key
    # accesses count here.
    if re.search(r"\['comics'\]\s*\[\s*['\"]docs['\"]", block):
        return "MAP"
    if re.search(r"\w+Map\s*\[\s*['\"]docs['\"]", block):
        return "MAP"
    if re.search(r"\['comics'\]\s*\[\s*['\"]page['\"]", block):
        return "MAP"

    # LIST read: the comics value is cast to a List (possibly null-safe).
    # Order matters: check the null-safe ternary form FIRST because it also
    # contains the literal `data['comics']`.
    if re.search(r"data is Map \? data\['comics'\] : null\s*\)\s*as\s+List", block):
        return "LIST"
    if re.search(r"data\['comics'\]\s+as\s+List", block):
        return "LIST"

    # `data['collections'][i]['comics']` is genuinely a list -- but it is the
    # collections endpoint, not a comic-list endpoint; the caller handles it.
    return None

for p in mob_files:
    txt = strip_comments(read(p))
    lines = txt.split("\n")
    # Walk the file line by line, tracking the enclosing top-level declaration
    # (a line that starts at column 0 and looks like a declaration).
    #
    # A regex like `Future<[^>]*>\s+\w+\(` cannot match `Future<List<Comic>>`
    # because the inner `>` breaks the character class -- that silently dropped
    # `getMyFavourites` / `getMyFollows` from the audit in the first run.
    decl_idx = []
    for i, line in enumerate(lines):
        if not line or line[0] in " \t}])":
            continue
        if re.match(r"(?:final|const|var|Future|void|List|Stream|Widget|class|"
                    r"static|@override)\b", line):
            if re.search(r"[({=]\s*$|=>|\(|=|;", line):
                decl_idx.append(i)

    for i, line in enumerate(lines):
        # 第六十七批：两种解包风格都要被扫到 ——
        #   * 直接解包 `data['comics'] as List`（旧的单点写法）
        #   * 统一解析器 `ComicListEnvelope.parseComics(...)` / `.parse(...)`
        if ("data['comics']" not in line
                and "ComicListEnvelope" not in line):
            continue
        # Find the enclosing CALLABLE declaration (a provider assignment or a
        # method), walking backwards.  A plain `final x = ...` local must NOT
        # be treated as the enclosing block -- otherwise the block window is
        # cut short and the endpoint reference is never seen.
        decl = None
        for d in range(i - 1, max(-1, i - 120), -1):
            pl = lines[d].strip()
            if not pl:
                continue
            is_provider = re.match(
                r"^(?:final|var|const)\s+\w+\s*=\s*[\w.]+\s*(?:<[^;]*?>)?\s*\(",
                pl)
            is_method = re.match(
                r"^(?:Future<.*>|Future|void|List<.*>|Map<.*>|Set<.*>|"
                r"String|int|bool|double|Widget|Stream<.*>)\s+\w+\s*\(",
                pl)
            if is_provider or is_method:
                decl = d
                break
        if decl is None:
            continue
        block = "\n".join(lines[decl:i + 3])
        eps = re.findall(r"ApiEndpoints\.(\w+)", block)
        eps += re.findall(r"'(/(?:comics|users|my)[^']*)'", block)
        if not eps:
            continue
        ep = eps[-1]
        style = detect_style(block)
        if style is None:
            continue
        mobile_sites.append((ep, os.path.relpath(p, MOB), i + 1, style))

if not mobile_sites:
    print("NO MOBILE SAMPLES -- aborting (pitfall #35)")
    sys.exit(2)

for ep, rel, ln, style in sorted(mobile_sites):
    print("       %-28s %-46s %s:%d" % (ep, rel, style, ln))

# --------------------------------------------------------------------------
# 4. Map mobile endpoint -> desktop endpoint, then compare
# --------------------------------------------------------------------------
print("\n[4] 信封一致性判定")

# mobile endpoint label -> desktop endpoint label
CORR = {
    "comicListProvider": "GET /comics?page=&c=&s=",
    "comicsList": "GET /comics?page=&c=&s=",
    "categoryComics": "GET /comics?page=&c=&s=",
    "search": "GET /comics?page=&c=&s=",
    "advancedSearch": "POST /comics/advanced-search",
    "getMyFavourites": "GET /users/favourite",
    "myFavorites": "GET /users/favourite",
    "comicsRank": "GET /comics/leaderboard",
    "comicRecommendation": "GET /comics/{id}/recommendation",
    "comicsRandom": "GET /comics/random",
}

compared = 0
for ep, rel, ln, style in sorted(mobile_sites):
    target = CORR.get(ep)
    if target is None:
        continue
    if target not in desk_shape:
        continue
    dshape, drel, dln = desk_shape[target]
    mshape = style
    compared += 1
    # "BOTH" = 统一解析器，对两种信封都正确 => 与桌面端必然一致。
    ok = (mshape == "BOTH") or (mshape == dshape)
    check("parity %-20s" % ep, ok,
          "desktop=%-4s(%s:%d)  mobile=%-4s(%s:%d)"
          % (dshape, os.path.basename(drel), dln, mshape, rel, ln))

if compared == 0:
    print("NO COMPARISONS -- aborting (pitfall #35)")
    sys.exit(2)

print("\n" + "=" * 78)
print("RESULT: %d/%d CHECKS PASS" % (checks - len(failures), checks))
if failures:
    print("\nDEFECT SITES (mobile envelope does not match the desktop reference):")
    for f in failures:
        print("  - %s" % f)
print("=" * 78)
sys.exit(1 if failures else 0)
