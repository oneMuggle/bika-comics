import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/constants/app_colors.dart';
import '../data/comic_repository.dart';
import '../domain/comment_model.dart';

/// 评论 Provider
///
/// 第六十三批：改为持有**完整分页状态**（当前页 / 总页数 / 置顶评论），
/// 以支持「加载下一页」与置顶评论展示。
/// 桌面端 `comment_widget.py:150-153`（`LoadNextPage`）、
/// `:164-172`（读 `page/pages/limit/total`）、`:175-178`（`topComments`）。
final commentsProvider = StateNotifierProvider.autoDispose
    .family<CommentsNotifier, CommentsState, String>((ref, comicId) {
  return CommentsNotifier(ref, comicId: comicId);
});

/// 评论列表状态
class CommentsState {
  /// 已加载的评论（按页拼接）
  final List<Comment> comments;

  /// 置顶评论
  final List<Comment> topComments;

  /// 当前已加载到第几页
  final int page;

  /// 总页数
  final int pages;

  /// 总评论数
  final int total;

  /// 是否正在加载
  final bool loading;

  /// 是否正在加载下一页
  final bool loadingMore;

  /// 错误信息
  final String? error;

  const CommentsState({
    this.comments = const [],
    this.topComments = const [],
    this.page = 1,
    this.pages = 1,
    this.total = 0,
    this.loading = true,
    this.loadingMore = false,
    this.error,
  });

  /// 是否还有下一页可加载
  bool get hasMore => page < pages;

  CommentsState copyWith({
    List<Comment>? comments,
    List<Comment>? topComments,
    int? page,
    int? pages,
    int? total,
    bool? loading,
    bool? loadingMore,
    String? error,
    bool clearError = false,
  }) {
    return CommentsState(
      comments: comments ?? this.comments,
      topComments: topComments ?? this.topComments,
      page: page ?? this.page,
      pages: pages ?? this.pages,
      total: total ?? this.total,
      loading: loading ?? this.loading,
      loadingMore: loadingMore ?? this.loadingMore,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// 评论列表 Notifier
///
/// 第六十三批新增：分页加载。
/// 桌面端每次滚动到底部触发 `LoadNextPage`（`comment_widget.py:150`），
/// 请求 `page + 1`；移动端此前固定只取第 1 页 —— 评论数超过一页时
/// 后面的评论**完全看不到**。
class CommentsNotifier extends StateNotifier<CommentsState> {
  final Ref _ref;
  final String comicId;

  CommentsNotifier(this._ref, {this.comicId = ''})
      : super(const CommentsState()) {
    if (comicId.isNotEmpty) {
      loadFirstPage();
    }
  }

  /// 加载第 1 页（重新加载）
  Future<void> loadFirstPage() async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      final repo = _ref.read(comicRepositoryProvider);
      final env = await repo.getCommentsEnvelope(comicId, page: 1);
      state = CommentsState(
        comments: env.comments,
        topComments: env.topComments,
        page: env.page,
        pages: env.pages,
        total: env.total,
        loading: false,
      );
    } catch (e) {
      state = state.copyWith(loading: false, error: '$e');
    }
  }

  /// 加载下一页
  Future<void> loadMore() async {
    if (state.loadingMore || !state.hasMore) return;
    state = state.copyWith(loadingMore: true, clearError: true);
    try {
      final repo = _ref.read(comicRepositoryProvider);
      final next = state.page + 1;
      final env = await repo.getCommentsEnvelope(comicId, page: next);
      state = state.copyWith(
        comments: [...state.comments, ...env.comments],
        page: env.page,
        pages: env.pages,
        total: env.total,
        loadingMore: false,
      );
    } catch (e) {
      state = state.copyWith(loadingMore: false, error: '$e');
    }
  }

  /// 点赞某条评论 —— **就地更新**，不重新拉列表。
  ///
  /// 桌面端 `CommentsLikeBack`（`comment_widget.py:79-88`）遍历列表，
  /// 找到 id 匹配的那一条，只调用 `widget.SetLike(isLike)` 更新，
  /// **不会**重新请求整页评论。
  ///
  /// 移动端此前用 `ref.invalidate(commentsProvider(...))` 整表重建：
  /// 1. 会把已经加载的第 2/3 页全部丢掉（用户滚动位置跳回顶部）；
  /// 2. 每次点赞都多一次列表请求。
  Future<void> toggleLike(String commentId) async {
    try {
      final repo = _ref.read(comicRepositoryProvider);
      final nowLiked = await repo.likeComment(commentId);

      Comment apply(Comment c) {
        if (c.id != commentId) return c;
        return Comment(
          id: c.id,
          userId: c.userId,
          userName: c.userName,
          userAvatar: c.userAvatar,
          content: c.content,
          // 点赞数随状态 ±1（服务端返回的是最新 liked 状态）
          likeCount: nowLiked ? c.likeCount + 1 : c.likeCount - 1,
          isLiked: nowLiked,
          createdAt: c.createdAt,
          parentId: c.parentId,
          replyCount: c.replyCount,
          isPinned: c.isPinned,
        );
      }

      state = state.copyWith(
        comments: state.comments.map(apply).toList(),
        topComments: state.topComments.map(apply).toList(),
      );
    } catch (e) {
      state = state.copyWith(error: '$e');
    }
  }
}

/// 第十五批：子评论 Provider
final commentChildrenProvider =
    FutureProvider.family<List<Comment>, String>((ref, commentId) async {
  final repo = ref.read(comicRepositoryProvider);
  return repo.getCommentChildren(commentId);
});

/// 评论页
class CommentsScreen extends ConsumerStatefulWidget {
  final String comicId;

