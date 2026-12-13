import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../common/scan_input.dart';
import '../dental/dental_chart.dart';
import '../clinic/follow_ups.dart';
import '../org/walk_in.dart';
import 'medical_card.dart';
import 'patient_chart.dart';

/// The doctor's live clinic board: who is booked, who is in the waiting room,
/// who is in the examination room, pending requests, today's money and agenda.
class ClinicCockpit extends StatefulWidget {
  const ClinicCockpit({super.key, this.dental = false});
  final bool dental;
  @override
  State<ClinicCockpit> createState() => _ClinicCockpitState();
}

class _ClinicCockpitState extends State<ClinicCockpit> {
  DateTime day = baghdadNow();
  Map<String, dynamic>? data;
  Object? error;
  String filter = 'ALL';
  Timer? timer;
  late final Session session = context.read<Session>();

  @override
  void initState() {
    super.initState();
    _load();
    session.on('notification:new', _onEvent);
    timer = Timer.periodic(const Duration(seconds: 30), (_) => _load()); // live refresh
  }

  void _onEvent(dynamic _) => _load();

  @override
  void dispose() {
    timer?.cancel();
    session.off('notification:new', _onEvent);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await session.api.get('/clinic/board', query: {'date': dateStr(day)}) as Map<String, dynamic>;
      if (mounted) {
        setState(() {
          data = d;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  Future<void> _openChart(Map<String, dynamic> v) async {
    final id = (v['patient'] as Map)['id'] as String;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => widget.dental ? DentalChartScreen(patientId: id, appointment: v) : PatientChartScreen(patientId: id, appointment: v)));
    await _load();
  }

  /// Seat a waiting patient in a dental chair and start the session.
  Future<void> _seat(Map<String, dynamic> v, {int? chair}) async {
    final chairs = (data?['chairs'] as int?) ?? 1;
    final busy = ((data?['visits'] as List?) ?? const []).cast<Map<String, dynamic>>().where((x) => x['status'] == 'IN_EXAM').map((x) => x['chair']).toSet();
    var c = chair;
    if (c == null) {
      final free = [for (var i = 1; i <= chairs; i++) if (!busy.contains(i)) i];
      if (free.length == 1) {
        c = free.first;
      } else {
        c = await showDialog<int>(
          context: context,
          builder: (d) => SimpleDialog(
            title: Text(tr(context, 'اختر الكرسي', 'Choose a chair')),
            children: [
              for (var i = 1; i <= chairs; i++)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(d, i),
                  child: Text('${tr(context, 'كرسي', 'Chair')} $i${busy.contains(i) ? ' — ${tr(context, 'مشغول', 'busy')}' : ''}'),
                ),
            ],
          ),
        );
      }
    }
    if (c == null || !mounted) return;
    final seated = await guard(context, () => session.api.post('/appointments/${v['id']}/chair', {'chair': c}));
    if (seated == null || !mounted) return;
    await _act('/appointments/${v['id']}/start-exam', null, tr(context, 'دخل المراجع إلى كرسي $c', 'Seated in chair $c'));
  }

  Widget _chairs(List<Map<String, dynamic>> visits) {
    final chairs = (data?['chairs'] as int?) ?? 1;
    final waiting = visits.where((v) => v['status'] == 'CHECKED_IN').toList();
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth > 640 ? (c.maxWidth - 10) / 2 : c.maxWidth;
      return Wrap(spacing: 10, runSpacing: 10, children: [
        for (var i = 1; i <= chairs; i++)
          Builder(builder: (context) {
            final inChair = visits.where((v) => v['status'] == 'IN_EXAM' && v['chair'] == i).firstOrNull;
            final busy = inChair != null;
            final color = busy ? EnkColors.teal : EnkColors.success;
            final p = inChair?['patient'] as Map?;
            return SizedBox(
              width: w,
              child: Card(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: color.withValues(alpha: 0.45), width: 1.5)),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      Icon(Icons.event_seat_rounded, color: color),
                      const SizedBox(width: 6),
                      Expanded(child: Text('${tr(context, 'كرسي الأسنان', 'Dental chair')} $i', style: const TextStyle(fontWeight: FontWeight.w800))),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
                        child: Text(busy ? tr(context, 'مشغول', 'Busy') : tr(context, 'متاح', 'Free'), style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12)),
                      ),
                    ]),
                    const SizedBox(height: 10),
                    if (busy) ...[
                      Text('${p!['firstNameAr']} ${p['lastNameAr']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                      if (inChair['reason'] != null) Text('${inChair['reason']}', style: const TextStyle(fontSize: 12.5)),
                      if (inChair['examStartedAt'] != null) Text(tr(context, 'منذ ${DateTime.now().toUtc().difference(DateTime.parse(inChair['examStartedAt'] as String)).inMinutes} دقيقة', 'For ${DateTime.now().toUtc().difference(DateTime.parse(inChair['examStartedAt'] as String)).inMinutes} min'), style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                      const SizedBox(height: 10),
                      Row(children: [
                        Expanded(child: FilledButton.icon(icon: const Icon(Icons.grid_view_rounded, size: 18), label: Text(tr(context, 'متابعة الجلسة والمخطط', 'Session & chart')), onPressed: () => _openChart(inChair))),
                        const SizedBox(width: 6),
                        IconButton.filledTonal(tooltip: tr(context, 'إنهاء الجلسة', 'Finish'), icon: const Icon(Icons.task_alt_rounded), onPressed: () => _finish(inChair)),
                      ]),
                    ] else if (waiting.isNotEmpty) ...[
                      Text(tr(context, 'التالي: ${(waiting.first['patient'] as Map)['firstNameAr']} ${(waiting.first['patient'] as Map)['lastNameAr']}', 'Next: ${(waiting.first['patient'] as Map)['firstNameAr']}'), style: const TextStyle(fontWeight: FontWeight.w600)),
                      if (waiting.first['reason'] != null) Text('${waiting.first['reason']}', style: const TextStyle(fontSize: 12.5)),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(icon: const Icon(Icons.login_rounded, size: 18), label: Text(tr(context, 'إدخال المريض للكرسي $i', 'Seat in chair $i')), onPressed: () => _seat(waiting.first, chair: i)),
                    ] else
                      Text(tr(context, 'لا أحد في صالة الانتظار', 'Nobody waiting'), style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  ]),
                ),
              ),
            );
          }),
      ]);
    });
  }

  Future<void> _act(String path, [Object? body, String? ok]) async {
    final r = await guard(context, () => session.api.post(path, body), success: ok);
    if (r != null) await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (data == null) {
      return error != null
          ? EmptyState(icon: Icons.cloud_off, title: errorText(context, error!), action: OutlinedButton(onPressed: _load, child: Text(tr(context, 'إعادة المحاولة', 'Retry'))))
          : const Padding(padding: EdgeInsets.all(16), child: Skeleton());
    }
    final st = data!['stats'] as Map<String, dynamic>;
    final visits = (data!['visits'] as List).cast<Map<String, dynamic>>();
    final requests = (data!['requests'] as List).cast<Map<String, dynamic>>();
    final agenda = (data!['agenda'] as List).cast<Map<String, dynamic>>();
    final shown = filter == 'ALL' ? visits : visits.where((v) => v['status'] == filter).toList();
    final isToday = dateStr(day) == dateStr(baghdadNow());

    return PageBody(maxWidth: 1100, onRefresh: _load, children: [
      // Header
      Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr(context, 'أهلًا ${session.name}', 'Welcome ${session.name}'), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            Text(
              tr(context, 'لديك ${st['total']} مراجعًا ${isToday ? 'اليوم' : 'في هذا اليوم'}، منهم ${st['waiting']} في صالة الانتظار', 'You have ${st['total']} patients, ${st['waiting']} in the waiting room'),
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ]),
        ),
      ]),
      Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton.icon(icon: const Icon(Icons.person_add_alt_1_rounded), label: Text(tr(context, 'ملف مريض جديد', 'New patient file')), onPressed: _newPatient),
        FilledButton.tonalIcon(icon: const Icon(Icons.playlist_add_rounded), label: Text(tr(context, 'مراجع بدون حجز', 'Walk-in')), onPressed: _walkIn),
        FilledButton.tonalIcon(icon: const Icon(Icons.qr_code_scanner_rounded), label: Text(tr(context, 'فتح ملف بالرمز', 'Open by code')), onPressed: _openByCode),
        OutlinedButton.icon(icon: const Icon(Icons.event_note_rounded), label: Text(tr(context, 'تذكير جديد', 'New reminder')), onPressed: () => addAgendaItem(context, _load)),
        OutlinedButton.icon(icon: const Icon(Icons.event_repeat_rounded), label: Text(tr(context, 'المراجعات', 'Follow-ups')), onPressed: _followUps),
      ]),

      // Day selector
      Card(
        child: Row(children: [
          IconButton(tooltip: tr(context, 'اليوم السابق', 'Previous day'), icon: const Icon(Icons.navigate_before), onPressed: () => setState(() {
                day = day.subtract(const Duration(days: 1));
                data = null;
                _load();
              })),
          Expanded(
            child: InkWell(
              onTap: () async {
                final d = await showDatePicker(context: context, firstDate: DateTime(2026), lastDate: DateTime(2030), initialDate: day);
                if (d != null) {
                  setState(() {
                    day = d;
                    data = null;
                  });
                  _load();
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text('${isToday ? '${tr(context, 'اليوم', 'Today')} · ' : ''}${fmtDate(context, '${dateStr(day)}T09:00:00Z')}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              ),
            ),
          ),
          IconButton(tooltip: tr(context, 'اليوم التالي', 'Next day'), icon: const Icon(Icons.navigate_next), onPressed: () => setState(() {
                day = day.add(const Duration(days: 1));
                data = null;
                _load();
              })),
        ]),
      ),

      // KPI tiles
      LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth > 900 ? 6 : (c.maxWidth > 560 ? 3 : 2);
        final w = (c.maxWidth - (cols - 1) * 10) / cols;
        Widget tile(IconData icon, Color color, String label, String value, [String? sub]) => SizedBox(
              width: w,
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Container(padding: const EdgeInsets.all(8), decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)), child: Icon(icon, color: color, size: 20)),
                      const Spacer(),
                      Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                    ]),
                    const SizedBox(height: 8),
                    Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
                    if (sub != null) Text(sub, style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  ]),
                ),
              ),
            );
        return Wrap(spacing: 10, runSpacing: 10, children: [
          tile(Icons.groups_rounded, EnkColors.lapis, tr(context, 'مراجعو اليوم', 'Patients'), '${st['total']}', tr(context, '${st['booked']} محجوز', '${st['booked']} booked')),
          tile(Icons.weekend_rounded, EnkColors.warning, tr(context, 'في صالة الانتظار', 'Waiting room'), '${st['waiting']}', st['avgWaitMinutes'] == null ? null : tr(context, 'متوسط الانتظار ${st['avgWaitMinutes']} د', 'Avg wait ${st['avgWaitMinutes']} min')),
          tile(Icons.meeting_room_rounded, EnkColors.teal, widget.dental ? tr(context, 'على الكرسي', 'In the chair') : tr(context, 'داخل غرفة الفحص', 'In exam room'), '${st['inExam']}'),
          tile(Icons.task_alt_rounded, EnkColors.success, widget.dental ? tr(context, 'أنهوا الجلسة', 'Done') : tr(context, 'تم الكشف', 'Seen'), '${st['completed']}', st['noShow'] > 0 ? tr(context, '${st['noShow']} لم يحضر', '${st['noShow']} no-show') : null),
          tile(Icons.payments_rounded, EnkColors.gold, tr(context, 'إيراد اليوم', 'Today’s income'), fmtIqd(st['revenuePaidIqd']), st['revenueUnpaidIqd'] > 0 ? tr(context, 'غير محصّل ${fmtIqd(st['revenueUnpaidIqd'])}', 'Unpaid ${fmtIqd(st['revenueUnpaidIqd'])}') : null),
          widget.dental
              ? tile(Icons.healing_rounded, const Color(0xFF8E44D8), tr(context, 'الجلسات العلاجية', 'Treatment sessions'), '${st['treatmentSessions'] ?? 0}', tr(context, 'أقساط اليوم ${fmtIqd(st['treatmentPaymentsIqd'] ?? 0)}', 'Instalments ${fmtIqd(st['treatmentPaymentsIqd'] ?? 0)}'))
              : tile(Icons.biotech_rounded, const Color(0xFF0277BD), tr(context, 'نتائج جاهزة', 'Results ready'), '${st['resultsReady']}', tr(context, '${st['investigationsOpen']} فحص قيد الإنجاز', '${st['investigationsOpen']} in progress')),
        ]);
      }),

      // Pending requests
      if (requests.isNotEmpty)
        Section(
          title: tr(context, 'طلبات الحجز (${requests.length})', 'Booking requests (${requests.length})'),
          child: Column(children: [
            for (final r in requests)
              _PatientRow(
                v: r,
                trailing: Wrap(spacing: 4, children: [
                  FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 38)), onPressed: () => _act('/appointments/${r['id']}/accept', null, tr(context, 'تم قبول الحجز', 'Accepted')), child: Text(tr(context, 'قبول', 'Accept'))),
                  if (r['status'] == 'REQUESTED')
                    OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 38)), onPressed: () => _act('/appointments/${r['id']}/waitlist', null, tr(context, 'أُضيف إلى قائمة الانتظار', 'Wait-listed')), child: Text(tr(context, 'انتظار', 'Wait-list'))),
                  IconButton(tooltip: tr(context, 'رفض', 'Decline'), icon: const Icon(Icons.close, color: EnkColors.danger), onPressed: () => _cancel(r)),
                ]),
                subtitle: '${fmtDate(context, r['startsAt'])} · ${fmtTime(r['startsAt'])}${r['status'] == 'WAITLISTED' ? ' · ${tr(context, 'قائمة الانتظار', 'wait-list')}' : ''}',
              ),
          ]),
        ),

      if (widget.dental) Section(title: tr(context, 'كراسي الأسنان', 'Dental chairs'), child: _chairs(visits)),

      // Live queue
      Section(
        title: tr(context, 'طابور المراجعين', 'Patient queue'),
        trailing: Icon(Icons.sensors_rounded, color: EnkColors.success.withValues(alpha: 0.8), size: 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<String>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: 'ALL', label: Text('${tr(context, 'الكل', 'All')} ${visits.length}')),
                ButtonSegment(value: 'CHECKED_IN', label: Text('${tr(context, 'في الصالة', 'Waiting')} ${st['waiting']}')),
                ButtonSegment(value: 'IN_EXAM', label: Text('${tr(context, 'داخل الفحص', 'In exam')} ${st['inExam']}')),
                ButtonSegment(value: 'BOOKED', label: Text('${tr(context, 'محجوز', 'Booked')} ${st['booked']}')),
                ButtonSegment(value: 'COMPLETED', label: Text('${tr(context, 'مكتمل', 'Done')} ${st['completed']}')),
              ],
              selected: {filter},
              onSelectionChanged: (v) => setState(() => filter = v.first),
            ),
          ),
          const SizedBox(height: 8),
          if (shown.isEmpty)
            EmptyState(icon: Icons.event_available_rounded, title: tr(context, 'لا مراجعين هنا', 'Nobody here'))
          else
            for (final v in shown) _queueRow(v),
        ]),
      ),

      // Agenda
      Section(
        title: tr(context, 'تنبيهاتي القادمة', 'My upcoming reminders'),
        trailing: IconButton(icon: const Icon(Icons.add_alert_rounded), onPressed: () => addAgendaItem(context, _load)),
        child: agenda.isEmpty
            ? Text(tr(context, 'لا عمليات أو مواعيد خاصة خلال الأسبوع', 'Nothing scheduled this week'), style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant))
            : Column(children: [for (final a in agenda) AgendaTile(a: a, onChanged: _load)]),
      ),
    ]);
  }

  Widget _queueRow(Map<String, dynamic> v) {
    final status = v['status'] as String;
    final (String label, IconData icon, String path)? next = switch (status) {
      'BOOKED' => (tr(context, 'وصل', 'Arrived'), Icons.how_to_reg_rounded, '/appointments/${v['id']}/check-in'),
      'CHECKED_IN' => widget.dental ? (tr(context, 'إلى الكرسي', 'To chair'), Icons.event_seat_rounded, 'seat') : (tr(context, 'أدخِله للفحص', 'Call in'), Icons.meeting_room_rounded, '/appointments/${v['id']}/start-exam'),
      'IN_EXAM' => (tr(context, 'إنهاء الكشف', 'Finish'), Icons.task_alt_rounded, '/appointments/${v['id']}/complete'),
      _ => null,
    };
    final fee = v['feeIqd'] as int?;
    return _PatientRow(
      v: v,
      highlight: status == 'IN_EXAM',
      subtitle: [
        fmtTime(v['startsAt']),
        if (v['queueNumber'] != null) tr(context, 'دور ${v['queueNumber']}', 'No. ${v['queueNumber']}'),
        if (v['walkIn'] == true) tr(context, 'بدون حجز', 'walk-in'),
        if (v['chair'] != null && v['status'] == 'IN_EXAM') tr(context, 'كرسي ${v['chair']}', 'Chair ${v['chair']}'),
        v['visitType'] == 'FOLLOW_UP' ? tr(context, 'مراجعة', 'Follow-up') : tr(context, 'كشف جديد', 'New visit'),
        if (fee != null) '${fmtIqd(fee)} ${v['paid'] == true ? '✓' : ''}',
        if (v['reason'] != null) '${v['reason']}',
      ].join(' · '),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (next != null)
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 38), padding: const EdgeInsets.symmetric(horizontal: 12)),
            icon: Icon(next.$2, size: 18),
            label: Text(next.$1),
            onPressed: () => next.$3 == 'seat' ? _seat(v) : (next.$3.endsWith('/complete') ? _finish(v) : _act(next.$3)),
          )
        else
          StatusChip(status),
        PopupMenuButton<String>(
          itemBuilder: (_) => [
            PopupMenuItem(value: 'chart', child: Text(widget.dental ? tr(context, 'مخطط الأسنان', 'Dental chart') : tr(context, 'فتح الملف الطبي', 'Open chart'))),
            PopupMenuItem(value: 'card', child: Text(tr(context, 'البطاقة والباركود', 'Card & barcode'))),
            PopupMenuItem(value: 'pay', child: Text(tr(context, 'الكشفية والدفع', 'Fee & payment'))),
            if (status != 'CANCELLED') PopupMenuItem(value: 'followup', child: Text(tr(context, 'تحديد موعد المراجعة', 'Set follow-up'))),
            if (status == 'CHECKED_IN') PopupMenuItem(value: 'up', child: Text(tr(context, 'تقديم الدور', 'Move up'))),
            if (['BOOKED', 'CHECKED_IN'].contains(status)) PopupMenuItem(value: 'noshow', child: Text(tr(context, 'لم يحضر', 'No-show'))),
            if (['BOOKED', 'CHECKED_IN'].contains(status)) PopupMenuItem(value: 'wait', child: Text(tr(context, 'نقل إلى قائمة الانتظار', 'Move to wait-list'))),
            if (['BOOKED', 'CHECKED_IN', 'IN_EXAM'].contains(status)) PopupMenuItem(value: 'cancel', child: Text(tr(context, 'إلغاء الحجز', 'Cancel booking'))),
          ],
          onSelected: (x) async {
            final p = v['patient'] as Map<String, dynamic>;
            switch (x) {
              case 'chart':
                await _openChart(v);
              case 'card':
                await Navigator.push(context, MaterialPageRoute(builder: (_) => MedicalCardScreen(patient: p)));
              case 'pay':
                await _payment(v);
              case 'followup':
                await showFollowUpSheet(context, appointmentId: v['id'] as String, patientName: '${p['firstNameAr']} ${p['lastNameAr']}');
                await _load();
              case 'up':
                await _act('/appointments/${v['id']}/queue-move', {'direction': 'up'});
              case 'noshow':
                await _act('/appointments/${v['id']}/no-show');
              case 'wait':
                await _act('/appointments/${v['id']}/waitlist');
              case 'cancel':
                await _cancel(v);
            }
          },
        ),
      ]),
      onTap: () => _openChart(v),
    );
  }

  Future<void> _cancel(Map<String, dynamic> v) async {
    if (!await confirm(context, tr(context, 'إلغاء الحجز؟', 'Cancel booking?'), tr(context, 'سيُبلَّغ المراجع بالإلغاء.', 'The patient will be notified.'), danger: true)) return;
    if (!mounted) return;
    await _act('/appointments/${v['id']}/cancel', {}, tr(context, 'أُلغي الحجز', 'Cancelled'));
  }

  Future<void> _payment(Map<String, dynamic> v) async {
    final fee = TextEditingController(text: '${v['feeIqd'] ?? ''}');
    bool paid = v['paid'] == true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(tr(context, 'الكشفية', 'Consultation fee')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: fee, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'المبلغ بالدينار (0 للمراجعة المجانية)', 'Amount in IQD (0 = free follow-up)'))),
            const SizedBox(height: 8),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(tr(context, 'تم الدفع', 'Paid')), value: paid, onChanged: (x) => set(() => paid = x)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr(context, 'تراجع', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr(context, 'حفظ', 'Save'))),
          ],
        ),
      ),
    );
    if (ok == true && mounted) await _act('/appointments/${v['id']}/payment', {'feeIqd': int.tryParse(fee.text) ?? 0, 'paid': paid}, tr(context, 'حُفظ', 'Saved'));
  }

  /// Finishing a visit asks straight away when the patient should come back.
  Future<void> _finish(Map<String, dynamic> v) async {
    final r = await guard(context, () => session.api.post('/appointments/${v['id']}/complete'), success: tr(context, 'انتهى الكشف', 'Visit finished'));
    if (r == null || !mounted) return;
    final p = v['patient'] as Map<String, dynamic>;
    await showFollowUpSheet(context, appointmentId: v['id'] as String, patientName: '${p['firstNameAr']} ${p['lastNameAr']}');
    await _load();
  }

  Future<void> _followUps() async {
    final orgs = session.orgsWithRoles(['DOCTOR', 'DENTIST']);
    if (orgs.isEmpty) return toast(context, tr(context, 'أنشئ عيادتك أولًا من «منشأتي»', 'Create your clinic first'), error: true);
    await Navigator.push(context, MaterialPageRoute(builder: (_) => FollowUpsScreen(orgId: orgs.first['id'] as String)));
  }

  Future<void> _newPatient() async {
    final orgs = session.orgsWithRoles(['DOCTOR', 'DENTIST']);
    if (orgs.isEmpty) return toast(context, tr(context, 'أنشئ عيادتك أولًا من «منشأتي»', 'Create your clinic first'), error: true);
    await Navigator.push(context, MaterialPageRoute(builder: (_) => NewPatientFileScreen(orgId: orgs.first['id'] as String, dental: widget.dental)));
    await _load();
  }

  Future<void> _walkIn() async {
    final orgs = session.orgsWithRoles(['DOCTOR', 'DENTIST']);
    if (orgs.isEmpty) return toast(context, tr(context, 'أنشئ عيادتك أولًا من «منشأتي»', 'Create your clinic first'), error: true);
    final r = await showWalkIn(context, orgId: orgs.first['id'] as String, doctorUserId: session.me?['id'] as String?);
    if (r != null && mounted) {
      toast(context, tr(context, 'أُضيف إلى صالة الانتظار — دوره ${r['queueNumber']}', 'Added — number ${r['queueNumber']}'));
      await _load();
    }
  }

  Future<void> _openByCode() async {
    final code = await scanOrPasteCode(context, title: tr(context, 'رمز مشاركة المريض', 'Patient share code'));
    if (code == null || !mounted) return;
    final r = await guard(context, () => session.api.post('/patients/share/redeem', {'token': code}));
    if (r != null && mounted) {
      final id = (r as Map)['patientId'] as String;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => widget.dental ? DentalChartScreen(patientId: id) : PatientChartScreen(patientId: id)));
    }
  }
}

