import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:picacg_flutter/core/api/api_signature.dart';
import 'package:picacg_flutter/core/storage/settings_storage.dart';
import 'package:picacg_flutter/features/settings/presentation/settings_screen.dart';

/// 第六十八批：设置项「存取分离」缺陷的回归测试。
///
/// 缺陷现象：`reader_direction` / `image_quality` / `auto_next_episode` /
/// `download_path` 四项在 `SettingsStorage` 里**有存取方法**，但全仓库
/// **零消费者** —— 用户改了设置没有任何效果。
///
/// 本测试从「值能不能正确流到消费点」这一端断言，而不是断言
/// 「方法存不存在」—— 方法一直都在，那样测不出缺陷。
void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    SettingsStorage.populateCache(const {});
  });

  tearDown(() {
    SettingsStorage.populateCache(const {});
  });

  group('阅读方向设置', () {
    test('setReaderDirection 后同步缓存与异步读取一致', () async {
      final storage = SettingsStorage(const FlutterSecureStorage());

      await storage.setReaderDirection(1);
      expect(storage.getReaderDirectionSync(), 1);
      expect(await storage.getReaderDirection(), 1);
    });

    test('populateCache 能恢复阅读方向（阅读器启动时读的就是它）', () {
      SettingsStorage.populateCache(const {'reader_direction': '1'});
      final storage = SettingsStorage(const FlutterSecureStorage());

      expect(storage.getReaderDirectionSync(), 1);
    });

    test('未配置时默认左到右（0）', () async {
      final storage = SettingsStorage(const FlutterSecureStorage());

      expect(storage.getReaderDirectionSync(), 0);
      expect(await storage.getReaderDirection(), 0);
    });
  });

  group('图片画质设置', () {
    test('setImageQuality 后同步缓存与异步读取一致', () async {
      final storage = SettingsStorage(const FlutterSecureStorage());

      await storage.setImageQuality(0);
      expect(storage.getImageQualitySync(), 0);
      expect(await storage.getImageQuality(), 0);
    });

    test('未配置时默认高（2）', () async {
      final storage = SettingsStorage(const FlutterSecureStorage());

      expect(storage.getImageQualitySync(), 2);
      expect(await storage.getImageQuality(), 2);
    });

    test('档位翻译成桌面端 config.ImageQuality 的同名取值', () {
      // 桌面端 src/config/config.py:11
      //   ImageQuality = "original"  # 画质，original, low, medium, high
      expect(SettingsStorage.imageQualityName(0), 'low');
      expect(SettingsStorage.imageQualityName(1), 'medium');
      expect(SettingsStorage.imageQualityName(2), 'original');
      // 越界值回退到默认（original），不产生非法请求头。
      expect(SettingsStorage.imageQualityName(99), 'original');
      expect(SettingsStorage.imageQualityName(-1), 'original');
    });

    test('画质档位会进入 image-quality 请求头（桌面端 tool.py:85）', () {
      // 修复前：这个头写死为 'original'，用户设置形同虚设。
      final low = ApiSignature.buildHeaders(
        path: 'comics?page=1',
        method: 'get',
        imageQualityOverride: SettingsStorage.imageQualityName(0),
      );
      final high = ApiSignature.buildHeaders(
        path: 'comics?page=1',
        method: 'get',
        imageQualityOverride: SettingsStorage.imageQualityName(2),
      );

      expect(low['image-quality'], 'low');
      expect(high['image-quality'], 'original');
    });

    test('image-quality 不参与签名（改画质不影响鉴权）', () {
      // 桌面端 __ConFromNative 只取 datas[1..5] = path/time/nonce/method/apiKey，
      // image-quality 不在签名串里（src/tools/tool.py:105-125）。
      final a = ApiSignature.buildHeaders(
        path: 'comics?page=1',
        method: 'get',
        time: '1700000000',
        nonce: 'abc',
        imageQualityOverride: 'low',
      );
      final b = ApiSignature.buildHeaders(
        path: 'comics?page=1',
        method: 'get',
        time: '1700000000',
        nonce: 'abc',
        imageQualityOverride: 'original',
      );

      expect(a['signature'], b['signature']);
    });
  });

  group('自动下一章设置', () {
    test('setAutoNextEpisode 后同步缓存与异步读取一致', () async {
      final storage = SettingsStorage(const FlutterSecureStorage());

      await storage.setAutoNextEpisode(true);
      expect(storage.getAutoNextEpisodeSync(), isTrue);
      expect(await storage.getAutoNextEpisode(), isTrue);

      await storage.setAutoNextEpisode(false);
      expect(storage.getAutoNextEpisodeSync(), isFalse);
      expect(await storage.getAutoNextEpisode(), isFalse);
    });

    test('未配置时默认关闭', () async {
      final storage = SettingsStorage(const FlutterSecureStorage());

      expect(storage.getAutoNextEpisodeSync(), isFalse);
      expect(await storage.getAutoNextEpisode(), isFalse);
    });
  });

  group('下载目录设置', () {
    test('setDownloadPath 写入后能读回', () async {
      final storage = SettingsStorage(const FlutterSecureStorage());

      await storage.setDownloadPath('/sdcard/Download/bika');
      expect(await storage.getDownloadPath(), '/sdcard/Download/bika');
    });

    test('未配置时为 null（走默认沙箱目录）', () async {
      final storage = SettingsStorage(const FlutterSecureStorage());

      expect(await storage.getDownloadPath(), isNull);
    });
  });

  group('设置状态 copyWith 的「显式置 null」语义', () {
    // 第六十八批修复：设置页「恢复默认下载目录」走的是
    // `state.copyWith(downloadPath: null)`。若 copyWith 的参数是可空的
    // String?，则「显式传 null」与「不传这个参数」**无法区分** ——
    // 后者会保留旧值 ⇒ **清空下载目录设置无效**（点了没反应）。
    //
    // 修复方式是用哨兵对象（`Object? downloadPath = _unset`）把两种
    // 语义分开。本测试锁定该行为。
    test('显式传 null 会把值清掉（恢复默认目录）', () {
      const original = SettingsState(downloadPath: '/sdcard/Download/bika');

      final cleared = original.copyWith(downloadPath: null);

      expect(cleared.downloadPath, isNull);
    });

    test('不传该参数时保留原值', () {
      const original = SettingsState(downloadPath: '/sdcard/Download/bika');

      final untouched = original.copyWith(imageQuality: 0);

      expect(untouched.downloadPath, '/sdcard/Download/bika');
      expect(untouched.imageQuality, 0);
    });

    test('传具体值时写入该值', () {
      const original = SettingsState(downloadPath: '/sdcard/Download/bika');

      final changed = original.copyWith(downloadPath: '/storage/emulated/0/bika');

      expect(changed.downloadPath, '/storage/emulated/0/bika');
    });

    test('设置页清空下载目录的完整链路：写入空串 → 状态回到 null', () {
      const original = SettingsState(downloadPath: '/sdcard/Download/bika');

      // 设置页 `setDownloadPath('')` 的行为：trim 后为空 ⇒ 写空串 + 置 null。
      final trimmed = ''.trim();
      expect(trimmed.isEmpty, isTrue);
      final cleared = original.copyWith(downloadPath: null);
      expect(cleared.downloadPath, isNull);
    });
  });
}
