"""第六十八批：变异检测 —— 证明新测试真的有区分力。

把修复逐个"反向"（重新引入缺陷），确认对应的测试会**失败**。
如果反向之后测试仍然通过，说明该测试是**空转的**（vacuous pass）。

用法：python3 tool/mutation_check_batch68.py
退出码 0 = 全部变异都被抓到；1 = 有变异逃逸（测试无效）
"""

import re
import subprocess
import sys
from pathlib import Path

REPO = Path("/home/ubuntu/project/bika-comics")
GATE = REPO / "lib/features/reader/domain/reader_auto_next.dart"
STORAGE = REPO / "lib/core/storage/settings_storage.dart"
SETTINGS = REPO / "lib/features/settings/presentation/settings_screen.dart"

# (描述, 文件, 原代码, 变异代码, 必须失败的测试文件)
MUTATIONS = [
    (
        "A: 到达最后一页就跳章（去掉 onPageChanged 的换页标记）",
        GATE,
        "    _pageChangedDuringGesture = false;\n  }\n\n  /// 页码发生变化",
        "    _pageChangedDuringGesture = false;\n  }\n\n  /// 页码发生变化",
        None,  # 只做占位，下面单独处理
    ),
]


def run_tests(test_path: str) -> tuple[bool, str]:
    """返回 (是否全部通过, 输出尾部)。"""
    env = {"PATH": f"/home/ubuntu/flutter-sdk/bin:{__import__('os').environ['PATH']}"}
    import os

    env.update(os.environ)
    proc = subprocess.run(
        ["flutter", "test", test_path],
        cwd=REPO,
        capture_output=True,
        text=True,
        env=env,
        timeout=600,
    )
    out = proc.stdout + proc.stderr
    return proc.returncode == 0, out


def apply_mutation(path: Path, old: str, new: str) -> bool:
    src = path.read_text(encoding="utf-8")
    if old not in src:
        return False
    path.write_text(src.replace(old, new, 1), encoding="utf-8")
    return True


def revert(path: Path, original: str) -> None:
    path.write_text(original, encoding="utf-8")


