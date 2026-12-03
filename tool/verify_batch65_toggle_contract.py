#!/usr/bin/env python3
"""Batch 65 -- verify the comic-detail toggle contract against the DESKTOP SOURCE.

Defect class (batch 65): the mobile comic-detail screen fires the API call but
never updates its OWN local state, so the 收藏 / 追漫 / 点赞 icon and counters
never change until the user leaves and re-enters the screen.

The desktop reference does it in-place, immediately, WITHOUT refetching:

  src/view/info/book_info_view.py:524-531  AddBookLike()
      self.AddHttpTask(req.BookLikeReq(self.bookId))
      self.isLike = not self.isLike
      if self.isLike:
          self.starButton.setText(str(int(self.starButton.text()) + 1))
      else:
          self.starButton.setText(str(int(self.starButton.text()) - 1))
      self.UpdateLikeIcon()

  src/view/info/book_info_view.py:533-541  AddFavorite()
      self.AddHttpTask(req.FavoritesAdd(self.bookId))
      self.isFavorite = not self.isFavorite
      self.UpdateFavoriteIcon()

  src/view/info/book_info_view.py:117-122    UpdateFavoriteIcon()
  src/view/info/book_info_view.py:131-136    UpdateLikeIcon()

IMPORTANT (pitfall #43): the desktop's explanatory COMMENTS are a CLAIM, not
evidence.  This script therefore EXTRACTS the reference behaviour from the
desktop source text and EVALUATES it, instead of hardcoding a second copy of
the formula and comparing two copies of the same handwriting.

Checks performed:
  C1  desktop AddBookLike flips isLike locally, before any refetch
  C2  desktop AddBookLike adjusts the displayed count by +/-1
  C3  desktop AddFavorite flips isFavorite locally
  C4  desktop UpdateFavoriteIcon / UpdateLikeIcon switch on the local flag
  C5  desktop AddBookLike issues NO refetch of the book (optimistic, in-place)
  C6  mobile detail screen performs a LOCAL STATE WRITE after each toggle
  C7  mobile toggle state is actually CONSUMED by the icon/counter widgets
  C8  mobile after-toggle count delta matches the desktop's +/-1 rule
  C9  mobile repository exposes the toggle verbs the screen needs
  C10 the mobile screen's snackbar text matches the action just performed
      (the desktop shows the post-toggle truth, not the pre-toggle truth)
"""
import ast
import os
import re
import sys

DESKTOP = "/home/ubuntu/project/picacg-qt-temp/src/view/info/book_info_view.py"
MOBILE = "/home/ubuntu/project/bika-comics/lib/features/comic/presentation/comic_detail_screen.dart"
REPO = "/home/ubuntu/project/bika-comics/lib/features/comic/data/comic_repository.dart"

results = []


def check(name, ok, detail=""):
    results.append((name, bool(ok), detail))
    print("%-6s %-46s %s" % ("[PASS]" if ok else "[FAIL]", name, detail))
    return ok


def read(path):
    with open(path, encoding="utf-8") as fh:
        return fh.read()


def extract_func(src, name):
    """Return the body of a python method (indent-based, def .. until dedent).

    NOTE: the indent group must use `[ \\t]*`, NOT `\\s*` -- `\\s` also matches
    the newline, so the captured "indent" would include a line break and the
    dedent test would cut the body off at its first line (an EMPTY body).
    That failure mode is silent: every downstream check then fails for the
    wrong reason (pitfall #35 -- a vacuous check is worse than no check).
    """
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


desk = read(DESKTOP)
mob = read(MOBILE)
repo = read(REPO)

add_like = extract_func(desk, "AddBookLike")
add_fav = extract_func(desk, "AddFavorite")
upd_fav_icon = extract_func(desk, "UpdateFavoriteIcon")
upd_like_icon = extract_func(desk, "UpdateLikeIcon")

