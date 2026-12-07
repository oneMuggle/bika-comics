// 第六十七批回归测试：漫画列表的**两种信封**必须共存且都能正确解析。
//
// 缺陷（4 个真实断点）：
//
//  A. 漫画列表 / 分类 / 搜索 恒为空
//     移动端对**所有**端点都用同一个 `(data['comics'] as List)` 解包。
//     但真实 API 的「漫画列表」有两种信封：
//       信封 A —— `data.comics` 是数组
//       信封 B —— `data.comics` 是带 `docs` 的分页对象
//     信封 B 的端点（/comics?page=、/users/favourite、/comics/advanced-search）
//     在旧写法下抛 `TypeError: type 'Map<String, dynamic>' is not a subtype
//     of type 'List'`，于是列表恒为空 / 直接抛异常。
//
// 桌面端证据（两种信封**必然共存**）：
//   信封 A —— src/view/index/index_view.py:75
//              `for v in data.get("data").get('comics'):`
//           src/view/category/rank_view.py:65
//              `for v in data.get("data").get("comics"):`
//           src/view/search/search_view.py:215
//              `for v in commentsData.get("data").get("comics"):`
//   信封 B —— src/view/search/search_view.py:283-290
//              `info = data.get("data").get("comics")`
//              `page = int(info.get("page"))`
//              `for v in info.get("docs", []):`
//           src/view/user/favorite_view.py:190-199
//              `info = data.get("data", {}).get("comics", {})`
//              `total = info["total"]`
//              `for bookInfo in info.get("docs", []):`
//
// 桌面端是**已发布的软件**，它的回调不会抛异常：
//   * 若 `data.comics` 是对象，`for v in ...get("comics")` 会遍历到**键名**
//     （'docs' / 'page' …），随后 `v.get("_id")` 对 str 抛 AttributeError；
//   * 若 `data.comics` 是数组，`info["total"]` 抛 TypeError。
// ⇒ 两种信封一定同时存在，单一解包不可能同时正确。
//
// 本测试启动一个真实的本地 HTTP 服务器，把应用的 API base URL 指向它，
// 然后用**应用真正使用的仓库代码**发真实请求（pitfall #40）。
//
// 关键：每条断言都配「对照组」—— 旧写法下测试必须失败，
// 否则无法区分「测试通过」与「特性被忽略」。

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:picacg_flutter/core/storage/secure_storage.dart';
import 'package:picacg_flutter/core/storage/settings_storage.dart';
import 'package:picacg_flutter/features/comic/data/comic_repository.dart';
import 'package:picacg_flutter/features/comic/domain/comic_list_envelope.dart';

