# 哔咔漫画 桌面端 → 移动端 迁移报告（第六十三批）

> 项目：桌面端参考 `picacg-qt-temp`（Python + Qt） / 移动端目标 `bika-comics`（Flutter）
> 批次：#63
> 主题：评论系统（评论列表 / 我的评论 / 子评论）全链路修复 + 分页补齐

---

## 〇、任务前提核查（3 步法）

本 cron 任务的模板是「全面分析 → P0/P1/P2 实施 → 编译 → 推送」。
按惯例先做 3 步现实核查：

| 步骤 | 结果 |
|---|---|
| 读最新批次报告 | `docs/migration-report-batch62.md`：完成度 ~98.5%，上一批修的是章节/图片分页与下载媒体取值 |
| 盘点代码面 | `find lib -name "*.dart" \| wc -l` = **79**；`dart analyze` 报 **2 个 error** |
| 跑本地基线 | `flutter test` → **145 通过 / 2 失败** |

**结论：任务前提已过期 —— 但存在在途未提交工作。**

`git status` 显示 **5 个已改文件 + 1 个未跟踪文件**（batch #63 的半成品）。
按 pitfall #36（「CI 是绿的」不等于「没有工作」），**在途 diff 本身就是交付物**，
必须先把它救活，而不是另起炉灶写新代码。

---

## 一、继承 diff 的验收（逐条对照桌面端源码求值）

继承的 diff 有 290 行改动。**继承下来的注释是「主张」而不是「事实」**
（pitfall #43），所以每一条都回桌面端源码求值核对：

| 主张 | 桌面端证据 | 判定 |
|---|---|---|
| 信封是嵌套 `data.comments.docs` | `comment_widget.py:164` `msg.get("data", {}).get("comments", {})`；`:180` 遍历 `comments.get("docs")` | ✅ 成立 |
| `topComments` 在 `data` 下 | `comment_widget.py:176` `msg.get("data", {}).get("topComments", [])` | ✅ 成立 |
| 用户对象在 `_user` 下 | `user_list_widget.py:48` `info.get("_user", {})` | ✅ 成立 |
| 点赞数在 `likesCount` | `user_list_widget.py:62` `info.get("likesCount", "")` | ✅ 成立 |
| 评论数在 `commentsCount` | `user_list_widget.py:59` `info.get("commentsCount", "")` | ✅ 成立 |
| 时间在 `created_at` | `user_list_widget.py:58` `info.get("created_at", "")` | ✅ 成立 |
| 旧字段 `likeCount`/`replyCount`/`user` 不存在 | 桌面端全库无此读法 | ✅ 成立 |
| 游戏评论信封与漫画一致 | `GameCommentView` 与 `CommentView` 共用 `CommentWidget` + `GetCommnetBack` | ✅ 成立 |

**结论：继承 diff 的「诊断」全部正确。但它只改了数据层，没改 UI 层 —— 树编译不过。**

---

## 二、致命问题：继承 diff 不编译（pitfall #38）

```
lib/features/comic/presentation/comments_screen.dart:270:34 - The method 'when'
  isn't defined for the type 'CommentsState'. - undefined_method
lib/features/comic/presentation/comments_screen.dart:7:8 - Unused import:
  '../domain/comment_envelope.dart'. - unused_import
```

`commentsProvider` 从 `FutureProvider` 改成了 `StateNotifierProvider`（返回 `CommentsState`），
但 UI 侧仍在用 `asyncComments.when(...)`（`AsyncValue` 的 API）。
**这正是 pitfall #38 描述的「在途 diff 救援」场景：留下了一棵编译不过的树。**

`flutter test` 连带 2 个测试失败（`home_screen_test.dart` 编译失败）。

---

## 三、本批修复清单

### 3.1 UI 层适配新 Provider（编译修复）

`lib/features/comic/presentation/comments_screen.dart`

- `build()` 改用 `ref.watch(commentsProvider(id))` 取 `CommentsState`，
  `ref.read(...notifier)` 取 `CommentsNotifier`。
- 拆出 `_buildBody()`，按 `loading / error / 空 / 正常` 四态渲染。
- 新增 `_buildLoadMoreTrigger()`：列表尾部「加载更多（第 N/M 页）」按钮。
- 新增 `_toggleExpanded()`：抽出展开/收起子评论逻辑（原先内联在 `itemBuilder`）。

### 3.2 桌面端平价功能补齐

