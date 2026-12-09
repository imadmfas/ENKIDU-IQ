import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/api.dart';
import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

class ConversationsView extends StatefulWidget {
  const ConversationsView({super.key});
  @override
  State<ConversationsView> createState() => _ConversationsViewState();
}

class _ConversationsViewState extends State<ConversationsView> {
  Key k = UniqueKey();
  void _onMsg(dynamic _) {
    if (mounted) setState(() => k = UniqueKey());
  }

  @override
  void initState() {
    super.initState();
    context.read<Session>().on('message:new', _onMsg);
  }

  @override
  void dispose() {
    context.read<Session>().off('message:new', _onMsg);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Loader<List<dynamic>>(
      key: k,
      load: () async => await apiOf(context).get('/conversations') as List,
      empty: EmptyState(
        icon: Icons.forum_outlined,
        title: tr(context, 'لا محادثات بعد', 'No conversations yet'),
        body: tr(context, 'تستطيع مراسلة طبيبك بعد حجز موعد معه.', 'You can message your doctor after booking with them.'),
      ),
      builder: (context, list, reload) => PageBody(onRefresh: reload, children: [
        for (final c in list.cast<Map<String, dynamic>>())
          Card(
            child: ListTile(
              leading: const CircleAvatar(child: Icon(Icons.person_outline)),
              title: Text('${(c['other'] as Map?)?['fullNameAr'] ?? ''}'),
              subtitle: c['lastMessageAt'] != null ? Text(fmtDateTime(context, c['lastMessageAt'])) : null,
              trailing: (c['unread'] as int) > 0 ? Badge(label: Text('${c['unread']}')) : null,
              onTap: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(conversationId: c['id'] as String, title: '${(c['other'] as Map?)?['fullNameAr'] ?? ''}')));
                setState(() => k = UniqueKey());
              },
            ),
          ),
      ]),
    );
  }
}

/// Opens (or creates) the conversation with a given user, then shows it.
Future<void> openChatWith(BuildContext context, String userId, String title) async {
  final c = await guard(context, () => apiOf(context).post('/conversations', {'userId': userId}));
  if (c == null || !context.mounted) return;
  await Navigator.push(context, MaterialPageRoute(builder: (_) => ChatScreen(conversationId: (c as Map)['id'] as String, title: title)));
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.conversationId, required this.title});
  final String conversationId;
  final String title;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final input = TextEditingController();
  List<Map<String, dynamic>> messages = [];
  bool loading = true;
  Timer? poll;
  late final Session session = context.read<Session>();
  void _onEvent(dynamic data) {
    if (data is Map && data['conversationId'] == widget.conversationId) _load();
  }

  @override
  void initState() {
    super.initState();
    _load();
    session.on('message:new', _onEvent);
    session.on('conversation:read', _onEvent);
    poll = Timer.periodic(const Duration(seconds: 20), (_) => _load()); // fallback if the socket drops
  }

  @override
  void dispose() {
    poll?.cancel();
    session.off('message:new', _onEvent);
    session.off('conversation:read', _onEvent);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final list = (await session.api.get('/conversations/${widget.conversationId}/messages') as List).cast<Map<String, dynamic>>();
      await session.api.post('/conversations/${widget.conversationId}/read');
      if (mounted) {
        setState(() {
        messages = list.reversed.toList();
        loading = false;
      });
      }
    } catch (_) {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _send() async {
    final text = input.text.trim();
    if (text.isEmpty) return;
    input.clear();
    final clientId = Api.newKey();
    setState(() => messages.add({'id': clientId, 'senderUserId': session.me!['id'], 'body': text, 'createdAt': DateTime.now().toUtc().toIso8601String(), 'pending': true}));
    final ok = await guard(context, () => session.api.post('/conversations/${widget.conversationId}/messages', {'body': text, 'clientId': clientId}));
    if (ok == null && mounted) input.text = text;
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final myId = session.me!['id'];
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Column(children: [
        Container(
          width: double.infinity,
          color: EnkColors.warning.withValues(alpha: 0.08),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Text(tr(context, 'المراسلة ليست خدمة طوارئ. في الحالات الطارئة اتصل بـ 911 أو الإسعاف 122.', 'Messaging is not an emergency service. In an emergency call 911 or ambulance 122.'), style: const TextStyle(fontSize: 12)),
        ),
        Expanded(
          child: loading
              ? const Padding(padding: EdgeInsets.all(16), child: Skeleton())
              : ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.all(12),
                  itemCount: messages.length,
                  itemBuilder: (_, i) {
                    final m = messages[messages.length - 1 - i];
                    final mine = m['senderUserId'] == myId;
                    return Align(
                      alignment: mine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 460),
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(color: mine ? cs.primary : cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(16)),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                          Text('${m['body'] ?? '📎'}', style: TextStyle(color: mine ? cs.onPrimary : cs.onSurface)),
                          const SizedBox(height: 2),
                          Row(mainAxisSize: MainAxisSize.min, children: [
                            Text(fmtTime(m['createdAt']), style: TextStyle(fontSize: 10, color: (mine ? cs.onPrimary : cs.onSurface).withValues(alpha: 0.7))),
                            if (mine) ...[
                              const SizedBox(width: 4),
                              Icon(m['pending'] == true ? Icons.schedule : (m['readByOther'] == true ? Icons.done_all : Icons.done), size: 14, color: cs.onPrimary.withValues(alpha: 0.8)),
                            ],
                          ]),
                        ]),
                      ),
                    );
                  },
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(children: [
              Expanded(child: TextField(controller: input, minLines: 1, maxLines: 4, decoration: InputDecoration(hintText: tr(context, 'اكتب رسالتك', 'Type a message')), onSubmitted: (_) => _send())),
              const SizedBox(width: 8),
              IconButton.filled(onPressed: _send, icon: const Icon(Icons.send)),
            ]),
          ),
        ),
      ]),
    );
  }
}
