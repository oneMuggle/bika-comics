import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:photo_view/photo_view.dart';
import 'package:photo_view/photo_view_gallery.dart';

import '../../../core/storage/settings_storage.dart';
import '../../../shared/constants/app_colors.dart';
import '../../comic/data/comic_repository.dart';
import '../../comic/domain/comic_model.dart' as comic;
import '../data/history_repository.dart';
import '../domain/reader_auto_next.dart';

/// 阅读器 Provider
///
/// 第六十二批：改为走共享的 `ComicRepository.getAllEpisodeImages`，
/// 自动翻完章节图片的所有分页组。
///
/// ## 为什么必须翻页
///
/// 服务端每个分页组最多返回 200 张图片。真实 API 抓取数据
/// （150,574 条漫画记录）显示：**6,354 部单章漫画的一章图片数超过 200**，
/// 最多的一章有 4,896 张图片 = 25 个分页组。
/// 旧代码固定只请求 `?page=1`，这些章节只能显示前 200 张图 ——
/// 表现为「长章节后面全是空白 / 图片加载不出来」。
///
/// 桌面端同样按需翻页：`src/tools/book.py:260` 用
/// `index = (page - 1) * limit + i` 归位图片，
/// `src/task/task_download.py:283` 用
/// `loadPage = task.index // picLimit + 1` 定位到具体分页组。
final episodePagesProvider =
    FutureProvider.family<List<String>, ({String comicId, String episodeId})>(
        (ref, params) async {
  final repo = ref.read(comicRepositoryProvider);
  // 返回图片 URL 列表
  //
  // 桌面端 `src/task/task_download.py:342` 用
  //   `ToolUtil.GetRealUrl(picInfo.fileServer, picInfo.path)`
  // 得到可下载的完整 URL。pica 的 `media.path` 是**相对路径**
  // （实测：'tobeimg/xxx/....jpg'），`media.fileServer` 才是主机。
  // 直接用 `path` 会得到相对路径，图片无法加载。
  // 图片 doc 是包装对象，媒体字段在 `media` 子对象下 —— 由
  // `pageDocImageUrl` 统一处理（与下载器共用同一段代码）。
  return repo.getAllEpisodeImages(params.comicId, params.episodeId);
});

/// 阅读器页面
class ReaderScreen extends ConsumerStatefulWidget {
  final String comicId;
  final List<comic.Episode> episodes;
  final int initialEpisodeIndex;

  /// 初始页码（0-indexed）— 第十五批：历史恢复点
  /// 桌面端 `read_view.py` 在打开时传入保存的 pageIndex 启动阅读器
  final int initialPage;

  const ReaderScreen({
    super.key,
    required this.comicId,
    required this.episodes,
    required this.initialEpisodeIndex,
    this.initialPage = 0,
  });

  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends ConsumerState<ReaderScreen> {
  late int _currentEpisodeIndex;
  late PageController _pageController;
  late ScrollController _verticalController;
  int _currentPage = 0;
  bool _showControls = true;
  _ReaderMode _readerMode = _ReaderMode.single;

  /// 第六十八批：阅读方向（0=左到右，1=右到左）
  ///
  /// 此前 `SettingsStorage.getReaderDirection()` 全仓库零调用 —— 设置项
  /// 存了但没有任何消费者。桌面端 `Setting.LookReadMode`
  /// （`src/config/setting.py:154`）在 `src/view/read/read_view.py:57`
  /// 被读取后交给 `ReadMode`，其中 `ReadMode.RightLeft*` 系列即右到左。
  /// 移动端对应实现：`PhotoViewGallery` 的 `reverse: true`。
  int _readerDirection = 0;

  /// 第六十八批：读到最后一页时是否自动跳到下一章
  ///
  /// 桌面端 `src/view/read/read_tool.py:203`：
  ///   `if epsId + 1 < bookInfo.epsCount: ... self.OpenNextEps()`
  /// 即翻到底自动进入下一章（提示语 `Str.AutoSkipNext`）。
  bool _autoNextEpisode = false;

  /// 第十五批：历史保存节流计时器
  Timer? _saveDebounce;
  /// 是否已经把初始页码回滚过（只在首次 build 后回滚一次）
  bool _didJumpToInitialPage = false;

  /// 第六十八批：自动下一章的判定状态机。
  ///
  /// 桌面端语义是「翻到最后一页后**再翻一次**才进下一章」，
  /// 且一次手势最多触发一次（不能连跳）。详见 [AutoNextEpisodeGate]。
  final AutoNextEpisodeGate _autoNextGate = AutoNextEpisodeGate();

  @override
  void initState() {
    super.initState();
    _currentEpisodeIndex = widget.initialEpisodeIndex;
    _currentPage = widget.initialPage;
    _pageController = PageController(initialPage: widget.initialPage);
    _verticalController = ScrollController();
    _verticalController.addListener(_onVerticalScroll);

    // 第六十八批：监听滚动手势的**开始/结束**。
    //
    // 自动下一章的触发点必须是「手势结束」，而不是「滚到底那一刻」——
    // 后者在一次拖动中会被反复调用（连跳多章），且语义与桌面端不符。
    // 单页模式的 PageView 与条状模式的 ListView 都能收到
    // ScrollStart/ScrollEndNotification，用同一个 NotificationListener
    // 处理（见 `_buildReaderView`）。

    // 第六十八批：读取阅读相关设置（方向 / 自动下一章）
    _loadReaderSettings();

    // 隐藏状态栏
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  /// 第六十八批：接收滚动手势通知（开始 / 结束）。
  ///
  /// 单页模式的 PageView 与条状模式的 ListView 都会派发
  /// [ScrollStartNotification] 与 [ScrollEndNotification]。
  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification is ScrollStartNotification) {
      _autoNextGate.onGestureStart();
    } else if (notification is ScrollEndNotification) {
      _handleScrollEnd();
    }
    // 返回 false —— 不吞掉通知，让 PhotoView / ListView 正常处理。
    return false;
  }

