#!/usr/bin/env python3
"""Batch 66 -- verify the GAME COMMENT like contract against the DESKTOP SOURCE.

Two distinct defects were found in the mobile game-comment like path:

D1  WRONG ENDPOINT
    The desktop `GameCommentsLikeReq` posts to  `/comments/{commentId}/like`
    -- the SAME endpoint the regular comic comment like uses.  The mobile
    posts to `/games/{gameId}/comments/{commentId}/like`, an endpoint that
    does not exist on the Pica API and is used nowhere in the desktop.
    => the game comment like button always fails.

D2  NO IN-PLACE UPDATE (the batch-65 "optimistic update" defect class)
    The desktop `CommentsLikeBack` (comment_widget.py:69-88) updates ONLY the
    affected row via `widget.SetLike(isLike)` -- it does NOT refetch the list.
    `SetLike` (comment_item_widget.py:63-71) flips the icon AND adjusts the
    displayed count by +/-1.
    The mobile instead called `ref.invalidate(gameCommentsProvider(gameId))`,
    refetching the whole page, and the count/icon were never updated locally.

D3  SCANNER BLIND SPOT
    The batch-65 UI audit only matched `onPressed:`/`onTap:` handlers.  The
    game comment like is invoked through an `onLike:` callback, so the
    scanner could never see it.  (Same class as the batch-61 manifest blind
    spot: the audit looked for the WRONG SHAPE and therefore found nothing.)
    The scanner is extended to cover `on<Name>:` callbacks.

IMPORTANT (pitfall #43): the desktop's comments are CLAIMS.  Every rule below
is EXTRACTED from the desktop source text and EVALUATED, not restated.
"""
import re
import sys

DESKTOP_REQ = "/home/ubuntu/project/picacg-qt-temp/src/server/req.py"
DESKTOP_WIDGET = "/home/ubuntu/project/picacg-qt-temp/src/component/widget/comment_widget.py"
DESKTOP_ITEM = "/home/ubuntu/project/picacg-qt-temp/src/component/widget/comment_item_widget.py"
MOBILE_REPO = "/home/ubuntu/project/bika-comics/lib/features/game/data/game_comments_repository.dart"
SCANNER = "/home/ubuntu/project/bika-comics/tool/audit_batch65_ui_optimistic.py"

results = []


def check(name, ok, detail=""):
    results.append((name, bool(ok), detail))
    print("%-6s %-52s %s" % ("[PASS]" if ok else "[FAIL]", name, detail))
    return ok


def read(p):
    return open(p, encoding="utf-8").read()


def extract_class(src, name):
    m = re.search(r"^class\s+%s\b.*?(?=^class\s|\Z)" % re.escape(name), src, re.M | re.S)
    return m.group(0) if m else ""


def extract_func(src, name):
    m = re.search(r"^([ \t]*)def\s+%s\s*\(" % re.escape(name), src, re.M)
    if not m:
        return ""
    indent = len(m.group(1))
    lines = src[m.start():].split("\n")
    body = []
    for line in lines:
        if line.strip() and (len(line) - len(line.lstrip())) <= indent and body:
            break
        body.append(line)
    return "\n".join(body)


desk_req = read(DESKTOP_REQ)
desk_widget = read(DESKTOP_WIDGET)
desk_item = read(DESKTOP_ITEM)
mob = read(MOBILE_REPO)

# ---------------------------------------------------------------- D1
game_like = extract_class(desk_req, "GameCommentsLikeReq")
m = re.search(r'url\s*=\s*config\.Url\s*\+\s*"([^"]+)"', game_like)
desktop_url = m.group(1) if m else ""
check(
    "D1a desktop GameCommentsLikeReq url extracted",
    bool(desktop_url),
    "url=%r" % desktop_url,
)

# evaluate the desktop url with a real comment id
desktop_path = desktop_url.format("COMMENT_ID_42")
check(
    "D1b desktop url targets /comments/{id}/like",
    desktop_path == "comments/COMMENT_ID_42/like",
    "resolved=%r" % desktop_path,
)

# the regular comic comment like (fixed in batch 63) for comparison
regular = extract_class(desk_req, "CommentsLikeReq")
m2 = re.search(r'url\s*=\s*config\.Url\s*\+\s*"([^"]+)"', regular)
regular_url = m2.group(1) if m2 else ""
check(
    "D1c desktop game & regular like share one endpoint shape",
    regular_url == desktop_url,
    "regular=%r game=%r" % (regular_url, desktop_url),
)

# ---- mobile side
mob_like = re.search(
    r"Future<[^>]*>\s+likeComment\s*\([^)]*\)\s*async\s*\{(.*?)\n\s*\}", mob, re.S)
check("D1d mobile defines likeComment", mob_like is not None)

