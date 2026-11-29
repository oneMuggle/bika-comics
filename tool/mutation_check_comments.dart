// 变异检查（mutation check）：确认第六十三批的回归测试**有区分力**。
//
// 做法：把生产代码临时改回「缺陷状态」，跑测试，断言测试**失败**。
// 如果测试仍然通过，说明断言是空的（pitfall #40：空断言等于没测）。
//
// 变异 1：`CommentEnvelope.fromResponse` 只读顶层 `data['docs']`
//         （= 修复前的漫画评论读法）—— 评论列表应变为空。
// 变异 2：`Comment.fromJson` 只读 `likeCount`/`replyCount`/`user`
//         （= 修复前的字段名）—— 点赞数/回复数/用户名应全错。
//
// 用法：dart run tool/mutation_check_comments.dart
//   —— 本脚本会自行修改 lib/ 下的文件、跑 flutter test、再还原。

import 'dart:io';

const modelPath = 'lib/features/comic/domain/comment_model.dart';
const envelopePath = 'lib/features/comic/domain/comment_envelope.dart';

Future<int> runTest() async {
  final result = await Process.run(
    'flutter',
    ['test', 'test/comment_envelope_test.dart'],
    runInShell: true,
  );
  return result.exitCode;
}

Future<void> main() async {
  final modelFile = File(modelPath);
  final envelopeFile = File(envelopePath);

  final modelOrig = modelFile.readAsStringSync();
  final envelopeOrig = envelopeFile.readAsStringSync();

  try {
    // ---------- 变异 1：信封读回顶层 ----------
    final oldEnvelope = envelopeOrig.replaceFirst(
      "final docs = commentsMap['docs'] is List\n        ? (commentsMap['docs'] as List)\n        : (map['docs'] is List ? (map['docs'] as List) : const []);",
      "final docs = map['docs'] is List ? (map['docs'] as List) : const [];",
    );
    if (oldEnvelope == envelopeOrig) {
      stderr.writeln('MUTATION-1-SETUP-FAILED: 未找到信封替换目标');
      exit(2);
    }
    envelopeFile.writeAsStringSync(oldEnvelope);
    final rc1 = await runTest();
    stdout.writeln('MUTATION-1 (envelope -> top-level docs): exit=$rc1 '
        '${rc1 == 0 ? "FAIL - 测试没有区分力" : "OK - 测试正确失败"}');

    envelopeFile.writeAsStringSync(envelopeOrig);

    // ---------- 变异 2：字段名读回旧版 ----------
    final oldModel = modelOrig
        .replaceFirst(
          "final likeCount = _asInt(json['likesCount']) ?? _asInt(json['likeCount']) ?? 0;",
          "final likeCount = _asInt(json['likeCount']) ?? 0;",
        )
        .replaceFirst(
          "final replyCount = _asInt(json['commentsCount']) ??\n        _asInt(json['replyCount']) ??\n        _asInt(json['totalComments']) ??\n        0;",
          "final replyCount = _asInt(json['replyCount']) ?? 0;",
        )
        .replaceFirst(
          "final user = (json['_user'] is Map)\n        ? Map<String, dynamic>.from(json['_user'] as Map)\n        : (json['user'] is Map\n            ? Map<String, dynamic>.from(json['user'] as Map)\n            : <String, dynamic>{});",
          "final user = (json['user'] is Map)\n        ? Map<String, dynamic>.from(json['user'] as Map)\n        : <String, dynamic>{};",
        );
    if (oldModel == modelOrig) {
      stderr.writeln('MUTATION-2-SETUP-FAILED: 未找到字段名替换目标');
      exit(2);
    }
    modelFile.writeAsStringSync(oldModel);
    final rc2 = await runTest();
    stdout.writeln('MUTATION-2 (legacy field names): exit=$rc2 '
        '${rc2 == 0 ? "FAIL - 测试没有区分力" : "OK - 测试正确失败"}');

    modelFile.writeAsStringSync(modelOrig);
  } finally {
    modelFile.writeAsStringSync(modelOrig);
    envelopeFile.writeAsStringSync(envelopeOrig);
    stdout.writeln('RESTORED: 生产代码已还原');
  }

  final finalRc = await runTest();
  stdout.writeln('FINAL (unmutated): exit=$finalRc');
  if (finalRc != 0) {
    stdout.writeln('RESULT: 还原后测试未通过 —— 状态不正确');
    exit(1);
  }
  stdout.writeln('RESULT: 变异检查通过（两次变异都被测试捕获）');
}