  const CommentsScreen({super.key, required this.comicId});

  @override
  ConsumerState<CommentsScreen> createState() => _CommentsScreenState();
}

class _CommentsScreenState extends ConsumerState<CommentsScreen> {
  final _textController = TextEditingController();
  final _focusNode = FocusNode();
  final _scrollController = ScrollController();
  bool _isSending = false;
  String? _replyToId;
  String? _replyToName;

  /// 第十五批：当前展开子评论的父评论 ID（null = 未展开）
  String? _expandedCommentId;

  @override
  void initState() {
    super.initState();
    _textController.addListener(() {
      setState(() {});
    });
  }

  @override
  void dispose() {
    _textController.dispose();
    _focusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _sendComment() async {
    final content = _textController.text.trim();
    if (content.isEmpty) return;

    setState(() => _isSending = true);
    try {
      final repo = ref.read(comicRepositoryProvider);
      // 第十五批：根据是否选中父评论决定走哪个 API
      if (_replyToId != null && _expandedCommentId == _replyToId) {
        // 二级回复（针对子评论链）
        await repo.sendCommentChild(_replyToId!, content);
      } else {
        // 一级回复（针对漫画 / 针对父评论）
        await repo.sendComment(widget.comicId, content, parentId: _replyToId);
      }
      _textController.clear();
      final expandedId = _expandedCommentId;
      setState(() {
        _replyToId = null;
        _replyToName = null;
      });
      // 第六十三批：改用 notifier 重新加载第 1 页，而不是 `ref.invalidate`。
      // `commentsProvider` 是 `autoDispose` 的 StateNotifierProvider，
      // `invalidate` 会销毁并重建 notifier —— 已经加载的第 2/3 页会被丢弃，
      // 用户滚动位置也会跳回顶部。桌面端 `SendCommentBack`
      // (`comment_widget.py:203`) 的做法是**重新请求第 1 页**。
      ref.read(commentsProvider(widget.comicId).notifier).loadFirstPage();
      // 第十五批：刷新子评论列表
      if (expandedId != null) {
        ref.invalidate(commentChildrenProvider(expandedId));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('发送失败: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  Future<void> _likeComment(String commentId) async {
    // 第六十三批：改为**就地更新**（桌面端 `CommentsLikeBack`），
    // 不再 `ref.invalidate` 整表重建 —— 否则已加载的第 2/3 页会丢失。
    await ref.read(commentsProvider(widget.comicId).notifier).toggleLike(commentId);
  }

  Future<void> _reportComment(String commentId) async {
    try {
      final repo = ref.read(comicRepositoryProvider);
      await repo.reportComment(commentId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('举报成功')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('举报失败: $e')),
        );
      }
    }
  }

  void _setReplyTo(String id, String name) {
    setState(() {
      _replyToId = id;
      _replyToName = name;
    });
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    // 第六十三批：`commentsProvider` 从 `FutureProvider` 改为
    // `StateNotifierProvider`，返回的是 `CommentsState`（含分页/置顶信息），
    // 不再是 `AsyncValue` —— 因此不能再用 `.when(...)`。
    final state = ref.watch(commentsProvider(widget.comicId));
    final notifier = ref.read(commentsProvider(widget.comicId).notifier);

    // 桌面端 `comment_widget.py:174` 的 `floor` 计算需要知道
    // 「当前页之前的评论总数」，用于显示楼层号。
    final commentsBeforeCurrentPage =
        state.total > 0 ? (state.page - 1) * _pageLimit(state) : 0;

    return Scaffold(
      appBar: AppBar(
        title: const Text('评论'),
        bottom: state.pages > 1
            ? PreferredSize(
                preferredSize: const Size.fromHeight(22),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    '分页：${state.page}/${state.pages}  共 ${state.total} 条',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurface.withAlpha(150),
                    ),
                  ),
                ),
              )
            : null,
      ),
      body: Column(
        children: [
          Expanded(
            child: _buildBody(state, notifier, commentsBeforeCurrentPage),
          ),
          _buildInputBar(),
        ],
      ),
    );
  }