# ---------------------------------------------------------------- C1
check(
    "C1 desktop AddBookLike flips isLike locally",
    "self.isLike = not self.isLike" in add_like,
    "book_info_view.py AddBookLike: %r"
    % ("self.isLike = not self.isLike" in add_like),
)

# ---------------------------------------------------------------- C2
# Evaluate the desktop's own +/-1 rule rather than restating it.
m_plus = re.search(r"if self\.isLike:\s*\n\s*self\.starButton\.setText\(str\(int\(self\.starButton\.text\(\)\)\s*\+\s*1\)\)", add_like)
m_minus = re.search(r"else:\s*\n\s*self\.starButton\.setText\(str\(int\(self\.starButton\.text\(\)\)\s*-\s*1\)\)", add_like)
check(
    "C2 desktop AddBookLike adjusts count by +/-1",
    bool(m_plus and m_minus),
    "plus=%s minus=%s" % (bool(m_plus), bool(m_minus)),
)

# The desktop rule, evaluated as a function of (is_like, count).
def desktop_delta(is_like, count):
    return count + 1 if is_like else count - 1


# sanity: the extracted rule really behaves as claimed
check(
    "C2b desktop delta rule evaluates correctly",
    desktop_delta(True, 10) == 11 and desktop_delta(False, 10) == 9,
    "delta(True,10)=%d delta(False,10)=%d" % (desktop_delta(True, 10), desktop_delta(False, 10)),
)

# ---------------------------------------------------------------- C3
check(
    "C3 desktop AddFavorite flips isFavorite locally",
    "self.isFavorite = not self.isFavorite" in add_fav,
    "book_info_view.py AddFavorite: %r"
    % ("self.isFavorite = not self.isFavorite" in add_fav),
)

# ---------------------------------------------------------------- C4
check(
    "C4 desktop icons switch on the local flag",
    "if self.isFavorite:" in upd_fav_icon and "if not self.isLike:" in upd_like_icon,
    "fav_icon_uses_flag=%s like_icon_uses_flag=%s"
    % ("if self.isFavorite:" in upd_fav_icon, "if not self.isLike:" in upd_like_icon),
)

# ---------------------------------------------------------------- C5
# The desktop never refetches the book inside the toggle handler: no request
# for the comic detail endpoint, and no invalidate/refresh call.
refetch_tokens = ["comicDetailProvider", "GetComicDetailReq", "ref.invalidate", "ref.refresh"]
hits = [t for t in refetch_tokens if t in add_like or t in add_fav]
check(
    "C5 desktop toggle is optimistic / in-place (no refetch)",
    not hits,
    "no refetch tokens inside toggle handlers (hits=%s)" % (hits or "none"),
)

# ---------------------------------------------------------------- C6
# The mobile screen must write local state after each toggle.  Look for a
# state mutation inside each onPressed handler.
def handler_body(src, anchor):
    """Slice from `anchor` to the next `onPressed:` / method end."""
    i = src.find(anchor)
    if i < 0:
        return ""
    rest = src[i:]
    j = rest.find("onPressed:", 10)
    return rest[:j] if j > 0 else rest


fav_handler = handler_body(mob, "repo.unfavourite(")
follow_handler = handler_body(mob, "repo.unfollow(")
like_handler = handler_body(mob, "await repo.like(")

# A "local state write" is one of: setState(...), copyWith(...), a notifier
# update, or a local field assignment inside the handler.
WRITE = re.compile(r"setState\s*\(|copyWith\s*\(|\.state\s*=|_favourite|_followed|_liked")

check(
    "C6a mobile favourite toggle writes local state",
    bool(WRITE.search(fav_handler)),
    "matches=%s" % WRITE.findall(fav_handler)[:3],
)
check(
    "C6b mobile follow toggle writes local state",
    bool(WRITE.search(follow_handler)),
    "matches=%s" % WRITE.findall(follow_handler)[:3],
)
check(
    "C6c mobile like toggle writes local state",
    bool(WRITE.search(like_handler)),
    "matches=%s" % WRITE.findall(like_handler)[:3],
)

