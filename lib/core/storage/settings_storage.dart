import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../utils/proxy_selector.dart';

// Settings Storage Keys
const _keyApiBaseUrl = 'api_base_url';
const _keyProxyConfig = 'proxy_config';
const _keyThemeMode = 'theme_mode';
const _keyReaderDirection = 'reader_direction';
const _keyImageQuality = 'image_quality';
const _keyAutoNextEpisode = 'auto_next_episode';
const _keyDownloadPath = 'download_path';
const _keyForbidWords = 'forbid_words';
const _keyForbidTitle = 'forbid_title';
const _keyForbidTag = 'forbid_tag';
const _keyForbidCategory = 'forbid_category';
const _keyChatSendAction = 'chat_send_action';
const _keyAutoSign = 'auto_sign'; // 第二十四批：登录后自动签到（桌面 Setting.AutoSign，默认 true）

/// 设置存储（非敏感设置）
class SettingsStorage {
  // We share the same secure storage for convenience
  final FlutterSecureStorage _storage;

  SettingsStorage(this._storage);

  // ================== API Base URL ==================

  String? getApiBaseUrlSync() => _syncRead(_keyApiBaseUrl);

  Future<String?> getApiBaseUrl() => _storage.read(key: _keyApiBaseUrl);

  /// 同时写入持久化存储和同步缓存。
  ///
  /// 第六十批：此前 `setApiBaseUrl` 只写持久化存储，不更新 [_cache]。
  /// 而 `ApiClient.resolveBaseUrl()` 读的是**同步缓存**
  /// （`getApiBaseUrlSync()`），因此用户在设置页改完 API 地址后，
  /// 该地址要等到下次冷启动 `populateCache()` 才会生效 —— 与
  /// `setAutoSign` 的既有写法不一致。代理配置同理（见 [setProxyConfig]）。
  Future<void> setApiBaseUrl(String url) async {
    _cache[_keyApiBaseUrl] = url;
    await _storage.write(key: _keyApiBaseUrl, value: url);
  }

  // ================== Proxy Config ==================

  ProxyConfig? getProxyConfigSync() {
    final json = _syncRead(_keyProxyConfig);
    if (json == null) return null;
    return ProxyConfig.fromJson(jsonDecode(json));
  }

  Future<ProxyConfig?> getProxyConfig() async {
    final json = await _storage.read(key: _keyProxyConfig);
    if (json == null) return null;
    return ProxyConfig.fromJson(jsonDecode(json));
  }

  /// 同时写入持久化存储和同步缓存。
  ///
  /// 第六十批：此前只写持久化存储，而 `ApiClient.resolveProxyConfig()`
  /// 读的是**同步缓存**（`getProxyConfigSync()`）。结果是：用户在设置页
  /// 打开代理后，代理对请求**完全无效**，直到下次冷启动 `populateCache()`
  /// 才生效。代理开关"必须重启 App 才生效"正是本批要修的核心缺陷。
  Future<void> setProxyConfig(ProxyConfig config) async {
    final encoded = jsonEncode(config.toJson());
    _cache[_keyProxyConfig] = encoded;
    await _storage.write(key: _keyProxyConfig, value: encoded);
  }

  /// 清除代理配置（同时清掉同步缓存）。
  Future<void> clearProxyConfig() async {
    _cache.remove(_keyProxyConfig);
    await _storage.delete(key: _keyProxyConfig);
  }

  // ================== Theme ==================

  ThemeMode getThemeModeSync() {
    final value = _syncRead(_keyThemeMode);
    return _parseThemeMode(value);
  }

  Future<ThemeMode> getThemeMode() async {
    final value = await _storage.read(key: _keyThemeMode);
    return _parseThemeMode(value);
  }

  Future<void> setThemeMode(ThemeMode mode) {
    return _storage.write(key: _keyThemeMode, value: mode.name);
  }