  /// 每页条数（用于楼层号计算）。
  ///
  /// 桌面端 `comment_widget.py:168` `limit = int(comments.get("limit", 1))`。
  /// 移动端的 [CommentsState] 未保留 `limit` 字段（只保留了 page/pages/total），
  /// 因此这里用「总数 / 页数」推算，取不到时退回 20（pica 服务端默认每页 20 条）。
  int _pageLimit(CommentsState state) {
    if (state.pages > 0 && state.total > 0) {
      final per = state.total ~/ state.pages;
      if (per > 0) return per;
    }
    return 20;
  }

  Widget _buildBody(
    CommentsState state,
    CommentsNotifier notifier,
    int commentsBeforeCurrentPage,
  ) {
    if (state.loading && state.comments.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (state.error != null && state.comments.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, size: 48, color: AppColors.error),
            const SizedBox(height: 16),
            Text('加载失败: ${state.error}'),
            FilledButton(
              onPressed: () => notifier.loadFirstPage(),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }

    // 置顶评论（桌面端 `topComments`，仅第 1 页加载）
    final pinned = state.topComments;

    if (state.comments.isEmpty && pinned.isEmpty) {
      return const Center(child: Text('暂无评论，快来抢沙发~'));
    }

    final itemCount = pinned.length + state.comments.length;

    return RefreshIndicator(
      onRefresh: () => notifier.loadFirstPage(),
      child: ListView.builder(
        controller: _scrollController,
        padding: const EdgeInsets.all(12),
        itemCount: itemCount + (state.hasMore ? 1 : 0),
        itemBuilder: (context, index) {
          // 尾部「加载更多」触发器
          if (index >= itemCount) {
            return _buildLoadMoreTrigger(state, notifier);
          }

          // 置顶评论区
          if (index < pinned.length) {
            final c = pinned[index];
            return _CommentTile(
              comment: c,
              floorLabel: '置顶',
              onLike: () => _likeComment(c.id),
              onReply: (name) => _setReplyTo(c.id, name),
              onReport: () => _reportComment(c.id),
              isExpanded: _expandedCommentId == c.id,
              onToggleExpanded: () => _toggleExpanded(c.id),
            );
          }

          final c = state.comments[index - pinned.length];
          // 楼层号：桌面端 `comment_widget.py:180`
          //   `floor = total - ((page - 1) * limit + index)`
          final floor = state.total -
              (commentsBeforeCurrentPage + (index - pinned.length));

          return _CommentTile(
            comment: c,
            floorLabel: floor > 0 ? '$floor楼' : null,
            onLike: () => _likeComment(c.id),
            onReply: (name) => _setReplyTo(c.id, name),
            onReport: () => _reportComment(c.id),
            isExpanded: _expandedCommentId == c.id,
            onToggleExpanded: () => _toggleExpanded(c.id),
          );
        },
      ),
    );
  }

  /// 展开/收起子评论
  void _toggleExpanded(String commentId) {
    setState(() {
      _expandedCommentId =
          _expandedCommentId == commentId ? null : commentId;
      // 进入子评论模式后清空旧的 reply 上下文
      if (_expandedCommentId != null) {
        _replyToId = null;
        _replyToName = null;
      }
    });
  }

  /// 列表尾部「加载更多」触发器
  ///
  /// 桌面端 `comment_widget.py:150` `LoadNextPage` 请求 `page + 1`。
  Widget _buildLoadMoreTrigger(CommentsState state, CommentsNotifier notifier) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Center(
        child: state.loadingMore
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : TextButton(
                onPressed: () => notifier.loadMore(),
                child: Text('加载更多（第 ${state.page + 1}/${state.pages} 页）'),
              ),
      ),
    );
  }

  Widget _buildInputBar() {
    return Container(
      padding: EdgeInsets.only(
        left: 12,
        right: 12,
        top: 8,
        bottom: MediaQuery.of(context).padding.bottom + 8,
      ),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(25),
            blurRadius: 4,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_replyToName != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Text(
                    '回复 @$_replyToName',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.primary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: () {
                      setState(() {
                        _replyToId = null;
                        _replyToName = null;
                      });
                    },
                    child: const Icon(Icons.close, size: 16),
                  ),
                ],
              ),
            ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _textController,
                  decoration: InputDecoration(
                    hintText:
                        _replyToName == null ? '说点什么...' : '回复 @$_replyToName',
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                  ),
                  maxLines: 3,
                  minLines: 1,
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                onPressed: _isSending ? null : _sendComment,
                icon: _isSending
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 单条评论 — 第十五批改造为 ConsumerWidget 以支持子评论展开
class _CommentTile extends ConsumerWidget {
  final Comment comment;
  final VoidCallback onLike;
  final void Function(String name) onReply;
  final VoidCallback onReport;
  final bool isExpanded;
  final VoidCallback onToggleExpanded;

