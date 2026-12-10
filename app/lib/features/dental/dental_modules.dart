import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../core/theme.dart';
import '../../core/ui.dart';
import '../patient/patient_profile.dart';
import 'dental_chart.dart';
import 'dental_data.dart';

// ─────────────────────────── Treatments ───────────────────────────

class TreatmentTile extends StatelessWidget {
  const TreatmentTile({super.key, required this.t, required this.onChanged, this.showPatient = false});
  final Map<String, dynamic> t;
  final Future<void> Function() onChanged;
  final bool showPatient;

  static const statusLabels = {'PLANNED': ['مخطط', 'Planned'], 'IN_PROGRESS': ['قيد العلاج', 'In progress'], 'DONE': ['منجز', 'Done'], 'CANCELLED': ['ملغى', 'Cancelled']};

  @override
  Widget build(BuildContext context) {
    final p = procedureOf(t['procedure'] as String?);
    final status = t['status'] as String;
    final planned = (t['sessionsPlanned'] as int?) ?? 1, done = (t['sessionsDone'] as int?) ?? 0;
    final balance = (t['balanceIqd'] as int?) ?? 0;
    final color = switch (status) { 'DONE' => EnkColors.success, 'IN_PROGRESS' => EnkColors.teal, 'CANCELLED' => EnkColors.danger, _ => EnkColors.warning };
    final patient = t['patient'] as Map?;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _actions(context),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: color.withValues(alpha: 0.12),
                child: Text(t['tooth'] != null ? '${t['tooth']}' : '—', style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 13)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (showPatient && patient != null) Text('${patient['firstNameAr']} ${patient['lastNameAr']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                  Text('${tr(context, p.ar, p.en)}${t['tooth'] != null ? ' — #${t['tooth']}' : ''}', style: TextStyle(fontWeight: showPatient ? FontWeight.w500 : FontWeight.w700)),
                  if (t['diagnosis'] != null) Text('${t['diagnosis']}', textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 12)),
                ]),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20)),
                child: Text(tr(context, statusLabels[status]![0], statusLabels[status]![1]), style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: LinearProgressIndicator(value: planned == 0 ? 0 : (done / planned).clamp(0, 1).toDouble(), minHeight: 6, borderRadius: BorderRadius.circular(6))),
              const SizedBox(width: 8),
              Text(tr(context, 'الجلسة $done من $planned', 'Session $done/$planned'), style: const TextStyle(fontSize: 12)),
            ]),
            const SizedBox(height: 6),
            Text(
              '${tr(context, 'الكلفة', 'Fee')} ${fmtIqd(t['feeIqd'] ?? 0)} · ${tr(context, 'المدفوع', 'Paid')} ${fmtIqd(t['paidIqd'] ?? 0)}${balance > 0 ? ' · ${tr(context, 'المتبقي', 'Due')} ${fmtIqd(balance)}' : ''}',
              style: TextStyle(fontSize: 12.5, color: balance > 0 ? EnkColors.danger : EnkColors.success, fontWeight: FontWeight.w600),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _actions(BuildContext context) async {
    final api = apiOf(context);
    final status = t['status'] as String;
    final x = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (status != 'DONE' && status != 'CANCELLED') ...[
            ListTile(leading: const Icon(Icons.add_task_rounded), title: Text(tr(context, 'تسجيل جلسة منجزة', 'Log a session')), onTap: () => Navigator.pop(c, 'session')),
            ListTile(leading: const Icon(Icons.task_alt_rounded, color: EnkColors.success), title: Text(tr(context, 'إنهاء الإجراء', 'Mark done')), onTap: () => Navigator.pop(c, 'done')),
          ],
          if (((t['balanceIqd'] as int?) ?? 0) > 0) ListTile(leading: const Icon(Icons.payments_rounded, color: EnkColors.gold), title: Text(tr(context, 'استلام دفعة / قسط', 'Receive instalment')), onTap: () => Navigator.pop(c, 'pay')),
          ListTile(leading: const Icon(Icons.edit_outlined), title: Text(tr(context, 'تعديل الكلفة', 'Edit fee')), onTap: () => Navigator.pop(c, 'fee')),
          if (t['patient'] != null) ListTile(leading: const Icon(Icons.grid_view_rounded), title: Text(tr(context, 'فتح مخطط الأسنان', 'Open dental chart')), onTap: () => Navigator.pop(c, 'chart')),
          if (status == 'PLANNED') ListTile(leading: const Icon(Icons.close, color: EnkColors.danger), title: Text(tr(context, 'إلغاء الإجراء', 'Cancel')), onTap: () => Navigator.pop(c, 'cancel')),
        ]),
      ),
    );
    if (x == null || !context.mounted) return;
    switch (x) {
      case 'session':
        await guard(context, () => api.patch('/dental/treatments/${t['id']}', {'sessionsDone': ((t['sessionsDone'] as int?) ?? 0) + 1}), success: tr(context, 'سُجّلت الجلسة', 'Logged'));
      case 'done':
        await guard(context, () => api.patch('/dental/treatments/${t['id']}', {'status': 'DONE'}), success: tr(context, 'اكتمل الإجراء وتحدّث المخطط', 'Done'));
      case 'cancel':
        await guard(context, () => api.patch('/dental/treatments/${t['id']}', {'status': 'CANCELLED'}));
      case 'pay':
        final v = await promptText(context, tr(context, 'المبلغ المستلم (المتبقي ${fmtIqd(t['balanceIqd'])})', 'Amount received'), hint: '${t['balanceIqd']}');
        final a = int.tryParse((v ?? '').replaceAll(',', ''));
        if (a != null && a > 0 && context.mounted) await guard(context, () => api.post('/dental/treatments/${t['id']}/payments', {'amountIqd': a}), success: tr(context, 'سُجّلت الدفعة', 'Recorded'));
      case 'fee':
        final v = await promptText(context, tr(context, 'كلفة الإجراء (د.ع)', 'Fee (IQD)'), hint: '${t['feeIqd'] ?? ''}');
        final a = int.tryParse((v ?? '').replaceAll(',', ''));
        if (a != null && context.mounted) await guard(context, () => api.patch('/dental/treatments/${t['id']}', {'feeIqd': a}));
      case 'chart':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => DentalChartScreen(patientId: t['patientId'] as String)));
    }
    await onChanged();
  }
}