def main() -> int:
    if not (REPO / "test/reader_auto_next_test.dart").exists():
        print("FAIL: test/reader_auto_next_test.dart 不存在")
        return 1

    # --- 变异 1: 让 onPageChanged 不再标记换页（模拟「不区分往回翻」）---
    orig_gate = GATE.read_text(encoding="utf-8")
    orig_storage = STORAGE.read_text(encoding="utf-8")
    orig_settings = SETTINGS.read_text(encoding="utf-8")

    mutations = [
        (
            "onPageChanged 不再标记「本次手势换过页」",
            GATE,
            "  void onPageChanged() {\n    _pageChangedDuringGesture = true;\n  }",
            "  void onPageChanged() {\n    // MUTATED: 不再标记换页\n  }",
            "test/reader_auto_next_test.dart",
        ),
        (
            "onGestureEnd 忽略「手势开始时是否已在末尾」",
            GATE,
            "    if (!_wasAtEndAtGestureStart) return false;",
            "    // MUTATED: 去掉该条件",
            "test/reader_auto_next_test.dart",
        ),
        (
            "onGestureEnd 忽略「本次手势换过页」",
            GATE,
            "    if (_pageChangedDuringGesture) return false;",
            "    // MUTATED: 去掉该条件",
            "test/reader_auto_next_test.dart",
        ),
        (
            "setReaderDirection 不写同步缓存（还原第 60 批同款缺陷）",
            STORAGE,
            "    _cache[_keyReaderDirection] = direction.toString();",
            "    // MUTATED: 不写缓存",
            "test/settings_consumer_wiring_test.dart",
        ),
        (
            "setImageQuality 不写同步缓存（画质请求头要等冷启动才更新）",
            STORAGE,
            "    _cache[_keyImageQuality] = quality.toString();",
            "    // MUTATED: 不写缓存",
            "test/settings_consumer_wiring_test.dart",
        ),
        (
            "copyWith 无法显式置 null（清空下载目录设置失效）",
            SETTINGS,
            "    Object? downloadPath = _unset,\n"
            "  }) =>\n"
            "      SettingsState(\n"
            "        apiBaseUrl: apiBaseUrl ?? this.apiBaseUrl,\n"
            "        proxyType: proxyType ?? this.proxyType,\n"
            "        proxyHost: proxyHost ?? this.proxyHost,\n"
            "        proxyPort: proxyPort ?? this.proxyPort,\n"
            "        themeMode: themeMode ?? this.themeMode,\n"
            "        readerDirection: readerDirection ?? this.readerDirection,\n"
            "        imageQuality: imageQuality ?? this.imageQuality,\n"
            "        autoNextEpisode: autoNextEpisode ?? this.autoNextEpisode,\n"
            "        downloadPath: identical(downloadPath, _unset)\n"
            "            ? this.downloadPath\n"
            "            : downloadPath as String?,\n"
            "      );",
            "    String? downloadPath,\n"
            "  }) =>\n"
            "      SettingsState(\n"
            "        apiBaseUrl: apiBaseUrl ?? this.apiBaseUrl,\n"
            "        proxyType: proxyType ?? this.proxyType,\n"
            "        proxyHost: proxyHost ?? this.proxyHost,\n"
            "        proxyPort: proxyPort ?? this.proxyPort,\n"
            "        themeMode: themeMode ?? this.themeMode,\n"
            "        readerDirection: readerDirection ?? this.readerDirection,\n"
            "        imageQuality: imageQuality ?? this.imageQuality,\n"
            "        autoNextEpisode: autoNextEpisode ?? this.autoNextEpisode,\n"
            "        downloadPath: downloadPath ?? this.downloadPath,\n"
            "      );",
            "test/settings_consumer_wiring_test.dart",
        ),
    ]

    escaped = []
    checked = 0

    for entry in mutations:
        # 每个变异：(描述, 文件, [要替换的片段...], 测试文件)
        desc, path, test_file = entry[0], entry[1], entry[-1]
        pairs = entry[2:-1]
        # pairs 是 [old1, new1, old2, new2, ...]
        replacements = list(zip(pairs[0::2], pairs[1::2]))
        if not replacements:
            print(f"SKIP  {desc} —— 没有替换对")
            continue
        if not all(apply_mutation(path, old, new) for old, new in replacements):
            print(f"SKIP  {desc} —— 模式未匹配（代码已变？）")
            # 还原可能已应用的部分
            if path == GATE:
                revert(path, orig_gate)
            elif path == STORAGE:
                revert(path, orig_storage)
            else:
                revert(path, orig_settings)
            continue
        passed, out = run_tests(test_file)
        # 还原
        if path == GATE:
            revert(path, orig_gate)
        elif path == STORAGE:
            revert(path, orig_storage)
        else:
            revert(path, orig_settings)

        checked += 1
        if passed:
            escaped.append((desc, test_file))
            print(f"ESCAPED  {desc}  -> {test_file} 仍然全绿（测试无效！）")
        else:
            tail = [ln for ln in out.splitlines() if "Expected" in ln or "[E]" in ln]
            detail = tail[0].strip() if tail else "(测试失败)"
            print(f"CAUGHT   {desc}  -> {test_file} 失败: {detail}")

    print()
    print(f"变异检查：{checked} 项，被捕获 {checked - len(escaped)} 项，逃逸 {len(escaped)} 项")
    if escaped:
        print("RESULT: 有变异逃逸 —— 相关测试是空转的")
        return 1
    if checked == 0:
        print("RESULT: 一项都没跑 —— 脚本失效")
        return 2
    print("RESULT: 全部变异都被测试抓到（测试有区分力）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