  /// 第六十八批：滚动手势结束 —— 判定是否该进入下一章。
  ///
  /// 触发条件全部由 [AutoNextEpisodeGate] 判定：
  /// - 设置项已开启；
  /// - 手势结束时仍在本章末尾；
  /// - 手势**开始时**就已经在末尾（即「已经翻到最后一页，再翻一次」）；
  /// - 本次手势没有换页（往回翻不算）。
  void _handleScrollEnd() {
    if (!_autoNextGate.onGestureEnd(autoNextEnabled: _autoNextEpisode)) {
      return;
    }
    _goToNextEpisode();
  }

  /// 第六十八批：加载阅读方向与自动下一章设置。
  ///
  /// 读取失败（未初始化 / IO 异常）时保持默认值，不影响阅读。
  Future<void> _loadReaderSettings() async {
    try {
      final storage = ref.read(settingsStorageProvider);
      final direction = await storage.getReaderDirection();
      final autoNext = await storage.getAutoNextEpisode();
      if (!mounted) return;
      setState(() {
        _readerDirection = direction;
        _autoNextEpisode = autoNext;
      });
    } catch (_) {
      // 设置不可用时使用默认值。
    }
  }

  @override
  void dispose() {
    // 最后一次保存 — 不等节流，避免用户退出阅读器时丢数据
    _saveDebounce?.cancel();
    _persistCurrentPosition();
    _verticalController.removeListener(_onVerticalScroll);
    _pageController.dispose();
    _verticalController.dispose();
    // 恢复状态栏
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  /// 第十五批：把 (comic, episode, page) 持久化到 history 表
  /// 节流 500ms — 避免频繁写库
  void _scheduleSavePosition() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 500), _persistCurrentPosition);
  }

  void _persistCurrentPosition() {
    if (!mounted) return;
    if (widget.episodes.isEmpty) return;
    if (_currentEpisodeIndex < 0 || _currentEpisodeIndex >= widget.episodes.length) {
      return;
    }
    final ep = widget.episodes[_currentEpisodeIndex];
    HistoryRepository.instance.saveReadingPosition(
      remoteComicId: widget.comicId,
      remoteEpisodeId: ep.id,
      page: _currentPage,
    );
  }

  void _onVerticalScroll() {
    // 同步页码到 _currentPage（粗略估计：page = scrollOffset / pageHeight）
    if (!_verticalController.hasClients) return;
    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final pageHeight = renderBox.size.height;
    if (pageHeight <= 0) return;
    final newPage = (_verticalController.offset / pageHeight).floor();
    if (newPage != _currentPage) {
      setState(() => _currentPage = newPage);
      _scheduleSavePosition();
    }

    // 第六十八批：条状模式滚到底时按设置自动进入下一章。
    //
    // 桌面端 `src/view/read/read_tool.py:200-205` 在翻到本章最后一页时
    // 自动 `OpenNextEps()`。条状模式没有 `onPageChanged`，因此这里用
    // 「已滚动到列表末尾」作为等价的「到底」判据。
    //
    // 第六十八批修复：**不能**在这里直接跳章。`_onVerticalScroll` 是
    // 滚动回调，会在一次拖动中被调用**多次**；直接跳章会导致
    // 「连跳多章」。真正的触发点是**手势结束**（`_handleScrollEnd`），
    // 这里只负责更新「是否在末尾」这个状态。
    if (_pageCount > 0) {
      _autoNextGate.setAtChapterEnd(
        _verticalController.position.extentAfter <= 1.0,
      );
    }
  }

  /// 第十五批：条状模式下恢复 initialPage 的滚动位置
  ///
  /// PageController(initialPage) 适用于 single 模式；
  /// vertical controller 没有 initialScrollOffset（其实有，但需要在第一次 build 后才有 RenderBox.height），
  /// 所以用 postFrameCallback 等 layout 完成后再滚。
  void _restoreScrollPositionIfNeeded() {
    if (_didJumpToInitialPage) return;
    if (widget.initialPage <= 0) {
      _didJumpToInitialPage = true;
      return;
    }
    if (_readerMode != _ReaderMode.strip) {
      _didJumpToInitialPage = true;
      return;
    }
    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final h = renderBox.size.height;
    if (h <= 0) return;
    if (!_verticalController.hasClients) return;
    _verticalController.jumpTo(widget.initialPage * h);
    _didJumpToInitialPage = true;
  }

  comic.Episode get currentEpisode => widget.episodes[_currentEpisodeIndex];

  /// 第六十八批：当前章节的图片总数（条状模式下用于判断「是否已到底」）。
  ///
  /// 条状模式用 `ListView.builder` 逐页加载，拿不到 `pages.length`；
  /// 因此在 `data:` 分支里记录一次。
  int _pageCount = 0;

  @override
  Widget build(BuildContext context) {
    final pagesAsync = ref.watch(episodePagesProvider((
      comicId: widget.comicId,
      episodeId: currentEpisode.id,
    )));

    // 第十五批：条状模式恢复滚动位置 — 等首次 build 完成
    if (!_didJumpToInitialPage && _readerMode == _ReaderMode.strip) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _restoreScrollPositionIfNeeded();
      });
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // 图片画廊
          pagesAsync.when(
            loading: () => const Center(
              child: CircularProgressIndicator(color: Colors.white),
            ),
            error: (e, s) => Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.error, color: AppColors.error, size: 48),
                  const SizedBox(height: 16),
                  Text('加载失败: $e',
                      style: const TextStyle(color: Colors.white)),
                  const SizedBox(height: 16),
                  TextButton(
                    onPressed: () =>
                        ref.invalidate(episodePagesProvider((
                      comicId: widget.comicId,
                      episodeId: currentEpisode.id,
                    ))),
                    child: const Text('重试'),
                  ),
                ],
              ),
            ),
            data: (pages) {
              // 第六十八批：记录本页总数，条状模式据此判断「是否已到底」。
              _pageCount = pages.length;
              // 第六十八批修复：**只有一页**的章节必须直接判定为「已在章末」，
              // 否则永远不会自动进下一章 —— 单页章节在单页模式下
              // `onPageChanged` 根本不会触发（页码没有变化），
              // `atChapterEnd` 永远是 false。
              //
              // 桌面端 `read_tool.py:190` 的判据是
              // `if self.curIndex >= self.maxPic - 1:` —— maxPic == 1 时
              // 该条件在打开阅读器的第一刻就成立，所以桌面端单页章节
              // 可以正常自动翻章。
              _updateChapterEndState(pages.length);
              return GestureDetector(
                onTap: () {
                  setState(() => _showControls = !_showControls);
                },
                child: _buildReaderView(pages),
              );
            },
          ),

          // 顶部控制栏
          AnimatedPositioned(
            duration: const Duration(milliseconds: 200),
            top: _showControls ? 0 : -100,
            left: 0,
            right: 0,
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withAlpha(200),
                    Colors.transparent,
                  ],
                ),
              ),
              child: SafeArea(
                bottom: false,
                child: AppBar(
                  backgroundColor: Colors.transparent,
                  foregroundColor: Colors.white,
                  title: Text(
                    currentEpisode.title,
                    style: const TextStyle(fontSize: 16),
                  ),
                  leading: IconButton(
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  actions: [
                    IconButton(
                      icon: Icon(
                        _readerMode == _ReaderMode.single
                            ? Icons.swap_vert
                            : Icons.swap_horiz,
                      ),
                      tooltip: _readerMode == _ReaderMode.single
                          ? '切换到条状模式'
                          : '切换到单页模式',
                      onPressed: _toggleReaderMode,
                    ),
                    IconButton(
                      icon: const Icon(Icons.list),
                      onPressed: () => _showEpisodePicker(context),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // 底部页码
          AnimatedPositioned(
            duration: const Duration(milliseconds: 200),
            bottom: _showControls ? 0 : -80,
            left: 0,
            right: 0,
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [
                    Colors.black.withAlpha(200),
                    Colors.transparent,
                  ],
                ),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: pagesAsync.maybeWhen(
                    data: (pages) => Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.skip_previous,
                              color: Colors.white),
                          onPressed: _currentPage > 0
                              ? () {
                                  if (_readerMode == _ReaderMode.single) {
                                    _pageController.previousPage(
                                      duration:
                                          const Duration(milliseconds: 300),
                                      curve: Curves.easeInOut,
                                    );
                                  } else {
                                    final renderBox = context
                                        .findRenderObject() as RenderBox?;
                                    if (renderBox != null) {
                                      final h = renderBox.size.height;
                                      if (h > 0) {
                                        _verticalController.animateTo(
                                          (_currentPage - 1) * h,
                                          duration:
                                              const Duration(milliseconds: 300),
                                          curve: Curves.easeInOut,
                                        );
                                      }
                                    }
                                  }
                                }
                              : null,
                        ),
                        GestureDetector(
                          onTap: () async {
                            // 提前捕获高度，避免 await 后使用 BuildContext
                            final renderBox =
                                context.findRenderObject() as RenderBox?;
                            final target = await _showPageDialog(
                                context, pages.length);
                            if (target != null && target >= 0) {
                              if (_readerMode == _ReaderMode.single) {
                                _pageController.jumpToPage(target);
                              } else {
                                // 条状模式：按页码 × 屏幕高度滚动
                                if (renderBox != null) {
                                  final h = renderBox.size.height;
                                  if (h > 0) {
                                    _verticalController.jumpTo(target * h);
                                  }
                                }
                              }
                              // 跳转后保存位置（节流）
                              _scheduleSavePosition();
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 8),
                            decoration: BoxDecoration(
                              color: Colors.white24,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              '${_currentPage + 1} / ${pages.length}',
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.skip_next, color: Colors.white),
                          onPressed: _currentPage < pages.length - 1
                              ? () {
                                  if (_readerMode == _ReaderMode.single) {
                                    _pageController.nextPage(
                                      duration:
                                          const Duration(milliseconds: 300),
                                      curve: Curves.easeInOut,
                                    );
                                  } else {
                                    final renderBox = context
                                        .findRenderObject() as RenderBox?;
                                    if (renderBox != null) {
                                      final h = renderBox.size.height;
                                      if (h > 0) {
                                        _verticalController.animateTo(
                                          (_currentPage + 1) * h,
                                          duration:
                                              const Duration(milliseconds: 300),
                                          curve: Curves.easeInOut,
                                        );
                                      }
                                    }
                                  }
                                }
                              : null,
                        ),
                      ],
                    ),
                    orElse: () => const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 根据当前模式构建阅读视图
  Widget _buildReaderView(List<String> pages) {
    // 第六十八批：用 NotificationListener 捕获滚动手势的**开始/结束**。
    //
    // 单页模式的 PageView 与条状模式的 ListView 都会把
    // ScrollStartNotification / ScrollEndNotification 冒泡到这里，
    // 因此两种模式共用一套「自动下一章」判定。
    return NotificationListener<ScrollNotification>(
      onNotification: _handleScrollNotification,
      child: _buildReaderViewInner(pages),
    );
  }

  Widget _buildReaderViewInner(List<String> pages) {
    switch (_readerMode) {
      case _ReaderMode.single:
        return PhotoViewGallery.builder(
          pageController: _pageController,
          itemCount: pages.length,
          // 第六十八批：右到左阅读（桌面端 ReadMode.RightLeft*）。
          // `reverse` 会镜像 PageView 的滑动方向，页码索引保持不变。
          reverse: _readerDirection == 1,
          builder: (context, index) {
            return PhotoViewGalleryPageOptions(
              imageProvider: CachedNetworkImageProvider(pages[index]),
              minScale: PhotoViewComputedScale.contained,
              maxScale: PhotoViewComputedScale.covered * 3,
              errorBuilder: (_, __, ___) => const Center(
                child: Icon(Icons.broken_image,
                    color: Colors.white54, size: 64),
              ),
            );
          },
          onPageChanged: (index) {
            setState(() => _currentPage = index);
            _scheduleSavePosition();
            // 第六十八批修复：这里**不能**在「到达最后一页」时立刻跳章。
            //
            // 桌面端 `src/view/read/read_tool.py:185-205` 的语义是
            // 「已经翻到最后一页之后，用户**再翻一次**才进下一章」——
            // 最后一页本身是能被正常看到的。若在到达时立刻跳，
            // 用户永远看不到本章最后一页。
            //
            // 正确做法：记录「当前已在末页」，并把这次换页标记为
            // 「本次手势内发生过换页」，这样用户从末页往回翻时
            // 不会被误判成「要进下一章」。真正的触发点在
            // `onPageChanged` 之后的下一次滑动手势结束处（见
            // `_handleScrollEnd` / [AutoNextEpisodeGate]）。
            _autoNextGate.onPageChanged();
            _autoNextGate.setAtChapterEnd(index == pages.length - 1);
          },
          scrollPhysics: const BouncingScrollPhysics(),
          backgroundDecoration: const BoxDecoration(color: Colors.black),
        );
      case _ReaderMode.strip:
        return ListView.builder(
          controller: _verticalController,
          itemCount: pages.length,
          itemBuilder: (context, index) {
            return PhotoView(
              imageProvider: CachedNetworkImageProvider(pages[index]),
              backgroundDecoration:
                  const BoxDecoration(color: Colors.black),
              minScale: PhotoViewComputedScale.contained,
              maxScale: PhotoViewComputedScale.covered * 3,
              errorBuilder: (_, __, ___) => const SizedBox(
                height: 200,
                child: Center(
                  child: Icon(Icons.broken_image,
                      color: Colors.white54, size: 64),
                ),
              ),
            );
          },
        );
    }
  }

  /// 显示页码跳转对话框
  /// 返回目标页码（0-indexed），用户取消则返回 null
  Future<int?> _showPageDialog(BuildContext context, int totalPages) async {
    final controller = TextEditingController(
      text: '${_currentPage + 1}',
    );
    return showDialog<int?>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: Colors.grey[900],
          titleTextStyle: const TextStyle(color: Colors.white, fontSize: 18),
          title: const Text('跳转到页码'),
          content: TextField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              hintText: '输入页码',
              hintStyle: TextStyle(color: Colors.white54),
              enabledBorder: UnderlineInputBorder(
                borderSide: BorderSide(color: Colors.white24),
              ),
              focusedBorder: UnderlineInputBorder(
                borderSide: BorderSide(color: Colors.white),
              ),
            ),
            onSubmitted: (val) {
              final page = int.tryParse(val);
              if (page != null && page >= 1 && page <= totalPages) {
                Navigator.pop(ctx, page - 1);
              }
            },
          ),
          contentTextStyle: const TextStyle(color: Colors.white70),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, null),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final page = int.tryParse(controller.text);
                if (page != null && page >= 1 && page <= totalPages) {
                  Navigator.pop(ctx, page - 1);
                } else {
                  Navigator.pop(ctx, null);
                }
              },
              child: Text('跳转 (1-$totalPages)'),
            ),
          ],
        );
      },
    );
  }

  void _showEpisodePicker(BuildContext context) {
    showModalBottomSheet(
      context: context,
      builder: (context) => Container(
        height: MediaQuery.of(context).size.height * 0.6,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '章节列表',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: ListView.builder(
                itemCount: widget.episodes.length,
                itemBuilder: (context, index) {
                  final ep = widget.episodes[index];
                  final isCurrent = index == _currentEpisodeIndex;
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundColor:
                          isCurrent ? AppColors.primary : Colors.grey,
                      child: Text('${ep.order}'),
                    ),
                    title: Text(
                      ep.title,
                      style: TextStyle(
                        color: isCurrent ? AppColors.primary : null,
                        fontWeight: isCurrent ? FontWeight.bold : null,
                      ),
                    ),
                    trailing: isCurrent ? const Icon(Icons.play_arrow) : null,
                    onTap: () {
                      Navigator.of(context).pop();
                      if (index != _currentEpisodeIndex) {
                        setState(() {
                          _currentEpisodeIndex = index;
                          _currentPage = 0;
                        });
                        _pageController.jumpToPage(0);
                        if (_verticalController.hasClients) {
                          _verticalController.jumpTo(0);
                        }
                        // 第六十八批：手动切章后重置判定状态机。
                        _autoNextGate.reset();
                        // 切换章节后立即保存（page = 0）
                        _scheduleSavePosition();
                      }
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 第六十八批：自动跳到下一章（对应桌面端 `Str.AutoSkipNext`）。
  ///
  /// 桌面端 `src/view/read/read_tool.py:200-205`：
  /// ```python
  /// if epsId + 1 < bookInfo.epsCount:
  ///     QtOwner().ShowMsg(Str.GetStr(Str.AutoSkipNext))
  ///     self.OpenNextEps()
  /// ```
  /// 即「已经翻到本章最后一页 → 自动进入下一章」，且**没有下一章时不动**。
  ///
  /// 移动端的 `episodes` 列表顺序与桌面端一致（`episode_order_test.dart`
  /// 已固化该顺序：index 0 = 第 1 章 = 最老的一章）。
  void _goToNextEpisode() {
    final next = _currentEpisodeIndex + 1;
    if (next >= widget.episodes.length) {
      // 已经是最后一章 —— 与桌面端一致，不做任何跳转。
      // 桌面端 `read_tool.py:412-414` 此时提示 `Str.AlreadyNextChapter`。
      return;
    }
    setState(() {
      _currentEpisodeIndex = next;
      _currentPage = 0;
    });
    if (_pageController.hasClients) {
      _pageController.jumpToPage(0);
    }
    if (_verticalController.hasClients) {
      _verticalController.jumpTo(0);
    }
    // 第六十八批：切章后重置判定状态机 —— 新的一章不是「已在末尾」。
    _autoNextGate.reset();
    _scheduleSavePosition();
  }

  /// 第六十八批：更新「是否在本章末尾」的状态。
  ///
  /// 两种模式的判据不同：
  /// - **单页模式**：页码 == 总页数 - 1。
  ///   特别地，**只有一页**的章节恒为「已在末尾」—— 此时 `onPageChanged`
  ///   不会触发（页码没变），若不单独处理就永远进不了下一章。
  ///   桌面端 `read_tool.py:190` 的 `curIndex >= maxPic - 1` 在 maxPic==1
  ///   时于打开阅读器瞬间即成立，语义一致。
  /// - **条状模式**：由滚动位置决定（见 [_onVerticalScroll]）。
  void _updateChapterEndState(int totalPages) {
    if (_readerMode == _ReaderMode.strip) {
      // 条状模式的判据来自滚动位置，不在这里覆盖。
      if (_pageCount > 0 && _verticalController.hasClients) {
        _autoNextGate.setAtChapterEnd(
          _verticalController.position.extentAfter <= 1.0,
        );
      }
      return;
    }
    if (totalPages <= 0) return;
    if (totalPages == 1) {
      _autoNextGate.setAtChapterEnd(true);
      return;
    }
    _autoNextGate.setAtChapterEnd(_currentPage == totalPages - 1);
  }

  /// 切换阅读模式
  void _toggleReaderMode() {
    setState(() {
      _readerMode =
          _readerMode == _ReaderMode.single ? _ReaderMode.strip : _ReaderMode.single;
      // 重置页码
      _currentPage = 0;
    });
    // 第六十八批：切换模式后重置判定状态机 —— 新模式下页码从 0 开始，
    // 旧的「已在章末」状态不再成立（否则切到条状模式后第一次松手
    // 就会误触发跳章）。
    _autoNextGate.reset();
    if (_readerMode == _ReaderMode.single) {
      if (_verticalController.hasClients) {
        _verticalController.jumpTo(0);
      }
    } else {
      if (_pageController.hasClients) {
        _pageController.jumpToPage(0);
      }
    }
    _scheduleSavePosition();
  }
}

/// 阅读器模式
/// - single: 单页横滑（PhotoViewGallery）
/// - strip:  条状/长条垂直滚动（PageView 内嵌 PhotoView，可缩放）
enum _ReaderMode { single, strip }
