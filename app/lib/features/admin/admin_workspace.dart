import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../core/ui.dart';

/// Platform administration: verification queues and aggregate statistics.
/// There is deliberately no screen here that opens clinical records.
class AdminWorkspace extends StatelessWidget {
  const AdminWorkspace({super.key});
  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Column(children: [
        TabBar(tabs: [Tab(text: tr(context, 'توثيق الأطباء', 'Doctor verification')), Tab(text: tr(context, 'توثيق المنشآت', 'Organisation verification')), Tab(text: tr(context, 'إحصاءات', 'Statistics'))]),
        const Expanded(child: TabBarView(children: [_DoctorQueue(), _OrgQueue(), _Stats()])),
      ]),
    );
  }
}

class _DoctorQueue extends StatefulWidget {
  const _DoctorQueue();
  @override
  State<_DoctorQueue> createState() => _DoctorQueueState();
}

class _DoctorQueueState extends State<_DoctorQueue> {
  Key k = UniqueKey();
  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Loader<List<dynamic>>(
      key: k,
      load: () async => await api.get('/admin/doctors', query: {'status': 'PENDING'}) as List,
      empty: EmptyState(icon: Icons.task_alt, title: tr(context, 'لا طلبات بانتظار المراجعة', 'No pending requests')),
      builder: (context, list, reload) => PageBody(onRefresh: reload, children: [
        for (final d in list.cast<Map<String, dynamic>>())
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('${(d['user'] as Map)['fullNameAr']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                KeyValue(tr(context, 'الهاتف', 'Phone'), '${(d['user'] as Map)['phone']}'),
                KeyValue(tr(context, 'الاختصاص', 'Specialty'), '${d['specialty']}${d['subspecialty'] != null ? ' — ${d['subspecialty']}' : ''}'),
                KeyValue(tr(context, 'اللقب العلمي', 'Title'), switch (d['academicTitle']) { 'PRACTITIONER' => tr(context, 'ممارس', 'Practitioner'), 'SPECIALIST' => tr(context, 'أخصائي', 'Specialist'), 'CONSULTANT' => tr(context, 'استشاري', 'Consultant'), _ => '—' }),
                KeyValue(tr(context, 'واتساب', 'WhatsApp'), '${d['whatsappPhone'] ?? '—'}'),
                KeyValue(tr(context, 'رقم الإجازة', 'Licence'), '${d['licenseNumber']}'),
                KeyValue(tr(context, 'هوية النقابة', 'Syndicate'), '${d['syndicateNumber'] ?? '—'}'),
                KeyValue(tr(context, 'المحافظة', 'Governorate'), '${d['governorate']}'),
                const SizedBox(height: 8),
                Wrap(spacing: 8, children: [
                  for (final (i, f) in (d['credentialFileIds'] as List).indexed)
                    ActionChip(
                      avatar: const Icon(Icons.description_outlined, size: 18),
                      label: Text(_docLabel(context, d, '$f') ?? tr(context, 'مرفق ${i + 1}', 'File ${i + 1}')),
                      onPressed: () async {
                        final bytes = await guard(context, () => api.download(f));
                        if (bytes != null && context.mounted) {
                          await showDialog(context: context, builder: (_) => Dialog(child: InteractiveViewer(child: Image.memory(bytes, errorBuilder: (_, _, _) => Padding(padding: const EdgeInsets.all(24), child: Text(tr(context, 'ملف PDF — حمّله من النسخة المكتبية للعرض', 'PDF file — open from the desktop build')))))));
                        }
                      },
                    ),
                ]),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(child: OutlinedButton(onPressed: () => _decide(d['userId'] as String, 'REJECTED'), child: Text(tr(context, 'إعادة مع ملاحظة', 'Return with note')))),
                  const SizedBox(width: 10),
                  Expanded(child: FilledButton(onPressed: () => _decide(d['userId'] as String, 'VERIFIED'), child: Text(tr(context, 'توثيق', 'Verify')))),
                ]),
              ]),
            ),
          ),
      ]),
    );
  }

  Future<void> _decide(String userId, String decision) async {
    String? note;
    if (decision == 'REJECTED') {
      note = await promptText(context, tr(context, 'ما المطلوب من الطبيب؟', 'What should the doctor fix?'), minLength: 5, maxLines: 3);
      if (note == null) return;
    } else if (!await confirm(context, tr(context, 'توثيق الطبيب؟', 'Verify doctor?'), tr(context, 'تأكدت من الإجازة والهوية النقابية؟ سيحصل على صلاحيات سريرية وفترة مجانية.', 'Licence and syndicate ID checked? Clinical privileges and a free trial will be enabled.'))) {
      return;
    }
    if (!mounted) return;
    await guard(context, () => apiOf(context).post('/admin/doctors/$userId/verify', {'decision': decision, 'note': ?note}), success: tr(context, 'تم', 'Done'));
    setState(() => k = UniqueKey());
  }
}

