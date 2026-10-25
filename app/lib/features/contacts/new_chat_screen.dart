import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import '../../core/widgets/avatar.dart';
import '../billing/billing_screen.dart';
import '../chat/chat_providers.dart';
import '../profile/block_providers.dart';

/// 새 채팅 — 연락처 목록 + 사용자 검색으로 1:1 DM 시작(카톡형). 그룹 만들기 진입.
final contactsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  final res = await ref.read(apiClientProvider).get('/contacts');
  return [for (final c in res['contacts'] as List) (c as Map).cast<String, dynamic>()];
});

class NewChatScreen extends ConsumerStatefulWidget {
  const NewChatScreen({super.key});

  @override
  ConsumerState<NewChatScreen> createState() => _NewChatScreenState();
}

class _NewChatScreenState extends ConsumerState<NewChatScreen> {
  final _search = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> _results = [];
  bool _searching = false;

  // 닉네임은 중복 가능 → 검색은 이메일 정확 매칭 전용.
  static bool _looksLikeEmail(String q) => q.contains('@') && q.length >= 3;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onQuery(String q) {
    _debounce?.cancel();
    if (!_looksLikeEmail(q.trim())) {
      setState(() => _results = []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () => _run(q.trim()));
  }

  Future<void> _run(String q) async {
    setState(() => _searching = true);
    try {
      final res =
          await ref.read(apiClientProvider).get('/users/search', query: {'q': q});
      setState(() => _results = [
            for (final u in res['users'] as List) (u as Map).cast<String, dynamic>()
          ]);
    } catch (_) {
      setState(() => _results = []);
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  /// 대화 시작 — 대화 승인제 분기.
  /// 서버가 status='connected'면 바로 채팅방으로, 'pending'이면 "요청 보냄" 안내.
  Future<void> _startDm(String userId, String name) async {
    try {
      final res =
          await ref.read(apiClientProvider).post('/contacts/$userId/dm', {});
      final status = res['status'] as String?;
      if (status == 'pending') {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.contactsDmRequestSent)),
        );
        return;
      }
      final convId = res['conversation_id'] as String;
      ref.read(conversationsProvider.notifier).refresh();
      if (!mounted) return;
      context.pushReplacement('/chat/$convId', extra: name);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.contactsStartDmFailed('$e'))));
      }
    }
  }

  /// 대화 요청 보내기(IMP-32) — 승인이 필요한 상대에게 짧은 자기소개(≤20자)를
  /// 함께 보낸다. 자기소개 입력 시트를 띄운 뒤 POST /dm-requests 로 전송.
  Future<void> _requestDmWithIntro(String userId, String name) async {
    final intro = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _IntroSheet(name: name),
    );
    if (intro == null) return; // 취소
    try {
      final res = await ref.read(apiClientProvider).post('/dm-requests', {
        'target_id': userId,
        if (intro.isNotEmpty) 'intro': intro,
      });
      final status = res['status'] as String?;
      if (!mounted) return;
      if (status == 'connected') {
        // 상대가 '모두 허용'이면 즉시 연결됨.
        final convId = res['conversation_id'] as String?;
        if (convId != null) {
          ref.read(conversationsProvider.notifier).refresh();
          context.pushReplacement('/chat/$convId', extra: name);
          return;
        }
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.contactsDmRequestSent)),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.contactsRequestFailed('$e'))));
      }
    }
  }

  Future<void> _addContact(String userId) async {
    try {
      await ref.read(apiClientProvider).post('/contacts', {'user_id': userId});
      ref.invalidate(contactsProvider);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.contactsAdded)));
      }
    } catch (_) {}
  }

  /// 나와의 채팅방(BL-40) — Family 이상에서만 이용 가능.
  /// 앱에서 먼저 플랜을 확인해 구독을 유도하고, 서버를 최종 게이트로 삼는다.
  Future<void> _openSelfChat() async {
    // 플랜 확인 — Family 미만이면 구독 안내.
    final sub = await ref.read(subscriptionProvider.future);
    final plan = (sub['canonical_plan'] as String?) ?? (sub['plan'] as String?);
    const locked = {null, 'free', 'single'};
    if (locked.contains(plan)) {
      if (!mounted) return;
      _promptUpgrade();
      return;
    }
    await _createAndOpenSelf();
  }

  void _promptUpgrade() {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(context.l10n.selfChatLocked),
      action: SnackBarAction(
        label: context.l10n.selfChatUpgrade,
        onPressed: () => context.push('/billing'),
      ),
    ));
  }

  Future<void> _createAndOpenSelf() async {
    try {
      final res = await ref.read(apiClientProvider).post('/conversations/self', {});
      final id = res['id'] as String;
      ref.read(conversationsProvider.notifier).refresh();
      if (!mounted) return;
      context.pushReplacement('/chat/$id', extra: context.l10n.selfChatTitle);
    } catch (e) {
      if (!mounted) return;
      // 서버가 최종 게이트 — 403이면 구독 안내, 그 외엔 일반 실패.
      // ApiClient는 ApiException(status, message)를 던지고 toString()에 상태코드를 포함한다.
      if (e.toString().contains('403')) {
        _promptUpgrade();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.selfChatOpenFailed('$e'))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final contacts = ref.watch(contactsProvider);
    final query = _search.text.trim();
    final searching = query.isNotEmpty;
    final isEmail = _looksLikeEmail(query);

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.chatListNewChat)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              controller: _search,
              onChanged: _onQuery,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(
                hintText: context.l10n.contactsSearchHint,
                helperText: context.l10n.contactsSearchHelper,
                prefixIcon: const Icon(Icons.alternate_email),
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: _searching
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(
                            width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))
                    : null,
              ),
            ),
          ),
          // '나와의 채팅'은 카톡처럼 최상단에 둔다.
          if (!searching)
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.bookmark_outline)),
              title: Text(context.l10n.selfChatEntry),
              subtitle: Text(context.l10n.selfChatSubtitle),
              onTap: _openSelfChat,
            ),
          if (!searching)
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.group_add)),
              title: Text(context.l10n.groupNew),
              subtitle: Text(context.l10n.groupNewSubtitle),
              onTap: () => context.push('/new-chat/group'),
            ),
          Expanded(
            child: searching
                ? (isEmail
                    ? _searchResults()
                    : Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            context.l10n.familyShareInvalidEmail,
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ))
                : contacts.when(
                    loading: () => const Center(child: CircularProgressIndicator()),
                    error: (e, _) => Center(child: Text(context.l10n.contactsLoadFailed('$e'))),
                    data: (list) => list.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(context.l10n.contactsEmpty,
                                  textAlign: TextAlign.center),
                            ),
                          )
                        : ListView(children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                              child: Text(context.l10n.contactsSectionTitle),
                            ),
                            for (final c in list)
                              ListTile(
                                leading: Avatar(name: (c['alias'] ?? c['nickname']) as String? ?? '?'),
                                title: Text((c['alias'] ?? c['nickname']) as String? ?? context.l10n.contactsUserFallback),
                                subtitle: Text(c['email'] as String? ?? ''),
                                onTap: () => _startDm(
                                    c['user_id'] as String,
                                    (c['alias'] ?? c['nickname']) as String? ?? context.l10n.chatListConversation),
                              ),
                          ]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _searchResults() {
    if (_results.isEmpty && !_searching) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(context.l10n.contactsSearchNoUser,
              textAlign: TextAlign.center),
        ),
      );
    }
    return ListView(children: [
      for (final u in _results)
        Builder(builder: (_) {
          // allow_all_dm이 true면 "바로 연결", 아니면 자기소개와 함께 "요청 보냄".
          final allowAll = u['allow_all_dm'] == true;
          final userId = u['id'] as String;
          final name = u['nickname'] as String? ?? context.l10n.chatListConversation;
          return ListTile(
            leading: Avatar(name: u['nickname'] as String? ?? '?'),
            title: Text(u['nickname'] as String? ?? context.l10n.contactsUserFallback),
            subtitle: Text(u['email'] as String? ?? ''),
            trailing: Wrap(spacing: 4, children: [
              PopupMenuButton<String>(
                tooltip: context.l10n.contactsMore,
                icon: const Icon(Icons.more_vert),
                onSelected: (v) {
                  if (v == 'block') {
                    confirmAndBlock(context, ref, userId: userId, name: name);
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'block', child: Text(context.l10n.commonBlock)),
                ],
              ),
              IconButton(
                tooltip: context.l10n.contactsAddTooltip,
                icon: const Icon(Icons.person_add_alt),
                onPressed: () => _addContact(userId),
              ),
              FilledButton(
                onPressed: () => allowAll
                    ? _startDm(userId, name)
                    : _requestDmWithIntro(userId, name),
                child: Text(allowAll ? context.l10n.contactsActionChat : context.l10n.contactsActionRequest),
              ),
            ]),
          );
        }),
    ]);
  }
}

/// 대화 요청 시 짧은 자기소개(≤20자)를 입력받는 시트(IMP-32).
/// "보내기" → 입력값(공백 trim) 반환, "취소"/뒤로 → null 반환.
class _IntroSheet extends StatefulWidget {
  const _IntroSheet({required this.name});

  final String name;

  @override
  State<_IntroSheet> createState() => _IntroSheetState();
}

class _IntroSheetState extends State<_IntroSheet> {
  final _intro = TextEditingController();

  @override
  void dispose() {
    _intro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(context.l10n.contactsIntroTitle(widget.name),
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(context.l10n.contactsIntroSubtitle,
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 16),
          TextField(
            controller: _intro,
            autofocus: true,
            maxLength: 20,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) =>
                Navigator.pop(context, _intro.text.trim()),
            decoration: InputDecoration(
              labelText: context.l10n.contactsIntroLabel,
              hintText: context.l10n.contactsIntroHint,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(context.l10n.commonCancel),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  onPressed: () =>
                      Navigator.pop(context, _intro.text.trim()),
                  child: Text(context.l10n.contactsIntroSend),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
