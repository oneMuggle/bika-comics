import 'package:flutter/foundation.dart';

import 'comic_model.dart';

/// 漫画列表响应信封解析工具。
///
/// 第六十七批：**漫画列表有「两种信封」，取决于端点。**
///
/// 桌面端同一个「漫画列表」概念，在不同端点下拿到的是**不同的 JSON 结构**：
///
/// **信封 A —— `data.comics` 是数组**
/// ```json
/// { "data": { "comics": [ { "_id": "...", "title": "..." } ] } }
/// ```
/// 桌面端证据：
///   - `src/view/index/index_view.py:75`   GET /comics/random
///     `for v in data.get("data").get('comics'):`
///   - `src/view/category/rank_view.py:65` GET /comics/leaderboard
///     `for v in data.get("data").get("comics"):`
///   - `src/view/search/search_view.py:215` GET /comics/{id}/recommendation
///     `for v in commentsData.get("data").get("comics"):`
///   - `src/view/index/index_view.py:60` GET /collections
///     `for v in categroys.get('comics'):`（collections[i].comics 是数组）
///
/// **信封 B —— `data.comics` 是带 `docs` 的分页对象**
/// ```json
/// { "data": { "comics": { "docs": [ ... ], "page": 1, "pages": 3,
///                            "limit": 20, "total": 52 } } }
/// ```
/// 桌面端证据：
///   - `src/view/search/search_view.py:283-290`
///     GET /comics?page=&c=&s=  与  POST /comics/advanced-search
///     ```python
///     info = data.get("data").get("comics")
///     page = int(info.get("page"))
///     pages = int(info.get("pages"))
///     for v in info.get("docs", []):
///     ```
///   - `src/view/user/favorite_view.py:190-199`  GET /users/favourite
///     ```python
///     info = data.get("data", {}).get("comics", {})
///     total = info["total"]; page = info["page"]; pages = info["pages"]
///     for bookInfo in info.get("docs", []):
///     ```
///
/// 这两种信封**必然共存** —— 桌面端是已发布的软件，它的回调不会抛异常：
///   * 若 `data.comics` 是对象，`for v in ...get("comics")` 会遍历到
///     **键名**（`'docs'` / `'page'` …），随后 `v.get("_id")` 对 str 抛
///     `AttributeError`；
///   * 若 `data.comics` 是数组，`info["total"]` 抛 `TypeError`，
///     `info.get("docs", [])` 抛 `AttributeError`。
///
/// 移动端此前对**所有**端点都用同一个 `(data['comics'] as List)` 解包，
/// 于是信封 B 的端点（漫画列表 / 分类 / 搜索 / 收藏）**恒为空列表**，
/// 或在 `as List` 处直接抛类型转换异常。
///
/// 本工具集中处理两种信封的判定，避免再次出现「一处改了一处没改」的分叉。
@immutable
class ComicListEnvelope {
  /// 当前页的漫画
  final List<Comic> comics;

  /// 总条数（信封 B 才有；信封 A 为 0）
  final int total;

  /// 总页数（信封 B 才有；信封 A 为 0）
  final int pages;

  /// 当前页号（信封 B 才有；信封 A 为 0）
  final int page;

  /// 每页条数（信封 B 才有；信封 A 为 0）
  final int limit;

  const ComicListEnvelope({
    required this.comics,
    this.total = 0,
    this.pages = 0,
    this.page = 0,
    this.limit = 0,
  });

  /// 从 `response.data`（HTTP 响应体顶层）解析。
  ///
  /// 同时兼容两种信封：
  ///   1. `data.comics` 是数组      -> 信封 A
  ///   2. `data.comics.docs` 是数组  -> 信封 B
  ///
  /// 判定依据是**运行时类型**而不是端点名，因此即使服务端在某个端点上
  /// 改变了信封，也能自适应，不会抛类型转换异常。
  factory ComicListEnvelope.fromResponse(Map<String, dynamic> response) {
    final data = response['data'];
    final map = data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};

    final comicsRaw = map['comics'];

    // 信封 B：comics 是带 docs 的分页对象
    if (comicsRaw is Map) {
      final comicsMap = Map<String, dynamic>.from(comicsRaw);
      final docs = comicsMap['docs'];
      return ComicListEnvelope(
        comics: _parse(docs),
        total: _asInt(comicsMap['total']) ?? 0,
        pages: _asInt(comicsMap['pages']) ?? 0,
        page: _asInt(comicsMap['page']) ?? 0,
        limit: _asInt(comicsMap['limit']) ?? 0,
      );
    }

    // 信封 A：comics 直接是数组
    if (comicsRaw is List) {
      return ComicListEnvelope(comics: _parse(comicsRaw));
    }

    // 兜底：某些部署可能把 docs 平铺在 data 下
    return ComicListEnvelope(
      comics: _parse(map['docs']),
      total: _asInt(map['total']) ?? 0,
      pages: _asInt(map['pages']) ?? 0,
      page: _asInt(map['page']) ?? 0,
      limit: _asInt(map['limit']) ?? 0,
    );
  }

  /// 从任意响应体（通常是 Dio 的 `response.data`）解析**信封本身**。
  ///
  /// 与 [fromResponse] 的区别：这里接受 `dynamic`，省去每个调用点
  /// 重复写 `response.data is Map ? Map<String, dynamic>.from(...) : {}`
  /// 这段防御性样板（该样板曾因漏写而直接导致 `undefined_identifier` 编译错误）。
  static ComicListEnvelope parse(dynamic responseData) {
    return ComicListEnvelope.fromResponse(
      responseData is Map
          ? Map<String, dynamic>.from(responseData)
          : <String, dynamic>{},
    );
  }

  /// 从任意响应体解析**漫画列表**（丢弃分页元信息）。
  ///
  /// 这是绝大多数调用点需要的形态。
  static List<Comic> parseComics(dynamic responseData) {
    return ComicListEnvelope.parse(responseData).comics;
  }

  /// 是否还有下一页（仅信封 B 有意义）。
  bool get hasMore => pages > 0 && page < pages;

  static List<Comic> _parse(dynamic raw) {
    if (raw is! List) return const [];
    final out = <Comic>[];
    for (final e in raw) {
      if (e is Map) {
        out.add(Comic.fromJson(Map<String, dynamic>.from(e)));
      }
    }
    return out;
  }

  static int? _asInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v);
    return null;
  }
}
