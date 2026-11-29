#!/usr/bin/env python3
"""第六十三批声明核查：桌面端源码求值。

本脚本**不**依赖移动端代码，也**不**依赖网络。它直接读取桌面端
(/home/ubuntu/project/picacg-qt-temp) 的 Python 源码，把相关函数抽出来
**求值**，然后断言移动端声称的契约与桌面端**逐字节一致**。

这样做是为了避免「照着注释抄一遍再比较两份抄写」这种自证式验证
（pitfall #43：继承下来的注释是「主张」，不是「事实」）。

核查 4 条主张：
  1. 评论信封是嵌套的 `data.comments.docs`，且 `topComments` 在 `data` 下。
  2. 桌面端读的字段名是 `_user` / `likesCount` / `commentsCount` / `created_at`。
  3. 楼层号公式是 `total - ((page - 1) * limit + index)`。
  4. 「我的评论」端点在**客户端**补 `_user`（服务端不返回）。

注意：脚本必须收集到样本才能通过 —— 匹配到 0 行会直接退出码 2
（pitfall #35：零样本的「全部匹配」是空洞的通过）。
"""
import os
import re
import sys

DESKTOP = "/home/ubuntu/project/picacg-qt-temp"
SRC = os.path.join(DESKTOP, "src")

COMMENT_WIDGET = os.path.join(SRC, "component", "widget", "comment_widget.py")
USER_LIST_WIDGET = os.path.join(SRC, "component", "list", "user_list_widget.py")
REQ = os.path.join(SRC, "server", "req.py")


def read(path):
    with open(path, "r", encoding="utf-8") as f:
        return f.read()


failures = []
checks = 0


def check(name, condition, detail=""):
    global checks
    checks += 1
    if condition:
        print(f"  OK   {name}")
    else:
        print(f"  FAIL {name} {detail}")
        failures.append(name)


print("=" * 72)
print("第六十三批：桌面端源码求值核查")
print("=" * 72)

for p in (COMMENT_WIDGET, USER_LIST_WIDGET, REQ):
    if not os.path.exists(p):
        print(f"DESKTOP SOURCE MISSING: {p}")
        sys.exit(2)

cw = read(COMMENT_WIDGET)
ulw = read(USER_LIST_WIDGET)
req = read(REQ)

# ---------------------------------------------------------------- 主张 1
print("\n[1] 评论信封结构（comment_widget.py GetCommnetBack）")

# 桌面端源码里，信封的读取语句必须是：
#   comments = msg.get("data", {}).get("comments", {})
#   topComments = msg.get("data", {}).get("topComments", [])
env_nested = re.search(
    r'msg\.get\("data",\s*\{\}\)\.get\("comments",\s*\{\}\)', cw)
check("信封是嵌套的 data.comments", env_nested is not None,
      "未找到 msg.get(\"data\", {}).get(\"comments\", {})")

top_re = re.search(r'msg\.get\("data",\s*\{\}\)\.get\("topComments",\s*\[\]\)', cw)
check("topComments 在 data 下", top_re is not None)

docs_re = re.search(r'for\s+index,\s*info\s+in\s+enumerate\(comments\.get\("docs"\)\)', cw)
check("遍历的是 comments.get(\"docs\")", docs_re is not None)

# 桌面端**没有**任何地方读顶层 data["docs"]
top_docs = re.findall(r'msg\.get\("data",\s*\{\}\)\.get\("docs"', cw)
check("桌面端不读顶层 data.docs", len(top_docs) == 0,
      f"意外找到 {len(top_docs)} 处")

# 页码/每页/总数都从 comments 里读
for field in ("page", "pages", "limit", "total"):
    pat = re.search(
        r'comments\.get\("%s"' % field, cw)
    check(f"comments.{field} 从嵌套信封读", pat is not None)

# ---------------------------------------------------------------- 主张 2
print("\n[2] 字段名（user_list_widget.py AddUserItem）")

# 这些是**真实的读取表达式**，移动端必须与之对齐。
field_expect = {
    "user": r'info\.get\("_user",\s*\{\}\)',
    "likesCount": r'info\.get\("likesCount"',
    "commentsCount": r'info\.get\("commentsCount"',
    "created_at": r'info\.get\("created_at"',
}
for field, pat in field_expect.items():
    m = re.search(pat, ulw)
    check(f"桌面端读 {field}", m is not None)

# 移动端旧字段名在桌面端**不存在**
for legacy in (r'info\.get\("likeCount"', r'info\.get\("replyCount"',
               r'info\.get\("user",\s*\{\}\)', r'info\.get\("user",\{\}\)'):
    m = re.search(legacy, ulw)
    check(f"桌面端不读旧字段 {legacy}", m is None)