/// Adds a procedure that is not tied to charting a tooth (scaling, whitening, ortho…).
Future<bool> showTreatmentDialog(BuildContext context, {required String patientId, required String orgId}) async {
  String procedure = 'SCALING';
  final tooth = TextEditingController();
  final fee = TextEditingController();
  final sessions = TextEditingController(text: '1');
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text(tr(context, 'إجراء جديد في الخطة', 'New procedure')),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                initialValue: procedure,
                isExpanded: true,
                items: [for (final p in dentalProcedures) DropdownMenuItem(value: p.code, child: Text(tr(context, p.ar, p.en)))],
                onChanged: (v) => set(() {
                  procedure = v!;
                  sessions.text = '${procedureOf(v).sessions}';
                }),
              ),
              const SizedBox(height: 10),
              TextField(controller: tooth, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'رقم السن (اختياري، FDI)', 'Tooth (optional, FDI)'))),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(flex: 2, child: TextField(controller: fee, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'الكلفة', 'Fee'), suffixText: 'د.ع'))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: sessions, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'الجلسات', 'Sessions')))),
              ]),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr(context, 'تراجع', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr(context, 'إضافة', 'Add'))),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return false;
  final r = await guard(
    context,
    () => apiOf(context).post('/patients/$patientId/dental/treatments', {
      'orgId': orgId,
      'procedure': procedure,
      if (int.tryParse(tooth.text) != null) 'tooth': int.parse(tooth.text),
      if (int.tryParse(fee.text.replaceAll(',', '')) != null) 'feeIqd': int.parse(fee.text.replaceAll(',', '')),
      'sessionsPlanned': int.tryParse(sessions.text) ?? 1,
    }),
    success: tr(context, 'أُضيف إلى الخطة', 'Added'),
  );
  return r != null;
}

/// Printable treatment plan and cost estimate with a consent line.
Future<void> printTreatmentPlan(BuildContext context, {required Map<String, dynamic> patient, required List<Map<String, dynamic>> treatments, required String dentist}) async {
  final bytes = await buildTreatmentPlanPdf(patient: patient, treatments: treatments, dentist: dentist);
  await Printing.layoutPdf(name: 'plan-${patient['enkiduId']}.pdf', onLayout: (_) async => bytes);
}

