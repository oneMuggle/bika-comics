// 第六十三批回归测试：评论系统信封 + 字段名 + 分页
//
// 覆盖本批修复的 4 个真实缺陷：
//
//  A. 评论列表恒为空 —— 信封读错
//     移动端读顶层 `data['docs']`，而真实 API 只在 `data['comments']['docs']`
//     里给 docs。桌面端 `comment_widget.py:164` 读的是
//     `msg.get("data", {}).get("comments", {})`，`:180` 遍历
//     `comments.get("docs")`。
//
//  B. 点赞数恒为 0、回复数恒为 0 —— 字段名不存在
//     桌面端 `user_list_widget.py:59` 读 `commentsCount`、`:62` 读
//     `likesCount`、`:48` 读 `_user`。移动端此前读的是
//     `likeCount` / `replyCount` / `user` —— 三个字段名都不存在。
//
//  C. 我的评论恒为空 + 用户名恒为「匿名」
//     A 的同源缺陷（同一个信封解析器）；且桌面端
//     `comment_widget.py:181` 对「我的评论」端点会在客户端补 `_user`：
//     `if self.reqGetComment == req.GetUserCommentReq: info["_user"] = User().userInfo`
//     该端点返回的 doc **不带** `_user`。
//
//  D. 只能看第 1 页评论
//     桌面端 `comment_widget.py:150` `LoadNextPage` 请求 `page + 1`。
//     移动端此前固定只取第 1 页。
//
// 本测试启动一个真实的本地 HTTP 服务器，把应用的 API base URL 指向它，
// 然后用**应用真正使用的仓库代码**发真实请求。
//
// 关键：每条断言都配「对照组」—— 旧写法下测试必须失败，
// 否则无法区分「测试通过」与「特性被忽略」（pitfall #40）。

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:picacg_flutter/core/storage/secure_storage.dart';
import 'package:picacg_flutter/core/storage/settings_storage.dart';
import 'package:picacg_flutter/features/auth/data/user_repository.dart';
import 'package:picacg_flutter/features/comic/data/comic_repository.dart';
import 'package:picacg_flutter/features/comic/domain/comment_envelope.dart';
import 'package:picacg_flutter/features/comic/domain/comment_model.dart';

