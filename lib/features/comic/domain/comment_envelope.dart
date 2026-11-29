import '../domain/comment_model.dart';

/// 评论响应信封解析工具。
///
/// 第六十三批：**评论列表的响应信封是嵌套的** —— 真实 API 返回
/// ```json
/// { "data": { "comments": { "docs": [...], "page": 1, "pages": 3,
///                            "limit": 20, "total": 52 },
///             "topComments": [...] } }
/// ```
///
/// 桌面端证据（同一份 `CommentWidget` 同时服务漫画评论与游戏评论）：
///   - `src/component/widget/comment_widget.py:164`
///     `comments = msg.get("data", {}).get("comments", {})`
///   - `src/component/widget/comment_widget.py:180`
///     `for index, info in enumerate(comments.get("docs")):`
///   - `src/component/widget/comment_widget.py:166-169` 读取 `page/pages/limit`
///   - `src/component/widget/comment_widget.py:176`
///     `topComments = msg.get("data", {}).get("topComments", [])`
///
/// 移动端此前读的是**顶层** `data['docs']`，而真实 API 只在
/// `data['comments']['docs']` 里给 docs —— 评论列表因此恒为空。
///
/// 本工具集中处理信封解析，漫画评论 / 我的评论两处共用，
/// 避免再次出现「一处改了一处没改」的分叉。
class CommentEnvelope {
  /// 当前页的评论
  final List<Comment> comments;

  /// 置顶评论（桌面端 `topComments`）
  final List<Comment> topComments;

  /// 当前页号（1 起）
  final int page;

  /// 总页数（1 起）
  final int pages;

  /// 每页条数
  final int limit;

  /// 评论总数
  final int total;

  const CommentEnvelope({
    required this.comments,
    required this.topComments,
    required this.page,
    required this.pages,
    required this.limit,
    required this.total,
  });

  /// 是否还有下一页
  bool get hasMore => page < pages;

  /// 解析 `response.data`（即 HTTP 响应体的顶层）。
  ///
  /// 兼容两种信封：
  ///   1. 嵌套（真实 API / 桌面端）：`data.comments.docs`
  ///   2. 顶层（旧版 / 某些部署）：`data.docs`
  ///
  /// 嵌套优先 —— 与桌面端一致。
  factory CommentEnvelope.fromResponse(Map<String, dynamic> response) {
    final data = response['data'];
    final map = data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};

    // 嵌套信封：data.comments.{docs,page,pages,limit,total}
    final nested = map['comments'];
    final commentsMap = nested is Map
        ? Map<String, dynamic>.from(nested)
        : <String, dynamic>{};

    final docs = commentsMap['docs'] is List
        ? (commentsMap['docs'] as List)
        : (map['docs'] is List ? (map['docs'] as List) : const []);

    final topRaw = map['topComments'];
    final topDocs = topRaw is List ? topRaw : const [];

    return CommentEnvelope(
      comments: Comment.listFrom(docs),
      topComments: Comment.listFrom(topDocs, pinned: true),
      page: _asInt(commentsMap['page']) ?? _asInt(map['page']) ?? 1,
      pages: _asInt(commentsMap['pages']) ?? _asInt(map['pages']) ?? 1,
      limit: _asInt(commentsMap['limit']) ?? _asInt(map['limit']) ?? 0,
      total: _asInt(commentsMap['total']) ?? _asInt(map['total']) ?? 0,
    );
  }

  static int? _asInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v);
    return null;
  }
}
