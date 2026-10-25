import 'package:flutter/material.dart';

import '../../core/widgets/avatar.dart';

/// 명함 카드 UI — 스캔 결과/미리보기에 공통으로 쓰는 표현 위젯.
class ProfileCardView extends StatelessWidget {
  const ProfileCardView({super.key, required this.card});

  /// {name, title, org, phone, email, intro, avatar_url}
  final Map<String, dynamic> card;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = card['name'] as String? ?? '사용자';
    final title = card['title'] as String?;
    final org = card['org'] as String?;
    final phone = card['phone'] as String?;
    final email = card['email'] as String?;
    final intro = card['intro'] as String?;
    final subtitle = [title, org].where((e) => e != null && e.isNotEmpty).join(' · ');

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(child: Avatar(name: name, radius: 36)),
            const SizedBox(height: 12),
            Center(
              child: Text(name,
                  style: Theme.of(context).textTheme.titleLarge,
                  textAlign: TextAlign.center),
            ),
            if (subtitle.isNotEmpty) ...[
              const SizedBox(height: 4),
              Center(
                child: Text(subtitle,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant),
                    textAlign: TextAlign.center),
              ),
            ],
            if (intro != null && intro.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(intro, textAlign: TextAlign.center),
            ],
            if (phone != null && phone.isNotEmpty)
              _row(Icons.phone_outlined, phone),
            if (email != null && email.isNotEmpty)
              _row(Icons.email_outlined, email),
          ],
        ),
      ),
    );
  }

  Widget _row(IconData icon, String text) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(children: [
          Icon(icon, size: 18),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ]),
      );
}

/// 딥링크/원문에서 QR 토큰을 추출. 지원: `https://.../u/{token}`, `?u={token}`, 또는 토큰 원문.
String? extractQrToken(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return null;
  Uri? uri;
  try {
    uri = Uri.parse(s);
  } catch (_) {
    uri = null;
  }
  if (uri != null) {
    // 쿼리 ?u=token 우선
    final q = uri.queryParameters['u'];
    if (q != null && q.isNotEmpty) return q;
    // 경로 /u/{token}
    final segs = uri.pathSegments;
    final i = segs.indexOf('u');
    if (i >= 0 && i + 1 < segs.length) return segs[i + 1];
  }
  // URL이 아니면 원문을 토큰으로 간주(공백/슬래시 없는 경우).
  if (!s.contains('/') && !s.contains(' ')) return s;
  return null;
}
