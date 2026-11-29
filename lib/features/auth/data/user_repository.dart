import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../shared/constants/api_constants.dart';
import '../../comic/domain/comment_envelope.dart';
import '../../comic/domain/comment_model.dart';

/// 用户个人中心相关 API
class UserRepository {
  final Dio _api = ApiClient.instance;

  /// 获取"我的评论"列表 (GET /users/my-comments?page=N)
  ///
  /// 第六十三批：信封与其他评论端点一致（嵌套 `data['comments']['docs']`）。
  /// 桌面端 `MyCommentView`（`my_comment_view.py:8`）用的是**同一个**
  /// `CommentWidget` 与同一个 `GetCommnetBack`，因此走的是同一套信封解析。
  /// 此前本方法读顶层 `data['docs']`，我的评论列表因此恒为空。
  ///
  /// ## `_user` 注入（桌面端 `comment_widget.py:181`）
  ///
  /// ```python
  /// if self.reqGetComment == req.GetUserCommentReq:
  ///     info["_user"] = User().userInfo
  /// ```
  ///
  /// 「我的评论」端点返回的 doc **不带 `_user` 字段** —— 它描述的
  /// 全是当前登录用户自己的评论，所以服务端认为没有必要重复返回用户信息。
  /// 桌面端因此在客户端**就地补上** `User().userInfo`（来自
  /// `users/profile`），渲染时才有名字/头像/等级。
  ///
  /// 移动端此前没有这一步 —— 我的评论列表即使解析成功，
  /// 用户名也会恒为「匿名」、头像恒为空。
  ///
  /// [currentUser] 由调用方（Provider 层）从 `authStateProvider` 传入，
  /// 因为 Repository 本身拿不到 Riverpod 的登录态。
  Future<List<Comment>> getMyComments({
    int page = 1,
    Map<String, dynamic>? currentUser,
  }) async {
    final response = await _api.get(
      ApiEndpoints.myComments,
      queryParameters: {'page': page},
    );
    final envelope = CommentEnvelope.fromResponse(
      response.data is Map
          ? Map<String, dynamic>.from(response.data as Map)
          : <String, dynamic>{},
    );

    if (currentUser == null || currentUser.isEmpty) {
      return envelope.comments;
    }

    // 桌面端：把 `User().userInfo` 塞进每一条 doc 的 `_user` 键。
    // 这里在**解析之前**注入，让 `Comment.fromJson` 的 `_user` 优先级分支
    // 自然生效 —— 与桌面端 `info["_user"] = ...` 的语义完全一致。
    final patched = envelope.comments.map((c) {
      return c.copyWithUser(currentUser);
    }).toList();

    return patched;
  }
}

final userRepositoryProvider = Provider<UserRepository>((ref) {
  return UserRepository();
});