class _PatientRow extends StatelessWidget {
  const _PatientRow({required this.v, required this.subtitle, required this.trailing, this.onTap, this.highlight = false});
  final Map<String, dynamic> v;
  final String subtitle;
  final Widget trailing;
  final VoidCallback? onTap;
  final bool highlight;
  @override
  Widget build(BuildContext context) {
    final p = v['patient'] as Map<String, dynamic>;
    final name = '${p['firstNameAr']} ${p['lastNameAr']}';
    final color = switch (v['status']) {
      'IN_EXAM' => EnkColors.teal,
      'CHECKED_IN' => EnkColors.warning,
      'COMPLETED' => EnkColors.success,
      'REQUESTED' || 'WAITLISTED' => const Color(0xFF6D4CC2),
      'CANCELLED' || 'NO_SHOW' => EnkColors.danger,
      _ => EnkColors.lapis,
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: highlight ? EnkColors.teal.withValues(alpha: 0.06) : null,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: highlight ? EnkColors.teal.withValues(alpha: 0.4) : Theme.of(context).dividerColor.withValues(alpha: 0.4)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(children: [
            CircleAvatar(backgroundColor: color.withValues(alpha: 0.14), child: Text(name.characters.first, style: TextStyle(color: color, fontWeight: FontWeight.w700))),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text('${p['enkiduId']}', textDirection: TextDirection.ltr, style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                Text(subtitle, style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ]),
            ),
            trailing,
          ]),
        ),
      ),
    );
  }
}

