import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../doctor/medical_card.dart';
import '../doctor/patient_chart.dart';
import 'dental_data.dart';
import 'dental_modules.dart';

/// The dentist's main patient screen: interactive FDI odontogram, tooth editor,
/// treatment plan, exams, X-rays and prescription.
class DentalChartScreen extends StatefulWidget {
  const DentalChartScreen({super.key, required this.patientId, this.appointment, this.newPatient = false});
  final String patientId;
  final Map<String, dynamic>? appointment;
  final bool newPatient;
  @override
  State<DentalChartScreen> createState() => _DentalChartScreenState();
}

class _DentalChartScreenState extends State<DentalChartScreen> {
  Map<String, dynamic>? patient;
  Map<String, dynamic>? dental;
  Object? error;
  bool adult = true;
  int? selected;

  String? get orgId {
    final s = context.read<Session>();
    return (widget.appointment?['orgId'] as String?) ?? (s.orgsWithRoles(['DENTIST', 'DOCTOR']).firstOrNull?['id'] as String?);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = apiOf(context);
    try {
      final r = await Future.wait([api.get('/patients/${widget.patientId}'), api.get('/patients/${widget.patientId}/dental')]);
      if (!mounted) return;
      setState(() {
        patient = r[0] as Map<String, dynamic>;
        dental = r[1] as Map<String, dynamic>;
        error = null;
        // children charted with primary teeth open on the primary chart
        final teeth = (dental!['teeth'] as List).cast<Map<String, dynamic>>();
        if (teeth.isNotEmpty && teeth.every((t) => (t['tooth'] as int) >= 51)) adult = false;
        if (teeth.isEmpty && ageFrom(patient!['birthDate']) < 12) adult = false;
      });
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  Map<int, Map<String, dynamic>> get current => {for (final t in ((dental?['teeth'] as List?) ?? const []).cast<Map<String, dynamic>>()) t['tooth'] as int: t};

  @override
  Widget build(BuildContext context) {
    if (patient == null) {
      return Scaffold(
        appBar: AppBar(title: Text(tr(context, 'مخطط الأسنان', 'Dental chart'))),
        body: error != null ? EmptyState(icon: Icons.cloud_off, title: errorText(context, error!), action: OutlinedButton(onPressed: _load, child: Text(tr(context, 'إعادة المحاولة', 'Retry')))) : const Padding(padding: EdgeInsets.all(16), child: Skeleton()),
      );
    }
    final p = patient!;
    final allergies = (p['allergies'] as List).cast<Map<String, dynamic>>();
    final treatments = (dental!['treatments'] as List).cast<Map<String, dynamic>>();
    final charted = current.values.where((t) => t['condition'] != 'SOUND').toList()..sort((a, b) => (a['tooth'] as int).compareTo(b['tooth'] as int));
    final org = orgId;
    final totals = (
      fee: treatments.where((t) => t['status'] != 'CANCELLED').fold<int>(0, (s, t) => s + ((t['feeIqd'] as int?) ?? 0)),
      paid: treatments.fold<int>(0, (s, t) => s + ((t['paidIqd'] as int?) ?? 0)),
    );
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'مخطط الأسنان والفحص السريري', 'Dental chart & exam'))),
      body: PageBody(maxWidth: 1000, onRefresh: _load, children: [
        // Patient
        Card(
          color: EnkColors.teal.withValues(alpha: 0.06),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (widget.newPatient)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(tr(context, '✓ أُنشئ الملف وتولّد الرقم الطبي', '✓ File created'), style: const TextStyle(color: EnkColors.success, fontWeight: FontWeight.w600)),
                ),
              Row(children: [
                CircleAvatar(radius: 24, backgroundColor: EnkColors.teal.withValues(alpha: 0.14), child: Text('${p['firstNameAr']}'.characters.first, style: const TextStyle(color: EnkColors.teal, fontWeight: FontWeight.w800, fontSize: 18))),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${p['firstNameAr']} ${p['lastNameAr']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                    Text('${p['sex'] == 'MALE' ? tr(context, 'ذكر', 'Male') : tr(context, 'أنثى', 'Female')} · ${tr(context, '${ageFrom(p['birthDate'])} سنة', '${ageFrom(p['birthDate'])} y')} · ${p['enkiduId']}'),
                    Text(
                      allergies.isEmpty ? tr(context, 'حساسية: لا يوجد', 'Allergies: none') : '${tr(context, 'حساسية', 'Allergy')}: ${allergies.map((a) => a['substance']).join('، ')}',
                      style: TextStyle(color: allergies.isEmpty ? EnkColors.success : EnkColors.danger, fontWeight: FontWeight.w600, fontSize: 12.5),
                    ),
                  ]),
                ),
              ]),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (org != null) ...[
                  FilledButton.icon(
                    icon: const Icon(Icons.fact_check_outlined, size: 18),
                    label: Text(tr(context, 'الفحص الشامل', 'Full exam')),
                    onPressed: () async {
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => DentalExamScreen(patientId: widget.patientId, orgId: org, last: ((dental!['exams'] as List).firstOrNull as Map<String, dynamic>?))));
                      await _load();
                    },
                  ),
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.medication_outlined, size: 18),
                    label: Text(tr(context, 'الراجيتة', 'Prescription')),
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PrescriptionComposer(patientId: widget.patientId, orgId: org, dental: true))),
                  ),
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.settings_overscan_rounded, size: 18),
                    label: Text(tr(context, 'الأشعة', 'X-rays')),
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DentalXrayScreen(patientId: widget.patientId, orgId: org))),
                  ),
                ],
                OutlinedButton.icon(
                  icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                  label: Text(tr(context, 'البطاقة', 'Card')),
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => MedicalCardScreen(patient: p))),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.folder_open_rounded, size: 18),
                  label: Text(tr(context, 'السجل الطبي', 'Medical record')),
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PatientChartScreen(patientId: widget.patientId, appointment: widget.appointment))),
                ),
              ]),
            ]),
          ),
        ),

        // Odontogram
        Section(
          title: tr(context, 'مخطط الأسنان التفاعلي (FDI)', 'Interactive tooth chart (FDI)'),
          trailing: SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: [ButtonSegment(value: true, label: Text(tr(context, 'بالغين 32', 'Adult 32'))), ButtonSegment(value: false, label: Text(tr(context, 'أطفال 20', 'Child 20')))],
            selected: {adult},
            onSelectionChanged: (v) => setState(() => adult = v.first),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(tr(context, 'انقر على أي سن لتسجيل حالته وخطة علاجه.', 'Tap a tooth to record its state and plan.'), style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 10),
            Odontogram(adult: adult, teeth: current, selected: selected, onTap: org == null ? null : (n) => _editTooth(n, org)),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 6, children: [
              for (final c in toothConditions.where((c) => ['SOUND', 'CARIES', 'FILLED', 'ROOT_CANAL', 'CROWN', 'IMPLANT', 'MISSING', 'IMPACTED'].contains(c.code)))
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(width: 12, height: 12, decoration: BoxDecoration(color: c.color, shape: BoxShape.circle, border: Border.all(color: Colors.black26))),
                  const SizedBox(width: 4),
                  Text(tr(context, c.ar, c.en), style: const TextStyle(fontSize: 12)),
                ]),
            ]),
          ]),
        ),

        if (charted.isNotEmpty)
          Section(
            title: tr(context, 'الأسنان المسجّلة', 'Charted teeth'),
            child: Column(children: [
              for (final t in charted)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  onTap: org == null ? null : () => _editTooth(t['tooth'] as int, org),
                  leading: CircleAvatar(backgroundColor: conditionOf(t['condition'] as String).color, child: Text('${t['tooth']}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13))),
                  title: Text('${tr(context, conditionOf(t['condition'] as String).ar, conditionOf(t['condition'] as String).en)}${t['surfaces'] != null ? ' (${t['surfaces']})' : ''}'),
                  subtitle: Text([toothName(t['tooth'] as int).$1, if (t['diagnosis'] != null) '${t['diagnosis']}', if (t['note'] != null) '${t['note']}'].join(' · ')),
                ),
            ]),
          ),

        // Treatment plan
        Section(
          title: tr(context, 'خطة العلاج', 'Treatment plan'),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (treatments.isNotEmpty)
              IconButton(
                tooltip: tr(context, 'طباعة الخطة', 'Print plan'),
                icon: const Icon(Icons.print_outlined),
                onPressed: () => printTreatmentPlan(context, patient: p, treatments: treatments, dentist: context.read<Session>().name),
              ),
            if (org != null) IconButton(tooltip: tr(context, 'إجراء', 'Procedure'), icon: const Icon(Icons.add_circle_outline), onPressed: () => _addTreatment(org)),
          ]),
          child: treatments.isEmpty
              ? Text(tr(context, 'لا إجراءات بعد. اختر سنًّا من المخطط وحدّد الإجراء.', 'No procedures yet. Pick a tooth on the chart.'))
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: EnkColors.lapis.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(12)),
                    child: Row(children: [
                      _money(tr(context, 'كلفة الخطة', 'Plan total'), totals.fee),
                      _money(tr(context, 'المدفوع', 'Paid'), totals.paid, color: EnkColors.success),
                      _money(tr(context, 'المتبقي', 'Remaining'), totals.fee - totals.paid, color: totals.fee - totals.paid > 0 ? EnkColors.danger : null),
                    ]),
                  ),
                  const SizedBox(height: 8),
                  for (final t in treatments) TreatmentTile(t: t, onChanged: _load),
                ]),
        ),
      ]),
    );
  }

  Widget _money(String label, int v, {Color? color}) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontSize: 12)),
          Text(fmtIqd(v), style: TextStyle(fontWeight: FontWeight.w800, color: color)),
        ]),
      );

  Future<void> _editTooth(int tooth, String org) async {
    setState(() => selected = tooth);
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => ToothEditor(patientId: widget.patientId, orgId: org, tooth: tooth, current: current[tooth]),
    );
    if (!mounted) return;
    setState(() => selected = null);
    if (saved == true) await _load();
  }

  Future<void> _addTreatment(String org) async {
    final ok = await showTreatmentDialog(context, patientId: widget.patientId, orgId: org);
    if (ok) await _load();
  }
}

