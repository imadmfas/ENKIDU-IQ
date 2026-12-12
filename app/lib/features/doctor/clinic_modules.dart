import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import 'clinic_security.dart';
import 'cockpit.dart';
import 'doctor_workspace.dart';
import 'patient_chart.dart';

const investigationKinds = <String, List<String>>{
  'LAB': ['تحليل مختبري', 'Lab test'],
  'RADIOLOGY': ['أشعة', 'X-ray / imaging'],
  'ULTRASOUND': ['سونار', 'Ultrasound'],
  'ECG': ['تخطيط قلب', 'ECG'],
  'OTHER': ['فحص آخر', 'Other'],
};

IconData investigationIcon(String k) => switch (k) {
      'LAB' => Icons.science_rounded,
      'RADIOLOGY' => Icons.settings_overscan_rounded,
      'ULTRASOUND' => Icons.monitor_heart_rounded,
      'ECG' => Icons.favorite_rounded,
      _ => Icons.biotech_rounded,
    };

/// Tracker of every test the doctor ordered: lab, X-ray, ultrasound, ECG …
class InvestigationsTracker extends StatefulWidget {
  const InvestigationsTracker({super.key});
  @override
  State<InvestigationsTracker> createState() => _InvestigationsTrackerState();
}

class _InvestigationsTrackerState extends State<InvestigationsTracker> {
  String filter = 'open';
  Key k = UniqueKey();

  static const statusLabels = <String, List<String>>{
    'ORDERED': ['مطلوب', 'Ordered'],
    'IN_PROGRESS': ['قيد الإنجاز', 'In progress'],
    'RESULT_READY': ['النتيجة جاهزة', 'Result ready'],
    'REVIEWED': ['اطّلع عليها الطبيب', 'Reviewed'],
    'CANCELLED': ['ملغى', 'Cancelled'],
  };

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: SegmentedButton<String>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: 'open', label: Text(tr(context, 'قيد المتابعة', 'Open'))),
            ButtonSegment(value: 'ready', label: Text(tr(context, 'نتائج جاهزة', 'Ready'))),
            ButtonSegment(value: 'all', label: Text(tr(context, 'الكل', 'All'))),
          ],
          selected: {filter},
          onSelectionChanged: (v) => setState(() {
            filter = v.first;
            k = UniqueKey();
          }),
        ),
      ),
      Expanded(
        child: Loader<List<dynamic>>(
          key: k,
          load: () async => await api.get('/clinic/investigations', query: {'status': filter}) as List,
          empty: EmptyState(icon: Icons.biotech_rounded, title: tr(context, 'لا فحوصات هنا', 'No investigations'), body: tr(context, 'اطلب التحاليل والأشعة والسونار من ملف المريض، وتابع نتائجها هنا.', 'Order tests from a patient chart and follow results here.')),
          builder: (context, list, reload) => PageBody(onRefresh: reload, children: [
            for (final o in list.cast<Map<String, dynamic>>())
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      CircleAvatar(backgroundColor: const Color(0xFF0277BD).withValues(alpha: 0.12), child: Icon(investigationIcon(o['kind'] as String), color: const Color(0xFF0277BD))),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${o['name']}${o['urgent'] == true ? '  ⚡' : ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text('${(o['patient'] as Map?)?['firstNameAr'] ?? ''} ${(o['patient'] as Map?)?['lastNameAr'] ?? ''} · ${tr(context, investigationKinds[o['kind']]![0], investigationKinds[o['kind']]![1])} · ${fmtDate(context, o['createdAt'])}',
                              style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                        ]),
                      ),
                      InvestigationStatusPill(o['status'] as String),
                    ]),
                    if (o['resultSummary'] != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(color: EnkColors.success.withValues(alpha: 0.07), borderRadius: BorderRadius.circular(10)),
                        child: Text('${tr(context, 'النتيجة', 'Result')}: ${o['resultSummary']}'),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, children: [
                      TextButton.icon(
                        icon: const Icon(Icons.folder_open_rounded, size: 18),
                        label: Text(tr(context, 'ملف المريض', 'Chart')),
                        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PatientChartScreen(patientId: o['patientId'] as String))),
                      ),
                      if (o['status'] == 'RESULT_READY')
                        FilledButton.tonal(
                          onPressed: () async {
                            await guard(context, () => api.patch('/investigations/${o['id']}', {'status': 'REVIEWED'}));
                            await reload();
                          },
                          child: Text(tr(context, 'اطّلعت عليها', 'Mark reviewed')),
                        ),
                      if (['ORDERED', 'IN_PROGRESS'].contains(o['status']))
                        TextButton(
                          onPressed: () async {
                            final r = await promptText(context, tr(context, 'إدخال النتيجة يدويًّا', 'Enter result'), minLength: 2, maxLines: 3);
                            if (r == null || !context.mounted) return;
                            await guard(context, () => api.patch('/investigations/${o['id']}', {'resultSummary': r}));
                            await reload();
                          },
                          child: Text(tr(context, 'إدخال النتيجة', 'Enter result')),
                        ),
                    ]),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    ]);
  }
}