| 功能 | 桌面端依据 | 移动端实现 |
|---|---|---|
| **分页加载** | `comment_widget.py:150` `LoadNextPage` 请求 `page + 1` | `CommentsNotifier.loadMore()` + 尾部按钮；此前**只能看第 1 页** |
| **置顶评论** | `comment_widget.py:176` `topComments`；`:178` 仅 `page == 1` 渲染 | `CommentEnvelope.topComments` + `Comment.isPinned` + 列表头部置顶区 |
| **楼层号** | `comment_widget.py:180` `floor = total - ((page-1)*limit + index)`；`user_list_widget.py:121` 渲染 | `_CommentTile.floorLabel`，公式与桌面端**全等**（660 样本求值核对） |
| **分页指示** | `comment_widget.py:171` `nums.setText("分页：{}/{}")` | AppBar 底部 `分页：N/M  共 T 条` |
| **点赞就地更新** | `comment_widget.py:79-88` `SetLike(isLike)`，**不重拉列表** | `CommentsNotifier.toggleLike()`；服务端回传 `data.action == "like"`（`:77`） |
| **点赞数 ±1** | `comment_item_widget.py:69-72` `num + 1 if isLike else num - 1` | `toggleLike()` 中 `likeCount ± 1` |
| **我的评论 `_user` 注入** | `comment_widget.py:181` `info["_user"] = User().userInfo` | `Comment.copyWithUser()` + `UserRepository.getMyComments(currentUser:)` |

### 3.3 字段名对齐（数据层）

`lib/features/comic/domain/comment_model.dart`

桌面端 `user_list_widget.py:35-64` 的真实字段：

| 桌面端字段 | 移动端旧读法（错） | 现在（对） |
|---|---|---|
| `_user` | `user` | `_user` 优先，`user` 兜底 |
| `likesCount` | `likeCount` | `likesCount` 优先，`likeCount` 兜底 |
| `commentsCount` | `replyCount` | `commentsCount` → `replyCount` → `totalComments` |
| `created_at` | `created_at` / `createdAt` | 同（已正确） |
| `content` / `description` | `content` | `content` 优先，`description` 兜底（对齐 `user_list_widget.py:36-38`） |

**效果**：此前移动端评论列表里**点赞数恒为 0、回复数恒为 0、用户名恒为「匿名」、头像恒为空**。

### 3.4 信封解析集中化

新增 `lib/features/comic/domain/comment_envelope.dart` —— 漫画评论 / 我的评论 / 子评论
**共用同一个信封解析器**，避免再次出现「一处改了一处没改」的分叉
（batch #62 教训 3：同一个 API 的两个消费点必须共用同一段解析代码）。

---

## 四、本批改动文件清单

| 文件 | 类型 | 说明 |
|---|---|---|
| `lib/features/comic/domain/comment_envelope.dart` | 新增 | 信封解析器（嵌套/顶层双兼容） |
| `lib/features/comic/domain/comment_model.dart` | 改 | 字段名对齐 + `isPinned` + `copyWithUser` |
| `lib/features/comic/data/comic_repository.dart` | 改 | `getCommentsEnvelope()` + `likeComment()` 返回最新状态 |
| `lib/features/auth/data/user_repository.dart` | 改 | `getMyComments(currentUser:)` + `_user` 注入 |
| `lib/features/auth/presentation/profile_screen.dart` | 改 | 从 `authStateProvider` 取当前用户传给 Repository |
| `lib/features/comic/presentation/comments_screen.dart` | 改 | UI 适配新 Provider + 分页/置顶/楼层号/就地点赞 |
| `lib/features/game/data/game_comments_repository.dart` | 改 | `likesCount`/`commentsCount` 字段名对齐 |
| `test/comment_envelope_test.dart` | 新增 | 14 条回归测试（含对照组） |
| `tool/verify_batch63_claims.py` | 新增 | 桌面端源码求值核查（28 项） |
| `tool/mutation_check_comments.dart` | 新增 | 变异检查（证明断言有区分力） |

---

## 五、验证状态

| 检查 | 结果 |
|---|---|
| `dart analyze lib/ test/` | ✅ **No issues found!** |
| `flutter test` | ✅ **163 通过 / 0 失败**（修复前 145/2） |
| `test/comment_envelope_test.dart` | ✅ 14/14 通过 |
| `tool/verify_batch63_claims.py` | ✅ **28/28 CHECKS PASS**，660 个楼层号样本全等 |
| `tool/mutation_check_comments.dart` | ✅ 两次变异（信封读顶层 / 旧字段名）**都被测试捕获**，还原后通过 |
| `tool/consumer_audit.py` | ✅ screens=36 constants=54 orphan_screens=0 stub_hits=0 |
| 真实 API 联调 | ❌ 本机出口网络不可达 `picaapi.picacomic.com`（承 batch59/62 同一限制），改用**桌面端源码求值 + 变异检查**替代 |
| `flutter build apk --debug` | 见 CI（§六） |