class AgendaTile extends StatelessWidget {
  const AgendaTile({super.key, required this.a, required this.onChanged});
  final Map<String, dynamic> a;
  final Future<void> Function() onChanged;
  static const kinds = {'SURGERY': ['عملية', 'Surgery'], 'MEETING': ['اجتماع', 'Meeting'], 'CALL': ['اتصال', 'Call'], 'OTHER': ['أخرى', 'Other']};
  @override
  Widget build(BuildContext context) {
    final k = kinds[a['kind']] ?? kinds['OTHER']!;
    final done = a['doneAt'] != null;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: (a['kind'] == 'SURGERY' ? EnkColors.danger : EnkColors.lapis).withValues(alpha: 0.12),
        child: Icon(a['kind'] == 'SURGERY' ? Icons.local_hospital_rounded : Icons.event_rounded, color: a['kind'] == 'SURGERY' ? EnkColors.danger : EnkColors.lapis),
      ),
      title: Text('${tr(context, k[0], k[1])}: ${a['title']}', style: TextStyle(fontWeight: FontWeight.w600, decoration: done ? TextDecoration.lineThrough : null)),
      subtitle: Text([fmtDateTime(context, a['at']), if (a['location'] != null) a['location'] as String].join(' · ')),
      trailing: done
          ? const Icon(Icons.check, color: EnkColors.success)
          : IconButton(
              tooltip: tr(context, 'تم', 'Done'),
              icon: const Icon(Icons.check_circle_outline),
              onPressed: () async {
                await guard(context, () => apiOf(context).patch('/doctors/me/agenda/${a['id']}/done'));
                await onChanged();
              },
            ),
    );
  }
}

