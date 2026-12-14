// 第六十八批回归测试：自动下一章（`AutoNextEpisodeGate`）
//
// ## 覆盖的 3 个真实缺陷
//
// 在途 diff（batch #68 接手时）的自动下一章实现有 3 个缺陷，
// 本测试逐一锁定：
//
//  A. **到达最后一页就跳章** —— 桌面端 `src/view/read/read_tool.py:185-205`
//     的语义是「已经翻到最后一页后，用户**再翻一次**才进下一章」。
//     在途 diff 在 `onPageChanged` 里 `index == pages.length - 1` 时
//     立刻 `_goToNextEpisode()` ⇒ 用户**永远看不到本章最后一页**。
//
//  B. **条状模式连跳多章** —— 在途 diff 在 `_onVerticalScroll`（滚动回调，
//     一次拖动中被调用**多次**）里直接 `_goToNextEpisode()`。
//     一次拖到底 ⇒ 连跳多章。
//
//  C. **单页章节永不翻章** —— 只有 1 页的章节，`onPageChanged` 根本不会
//     触发（页码没有变化），`atChapterEnd` 永远是 false ⇒ 永远进不了下一章。
//     桌面端 `read_tool.py:190` 的判据 `curIndex >= maxPic - 1` 在
//     maxPic==1 时于打开瞬间即成立，语义一致。
//
// ## 断言的是**状态机**，不是 UI
//
// 触发逻辑抽成了纯函数式的 [AutoNextEpisodeGate]，因此可以脱离
// Widget 精确断言「什么时候该跳、什么时候不该跳」。
//
// 桌面端对照实现（用于交叉验证，非本测试的判定依据）：
//
// ```python
// def _NextPage(self):
//     if self.curIndex >= self.maxPic - 1:
//         if epsId + 1 < bookInfo.epsCount:
//             ShowMsg(AutoSkipNext)
//             self.OpenNextEps()
//         return
// ```

import 'package:flutter_test/flutter_test.dart';
import 'package:picacg_flutter/features/reader/domain/reader_auto_next.dart';

void main() {
  group('第六十八批：自动下一章状态机', () {
    test('未开启设置时永远不触发', () {
      final gate = AutoNextEpisodeGate();
      gate.setAtChapterEnd(true);
      gate.onGestureStart();
      expect(gate.onGestureEnd(autoNextEnabled: false), isFalse);
    });

    test('缺陷 A：滑到最后一页的那一次手势不触发（要看清最后一页）', () {
      final gate = AutoNextEpisodeGate();

      // 手势开始时不在末尾（还在倒数第二页）
      gate.setAtChapterEnd(false);
      gate.onGestureStart();

      // 滑动过程中翻到了最后一页
      gate.onPageChanged();
      gate.setAtChapterEnd(true);

      // 手势结束 —— 此时**不该**跳章
      expect(gate.onGestureEnd(autoNextEnabled: true), isFalse);
    });

    test('缺陷 A：停在最后一页后「再翻一次」才触发', () {
      final gate = AutoNextEpisodeGate();

      // 第一次手势：滑到最后一页
      gate.setAtChapterEnd(false);
      gate.onGestureStart();
      gate.onPageChanged();
      gate.setAtChapterEnd(true);
      expect(gate.onGestureEnd(autoNextEnabled: true), isFalse);

      // 第二次手势：从最后一页继续往前翻（已经无页可翻）
      gate.onGestureStart();
      expect(gate.onGestureEnd(autoNextEnabled: true), isTrue);
    });

    test('缺陷 B：条状模式一次滚到底只触发一次（不连跳）', () {
      final gate = AutoNextEpisodeGate();

      // 滚到底之前不在末尾
      gate.setAtChapterEnd(false);
      gate.onGestureStart();

      // 滚动回调被调用多次（模拟拖动过程中的连续回调）
      for (var i = 0; i < 20; i++) {
        gate.setAtChapterEnd(i >= 10); // 第 11 次起到达末尾
      }

      // 手势结束 —— 触发一次
      expect(gate.onGestureEnd(autoNextEnabled: true), isFalse,
          reason: '手势开始时不在末尾 —— 只是「滚到末尾」，还没到「再翻一次」');

      // 切章后重置，再来一次手势
      gate.reset();
      gate.setAtChapterEnd(true);
      gate.onGestureStart();
      expect(gate.onGestureEnd(autoNextEnabled: true), isTrue);
    });

    test('缺陷 C：单页章节恒为「已在章末」', () {
      // 单页章节：totalPages == 1 ⇒ 打开即在末尾
      final gate = AutoNextEpisodeGate();
      gate.setAtChapterEnd(true);

      // 用户在单页章节上做了任意一次滑动（没有换页）
      gate.onGestureStart();
      expect(gate.onGestureEnd(autoNextEnabled: true), isTrue,
          reason: '单页章节必须能自动进下一章');
    });

    test('从末页往回翻不算「要进下一章」', () {
      final gate = AutoNextEpisodeGate();

      // 在最后一页
      gate.setAtChapterEnd(true);
      gate.onGestureStart();

      // 用户往回翻了一页（页码变化 → atChapterEnd 变 false）
      gate.onPageChanged();
      gate.setAtChapterEnd(false);

      expect(gate.onGestureEnd(autoNextEnabled: true), isFalse);
    });

    test('reset 后不再处于章末（切章后状态必须清空）', () {
      final gate = AutoNextEpisodeGate();
      gate.setAtChapterEnd(true);
      gate.reset();
      expect(gate.atChapterEnd, isFalse);

      gate.onGestureStart();
      expect(gate.onGestureEnd(autoNextEnabled: true), isFalse);
    });

    test('手势期间换过页就不触发（避免误跳）', () {
      final gate = AutoNextEpisodeGate();
      gate.setAtChapterEnd(true);
      gate.onGestureStart();
      gate.onPageChanged(); // 换页了
      expect(gate.onGestureEnd(autoNextEnabled: true), isFalse);
    });
  });
}