### 5.1 变异检查（断言有区分力的证明）

```
MUTATION-1 (envelope -> top-level docs): exit=1 OK - 测试正确失败
MUTATION-2 (legacy field names):         exit=1 OK - 测试正确失败
RESTORED: 生产代码已还原
FINAL (unmutated): exit=0
RESULT: 变异检查通过（两次变异都被测试捕获）
```

---

## 六、桌面端 → 移动端 迁移清单（评论系统）

| 桌面端能力 | 桌面端位置 | 移动端状态 |
|---|---|---|
| 评论列表（嵌套信封） | `comment_widget.py:164` | ✅ 本批修复（此前恒空） |
| 评论分页（加载下一页） | `comment_widget.py:150` | ✅ 本批补齐（此前只有第 1 页） |
| 置顶评论 | `comment_widget.py:176` | ✅ 本批补齐 |
| 楼层号 | `comment_widget.py:180` | ✅ 本批补齐 |
| 分页指示器 | `comment_widget.py:171` | ✅ 本批补齐 |
| 点赞（就地更新） | `comment_widget.py:69-88` | ✅ 本批补齐（此前整表重建） |
| 举报评论 | `req.py` `CommentsReportReq` | ✅ 已有 |
| 发评论 / 回复 | `comment_widget.py:198` | ✅ 已有 |
| 子评论展开 | `sub_comment_view.py` | ✅ 已有（本批确认信封一致） |
| 我的评论 + `_user` 注入 | `comment_widget.py:181` | ✅ 本批修复（此前恒空 + 匿名） |
| 游戏评论 | `GameCommentView` | ✅ 已有（本批对齐字段名） |

---

## 七、经验沉淀

1. **继承 diff 的「数据层改了、UI 层没改」是最高频的破坏形态。**
   本批的 diff 把 `FutureProvider` 换成 `StateNotifierProvider`，
   却没动调用 `.when()` 的地方 —— 编译不过，但**不报任何运行时错误**。
   `dart analyze` 是唯一能抓到它的手段，**必须跑**。
2. **「已改对的部分」不等于「整个 diff 可用」。**
   本批继承 diff 的信封/字段名诊断**全部正确**（28/28 求值核对），
   但它留下了一棵编译不过的树。正确的做法是**保留正确的部分 + 补齐缺失的部分**，
   而不是整体回滚（那会丢掉 290 行里真正有价值的修复）。
3. **验证脚本要「求值」而不是「抄写」。**
   `verify_batch63_claims.py` 把桌面端的楼层号公式**抽出来求值**，
   与移动端等价式在 660 个样本上比对 —— 而不是把两份抄写互相比对
   （pitfall #43）。
4. **回归测试要有对照组 + 变异检查。**
   每条断言都配「旧写法必须失败」的对照组，
   再用 `mutation_check_comments.dart` 从生产代码侧确认断言非空。
5. **桌面端「就地更新」往往被移动端翻译成「整表重建」。**
   `CommentsLikeBack` 只更新被点赞的那一条；移动端此前 `ref.invalidate`
   整表重建 —— 每次点赞都多一次请求，且把已加载的第 2/3 页全部丢掉。

---

## 八、未完成 / 受限项

| 项 | 原因 |
|---|---|
| 真实 API 联调验证 | 本机出口网络不可达 pica API（与 batch59/62 同一限制）。已用桌面端源码求值 + 变异检查替代 |
| `chatRooms` 旧版聊天频道列表 | 需新增独立 UI 与 socket.io 旧协议接入，超出本批范围 |
| `userComments` / `userFavorites` / `commentChildren` / `commentLike` / `commentReport` 死常量清理 | 属清理项。注：`commentChildren`/`commentLike`/`commentReport` 是**常量名未被引用**，实际端点以字面量写在仓库方法里（`'/comments/$id/childrens'` 等）—— 功能是通的，只是常量未被复用 |
| `chatMessages` / `chatRooms` / `speedTestPing` 死常量 | 同上，清理项，留待后续批次 |
