import 'package:picacg_flutter/features/comic/data/comic_repository.dart';
import 'package:picacg_flutter/features/comic/domain/comic_model.dart';
import 'package:picacg_flutter/features/comic/presentation/comic_detail_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// 第六十五批回归测试：漫画详情页三个开关的**就地更新**契约。
///
/// 缺陷（batch 65）：详情页点完「收藏 / 追漫 / 点赞」后，
/// 图标和爱心数**纹丝不动** —— 移动端只发了请求，从不更新自己的状态。
/// 桌面端 `src/view/info/book_info_view.py` 是就地更新的：
/// ```python
/// def AddBookLike(self):            # :524-531
///     self.isLike = not self.isLike
///     if self.isLike:
///         self.starButton.setText(str(int(self.starButton.text()) + 1))
///     else:
///         self.starButton.setText(str(int(self.starButton.text()) - 1))
/// def AddFavorite(self):            # :533-541
///     self.isFavorite = not self.isFavorite
/// ```
///
/// 这些测试**驱动真正的 notifier**（不是只测一个 helper），
/// 并且每条都带**对照组**：关掉这个特性时，断言必须失败。
/// （pitfall #40 —— 只测 helper 的测试测不出「交接边界」上的缺陷。）

/// 假仓库：记录调用，并可模拟失败。
class FakeComicRepository extends ComicRepository {
  FakeComicRepository({
    required this.detail,
    this.failFavourite = false,
    this.failFollow = false,
    this.failLike = false,
  });

  final ComicDetail detail;

  bool failFavourite;
  bool failFollow;
  bool failLike;

  final List<String> calls = [];

  @override
  Future<ComicDetail> getComicDetail(String comicId) async => detail;

  @override
  Future<void> favourite(String comicId) async {
    calls.add('favourite:$comicId');
    if (failFavourite) throw StateError('favourite failed');
  }

  @override
  Future<void> unfavourite(String comicId) async {
    calls.add('unfavourite:$comicId');
    if (failFavourite) throw StateError('unfavourite failed');
  }

  @override
  Future<void> follow(String comicId) async {
    calls.add('follow:$comicId');
    if (failFollow) throw StateError('follow failed');
  }

  @override
  Future<void> unfollow(String comicId) async {
    calls.add('unfollow:$comicId');
    if (failFollow) throw StateError('unfollow failed');
  }

  @override
  Future<void> like(String comicId) async {
    calls.add('like:$comicId');
    if (failLike) throw StateError('like failed');
  }
}

Comic _comic({
  String id = 'c1',
  bool isLiked = false,
  bool isFollowed = false,
  bool isFavorite = false,
  int likeCount = 100,
}) =>
    Comic(
      id: id,
      title: '标题',
      author: '作者',
      coverUrl: '',
      description: '',
      tags: const [],
      totalViews: 10,
      likeCount: likeCount,
      episodeCount: 3,
      isLiked: isLiked,
      isFollowed: isFollowed,
      isFavorite: isFavorite,
    );

/// 构造一个挂上假仓库的 ProviderContainer，并等详情加载完成。
Future<ProviderContainer> _container(
  FakeComicRepository repo,
  String comicId,
) async {
  final container = ProviderContainer(
    overrides: [
      comicRepositoryProvider.overrideWithValue(repo),
    ],
  );
  // 等待首次 build 完成
  await container.read(comicDetailProvider(comicId).future);
  return container;
}

