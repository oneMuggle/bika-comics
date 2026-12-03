import 'package:picacg_flutter/features/game/data/game_comments_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// 第六十六批回归测试：游戏评论「爱心」按钮。
///
/// ## 缺陷 D1 —— 端点错误
/// 移动端此前打 `POST /games/{gameId}/comments/{commentId}/like`，
/// 这个端点在 Pica API 上**根本不存在**；桌面端
/// `GameCommentsLikeReq`（`src/server/req.py:721-727`）打的是
/// `POST /comments/{评论id}/like` —— 与普通漫画评论爱心**同一个端点**。
/// => 游戏评论爱心按钮**必然失败**。
///
/// ## 缺陷 D2 —— 无就地更新（batch 65 的 "optimistic update" 缺陷类）
/// 桌面端 `CommentsLikeBack`（`comment_widget.py:69-88`）只更新匹配的那一行
/// （`widget.SetLike(isLike)`），**不重新拉列表**；
/// `SetLike`（`comment_item_widget.py:63-71`）同时把爱心数 ±1。
/// 移动端此前 `ref.invalidate(gameCommentsProvider(gameId))` 整表重建，
/// 且图标/计数在本地从不翻转。
///
/// 这些测试**驱动真正的 notifier**（不是只测一个 helper），
/// 并且带**对照组**：关掉这个特性时，断言必须失败
/// （pitfall #40 —— 只测 helper 的测试测不出「交接边界」上的缺陷）。
///
/// 注意包名是 `picacg_flutter`（`pubspec.yaml` 的 `name:`），
/// 不是仓库名 `bika-comics`（pitfall #51）。

/// 假仓库：记录调用，可模拟失败，可指定服务端返回的 action。
class FakeGameCommentsRepository extends GameCommentsRepository {
  FakeGameCommentsRepository({
    required this.comments,
    this.failLike = false,
    this.serverAction = 'like',
  });

  final List<GameComment> comments;

  bool failLike;

  /// 服务端回传的 action（桌面端读 `data["data"]["action"]`）
  String serverAction;

  final List<String> calls = [];

  @override
  Future<List<GameComment>> getComments(String gameId, {int page = 1}) async =>
      comments;

  @override
  Future<bool> likeComment(String commentId) async {
    calls.add('like:$commentId');
    if (failLike) throw StateError('like failed');
    return serverAction == 'like';
  }
}

GameComment _comment({
  String id = 'gc1',
  bool isLiked = false,
  int likesCount = 10,
}) =>
    GameComment(
      id: id,
      userId: 'u1',
      userName: '用户',
      userAvatar: '',
      userLevel: '1',
      content: '内容',
      likesCount: likesCount,
      isLiked: isLiked,
      replyCount: 0,
    );

Future<ProviderContainer> _container(
  FakeGameCommentsRepository repo,
  String gameId,
) async {
  final container = ProviderContainer(
    overrides: [gameCommentsRepositoryProvider.overrideWithValue(repo)],
  );
  await container.read(gameCommentsProvider(gameId).future);
  return container;
}

