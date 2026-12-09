import 'package:material_ui/material_ui.dart';

import '../../core/ui.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});
  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  Key k = UniqueKey();
  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr(context, 'التنبيهات', 'Notifications')),
        actions: [
          TextButton(
            onPressed: () async {
              await guard(context, () => api.post('/notifications/read-all'));
              setState(() => k = UniqueKey());
            },
            child: Text(tr(context, 'تعليم الكل مقروءًا', 'Mark all read')),
          ),
        ],
      ),
      body: Loader<Map<String, dynamic>>(
        key: k,
        load: () async => await api.get('/notifications') as Map<String, dynamic>,
        builder: (context, d, reload) {
          final items = (d['items'] as List).cast<Map<String, dynamic>>();
          if (items.isEmpty) return EmptyState(icon: Icons.notifications_none, title: tr(context, 'لا تنبيهات', 'No notifications'));
          return PageBody(onRefresh: reload, children: [
            for (final n in items)
              Card(
                child: ListTile(
                  leading: Icon(n['readAt'] == null ? Icons.circle : Icons.circle_outlined, size: 12, color: Theme.of(context).colorScheme.primary),
                  title: Text('${n['title']}', style: TextStyle(fontWeight: n['readAt'] == null ? FontWeight.w700 : FontWeight.w400)),
                  subtitle: Text('${n['body']}\n${fmtDateTime(context, n['createdAt'])}'),
                  isThreeLine: true,
                  onTap: () async {
                    if (n['readAt'] == null) await api.post('/notifications/${n['id']}/read');
                    await reload();
                  },
                ),
              ),
          ]);
        },
      ),
    );
  }
}