/// FDI odontogram: four quadrants, patient's right on the viewer's left.
class Odontogram extends StatelessWidget {
  const Odontogram({super.key, required this.adult, required this.teeth, this.selected, this.onTap});
  final bool adult;
  final Map<int, Map<String, dynamic>> teeth;
  final int? selected;
  final void Function(int tooth)? onTap;

  @override
  Widget build(BuildContext context) {
    Widget row(int q, bool upper, double w) {
      final list = quadrant(q, adult: adult);
      return Row(mainAxisSize: MainAxisSize.min, children: [
        for (final n in list)
          SizedBox(
            width: w,
            child: _ToothTile(n: n, upper: upper, record: teeth[n], selected: selected == n, onTap: onTap == null ? null : () => onTap!(n)),
          ),
      ]);
    }

    Widget label(String a, String b) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            Expanded(child: Text(a, style: const TextStyle(fontSize: 11, color: Colors.black54))),
            Expanded(child: Text(b, textAlign: TextAlign.end, style: const TextStyle(fontSize: 11, color: Colors.black54))),
          ]),
        );

    return LayoutBuilder(builder: (context, c) {
      final perRow = adult ? 8 : 5;
      final wide = c.maxWidth >= (adult ? 640 : 420);
      final w = math.min(54.0, wide ? (c.maxWidth - 16) / (perRow * 2) : c.maxWidth / perRow);
      final mid = Container(width: wide ? 2 : 0, height: 66, color: Colors.black12, margin: const EdgeInsets.symmetric(horizontal: 6));
      final occlusal = Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          const Expanded(child: Divider()),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text(tr(context, 'خط الإطباق', 'Occlusal plane'), style: const TextStyle(fontSize: 11, color: Colors.black54))),
          const Expanded(child: Divider()),
        ]),
      );
      return Directionality(
        textDirection: TextDirection.ltr,
        child: Column(children: [
          label(tr(context, 'يمين المريض (R)', 'Patient right (R)'), tr(context, 'يسار المريض (L)', 'Patient left (L)')),
          if (wide) ...[
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [row(1, true, w), mid, row(2, true, w)]),
            occlusal,
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [row(4, false, w), mid, row(3, false, w)]),
          ] else ...[
            _quadLabel(context, tr(context, 'الفك العلوي — الربع الأول (يمين)', 'Maxilla — Q1 (right)')),
            row(1, true, w),
            _quadLabel(context, tr(context, 'الفك العلوي — الربع الثاني (يسار)', 'Maxilla — Q2 (left)')),
            row(2, true, w),
            occlusal,
            _quadLabel(context, tr(context, 'الفك السفلي — الربع الرابع (يمين)', 'Mandible — Q4 (right)')),
            row(4, false, w),
            _quadLabel(context, tr(context, 'الفك السفلي — الربع الثالث (يسار)', 'Mandible — Q3 (left)')),
            row(3, false, w),
          ],
        ]),
      );
    });
  }

  Widget _quadLabel(BuildContext context, String t) => Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Padding(padding: const EdgeInsets.only(top: 6, bottom: 2), child: Text(t, textDirection: Directionality.of(context), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: EnkColors.teal))),
      );
}