  ThemeMode _parseThemeMode(String? value) {
    switch (value) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  // ================== Reader Settings ==================

  /// 阅读方向：0=左到右，1=右到左
  ///
  /// 第六十八批：此前本项只有「存取」没有「消费」——
  /// `getReaderDirection()` / `getReaderDirectionSync()` 全仓库**零调用**，
  /// 设置页也没有对应入口。桌面端 `Setting.LookReadMode`
  /// （`src/config/setting.py:154`）在 `src/view/read/read_view.py:57`
  /// 被 `self.stripModel = ReadMode(Setting.LookReadMode.value)` 读取，
  /// 决定阅读方向。本次把它接到阅读器上（见 `ReaderDirection` 域枚举）。
  ///
  /// 第六十八批修复：**去掉了「2=从上到下」**。移动端没有单页的
  /// 垂直翻页模式（垂直滚动由条状模式承担），保留 2 会让用户选到一个
  /// 与「左到右」效果完全相同的选项。
  int getReaderDirectionSync() {
    final v = _syncRead(_keyReaderDirection);
    return int.tryParse(v ?? '0') ?? 0;
  }

  Future<int> getReaderDirection() async {
    final v = await _storage.read(key: _keyReaderDirection);
    return int.tryParse(v ?? '0') ?? 0;
  }

  /// 同时写入持久化存储和同步缓存。
  ///
  /// 第六十八批修复：此前只写持久化存储，而 `getReaderDirectionSync()`
  /// 读的是**同步缓存**（`_cache`）—— 与 `setApiBaseUrl` / `setProxyConfig`
  /// / `setAutoSign` 的既有写法不一致。同步缓存不更新的后果是：设置页
  /// 改完阅读方向后，**要等到下次冷启动 `populateCache()` 才会生效**。
  Future<void> setReaderDirection(int direction) async {
    _cache[_keyReaderDirection] = direction.toString();
    await _storage.write(key: _keyReaderDirection, value: direction.toString());
  }

  /// 图片质量：0=低，1=中，2=高
  ///
  /// 第六十八批：此前同样是「存取分离」——`getImageQuality*()` 零调用。
  /// 桌面端 `config.ImageQuality`（`src/config/config.py:11`，取值
  /// `original / low / medium / high`）会进入 **`image-quality` 请求头**
  /// （`src/tools/tool.py:85`），直接决定服务端返回的图片分辨率。
  /// 移动端此前把该头写死为 `'original'`
  /// （`lib/core/api/api_signature.dart:57`），用户设置形同虚设。
  /// 现由 [imageQualityName] 转换为桌面端同名的字符串取值。
  int getImageQualitySync() {
    final v = _syncRead(_keyImageQuality);
    return int.tryParse(v ?? '2') ?? 2;
  }

  Future<int> getImageQuality() async {
    final v = await _storage.read(key: _keyImageQuality);
    return int.tryParse(v ?? '2') ?? 2;
  }

  /// 同时写入持久化存储和同步缓存。
  ///
  /// 第六十八批修复：本项的**唯一消费者**是
  /// `ApiClient._resolveImageQuality()` → `getImageQualitySync()`
  /// （`lib/core/api/api_client.dart:185`），它读的是**同步缓存**。
  /// 此前 `setImageQuality` 只写持久化存储，导致用户改了画质后
  /// `image-quality` 请求头**要等冷启动才更新** —— 与
  /// `setApiBaseUrl` / `setProxyConfig` 同一类缺陷（第六十批修过一遍）。
  Future<void> setImageQuality(int quality) async {
    _cache[_keyImageQuality] = quality.toString();
    await _storage.write(key: _keyImageQuality, value: quality.toString());
  }

  /// 把内部 0/1/2 画质档位翻译成桌面端 `config.ImageQuality` 的字符串取值。
  ///
  /// 桌面端 `src/config/config.py:11`：
  ///   `ImageQuality = "original"  # 画质，original, low, medium, high`
  ///
  /// 移动端的 0=低 / 1=中 / 2=高 对应 `low` / `medium` / `original`
  /// （`original` = 原图，等价于桌面端默认值，也是移动端默认值 2）。
  static String imageQualityName(int quality) {
    switch (quality) {
      case 0:
        return 'low';
      case 1:
        return 'medium';
      default:
        return 'original';
    }
  }

  /// 自动加载下一章节
  ///
  /// 第六十八批：此前 `getAutoNextEpisode*()` 零调用。
  /// 桌面端 `src/view/read/read_tool.py:203` 在翻到最后一页时
  /// `self.OpenNextEps()` 自动跳到下一章（提示语 `Str.AutoSkipNext`）。
  /// 现接到阅读器：读到最后一张图时自动切到下一章。
  bool getAutoNextEpisodeSync() {
    final v = _syncRead(_keyAutoNextEpisode);
    return v == 'true';
  }

  Future<bool> getAutoNextEpisode() async {
    final v = await _storage.read(key: _keyAutoNextEpisode);
    return v == 'true';
  }

  /// 同时写入持久化存储和同步缓存。
  ///
  /// 第六十八批修复：此前只写持久化存储，而 `getAutoNextEpisodeSync()`
  /// 读的是同步缓存 —— 同 `setReaderDirection` / `setImageQuality`。
  Future<void> setAutoNextEpisode(bool value) async {
    _cache[_keyAutoNextEpisode] = value.toString();
    await _storage.write(key: _keyAutoNextEpisode, value: value.toString());
  }

  // ================== Download ==================

  Future<String?> getDownloadPath() => _storage.read(key: _keyDownloadPath);

  /// 同时写入持久化存储和同步缓存。
  ///
  /// 第六十八批修复：此前只写持久化存储。`getDownloadPath()` 是异步读
  /// 持久化存储的（无 Sync 版本），所以这条主要是**保持与其它 setter
  /// 的写法一致**，避免下一个读者以为写缓存是多余动作。
  Future<void> setDownloadPath(String path) async {
    _cache[_keyDownloadPath] = path;
    await _storage.write(key: _keyDownloadPath, value: path);
  }

  // ================== 搜索屏蔽词 (P2 - 2026-06-06) ==================

  /// 屏蔽词列表（JSON 编码的字符串数组）
  /// 对应桌面端 Setting.ForbidWords / Setting.AddForbidWords
  Future<List<String>> getForbidWords() async {
    final json = await _storage.read(key: _keyForbidWords);
    if (json == null || json.isEmpty) return <String>[];
    try {
      final list = jsonDecode(json) as List;
      return list.map((e) => e.toString()).toList();
    } catch (_) {
      return <String>[];
    }
  }

  Future<void> setForbidWords(List<String> words) =>
      _storage.write(key: _keyForbidWords, value: jsonEncode(words));

  /// 是否按标题屏蔽
  Future<bool> getIsForbidTitle() async {
    final v = await _storage.read(key: _keyForbidTitle);
    return v == 'true';
  }

  Future<void> setIsForbidTitle(bool value) =>
      _storage.write(key: _keyForbidTitle, value: value.toString());

  /// 是否按 Tag 屏蔽
  Future<bool> getIsForbidTag() async {
    final v = await _storage.read(key: _keyForbidTag);
    return v == 'true';
  }

  Future<void> setIsForbidTag(bool value) =>
      _storage.write(key: _keyForbidTag, value: value.toString());

  /// 是否按分类屏蔽
  Future<bool> getIsForbidCategory() async {
    final v = await _storage.read(key: _keyForbidCategory);
    return v == 'true';
  }

  Future<void> setIsForbidCategory(bool value) =>
      _storage.write(key: _keyForbidCategory, value: value.toString());

  // ================== 聊天室 (P2 - 2026-06-06) ==================

  /// 发送方式：0=Ctrl+Enter 发送，1=Enter 发送
  /// 对应桌面端 Setting.ChatSendAction
  Future<int> getChatSendAction() async {
    final v = await _storage.read(key: _keyChatSendAction);
    return int.tryParse(v ?? '0') ?? 0;
  }

  Future<void> setChatSendAction(int action) =>
      _storage.write(key: _keyChatSendAction, value: action.toString());

  // ================== 自动签到 (第二十四批 - 2026-07-15) ==================

  /// 登录成功后是否自动签到（POST /users/punch-in）
  /// 对应桌面端 Setting.AutoSign（config/setting.py 默认 1 = true）
  /// 默认值 true：与桌面端行为保持一致；用户首次启动即生效。
  bool getAutoSignSync() {
    final v = _syncRead(_keyAutoSign);
    // 缺失等价于首次启动 → 默认 true（与桌面默认一致）。
    if (v == null) return true;
    return v == 'true';
  }

  Future<bool> getAutoSign() async {
    final v = await _storage.read(key: _keyAutoSign);
    if (v == null) return true;
    return v == 'true';
  }

  /// 同时写入持久化存储和同步缓存（保持现有 `get*Sync()` 设计契约）。
  Future<void> setAutoSign(bool value) async {
    _cache[_keyAutoSign] = value.toString();
    await _storage.write(key: _keyAutoSign, value: value.toString());
  }

  // ================== Helpers ==================

  String? _syncRead(String key) {
    // Synchronous read from cached values map
    return _cache[key];
  }

  static final Map<String, String> _cache = {};

  static void populateCache(Map<String, String> values) {
    _cache.clear();
    _cache.addAll(values);
  }
}

/// SettingsStorage 全局访问器
class SettingsStorageHolder {
  static SettingsStorage? _instance;

  static SettingsStorage get instance {
    if (_instance == null) {
      throw StateError('SettingsStorage not initialized. Call main() first.');
    }
    return _instance!;
  }

  static set instance(SettingsStorage value) {
    _instance = value;
  }
}

/// SettingsStorage Riverpod Provider
final settingsStorageProvider = Provider<SettingsStorage>((ref) {
  const storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  return SettingsStorage(storage);
});