Future<Uint8List> buildTreatmentPlanPdf({required Map<String, dynamic> patient, required List<Map<String, dynamic>> treatments, required String dentist}) async {
  final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/IBMPlexSansArabic-Regular.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/IBMPlexSansArabic-Bold.ttf'));
  final logo = pw.MemoryImage((await rootBundle.load('assets/brand/enkidu-mark.png')).buffer.asUint8List());
  final teal = PdfColor.fromHex('#0B7A72');
  final grey = PdfColor.fromHex('#5B6B7A');
  final active = treatments.where((t) => t['status'] != 'CANCELLED').toList();
  final total = active.fold<int>(0, (s, t) => s + ((t['feeIqd'] as int?) ?? 0));
  final paid = active.fold<int>(0, (s, t) => s + ((t['paidIqd'] as int?) ?? 0));
  String iqd(int v) => '${v.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},')} د.ع';
  final now = DateTime.now().toUtc().add(const Duration(hours: 3));
  final doc = pw.Document(theme: pw.ThemeData.withFont(base: regular, bold: bold), title: 'Treatment plan', author: 'Enkidu IQ');
  doc.addPage(pw.Page(
    pageFormat: PdfPageFormat.a4,
    textDirection: pw.TextDirection.rtl,
    margin: const pw.EdgeInsets.all(32),
    build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
      pw.Row(children: [
        pw.Expanded(
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text('خطة علاج الأسنان وتقدير الكلفة', style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold, color: teal)),
            pw.Text(dentist, style: pw.TextStyle(color: grey, fontSize: 10)),
          ]),
        ),
        pw.Image(logo, width: 40),
      ]),
      pw.Divider(color: teal, thickness: 1.5),
      pw.Text('المراجع: ${patient['firstNameAr']} ${patient['lastNameAr']}  —  الرقم الطبي: ${patient['enkiduId']}  —  التاريخ: ${now.year}/${now.month}/${now.day}', style: const pw.TextStyle(fontSize: 10)),
      pw.SizedBox(height: 14),
      for (var i = 0; i < active.length; i++)
        pw.Container(
          margin: const pw.EdgeInsets.only(bottom: 6),
          padding: const pw.EdgeInsets.all(8),
          decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColor.fromHex('#E2DED3')), borderRadius: pw.BorderRadius.circular(6)),
          child: pw.Row(children: [
            pw.Expanded(
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                pw.Text('${i + 1}. ${procedureOf(active[i]['procedure'] as String?).ar}${active[i]['tooth'] != null ? '  —  السن #${active[i]['tooth']}' : ''}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11)),
                if (active[i]['diagnosis'] != null) pw.Text('${active[i]['diagnosis']}', textDirection: pw.TextDirection.ltr, style: pw.TextStyle(color: grey, fontSize: 9)),
                pw.Text('عدد الجلسات: ${active[i]['sessionsPlanned']}  —  المنجز: ${active[i]['sessionsDone']}', style: const pw.TextStyle(fontSize: 9)),
              ]),
            ),
            pw.Text(iqd((active[i]['feeIqd'] as int?) ?? 0), style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11)),
          ]),
        ),
      pw.SizedBox(height: 8),
      pw.Container(
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(color: PdfColor.fromHex('#F1F7F6'), borderRadius: pw.BorderRadius.circular(6)),
        child: pw.Row(children: [
          pw.Expanded(child: pw.Text('المجموع: ${iqd(total)}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold))),
          pw.Expanded(child: pw.Text('المدفوع: ${iqd(paid)}')),
          pw.Expanded(child: pw.Text('المتبقي: ${iqd(total - paid)}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColor.fromHex('#C0392B')))),
        ]),
      ),
      pw.Spacer(),
      pw.Text('شُرحت لي خطة العلاج والبدائل المتاحة والكلفة التقديرية، وأوافق على البدء بها.', style: const pw.TextStyle(fontSize: 10)),
      pw.SizedBox(height: 24),
      pw.Row(children: [
        pw.Expanded(child: pw.Text('توقيع المراجع: ....................', style: const pw.TextStyle(fontSize: 10))),
        pw.Expanded(child: pw.Text('توقيع الطبيب: ....................', style: const pw.TextStyle(fontSize: 10))),
      ]),
      pw.SizedBox(height: 10),
      pw.Text('الكلفة تقديرية وقد تتغير بحسب ما يظهر أثناء العلاج. صادرة عبر منصة إنكيدو.', style: pw.TextStyle(color: grey, fontSize: 8)),
    ]),
  ));
  return doc.save();
}

// ─────────────────────────── Comprehensive exam ───────────────────────────