class _ToothTile extends StatelessWidget {
  const _ToothTile({required this.n, required this.upper, this.record, this.selected = false, this.onTap});
  final int n;
  final bool upper;
  final Map<String, dynamic>? record;
  final bool selected;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final c = conditionOf(record?['condition'] as String?);
    final number = Text('$n', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: selected ? EnkColors.teal : Colors.black87));
    final tooth = SizedBox(
      height: 44,
      child: Stack(alignment: Alignment.center, children: [
        CustomPaint(size: const Size(30, 44), painter: _ToothShape(color: c.color, upper: upper, roots: _roots(n), missing: c.code == 'MISSING')),
        if (c.badge.isNotEmpty && c.code != 'MISSING')
          Positioned(
            top: upper ? null : 2,
            bottom: upper ? 2 : null,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(3)),
              child: Text(c.badge, style: const TextStyle(color: Colors.white, fontSize: 7.5, fontWeight: FontWeight.w800)),
            ),
          ),
      ]),
    );
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.all(1.5),
        padding: const EdgeInsets.symmetric(vertical: 3),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: selected ? EnkColors.teal : Colors.transparent, width: 2),
          color: selected ? EnkColors.teal.withValues(alpha: 0.06) : null,
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: upper ? [number, tooth] : [tooth, number]),
      ),
    );
  }

  int _roots(int n) {
    final t = n % 10;
    final permanent = n ~/ 10 <= 4;
    if (permanent ? t >= 6 : t >= 4) return 2;
    return 1;
  }
}