class InvestigationStatusPill extends StatelessWidget {
  const InvestigationStatusPill(this.status, {super.key});
  final String status;
  static const labels = _InvestigationsTrackerState.statusLabels;
  @override
  Widget build(BuildContext context) {
    final c = switch (status) {
      'RESULT_READY' => EnkColors.success,
      'REVIEWED' => EnkColors.lapis,
      'CANCELLED' => EnkColors.danger,
      _ => EnkColors.warning,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20)),
      child: Text(tr(context, labels[status]![0], labels[status]![1]), style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}

/// Order a test from the patient chart.
Future<void> orderInvestigation(BuildContext context, String patientId, String orgId, Future<void> Function() onDone) async {
  String kind = 'LAB';
  bool urgent = false;
  final name = TextEditingController();
  const quick = {
    'LAB': ['CBC', 'السكر التراكمي HbA1c', 'دهون الدم', 'وظائف الكلى', 'وظائف الكبد', 'TSH'],
    'RADIOLOGY': ['أشعة صدر', 'أشعة عمود فقري', 'مفراس CT', 'رنين MRI'],
    'ULTRASOUND': ['سونار البطن', 'سونار الحوض', 'إيكو القلب', 'سونار الغدة الدرقية'],
    'ECG': ['تخطيط قلب', 'تخطيط جهد'],
    'OTHER': ['فحص النظر', 'فحص السمع'],
  };
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text(tr(context, 'طلب فحص', 'Order a test')),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final e in investigationKinds.entries)
                  ChoiceChip(avatar: Icon(investigationIcon(e.key), size: 18), label: Text(tr(context, e.value[0], e.value[1])), selected: kind == e.key, onSelected: (_) => set(() => kind = e.key)),
              ]),
              const SizedBox(height: 12),
              Wrap(spacing: 6, runSpacing: 6, children: [for (final q in quick[kind]!) ActionChip(label: Text(q), onPressed: () => set(() => name.text = q))]),
              const SizedBox(height: 12),
              TextField(controller: name, decoration: InputDecoration(labelText: tr(context, 'اسم الفحص', 'Test name'))),
              SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(tr(context, 'عاجل', 'Urgent')), value: urgent, onChanged: (v) => set(() => urgent = v)),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr(context, 'تراجع', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr(context, 'طلب', 'Order'))),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted || name.text.trim().length < 2) return;
  await guard(context, () => apiOf(context).post('/patients/$patientId/investigations', {'orgId': orgId, 'kind': kind, 'name': name.text.trim(), 'urgent': urgent}), success: tr(context, 'أُرسل الطلب', 'Ordered'));
  await onDone();
}

const expenseCategories = <String, List<String>>{
  'RENT': ['الإيجار', 'Rent'],
  'ELECTRICITY': ['الكهرباء والمولدة', 'Electricity'],
  'SALARIES': ['رواتب الموظفين', 'Salaries'],
  'SUPPLIES': ['مستلزمات طبية', 'Supplies'],
  'DENTAL_LAB': ['مختبر التعويضات', 'Dental lab'],
  'MAINTENANCE': ['صيانة', 'Maintenance'],
  'OTHER': ['أخرى', 'Other'],
};

IconData expenseIcon(String c) => switch (c) {
      'RENT' => Icons.home_work_rounded,
      'ELECTRICITY' => Icons.bolt_rounded,
      'SALARIES' => Icons.badge_rounded,
      'SUPPLIES' => Icons.inventory_2_rounded,
      'DENTAL_LAB' => Icons.precision_manufacturing_outlined,
      'MAINTENANCE' => Icons.build_rounded,
      _ => Icons.receipt_rounded,
    };