mob_urls = re.findall(r"_api\.post\(\s*'([^']+)'", mob_like.group(1)) if mob_like else []
mob_path = mob_urls[0] if mob_urls else ""
check(
    "D1e mobile like endpoint matches the desktop's",
    mob_path == "/comments/$commentId/like",
    "mobile=%r desktop=%r" % (mob_path, desktop_path),
)

# the desktop must NOT use a games-scoped like endpoint anywhere
desk_games_like = re.findall(r'"games/[^"]*like[^"]*"', desk_req)
check(
    "D1f desktop never uses a games-scoped like endpoint",
    not desk_games_like,
    "found=%s" % (desk_games_like or "none"),
)

# the mobile must NOT use it either
check(
    "D1g mobile no longer uses a games-scoped like endpoint",
    "/games/" not in mob_path and "games/\$gameId/comments" not in mob_path,
    "mobile=%r" % mob_path,
)

# ---------------------------------------------------------------- D2
back = extract_func(desk_widget, "CommentsLikeBack")
check(
    "D2a desktop CommentsLikeBack updates only the matched row",
    "widget.SetLike(isLike)" in back and "GetCommnetBack" not in back,
    "SetLike=%s refetch=%s"
    % ("widget.SetLike(isLike)" in back, "GetCommnetBack" in back),
)

check(
    "D2b desktop derives new state from the response action field",
    "action" in back and "like" in back,
    "reads action=%s" % ("action" in back),
)

setlike = extract_func(desk_item, "SetLike")
check(
    "D2c desktop SetLike adjusts the displayed count by +/-1",
    bool(re.search(r"int\(nums\[0\]\)\s*\+\s*1\s*if\s*isLike\s*else", setlike)),
    "count rule present=%s"
    % bool(re.search(r"int\(nums\[0\]\)\s*\+\s*1\s*if\s*isLike\s*else", setlike)),
)

# ---- mobile side: the like handler must NOT invalidate the whole list
# The `onLike:` callback is an arrow function inside a `.map(...)`; its body
# ends at the matching close brace, so slice by brace depth rather than by
# indentation.
def _arrow_body(txt, anchor):
    i = txt.find(anchor)
    if i < 0:
        return ""
    start = txt.find("{", i)
    if start < 0:
        return ""
    depth = 0
    for j in range(start, len(txt)):
        if txt[j] == "{":
            depth += 1
        elif txt[j] == "}":
            depth -= 1
            if depth == 0:
                return txt[start + 1:j]
    return ""


mob_handler_body = _arrow_body(mob, "onLike:")
check("D2d mobile has an onLike handler", bool(mob_handler_body))

if mob_handler_body:
    h = mob_handler_body
    check(
        "D2e mobile like handler does NOT refetch the whole list",
        "ref.invalidate(gameCommentsProvider" not in h,
        "invalidates=%s" % ("ref.invalidate(gameCommentsProvider" in h),
    )
    # The handler may write state DIRECTLY, or DELEGATE to a notifier whose
    # toggle method writes state (verified separately by D2h).  Requiring a
    # direct write would reject the correct delegation pattern.
    direct = bool(re.search(r"copyWith\(|setState\(|\.state\s*=", h))
    delegated = bool(re.search(r"\.notifier\)\s*\.\w*[Tt]oggleLike\(", h))
    check(
        "D2f mobile like handler writes local state (directly or via notifier)",
        direct or delegated,
        "direct=%s delegated=%s" % (direct, delegated),
    )
    check(
        "D2g mobile like handler goes through the notifier",
        "gameCommentsProvider(" in h and ".notifier)" in h,
        "notifier=%s" % ("notifier" in h),
    )

# ---- the notifier itself must write state
check(
    "D2h GameCommentsNotifier.toggleLike writes state in place",
    bool(re.search(r"class\s+GameCommentsNotifier.*?state\s*=\s*AsyncData",
                   mob, re.S)),
    "AsyncData write present=%s"
    % bool(re.search(r"class\s+GameCommentsNotifier.*?state\s*=\s*AsyncData",
                     mob, re.S)),
)

check(
    "D2i GameComment exposes copyWith",
    bool(re.search(r"GameComment\s+copyWith\(", mob)),
    "copyWith=%s" % bool(re.search(r"GameComment\s+copyWith\(", mob)),
)

# ---------------------------------------------------------------- D3
scanner_src = read(SCANNER)
pattern_line = scanner_src.split("HANDLER_START = ")[1].split(")")[0]
check(
    "D3a the UI scanner now covers on<Name>: callbacks (blind spot closed)",
    "on\\w+" in pattern_line or "on\\w" in pattern_line,
    "pattern=%s" % pattern_line.strip()[:70],
)

print("")
print("=" * 100)
passed = sum(1 for _n, ok, _d in results if ok)
print("RESULT: %d/%d CHECKS PASS" % (passed, len(results)))
if passed != len(results):
    print("FAILED CHECKS:")
    for n, ok, d in results:
        if not ok:
            print("  - %s (%s)" % (n, d))
print("=" * 100)
sys.exit(0 if passed == len(results) else 1)
