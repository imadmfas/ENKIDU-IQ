import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../clinic/follow_ups.dart';
import '../patient/booking.dart';
import '../patient/patient_profile.dart';
import 'walk_in.dart';

/// Reception (the secretary's side of the clinic): bookings, the waiting room and walk-ins.
/// By design it shows no diagnoses, no medical records, no visit reasons and no money totals.
class FrontDeskWorkspace extends StatefulWidget {
  const FrontDeskWorkspace({super.key});
  @override
  State<FrontDeskWorkspace> createState() => _FrontDeskWorkspaceState();
}

class _FrontDeskWorkspaceState extends State<FrontDeskWorkspace> {
  String? orgId;
  DateTime day = baghdadNow();
  Key k = UniqueKey();
  Timer? timer;

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() => k = UniqueKey());
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  void _reload() => setState(() => k = UniqueKey());

  @override
  Widget build(BuildContext context) {
    final orgs = context.watch<Session>().orgsWithRoles(['RECEPTIONIST', 'NURSE']);
    orgId ??= orgs.first['id'] as String;
    final api = apiOf(context);
    final isToday = dateStr(day) == dateStr(baghdadNow());
    return Loader<List<dynamic>>(
      key: k,
      load: () async => await api.get('/orgs/$orgId/appointments', query: {'date': dateStr(day)}) as List,
      builder: (context, list, reload) {
        final all = list.cast<Map<String, dynamic>>();
        List<Map<String, dynamic>> by(List<String> st) => all.where((a) => st.contains(a['status'])).toList();
        final requests = by(['REQUESTED', 'WAITLISTED']);
        final waiting = by(['CHECKED_IN'])..sort((a, b) => ((a['queueNumber'] as int?) ?? 0).compareTo((b['queueNumber'] as int?) ?? 0));
        final inExam = by(['IN_EXAM']);
        final booked = by(['BOOKED']);
        final done = by(['COMPLETED', 'NO_SHOW', 'CANCELLED']);
        return PageBody(maxWidth: 1000, onRefresh: reload, children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr(context, 'الاستقبال', 'Reception'), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                Text(tr(context, 'الحجوزات والطابور فقط — الملفات الطبية والحسابات خاصة بالطبيب', 'Bookings & queue — records and money stay with the doctor'), style: Theme.of(context).textTheme.bodySmall),
              ]),
            ),
            const Icon(Icons.shield_outlined, color: EnkColors.teal),
          ]),
          Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            if (orgs.length > 1)
              SizedBox(
                width: 260,
                child: DropdownButtonFormField<String>(
                  initialValue: orgId,
                  isExpanded: true,
                  items: [for (final o in orgs) DropdownMenuItem(value: o['id'] as String, child: Text('${o['nameAr']}', overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => setState(() {
                    orgId = v;
                    k = UniqueKey();
                  }),
                ),
              ),
            OutlinedButton.icon(
              icon: const Icon(Icons.calendar_month),
              label: Text(isToday ? tr(context, 'اليوم', 'Today') : dateStr(day)),
              onPressed: () async {
                final d = await showDatePicker(context: context, firstDate: DateTime(2026), lastDate: DateTime(2030), initialDate: day);
                if (d != null) {
                  setState(() {
                    day = d;
                    k = UniqueKey();
                  });
                }
              },
            ),
          ]),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                icon: const Icon(Icons.playlist_add_rounded),
                label: Text(tr(context, 'مراجع بدون حجز', 'Walk-in')),
                onPressed: () async {
                  final r = await showWalkIn(context, orgId: orgId!);
                  if (r != null && context.mounted) {
                    toast(context, tr(context, 'أُضيف ${(r['patient'] as Map)['firstNameAr']} إلى الطابور — دوره ${r['queueNumber']}', 'Added — number ${r['queueNumber']}'));
                    _reload();
                  }
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                icon: const Icon(Icons.event_available_outlined),
                label: Text(tr(context, 'حجز موعد', 'Book a visit')),
                onPressed: () => _register(context),
              ),
            ),
          ]),
          FollowUpsEntry(orgId: orgId!),
          Row(children: [
            _kpi(Icons.groups_rounded, EnkColors.lapis, tr(context, 'المراجعون', 'Patients'), all.where((a) => !['CANCELLED'].contains(a['status'])).length),
            _kpi(Icons.weekend_rounded, EnkColors.warning, tr(context, 'في الانتظار', 'Waiting'), waiting.length),
            _kpi(Icons.meeting_room_rounded, EnkColors.teal, tr(context, 'عند الطبيب', 'With doctor'), inExam.length),
            _kpi(Icons.task_alt_rounded, EnkColors.success, tr(context, 'انتهوا', 'Done'), by(['COMPLETED']).length),
          ]),
          if (requests.isNotEmpty)
            Section(
              title: tr(context, 'طلبات حجز تنتظر التأكيد (${requests.length})', 'Booking requests (${requests.length})'),
              child: Column(children: [
                for (final a in requests)
                  _row(a, subtitle: '${fmtTime(a['startsAt'])}${a['status'] == 'WAITLISTED' ? ' · ${tr(context, 'قائمة الانتظار', 'wait-list')}' : ''}', actions: [
                    FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 38)), onPressed: () => _post('/appointments/${a['id']}/accept', tr(context, 'أُكّد الحجز', 'Confirmed')), child: Text(tr(context, 'تأكيد', 'Confirm'))),
                    if (a['status'] == 'REQUESTED') IconButton(tooltip: tr(context, 'قائمة الانتظار', 'Wait-list'), icon: const Icon(Icons.hourglass_top_rounded), onPressed: () => _post('/appointments/${a['id']}/waitlist')),
                    IconButton(tooltip: tr(context, 'رفض', 'Decline'), icon: const Icon(Icons.close, color: EnkColors.danger), onPressed: () => _cancel(a)),
                  ]),
              ]),
            ),
          Section(
            title: tr(context, 'صالة الانتظار', 'Waiting room'),
            trailing: Text(tr(context, 'رتّب الأدوار بالأسهم', 'Reorder with arrows'), style: Theme.of(context).textTheme.bodySmall),
            child: waiting.isEmpty
                ? Text(tr(context, 'لا أحد في الانتظار', 'Nobody waiting'))
                : Column(children: [
                    for (final a in waiting)
                      _row(a, leading: '${a['queueNumber'] ?? ''}', subtitle: [
                        tr(context, 'وصل ${fmtTime(a['arrivedAt'] ?? a['startsAt'])}', 'Arrived ${fmtTime(a['arrivedAt'] ?? a['startsAt'])}'),
                        if (a['walkIn'] == true) tr(context, 'بدون حجز', 'walk-in'),
                        if (a['visitType'] == 'FOLLOW_UP') tr(context, 'مراجعة', 'follow-up'),
                        a['paid'] == true ? tr(context, 'دفع الكشفية ✓', 'fee paid ✓') : tr(context, 'لم يدفع بعد', 'not paid yet'),
                      ].join(' · '), actions: [
                        IconButton(tooltip: tr(context, 'تقديم الدور', 'Move up'), icon: const Icon(Icons.arrow_upward_rounded), onPressed: () => _post('/appointments/${a['id']}/queue-move', null, {'direction': 'up'})),
                        IconButton(tooltip: tr(context, 'تأخير الدور', 'Move down'), icon: const Icon(Icons.arrow_downward_rounded), onPressed: () => _post('/appointments/${a['id']}/queue-move', null, {'direction': 'down'})),
                        if (a['paid'] != true) IconButton(tooltip: tr(context, 'تحصيل الكشفية', 'Collect fee'), icon: const Icon(Icons.payments_outlined, color: EnkColors.gold), onPressed: () => _collect(a)),
                      ]),
                  ]),
          ),
          if (inExam.isNotEmpty)
            Section(title: tr(context, 'عند الطبيب الآن', 'With the doctor now'), child: Column(children: [for (final a in inExam) _row(a, subtitle: a['doctorName'] as String? ?? '', actions: [StatusChip('IN_EXAM')])])),
          Section(
            title: tr(context, 'حجوزات اليوم', 'Today\'s bookings'),
            child: booked.isEmpty
                ? Text(tr(context, 'لا حجوزات متبقية', 'No remaining bookings'))
                : Column(children: [
                    for (final a in booked)
                      _row(a, subtitle: '${fmtTime(a['startsAt'])} · ${a['doctorName'] ?? ''}', actions: [
                        if (isToday) FilledButton.tonalIcon(style: FilledButton.styleFrom(minimumSize: const Size(0, 38)), icon: const Icon(Icons.how_to_reg_rounded, size: 18), label: Text(tr(context, 'وصل', 'Arrived')), onPressed: () => _post('/appointments/${a['id']}/check-in', tr(context, 'حُوّل إلى صالة الانتظار وأُبلغ الطبيب', 'Sent to the waiting room'))),
                        PopupMenuButton<String>(
                          itemBuilder: (_) => [
                            PopupMenuItem(value: 'noshow', child: Text(tr(context, 'لم يحضر', 'No-show'))),
                            PopupMenuItem(value: 'cancel', child: Text(tr(context, 'إلغاء الحجز', 'Cancel'))),
                          ],
                          onSelected: (x) => x == 'noshow' ? _post('/appointments/${a['id']}/no-show') : _cancel(a),
                        ),
                      ]),
                  ]),
          ),
          if (done.isNotEmpty) Section(title: tr(context, 'المنتهية', 'Finished'), child: Column(children: [for (final a in done) _row(a, subtitle: fmtTime(a['startsAt']), actions: [StatusChip(a['status'] as String)])])),
        ]);
      },
    );
  }

  Widget _kpi(IconData icon, Color color, String label, int n) => Expanded(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
            child: Column(children: [
              Icon(icon, color: color),
              const SizedBox(height: 4),
              Text('$n', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20)),
              Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5)),
            ]),
          ),
        ),
      );

  Widget _row(Map<String, dynamic> a, {String? leading, required String subtitle, required List<Widget> actions}) {
    final p = a['patient'] as Map;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: Theme.of(context).dividerColor.withValues(alpha: 0.5))),
      child: Row(children: [
        CircleAvatar(backgroundColor: EnkColors.teal.withValues(alpha: 0.12), child: Text(leading ?? '${p['firstNameAr']}'.characters.first, style: const TextStyle(color: EnkColors.teal, fontWeight: FontWeight.w800))),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${p['firstNameAr']} ${p['lastNameAr']}', style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(subtitle, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ]),
        ),
        ...actions,
      ]),
    );
  }

  Future<void> _post(String path, [String? ok, Object? body]) async {
    final r = await guard(context, () => apiOf(context).post(path, body), success: ok);
    if (r != null || ok == null) _reload();
  }

  Future<void> _cancel(Map<String, dynamic> a) async {
    if (!await confirm(context, tr(context, 'إلغاء الحجز؟', 'Cancel?'), tr(context, 'سيُبلَّغ المراجع والطبيب.', 'Patient and doctor will be notified.'), danger: true)) return;
    if (!mounted) return;
    await _post('/appointments/${a['id']}/cancel', tr(context, 'أُلغي', 'Cancelled'), {});
  }

  Future<void> _collect(Map<String, dynamic> a) async {
    final v = await promptText(context, tr(context, 'مبلغ الكشفية المستلم (د.ع)', 'Fee received (IQD)'), hint: '${a['feeIqd'] ?? ''}');
    final n = int.tryParse((v ?? '').replaceAll(',', ''));
    if (n == null || !mounted) return;
    await _post('/appointments/${a['id']}/payment', tr(context, 'سُجّل الدفع', 'Recorded'), {'feeIqd': n, 'paid': true});
  }

  Future<void> _register(BuildContext context) async {
    final phone = TextEditingController();
    final p = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (c) => Scaffold(
          appBar: AppBar(title: Text(tr(context, 'تسجيل مراجع', 'Register patient'))),
          body: PageBody(maxWidth: 560, children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: DemographicsForm(
                  submitLabel: tr(context, 'تسجيل', 'Register'),
                  extra: Padding(padding: const EdgeInsets.only(top: 12), child: TextField(controller: phone, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: tr(context, 'هاتف المراجع (اختياري)', 'Patient phone (optional)')))),
                  onSubmit: (body) async {
                    final r = await guard(c, () => apiOf(c).post('/patients', {...body, 'orgId': orgId, if (phone.text.trim().isNotEmpty) 'phone': phone.text.trim()}));
                    if (r != null && c.mounted) Navigator.pop(c, r as Map<String, dynamic>);
                  },
                ),
              ),
            ),
          ]),
        ),
      ),
    );
    if (p == null || !context.mounted) return;
    if (p['possibleDuplicate'] == true) {
      toast(context, tr(context, 'قد يكون للمراجع سجل سابق في المنصة؛ اطلب منه مشاركة رمز QR لربط السجلات.', 'This person may already have a record; ask them to share their QR to link records.'));
    }
    final doctorId = await _pickDoctor(context);
    if (doctorId == null || !context.mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => DoctorDetail(userId: doctorId, patientId: p['id'] as String)));
    _reload();
  }

  Future<String?> _pickDoctor(BuildContext context) async {
    final api = apiOf(context);
    final docs = await guard(context, () async => (await api.get('/orgs/$orgId/doctors') as List).cast<Map>());
    if (docs == null || !context.mounted) return null;
    if (docs.length == 1) return docs.first['userId'] as String;
    return showModalBottomSheet<String>(
      context: context,
      builder: (c) => ListView(children: [
        Padding(padding: const EdgeInsets.all(16), child: Text(tr(context, 'احجز له موعدًا مع', 'Book with'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18))),
        for (final d in docs) ListTile(title: Text('${d['fullNameAr']}'), subtitle: Text('${d['specialty'] ?? ''}'), onTap: () => Navigator.pop(c, d['userId'] as String)),
      ]),
    );
  }
}