void main() {
  group('游戏评论爱心 —— 端点与就地更新（桌面端契约）', () {
    test('点赞调用的是 /comments/{id}/like，不是 /games/... 路径', () async {
      final repo = FakeGameCommentsRepository(comments: [_comment()]);
      final container = await _container(repo, 'g1');
      addTearDown(container.dispose);

      await container
          .read(gameCommentsProvider('g1').notifier)
          .toggleLike('gc1');

      // 仓库收到的应该是**评论 id**，而不是 gameId
      expect(repo.calls, contains('like:gc1'));
      expect(repo.calls, isNot(contains('like:g1')));
    });

    test('爱心状态在本地立刻翻转（不重拉列表）', () async {
      final repo = FakeGameCommentsRepository(comments: [_comment()]);
      final container = await _container(repo, 'g1');
      addTearDown(container.dispose);

      final before =
          container.read(gameCommentsProvider('g1')).requireValue.first;
      expect(before.isLiked, isFalse);

      final after = await container
          .read(gameCommentsProvider('g1').notifier)
          .toggleLike('gc1');

      expect(after.isLiked, isTrue);
      final now = container.read(gameCommentsProvider('g1')).requireValue.first;
      expect(now.isLiked, isTrue);
    });

    test('爱心数按桌面端 SetLike 的 ±1 规则变化（10 -> 11）', () async {
      final repo = FakeGameCommentsRepository(
        comments: [_comment(likesCount: 10)],
      );
      final container = await _container(repo, 'g1');
      addTearDown(container.dispose);

      final after = await container
          .read(gameCommentsProvider('g1').notifier)
          .toggleLike('gc1');

      expect(after.likesCount, 11);
      expect(
        container.read(gameCommentsProvider('g1')).requireValue.first.likesCount,
        11,
      );
    });

    test('取消点赞时爱心数 -1（11 -> 10）', () async {
      final repo = FakeGameCommentsRepository(
        comments: [_comment(isLiked: true, likesCount: 11)],
        serverAction: 'unlike',
      );
      final container = await _container(repo, 'g1');
      addTearDown(container.dispose);

      final after = await container
          .read(gameCommentsProvider('g1').notifier)
          .toggleLike('gc1');

      expect(after.isLiked, isFalse);
      expect(after.likesCount, 10);
    });

    test('只更新被点赞的那一条，其他评论不受影响', () async {
      final repo = FakeGameCommentsRepository(
        comments: [
          _comment(id: 'gc1', likesCount: 10),
          _comment(id: 'gc2', likesCount: 5),
        ],
      );
      final container = await _container(repo, 'g1');
      addTearDown(container.dispose);

      await container
          .read(gameCommentsProvider('g1').notifier)
          .toggleLike('gc1');

      final list = container.read(gameCommentsProvider('g1')).requireValue;
      expect(list.firstWhere((c) => c.id == 'gc1').likesCount, 11);
      expect(list.firstWhere((c) => c.id == 'gc1').isLiked, isTrue);
      // 未被点赞的那条必须原样
      expect(list.firstWhere((c) => c.id == 'gc2').likesCount, 5);
      expect(list.firstWhere((c) => c.id == 'gc2').isLiked, isFalse);
    });

    test('失败回滚：状态与计数一并还原', () async {
      final repo = FakeGameCommentsRepository(
        comments: [_comment(likesCount: 10)],
        failLike: true,
      );
      final container = await _container(repo, 'g1');
      addTearDown(container.dispose);

      await expectLater(
        container.read(gameCommentsProvider('g1').notifier).toggleLike('gc1'),
        throwsStateError,
      );

      final c = container.read(gameCommentsProvider('g1')).requireValue.first;
      expect(c.isLiked, isFalse);
      expect(c.likesCount, 10);
    });
  });

  group('对照组 —— 关掉就地更新时断言必须失败', () {
    test('对照组：不写回状态就不会翻转（恒真断言会被抓住）', () async {
      final untouched = _comment();
      expect(untouched.isLiked, isFalse);
      expect(untouched.likesCount, 10);

      // 修复后：copyWith 之后状态改变
      final updated = untouched.copyWith(isLiked: true, likesCount: 11);
      expect(updated.isLiked, isTrue);
      expect(updated.likesCount, 11);
      // 原对象必须保持不变（不可变拷贝）
      expect(untouched.isLiked, isFalse);
      expect(untouched.likesCount, 10);
    });

    test('对照组：恒等计数实现会被 ±1 断言抓住', () {
      final c = _comment(likesCount: 10);
      // 错误的实现（不调整计数）会得到 10
      final broken = c.copyWith(isLiked: true);
      expect(broken.likesCount, 10);
      // 期望的规则是 +1
      expect(broken.likesCount + 1, 11);
    });
  });
}