class DentalExamScreen extends StatefulWidget {
  const DentalExamScreen({super.key, required this.patientId, required this.orgId, this.last});
  final String patientId, orgId;
  final Map<String, dynamic>? last;
  @override
  State<DentalExamScreen> createState() => _DentalExamScreenState();
}

class _DentalExamScreenState extends State<DentalExamScreen> {
  late final Map<String, dynamic> d = {...((widget.last?['data'] as Map?)?.cast<String, dynamic>() ?? {})};
  final notes = TextEditingController();

  static const options = <String, List<(String, String, String)>>{
    'bop': [('none', 'لا يوجد', 'None'), ('localized', 'موضعي خفيف (أقل من 15٪)', 'Localized < 15%'), ('generalized', 'معمم', 'Generalized')],
    'plaque': [('0', '0 — لا لويحة', '0'), ('1', '1 — خفيفة', '1'), ('2', '2 — متوسطة', '2'), ('3', '3 — كثيفة', '3')],
    'gingiva': [('healthy', 'لثة سليمة', 'Healthy'), ('gingivitis', 'التهاب لثة', 'Gingivitis'), ('periodontitis', 'التهاب دواعم', 'Periodontitis'), ('recession', 'انحسار لثوي', 'Recession')],
    'cold': [('normal', 'استجابة طبيعية', 'Normal'), ('lingering', 'ألم حاد مستمر', 'Lingering pain'), ('none', 'لا استجابة', 'No response'), ('exaggerated', 'استجابة مبالغة', 'Exaggerated')],
    'percussion': [('negative', 'سلبي', 'Negative'), ('positive', 'إيجابي (ألم عند القرع)', 'Positive')],
    'angle': [('I', 'Class I — إطباق طبيعي', 'Class I'), ('II', 'Class II', 'Class II'), ('III', 'Class III', 'Class III')],
    'tmj': [('none', 'لا يوجد (سليم)', 'None'), ('right', 'طقطقة يمين', 'Right click'), ('left', 'طقطقة يسار', 'Left click'), ('both', 'الجانبان', 'Both'), ('pain', 'ألم في المفصل', 'Pain')],
  };

  Widget _pick(String key, String label) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: DropdownButtonFormField<String>(
          initialValue: d[key] as String?,
          isExpanded: true,
          decoration: InputDecoration(labelText: label),
          items: [for (final o in options[key]!) DropdownMenuItem(value: o.$1, child: Text(tr(context, o.$2, o.$3)))],
          onChanged: (v) => setState(() => d[key] = v),
        ),
      );

  Widget _num(String key, String label, {String? suffix}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextFormField(
          initialValue: d[key]?.toString(),
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: label, suffixText: suffix),
          onChanged: (v) => d[key] = v.trim(),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr(context, 'فحوصات الأسنان التخصصية الشاملة', 'Comprehensive dental exam'))),
        body: PageBody(maxWidth: 640, children: [
          if (widget.last != null) Text(tr(context, 'القيم معبأة من آخر فحص (${fmtDate(context, widget.last!['createdAt'])}).', 'Prefilled from the last exam.'), style: Theme.of(context).textTheme.bodySmall),
          Section(title: tr(context, 'اللثة والجيوب', 'Gums & pockets'), child: Column(children: [_pick('gingiva', tr(context, 'حالة اللثة', 'Gingiva')), _pick('bop', tr(context, 'النزف عند السبر (BOP)', 'Bleeding on probing')), _pick('plaque', tr(context, 'مؤشر اللويحة الجرثومية', 'Plaque index'))])),
          Section(
            title: tr(context, 'حيوية العصب', 'Pulp vitality'),
            child: Column(children: [_pick('cold', tr(context, 'فحص البرودة (Cold test)', 'Cold test')), _num('ept', tr(context, 'الفحص الكهربائي (EPT)', 'EPT reading')), _pick('percussion', tr(context, 'القرع (Percussion)', 'Percussion'))]),
          ),
          Section(
            title: tr(context, 'الإطباق والمفصل الفكي', 'Occlusion & TMJ'),
            child: Column(children: [
              _pick('angle', tr(context, 'تصنيف الإطباق (Angle)', 'Angle class')),
              Row(children: [
                Expanded(child: _num('overjet', tr(context, 'البروز Overjet', 'Overjet'), suffix: 'mm')),
                const SizedBox(width: 8),
                Expanded(child: _num('overbite', tr(context, 'التغطية Overbite', 'Overbite'), suffix: '%')),
              ]),
              _pick('tmj', tr(context, 'أصوات المفصل الفكي', 'TMJ sounds')),
              _num('opening', tr(context, 'فتحة الفم القصوى', 'Max opening'), suffix: 'mm'),
            ]),
          ),
          TextField(controller: notes, maxLines: 3, decoration: InputDecoration(labelText: tr(context, 'ملاحظات الفحص', 'Exam notes'))),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            icon: const Icon(Icons.save_rounded),
            label: Text(tr(context, 'حفظ الفحص', 'Save exam')),
            onPressed: () async {
              final data = {...d}..removeWhere((k, v) => v == null || v == '');
              if (notes.text.trim().isNotEmpty) data['notes'] = notes.text.trim();
              final r = await guard(context, () => apiOf(context).post('/patients/${widget.patientId}/dental/exams', {'orgId': widget.orgId, 'data': data}), success: tr(context, 'حُفظ الفحص', 'Saved'));
              if (r != null && context.mounted) Navigator.pop(context);
            },
          ),
        ]),
      );
}

