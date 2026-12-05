import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/krds_theme.dart';
import 'ask_church_api.dart';

/// 화면에 쌓이는 메시지. 대화는 메모리에만 두고 기기에 저장하지 않는다.
class _Msg {
  _Msg.user(this.text)
      : role = 'user',
        isError = false;
  _Msg.assistant(this.text)
      : role = 'assistant',
        isError = false;
  _Msg.error(this.text)
      : role = 'error',
        isError = true;

  final String role;
  final String text;
  final bool isError;

  /// 답을 받지 못한 질문 — 다음 요청의 history에서 뺀다.
  bool failed = false;
}

/// "교회에 물어보기" — 로그인 없이 쓰는 공개 AI 챗봇(웹·앱 공통, 경로 `/ask`).
///
/// 서버(`POST /api/v1/ai-admin/chat`)가 교회 기본 정보로 답한다. 대화 내용은
/// 이 화면의 메모리에만 있고 화면을 벗어나면 사라진다(로컬 저장 없음).
class AskChurchScreen extends ConsumerStatefulWidget {
  const AskChurchScreen({super.key});

  /// 입력 아래 안내 문구(테스트에서도 사용).
  static const notice = 'AI가 교회 기본 정보로 답합니다. 정확하지 않을 수 있어요. '
      '대화 내용은 저장되지 않습니다.';

  static const waitingText = '답변을 준비하고 있어요';

  static const starters = [
    '예배 시간이 언제예요?',
    '교회 위치가 어디예요?',
    '처음 가면 어떻게 하나요?',
  ];

  /// 429 대기 시간 문구("약 N초"/"약 N분"/"약 N시간"). 올림 처리, 최소 1초.
  static String waitText(Duration d) {
    final secs = d.inSeconds < 1 ? 1 : d.inSeconds;
    if (secs < 60) return '약 $secs초';
    if (secs < 3600) return '약 ${(secs / 60).ceil()}분';
    return '약 ${(secs / 3600).ceil()}시간';
  }

  @override
  ConsumerState<AskChurchScreen> createState() => _AskChurchScreenState();
}

