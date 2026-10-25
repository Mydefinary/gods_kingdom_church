import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/i18n/locale_controller.dart';
import 'chat_providers.dart';

class MessageSearchScreen extends ConsumerStatefulWidget {
  const MessageSearchScreen({super.key, required this.conversationId, this.title});

  final String conversationId;
  final String? title;

  @override
  ConsumerState<MessageSearchScreen> createState() => _MessageSearchScreenState();
}

class _MessageSearchScreenState extends ConsumerState<MessageSearchScreen> {
  final _controller = TextEditingController();
  String _query = '';
  Timer? _debounce;

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) setState(() => _query = v.trim());
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  String _hhmm(DateTime? dt) {
    if (dt == null) return '';
    final l = dt.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final results = _query.isEmpty
        ? null
        : ref.watch(messageSearchProvider(
            (conversationId: widget.conversationId, query: _query)));

    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _controller,
          autofocus: true,
          onChanged: _onChanged,
          decoration: InputDecoration(
            hintText: context.l10n.messageSearchHint(widget.title ?? context.l10n.messageSearchConversation),
            border: InputBorder.none,
          ),
        ),
        actions: [
          if (_controller.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.clear),
              onPressed: () {
                _controller.clear();
                setState(() => _query = '');
              },
            ),
        ],
      ),
      body: results == null
          ? Center(child: Text(context.l10n.messageSearchPrompt))
          : results.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text(context.l10n.messageSearchFailed(e.toString()), textAlign: TextAlign.center)),
              data: (list) => list.isEmpty
                  ? Center(child: Text(context.l10n.messageSearchEmpty))
                  : ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (context, i) {
                        final m = list[i];
                        return ListTile(
                          leading: CircleAvatar(
                            child: Icon(m.sender.isBot ? Icons.assistant : Icons.person, size: 18),
                          ),
                          title: Text(m.text, maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text('${m.sender.nickname} · ${_hhmm(m.createdAt)}'),
                        );
                      },
                    ),
            ),
    );
  }
}