// ─────────────────────────── X-rays ───────────────────────────

class DentalXrayScreen extends StatefulWidget {
  const DentalXrayScreen({super.key, required this.patientId, required this.orgId});
  final String patientId, orgId;
  @override
  State<DentalXrayScreen> createState() => _DentalXrayScreenState();
}

class _DentalXrayScreenState extends State<DentalXrayScreen> {
  Key k = UniqueKey();
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr(context, 'الأشعة السنية', 'Dental X-rays'))),
        floatingActionButton: FloatingActionButton.extended(
          icon: const Icon(Icons.add_photo_alternate_outlined),
          label: Text(tr(context, 'إضافة أشعة', 'Add X-ray')),
          onPressed: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => UploadDocumentScreen(patientId: widget.patientId, orgId: widget.orgId, initialKind: 'RADIOLOGY_IMAGE')));
            setState(() => k = UniqueKey());
          },
        ),
        body: Loader<List<dynamic>>(
          key: k,
          load: () async => (await apiOf(context).get('/patients/${widget.patientId}/documents') as List).where((d) => ['RADIOLOGY_IMAGE', 'RADIOLOGY_REPORT'].contains((d as Map)['kind'])).toList(),
          empty: EmptyState(icon: Icons.settings_overscan_rounded, title: tr(context, 'لا أشعة بعد', 'No X-rays yet'), body: tr(context, 'أضف صورة بانوراما (OPG) أو أشعة ذروية، ثم اعرضها مع التحكم بالتباين وعكس الألوان.', 'Add an OPG or periapical image.')),
          builder: (context, docs, reload) => PageBody(onRefresh: reload, children: [
            for (final d in docs.cast<Map<String, dynamic>>())
              Card(
                child: ListTile(
                  leading: const Icon(Icons.image_outlined),
                  title: Text('${d['title']}'),
                  subtitle: Text(fmtDate(context, d['studyDate'] ?? d['createdAt'])),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => XrayViewer(fileId: d['fileId'] as String, title: '${d['title']}'))),
                ),
              ),
          ]),
        ),
      );
}

/// X-ray viewer with contrast and invert, as radiographs are read.
class XrayViewer extends StatefulWidget {
  const XrayViewer({super.key, required this.fileId, required this.title});
  final String fileId, title;
  @override
  State<XrayViewer> createState() => _XrayViewerState();
}

class _XrayViewerState extends State<XrayViewer> {
  double contrast = 1.0, brightness = 0;
  bool invert = false;
  Uint8List? bytes;
  Object? error;

  @override
  void initState() {
    super.initState();
    apiOf(context).download(widget.fileId).then((b) {
      if (mounted) setState(() => bytes = b);
    }).catchError((e) {
      if (mounted) setState(() => error = e);
    });
  }

