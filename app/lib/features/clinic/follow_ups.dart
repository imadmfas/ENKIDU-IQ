import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

const _whatsGreen = Color(0xFF128C4A);

/// Arabic count of days with the right noun form (يوم، يومين، ٣ أيام، ١٢ يومًا).
String daysAr(int n) => n == 1 ? 'يوم واحد' : n == 2 ? 'يومين' : (n >= 3 && n <= 10) ? '$n أيام' : '$n يومًا';

/// Keeps a phone number left-to-right inside Arabic text.
String ltr(String s) => '\u2066$s\u2069';

/// Opens a link outside the app (WhatsApp, phone dialer, maps).
Future<bool> openExternal(BuildContext context, String? url) async {
  if (url == null || url.isEmpty) {
    toast(context, tr(context, 'لا يوجد رقم أو رابط', 'No number or link'), error: true);
    return false;
  }
  final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) toast(context, tr(context, 'تعذّر فتح الرابط على هذا الجهاز', 'Could not open the link'), error: true);
  return ok;
}

/// Sends the prepared reminder from the clinic's own WhatsApp, then records that it was sent.
Future<void> sendFollowUpOnWhatsApp(BuildContext context, Map item) async {
  final ok = await openExternal(context, item['waLink'] as String?);
  if (ok && context.mounted) {
    await context.read<Session>().api.post('/appointments/${item['id']}/whatsapp-sent');
  }
}

/// Asks the doctor when the patient should come back. Returns the follow-up, or null.
Future<Map<String, dynamic>?> showFollowUpSheet(BuildContext context, {required String appointmentId, required String patientName}) async {
  final r = await showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _FollowUpSheet(appointmentId: appointmentId, patientName: patientName),
  );
  if (r != null && context.mounted) await _showResult(context, r);
  return r;
}

Future<void> _showResult(BuildContext context, Map<String, dynamic> r) async {
  final automatic = r['whatsappAutomatic'] == true;
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      icon: const Icon(Icons.event_repeat_rounded, color: EnkColors.teal, size: 36),
      title: Text(tr(c, 'حُدِّد موعد المراجعة', 'Follow-up set')),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${r['patientName']}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        const SizedBox(height: 6),
        Text('${r['date']} · ${r['time']}', textAlign: TextAlign.center, textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: EnkColors.teal)),
        Text(tr(c, 'بعد ${daysAr(r['daysLeft'] as int)}', 'In ${r['daysLeft']} days'), textAlign: TextAlign.center),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: Theme.of(c).colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
          child: Text(
            r['waLink'] == null
                ? tr(c, 'لا يوجد رقم هاتف في ملف المريض، فيصله التذكير داخل التطبيق إن كان له حساب. أضف رقمه في ملفه ليصله التذكير على واتساب.', 'No phone on file: in-app reminder only. Add a number to enable WhatsApp.')
                : automatic
                ? tr(c, 'سيصل المريض تذكير تلقائي عبر واتساب وفي التطبيق قبل الموعد بيوم.', 'The patient gets an automatic WhatsApp and in-app reminder a day before.')
                : tr(c, 'سيصل المريض تذكير داخل التطبيق قبل الموعد. ولإبلاغه الآن على واتساب اضغط الزر أدناه، فتُفتح المحادثة برسالة جاهزة.', 'The patient gets an in-app reminder. Tap below to tell them now on WhatsApp with a ready message.'),
            style: const TextStyle(fontSize: 12.5),
          ),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: Text(tr(c, 'تم', 'Done'))),
        if (r['waLink'] != null)
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: _whatsGreen),
            icon: const Icon(Icons.chat_rounded),
            label: Text(tr(c, 'إبلاغه عبر واتساب', 'Send on WhatsApp')),
            onPressed: () async {
              await sendFollowUpOnWhatsApp(c, r);
              if (c.mounted) Navigator.pop(c);
            },
          ),
      ],
    ),
  );
}

class _FollowUpSheet extends StatefulWidget {
  const _FollowUpSheet({required this.appointmentId, required this.patientName});
  final String appointmentId;
  final String patientName;
  @override
  State<_FollowUpSheet> createState() => _FollowUpSheetState();
}

class _FollowUpSheetState extends State<_FollowUpSheet> {
  int? days = 14;
  DateTime? date;
  TimeOfDay? time;
  final note = TextEditingController();
  bool busy = false;

  static const presets = [3, 7, 10, 14, 20, 30, 45, 60, 90];

  DateTime get target => date ?? baghdadNow().add(Duration(days: days ?? 14));