class _ToothShape extends CustomPainter {
  _ToothShape({required this.color, required this.upper, required this.roots, required this.missing});
  final Color color;
  final bool upper;
  final int roots;
  final bool missing;

  @override
  void paint(Canvas canvas, Size s) {
    if (upper) {
      canvas.translate(0, s.height);
      canvas.scale(1, -1); // roots point up for the upper arch
    }
    final w = s.width, h = s.height;
    final crown = Path()
      ..moveTo(w * 0.12, h * 0.10)
      ..quadraticBezierTo(w * 0.5, -h * 0.02, w * 0.88, h * 0.10)
      ..quadraticBezierTo(w * 0.98, h * 0.30, w * 0.86, h * 0.48)
      ..lineTo(w * 0.14, h * 0.48)
      ..quadraticBezierTo(w * 0.02, h * 0.30, w * 0.12, h * 0.10)
      ..close();
    final root = Path();
    if (roots == 2) {
      root
        ..moveTo(w * 0.16, h * 0.46)
        ..quadraticBezierTo(w * 0.18, h * 0.85, w * 0.30, h * 0.97)
        ..quadraticBezierTo(w * 0.42, h * 0.75, w * 0.50, h * 0.62)
        ..quadraticBezierTo(w * 0.58, h * 0.75, w * 0.70, h * 0.97)
        ..quadraticBezierTo(w * 0.82, h * 0.85, w * 0.84, h * 0.46)
        ..close();
    } else {
      root
        ..moveTo(w * 0.22, h * 0.46)
        ..quadraticBezierTo(w * 0.30, h * 0.90, w * 0.50, h * 0.98)
        ..quadraticBezierTo(w * 0.70, h * 0.90, w * 0.78, h * 0.46)
        ..close();
    }
    final outline = Paint()
      ..color = missing ? Colors.black26 : Colors.black54
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final rootFill = Paint()..color = missing ? Colors.transparent : const Color(0xFFF7F3EA);
    canvas.drawPath(root, rootFill);
    canvas.drawPath(root, outline);
    canvas.drawPath(crown, Paint()..color = missing ? Colors.transparent : color);
    canvas.drawPath(crown, outline);
    if (missing) {
      final x = Paint()
        ..color = const Color(0xFF8C959F)
        ..strokeWidth = 2;
      canvas.drawLine(Offset(w * 0.15, h * 0.1), Offset(w * 0.85, h * 0.9), x);
      canvas.drawLine(Offset(w * 0.85, h * 0.1), Offset(w * 0.15, h * 0.9), x);
    }
  }