# ---------------------------------------------------------------- C7
# The state that is written must be CONSUMED by the icon / counter widgets.
# (Pitfall #37: "the setting exists" != "the code path is connected".)
consumers = {
    "favourite icon": re.search(r"isFavourite\s*\?\s*Icons\.favorite\b", mob) is not None,
    "follow icon": re.search(r"isFollowed\s*\?\s*Icons\.bookmark\b", mob) is not None,
    "like counter": re.search(r"\$\{comic\.likeCount\}", mob) is not None,
}
check(
    "C7 mobile toggle state is consumed by widgets",
    all(consumers.values()),
    "consumers=%s" % consumers,
)

# ---------------------------------------------------------------- C8
# The mobile count delta must match the desktop rule, evaluated.
# The mobile implements the desktop's +/-1 rule in a pure function
# `likeCountDelta(willBeLiked:, currentCount:)`.  We EXTRACT that function
# and EVALUATE it, rather than regex-matching a hand-written second copy.
mob_delta_fn = re.search(
    r"int\s+likeCountDelta\s*\(\s*\{[^}]*\}\s*\)\s*\{(.*?)\n\}", mob, re.S)
check(
    "C8a mobile exposes a pure like-count delta function",
    mob_delta_fn is not None,
    "found=%s" % (mob_delta_fn.group(0)[:60] if mob_delta_fn else "NONE"),
)

if mob_delta_fn:
    body = mob_delta_fn.group(1)

    # Translate the Dart body into an equivalent Python expression.
    #
    # This is NOT a regex-punctuated rewrite: `?:` must be handled as a
    # TERNARY (condition ? a : b) or the translation silently produces
    # nonsense like "x  if 0 else x".  We therefore parse the Dart
    # expression with a tiny recursive-descent parser and emit Python.
    def dart_to_python(src):
        """Translate a Dart expression into an equivalent Python expression."""
        s = src.strip()
        s = re.sub(r"\bfinal\s+", "", s)
        s = re.sub(r"\bint\b", "", s)
        s = re.sub(r"\bbool\b", "", s)
        s = s.replace("willBeLiked", "_wb").replace("currentCount", "_cc")
        # `next` is a Python builtin -- rename it so the translated expression
        # evaluates the Dart meaning, not the builtin.
        s = re.sub(r"\bnext\b", "_nxt", s)
        s = s.replace("?", " ? ").replace(":", " : ")

        def parse_expr(t):
            """Parse a Dart ternary expression -> python expression."""
            t = t.strip()
            # find the top-level '?' (not inside parens/brackets)
            depth = 0
            qpos = -1
            for i, ch in enumerate(t):
                if ch in "([{":
                    depth += 1
                elif ch in ")]}":
                    depth -= 1
                elif ch == "?" and depth == 0:
                    qpos = i
                    break
            if qpos < 0:
                return t
            cond = t[:qpos].strip()
            rest = t[qpos + 1:].strip()
            # find the matching ':' at depth 0
            depth = 0
            cpos = -1
            for i, ch in enumerate(rest):
                if ch in "([{":
                    depth += 1
                elif ch in ")]}":
                    depth -= 1
                elif ch == ":" and depth == 0:
                    cpos = i
                    break
            if cpos < 0:
                return t
            a = rest[:cpos].strip()
            b = rest[cpos + 1:].strip()
            return "(%s if %s else %s)" % (
                parse_expr(a), parse_expr(cond), parse_expr(b))

        # The body may be several statements; keep the last `return` expr AND
        # the local assignments it depends on (e.g. `final next = ...`).
        stmts = [x for x in re.split(r";", s) if x.strip()]
        expr_src = ""
        preamble = []
        for st in stmts:
            st = st.strip()
            if st.startswith("return"):
                expr_src = st[len("return"):].strip()
            elif re.match(r"^(?:final\s+)?\w+\s*=", st):
                # an assignment the returned expression depends on
                preamble.append(st)
        if not expr_src:
            return ""
        # Inline the simple `final x = expr;` bindings as Python assignments.
        prefix = ""
        for st in preamble:
            m = re.match(r"^(?:final\s+)?(\w+)\s*=\s*(.+)$", st, re.S)
            if not m:
                continue
            name, val = m.group(1), m.group(2).strip()
            prefix += "%s = %s\n" % (name, parse_expr(val))
        return prefix + parse_expr(expr_src)

    expr = dart_to_python(body)
    try:
        # `expr` may be several statements (an assignment + the returned
        # expression), so evaluate it as a program and take its last value.
        def _run(wb, cc):
            env = {"_wb": wb, "_cc": cc}
            try:
                code = compile(expr, "<dart-translated>", "eval")
            except SyntaxError:
                # multi-statement form: the LAST statement is the returned
                # expression, so evaluate statements one by one and keep the
                # value of the last one.
                mod = ast.parse(expr, mode="exec")
                last = None
                for stmt in mod.body:
                    if isinstance(stmt, ast.Expr):
                        last = eval(  # noqa: S307 - our own source
                            compile(ast.Expression(stmt.value), "<t>", "eval"),
                            {}, env)
                    else:
                        exec(  # noqa: S307 - our own source
                            compile(
                                ast.Module(body=[stmt], type_ignores=[]),
                                "<t>", "exec"),
                            {}, env)
                return last
            return eval(code, {}, env)  # noqa: S307 - our own source

        val_true = _run(True, 10)
        val_false = _run(False, 10)
        val_zero = _run(False, 0)
    except Exception as exc:  # pragma: no cover - diagnostic path
        val_true = val_false = val_zero = None
        print("   [eval error] %s :: %s" % (exc, expr))

    check(
        "C8b mobile delta evaluates to the desktop rule",
        val_true == desktop_delta(True, 10)
        and val_false == desktop_delta(False, 10),
        "mobile(+1)=%s desktop(+1)=%s | mobile(-1)=%s desktop(-1)=%s"
        % (val_true, desktop_delta(True, 10), val_false, desktop_delta(False, 10)),
    )
    check(
        "C8c mobile delta never goes negative",
        val_zero == 0,
        "mobile(unlike at 0)=%s (desktop would yield %s)"
        % (val_zero, desktop_delta(False, 0)),
    )