  Future<void> _save() async {
    setState(() => busy = true);
    final body = {
      if (date != null) 'date': dateStr(date!) else 'afterDays': days,
      if (time != null) 'time': '${time!.hour.toString().padLeft(2, '0')}:${time!.minute.toString().padLeft(2, '0')}',
      if (note.text.trim().isNotEmpty) 'note': note.text.trim(),
    };
    final r = await guard(context, () => context.read<Session>().api.post('/appointments/${widget.appointmentId}/follow-up', body));
    if (!mounted) return;
    setState(() => busy = false);
    if (r != null) Navigator.pop(context, (r as Map).cast<String, dynamic>());
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            const Icon(Icons.event_repeat_rounded, color: EnkColors.teal),
            const SizedBox(width: 8),
            Expanded(child: Text(tr(context, 'موعد المراجعة القادمة', 'Next follow-up'), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
          ]),
          Text(widget.patientName, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 16),
          Text(tr(context, 'يراجع بعد', 'Come back in'), style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final d in presets)
              ChoiceChip(
                label: Text(d == 7 ? tr(context, 'أسبوع', '1 week') : d == 14 ? tr(context, 'أسبوعين', '2 weeks') : d == 30 ? tr(context, 'شهر', '1 month') : d == 60 ? tr(context, 'شهرين', '2 months') : d == 90 ? tr(context, '3 أشهر', '3 months') : tr(context, daysAr(d), '$d days')),
                selected: date == null && days == d,
                onSelected: (_) => setState(() {
                  days = d;
                  date = null;
                }),
              ),
            ActionChip(
              avatar: const Icon(Icons.calendar_month_rounded, size: 18),
              label: Text(date == null ? tr(context, 'تاريخ محدد', 'Pick a date') : dateStr(date!)),
              onPressed: () async {
                final now = baghdadNow();
                final d = await showDatePicker(context: context, firstDate: now.add(const Duration(days: 1)), lastDate: now.add(const Duration(days: 365)), initialDate: target);
                if (d != null) setState(() => date = d);
              },
            ),
          ]),
          const SizedBox(height: 14),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.schedule_rounded),
            title: Text(time == null ? tr(context, 'الوقت: أول موعد متاح في جدول العيادة', 'Time: first free slot') : tr(context, 'الوقت المفضّل: ${time!.format(context)}', 'Preferred: ${time!.format(context)}')),
            trailing: TextButton(
              onPressed: () async {
                final t = await showTimePicker(context: context, initialTime: time ?? const TimeOfDay(hour: 17, minute: 0));
                if (t != null) setState(() => time = t);
              },
              child: Text(tr(context, 'تغيير', 'Change')),
            ),
          ),
          TextField(controller: note, maxLength: 300, decoration: InputDecoration(labelText: tr(context, 'ملاحظة للمراجعة (اختياري)', 'Note (optional)'), hintText: tr(context, 'مثال: إعادة تحليل السكر التراكمي', 'e.g. repeat HbA1c'))),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: EnkColors.teal.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(14)),
            child: Row(children: [
              const Icon(Icons.notifications_active_rounded, color: EnkColors.teal),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  tr(context, 'التاريخ التقريبي: ${dateStr(target)}. يُذكَّر المريض قبل الموعد بثلاثة أيام وبيوم، ويظهر في قائمة «المراجعات» إن لم يحضر.', 'Around ${dateStr(target)}. Reminders go out 3 days and 1 day before; no-shows appear in Follow-ups.'),
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            icon: busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.check_rounded),
            label: Text(tr(context, 'حفظ موعد المراجعة', 'Save follow-up')),
            onPressed: busy ? null : _save,
          ),
        ]),
      ),
    );
  }
}

/// Upcoming follow-ups and patients who missed theirs, with one-tap WhatsApp and call.
class FollowUpsScreen extends StatefulWidget {
  const FollowUpsScreen({super.key, required this.orgId});
  final String orgId;
  @override
  State<FollowUpsScreen> createState() => _FollowUpsScreenState();
}