void main() {
  setUpAll(() {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    SecureStorageHolder.instance = SecureStorage(const FlutterSecureStorage());
  });

  group('第六十七批：漫画列表信封 A / B 共存', () {
    late HttpServer server;
    late List<String> requestedPaths;
    late String baseUrl;

    const perPage = 20;
    const totalComics = 45; // 3 页

    /// 一条漫画 doc —— 只保留 `Comic.fromJson` 真正读取的字段。
    Map<String, dynamic> comicDoc(int i) {
      return {
        '_id': 'comic-$i',
        'title': '漫画 $i',
        'author': '作者 $i',
      };
    }

    /// **信封 A** —— `data.comics` 是数组。
    /// 桌面端：`for v in data.get("data").get('comics'):`
    Map<String, dynamic> envelopeA(int count) {
      return {
        'error': {'code': 0},
        'data': {
          'comics': List.generate(count, comicDoc),
        },
      };
    }

    /// **信封 B** —— `data.comics` 是带 `docs` 的分页对象。
    /// 桌面端：`info = data.get("data").get("comics")` +
    ///          `page = int(info.get("page"))` +
    ///          `for v in info.get("docs", []):`
    Map<String, dynamic> envelopeB({
      required int page,
      required List<Map<String, dynamic>> docs,
      int pages = 3,
      int total = totalComics,
    }) {
      return {
        'error': {'code': 0},
        'data': {
          'comics': {
            'docs': docs,
            'page': page,
            'pages': pages,
            'limit': perPage,
            'total': total,
          },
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

        if (path.endsWith('/users/favourite')) {
          // 信封 B：收藏列表。桌面端 favorite_view.py:190-199
          final start = (page - 1) * perPage;
          final count = (totalComics - start).clamp(0, perPage);
          final docs = List.generate(count, (i) => comicDoc(start + i));
          body = envelopeB(page: page, docs: docs);
        } else if (path.endsWith('/my/follows')) {
          // 追漫列表 —— **移动端独有**端点，桌面端无参考实现。
          // 这里按信封 B 服务（与收藏列表一致），
          // 另一种信封由上面那条「两种信封都正确」的测试单独覆盖。
          final docs = List.generate(perPage, comicDoc);
          body = envelopeB(page: page, docs: docs);
        } else if (path.endsWith('/comics/advanced-search')) {
          // 信封 B：高级搜索。桌面端 search_view.py:283-290
          final docs = List.generate(perPage, comicDoc);
          body = envelopeB(page: page, docs: docs);
        } else if (path.contains('/comics/') && path.endsWith('/recommendation')) {
          // 信封 A：相关推荐。桌面端 search_view.py:215
          body = envelopeA(5);
        } else if (path.contains('/comics/leaderboard')) {
          // 信封 A：排行榜。桌面端 rank_view.py:65
          body = envelopeA(5);
        } else if (path.contains('/comics/random')) {
          // 信封 A：首页随机。桌面端 index_view.py:75
          body = envelopeA(7);
        } else if (path.endsWith('/comics/search')) {
          // 信封 B：基础搜索。与桌面端 `comics?page=&c=&s=` 同一解包。
          final docs = List.generate(perPage, comicDoc);
          body = envelopeB(page: page, docs: docs);
        } else if (path.contains('/comics')) {
          // 信封 B：漫画列表 / 分类。桌面端 search_view.py:283-290
          final start = (page - 1) * perPage;
          final count = (totalComics - start).clamp(0, perPage);
          final docs = List.generate(count, (i) => comicDoc(start + i));
          body = envelopeB(page: page, docs: docs);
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
    // 缺陷 A：信封 B 的端点（列表 / 分类 / 搜索 / 收藏）恒为空
    // ---------------------------------------------------------------
    test('A. getMyFavourites 解析信封 B，拿到收藏列表', () async {
      useLocalServer();
      final repo = ComicRepository();

      final comics = await repo.getMyFavourites();

      expect(comics, isNotEmpty,
          reason: '信封 B 的 docs 必须被解析出来（旧写法恒为空）');
      expect(comics.length, perPage);
      expect(comics.first.title, '漫画 0');
    });

    test('A. getMyFollows 解析信封 B，拿到追漫列表', () async {
      useLocalServer();
      final repo = ComicRepository();

      final comics = await repo.getMyFollows();

      expect(comics, isNotEmpty, reason: '追漫列表走同一个信封解析器');
      expect(comics.length, perPage);
    });

    test('A. getMyFollows 对**两种信封**都正确（端点无桌面端参考）', () async {
      // `/my/follows` 是**移动端独有**的端点 —— 桌面端 `src/` 里没有任何
      // 追漫列表功能（桌面端只有收藏夹 `users/favourite`）。
      // 因此它的信封形状**没有参考实现可对照**，属于 UNVERIFIED。
      // 正确做法不是赌一种形状，而是让解析器对两种都成立。
      //
      // 这里分别用信封 A 和信封 B 起服务，两次都必须解析出漫画。
      for (final shape in ['A', 'B']) {
        final local = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => local.close(force: true));
        local.listen((HttpRequest request) async {
          final body = shape == 'A'
              ? envelopeA(6)
              : envelopeB(page: 1, docs: List.generate(6, comicDoc));
          request.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(body));
          await request.response.close();
        });

        SettingsStorageHolder.instance =
            SettingsStorage(const FlutterSecureStorage());
        SettingsStorage.populateCache(
            {'api_base_url': 'http://127.0.0.1:${local.port}/'});

        final repo = ComicRepository();
        final comics = await repo.getMyFollows();
        expect(comics.length, 6,
            reason: '信封 $shape 下都应解析出 6 条（该端点无参考实现，'
                '解析器必须对两种信封都成立）');
      }
    });

    test('A. advancedSearch 解析信封 B，拿到搜索结果', () async {
      useLocalServer();
      final repo = ComicRepository();

      final comics = await repo.advancedSearch(keyword: 'test');

      expect(comics, isNotEmpty, reason: '高级搜索是信封 B 端点');
      expect(comics.length, perPage);
    });

    test('A. search 解析信封 B，拿到搜索结果', () async {
      useLocalServer();
      final repo = ComicRepository();

      final comics = await repo.search(q: 'test');

      expect(comics, isNotEmpty, reason: '基础搜索是信封 B 端点');
      expect(comics.length, perPage);
    });

    // ---------------------------------------------------------------
    // 对照组：旧写法在信封 B 下必然失败（证明修复是真的，不是测试空转）
    // ---------------------------------------------------------------
    test('A-对照. 旧写法 `(data["comics"] as List)` 在信封 B 下抛异常',
        () async {
      useLocalServer();

      final dio = Dio();
      dio.options.baseUrl = baseUrl;
      final resp = await dio.get('/users/favourite?s=dd&page=1');
      final data = resp.data['data'] as Map<String, dynamic>;

      // 对照组 1：旧写法抛类型转换异常
      expect(() => (data['comics'] as List), throwsA(isA<TypeError>()),
          reason: '对照组：旧写法在信封 B 下必须失败，否则说明信封形状搞错了');

      // 对照组 2：新写法必须与旧写法**不同**（否则测试是空转）
      expect((data['comics'] as Map)['docs'], isA<List>(),
          reason: '对照组必须与新行为不同');
    });

    // ---------------------------------------------------------------
    // 缺陷 B：信封 A 的端点（随机 / 排行榜 / 推荐）不能被改坏
    // ---------------------------------------------------------------
    test('B. getComicRecommendation 解析信封 A，拿到推荐列表', () async {
      useLocalServer();
      final repo = ComicRepository();

      final comics = await repo.getComicRecommendation('comic-1');

      expect(comics, isNotEmpty, reason: '相关推荐是信封 A 端点');
      expect(comics.length, 5);
    });

    test('B-对照. 信封 A 的 `data["comics"]` 确实是数组', () async {
      useLocalServer();

      final dio = Dio();
      dio.options.baseUrl = baseUrl;
      final resp = await dio.get('/comics/comic-1/recommendation');
      final data = resp.data['data'] as Map<String, dynamic>;

      expect(data['comics'], isA<List>(),
          reason: '对照组：信封 A 的 comics 必须是数组');
      expect((data['comics'] as List).length, 5);
    });

    // ---------------------------------------------------------------
    // 缺陷 C：信封解析器本身必须同时吃两种信封（单元级）
    // ---------------------------------------------------------------
    test('C. ComicListEnvelope 同时解析信封 A 与信封 B', () {
      final a = ComicListEnvelope.parse({
        'data': {
          'comics': [comicDoc(0), comicDoc(1)]
        }
      });
      expect(a.comics.length, 2);
      expect(a.total, 0, reason: '信封 A 没有分页元信息');

      final b = ComicListEnvelope.parse({
        'data': {
          'comics': {
            'docs': [comicDoc(0)],
            'page': 1,
            'pages': 3,
            'limit': perPage,
            'total': totalComics,
          }
        }
      });
      expect(b.comics.length, 1);
      expect(b.total, totalComics);
      expect(b.pages, 3);
      expect(b.page, 1);
      expect(b.limit, perPage);
      expect(b.hasMore, isTrue);
    });

    test('C. 空响应 / 畸形响应不抛异常', () {
      expect(ComicListEnvelope.parse(null).comics, isEmpty);
      expect(ComicListEnvelope.parse(<String, dynamic>{}).comics, isEmpty);
      expect(
          ComicListEnvelope.parse({'data': 'not-a-map'}).comics, isEmpty);
      expect(
          ComicListEnvelope.parse({
            'data': {'comics': <String, dynamic>{}}
          }).comics,
          isEmpty);
    });

    test('C. 信封 A 与信封 B 不能互相误判', () {
      // 信封 B 的 docs 不能被当成信封 A 的数组元素
      final b = ComicListEnvelope.parse({
        'data': {
          'comics': {
            'docs': [comicDoc(0)],
            'page': 1,
          }
        }
      });
      expect(b.comics.length, 1);
      expect(b.comics.first.id, 'comic-0');
    });
  });
}