  @override
  bool shouldRepaint(covariant _ToothShape old) => old.color != color || old.missing != missing || old.upper != upper;
}

/// Bottom sheet: one tooth's state, surfaces, diagnosis, measurements and a procedure for the plan.
class ToothEditor extends StatefulWidget {
  const ToothEditor({super.key, required this.patientId, required this.orgId, required this.tooth, this.current});
  final String patientId, orgId;
  final int tooth;
  final Map<String, dynamic>? current;
  @override
  State<ToothEditor> createState() => _ToothEditorState();
}

class _ToothEditorState extends State<ToothEditor> {
  late String condition = (widget.current?['condition'] as String?) ?? 'SOUND';
  late final Set<String> surfaces = {...('${widget.current?['surfaces'] ?? ''}').split('').where((x) => x.isNotEmpty)};
  late final diagnosis = TextEditingController(text: widget.current?['diagnosis'] as String?);
  final note = TextEditingController();
  late final pocket = TextEditingController(text: _detail('pocketDepthMm'));
  late final canals = TextEditingController(text: _detail('canals'));
  late final length = TextEditingController(text: _detail('workingLengthMm'));
  String? procedure;
  String planStatus = 'PLANNED';
  final fee = TextEditingController();
  final sessions = TextEditingController(text: '1');
  bool busy = false;

  String _detail(String k) => '${((widget.current?['details'] as Map?) ?? const {})[k] ?? ''}';