class _FollowUpsScreenState extends State<FollowUpsScreen> {
  Key k = UniqueKey();
  @override
  Widget build(BuildContext context) {
    final api = context.read<Session>().api;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr(context, 'المراجعات والتذكير', 'Follow-ups & reminders')),
          bottom: TabBar(tabs: [Tab(text: tr(context, 'القادمة', 'Upcoming')), Tab(text: tr(context, 'لم يحضروا', 'Missed'))]),
        ),
        body: Loader<Map>(
          key: k,
          load: () async => await api.get('/clinic/follow-ups', query: {'orgId': widget.orgId}) as Map,
          builder: (context, d, reload) {
            final up = (d['upcoming'] as List).cast<Map>();
            final missed = (d['missed'] as List).cast<Map>();
            final auto = d['whatsappAutomatic'] == true;
            Widget banner() => Container(
                  margin: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: (auto ? EnkColors.success : _whatsGreen).withValues(alpha: 0.09), borderRadius: BorderRadius.circular(14)),
                  child: Row(children: [
                    Icon(auto ? Icons.verified_rounded : Icons.touch_app_rounded, color: auto ? EnkColors.success : _whatsGreen),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        auto
                            ? tr(context, 'التذكير عبر واتساب يعمل تلقائيًّا قبل كل موعد بيوم.', 'WhatsApp reminders are sent automatically a day before.')
                            : tr(context, 'يصل المريض تذكير داخل التطبيق تلقائيًّا. لإرساله على واتساب اضغط زر واتساب بجانب اسمه فتُفتح المحادثة برسالة جاهزة.', 'In-app reminders are automatic. Tap WhatsApp next to a patient to send a ready message.'),
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ]),
                );
            Widget list(List<Map> items, bool isMissed) => RefreshIndicator(
                  onRefresh: reload,
                  child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
                    banner(),
                    if (items.isEmpty)
                      EmptyState(
                        icon: isMissed ? Icons.verified_user_rounded : Icons.event_available_rounded,
                        title: isMissed ? tr(context, 'لا أحد فاته موعد مراجعته', 'No missed follow-ups') : tr(context, 'لا مراجعات قادمة', 'No upcoming follow-ups'),
                      ),
                    for (final it in items) _FollowUpTile(item: it, missed: isMissed, onChanged: reload),
                  ]),
                );
            return TabBarView(children: [list(up, false), list(missed, true)]);
          },
        ),
      ),
    );
  }
}

class _FollowUpTile extends StatelessWidget {
  const _FollowUpTile({required this.item, required this.missed, required this.onChanged});
  final Map item;
  final bool missed;
  final Future<void> Function() onChanged;

  @override
  Widget build(BuildContext context) {
    final days = item['daysLeft'] as int;
    final sent = item['whatsappSentAt'] != null;
    final when = missed
        ? tr(context, 'فاته منذ ${daysAr(-days)}', '${-days} days ago')
        : days == 0
            ? tr(context, 'اليوم', 'Today')
            : days == 1
                ? tr(context, 'غدًا', 'Tomorrow')
                : tr(context, 'بعد ${daysAr(days)}', 'In $days days');
    final color = missed ? EnkColors.danger : (days <= 1 ? EnkColors.warning : EnkColors.teal);
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          Container(
            width: 58,
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
            child: Column(children: [
              Text('${item['date']}'.substring(8), style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: color)),
              Text('${item['date']}'.substring(5, 7), style: TextStyle(fontSize: 11, color: color)),
              Text('${item['time']}', style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600)),
            ]),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${item['patientName']}', style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('$when · ${tr(context, 'د. ${item['doctorName']}', 'Dr ${item['doctorName']}')}', style: TextStyle(fontSize: 12.5, color: color, fontWeight: FontWeight.w600)),
              Text(
                [
                  if (item['phone'] != null) ltr('${item['phone']}') else tr(context, 'بلا رقم هاتف', 'No phone'),
                  if (sent) tr(context, 'أُرسل على واتساب ✓', 'WhatsApp sent ✓') else if (item['reminderSentAt'] != null) tr(context, 'وصله تذكير التطبيق', 'In-app reminded'),
                ].join(' · '),
                style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ]),
          ),
          if (item['phone'] != null) ...[
            IconButton(tooltip: tr(context, 'اتصال', 'Call'), icon: const Icon(Icons.call_rounded), onPressed: () => openExternal(context, 'tel:${item['phone']}')),
            IconButton.filled(
              tooltip: tr(context, 'واتساب', 'WhatsApp'),
              style: IconButton.styleFrom(backgroundColor: _whatsGreen),
              icon: const Icon(Icons.chat_rounded, color: Colors.white),
              onPressed: () async {
                await sendFollowUpOnWhatsApp(context, item);
                await onChanged();
              },
            ),
          ],
        ]),
      ),
    );
  }
}

/// A compact entry card for dashboards.
class FollowUpsEntry extends StatelessWidget {
  const FollowUpsEntry({super.key, required this.orgId});
  final String orgId;
  @override
  Widget build(BuildContext context) {
    return Card(
      color: EnkColors.teal.withValues(alpha: 0.06),
      child: ListTile(
        leading: const CircleAvatar(backgroundColor: EnkColors.teal, child: Icon(Icons.event_repeat_rounded, color: Colors.white)),
        title: Text(tr(context, 'المراجعات والتذكير', 'Follow-ups & reminders'), style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(tr(context, 'من سيراجع قريبًا، ومن فاته موعده — مع إرسال تذكير واتساب بلمسة', 'Who is due, who missed — one-tap WhatsApp')),
        trailing: const Icon(Icons.chevron_left_rounded),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => FollowUpsScreen(orgId: orgId))),
      ),
    );
  }
}