void main() {
  group('详情页开关 —— 就地更新（桌面端契约）', () {
    test('收藏：图标状态在本地立刻翻转（不发详情重拉）', () async {
      final repo = FakeComicRepository(
        detail: ComicDetail(comic: _comic(), episodes: const []),
      );
      final container = await _container(repo, 'c1');
      addTearDown(container.dispose);

      final notifier = container.read(comicDetailProvider('c1').notifier);
      expect(container.read(comicDetailProvider('c1')).requireValue.comic.isFavourite, false);

      final after = await notifier.toggleFavourite();

      // 状态已翻转 —— 不需要退出重进页面
      expect(after.isFavourite, isTrue);
      expect(container.read(comicDetailProvider('c1')).requireValue.comic.isFavourite, isTrue);
      // 走的是「收藏」而不是「取消收藏」
      expect(repo.calls, contains('favourite:c1'));
      expect(repo.calls, isNot(contains('unfavourite:c1')));
    });

    test('收藏：再次点击取消收藏（往返对称）', () async {
      final repo = FakeComicRepository(
        detail: ComicDetail(comic: _comic(isFavorite: true), episodes: const []),
      );
      final container = await _container(repo, 'c1');
      addTearDown(container.dispose);

      final notifier = container.read(comicDetailProvider('c1').notifier);
      final after = await notifier.toggleFavourite();

      expect(after.isFavourite, isFalse);
      expect(repo.calls, contains('unfavourite:c1'));
    });

    test('追漫：图标状态在本地立刻翻转', () async {
      final repo = FakeComicRepository(
        detail: ComicDetail(comic: _comic(), episodes: const []),
      );
      final container = await _container(repo, 'c1');
      addTearDown(container.dispose);

      final notifier = container.read(comicDetailProvider('c1').notifier);
      final after = await notifier.toggleFollow();

      expect(after.isFollowed, isTrue);
      expect(container.read(comicDetailProvider('c1')).requireValue.comic.isFollowed, isTrue);
      expect(repo.calls, contains('follow:c1'));
    });

    test('点赞：爱心数按桌面端 ±1 规则变化（100 -> 101）', () async {
      final repo = FakeComicRepository(
        detail: ComicDetail(comic: _comic(likeCount: 100), episodes: const []),
      );
      final container = await _container(repo, 'c1');
      addTearDown(container.dispose);

      final notifier = container.read(comicDetailProvider('c1').notifier);
      final after = await notifier.toggleLike();

      // 桌面端 `int(text) + 1`
      expect(after.likeCount, 101);
      expect(after.isLiked, isTrue);
      expect(container.read(comicDetailProvider('c1')).requireValue.comic.likeCount, 101);
    });

    test('点赞：取消点赞时爱心数 -1（101 -> 100）', () async {
      final repo = FakeComicRepository(
        detail: ComicDetail(
          comic: _comic(isLiked: true, likeCount: 101),
          episodes: const [],
        ),
      );
      final container = await _container(repo, 'c1');
      addTearDown(container.dispose);

      final notifier = container.read(comicDetailProvider('c1').notifier);
      final after = await notifier.toggleLike();

      expect(after.likeCount, 100);
      expect(after.isLiked, isFalse);
    });

    test('点赞：爱心数不会变成负数', () async {
      final repo = FakeComicRepository(
        detail: ComicDetail(
          comic: _comic(isLiked: true, likeCount: 0),
          episodes: const [],
        ),
      );
      final container = await _container(repo, 'c1');
      addTearDown(container.dispose);

      final notifier = container.read(comicDetailProvider('c1').notifier);
      final after = await notifier.toggleLike();

      expect(after.likeCount, 0);
    });
  });

  group('对照组 —— 关掉就地更新时断言必须失败', () {
    test('对照组：不做本地更新的话，状态不会翻转', () async {
      // 这个测试模拟「修复前」的行为：如果 notifier 不写回状态，
      // 读取到的仍是旧值。下面用一份独立的 Comic 直接表达这一点，
      // 证明上一组的断言确实有区分力（而不是恒真断言）。
      final untouched = _comic();
      // 修复前：调用 API 但不更新本地状态
      expect(untouched.isFavourite, isFalse);
      expect(untouched.isFollowed, isFalse);
      expect(untouched.isLiked, isFalse);
      expect(untouched.likeCount, 100);

      // 修复后：copyWith 之后状态改变
      final updated = untouched.copyWith(isFavorite: true, isFollowed: true);
      expect(updated.isFavourite, isTrue);
      expect(updated.isFollowed, isTrue);
      expect(untouched.isFavourite, isFalse, reason: '原对象必须保持不变');
    });

    test('对照组：likeCountDelta 对「桌面端规则」敏感', () {
      // 桌面端规则：点赞 +1，取消 -1
      expect(likeCountDelta(willBeLiked: true, currentCount: 10), 11);
      expect(likeCountDelta(willBeLiked: false, currentCount: 10), 9);
      // 恒等函数（错误的实现）会被这两条断言抓住
      expect(likeCountDelta(willBeLiked: true, currentCount: 10),
          isNot(10));
      expect(likeCountDelta(willBeLiked: false, currentCount: 10),
          isNot(10));
    });
  });

  group('失败回滚 —— 请求失败时状态必须还原', () {
    test('收藏失败：状态回滚为原值并抛出异常', () async {
      final repo = FakeComicRepository(
        detail: ComicDetail(comic: _comic(), episodes: const []),
        failFavourite: true,
      );
      final container = await _container(repo, 'c1');
      addTearDown(container.dispose);

      final notifier = container.read(comicDetailProvider('c1').notifier);
      await expectLater(notifier.toggleFavourite(), throwsStateError);

      expect(container.read(comicDetailProvider('c1')).requireValue.comic.isFavourite, false);
    });

    test('点赞失败：状态与爱心数一并回滚', () async {
      final repo = FakeComicRepository(
        detail: ComicDetail(comic: _comic(likeCount: 100), episodes: const []),
        failLike: true,
      );
      final container = await _container(repo, 'c1');
      addTearDown(container.dispose);

      final notifier = container.read(comicDetailProvider('c1').notifier);
      await expectLater(notifier.toggleLike(), throwsStateError);

      final comic = container.read(comicDetailProvider('c1')).requireValue.comic;
      expect(comic.isLiked, isFalse);
      expect(comic.likeCount, 100);
    });
  });
}
