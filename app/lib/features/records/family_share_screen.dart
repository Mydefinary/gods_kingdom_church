import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/i18n/locale_controller.dart';
import '../../core/widgets/avatar.dart';
import 'family_share_providers.dart';

/// BL-11 가계도 열람 공유 관리 화면.
/// 탭: ① 받은 신청(승인/거절) ② 보낸 신청(상태·철회) ③ 공유받은 가계도(열람).
/// 우상단 + : 다른 사용자에게 열람 신청 보내기(이메일 검색).
class FamilyShareScreen extends ConsumerWidget {
  const FamilyShareScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.l10n.familyShareTitle),
          actions: [
            IconButton(
              tooltip: context.l10n.familyShareSendTooltip,
              icon: const Icon(Icons.person_add_alt),
              onPressed: () => _openSendRequest(context, ref),
            ),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.center,
            tabs: [
              Tab(text: context.l10n.familyShareTabIncoming),
              Tab(text: context.l10n.familyShareTabOutgoing),
              Tab(text: context.l10n.familyShareTabGranted),
            ],
          ),
        ),
        body: const TabBarView(children: [
          _IncomingTab(),
          _OutgoingTab(),
          _GrantedTab(),
        ]),
      ),
    );
  }

  Future<void> _openSendRequest(BuildContext context, WidgetRef ref) async {
    final sent = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _SendRequestSheet(),
    );
    if (sent == true) {
      ref.invalidate(outgoingSharesProvider);
    }
  }
}

// ──────────────────────────────────────────────
// 상태 배지 (요청됨 / 승인됨 / 거절·철회)
// ──────────────────────────────────────────────
class _StatusBadge extends StatelessWidget {
  const _StatusBadge(this.status);
  final String status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (label, bg, fg) = switch (status) {
      'requested' => (context.l10n.familyShareStatusRequested,
          scheme.secondaryContainer, scheme.onSecondaryContainer),
      'approved' => (context.l10n.familyShareStatusApproved,
          scheme.primaryContainer, scheme.onPrimaryContainer),
      'revoked' => (context.l10n.familyShareStatusRevoked,
          scheme.errorContainer, scheme.onErrorContainer),
      _ => (status, scheme.surfaceContainerHighest, scheme.onSurfaceVariant),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(label, style: TextStyle(color: fg, fontSize: 12)),
    );
  }
}

Widget _emptyHint(String text) => Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(text, textAlign: TextAlign.center),
      ),
    );

// ──────────────────────────────────────────────
// ① 받은 신청 — 승인 / 거절
// ──────────────────────────────────────────────
class _IncomingTab extends ConsumerWidget {
  const _IncomingTab();

  Future<void> _approve(
      BuildContext context, WidgetRef ref, String grantId) async {
    try {
      await ref.read(apiClientProvider).post('/family/shares/$grantId/approve', {});
      ref.invalidate(incomingSharesProvider);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(context.l10n.familyShareApproveFailed(e.toString()))));
      }
    }
  }

  Future<void> _reject(
      BuildContext context, WidgetRef ref, String grantId) async {
    try {
      await ref.read(apiClientProvider).post('/family/shares/$grantId/reject', {});
      ref.invalidate(incomingSharesProvider);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(context.l10n.familyShareRejectFailed(e.toString()))));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shares = ref.watch(incomingSharesProvider);
    return shares.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) =>
          Center(child: Text(context.l10n.familyShareLoadFailed(e.toString()))),
      data: (list) {
        if (list.isEmpty) {
          return _emptyHint(context.l10n.familyShareIncomingEmpty);
        }
        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(incomingSharesProvider),
          child: ListView.separated(
            itemCount: list.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final g = list[i];
              final grantee = (g['grantee'] as Map?)?.cast<String, dynamic>();
              final name =
                  grantee?['nickname'] as String? ?? context.l10n.familyShareUserFallback;
              final email = grantee?['email'] as String? ?? '';
              final status = g['status'] as String? ?? 'requested';
              final grantId = g['grant_id'] as String;
              return ListTile(
                leading: Avatar(name: name),
                title: Text(name),
                subtitle: Text(email),
                trailing: status == 'requested'
                    ? Wrap(spacing: 4, children: [
                        IconButton(
                          tooltip: context.l10n.familyShareReject,
                          icon: const Icon(Icons.close),
                          onPressed: () => _reject(context, ref, grantId),
                        ),
                        FilledButton(
                          onPressed: () => _approve(context, ref, grantId),
                          child: Text(context.l10n.familyShareApprove),
                        ),
                      ])
                    : _StatusBadge(status),
              );
            },
          ),
        );
      },
    );
  }
}

