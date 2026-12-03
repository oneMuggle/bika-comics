import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/utils/media_url.dart';
import '../../../shared/constants/app_colors.dart';
import '../../../shared/widgets/cached_image.dart';

/// 游戏评论 Repository（独立于漫画评论 — 端点不同）
class GameCommentsRepository {
  final _api = ApiClient.instance;

  /// GET /games/{id}/comments?page=N
  ///
  /// 第六十三批说明：本仓库**本来就用的是嵌套信封**
  /// （`data['comments']['docs']`），与桌面端一致 —— 它是同代码库里唯一
  /// 读对了信封的地方，也正因如此才能反证漫画评论读器的顶层 `data['docs']`
  /// 是异常写法。桌面端 `GameCommentView` 与 `CommentView` **共用同一个
  /// `CommentWidget` 与同一个 `GetCommnetBack`**（`comment_widget.py:155-190`），
  /// 因此游戏评论与漫画评论的信封完全一致。
  Future<List<GameComment>> getComments(String gameId, {int page = 1}) async {
    final response = await _api.get(
      '/games/$gameId/comments',
      queryParameters: {'page': page},
    );
    final data = response.data is Map ? response.data['data'] : null;
    final docs = (data is Map && data['comments'] is Map)
        ? (data['comments']['docs'] as List? ?? const [])
        : (data is Map && data['docs'] is List)
            ? (data['docs'] as List? ?? const [])
            : const [];
    return docs
        .whereType<Map>()
        .map((m) => GameComment.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  /// POST /games/{id}/comments
  Future<void> sendComment(String gameId, String content) async {
    await _api.post(
      '/games/$gameId/comments',
      data: {'content': content},
    );
  }

  /// POST /comments/{commentId}/like
  ///
  /// 第六十六批修复：此前移动端打的是
  /// `POST /games/{gameId}/comments/{commentId}/like` ——
  /// **这个端点在 Pica API 上根本不存在**，桌面端也从未使用过
  /// （`src/server/req.py` 全库无 `games/.../like`）。
  ///
  /// 桌面端 `GameCommentsLikeReq`（`src/server/req.py:721-727`）打的是：
  /// ```python
  /// class GameCommentsLikeReq(ServerReq):
  ///     def __init__(self, gameId):
  ///         url = config.Url + "comments/{}/like".format(gameId)
  ///         method = "POST"
  /// ```
  /// 注意桌面端这个形参叫 `gameId`，但传进去的其实是**评论 id**
  /// （`CommentWidget.reqLikeComment(widget.id)` 传的是被点赞评论的 id），
  /// 最终 URL 就是 `comments/{评论id}/like` ——
  /// 与普通漫画评论点赞（`CommentsLikeReq`）**完全同一个端点**。
  ///
  /// 结论：游戏评论爱心与漫画评论爱心走同一条后端路径。
  ///
  /// 返回服务端回传的**最新点赞状态**
  /// （桌面端 `CommentsLikeBack` 读 `data["data"]["action"] == "like"`）。
  Future<bool> likeComment(String commentId) async {
    final response = await _api.post('/comments/$commentId/like');
    final data = response.data;
    if (data is Map) {
      final inner = data['data'];
      if (inner is Map) {
        return inner['action'] == 'like';
      }
    }
    return false;
  }
}

final gameCommentsRepositoryProvider =
    Provider<GameCommentsRepository>((ref) => GameCommentsRepository());

/// 游戏评论 Provider —— 第六十六批由 `FutureProvider` 升级为
/// `AsyncNotifierProvider`，以支持**就地更新**（in-place optimistic update）。
///
/// 桌面端 `CommentsLikeBack`（`comment_widget.py:69-88`）只遍历列表找到
/// id 匹配的那一条，调用 `widget.SetLike(isLike)` 更新，
/// **不会**重新请求整页评论；
/// `SetLike`（`comment_item_widget.py:63-71`）翻转图标并把爱心数 ±1。
///
/// 移动端此前用 `ref.invalidate(gameCommentsProvider(gameId))` 整表重建：
/// 1. 点赞一次就多一次列表请求；
/// 2. 页面上已加载的评论会整体刷新、滚动位置跳回顶部；
/// 3. 最关键的是 —— **端点还是错的**，所以这次请求根本不会成功。
final gameCommentsProvider =
    AsyncNotifierProvider.family<GameCommentsNotifier, List<GameComment>, String>(
        GameCommentsNotifier.new);

/// 游戏评论控制器 —— 加载列表 + 就地更新爱心状态。
class GameCommentsNotifier extends FamilyAsyncNotifier<List<GameComment>, String> {
  @override
  Future<List<GameComment>> build(String gameId) async {
    final repo = ref.read(gameCommentsRepositoryProvider);
    return repo.getComments(gameId);
  }

  /// 点赞某条游戏评论 —— 对齐桌面端 `CommentsLikeBack` + `SetLike`。
  ///
  /// 返回**切换后**的评论对象，UI 用它显示切换后的真实状态与计数。
  /// 失败时回滚并把异常抛给调用方。
  Future<GameComment> toggleLike(String commentId) async {
    final cur = state.valueOrNull;
    if (cur == null) throw StateError('评论列表尚未加载完成');

    final target = cur.where((c) => c.id == commentId).firstOrNull;
    if (target == null) throw StateError('评论不存在: $commentId');

    final wasLiked = target.isLiked;
    final next = !wasLiked;
    // 桌面端 `SetLike`：爱心数随状态 ±1
    final nextCount = next ? target.likesCount + 1 : target.likesCount - 1;

    // 乐观更新：先翻转
    GameComment apply(GameComment c) {
      if (c.id != commentId) return c;
      return c.copyWith(isLiked: next, likesCount: nextCount);
    }

    state = AsyncData(cur.map(apply).toList());

    try {
      final repo = ref.read(gameCommentsRepositoryProvider);
      final serverLiked = await repo.likeComment(commentId);
      // 以服务端返回的 action 为准，修正本地乐观值。
      final serverCount = serverLiked == wasLiked
          ? target.likesCount
          : (serverLiked ? target.likesCount + 1 : target.likesCount - 1);
      GameComment applyServer(GameComment c) {
        if (c.id != commentId) return c;
        return c.copyWith(isLiked: serverLiked, likesCount: serverCount);
      }
      final now = state.valueOrNull ?? cur;
      state = AsyncData(now.map(applyServer).toList());
    } catch (e) {
      // 回滚，保持与服务端一致
      state = AsyncData(cur);
      rethrow;
    }

    final updated = state.valueOrNull ?? cur;
    return updated.where((c) => c.id == commentId).firstOrNull ?? target;
  }
}

/// 游戏评论模型
class GameComment {
  final String id;
  final String userId;
  final String userName;
  final String userAvatar;
  final String userLevel;
  final String content;
  final int likesCount;
  final bool isLiked;
  final DateTime? createdAt;
  final int replyCount;

  const GameComment({
    required this.id,
    required this.userId,
    required this.userName,
    required this.userAvatar,
    required this.userLevel,
    required this.content,
    required this.likesCount,
    required this.isLiked,
    this.createdAt,
    required this.replyCount,
  });

  factory GameComment.fromJson(Map<String, dynamic> json) {
    final user = json['_user'] is Map
        ? json['_user'] as Map<String, dynamic>
        : (json['user'] is Map
            ? json['user'] as Map<String, dynamic>
            : <String, dynamic>{});
    return GameComment(
      id: json['_id']?.toString() ?? json['id']?.toString() ?? '',
      userId: user['_id']?.toString() ?? user['id']?.toString() ?? '',
      userName: user['name']?.toString() ?? '',
      userAvatar: _avatarUrl(user),
      userLevel: user['level']?.toString() ?? '',
      content: json['content']?.toString() ?? '',
      // 第六十三批：桌面端 `user_list_widget.py:62` 读 `likesCount`；
      // `fried_view.py:97` 读 `totalLikes`（好友动态用）。
      // 两者都接受，`likesCount` 优先（与漫画评论一致）。
      likesCount: _asInt(json['likesCount']) ??
          _asInt(json['likeCount']) ??
          _asInt(json['totalLikes']) ??
          0,
      isLiked: json['isLiked'] == true || json['liked'] == true,
      createdAt: json['created_at'] is String
          ? DateTime.tryParse(json['created_at'] as String)
          : null,
      // 第六十三批：桌面端 `user_list_widget.py:59` 读 `commentsCount`。
      replyCount: _asInt(json['commentsCount']) ??
          _asInt(json['replyCount']) ??
          _asInt(json['totalComments']) ??
          0,
    );
  }

  static int? _asInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v);
    return null;
  }

