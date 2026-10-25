import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';

/// 내 QR 토큰 + 딥링크 + 명함. {token, link, card}.
final myQrProvider =
    FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  return ref.read(apiClientProvider).get('/users/me/qr-token');
});

/// 내 명함만(편집 화면 초기값). {name,title,org,phone,email,intro,avatar_url}.
final myCardProvider =
    FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/users/me/card');
  return (res['card'] as Map).cast<String, dynamic>();
});
