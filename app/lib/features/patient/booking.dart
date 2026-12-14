import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

class DoctorSearch extends StatefulWidget {
  const DoctorSearch({super.key});
  @override
  State<DoctorSearch> createState() => _DoctorSearchState();
}

class _DoctorSearchState extends State<DoctorSearch> {
  final q = TextEditingController();
  final specialty = TextEditingController();
  String? gov;
  Key k = UniqueKey();

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Wrap(spacing: 10, runSpacing: 10, children: [
          SizedBox(width: 260, child: TextField(controller: q, decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr(context, 'اسم الطبيب', 'Doctor name')), onSubmitted: (_) => setState(() => k = UniqueKey()))),
          SizedBox(width: 200, child: TextField(controller: specialty, decoration: InputDecoration(hintText: tr(context, 'الاختصاص', 'Specialty')), onSubmitted: (_) => setState(() => k = UniqueKey()))),
          SizedBox(
            width: 180,
            child: DropdownButtonFormField<String>(
              initialValue: gov,
              hint: Text(tr(context, 'كل المحافظات', 'All governorates')),
              items: [DropdownMenuItem<String>(value: null, child: Text(tr(context, 'كل المحافظات', 'All governorates'))), for (final g in governorates) DropdownMenuItem(value: g, child: Text(g))],
              onChanged: (v) => setState(() {
                gov = v;
                k = UniqueKey();
              }),
            ),
          ),
        ]),
      ),
      Expanded(
        child: Loader<Map<String, dynamic>>(
          key: k,
          load: () async => await api.get('/public/doctors', query: {if (q.text.trim().isNotEmpty) 'q': q.text.trim(), if (specialty.text.trim().isNotEmpty) 'specialty': specialty.text.trim(), 'governorate': ?gov}) as Map<String, dynamic>,
          builder: (context, d, reload) {
            final items = (d['items'] as List).cast<Map<String, dynamic>>();
            if (items.isEmpty) return EmptyState(icon: Icons.person_search, title: tr(context, 'لا نتائج', 'No results'), body: tr(context, 'جرّب اختصاصًا أو محافظة أخرى', 'Try another specialty or governorate'));
            return PageBody(onRefresh: reload, children: [
              for (final doc in items)
                Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    leading: const CircleAvatar(child: Icon(Icons.medical_services_outlined)),
                    title: Text(doc['fullNameAr'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${doc['specialty']} · ${doc['governorate']}${doc['consultationFeeIqd'] != null ? ' · ${fmtIqd(doc['consultationFeeIqd'])}' : ''}'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DoctorDetail(userId: doc['userId'] as String))),
                  ),
                ),
            ]);
          },
        ),
      ),
    ]);
  }
}

class DoctorDetail extends StatefulWidget {
  const DoctorDetail({super.key, required this.userId, this.patientId});
  final String userId;
  final String? patientId; // booking on behalf of a dependant / walk-in
  @override
  State<DoctorDetail> createState() => _DoctorDetailState();
}