class _OrgQueue extends StatefulWidget {
  const _OrgQueue();
  @override
  State<_OrgQueue> createState() => _OrgQueueState();
}

class _OrgQueueState extends State<_OrgQueue> {
  Key k = UniqueKey();
  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Loader<List<dynamic>>(
      key: k,
      load: () async => await api.get('/admin/orgs', query: {'status': 'PENDING'}) as List,
      empty: EmptyState(icon: Icons.task_alt, title: tr(context, 'لا منشآت بانتظار المراجعة', 'No pending organisations')),
      builder: (context, list, reload) => PageBody(onRefresh: reload, children: [
        for (final o in list.cast<Map<String, dynamic>>())
          Card(
            child: ListTile(
              title: Text('${o['nameAr']}'),
              subtitle: Text('${o['type']} · ${o['governorate']} · ${o['city']} · ${o['phone'] ?? ''}'),
              trailing: Wrap(spacing: 6, children: [
                IconButton(icon: const Icon(Icons.close, color: EnkColors.danger), onPressed: () => _decide(o['id'] as String, 'REJECTED')),
                IconButton(icon: const Icon(Icons.check, color: EnkColors.success), onPressed: () => _decide(o['id'] as String, 'VERIFIED')),
              ]),
            ),
          ),
      ]),
    );
  }

  Future<void> _decide(String id, String decision) async {
    await guard(context, () => apiOf(context).post('/admin/orgs/$id/verify', {'decision': decision}), success: tr(context, 'تم', 'Done'));
    setState(() => k = UniqueKey());
  }
}

class _Stats extends StatelessWidget {
  const _Stats();
  @override
  Widget build(BuildContext context) {
    return Loader<Map<String, dynamic>>(
      load: () async => await apiOf(context).get('/admin/stats') as Map<String, dynamic>,
      builder: (context, s, reload) {
        Widget tile(String label, Object v, IconData icon) => SizedBox(
              width: 200,
              child: Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(icon), const SizedBox(height: 8), Text('$v', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700)), Text(label)]))),
            );
        return PageBody(onRefresh: reload, children: [
          Wrap(spacing: 12, runSpacing: 12, children: [
            tile(tr(context, 'المستخدمون', 'Users'), s['users'], Icons.people_outline),
            tile(tr(context, 'السجلات الصحية', 'Patient records'), s['patients'], Icons.folder_shared_outlined),
            tile(tr(context, 'أطباء موثّقون', 'Verified doctors'), s['doctorsVerified'], Icons.verified_outlined),
            tile(tr(context, 'بانتظار التوثيق', 'Pending doctors'), s['doctorsPending'], Icons.hourglass_top),
            tile(tr(context, 'مواعيد هذا الشهر', 'Appointments this month'), s['appointmentsThisMonth'], Icons.event),
            tile(tr(context, 'وصفات هذا الشهر', 'Prescriptions this month'), s['prescriptionsThisMonth'], Icons.medication_outlined),
          ]),
          Text(tr(context, 'أرقام إجمالية فقط؛ لا تتضمن أي بيانات تعريفية للمرضى.', 'Aggregates only; no patient-identifying data.'), style: Theme.of(context).textTheme.bodySmall),
        ]);
      },
    );
  }
}

String? _docLabel(BuildContext context, Map<String, dynamic> d, String fileId) {
  for (final x in ((d['credentialDocs'] as List?) ?? const [])) {
    if ((x as Map)['fileId'] != fileId) continue;
    return switch (x['kind']) {
      'SYNDICATE_ID' => tr(context, 'هوية النقابة', 'Syndicate ID'),
      'PRACTICE_LICENSE' => tr(context, 'إجازة الممارسة', 'Practice licence'),
      'BOARD_CERTIFICATE' => tr(context, 'شهادة الاختصاص', 'Board certificate'),
      'NATIONAL_ID' => tr(context, 'الهوية/الجواز', 'ID / passport'),
      _ => null,
    };
  }
  return null;
}
