/// 第六十八批：自动下一章的**判定状态机**（纯逻辑，可单测）。
///
/// ## 为什么需要它
///
/// 桌面端 `src/view/read/read_tool.py:185-205` 的语义是：
///
/// ```python
/// def _NextPage(self):
///     if self.curIndex >= self.maxPic - 1:   # 已经在最后一页
///         ...
///         if epsId + 1 < bookInfo.epsCount:
///             QtOwner().ShowMsg(Str.GetStr(Str.AutoSkipNext))
///             self.OpenNextEps()               # 再翻一次才进下一章
///         return
/// ```
///
/// 即：**「已经翻到最后一页」之后，用户再翻一次才进入下一章**。
/// 最后一页本身是能被正常看到的。
///
/// 移动端若在「到达最后一页的那一刻」就跳转，用户**永远看不到最后一页**；
/// 而条状模式若只用 `extentAfter <= 1` 判断，还会在滚动回调里
/// **连续触发多次**，把用户连跳好几章。
///
/// 因此把判定逻辑抽成纯状态机，让它：
/// 1. 区分「滑到最后一页」与「在最后一页继续滑」；
/// 2. 一次手势最多触发一次（杜绝连跳）。
///
/// ## 使用方式
///
/// ```dart
/// final gate = AutoNextEpisodeGate();
///
/// gate.onGestureStart();                    // ScrollStartNotification
/// gate.setAtChapterEnd(isAtLastPage);       // 每次页码/滚动位置变化时
/// gate.onPageChanged();                     // 仅单页模式（PageView 换页）
/// if (gate.onGestureEnd(autoNextEnabled: x)) { ... }  // ScrollEndNotification
/// ```
class AutoNextEpisodeGate {
  /// 当前是否处于「本章末尾」（单页模式 = 最后一页；条状模式 = 滚到底）。
  bool atChapterEnd = false;

  /// 本次手势**开始时**是否已经在本章末尾。
  bool _wasAtEndAtGestureStart = false;

  /// 本次手势期间是否发生过换页。
  ///
  /// 只有单页模式会置位：用户从最后一页**往回翻**时页码会变，
  /// 此时不能误判成「要进下一章」。
  bool _pageChangedDuringGesture = false;

  /// 手势开始（`ScrollStartNotification`）。
  void onGestureStart() {
    _wasAtEndAtGestureStart = atChapterEnd;
    _pageChangedDuringGesture = false;
  }

  /// 页码发生变化（仅单页模式调用）。
  void onPageChanged() {
    _pageChangedDuringGesture = true;
  }

  /// 更新「是否在��章末尾」。
  void setAtChapterEnd(bool value) {
    atChapterEnd = value;
  }

  /// 手势结束（`ScrollEndNotification`）——返回是否应当进入下一章。
  ///
  /// 触发条件（与桌面端「已经翻到最后一页，再翻一次」对齐）：
  /// 1. 设置项已开启；
  /// 2. 手势结束时仍在本章末尾；
  /// 3. 手势**开始时**就已经在末尾（否则只是「滑到末尾」，还没到再翻一次）；
  /// 4. 本次手势没有换页（往回翻不算）。
  bool onGestureEnd({required bool autoNextEnabled}) {
    if (!autoNextEnabled) return false;
    if (!atChapterEnd) return false;
    if (!_wasAtEndAtGestureStart) return false;
    if (_pageChangedDuringGesture) return false;
    return true;
  }

  /// 切换章节 / 切换阅读模式后重置。
  void reset() {
    atChapterEnd = false;
    _wasAtEndAtGestureStart = false;
    _pageChangedDuringGesture = false;
  }
}