// ──────────────────────────────────────────────
// ② 보낸 신청 — 상태 배지 + 철회
// ──────────────────────────────────────────────
class _OutgoingTab extends ConsumerWidget {
  const _OutgoingTab();

  Future<void> _cancel(
      BuildContext context, WidgetRef ref, String grantId) async {
    try {
      await ref.read(apiClientProvider).delete('/family/shares/$grantId');
      ref.invalidate(outgoingSharesProvider);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(context.l10n.familyShareCancelFailed(e.toString()))));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shares = ref.watch(outgoingSharesProvider);
    return shares.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) =>
          Center(child: Text(context.l10n.familyShareLoadFailed(e.toString()))),
      data: (list) {
        if (list.isEmpty) {
          return _emptyHint(context.l10n.familyShareOutgoingEmpty);
        }
        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(outgoingSharesProvider),
          child: ListView.separated(
            itemCount: list.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final g = list[i];
              final owner = (g['owner'] as Map?)?.cast<String, dynamic>();
              final name =
                  owner?['nickname'] as String? ?? context.l10n.familyShareUserFallback;
              final email = owner?['email'] as String? ?? '';
              final status = g['status'] as String? ?? 'requested';
              final grantId = g['grant_id'] as String;
              // 요청됨 상태일 때만 철회 가능(승인됨도 철회로 권한 회수 가능).
              final canCancel = status == 'requested' || status == 'approved';
              return ListTile(
                leading: Avatar(name: name),
                title: Text(name),
                subtitle: Text(email),
                trailing: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    _StatusBadge(status),
                    if (canCancel)
                      TextButton(
                        onPressed: () => _cancel(context, ref, grantId),
                        child: Text(context.l10n.familyShareCancel),
                      ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }
}

// ──────────────────────────────────────────────
// ③ 공유받은 가계도 — owner 선택 → 읽기 전용 가계도 열람
// ──────────────────────────────────────────────
class _GrantedTab extends ConsumerWidget {
  const _GrantedTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shares = ref.watch(grantedOwnersProvider);
    return shares.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) =>
          Center(child: Text(context.l10n.familyShareLoadFailed(e.toString()))),
      data: (list) {
        if (list.isEmpty) {
          return _emptyHint(context.l10n.familyShareGrantedEmpty);
        }
        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(grantedOwnersProvider),
          child: ListView.separated(
            itemCount: list.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final g = list[i];
              final owner = (g['owner'] as Map?)?.cast<String, dynamic>();
              final name =
                  owner?['nickname'] as String? ?? context.l10n.familyShareUserFallback;
              final ownerId = owner?['user_id'] as String?;
              return ListTile(
                leading: Avatar(name: name),
                title: Text(context.l10n.familyShareOwnerTree(name)),
                subtitle: Text(owner?['email'] as String? ?? ''),
                trailing: const Icon(Icons.chevron_right),
                onTap: ownerId == null
                    ? null
                    : () => context.push(
                          '/records/family?owner=$ownerId'
                          '&name=${Uri.encodeComponent(name)}',
                        ),
              );
            },
          ),
        );
      },
    );
  }
}

// ──────────────────────────────────────────────
// 열람 신청 보내기 시트 — 이메일 정확 검색 → 선택 → POST shares
// (사용자 검색 API /users/search 재사용; 닉네임 중복 회피 위해 이메일 전용)
// ──────────────────────────────────────────────
class _SendRequestSheet extends ConsumerStatefulWidget {
  const _SendRequestSheet();

  @override
  ConsumerState<_SendRequestSheet> createState() => _SendRequestSheetState();
}

class _SendRequestSheetState extends ConsumerState<_SendRequestSheet> {
  final _search = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> _results = [];
  bool _searching = false;
  bool _sending = false;

