import '../../../core/utils/media_url.dart';

/// 评论模型
///
/// 第六十三批：字段名对齐桌面端 `src/component/list/user_list_widget.py:35-64`
/// （`AddUserItem`）。桌面端读取的是：
///   - 用户对象在 **`_user`** 下（`info.get("_user", {})`），**不是** `user`
///   - 点赞数在 **`likesCount`**
///   - 评论数在 **`commentsCount`**
///   - 时间在 **`created_at`**
///
/// 原实现读的是 `likeCount` / `replyCount` / `user` —— 三个字段名都不存在于
/// 真实 API 响应里，导致移动端评论列表里点赞数恒为 0、回复数恒为 0、
/// 用户名恒为「匿名」、头像恒为空。
///
/// 为兼容不同服务端版本，这里**同时**接受新旧两套字段名，
/// 桌面端那一套（`_user` / `likesCount` / `commentsCount`）优先。
class Comment {
  final String id;
  final String userId;
  final String userName;
  final String userAvatar;
  final String content;
  final int likeCount;
  final bool isLiked;
  final String createdAt;
  final String? parentId;
  final int replyCount;

  /// 第六十三批：是否为置顶评论（桌面端 `topComments`）。
  final bool isPinned;

  const Comment({
    required this.id,
    required this.userId,
    required this.userName,
    required this.userAvatar,
    required this.content,
    required this.likeCount,
    required this.isLiked,
    required this.createdAt,
    this.parentId,
    this.replyCount = 0,
    this.isPinned = false,
  });

  factory Comment.fromJson(Map<String, dynamic> json) {
    // 桌面端 `user_list_widget.py:48` -> `info.get("_user", {})`
    // 旧版服务端可能直接给 `user`，两个都接受，`_user` 优先。
    final user = (json['_user'] is Map)
        ? Map<String, dynamic>.from(json['_user'] as Map)
        : (json['user'] is Map
            ? Map<String, dynamic>.from(json['user'] as Map)
            : <String, dynamic>{});

    // 桌面端 `user_list_widget.py:62` -> `info.get("likesCount", "")`
    // 兼容旧字段 `likeCount`。
    final likeCount = _asInt(json['likesCount']) ?? _asInt(json['likeCount']) ?? 0;

    // 桌面端 `user_list_widget.py:59` -> `info.get("commentsCount", "")`
    // 兼容旧字段 `replyCount` / `totalComments`。
    final replyCount = _asInt(json['commentsCount']) ??
        _asInt(json['replyCount']) ??
        _asInt(json['totalComments']) ??
        0;

    return Comment(
      id: json['_id']?.toString() ?? json['id']?.toString() ?? '',
      userId: user['_id']?.toString() ?? user['id']?.toString() ?? '',
      userName: user['name']?.toString() ??
          user['username']?.toString() ??
          json['userName']?.toString() ??
          '匿名',
      userAvatar: _parseAvatar(user['avatar']),
      content: json['content']?.toString() ?? json['description']?.toString() ?? '',
      likeCount: likeCount,
      isLiked: json['isLiked'] == true || json['liked'] == true,
      createdAt: json['created_at']?.toString() ??
          json['createdAt']?.toString() ??
          '',
      parentId: json['parent'] is Map
          ? (json['parent'] as Map)['_id']?.toString()
          : json['parent']?.toString() ??
              json['parentId']?.toString(),
      replyCount: replyCount,
      isPinned: json['isPinned'] == true,
    );
  }

  /// 用登录用户信息覆盖评论的用户字段。
  ///
  /// 桌面端 `comment_widget.py:181` 对「我的评论」端点的做法是
  /// ```python
  /// if self.reqGetComment == req.GetUserCommentReq:
  ///     info["_user"] = User().userInfo
  /// ```
  /// —— 在**渲染之前**把当前登录用户塞进 doc 的 `_user` 键，
  /// 于是 `user_list_widget.py:48` 的 `info.get("_user", {})` 就能取到它。
  ///
  /// 移动端等价实现：把 `_user` 替换成传入的用户 Map 后重新解析。
  /// 传空 Map 时不做任何事（保留原有解析结果）。
  Comment copyWithUser(Map<String, dynamic> user) {
    if (user.isEmpty) return this;
    return Comment.fromJson({
      '_id': id,
      '_user': user,
      'content': content,
      'likesCount': likeCount,
      'isLiked': isLiked,
      'created_at': createdAt,
      'parent': parentId,
      'commentsCount': replyCount,
      'isPinned': isPinned,
    });
  }

  /// 把响应体里的评论 doc 转成模型；`isPinned` 由调用方按来源（topComments）标注。
  static List<Comment> listFrom(
    List<dynamic> docs, {
    bool pinned = false,
  }) {
    return docs
        .whereType<Map>()
        .map((e) {
          final c = Comment.fromJson(Map<String, dynamic>.from(e));
          return pinned
              ? Comment(
                  id: c.id,
                  userId: c.userId,
                  userName: c.userName,
                  userAvatar: c.userAvatar,
                  content: c.content,
                  likeCount: c.likeCount,
                  isLiked: c.isLiked,
                  createdAt: c.createdAt,
                  parentId: c.parentId,
                  replyCount: c.replyCount,
                  isPinned: true,
                )
              : c;
        })
        .toList();
  }

  static int? _asInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v);
    return null;
  }

  static String _parseAvatar(dynamic avatar) {
    if (avatar == null) return '';
    if (avatar is String) return avatar;
    if (avatar is Map) {
      // 桌面端 `user_list_widget.py:116` 用 `ToolUtil.GetRealUrl(fileServer, path)`
      return mediaUrlFrom(avatar);
    }
    return '';
  }
}