/// Add a surgery / meeting reminder to the doctor's agenda.
Future<void> addAgendaItem(BuildContext context, Future<void> Function() onDone) async {
  final title = TextEditingController();
  final location = TextEditingController();
  String kind = 'SURGERY';
  DateTime date = baghdadNow().add(const Duration(days: 1));
  TimeOfDay time = const TimeOfDay(hour: 9, minute: 0);
  int remind = 24 * 60;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text(tr(context, 'تذكير جديد', 'New reminder')),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: 'SURGERY', label: Text(tr(context, 'عملية', 'Surgery'))),
                  ButtonSegment(value: 'MEETING', label: Text(tr(context, 'اجتماع', 'Meeting'))),
                  ButtonSegment(value: 'OTHER', label: Text(tr(context, 'أخرى', 'Other'))),
                ],
                selected: {kind},
                onSelectionChanged: (v) => set(() => kind = v.first),
              ),
              const SizedBox(height: 10),
              TextField(controller: title, decoration: InputDecoration(labelText: tr(context, 'العنوان، مثل: عملية مرارة للمريض فلان', 'Title'))),
              const SizedBox(height: 10),
              TextField(controller: location, decoration: InputDecoration(labelText: tr(context, 'المكان، مثل: مستشفى ابن البيطار', 'Place'))),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final d = await showDatePicker(context: c, firstDate: DateTime.now(), lastDate: DateTime(2030), initialDate: date);
                      if (d != null) set(() => date = d);
                    },
                    child: Text(dateStr(date)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final t = await showTimePicker(context: c, initialTime: time);
                      if (t != null) set(() => time = t);
                    },
                    child: Text(time.format(c)),
                  ),
                ),
              ]),
              const SizedBox(height: 10),
              DropdownButtonFormField<int>(
                initialValue: remind,
                decoration: InputDecoration(labelText: tr(context, 'نبّهني قبل', 'Remind me')),
                items: [
                  DropdownMenuItem(value: 60, child: Text(tr(context, 'بساعة', '1 hour before'))),
                  DropdownMenuItem(value: 180, child: Text(tr(context, 'بثلاث ساعات', '3 hours before'))),
                  DropdownMenuItem(value: 1440, child: Text(tr(context, 'بيوم', '1 day before'))),
                  DropdownMenuItem(value: 2880, child: Text(tr(context, 'بيومين', '2 days before'))),
                ],
                onChanged: (v) => set(() => remind = v!),
              ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr(context, 'تراجع', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr(context, 'حفظ', 'Save'))),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted || title.text.trim().length < 2) return;
  // Baghdad wall time → UTC
  final at = DateTime.utc(date.year, date.month, date.day, time.hour, time.minute).subtract(const Duration(hours: 3));
  await guard(
    context,
    () => apiOf(context).post('/doctors/me/agenda', {'kind': kind, 'title': title.text.trim(), if (location.text.trim().isNotEmpty) 'location': location.text.trim(), 'at': at.toIso8601String(), 'remindMinutes': remind}),
    success: tr(context, 'أُضيف التذكير', 'Reminder added'),
  );
  await onDone();
}