  List<double> get _matrix {
    final c = contrast, t = (1 - c) * 128 + brightness;
    final m = <double>[c, 0, 0, 0, t, 0, c, 0, 0, t, 0, 0, c, 0, t, 0, 0, 0, 1, 0];
    if (!invert) return m;
    return [-c, 0, 0, 0, 255 - t, 0, -c, 0, 0, 255 - t, 0, 0, -c, 0, 255 - t, 0, 0, 0, 1, 0];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFF0E1621),
        appBar: AppBar(title: Text(widget.title), backgroundColor: const Color(0xFF0E1621), foregroundColor: Colors.white),
        body: Column(children: [
          Expanded(
            child: bytes == null
                ? Center(child: error != null ? Text(errorText(context, error!), style: const TextStyle(color: Colors.white)) : const CircularProgressIndicator())
                : InteractiveViewer(maxScale: 6, child: Center(child: ColorFiltered(colorFilter: ColorFilter.matrix(_matrix), child: Image.memory(bytes!, errorBuilder: (_, _, _) => Text(tr(context, 'الملف ليس صورة (قد يكون PDF)', 'Not an image'), style: const TextStyle(color: Colors.white)))))),
          ),
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: SafeArea(
              top: false,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(children: [SizedBox(width: 70, child: Text(tr(context, 'التباين', 'Contrast'))), Expanded(child: Slider(value: contrast, min: 0.5, max: 2.5, onChanged: (v) => setState(() => contrast = v))), Text('${(contrast * 100).round()}%')]),
                Row(children: [SizedBox(width: 70, child: Text(tr(context, 'السطوع', 'Brightness'))), Expanded(child: Slider(value: brightness, min: -80, max: 80, onChanged: (v) => setState(() => brightness = v)))]),
                Row(children: [
                  Expanded(child: OutlinedButton.icon(icon: const Icon(Icons.invert_colors), label: Text(tr(context, 'عكس الألوان', 'Invert')), onPressed: () => setState(() => invert = !invert))),
                  const SizedBox(width: 8),
                  Expanded(child: TextButton(onPressed: () => setState(() {
                        contrast = 1;
                        brightness = 0;
                        invert = false;
                      }), child: Text(tr(context, 'إعادة ضبط', 'Reset')))),
                ]),
              ]),
            ),
          ),
        ]),
      );
}

// ─────────────────────────── Plans & instalments tab ───────────────────────────

class TreatmentPlansTab extends StatefulWidget {
  const TreatmentPlansTab({super.key});
  @override
  State<TreatmentPlansTab> createState() => _TreatmentPlansTabState();
}

class _TreatmentPlansTabState extends State<TreatmentPlansTab> {
  String scope = 'open';
  Key k = UniqueKey();
  @override
  Widget build(BuildContext context) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: SegmentedButton<String>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: 'open', label: Text(tr(context, 'قيد المتابعة', 'Open'))),
              ButtonSegment(value: 'balance', label: Text(tr(context, 'أقساط متبقية', 'Balances'))),
              ButtonSegment(value: 'all', label: Text(tr(context, 'الكل', 'All'))),
            ],
            selected: {scope},
            onSelectionChanged: (v) => setState(() {
              scope = v.first;
              k = UniqueKey();
            }),
          ),
        ),
        Expanded(
          child: Loader<Map<String, dynamic>>(
            key: k,
            load: () async => await apiOf(context).get('/dental/treatments', query: {'scope': scope}) as Map<String, dynamic>,
            builder: (context, d, reload) {
              final items = (d['items'] as List).cast<Map<String, dynamic>>();
              final totals = d['totals'] as Map<String, dynamic>;
              return PageBody(onRefresh: reload, children: [
                Row(children: [
                  _kpi(context, Icons.pending_actions_rounded, EnkColors.teal, tr(context, 'خطط مفتوحة', 'Open plans'), '${totals['open']}'),
                  const SizedBox(width: 8),
                  _kpi(context, Icons.account_balance_wallet_rounded, EnkColors.danger, tr(context, 'أقساط مستحقة', 'Outstanding'), fmtIqd(totals['outstandingIqd'])),
                  const SizedBox(width: 8),
                  _kpi(context, Icons.trending_up_rounded, EnkColors.gold, tr(context, 'قيمة المخطط', 'Planned value'), fmtIqd(totals['plannedValueIqd'])),
                ]),
                if (items.isEmpty) EmptyState(icon: Icons.assignment_turned_in_outlined, title: tr(context, 'لا شيء هنا', 'Nothing here')),
                for (final t in items) TreatmentTile(t: t, onChanged: reload, showPatient: true),
              ]);
            },
          ),
        ),
      ]);

  Widget _kpi(BuildContext context, IconData icon, Color color, String label, String value) => Expanded(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(height: 6),
              FittedBox(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
              Text(label, style: const TextStyle(fontSize: 11.5)),
            ]),
          ),
        ),
      );
}