  // 0 = 연락처, 1 = 이메일 검색. 연락처를 기본 탭으로.
  int _tab = 0;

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
      final res = await ref
          .read(apiClientProvider)
          .get('/users/search', query: {'q': q});
      if (!mounted) return;
      setState(() => _results = [
            for (final u in res['users'] as List)
              (u as Map).cast<String, dynamic>()
          ]);
    } catch (_) {
      if (mounted) setState(() => _results = []);
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _send(String userId, String name) async {
    setState(() => _sending = true);
    try {
      await ref.read(apiClientProvider).post('/family/shares', {
        'owner_user_id': userId,
        'permission': 'view',
      });
      if (!mounted) return;
      Navigator.pop(context, true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.familyShareRequestSent(name))),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      // 409 = 이미 신청/승인됨.
      final msg = e.status == 409
          ? context.l10n.familyShareAlreadyRequested
          : context.l10n.familyShareRequestFailed(e.message);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.familyShareRequestFailed(e.toString()))));
    }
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
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.l10n.familyShareRequestTitle,
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(context.l10n.familyShareRequestSubtitle,
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<int>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                    value: 0, label: Text(context.l10n.familyShareTabContacts)),
                ButtonSegment(
                    value: 1,
                    label: Text(context.l10n.familyShareTabEmailSearch)),
              ],
              selected: {_tab},
              onSelectionChanged: (s) => setState(() => _tab = s.first),
            ),
          ),
          const SizedBox(height: 16),
          if (_sending)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: CircularProgressIndicator(),
              ),
            )
          else if (_tab == 0)
            _buildContacts(context)
          else
            _buildEmailSearch(context),
        ],
      ),
    );
  }

  // ── 연락처 탭(기본) ─────────────────────────────
  Widget _buildContacts(BuildContext context) {
    final contacts = ref.watch(familyContactsProvider);
    final outgoing = ref.watch(outgoingSharesProvider);
    // owner_user_id → status. 이미 신청/승인한 연락처는 버튼 대신 배지 표시.
    final statusByOwner = <String, String>{
      for (final g in (outgoing.asData?.value ?? const <Map<String, dynamic>>[]))
        if (g['owner_user_id'] != null && g['status'] != null)
          g['owner_user_id'] as String: g['status'] as String,
    };
    return Flexible(
      child: contacts.when(
        loading: () => const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        ),
        error: (e, _) => Padding(
          padding: const EdgeInsets.all(16),
          child: Text(context.l10n.familyShareLoadFailed(e.toString()),
              textAlign: TextAlign.center),
        ),
        data: (list) {
          if (list.isEmpty) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Text(context.l10n.familyShareNoUser,
                  textAlign: TextAlign.center),
            );
          }
          return ListView(
            shrinkWrap: true,
            children: [
              for (final c in list)
                _contactTile(context, c, statusByOwner),
            ],
          );
        },
      ),
    );
  }

  Widget _contactTile(BuildContext context, Map<String, dynamic> c,
      Map<String, String> statusByOwner) {
    final userId = c['user_id'] as String?;
    final name = (c['alias'] as String?) ??
        (c['nickname'] as String?) ??
        context.l10n.familyShareUserFallback;
    final email = c['email'] as String? ?? '';
    final status = userId == null ? null : statusByOwner[userId];
    final blocked = status == 'requested' || status == 'approved';
    return ListTile(
      leading: Avatar(name: name),
      title: Text(name),
      subtitle: email.isEmpty ? null : Text(email),
      trailing: (blocked && status != null)
          ? _StatusBadge(status)
          : (userId == null
              ? null
              : FilledButton(
                  onPressed: () => _send(userId, name),
                  child: Text(context.l10n.familyShareRequest),
                )),
    );
  }

  // ── 이메일 검색 탭 ──────────────────────────────
  Widget _buildEmailSearch(BuildContext context) {
    final query = _search.text.trim();
    final isEmail = _looksLikeEmail(query);
    return Flexible(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _search,
            autofocus: true,
            onChanged: _onQuery,
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(
              hintText: context.l10n.familyShareSearchHint,
              prefixIcon: const Icon(Icons.alternate_email),
              border: const OutlineInputBorder(),
              isDense: true,
              suffixIcon: _searching
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  : null,
            ),
          ),
          const SizedBox(height: 12),
          if (query.isEmpty)
            const SizedBox.shrink()
          else if (!isEmail)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(context.l10n.familyShareInvalidEmail,
                  textAlign: TextAlign.center),
            )
          else if (_results.isEmpty && !_searching)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(context.l10n.familyShareNoUser,
                  textAlign: TextAlign.center),
            )
          else
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final u in _results)
                    ListTile(
                      leading: Avatar(name: u['nickname'] as String? ?? '?'),
                      title: Text(u['nickname'] as String? ??
                          context.l10n.familyShareUserFallback),
                      subtitle: Text(u['email'] as String? ?? ''),
                      trailing: FilledButton(
                        onPressed: () => _send(
                            u['id'] as String,
                            u['nickname'] as String? ??
                                context.l10n.familyShareRequestPartnerFallback),
                        child: Text(context.l10n.familyShareRequest),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
