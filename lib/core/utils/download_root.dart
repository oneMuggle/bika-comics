import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../storage/settings_storage.dart';

/// 下载根目录解析器
///
/// 第六十八批：此前 `SettingsStorage.getDownloadPath()` / `setDownloadPath()`
/// 全仓库**零调用** —— 设置项存了但没有任何消费者。
///
/// 桌面端 `Setting.SavePath`（`src/config/setting.py:123`）是用户可配置的
/// 保存根目录，被多处引用：
/// - `src/view/info/book_info_view.py:124`  缓存目录
/// - `src/view/convert/convert_item.py:192`  格式转换输出目录
///
/// 移动端此前把保存根目录**硬编码**成
/// `${appDocumentsDir}/downloads`（`download_repository.dart:500` 与
/// `export_service.dart:80` 各写一份），用户设置的路径完全不生效，
/// 而且两处硬编码容易漂移。
///
/// 现把解析逻辑收敛到本文件，下载与导出共用同一个根目录，
/// 并让用户设置的 `download_path` 真正生效。
class DownloadRootResolver {
  DownloadRootResolver._();

  /// 根目录下的子目录名（保持与既有硬编码路径一致，避免已下载内容失联）
  static const String subDirName = 'downloads';

  /// 解析当前生效的下载根目录。
  ///
  /// 规则：
  /// 1. 用户设置了 `download_path` 且该目录存在 → 用它（并在末尾补
  ///    [subDirName] 子目录，与默认布局保持一致）；
  /// 2. 否则回退到应用文档目录下的 `downloads/`。
  ///
  /// 之所以回退而不是报错：Android 上用户手动选的目录可能随后被系统
  /// 回收或权限被撤，此时应退回沙箱内路径而不是让下载整体失败。
  static Future<Directory> resolve() async {
    final custom = await _readCustomPath();
    if (custom != null && custom.isNotEmpty) {
      final dir = Directory('$custom${Platform.pathSeparator}$subDirName');
      if (await dir.exists()) {
        return dir;
      }
      // 目录不存在 —— 尝试创建（用户可能刚选完还没建过 downloads 子目录）
      try {
        await dir.create(recursive: true);
        return dir;
      } catch (_) {
        // 创建失败 → 回退到沙箱路径
      }
    }
    final appDir = await getApplicationDocumentsDirectory();
    final dir = Directory('${appDir.path}/$subDirName');
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// 读取用户设置的下载路径（`null` 表示未设置或读取失败）。
  static Future<String?> _readCustomPath() async {
    try {
      return await SettingsStorageHolder.instance.getDownloadPath();
    } catch (_) {
      // SettingsStorage 未初始化（测试场景）→ 视为未设置
      return null;
    }
  }
}
