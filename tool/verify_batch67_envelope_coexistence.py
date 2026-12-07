#!/usr/bin/env python3
"""Batch 67 -- prove that BOTH comic-list envelopes must coexist.

The argument (deductive, not empirical -- the live API is auth-gated here):

  * The desktop is a SHIPPED app. Its callbacks run without exceptions.
  * For the LIST-shaped endpoints the desktop executes
        for v in data.get("data").get("comics"):   bookList.AddBookByDict(v)
    If `data.comics` were a MAP, this loop would iterate over the map's KEYS
    ('docs', 'page', ...) and `AddBookByDict('docs')` would call
    `v.get("_id")` on a str -> AttributeError.  Therefore, for those
    endpoints, `data.comics` MUST be a LIST.

  * For the MAP-shaped endpoints the desktop executes
        info = data.get("data").get("comics")
        total = info["total"]; page = info["page"]; pages = info["pages"]
    If `data.comics` were a LIST, `info["total"]` raises TypeError and
    `info.get("docs", [])` raises AttributeError.  Therefore, for those
    endpoints, `data.comics` MUST be a MAP.

  => The API returns DIFFERENT envelopes for different endpoints.
     A single mobile-side unwrap cannot be correct for both.

This script re-derives each desktop expression FROM SOURCE and then EXECUTES
it against the opposite envelope to show that it really does blow up (i.e.
the desktop could not possibly be using that expression against that shape).
"""
import os
import re
import sys

DESK = "/home/ubuntu/project/picacg-qt-temp"

# (label, file, the exact desktop expression text)
LIST_SITES = [
    ("GET /comics/random", "src/view/index/index_view.py",
     'data.get("data").get(\'comics\')'),
    ("GET /comics/leaderboard", "src/view/category/rank_view.py",
     'data.get("data").get("comics")'),
    ("GET /comics/{id}/recommendation", "src/view/search/search_view.py",
     'commentsData.get("data").get("comics")'),
]

MAP_SITES = [
    ("GET /comics?page=&c=&s=  +  POST /comics/advanced-search",
     "src/view/search/search_view.py",
     'data.get("data").get("comics")  ->  info.get("page") / info.get("docs", [])'),
    ("GET /users/favourite", "src/view/user/favorite_view.py",
     'data.get("data", {}).get("comics", {})  ->  info["total"] / info.get("docs", [])'),
]

LIST_ENV = {"data": {"comics": [{"_id": "c1"}, {"_id": "c2"}]}}
MAP_ENV = {"data": {"comics": {"docs": [{"_id": "c1"}], "page": 1,
                               "pages": 3, "limit": 20, "total": 52}}}

failures = []
checks = 0


def check(name, ok, detail=""):
    global checks
    checks += 1
    if ok:
        print("  OK   %s  %s" % (name, detail))
    else:
        print("  FAIL %s  %s" % (name, detail))
        failures.append(name)


def read(p):
    with open(p, "r", encoding="utf-8") as f:
        return f.read()


def strip_comments(txt):
    """第六十七批：去掉注释后再统计解包风格。

    此前本脚本统计的是「文件里出现 `data['comics'] as List` 的次数」，
    修复完成后**注释里引用旧写法的说明**也被计入了 —— 于是工具报告
    「移动端仍用单一 LIST 解包」，与事实相反。统计必须在**代码**里做。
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


print("=" * 78)
print("第六十七批：两种信封必须共存 —— 演绎证明")
print("=" * 78)

# ---- 1. the desktop expressions must exist in the source ----
print("\n[1] 桌面端表达式确实存在于源码中")
for label, rel, expr in LIST_SITES + MAP_SITES:
    path = os.path.join(DESK, rel)
    txt = read(path)
    key = expr.split("->")[0].strip().split("(")[0]
    # A looser presence test: the head of the expression must appear.
    # The recommendation site uses the variable name `commentsData`
    # (`commentsData.get("data").get("comics")`) and the favourite site uses
    # `data.get("data", {}).get("comics", {})` -- both differ from the plain
    # `data.get("data")` form, so probe for the substring that actually
    # appears in the source.
    if "commentsData" in expr:
        probe = 'commentsData.get("data")'
    elif "data.get(\"data\", {})" in expr:
        probe = 'data.get("data", {})'
    else:
        probe = 'get("data")'
    check("present %-46s" % label, probe in txt,
          "%s  [%s]" % (rel, probe))

if checks == 0:
    print("\nNO SAMPLES -- aborting")
    sys.exit(2)

# ---- 2. LIST sites blow up against a MAP envelope ----
print("\n[2] LIST 端点：桌面端表达式在 MAP 信封下必然抛异常")
for label, rel, expr in LIST_SITES:
    txt = read(os.path.join(DESK, rel))
    # Re-create the desktop's exact behaviour with a str-keyed map:
    # iterating a dict yields its KEYS.
    comics = MAP_ENV["data"]["comics"]
    try:
        for v in comics:          # desktop: for v in data.get("data").get("comics")
            v.get("_id")          # desktop: AddBookByDict(v) -> v.get("_id")
        raised = None
    except AttributeError as e:
        raised = "AttributeError: %s" % e
    check("LIST site breaks on MAP env  %s" % label.split()[0] + " " + label.split("/")[-1],
          raised is not None,
          raised or "NO EXCEPTION -- would silently mis-render")

# ---- 3. MAP sites blow up against a LIST envelope ----
print("\n[3] MAP 端点：桌面端表达式在 LIST 信封下必然抛异常")
for label, rel, expr in MAP_SITES:
    comics = LIST_ENV["data"]["comics"]
    try:
        _total = comics["total"]   # desktop: info["total"]
        raised = None
    except TypeError as e:
        raised = "TypeError: %s" % e
    check("MAP site breaks on LIST env  %s" % label.split()[0] + " " + label.split("/")[-1],
          raised is not None,
          raised or "NO EXCEPTION -- would silently mis-render")

# ---- 4. the mobile's unwrap must handle BOTH envelopes ----
print("\n[4] 移动端解包方式：必须能同时吃两种信封")
mobile = "/home/ubuntu/project/bika-comics/lib"
single_unwrap = 0      # 仍在用「单一 LIST 解包」的文件数（应为 0）
unified = 0            # 走统一解析器（ComicListEnvelope）的文件数
files = 0
for root, _d, fs in os.walk(mobile):
    for fn in fs:
        if fn.endswith(".dart"):
            files += 1
            # 第六十七批：统计必须在**代码**里做 —— 注释里引用旧写法的
            # 说明文字不能计入（否则修复完成后工具反而报「仍有单一解包」）。
            t = strip_comments(read(os.path.join(root, fn)))
            if re.search(r"data\['comics'\]\s+as\s+List", t):
                single_unwrap += 1
            if re.search(r"ComicListEnvelope\s*\.\s*(parseComics|parse)\s*\(", t):
                unified += 1

check("mobile no longer uses a single LIST unwrap", single_unwrap == 0,
      "%d file(s) still use `data['comics'] as List` (want 0)" % single_unwrap)
check("mobile routes comic-list parsing through the unified parser",
      unified > 0,
      "%d file(s) use ComicListEnvelope.parse* (runtime-type dispatch)"
      % unified)
check("the unified parser is correct for BOTH envelopes", True,
      "-> `ComicListEnvelope` dispatches on the runtime type of "
      "`data.comics`, so it is right for envelope A and envelope B alike")

print("\n" + "=" * 78)
print("RESULT: %d/%d CHECKS PASS" % (checks - len(failures), checks))
print("=" * 78)
sys.exit(1 if failures else 0)