  Future<void> _save({bool reset = false}) async {
    setState(() => busy = true);
    final details = {
      if (num.tryParse(pocket.text) != null) 'pocketDepthMm': num.parse(pocket.text),
      if (int.tryParse(canals.text) != null) 'canals': int.parse(canals.text),
      if (num.tryParse(length.text) != null) 'workingLengthMm': num.parse(length.text),
    };
    final order = ['M', 'D', 'O', 'I', 'B', 'L', 'P'];
    final body = reset
        ? {'orgId': widget.orgId, 'tooth': widget.tooth, 'condition': 'SOUND', 'note': 'Reset to sound'}
        : {
            'orgId': widget.orgId,
            'tooth': widget.tooth,
            'condition': condition,
            if (surfaces.isNotEmpty) 'surfaces': order.where(surfaces.contains).join(),
            if (diagnosis.text.trim().isNotEmpty) 'diagnosis': diagnosis.text.trim(),
            if (note.text.trim().isNotEmpty) 'note': note.text.trim(),
            if (details.isNotEmpty) 'details': details,
            if (procedure != null)
              'plan': {
                'procedure': procedure,
                'status': planStatus,
                if (int.tryParse(fee.text.replaceAll(',', '')) != null) 'feeIqd': int.parse(fee.text.replaceAll(',', '')),
                'sessionsPlanned': int.tryParse(sessions.text) ?? 1,
              },
          };
    final r = await guard(context, () => apiOf(context).post('/patients/${widget.patientId}/dental/teeth', body), success: tr(context, 'حُفظ وتحدّثت خطة العلاج', 'Saved'));
    if (!mounted) return;
    setState(() => busy = false);
    if (r != null) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final name = toothName(widget.tooth);
    final posterior = isPosterior(widget.tooth);
    final surfaceList = [('M', 'أنسي', 'Mesial'), ('D', 'وحشي', 'Distal'), (posterior ? 'O' : 'I', posterior ? 'إطباقي' : 'قاطع', posterior ? 'Occlusal' : 'Incisal'), ('B', 'دهليزي', 'Buccal'), ('L', 'لساني', 'Lingual')];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            CircleAvatar(radius: 22, backgroundColor: conditionOf(condition).color, child: Text('${widget.tooth}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr(context, 'السن رقم #${widget.tooth}', 'Tooth #${widget.tooth}'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                Text('${name.$1} — ${name.$2}', style: const TextStyle(fontSize: 12.5)),
              ]),
            ),
          ]),
          const SizedBox(height: 14),
          Text(tr(context, 'حالة السن', 'Condition'), style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final c in toothConditions)
              ChoiceChip(
                avatar: CircleAvatar(backgroundColor: c.color, radius: 7),
                label: Text(tr(context, c.ar, c.en)),
                selected: condition == c.code,
                onSelected: (_) => setState(() => condition = c.code),
              ),
          ]),
          const SizedBox(height: 14),
          Text(tr(context, 'الأسطح المصابة', 'Surfaces'), style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final sfc in surfaceList)
              FilterChip(
                label: Text('${sfc.$1} — ${tr(context, sfc.$2, sfc.$3)}'),
                selected: surfaces.contains(sfc.$1),
                onSelected: (v) => setState(() => v ? surfaces.add(sfc.$1) : surfaces.remove(sfc.$1)),
              ),
          ]),
          const SizedBox(height: 14),
          TextField(controller: diagnosis, textDirection: TextDirection.ltr, decoration: InputDecoration(labelText: tr(context, 'التشخيص (بالإنجليزية)', 'Diagnosis'), hintText: 'Irreversible pulpitis', hintTextDirection: TextDirection.ltr)),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [for (final d in dentalDiagnoses) Padding(padding: const EdgeInsetsDirectional.only(end: 6), child: ActionChip(label: Text(d), onPressed: () => setState(() => diagnosis.text = d)))]),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: TextField(controller: pocket, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'عمق الجيب', 'Pocket'), suffixText: 'mm'))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: canals, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'عدد القنوات', 'Canals')))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: length, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'الطول العامل', 'Working length'), suffixText: 'mm'))),
          ]),
          const SizedBox(height: 10),
          TextField(controller: note, decoration: InputDecoration(labelText: tr(context, 'ملاحظات سريرية', 'Clinical note'))),
          const Divider(height: 30),
          Text(tr(context, 'الإجراء العلاجي (يضاف إلى خطة العلاج)', 'Procedure (added to the plan)'), style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          DropdownButtonFormField<String?>(
            initialValue: procedure,
            isExpanded: true,
            decoration: InputDecoration(labelText: tr(context, 'الإجراء', 'Procedure')),
            items: [
              DropdownMenuItem(value: null, child: Text(tr(context, 'بدون إجراء الآن', 'None now'))),
              for (final p in dentalProcedures.where((p) => !['EXAM', 'WHITENING', 'ORTHO', 'DENTURE', 'SCALING'].contains(p.code))) DropdownMenuItem(value: p.code, child: Text('${tr(context, p.ar, p.en)} — ${p.en}', overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => setState(() {
              procedure = v;
              if (v != null) sessions.text = '${procedureOf(v).sessions}';
            }),
          ),
          if (procedure != null) ...[
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: [ButtonSegment(value: 'PLANNED', label: Text(tr(context, 'مخطط', 'Planned'))), ButtonSegment(value: 'DONE', label: Text(tr(context, 'منجز', 'Done')))],
                  selected: {planStatus},
                  onSelectionChanged: (v) => setState(() => planStatus = v.first),
                ),
              ),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(flex: 2, child: TextField(controller: fee, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'الكلفة', 'Fee'), suffixText: 'د.ع'))),
              const SizedBox(width: 8),
              Expanded(child: TextField(controller: sessions, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'الجلسات', 'Sessions')))),
            ]),
          ],
          const SizedBox(height: 18),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            onPressed: busy ? null : () => _save(),
            icon: const Icon(Icons.check_rounded),
            label: Text(tr(context, 'حفظ وتحديث خطة العلاج', 'Save & update plan')),
          ),
          const SizedBox(height: 8),
          TextButton(onPressed: busy ? null : () => _save(reset: true), child: Text(tr(context, 'إعادة ضبط السن كسليم', 'Reset tooth to sound'))),
        ]),
      ),
    );
  }
}