  static String _avatarUrl(Map<String, dynamic> user) {
    final avatar = user['avatar'];
    if (avatar is String) return avatar;
    if (avatar is Map) {
      // 桌面端 `user_list_widget.py:116` 用 `ToolUtil.GetRealUrl(fileServer, path)`
      return mediaUrlFrom(avatar);
    }
    return '';
  }

  /// 第六十六批新增：就地更新爱心状态与计数所需的不可变拷贝。
  GameComment copyWith({
    String? id,
    String? userId,
    String? userName,
    String? userAvatar,
    String? userLevel,
    String? content,
    int? likesCount,
    bool? isLiked,
    DateTime? createdAt,
    int? replyCount,
  }) =>
      GameComment(
        id: id ?? this.id,
        userId: userId ?? this.userId,
        userName: userName ?? this.userName,
        userAvatar: userAvatar ?? this.userAvatar,
        userLevel: userLevel ?? this.userLevel,
        content: content ?? this.content,
        likesCount: likesCount ?? this.likesCount,
        isLiked: isLiked ?? this.isLiked,
        createdAt: createdAt ?? this.createdAt,
        replyCount: replyCount ?? this.replyCount,
      );
}

/// 游戏评论区 Widget
class GameCommentsSection extends ConsumerStatefulWidget {
  final String gameId;
  const GameCommentsSection({super.key, required this.gameId});

