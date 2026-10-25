import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_controller.dart';

/// 이름 기반 결정적 색상 + 이니셜 아바타. 봇은 아이콘.
///
/// [avatarUrl]이 주어지면 업로드된 사진을 우선 표시한다(헤더 인증 바이트 로딩).
/// 로딩 중·실패·미등록(null/빈 응답)이면 이니셜/봇 아이콘으로 폴백한다.
class Avatar extends ConsumerWidget {
  const Avatar({
    super.key,
    required this.name,
    this.isBot = false,
    this.radius = 18,
    this.avatarUrl,
    this.emoji,
  });

  final String name;
  final bool isBot;
  final double radius;
  final String? avatarUrl;

  /// 비서(bot) 폴백용 이모지. 사진(avatarUrl)이 없을 때 generic 아이콘 대신 표시.
  final String? emoji;

  static const _palette = <MaterialColor>[
    Colors.red, Colors.pink, Colors.purple, Colors.deepPurple, Colors.indigo,
    Colors.blue, Colors.cyan, Colors.teal, Colors.green, Colors.orange, Colors.brown,
  ];

  Widget _fallback(BuildContext context) {
    if (isBot) {
      final scheme = Theme.of(context).colorScheme;
      // 비서 이모지가 있으면 generic 아이콘 대신 이모지를 노출(IMP-51).
      if (emoji != null && emoji!.isNotEmpty) {
        return CircleAvatar(
          radius: radius,
          backgroundColor: scheme.tertiaryContainer,
          child: Text(emoji!, style: TextStyle(fontSize: radius)),
        );
      }
      return CircleAvatar(
        radius: radius,
        backgroundColor: scheme.tertiaryContainer,
        child: Icon(Icons.assistant, size: radius, color: scheme.onTertiaryContainer),
      );
    }
    final key = name.isEmpty ? 0 : name.codeUnits.fold<int>(0, (a, b) => a + b);
    final color = _palette[key % _palette.length];
    final initial = name.isEmpty ? '?' : name.characters.first.toUpperCase();
    return CircleAvatar(
      radius: radius,
      backgroundColor: color.shade400,
      child: Text(initial,
          style: TextStyle(color: Colors.white, fontSize: radius * 0.85, fontWeight: FontWeight.w600)),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = avatarUrl;
    if (url != null && url.isNotEmpty) {
      final photo = ref.watch(userPhotoProvider(url));
      return photo.maybeWhen(
        data: (bytes) => (bytes != null && bytes.isNotEmpty)
            ? CircleAvatar(radius: radius, backgroundImage: MemoryImage(bytes))
            : _fallback(context),
        orElse: () => _fallback(context),
      );
    }
    return _fallback(context);
  }
}