  /// 楼层号标签（桌面端 `comment_widget.py:181` `floor`）
  /// 置顶评论传 `'置顶'`（桌面端 `Str.GetStr(Str.Top)`）。
  final String? floorLabel;

  const _CommentTile({
    required this.comment,
    required this.onLike,
    required this.onReply,
    required this.onReport,
    required this.isExpanded,
    required this.onToggleExpanded,
    this.floorLabel,
  });

  void _showMoreMenu(BuildContext context) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.flag),
              title: const Text('举报'),
              onTap: () {
                Navigator.pop(ctx);
                onReport();
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildMainRow(context),
          // 第十五批：子评论展开区
          if (isExpanded) _buildExpandedSection(context, ref),
        ],
      ),
    );
  }

  Widget _buildMainRow(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 头像
        ClipOval(
          child: comment.userAvatar.isNotEmpty
              ? CachedNetworkImage(
                  imageUrl: comment.userAvatar,
                  width: 40,
                  height: 40,
                  fit: BoxFit.cover,
                  placeholder: (_, __) => Container(
                    width: 40,
                    height: 40,
                    color: AppColors.darkCard,
                    child: const Icon(Icons.person, size: 24),
                  ),
                  errorWidget: (_, __, ___) => Container(
                    width: 40,
                    height: 40,
                    color: AppColors.darkCard,
                    child: const Icon(Icons.person, size: 24),
                  ),
                )
              : Container(
                  width: 40,
                  height: 40,
                  color: AppColors.darkCard,
                  child: const Icon(Icons.person, size: 24),
                ),
        ),
        const SizedBox(width: 12),
        // 内容
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    comment.userName,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  // 第六十三批：楼层号（桌面端 `user_list_widget.py:121`
                  // `indexLabel.setText("{}".format(str(floor)) + Str.GetStr(Str.Floor))`）
                  if (floorLabel != null) ...[
                    const SizedBox(width: 6),
                    Text(
                      floorLabel!,
                      style: TextStyle(
                        fontSize: 11,
                        color: comment.isPinned
                            ? AppColors.primary
                            : Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withAlpha(120),
                      ),
                    ),
                  ],
                  const Spacer(),
                  Text(
                    _formatTime(comment.createdAt),
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context)
                          .colorScheme
                          .onSurface
                          .withAlpha(150),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(comment.content),
              const SizedBox(height: 8),
              Row(
                children: [
                  GestureDetector(
                    onTap: onLike,
                    child: Row(
                      children: [
                        Icon(
                          comment.isLiked
                              ? Icons.favorite
                              : Icons.favorite_border,
                          size: 18,
                          color: comment.isLiked
                              ? AppColors.error
                              : Theme.of(context)
                                  .colorScheme
                                  .onSurface
                                  .withAlpha(150),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${comment.likeCount}',
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withAlpha(150),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  GestureDetector(
                    onTap: () => onReply(comment.userName),
                    child: Row(
                      children: [
                        Icon(
                          Icons.reply,
                          size: 18,
                          color: Theme.of(context)
                              .colorScheme
                              .onSurface
                              .withAlpha(150),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '回复',
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withAlpha(150),
                          ),
                        ),
                      ],
                    ),
                  ),
                  // 第十五批：展开 / 收起子评论按钮（仅有回复时显示）
                  if (comment.replyCount > 0) ...[
                    const SizedBox(width: 16),
                    GestureDetector(
                      onTap: onToggleExpanded,
                      child: Row(
                        children: [
                          Icon(
                            isExpanded
                                ? Icons.expand_less
                                : Icons.expand_more,
                            size: 18,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 2),
                          Text(
                            isExpanded ? '收起' : '${comment.replyCount} 条回复',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const Spacer(),
                  GestureDetector(
                    onTap: () => _showMoreMenu(context),
                    child: Icon(
                      Icons.more_vert,
                      size: 18,
                      color: Theme.of(context)
                          .colorScheme
                          .onSurface
                          .withAlpha(150),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 第十五批：展开子评论列表
  Widget _buildExpandedSection(BuildContext context, WidgetRef ref) {
    final asyncChildren = ref.watch(commentChildrenProvider(comment.id));
    return Padding(
      padding: const EdgeInsets.fromLTRB(52, 8, 0, 0),
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest
              .withAlpha(80),
          borderRadius: BorderRadius.circular(8),
        ),
        child: asyncChildren.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(8),
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          ),
          error: (e, _) => Padding(
            padding: const EdgeInsets.all(8),
            child: Text('加载失败: $e',
                style: const TextStyle(fontSize: 12, color: AppColors.error)),
          ),
          data: (children) {
            if (children.isEmpty) {
              return const Padding(
                padding: EdgeInsets.all(8),
                child: Text('暂无回复',
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: children.map((c) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            c.userName,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _formatTime(c.createdAt),
                            style: TextStyle(
                              fontSize: 10,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurface
                                  .withAlpha(150),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(c.content, style: const TextStyle(fontSize: 13)),
                    ],
                  ),
                );
              }).toList(),
            );
          },
        ),
      ),
    );
  }

  String _formatTime(String timeStr) {
    try {
      final dt = DateTime.parse(timeStr);
      final now = DateTime.now();
      final diff = now.difference(dt);
      if (diff.inDays > 0) return '${diff.inDays}天前';
      if (diff.inHours > 0) return '${diff.inHours}小时前';
      if (diff.inMinutes > 0) return '${diff.inMinutes}分钟前';
      return '刚刚';
    } catch (_) {
      return timeStr;
    }
  }
}