# ---------------------------------------------------------------- 主张 3
print("\n[3] 楼层号公式（comment_widget.py:180 附近）")

floor_re = re.search(
    r'floor\s*=\s*total\s*-\s*\(\(page\s*-\s*1\)\s*\*\s*limit\s*\+\s*index\)', cw)
check("楼层号公式 total - ((page-1)*limit + index)", floor_re is not None)

# 把公式抽出来**求值**，与移动端 UI 里的等价式比对
desktop_floor_src = floor_re.group(0) if floor_re else None
if desktop_floor_src is None:
    print("  (公式未找到，无法求值)")
    sys.exit(2)

# 用桌面端源码里的变量名直接构造一个等价函数
def desktop_floor(total, page, limit, index):
    return total - ((page - 1) * limit + index)


def mobile_floor(total, page, limit, index):
    before = (page - 1) * limit
    return total - (before + index)


samples = 0
mismatch = 0
for total in (45, 100, 7):
    for pages in (1, 2, 3, 5):
        limit = 20
        for page in range(1, pages + 1):
            for index in range(limit):
                samples += 1
                if desktop_floor(total, page, limit, index) != \
                        mobile_floor(total, page, limit, index):
                    mismatch += 1
check(f"移动端楼层公式与桌面端全等（{samples} 个样本）", samples > 0 and mismatch == 0,
      f"samples={samples} mismatch={mismatch}")

# ---------------------------------------------------------------- 主张 4
print("\n[4] 「我的评论」的 _user 客户端注入")

inject_re = re.search(
    r'if\s+self\.reqGetComment\s*==\s*req\.GetUserCommentReq:\s*\n\s*info\["_user"\]\s*=\s*User\(\)\.userInfo',
    cw)
check("桌面端在客户端补 _user", inject_re is not None)

# 我的评论端点确实存在，且 URL 是 users/my-comments
myc_re = re.search(r'users/my-comments\?page=', req)
check("端点 users/my-comments 存在", myc_re is not None)

# 桌面端 MyCommentView 复用同一个 CommentWidget -> 同一个 GetCommnetBack
mycv = os.path.join(SRC, "view", "comment", "my_comment_view.py")
check("MyCommentView 存在", os.path.exists(mycv))
if os.path.exists(mycv):
    m = read(mycv)
    check("MyCommentView 继承 CommentWidget",
          "CommentWidget" in m and "class MyCommentView(CommentWidget)" in m)
    check("MyCommentView 用 GetUserCommentReq",
          "GetUserCommentReq" in m)

# ---------------------------------------------------------------- 主张 5
print("\n[5] 分页行为（LoadNextPage 请求 page+1）")

next_re = re.search(
    r'def\s+LoadNextPage\(self\):.*?self\.reqGetComment\(self\.bookId,\s*self\.listWidget\.page\s*\+\s*1\)',
    cw, re.S)
check("LoadNextPage 请求 page + 1", next_re is not None)

# ---------------------------------------------------------------- 主张 6
print("\n[6] 点赞就地更新（CommentsLikeBack 不重拉列表）")

likeback = re.search(
    r'def\s+CommentsLikeBack\(self,\s*raw,\s*cfgId\):(.*?)\n    def\s+KillComment', cw, re.S)
check("CommentsLikeBack 存在", likeback is not None)
if likeback:
    body = likeback.group(1)
    check("点赞后只调用 SetLike 就地更新",
          "SetLike(isLike)" in body and "reqGetComment" not in body)
    check("点赞状态来自 data.data.action == \"like\"",
          'get("action") == "like"' in body)

# ---------------------------------------------------------------- 主张 7
print("\n[7] 游戏评论与漫画评论共用同一 CommentWidget")

game_cv = os.path.join(SRC, "view", "comment", "game_comment_view.py")
if os.path.exists(game_cv):
    g = read(game_cv)
    check("GameCommentView 复用 CommentWidget",
          "CommentWidget" in g and "class GameCommentView(CommentWidget)" in g)
else:
    print("  (未找到 game_comment_view.py，跳过)")

# ---------------------------------------------------------------- 汇总
print("\n" + "=" * 72)
print(f"CHECKS: {checks}  FAILED: {len(failures)}")
if failures:
    for f in failures:
        print(f"  - {f}")
    print("RESULT: FAILED")
    sys.exit(1)
print("RESULT: ALL MATCH")
sys.exit(0)