/// The clinic's own accounts: income from visits, running costs, and the smart analysis.
class ClinicFinanceScreen extends StatefulWidget {
  const ClinicFinanceScreen({super.key});
  @override
  State<ClinicFinanceScreen> createState() => _ClinicFinanceScreenState();
}

class _ClinicFinanceScreenState extends State<ClinicFinanceScreen> {
  late DateTime month = DateTime(baghdadNow().year, baghdadNow().month);
  Key k = UniqueKey();
  String get period => '${month.year}-${month.month.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    final orgs = s.orgsWithRoles(['DOCTOR', 'DENTIST', 'ORG_OWNER']).where((o) => ['CLINIC', 'HOSPITAL', 'RADIOLOGY'].contains(o['type'])).toList();
    if (orgs.isEmpty) return EmptyState(icon: Icons.account_balance_wallet_rounded, title: tr(context, 'أنشئ عيادتك أولًا', 'Create your clinic first'));
    final orgId = orgs.first['id'] as String;
    const months = ['كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(icon: const Icon(Icons.add), label: Text(tr(context, 'مصروف', 'Expense')), onPressed: () => _addExpense(orgId)),
      body: Loader<List<dynamic>>(
        key: k,
        load: () async => [await s.api.get('/clinic/$orgId/finance', query: {'period': period}), await s.api.get('/clinic/$orgId/expenses', query: {'period': period})],
        builder: (context, d, reload) {
          final f = d[0] as Map<String, dynamic>;
          final expenses = (d[1] as List).cast<Map<String, dynamic>>();
          final insights = (f['insights'] as List).cast<Map<String, dynamic>>();
          final net = f['netIqd'] as int;
          return PageBody(onRefresh: reload, children: [
            Card(
              child: Row(children: [
                IconButton(icon: const Icon(Icons.navigate_before), onPressed: () => setState(() {
                      month = DateTime(month.year, month.month - 1);
                      k = UniqueKey();
                    })),
                Expanded(child: Text(tr(context, '${months[month.month - 1]} ${month.year}', period), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
                IconButton(icon: const Icon(Icons.navigate_next), onPressed: () => setState(() {
                      month = DateTime(month.year, month.month + 1);
                      k = UniqueKey();
                    })),
              ]),
            ),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(22), gradient: const LinearGradient(colors: [EnkColors.teal, EnkColors.lapis], begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(net < 0 ? tr(context, 'عجز الشهر حتى الآن', 'Shortfall so far') : tr(context, 'صافي الشهر', 'Net this month'), style: const TextStyle(color: Colors.white70)),
                Text(fmtIqd(net.abs()), style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800)),
                const SizedBox(height: 14),
                Row(children: [
                  _money(tr(context, 'الإيراد', 'Income'), f['revenueIqd']),
                  _money(tr(context, 'المصروفات', 'Expenses'), f['expensesIqd']),
                  _money(tr(context, 'كشفيات مدفوعة', 'Paid visits'), f['paidVisits'], plain: true),
                ]),
              ]),
            ),
            Section(
              title: tr(context, 'المحلل الذكي', 'Smart analysis'),
              trailing: const Icon(Icons.auto_awesome_rounded, color: EnkColors.gold),
              child: Column(children: [
                for (final i in insights)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: _levelColor(i['level'] as String).withValues(alpha: 0.07), borderRadius: BorderRadius.circular(12), border: Border.all(color: _levelColor(i['level'] as String).withValues(alpha: 0.25))),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(_levelIcon(i['level'] as String), color: _levelColor(i['level'] as String)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${i['title']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 2),
                          Text('${i['body']}'),
                        ]),
                      ),
                    ]),
                  ),
                Text(tr(context, 'التحليل محسوب من أرقام العيادة نفسها ولا يتضمن بيانات المرضى.', 'Computed from the clinic’s own figures; no patient data.'), style: Theme.of(context).textTheme.bodySmall),
              ]),
            ),
            Section(
              title: tr(context, 'المصروفات', 'Expenses'),
              child: expenses.isEmpty
                  ? Text(tr(context, 'أضف الإيجار والكهرباء والرواتب ليكتمل الحساب.', 'Add rent, electricity and salaries to complete the picture.'))
                  : Column(children: [
                      for (final e in expenses)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: CircleAvatar(backgroundColor: EnkColors.lapis.withValues(alpha: 0.1), child: Icon(expenseIcon(e['category'] as String), color: EnkColors.lapis)),
                          title: Text(tr(context, expenseCategories[e['category']]![0], expenseCategories[e['category']]![1])),
                          subtitle: e['note'] != null ? Text('${e['note']}') : null,
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            Text(fmtIqd(e['amountIqd']), style: const TextStyle(fontWeight: FontWeight.w700)),
                            IconButton(
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () async {
                                await guard(context, () => s.api.delete('/clinic/$orgId/expenses/${e['id']}'));
                                setState(() => k = UniqueKey());
                              },
                            ),
                          ]),
                        ),
                    ]),
            ),
            if (f['previous'] != null)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.history_rounded),
                  title: Text(tr(context, 'الشهر السابق (${(f['previous'] as Map)['period']})', 'Previous month')),
                  subtitle: Text('${tr(context, 'إيراد', 'Income')} ${fmtIqd((f['previous'] as Map)['revenueIqd'])} · ${tr(context, 'صافي', 'Net')} ${fmtIqd((f['previous'] as Map)['netIqd'])}'),
                ),
              ),
          ]);
        },
      ),
    );
  }

  Widget _money(String label, dynamic v, {bool plain = false}) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
          Text(plain ? '$v' : fmtIqd(v), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
        ]),
      );

  Color _levelColor(String l) => l == 'good' ? EnkColors.success : (l == 'warning' ? EnkColors.warning : EnkColors.lapis);
  IconData _levelIcon(String l) => l == 'good' ? Icons.trending_up_rounded : (l == 'warning' ? Icons.warning_amber_rounded : Icons.lightbulb_outline_rounded);

  Future<void> _addExpense(String orgId) async {
    String cat = 'RENT';
    final amount = TextEditingController();
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(tr(context, 'مصروف جديد', 'New expense')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final e in expenseCategories.entries) ChoiceChip(avatar: Icon(expenseIcon(e.key), size: 18), label: Text(tr(context, e.value[0], e.value[1])), selected: cat == e.key, onSelected: (_) => set(() => cat = e.key)),
            ]),
            const SizedBox(height: 12),
            TextField(controller: amount, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'المبلغ (د.ع)', 'Amount (IQD)'))),
            const SizedBox(height: 10),
            TextField(controller: note, decoration: InputDecoration(labelText: tr(context, 'ملاحظة، مثل: سكرتيرة + ممرض', 'Note'))),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr(context, 'تراجع', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr(context, 'حفظ', 'Save'))),
          ],
        ),
      ),
    );
    final v = int.tryParse(amount.text.replaceAll(',', ''));
    if (ok != true || v == null || v <= 0 || !mounted) return;
    await guard(context, () => apiOf(context).post('/clinic/$orgId/expenses', {'period': period, 'category': cat, 'amountIqd': v, if (note.text.trim().isNotEmpty) 'note': note.text.trim()}), success: tr(context, 'أُضيف المصروف', 'Added'));
    setState(() => k = UniqueKey());
  }
}

