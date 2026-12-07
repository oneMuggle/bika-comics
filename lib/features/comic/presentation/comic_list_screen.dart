import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../shared/constants/api_constants.dart';
import '../../../shared/widgets/comic_card.dart';
import '../data/forbid_words_filter_helper.dart';
import '../domain/comic_list_envelope.dart';
import '../domain/comic_model.dart';
import 'comic_detail_screen.dart';
import '../../history/presentation/history_screen.dart';

/// 漫画列表 Provider
///
/// 第六十七批：`GET /comics?page=` 返回的是**信封 B**
/// （`data.comics` 是带 `docs` 的分页对象）。
/// 桌面端 `src/view/search/search_view.py:283-290`：
/// ```python
/// info = data.get("data").get("comics")
/// page = int(info.get("page")); pages = int(info.get("pages"))
/// for v in info.get("docs", []):
/// ```
/// 此前移动端用 `(data['comics'] as List)` 解包 —— 对信封 B 会抛类型转换异常。
final comicListProvider =
    FutureProvider.family<List<Comic>, int>((ref, page) async {
  final api = ApiClient.instance;
  final response = await api.get(ApiEndpoints.comicsList(page: page));
  return ComicListEnvelope.parseComics(response.data);
});

/// 漫画列表页
class ComicListScreen extends ConsumerStatefulWidget {
  final VoidCallback? onOpenDrawer;

  const ComicListScreen({super.key, this.onOpenDrawer});

  @override
  ConsumerState<ComicListScreen> createState() => _ComicListScreenState();
}

class _ComicListScreenState extends ConsumerState<ComicListScreen> {
  final ScrollController _scrollController = ScrollController();
  int _currentPage = 1;
  List<Comic> _comics = [];
  bool _isLoading = false;
  bool _hasMore = true;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _loadMore();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200) {
      _loadMore();
    }
  }

  Future<void> _loadMore() async {
    if (_isLoading || !_hasMore) return;
    setState(() => _isLoading = true);
    try {
      final api = ApiClient.instance;
      final response =
          await api.get(ApiEndpoints.comicsList(page: _currentPage));
      // 第六十七批：与 [comicListProvider] 同一个**信封 B**（分页对象）。
      // 此前这里用 `(data['comics'] as List)` —— 对信封 B 会抛类型转换异常，
      // 被 `catch (_) { _hasMore = false; }` 吞掉，表现为「列表永远空白」。
      final envelope = ComicListEnvelope.parse(response.data);
      final comics = envelope.comics;
      if (comics.isEmpty) {
        _hasMore = false;
      } else {
        setState(() {
          _comics.addAll(comics);
          _currentPage++;
        });
        // 桌面端 `search_view.py:284-285` 用 `pages` 驱动页码上限；
        // 信封 B 带 `pages`，据此判定是否还有下一页，避免多余请求。
        if (envelope.pages > 0 && _currentPage > envelope.pages) {
          _hasMore = false;
        }
      }
    } catch (_) {
      _hasMore = false;
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _onRefresh() async {
    setState(() {
      _currentPage = 1;
      _comics = [];
      _hasMore = true;
    });
    await _loadMore();
  }

  @override
  Widget build(BuildContext context) {
    // 屏蔽词过滤（仅在设置变更时重新计算，命中效率高）
    final displayList = ref.watch(filteredComicsProvider(_comics));
    return Scaffold(
      appBar: AppBar(
        title: const Text('哔咔漫画'),
        leading: widget.onOpenDrawer == null
            ? null
            : IconButton(
                icon: const Icon(Icons.menu),
                onPressed: widget.onOpenDrawer,
              ),
        actions: [
          IconButton(
            icon: const Icon(Icons.history),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const HistoryScreen()),
              );
            },
          ),
        ],
      ),
      body: displayList.isEmpty && _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _onRefresh,
              child: displayList.isEmpty
                  ? ListView(
                      // ListView 让 RefreshIndicator 仍可下拉
                      children: const [
                        SizedBox(height: 120),
                        Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text('没有可显示的漫画',
                                style: TextStyle(color: Colors.grey)),
                          ),
                        ),
                      ],
                    )
                  : GridView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.all(12),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        childAspectRatio: 0.65,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                      ),
                      itemCount: displayList.length + (_isLoading ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (index >= displayList.length) {
                          return const Center(
                              child: CircularProgressIndicator());
                        }
                        final comic = displayList[index];
                        return ComicCard(
                          id: comic.id,
                          title: comic.title,
                          coverUrl: comic.coverUrl,
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (context) =>
                                    ComicDetailScreen(comicId: comic.id),
                              ),
                            );
                          },
                        );
                      },
                    ),
            ),
    );
  }
}
