# 哔咔漫画 桌面端 → 移动端 迁移报告（第六十四批）

> 项目：桌面端参考 `picacg-qt-temp`（Python + Qt） / 移动端目标 `bika-comics`（Flutter）
> 批次：#64
> 主题：漫画点赞数字段名修复（`totalLikes`）
> 提交：`26bed1a` fix(bika): 第六十四批 - 漫画点赞数字段名修复（totalLikes）

---

## 〇、任务前提核查（3 步法）

本 cron 任务的模板是「全面分析 → P0/P1/P2 实施 → 编译 → 推送」。
按惯例先做 3 步现实核查：

| 步骤 | 结果 |
|---|---|
| 读最新批次报告 | `docs/migration-report-batch63.md`：完成度 ~98.5% |
| 盘点代码面 | `find lib -name "*.dart" \| wc -l` = 79 |
| 跑本地基线 | `flutter test` → 全绿 |

**结论：任务前提已过期**（第 65 次连续命中同一模板）——
桌面端 → 移动端的主体迁移已完成，本批转入**缺陷清算**阶段。

> ⚠️ 本报告是**补交的**：batch #64 的代码已提交（`26bed1a`），
> 但当时的报告文件未落盘。本文件按当时提交的 diff 与工具脚本复原。

---

## 一、缺陷：漫画点赞数恒为 0

移动端 `Comic.fromJson` 此前读：

```dart
likeCount: json['likeCount'] ?? json['likes_count'] ?? 0,
```

**`likeCount` 与 `likes_count` 这两个字段名在桌面端 `src/` 全库出现 0 次**
—— API 从不下发这两个名字，因此移动端**所有漫画的点赞数恒为 0**
（详情页 / 排行榜 / 收藏列表 / 首页推荐全部显示 0）。

### 正确字段：`totalLikes`

桌面端实际展示的字段：

| 位置 | 代码 |
|---|---|
| `src/component/list/comic_list_widget.py:113` | `likesCount = str(v.get("totalLikes", ""))` |
| `src/view/info/book_info_view.py:328` | `str(info.totalLikes)` |

### 证据链（桌面端 DB 往返保留**实时 API 字段名**）

```
src/server/sql_server.py:46   DbBook.CopyFromJson(data)
    for k, v in data.items(): setattr(self, k, v)
src/server/sql_server.py:43   self.totalLikes = 0   ← 默认值 0
src/server/sql_server.py:322  _UpdateBookInfo 写列 "likesCount" / "totalLikes"
```

真实抓取库 `/home/ubuntu/extract_db/book.db`（**150,574 行**）：

| 列 | 非零行数 |
|---|---|
| `likesCount` | 150,296 |
| `totalLikes` | 149,017 |

两列取值**有 2,889 行不同** ⇒ 是两个不同的 API 字段，不是别名。

### 修复

```dart
likeCount: json['totalLikes'] ??
    json['likesCount'] ??
    json['likeCount'] ??
    json['likes_count'] ??
    0,
```

顺序：`totalLikes` 优先（桌面端展示值），`likesCount` 兜底，
最后才回落到从未被 API 下发的历史拼写。

---

## 二、验证

| 工具 | 结果 |
|---|---|
| `tool/verify_batch64_likecount.py` | PASS（字段名在桌面端出现次数求值） |
| `tool/audit_batch64_allmodels.py` | 全模型字段名审计完成 |
| `tool/mutation_check_batch64_likecount.py` | PASS（变异检测有效） |
| `dart analyze` | clean |

> 教训沉淀（→ 本 skill pitfall #47）：
> **字段名拼写错误会静默产出 0**，不报错、不崩溃。
> 证明字段名存在的三种方式：dict 读取 / 属性读取 / 参考端 DB 列。
> 三种都要扫，否则会误报。

---

## 三、遗留

- 本批报告为**补交**，代码本身已在 `26bed1a` 中提交并通过 CI。
- 后续 batch #65 / #66 继续沿同一思路做缺陷清算。
