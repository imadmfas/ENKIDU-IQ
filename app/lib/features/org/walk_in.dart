import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/ui.dart';
import '../common/scan_input.dart';

/// A patient who arrives without an electronic booking joins today's queue in one step:
/// a new file by name and age, or an existing file by the number on the patient's card.
/// Returns the created visit (with `patient` and `newFile`).
Future<Map<String, dynamic>?> showWalkIn(BuildContext context, {required String orgId, String? doctorUserId, bool startNow = false}) {
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _WalkInSheet(orgId: orgId, doctorUserId: doctorUserId, startNow: startNow),
  );
}

class _WalkInSheet extends StatefulWidget {
  const _WalkInSheet({required this.orgId, this.doctorUserId, this.startNow = false});
  final String orgId;
  final String? doctorUserId;
  final bool startNow;
  @override
  State<_WalkInSheet> createState() => _WalkInSheetState();
}

class _WalkInSheetState extends State<_WalkInSheet> {
  bool hasCard = false;
  final first = TextEditingController(), last = TextEditingController(), age = TextEditingController(), phone = TextEditingController(), card = TextEditingController();
  String sex = 'MALE';
  String visitType = 'NEW';
  List<Map<String, dynamic>>? doctors;
  String? doctorId;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    doctorId = widget.doctorUserId;
    if (doctorId == null) {
      apiOf(context).get('/orgs/${widget.orgId}/doctors').then((d) {
        if (!mounted) return;
        setState(() {
          doctors = (d as List).cast<Map<String, dynamic>>();
          if (doctors!.length == 1) doctorId = doctors!.first['userId'] as String;
        });
      }).catchError((_) {});
    }
  }

  Future<void> _save() async {
    final a = int.tryParse(age.text.trim());
    if (doctorId == null) return toast(context, tr(context, 'اختر الطبيب', 'Choose the doctor'), error: true);
    if (hasCard ? card.text.trim().length < 8 : (first.text.trim().length < 2 || last.text.trim().length < 2 || a == null || a > 120)) {
      return toast(context, hasCard ? tr(context, 'اكتب الرقم الطبي أو امسح البطاقة', 'Enter the medical number') : tr(context, 'اكتب الاسم واسم العائلة والعمر', 'Enter name, family name and age'), error: true);
    }
    setState(() => busy = true);
    try {
      final r = await apiOf(context).post('/clinic/walk-in', {
        'orgId': widget.orgId,
        'doctorUserId': doctorId,
        'visitType': visitType,
        if (widget.startNow) 'startNow': true,
        if (hasCard) 'enkiduId': card.text.trim().toUpperCase(),
        if (!hasCard)
          'patient': {
            'firstNameAr': first.text.trim(),
            'lastNameAr': last.text.trim(),
            'sex': sex,
            'ageYears': a,
            if (phone.text.trim().isNotEmpty) 'phone': phone.text.trim(),
          },
      });
      if (mounted) Navigator.pop(context, (r as Map).cast<String, dynamic>());
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => busy = false);
      toast(
        context,
        switch (e.code) {
          'ALREADY_IN_QUEUE' => tr(context, 'هذا المراجع في الطابور الآن.', 'Already in the queue.'),
          'PATIENT_NOT_FOUND' => tr(context, 'لا يوجد ملف بهذا الرقم الطبي.', 'No file with this number.'),
          _ => errorText(context, e),
        },
        error: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(tr(context, 'مراجع بدون حجز', 'Walk-in patient'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
            Text(widget.startNow ? tr(context, 'يُفتح له ملف ويدخل الفحص الآن.', 'Opens a file and starts the visit now.') : tr(context, 'يُضاف إلى صالة الانتظار بدور جديد، ويصل الطبيبَ إشعار.', 'Joins the waiting room; the doctor is notified.'), style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 14),
            if (widget.doctorUserId == null) ...[
              if (doctors == null)
                const LinearProgressIndicator()
              else if (doctors!.length > 1)
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final d in doctors!) ChoiceChip(label: Text('${d['fullNameAr']}'), selected: doctorId == d['userId'], onSelected: (_) => setState(() => doctorId = d['userId'] as String)),
                ])
              else if (doctors!.isNotEmpty)
                Text('${tr(context, 'الطبيب', 'Doctor')}: ${doctors!.first['fullNameAr']}', style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
            ],
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: false, icon: const Icon(Icons.person_add_alt_1_outlined), label: Text(tr(context, 'مراجع جديد', 'New patient'))),
                ButtonSegment(value: true, icon: const Icon(Icons.qr_code_2_rounded), label: Text(tr(context, 'لديه بطاقة', 'Has a card'))),
              ],
              selected: {hasCard},
              onSelectionChanged: (v) => setState(() {
                hasCard = v.first;
                visitType = hasCard ? 'FOLLOW_UP' : 'NEW';
              }),
            ),
            const SizedBox(height: 14),
            if (hasCard)
              Row(children: [
                Expanded(child: TextField(controller: card, textDirection: TextDirection.ltr, textCapitalization: TextCapitalization.characters, decoration: InputDecoration(labelText: tr(context, 'الرقم الطبي', 'Medical number'), hintText: 'ENK-IQ-XXXX-XXXX', hintTextDirection: TextDirection.ltr))),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: tr(context, 'مسح الباركود', 'Scan'),
                  icon: const Icon(Icons.qr_code_scanner_rounded),
                  onPressed: () async {
                    final c = await scanOrPasteCode(context, title: tr(context, 'باركود البطاقة الطبية', 'Medical card barcode'));
                    if (c != null) setState(() => card.text = c.trim());
                  },
                ),
              ])
            else ...[
              Row(children: [
                Expanded(child: TextField(controller: first, autofocus: true, textInputAction: TextInputAction.next, decoration: InputDecoration(labelText: tr(context, 'الاسم', 'First name')))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: last, textInputAction: TextInputAction.next, decoration: InputDecoration(labelText: tr(context, 'اسم الأب أو العائلة', 'Family name')))),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: [ButtonSegment(value: 'MALE', label: Text(tr(context, 'ذكر', 'Male'))), ButtonSegment(value: 'FEMALE', label: Text(tr(context, 'أنثى', 'Female')))],
                    selected: {sex},
                    onSelectionChanged: (v) => setState(() => sex = v.first),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(width: 100, child: TextField(controller: age, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'العمر', 'Age')))),
              ]),
              const SizedBox(height: 10),
              TextField(controller: phone, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: tr(context, 'الهاتف (اختياري — يربط زياراته السابقة)', 'Phone (optional)'))),
            ],
            const SizedBox(height: 12),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: [ButtonSegment(value: 'NEW', label: Text(tr(context, 'كشف جديد', 'New visit'))), ButtonSegment(value: 'FOLLOW_UP', label: Text(tr(context, 'مراجعة', 'Follow-up')))],
              selected: {visitType},
              onSelectionChanged: (v) => setState(() => visitType = v.first),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: busy ? null : _save,
              icon: Icon(widget.startNow ? Icons.medical_services_outlined : Icons.playlist_add_rounded),
              label: Text(widget.startNow ? tr(context, 'فتح الملف وبدء الكشف', 'Open file & start') : tr(context, 'إضافة إلى الطابور', 'Add to the queue')),
            ),
          ]),
        ),
      );
}