class _AskChurchScreenState extends ConsumerState<AskChurchScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();
  final _messages = <_Msg>[];
  bool _waiting = false;

  /// 본문 글자 크기(PRD NFR-08: 본문 18px).
  static const _bodySize = 18.0;

  @override
  void initState() {
    super.initState();
    _input.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool get _canSend => !_waiting && _input.text.trim().isNotEmpty;

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _input.text).trim();
    if (_waiting || text.isEmpty) return;
    final message = text.length > AskChurchApi.maxMessageLength
        ? text.substring(0, AskChurchApi.maxMessageLength)
        : text;

    // 성공한 대화만 history로 보낸다(오류 안내·실패한 질문 제외).
    final history = [
      for (final m in _messages)
        if (!m.isError && !m.failed) AskTurn(role: m.role, content: m.text),
    ];
    final userMsg = _Msg.user(message);
    setState(() {
      _messages.add(userMsg);
      _waiting = true;
      if (preset == null) _input.clear();
    });
    _scrollToEnd();

    try {
      final reply = await ref.read(askChurchApiProvider).ask(message, history);
      if (!mounted) return;
      setState(() => _messages.add(_Msg.assistant(reply)));
    } on AskChurchException catch (e) {
      if (!mounted) return;
      setState(() {
        userMsg.failed = true;
        _messages.add(_Msg.error(_errorText(e)));
      });
    } finally {
      if (mounted) setState(() => _waiting = false);
    }
    _scrollToEnd();
  }

  String _errorText(AskChurchException e) {
    switch (e.kind) {
      case AskFailure.rateLimited:
        final wait = e.retryAfter;
        if (wait != null) {
          return '질문이 너무 많아요. ${AskChurchScreen.waitText(wait)} 뒤 다시 시도해 주세요.';
        }
        return e.detail ?? '질문이 너무 많아요. 잠시 후 다시 물어봐 주세요.';
      case AskFailure.unavailable:
        return e.detail ?? '지금은 답변을 드릴 수 없어요. 잠시 후 다시 시도해 주세요.';
      case AskFailure.invalid:
        return '질문은 1~${AskChurchApi.maxMessageLength}자로 입력해 주세요.';
      case AskFailure.timeout:
        return '답변이 너무 오래 걸리고 있어요. 잠시 후 다시 시도해 주세요.';
      case AskFailure.network:
        return '연결에 문제가 있어요. 인터넷 연결을 확인하고 다시 시도해 주세요.';
    }
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  void _reset() {
    setState(() {
      _messages.clear();
      _input.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 랜딩 딥링크로 바로 들어오면 뒤로 갈 곳이 없다 — 첫 화면으로 가는 버튼을 둔다.
    final canPop = Navigator.of(context).canPop();
    return Scaffold(
      appBar: AppBar(
        leading: canPop
            ? null
            : IconButton(
                icon: const Icon(Icons.home_outlined),
                tooltip: '첫 화면으로',
                onPressed: () => GoRouter.maybeOf(context)?.go('/'),
              ),
        title: const Text('교회에 물어보기'),
        actions: [
          if (_messages.isNotEmpty && !_waiting)
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: '새 대화',
              onPressed: _reset,
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _messages.isEmpty
                  ? _Intro(onPick: _send, enabled: !_waiting)
                  : ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
                      itemCount: _messages.length + (_waiting ? 1 : 0),
                      itemBuilder: (context, i) {
                        if (i == _messages.length) return const _TypingBubble();
                        return _Bubble(msg: _messages[i]);
                      },
                    ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Semantics(
                      label: '질문 입력',
                      child: TextField(
                        controller: _input,
                        focusNode: _focus,
                        maxLength: AskChurchApi.maxMessageLength,
                        minLines: 1,
                        maxLines: 4,
                        textInputAction: TextInputAction.send,
                        style: const TextStyle(fontSize: _bodySize),
                        decoration: const InputDecoration(
                          hintText: '궁금한 점을 적어 주세요',
                        ),
                        onSubmitted: (_) => _send(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: IconButton.filled(
                      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                      icon: const Icon(Icons.send),
                      tooltip: '보내기',
                      onPressed: _canSend ? () => _send() : null,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                AskChurchScreen.notice,
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 첫 화면 — 안내와 예시 질문 칩.
class _Intro extends StatelessWidget {
  const _Intro({required this.onPick, required this.enabled});

  final void Function(String) onPick;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Icon(Icons.chat_bubble_outline, size: 48, color: theme.colorScheme.primary),
        const SizedBox(height: 12),
        Text('무엇이든 물어보세요',
            style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        Text(
          '예배 시간, 오시는 길, 처음 오시는 분 안내 등\n주의나라교회에 대해 궁금한 점을 알려 드려요.',
          style: theme.textTheme.bodyMedium?.copyWith(
            fontSize: _AskChurchScreenState._bodySize,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final q in AskChurchScreen.starters)
              Semantics(
                button: true,
                label: '예시 질문: $q',
                excludeSemantics: true,
                child: ActionChip(
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  label: Text(q, style: const TextStyle(fontSize: 17)),
                  onPressed: enabled ? () => onPick(q) : null,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// 말풍선 — 질문(오른쪽)·답변(왼쪽)·오류 안내(왼쪽, 경고색).
class _Bubble extends StatelessWidget {
  const _Bubble({required this.msg});

  final _Msg msg;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final mine = msg.role == 'user';
    final Color bg;
    final Color fg;
    if (msg.isError) {
      bg = dark ? Krds.darkMuted : Krds.dangerSubtle;
      fg = dark ? Krds.darkFg : Krds.text;
    } else if (mine) {
      bg = dark ? Krds.chatBubbleMineDark : Krds.chatBubbleMine;
      fg = dark ? Krds.darkFg : Krds.text;
    } else {
      bg = dark ? Krds.chatBubbleBotDark : Krds.chatBubbleBot;
      fg = dark ? Krds.darkFg : Krds.text;
    }
    final who = msg.isError ? '안내' : (mine ? '내 질문' : '답변');

    return Semantics(
      label: '$who: ${msg.text}',
      liveRegion: !mine,
      excludeSemantics: true,
      child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.8,
          ),
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(Krds.rCard * 2),
            border: Border.all(
              color: msg.isError
                  ? Krds.danger
                  : (dark ? Krds.darkBorder : Krds.chatBubbleBorder),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (msg.isError) ...[
                const Padding(
                  padding: EdgeInsets.only(top: 3, right: 6),
                  child: Icon(Icons.error_outline, size: 20, color: Krds.danger),
                ),
              ],
              Flexible(
                child: SelectableText(
                  msg.text,
                  style: TextStyle(
                    fontSize: _AskChurchScreenState._bodySize,
                    height: 1.5,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 답변 대기 표시.
class _TypingBubble extends StatelessWidget {
  const _TypingBubble();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return Semantics(
      label: AskChurchScreen.waitingText,
      liveRegion: true,
      excludeSemantics: true,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: dark ? Krds.chatBubbleBotDark : Krds.chatBubbleBot,
            borderRadius: BorderRadius.circular(Krds.rCard * 2),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: theme.colorScheme.primary,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '${AskChurchScreen.waitingText}…',
                style: TextStyle(
                  fontSize: _AskChurchScreenState._bodySize,
                  color: dark ? Krds.darkFg : Krds.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
