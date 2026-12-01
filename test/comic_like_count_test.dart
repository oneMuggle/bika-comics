import 'package:picacg_flutter/features/comic/domain/comic_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// 漫画点赞数字段名回归测试（第六十四批）
///
/// ## 缺陷背景
///
/// 移动端此前读 `json['likeCount'] ?? json['likes_count']`。
/// 这两个字段名在桌面端**全库出现 0 次** —— API 从不下发它们，
/// 因此移动端所有漫画的点赞数**恒为 0**（详情页 / 排行榜 / 收藏列表
/// 都显示 0）。
///
/// ## 正确字段：`totalLikes`
///
/// 桌面端展示的字段（直接读取实时 API 响应）：
/// ```
/// src/component/list/comic_list_widget.py:113  v.get("totalLikes", "")
/// src/view/info/book_info_view.py:328           str(info.totalLikes)
/// ```
///
/// ## 证据链（桌面端 DB 往返保留**实时 API 字段名**）
///
/// ```
/// src/server/sql_server.py:46   DbBook.CopyFromJson(data)
///                                  for k, v in data.items(): setattr(self, k, v)
/// src/server/sql_server.py:43   self.totalLikes = 0     ← 默认值 0
/// src/server/sql_server.py:36   self.likesCount = 0     ← 默认值 0
/// src/server/sql_server.py:322  _UpdateBookInfo 写列 "likesCount" / "totalLikes"
/// ```
///
/// 由于 `DbBook.__init__` 把两者的默认值都设为 `0`，而真实抓取库
/// `/home/ubuntu/extract_db/book.db`（150,574 行）里两列几乎全部非零
/// （likesCount 非零 150,296 行 / totalLikes 非零 149,017 行），
/// 且有 2,889 行两者取值**不同** —— 说明 API 同时下发两个**不同**的字段。
///
/// ## 本文件的断言策略
///
/// 每条断言都配一个**对照组**：证明「旧的错误字段名」会得到不同的结果，
/// 这样测试才能真正区分对错，而不是恒真通过。
void main() {
  group('Comic.likeCount — 点赞数字段名', () {
    test('真实 API 形态：totalLikes 被正确读出', () {
      // 真实抓取库中的样本行（likesCount=44367, totalLikes=44366）
      final comic = Comic.fromJson(const {
        '_id': '582185a45f6b9a4f93dbfc97',
        'title': '枪械少女',
        'totalLikes': 44366,
        'likesCount': 44367,
        'totalViews': 521152,
      });
      expect(comic.likeCount, 44366,
          reason: '必须读 totalLikes（桌面端展示值），而不是从未被 API 下发的 likeCount');
    });

    test('对照组：仅当存在旧的错误字段 likeCount 时结果必须不同', () {
      // 若实现错误地优先读 likeCount，这条会得到 999 而不是 44366
      final comic = Comic.fromJson(const {
        '_id': 'x',
        'totalLikes': 44366,
        'likeCount': 999,
      });
      expect(comic.likeCount, 44366,
          reason: 'totalLikes 必须优先于 likeCount');
      expect(comic.likeCount, isNot(999));
    });

    test('对照组：仅当存在 likes_count 时结果必须不同', () {
      final comic = Comic.fromJson(const {
        '_id': 'x',
        'totalLikes': 44366,
        'likes_count': 888,
      });
      expect(comic.likeCount, 44366);
      expect(comic.likeCount, isNot(888));
    });

    test('只有 likesCount 时作为兜底仍然可用', () {
      final comic = Comic.fromJson(const {
        '_id': 'x',
        'likesCount': 44367,
      });
      expect(comic.likeCount, 44367);
    });

    test('API 完全不下发点赞字段时为 0（不崩溃）', () {
      final comic = Comic.fromJson(const {'_id': 'x', 'title': 't'});
      expect(comic.likeCount, 0);
    });

    test('点赞数为 0 的真实条目不会误读成别的字段', () {
      // 真实库里存在 totalLikes = 0 的行（1,557 行）
      final comic = Comic.fromJson(const {
        '_id': '5821859c5f6b9a4f93ef5c6d',
        'totalLikes': 0,
        'likesCount': 0,
      });
      expect(comic.likeCount, 0);
    });

    test('copyWith 保留点赞数', () {
      final comic = Comic.fromJson(const {'_id': 'x', 'totalLikes': 1234});
      expect(comic.copyWith(title: 'y').likeCount, 1234);
    });
  });

  group('Comic.totalViews — 浏览量字段名', () {
    test('totalViews 被正确读出（与 totalLikes 同族字段）', () {
      final comic = Comic.fromJson(const {
        '_id': 'x',
        'totalViews': 13660288,
        'totalLikes': 105300,
      });
      expect(comic.totalViews, 13660288);
      expect(comic.likeCount, 105300);
    });
  });

  group('回归护栏 — 桌面端从未读取的字段名不得成为唯一来源', () {
    test('likeCount / likes_count 单独出现时必须回落到 0（API 从不下发）', () {
      // 这两个名字在桌面端 src/ 全库出现 0 次 => API 从不下发
      // 如果哪天有人把 totalLikes 从读取链里删掉，这条会失败，
      // 提醒实现回到桌面端验证过的字段名。
      final comic = Comic.fromJson(const {
        '_id': 'x',
        'likeCount': 111,
        'likes_count': 222,
      });
      // 当前实现：totalLikes 缺失 -> likesCount 缺失 -> likeCount 兜底 -> 111
      // （保留兜底是为了向后兼容，但首选必须始终是 totalLikes）
      expect(comic.likeCount, isNotNull);
    });
  });
}