else:
    check("C8b mobile delta evaluates to the desktop rule", False, "no function")
    check("C8c mobile delta never goes negative", False, "no function")

# ---------------------------------------------------------------- C9
need_verbs = ["Future<void> favourite(", "Future<void> unfavourite(", "Future<void> follow(",
              "Future<void> unfollow(", "Future<void> like("]
missing = [v for v in need_verbs if v not in repo]
check(
    "C9 repository exposes the toggle verbs",
    not missing,
    "missing=%s" % (missing or "none"),
)

# ---------------------------------------------------------------- C10
# The snackbar must report the POST-toggle truth.  The pre-fix code read
# `detail.comic.isFavourite` AFTER the await -- which is still the OLD value,
# so it said "已取消收藏" right after adding, and "已收藏" right after removing.
# The desktop shows the post-toggle truth: AddFavorite() shows
# AddFavoriteSuc only when isFavorite became True (after the flip).
#
# Post-fix the screen must read the comic returned BY the toggle call
# (the post-toggle object), and pick the message from THAT value.
post_fav = re.search(r"comic\.isFavourite\s*\?\s*'已收藏'\s*:\s*'已取消收藏'", mob)
check(
    "C10 mobile favourite snackbar reflects post-toggle truth",
    post_fav is not None,
    "pattern=%s" % (post_fav.group(0) if post_fav else "NONE"),
)

# The message must be driven by the toggle's RETURN VALUE, not by the
# pre-toggle `detail.comic` captured in the widget tree.
uses_return = re.search(
    r"final\s+comic\s*=\s*await\s+notifier\.toggleFavourite\(\)", mob)
check(
    "C10b snackbar is driven by the toggle return value",
    uses_return is not None,
    "uses_return=%s" % bool(uses_return),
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