  @override
  ConsumerState<GameCommentsSection> createState() =>
      _GameCommentsSectionState();
}

class _GameCommentsSectionState extends ConsumerState<GameCommentsSection> {
  final _input = TextEditingController();
  bool _sending = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final content = _input.text.trim();
    if (content.isEmpty) return;
    setState(() => _sending = true);
    try {
      await ref.read(gameCommentsRepositoryProvider).sendComment(
            widget.gameId,
            content,
          );
      _input.clear();
      if (!mounted) return;
      ref.invalidate(gameCommentsProvider(widget.gameId));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('发送失败: $e')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(gameCommentsProvider(widget.gameId));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '评论',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        async.when(
          loading: () => const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (e, _) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text('评论加载失败: $e',
                style: const TextStyle(color: AppColors.secondaryText)),
          ),
          data: (list) {
            if (list.isEmpty) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  '还没有评论，来抢沙发吧',
                  style: TextStyle(color: AppColors.secondaryText),
                ),
              );
            }
            return Column(
              children: list
                  .map((c) => _CommentTile(
                        comment: c,
                        onLike: () async {
                          // 第六十六批：改用 notifier 的**就地更新**
                          // （对齐桌面端 `CommentsLikeBack` + `SetLike`），
                          // 不再 `ref.invalidate` 整表重建。
                          final messenger = ScaffoldMessenger.of(context);
                          try {
                            await ref
                                .read(gameCommentsProvider(widget.gameId).notifier)
                                .toggleLike(c.id);
                          } catch (e) {
                            messenger.showSnackBar(
                              SnackBar(content: Text('点赞失败: $e')),
                            );
                          }
                        },
                      ))
                  .toList(),
            );
          },
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _input,
                maxLines: 1,
                decoration: const InputDecoration(
                  hintText: '说点什么...',
                  isDense: true,
                  border: OutlineInputBorder(),
                  contentPadding: EdgeInsets.symmetric(
                      horizontal: 12, vertical: 10),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: _sending ? null : _send,
              child: _sending
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('发送'),
            ),
          ],
        ),
      ],
    );
  }
}

class _CommentTile extends StatelessWidget {
  final GameComment comment;
  final VoidCallback onLike;
  const _CommentTile({required this.comment, required this.onLike});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipOval(
            child: SizedBox(
              width: 36,
              height: 36,
              child: comment.userAvatar.isEmpty
                  ? Container(
                      color: AppColors.primary.withValues(alpha: 0.2),
                      child: const Icon(Icons.person, size: 20),
                    )
                  : CachedImage(
                      imageUrl: comment.userAvatar, fit: BoxFit.cover),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      comment.userName,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    if (comment.userLevel.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: Text(
                          'Lv.${comment.userLevel}',
                          style: const TextStyle(
                            fontSize: 10,
                            color: AppColors.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(comment.content,
                    style: const TextStyle(fontSize: 13, height: 1.4)),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Text(
                      _formatTime(comment.createdAt),
                      style: const TextStyle(
                          fontSize: 11, color: AppColors.secondaryText),
                    ),
                    const Spacer(),
                    InkWell(
                      onTap: onLike,
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              comment.isLiked
                                  ? Icons.favorite
                                  : Icons.favorite_border,
                              size: 14,
                              color: comment.isLiked
                                  ? Colors.red
                                  : AppColors.secondaryText,
                            ),
                            const SizedBox(width: 2),
                            Text(
                              comment.likesCount.toString(),
                              style: TextStyle(
                                fontSize: 11,
                                color: comment.isLiked
                                    ? Colors.red
                                    : AppColors.secondaryText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _formatTime(DateTime? t) {
    if (t == null) return '';
    final now = DateTime.now();
    final diff = now.difference(t);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inHours < 1) return '${diff.inMinutes}分钟前';
    if (diff.inDays < 1) return '${diff.inHours}小时前';
    if (diff.inDays < 30) return '${diff.inDays}天前';
    return '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
  }
}