/// Clinic settings: confirmation policy, fee, hours, closures, agenda, profile.
class ClinicSettingsScreen extends StatefulWidget {
  const ClinicSettingsScreen({super.key});
  @override
  State<ClinicSettingsScreen> createState() => _ClinicSettingsScreenState();
}

class _ClinicSettingsScreenState extends State<ClinicSettingsScreen> {
  Key k = UniqueKey();
  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Loader<List<dynamic>>(
      key: k,
      load: () async => [await api.get('/doctors/me/settings'), await api.get('/doctors/me/closures'), await api.get('/doctors/me/agenda')],
      builder: (context, d, reload) {
        final settings = d[0] as Map<String, dynamic>;
        final closures = (d[1] as List).cast<Map<String, dynamic>>();
        final agenda = (d[2] as List).cast<Map<String, dynamic>>();
        final fee = TextEditingController(text: '${settings['consultationFeeIqd'] ?? ''}');
        final chairs = TextEditingController(text: '${settings['chairs'] ?? 2}');
        final dental = settings['kind'] == 'DENTIST';
        return PageBody(onRefresh: reload, children: [
          Section(
            title: tr(context, 'الحجز والكشفية', 'Booking & fee'),
            child: Column(children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr(context, 'تأكيد الحجوزات تلقائيًّا', 'Auto-confirm bookings')),
                subtitle: Text(tr(context, 'عند الإيقاف تصلك الحجوزات طلباتٍ تقبلها أو تضعها في الانتظار أو ترفضها.', 'When off, bookings arrive as requests you accept, wait-list or decline.')),
                value: settings['autoAcceptBookings'] == true,
                onChanged: (v) async {
                  await guard(context, () => api.put('/doctors/me/settings', {'autoAcceptBookings': v}));
                  setState(() => k = UniqueKey());
                },
              ),
              Row(children: [
                Expanded(child: TextField(controller: fee, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'سعر الكشفية (د.ع)', 'Consultation fee (IQD)')))),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => guard(context, () => api.put('/doctors/me/settings', {'consultationFeeIqd': int.tryParse(fee.text) ?? 0}), success: tr(context, 'حُفظ السعر', 'Saved')),
                  child: Text(tr(context, 'حفظ', 'Save')),
                ),
              ]),
              if (dental) ...[
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(child: TextField(controller: chairs, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'عدد كراسي الأسنان', 'Dental chairs')))),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => guard(context, () => api.put('/doctors/me/settings', {'chairs': (int.tryParse(chairs.text) ?? 1).clamp(1, 20)}), success: tr(context, 'حُفظ', 'Saved')),
                    child: Text(tr(context, 'حفظ', 'Save')),
                  ),
                ]),
              ],
            ]),
          ),
          ClinicSecuritySection(shareReason: settings['shareReasonWithStaff'] == true, onChanged: () => setState(() => k = UniqueKey())),
          const AvailabilityEditor(),
          Section(
            title: tr(context, 'عطل العيادة', 'Clinic closures'),
            trailing: IconButton(
              icon: const Icon(Icons.add_circle_outline),
              onPressed: () async {
                final range = await showDateRangePicker(context: context, firstDate: DateTime.now(), lastDate: DateTime(2030));
                if (range == null || !context.mounted) return;
                final reason = await promptText(context, tr(context, 'السبب (اختياري)', 'Reason (optional)'));
                if (!context.mounted) return;
                final r = await guard(context, () => api.post('/doctors/me/closures', {'fromDate': dateStr(range.start), 'toDate': dateStr(range.end), if (reason != null && reason.isNotEmpty) 'reason': reason}));
                if (r != null && context.mounted && (r as Map)['affectedAppointments'] > 0) {
                  toast(context, tr(context, 'تنبيه: لديك ${r['affectedAppointments']} حجزًا ضمن العطلة؛ راجعها وأبلغ المراجعين.', '${r['affectedAppointments']} bookings fall inside this closure.'));
                }
                setState(() => k = UniqueKey());
              },
            ),
            child: closures.isEmpty
                ? Text(tr(context, 'لا عطل قادمة', 'No upcoming closures'))
                : Column(children: [
                    for (final c in closures)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.beach_access_rounded),
                        title: Text('${fmtDate(context, '${(c['fromDate'] as String).substring(0, 10)}T09:00:00Z')} — ${fmtDate(context, '${(c['toDate'] as String).substring(0, 10)}T09:00:00Z')}'),
                        subtitle: c['reason'] != null ? Text('${c['reason']}') : null,
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () async {
                            await guard(context, () => api.delete('/doctors/me/closures/${c['id']}'));
                            setState(() => k = UniqueKey());
                          },
                        ),
                      ),
                  ]),
          ),
          Section(
            title: tr(context, 'جدولي الخاص (عمليات واجتماعات)', 'My agenda'),
            trailing: IconButton(icon: const Icon(Icons.add_alert_rounded), onPressed: () => addAgendaItem(context, () async => setState(() => k = UniqueKey()))),
            child: agenda.isEmpty ? Text(tr(context, 'لا عناصر', 'Nothing yet')) : Column(children: [for (final a in agenda) AgendaTile(a: a, onChanged: () async => setState(() => k = UniqueKey()))]),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.badge_outlined),
              title: Text(tr(context, 'الملف المهني والتوثيق', 'Professional profile')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => Scaffold(appBar: AppBar(title: Text(tr(context, 'الملف المهني', 'Profile'))), body: const DoctorProfileScreen()))),
            ),
          ),
        ]);
      },
    );
  }
}