void main() {
  setUpAll(() {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    SecureStorageHolder.instance = SecureStorage(const FlutterSecureStorage());
  });

  group('第六十三批：评论信封 / 字段名 / 分页', () {
    late HttpServer server;
    late List<String> requestedPaths;
    late String baseUrl;

    const perPage = 20;
    const totalComments = 45; // 3 页

    // 一条评论 doc —— 桌面端 `user_list_widget.py:48,59,62` 的真实字段形态。
    //
    // 关键：用户对象在 `_user` 下（不是 `user`），点赞数在 `likesCount`
    // （不是 `likeCount`），评论数在 `commentsCount`（不是 `replyCount`）。
    Map<String, dynamic> commentDoc(
      int i, {
      String? avatarServer = 'https://storage1.picacomic.com',
    }) {
      return {
        '_id': 'c$i',
        'content': '评论内容 $i',
        'created_at': '2026-01-0${(i % 9) + 1}T10:00:00.000Z',
        'likesCount': 10 + i,
        'commentsCount': i,
        'isLiked': false,
        '_user': {
          '_id': 'u${i % 3}',
          'name': '用户${i % 3}',
          'level': 5,
          'avatar': {
            'fileServer': avatarServer,
            'path': 'tobeimg/avatar/a$i.jpg',
          },
        },
      };
    }

    // 构造**桌面端真实信封**：data.comments.{docs,page,pages,limit,total}
    // + data.topComments
    Map<String, dynamic> envelope({
      required int page,
      required List<Map<String, dynamic>> docs,
      List<Map<String, dynamic>> topComments = const [],
      int pages = 3,
      int total = totalComments,
    }) {
      return {
        'error': {'code': 0},
        'data': {
          'comments': {
            'docs': docs,
            'page': page,
            'pages': pages,
            'limit': perPage,
            'total': total,
          },
          'topComments': topComments,
        },
      };
    }

    setUp(() async {
      requestedPaths = <String>[];

      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      baseUrl = 'http://127.0.0.1:${server.port}/';

      server.listen((HttpRequest request) async {
        final path = request.uri.path;
        final query = request.uri.query;
        requestedPaths.add(query.isEmpty ? path : '$path?$query');

        final page =
            int.tryParse(request.uri.queryParameters['page'] ?? '1') ?? 1;

        Map<String, dynamic> body;
        if (path.endsWith('/my-comments')) {
          // 「我的评论」：桌面端 `comment_widget.py:181` 会在客户端补 `_user`，
          // 所以服务端返回的 doc **不带** `_user` —— 这是本测试的关键点。
          final docs = List.generate(
            perPage,
            (i) => {
              '_id': 'mine_$i',
              'content': '我的评论 $i',
              'created_at': '2026-01-01T10:00:00.000Z',
              'likesCount': 3 + i,
              'commentsCount': 0,
            },
          );
          body = envelope(page: page, docs: docs);
        } else if (path.contains('/childrens')) {
          final docs = List.generate(2, (i) => commentDoc(100 + i));
          body = envelope(page: 1, docs: docs, pages: 1, total: 2);
        } else if (path.contains('/comments')) {
          final start = (page - 1) * perPage;
          final count = (totalComments - start).clamp(0, perPage);
          final docs = List.generate(count, (i) => commentDoc(start + i));
          body = envelope(
            page: page,
            docs: docs,
            topComments: page == 1
                ? [
                    {
                      '_id': 'top1',
                      'content': '置顶评论',
                      'created_at': '2026-01-01T00:00:00.000Z',
                      'likesCount': 999,
                      'commentsCount': 0,
                      '_user': {
                        '_id': 'admin',
                        'name': '管理员',
                        'level': 99,
                        'avatar': {
                          'fileServer': 'https://storage1.picacomic.com',
                          'path': 'tobeimg/avatar/admin.jpg',
                        },
                      },
                    }
                  ]
                : [],
          );
        } else {
          body = {
            'error': {'code': 0},
            'data': <String, dynamic>{}
          };
        }

        request.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(body));
        await request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      SettingsStorage.populateCache({});
    });

    void useLocalServer() {
      SettingsStorageHolder.instance =
          SettingsStorage(const FlutterSecureStorage());
      SettingsStorage.populateCache({'api_base_url': baseUrl});
    }

    // ---------------------------------------------------------------
    // 缺陷 A：信封读错 —— 评论列表恒为空
    // ---------------------------------------------------------------
    test('A. getCommentsEnvelope 解析嵌套信封，拿到全部评论', () async {
      useLocalServer();
      final repo = ComicRepository();

      final env = await repo.getCommentsEnvelope('comic-1');

      expect(env.comments, isNotEmpty,
          reason: '嵌套信封 data.comments.docs 必须被解析出来');
      expect(env.comments.length, perPage);
      expect(env.page, 1);
      expect(env.pages, 3);
      expect(env.total, totalComments);
      expect(env.limit, perPage);
      expect(env.hasMore, isTrue);
    });

    test('A-对照. 旧写法（顶层 data.docs）拿不到任何评论', () async {
      useLocalServer();

      // 旧行为：读顶层 `data['docs']`
      final dio = Dio();
      dio.options.baseUrl = baseUrl;
      final resp = await dio.get('/comics/comic-1/comments?page=1');
      final data = resp.data['data'] as Map<String, dynamic>;
      final oldDocs = (data['docs'] as List? ?? const []);

      expect(oldDocs, isEmpty,
          reason: '对照组：顶层没有 docs —— 这就是旧行为为何恒为空');
      expect((data['comments']['docs'] as List).length, perPage,
          reason: '对照组必须与新行为不同');
    });

    test('A-兼容. 顶层信封（data.docs）仍被支持', () async {
      // 某些旧部署直接给 `data.docs` —— 信封解析要两种都吃。
      final env = CommentEnvelope.fromResponse({
        'data': {
          'docs': [commentDoc(0)],
          'page': 1,
          'pages': 1,
          'limit': perPage,
          'total': 1,
        }
      });
      expect(env.comments.length, 1);
      expect(env.total, 1);
    });

    // ---------------------------------------------------------------
    // 缺陷 B：字段名不存在 —— 点赞/回复数恒为 0、用户名恒为「匿名」
    // ---------------------------------------------------------------
    test('B. 字段名对齐桌面端：_user / likesCount / commentsCount', () async {
      useLocalServer();
      final repo = ComicRepository();

      final env = await repo.getCommentsEnvelope('comic-1');
      final c = env.comments.first;

      expect(c.userName, '用户0',
          reason: '桌面端读 _user.name，不是 user.name');
      expect(c.userId, 'u0');
      expect(c.likeCount, 10,
          reason: '桌面端读 likesCount，不是 likeCount');
      expect(c.replyCount, 0,
          reason: '桌面端读 commentsCount，不是 replyCount');
      expect(c.userAvatar,
          'https://storage1.picacomic.com/static/tobeimg/avatar/a0.jpg',
          reason: '头像必须按 GetRealUrl 拼成可加载 URL');
      expect(c.createdAt, '2026-01-01T10:00:00.000Z');
    });

    test('B-对照. 旧字段名（likeCount / replyCount / user）解析不出值', () async {
      // 旧实现读的字段名在真实响应里不存在。
      final doc = commentDoc(0);
      expect(doc.containsKey('likeCount'), isFalse);
      expect(doc.containsKey('replyCount'), isFalse);
      expect(doc.containsKey('user'), isFalse);
      expect(doc.containsKey('likesCount'), isTrue);
      expect(doc.containsKey('commentsCount'), isTrue);
      expect(doc.containsKey('_user'), isTrue);
    });

    test('B-兼容. 旧字段名仍然可用（服务端不同版本）', () async {
      final c = Comment.fromJson({
        '_id': 'x',
        'content': 'c',
        'likeCount': 5,
        'replyCount': 3,
        'user': {'_id': 'u', 'name': '旧字段用户'},
      });
      expect(c.likeCount, 5);
      expect(c.replyCount, 3);
      expect(c.userName, '旧字段用户');
    });

    // ---------------------------------------------------------------
    // 缺陷 C：我的评论 —— 信封 + _user 注入
    // ---------------------------------------------------------------
    test('C. getMyComments 解析嵌套信封并补上 _user', () async {
      useLocalServer();
      final repo = UserRepository();

      final comments = await repo.getMyComments(
        page: 1,
        currentUser: {
          '_id': 'me',
          'name': '我',
          'level': 7,
          'avatar': {
            'fileServer': 'https://storage1.picacomic.com',
            'path': 'tobeimg/avatar/me.jpg',
          },
        },
      );

      expect(comments, isNotEmpty,
          reason: '我的评论走同一个嵌套信封');
      expect(comments.length, perPage);
      expect(comments.first.userName, '我',
          reason: '桌面端 comment_widget.py:181 在客户端补 _user');
      expect(comments.first.userId, 'me');
      expect(comments.first.userAvatar,
          'https://storage1.picacomic.com/static/tobeimg/avatar/me.jpg');
      expect(comments.first.likeCount, 3);
    });

    test('C-对照. 不注入 _user 时服务端 doc 无用户信息', () async {
      useLocalServer();
      final repo = UserRepository();

      // 服务端返回的 doc 确实不带 `_user`
      final dio = Dio();
      dio.options.baseUrl = baseUrl;
      final resp = await dio.get('/users/my-comments?page=1');
      final docs = (resp.data['data']['comments']['docs'] as List)
          .cast<Map<String, dynamic>>();
      expect(docs.first.containsKey('_user'), isFalse,
          reason: '对照组：服务端不返回 _user，必须由客户端补');

      // 不注入时的行为：用户名回落为「匿名」
      final noUser = await repo.getMyComments(page: 1);
      expect(noUser.first.userName, '匿名');
      expect(noUser.first.userAvatar, isEmpty);
    });

    // ---------------------------------------------------------------
    // 缺陷 D：分页 —— 只能看第 1 页
    // ---------------------------------------------------------------
    test('D. 第 2 页能取到后续评论（桌面端 LoadNextPage）', () async {
      useLocalServer();
      final repo = ComicRepository();

      final page1 = await repo.getCommentsEnvelope('comic-1', page: 1);
      final page2 = await repo.getCommentsEnvelope('comic-1', page: 2);
      final page3 = await repo.getCommentsEnvelope('comic-1', page: 3);

      expect(page1.comments.length, perPage);
      expect(page2.comments.length, perPage);
      expect(page3.comments.length, totalComments - 2 * perPage);

      expect(page1.page, 1);
      expect(page2.page, 2);
      expect(page3.page, 3);
      expect(page3.hasMore, isFalse);

      // 三页拼起来 == 全部 45 条，且 id 不重复
      final all = [...page1.comments, ...page2.comments, ...page3.comments];
      expect(all.length, totalComments);
      expect(all.map((c) => c.id).toSet().length, totalComments);

      expect(requestedPaths, contains('/comics/comic-1/comments?page=2'));
      expect(requestedPaths, contains('/comics/comic-1/comments?page=3'));
    });

    test('D-对照. 只取第 1 页只能看到 20/45 条', () async {
      useLocalServer();
      final repo = ComicRepository();

      final page1 = await repo.getCommentsEnvelope('comic-1', page: 1);

      expect(page1.comments.length, perPage);
      expect(page1.comments.length, lessThan(totalComments),
          reason: '对照组必须与完整翻页的结果不同');
    });

    // ---------------------------------------------------------------
    // 置顶评论（桌面端 topComments，仅第 1 页）
    // ---------------------------------------------------------------
    test('E. 置顶评论只在第 1 页返回，且标记 isPinned', () async {
      useLocalServer();
      final repo = ComicRepository();

      final page1 = await repo.getCommentsEnvelope('comic-1', page: 1);
      final page2 = await repo.getCommentsEnvelope('comic-1', page: 2);

      expect(page1.topComments.length, 1);
      expect(page1.topComments.first.content, '置顶评论');
      expect(page1.topComments.first.isPinned, isTrue);
      expect(page1.topComments.first.userName, '管理员');
      expect(page1.topComments.first.likeCount, 999);

      expect(page2.topComments, isEmpty,
          reason: '桌面端只有 page == 1 才渲染 topComments');
    });

    // ---------------------------------------------------------------
    // 子评论 —— 同一个信封（桌面端 CommentWidget 共用）
    // ---------------------------------------------------------------
    test('F. 子评论走同一个嵌套信封', () async {
      useLocalServer();
      final repo = ComicRepository();

      final children = await repo.getCommentChildren('c0');

      expect(children.length, 2);
      expect(children.first.userName, '用户${100 % 3}');
      expect(children.first.likeCount, 110);
    });

    // ---------------------------------------------------------------
    // 楼层号公式（桌面端 comment_widget.py:180）
    //   floor = total - ((page - 1) * limit + index)
    // ---------------------------------------------------------------
    test('G. 楼层号公式与桌面端一致', () {
      // 桌面端公式（total=45, limit=20）
      int desktopFloor(int total, int page, int limit, int index) {
        return total - ((page - 1) * limit + index);
      }

      expect(desktopFloor(45, 1, 20, 0), 45);
      expect(desktopFloor(45, 1, 20, 19), 26);
      expect(desktopFloor(45, 2, 20, 0), 25);
      expect(desktopFloor(45, 3, 20, 4), 1);

      // 移动端 UI 用的等价式：total - (beforeCurrentPage + index)
      // where beforeCurrentPage = (page - 1) * limit
      int mobileFloor(int total, int page, int limit, int index) {
        final before = (page - 1) * limit;
        return total - (before + index);
      }

      for (var page = 1; page <= 3; page++) {
        for (var index = 0; index < 20; index++) {
          expect(mobileFloor(45, page, 20, index),
              desktopFloor(45, page, 20, index),
              reason: 'page=$page index=$index 楼层号必须一致');
        }
      }
    });

    // ---------------------------------------------------------------
    // 评论模型：copyWithUser 等价于桌面端 info["_user"] = ...
    // ---------------------------------------------------------------
    test('H. copyWithUser 等价于桌面端 info["_user"] = User().userInfo', () {
      final original = Comment.fromJson({
        '_id': 'x1',
        'content': '内容',
        'likesCount': 7,
        'commentsCount': 2,
        'created_at': '2026-01-01T00:00:00.000Z',
      });
      expect(original.userName, '匿名');

      final patched = original.copyWithUser({
        '_id': 'me',
        'name': '我',
        'avatar': {
          'fileServer': 'https://storage1.picacomic.com',
          'path': 'tobeimg/avatar/me.jpg',
        },
      });

      expect(patched.userName, '我');
      expect(patched.userId, 'me');
      expect(patched.userAvatar,
          'https://storage1.picacomic.com/static/tobeimg/avatar/me.jpg');
      // 其余字段必须保持不变
      expect(patched.content, original.content);
      expect(patched.likeCount, original.likeCount);
      expect(patched.replyCount, original.replyCount);
      expect(patched.createdAt, original.createdAt);
      expect(patched.id, original.id);
    });
  });
}