class _DoctorDetailState extends State<DoctorDetail> {
  String? orgId;
  DateTime day = baghdadNow();
  Key slotsKey = UniqueKey();

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'حجز موعد', 'Book appointment'))),
      body: Loader<Map<String, dynamic>>(
        load: () async => await api.get('/public/doctors/${widget.userId}') as Map<String, dynamic>,
        builder: (context, d, _) {
          final locations = (d['locations'] as List).cast<Map<String, dynamic>>();
          orgId ??= locations.isEmpty ? null : locations.first['id'] as String;
          return PageBody(children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    const CircleAvatar(radius: 28, child: Icon(Icons.medical_services_outlined)),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(d['fullNameAr'] as String, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                        Text('${d['specialty']}${d['subspecialty'] != null ? ' — ${d['subspecialty']}' : ''}'),
                      ]),
                    ),
                    const Icon(Icons.verified, color: Colors.teal),
                  ]),
                  if (d['bio'] != null) ...[const SizedBox(height: 12), Text(d['bio'] as String)],
                  const SizedBox(height: 8),
                  if (d['consultationFeeIqd'] != null) KeyValue(tr(context, 'أجرة الكشف', 'Fee'), fmtIqd(d['consultationFeeIqd'])),
                  if (d['yearsExperience'] != null) KeyValue(tr(context, 'الخبرة', 'Experience'), tr(context, '${d['yearsExperience']} سنة', '${d['yearsExperience']} years')),
                ]),
              ),
            ),
            if (locations.isEmpty)
              EmptyState(icon: Icons.event_busy, title: tr(context, 'لا يستقبل الطبيب حجوزات إلكترونية حاليًّا', 'This doctor is not taking online bookings now'))
            else
              Section(
                title: tr(context, 'اختر العيادة واليوم', 'Choose clinic and day'),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  DropdownButtonFormField<String>(
                    initialValue: orgId,
                    items: [for (final l in locations) DropdownMenuItem(value: l['id'] as String, child: Text('${l['nameAr']} — ${l['city']}'))],
                    onChanged: (v) => setState(() {
                      orgId = v;
                      slotsKey = UniqueKey();
                    }),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 72,
                    child: ListView(scrollDirection: Axis.horizontal, children: [
                      for (var i = 0; i < 14; i++)
                        Builder(builder: (context) {
                          final d0 = baghdadNow().add(Duration(days: i));
                          final sel = dateStr(d0) == dateStr(day);
                          return Padding(
                            padding: const EdgeInsetsDirectional.only(end: 8),
                            child: ChoiceChip(
                              selected: sel,
                              label: Column(mainAxisSize: MainAxisSize.min, children: [Text(i == 0 ? tr(context, 'اليوم', 'Today') : '${d0.day}/${d0.month}'), Text(_weekday(context, d0.weekday), style: const TextStyle(fontSize: 11))]),
                              onSelected: (_) => setState(() {
                                day = d0;
                                slotsKey = UniqueKey();
                              }),
                            ),
                          );
                        }),
                    ]),
                  ),
                  const SizedBox(height: 12),
                  Loader<Map<String, dynamic>>(
                    key: slotsKey,
                    load: () async => await api.get('/public/doctors/${widget.userId}/slots', query: {'orgId': orgId!, 'date': dateStr(day)}) as Map<String, dynamic>,
                    builder: (context, s, reload) {
                      final slots = (s['slots'] as List).cast<Map<String, dynamic>>();
                      if (slots.isEmpty) return Text(tr(context, 'لا أوقات متاحة في هذا اليوم', 'No times available on this day'));
                      if (s['mode'] == 'QUEUE') {
                        return Column(children: [
                          for (final sl in slots)
                            Card(
                              color: EnkColors.teal.withValues(alpha: 0.06),
                              child: ListTile(
                                leading: CircleAvatar(backgroundColor: EnkColors.teal, child: Text('${sl['nextTurn']}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
                                title: Text(tr(context, 'دورك رقم ${sl['nextTurn']} · فترة ${sl['window']}', 'Turn ${sl['nextTurn']} · ${sl['window']}')),
                                subtitle: Text(tr(context, 'الحضور تقريبًا الساعة ${sl['estimatedTime']} — العيادة بأسبقية الحضور، متبقٍ ${sl['remaining']} دورًا', 'Arrive around ${sl['estimatedTime']} — ${sl['remaining']} turns left')),
                                trailing: FilledButton(onPressed: () => _book(sl, reload), child: Text(tr(context, 'احجز دوري', 'Take a turn'))),
                              ),
                            ),
                        ]);
                      }
                      return Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final sl in slots) ActionChip(label: Text(sl['localTime'] as String), onPressed: () => _book(sl, reload)),
                      ]);
                    },
                  ),
                ]),
              ),
          ]);
        },
      ),
    );
  }

  String _weekday(BuildContext c, int w) {
    const ar = ['الإثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت', 'الأحد'];
    const en = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return tr(c, ar[w - 1], en[w - 1]);
  }

  Future<void> _book(Map<String, dynamic> slot, Future<void> Function() reload) async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(slot['queue'] == true
            ? tr(context, 'تأكيد حجز الدور رقم ${slot['nextTurn']} (الحضور نحو ${slot['estimatedTime']})', 'Confirm turn ${slot['nextTurn']}')
            : tr(context, 'تأكيد الحجز في ${slot['localTime']}', 'Confirm booking at ${slot['localTime']}')),
        content: TextField(controller: reason, maxLines: 2, decoration: InputDecoration(labelText: tr(context, 'سبب الزيارة (اختياري)', 'Reason (optional)'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr(context, 'تراجع', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr(context, 'احجز', 'Book'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    // The same key is reused if the user taps again after a dropped connection.
    final key = Api.newKey();
    final r = await guard(
      context,
      () => apiOf(context).post('/appointments', {
        'doctorUserId': widget.userId,
        'orgId': orgId,
        'startsAt': slot['startsAt'],
        'patientId': ?widget.patientId,
        if (reason.text.trim().isNotEmpty) 'reason': reason.text.trim(),
        'idempotencyKey': key,
      }),
      success: tr(context, 'تم الحجز، ستصلك رسالة تذكير قبل الموعد', 'Booked — you will get a reminder'),
    );
    if (r != null && mounted) Navigator.pop(context);
    if (r == null) await reload();
  }
}
