import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// "교회에 물어보기" 진입 경로(공개 — 로그인 없이 웹·앱 모두 진입).
/// 정적 랜딩이 `https://<앱 도메인>/ask`로 직접 링크한다.
const askChurchPath = '/ask';

/// 공개 홈·교인 홈에 두는 작은 진입 카드.
class AskChurchEntryCard extends StatelessWidget {
  const AskChurchEntryCard({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: ListTile(
        minTileHeight: 64,
        leading: Icon(Icons.chat_bubble_outline, color: theme.colorScheme.primary),
        title: const Text('궁금한 점 물어보기'),
        subtitle: const Text('예배 시간 · 오시는 길 · 처음 오시는 분 안내'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.push(askChurchPath),
      ),
    );
  }
}
