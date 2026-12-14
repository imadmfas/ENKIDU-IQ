import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../dental/dental_data.dart';
import 'clinic_modules.dart';
import 'medical_card.dart';

import '../../core/api.dart';
import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../clinic/follow_ups.dart';
import '../imaging/imaging.dart';
import '../common/chat.dart';
import '../common/record_views.dart';
import '../common/rx_pdf.dart';
import '../patient/patient_profile.dart';

/// The clinician's view of one patient. Reachable only through a care grant;
/// every opening is recorded in the patient's access log.
class _PatientInvestigations extends StatelessWidget {
  const _PatientInvestigations({super.key, required this.patientId});
  final String patientId;
  @override
  Widget build(BuildContext context) => FutureBuilder<dynamic>(
        future: apiOf(context).get('/patients/$patientId/investigations'),
        builder: (context, snap) {
          final list = ((snap.data as List?) ?? const []).cast<Map<String, dynamic>>();
          if (list.isEmpty) return const SizedBox.shrink();
          return Section(
            title: tr(context, 'التحاليل والأشعة والسونار', 'Tests & imaging'),
            child: Column(children: [
              for (final o in list)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(investigationIcon(o['kind'] as String), color: const Color(0xFF0277BD)),
                  title: Text('${o['name']}'),
                  subtitle: Text([fmtDate(context, o['createdAt']), if (o['targetOrgId'] != null) tr(context, 'أُرسل إلى مركز', 'Sent to a centre'), if (o['resultSummary'] != null) '${o['resultSummary']}'].join(' · ')),
                  trailing: ((o['documentIds'] as List?) ?? const []).isEmpty
                      ? InvestigationStatusPill(o['status'] as String)
                      : FilledButton.tonalIcon(
                          icon: const Icon(Icons.image_search_rounded, size: 18),
                          label: Text(tr(context, 'الصور (${(o['documentIds'] as List).length})', 'Images (${(o['documentIds'] as List).length})')),
                          onPressed: () => openOrderStudy(context, patientId, o),
                        ),
                ),
            ]),
          );
        },
      );
}

class PatientChartScreen extends StatefulWidget {
  const PatientChartScreen({super.key, required this.patientId, this.appointment});
  final String patientId;
  final Map<String, dynamic>? appointment;
  @override
  State<PatientChartScreen> createState() => _PatientChartScreenState();
}

class _PatientChartScreenState extends State<PatientChartScreen> {
  Key k = UniqueKey();

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    final s = context.read<Session>();
    final appt = widget.appointment;
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'ملف المريض', 'Patient chart'))),
      body: Loader<Map<String, dynamic>>(
        key: k,
        load: () async => await api.get('/patients/${widget.patientId}') as Map<String, dynamic>,
        builder: (context, p, reload) {
          final allergies = (p['allergies'] as List).cast<Map<String, dynamic>>();
          final conditions = (p['conditions'] as List).cast<Map<String, dynamic>>();
          final orgId = (appt?['orgId'] as String?) ?? (s.orgsWithRoles(['DOCTOR', 'DENTIST']).firstOrNull?['id'] as String?);
          return PageBody(onRefresh: reload, children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${p['firstNameAr']} ${p['lastNameAr']}', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text('${p['sex'] == 'MALE' ? tr(context, 'ذكر', 'Male') : tr(context, 'أنثى', 'Female')} · ${tr(context, '${ageFrom(p['birthDate'])} سنة', '${ageFrom(p['birthDate'])} y')}${p['bloodType'] != null ? ' · \u2066${p['bloodType']}\u2069' : ''} · ${p['enkiduId']}'),
                  const SizedBox(height: 14),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    if (allergies.isEmpty) Chip(label: Text(tr(context, 'لا حساسية مسجّلة', 'No known allergies'))),
                    for (final a in allergies)
                      Chip(
                        backgroundColor: EnkColors.danger.withValues(alpha: 0.08),
                        avatar: const Icon(Icons.warning_amber, color: EnkColors.danger, size: 18),
                        label: Text('${a['substance']}${a['source'] == 'PATIENT_REPORTED' ? ' *' : ''}'),
                      ),
                    for (final c in conditions) Chip(avatar: const Icon(Icons.monitor_heart_outlined, size: 18), label: Text('${c['name']}')),
                    ActionChip(avatar: const Icon(Icons.add, size: 18), label: Text(tr(context, 'حساسية', 'Allergy')), onPressed: () => _addAllergy(context, reload)),
                    ActionChip(
                      avatar: const Icon(Icons.add_comment_rounded, size: 18, color: EnkColors.teal),
                      label: Text(tr(context, 'شكوى / تشخيص', 'Complaint / diagnosis')),
                      onPressed: () => _addDiagnosis(context, reload),
                    ),
                  ]),
                  if (allergies.any((a) => a['source'] == 'PATIENT_REPORTED')) Text(tr(context, '* أدخلها المريض ولم تُثبَت طبيًّا', '* patient-reported, not clinically verified'), style: Theme.of(context).textTheme.bodySmall),
                ]),
              ),
            ),
            if (orgId == null)
              Card(child: ListTile(leading: const Icon(Icons.info_outline), title: Text(tr(context, 'يجب أن تكون عضوًا في عيادة موثّقة لكتابة التقارير والوصفات', 'You must belong to a verified clinic to write notes and prescriptions'))))
            else
              Wrap(spacing: 10, runSpacing: 10, children: [
                FilledButton.icon(
                  icon: const Icon(Icons.edit_note),
                  label: Text(tr(context, 'تقرير زيارة جديد', 'New visit note')),
                  onPressed: () async {
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => EncounterEditor(patientId: widget.patientId, orgId: orgId, appointmentId: appt?['id'] as String?)));
                    setState(() => k = UniqueKey());
                  },
                ),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.medication_outlined),
                  label: Text(tr(context, 'وصفة جديدة', 'New prescription')),
                  onPressed: () async {
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => PrescriptionComposer(patientId: widget.patientId, orgId: orgId)));
                    setState(() => k = UniqueKey());
                  },
                ),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.biotech_rounded),
                  label: Text(tr(context, 'طلب فحص', 'Order test')),
                  onPressed: () => orderInvestigation(context, widget.patientId, orgId, () async => setState(() => k = UniqueKey())),
                ),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.radar_rounded),
                  label: Text(tr(context, 'إرسال لمختبر أو مركز أشعة', 'Send to lab / imaging')),
                  onPressed: () => sendToCentre(context, widget.patientId, orgId, () async => setState(() => k = UniqueKey())),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.qr_code_2_rounded),
                  label: Text(tr(context, 'البطاقة والباركود', 'Card & barcode')),
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => MedicalCardScreen(patient: p))),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.upload_file),
                  label: Text(tr(context, 'إرفاق نتيجة', 'Attach result')),
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => UploadDocumentScreen(patientId: widget.patientId, orgId: orgId))),
                ),
                if (p['userId'] != null)
                  OutlinedButton.icon(icon: const Icon(Icons.chat_bubble_outline), label: Text(tr(context, 'مراسلة', 'Message')), onPressed: () => openChatWith(context, p['userId'] as String, '${p['firstNameAr']} ${p['lastNameAr']}')),
                if (appt != null && ['BOOKED', 'CHECKED_IN', 'IN_EXAM'].contains(appt['status']))
                  OutlinedButton.icon(
                    icon: const Icon(Icons.check_circle_outline),
                    label: Text(tr(context, 'إنهاء الموعد', 'Complete visit')),
                    onPressed: () async {
                      final done = await guard(context, () => api.post('/appointments/${appt['id']}/complete'), success: tr(context, 'اكتمل الموعد', 'Completed'));
                      if (done != null && context.mounted) await showFollowUpSheet(context, appointmentId: appt['id'] as String, patientName: '${p['firstNameAr']} ${p['lastNameAr']}');
                      if (context.mounted) Navigator.pop(context);
                    },
                  ),
              ]),
            _PatientInvestigations(key: ValueKey(k), patientId: widget.patientId),
            SizedBox(height: 520, child: Card(clipBehavior: Clip.antiAlias, child: TimelineView(key: k, patientId: widget.patientId))),
          ]);
        },
      ),
    );
  }

  /// Adds what the patient suffers from (English), offered as a one-tap Dx on the prescription.
  Future<void> _addDiagnosis(BuildContext context, Future<void> Function() reload) async {
    final ctrl = TextEditingController();
    bool chronic = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(tr(context, 'شكوى أو تشخيص', 'Complaint or diagnosis')),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(tr(context, 'يُكتب بالإنجليزية ليُطبع في الراجيتة.', 'Written in English for the prescription.'), style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 8),
                TextField(controller: ctrl, autofocus: true, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'Diagnosis / complaint', hintText: 'e.g. Hypertension')),
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [for (final d in _commonDiagnoses) ActionChip(label: Text(d), onPressed: () => set(() => ctrl.text = d))]),
                SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(tr(context, 'مرض مزمن', 'Chronic')), value: chronic, onChanged: (v) => set(() => chronic = v)),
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
    if (ok != true || ctrl.text.trim().length < 2 || !context.mounted) return;
    await guard(context, () => apiOf(context).post('/patients/${widget.patientId}/conditions', {'name': ctrl.text.trim(), 'chronic': chronic}), success: tr(context, 'أُضيف إلى ملف المريض', 'Added to the file'));
    await reload();
  }

  Future<void> _addAllergy(BuildContext context, Future<void> Function() reload) async {
    final substance = await promptText(context, tr(context, 'المادة المسببة للحساسية', 'Allergen'), minLength: 2);
    if (substance == null || !context.mounted) return;
    await guard(context, () => apiOf(context).post('/patients/${widget.patientId}/allergies', {'substance': substance, 'severity': 'UNKNOWN'}), success: tr(context, 'أُضيفت وموثّقة باسمك', 'Added as clinician-verified'));
    await reload();
  }
}

/// SOAP documentation with draft → sign → amend lifecycle.
class EncounterEditor extends StatefulWidget {
  const EncounterEditor({super.key, required this.patientId, required this.orgId, this.appointmentId, this.existing});
  final String patientId;
  final String orgId;
  final String? appointmentId;
  final Map<String, dynamic>? existing;
  @override
  State<EncounterEditor> createState() => _EncounterEditorState();
}

class _EncounterEditorState extends State<EncounterEditor> {
  final f = <String, TextEditingController>{
    for (final k in ['chiefComplaint', 'historyOfPresentIllness', 'subjective', 'objective', 'assessment', 'plan', 'followUpInstructions', 'bpSystolic', 'bpDiastolic', 'heartRate', 'temperatureC', 'spo2', 'weightKg', 'dxCode', 'dxText']) k: TextEditingController(),
  };
  Map<String, dynamic>? enc;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    enc = widget.existing;
    final c = (enc?['content'] as Map?)?.cast<String, dynamic>();
    if (c != null) {
      for (final k in ['chiefComplaint', 'historyOfPresentIllness', 'subjective', 'objective', 'assessment', 'plan', 'followUpInstructions']) {
        f[k]!.text = (c[k] as String?) ?? '';
      }
      final v = (c['vitals'] as Map?) ?? {};
      for (final k in ['bpSystolic', 'bpDiastolic', 'heartRate', 'temperatureC', 'spo2', 'weightKg']) {
        f[k]!.text = v[k]?.toString() ?? '';
      }
      final dx = ((c['diagnoses'] as List?) ?? const []).cast<Map>().firstOrNull;
      f['dxCode']!.text = (dx?['icd10'] as String?) ?? '';
      f['dxText']!.text = (dx?['text'] as String?) ?? '';
    }
  }

  Map<String, dynamic> _content() {
    num? n(String k) => num.tryParse(f[k]!.text.trim());
    String? t(String k) => f[k]!.text.trim().isEmpty ? null : f[k]!.text.trim();
    final vitals = {for (final k in ['bpSystolic', 'bpDiastolic', 'heartRate', 'temperatureC', 'spo2', 'weightKg']) if (n(k) != null) k: n(k)};
    return {
      for (final k in ['chiefComplaint', 'historyOfPresentIllness', 'subjective', 'objective', 'assessment', 'plan', 'followUpInstructions']) if (t(k) != null) k: t(k),
      if (vitals.isNotEmpty) 'vitals': vitals,
      if (t('dxText') != null) 'diagnoses': [{'text': t('dxText'), 'primary': true, if (t('dxCode') != null) 'icd10': t('dxCode')!.toUpperCase()}],
    };
  }

  Future<void> _save({bool sign = false, String? amendReason}) async {
    setState(() => busy = true);
    final api = apiOf(context);
    final r = await guard(context, () async {
      Map<String, dynamic> e;
      if (enc == null) {
        e = await api.post('/encounters', {'patientId': widget.patientId, 'orgId': widget.orgId, 'appointmentId': ?widget.appointmentId, 'content': _content()}) as Map<String, dynamic>;
      } else if (amendReason != null) {
        e = await api.post('/encounters/${enc!['id']}/amend', {'content': _content(), 'reason': amendReason}) as Map<String, dynamic>;
      } else {
        e = await api.put('/encounters/${enc!['id']}/draft', {'content': _content()}) as Map<String, dynamic>;
      }
      if (sign) e = await api.post('/encounters/${e['id']}/sign') as Map<String, dynamic>;
      return e;
    }, success: sign ? tr(context, 'وُقّع التقرير ولا يمكن تعديله إلا بتصحيح موثّق', 'Signed; further changes require a traceable amendment') : tr(context, 'حُفظت المسودة', 'Draft saved'));
    if (mounted) {
      setState(() {
      busy = false;
      if (r != null) enc = r;
    });
    }
  }

  @override
  Widget build(BuildContext context) {
    final signed = enc?['status'] == 'SIGNED';
    Widget field(String k, String label, {int lines = 2}) => Padding(padding: const EdgeInsets.only(bottom: 12), child: TextField(controller: f[k], minLines: 1, maxLines: lines, decoration: InputDecoration(labelText: label)));
    Widget num(String k, String label) => SizedBox(width: 120, child: TextField(controller: f[k], keyboardType: const TextInputType.numberWithOptions(decimal: true), textDirection: TextDirection.ltr, decoration: InputDecoration(labelText: label)));
    return Scaffold(
      appBar: AppBar(title: Text(signed ? tr(context, 'تقرير موقّع', 'Signed note') : tr(context, 'تقرير زيارة', 'Visit note')), actions: [if (enc != null) Padding(padding: const EdgeInsets.all(12), child: StatusChip(enc!['status'] as String))]),
      body: PageBody(children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              field('chiefComplaint', tr(context, 'الشكوى الرئيسية', 'Chief complaint'), lines: 1),
              field('historyOfPresentIllness', tr(context, 'القصة المرضية الحالية', 'History of present illness'), lines: 4),
              field('subjective', tr(context, 'S — الأعراض كما يصفها المريض', 'S — Subjective'), lines: 4),
              Text(tr(context, 'العلامات الحيوية', 'Vital signs'), style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [num('bpSystolic', 'SBP'), num('bpDiastolic', 'DBP'), num('heartRate', 'HR'), num('temperatureC', '°C'), num('spo2', 'SpO₂ %'), num('weightKg', 'kg')]),
              const SizedBox(height: 12),
              field('objective', tr(context, 'O — الفحص السريري والمعطيات', 'O — Objective / examination'), lines: 4),
              field('assessment', tr(context, 'A — التقييم', 'A — Assessment'), lines: 3),
              Row(children: [
                SizedBox(width: 130, child: TextField(controller: f['dxCode'], textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'ICD-10'))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: f['dxText'], decoration: InputDecoration(labelText: tr(context, 'التشخيص الرئيسي', 'Primary diagnosis')))),
              ]),
              const SizedBox(height: 12),
              field('plan', tr(context, 'P — الخطة العلاجية', 'P — Plan'), lines: 4),
              field('followUpInstructions', tr(context, 'تعليمات المتابعة', 'Follow-up instructions'), lines: 2),
              const SizedBox(height: 6),
              if (!signed)
                Row(children: [
                  Expanded(child: OutlinedButton(onPressed: busy ? null : () => _save(), child: Text(tr(context, 'حفظ مسودة', 'Save draft')))),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: busy
                          ? null
                          : () async {
                              if (await confirm(context, tr(context, 'توقيع التقرير؟', 'Sign this note?'), tr(context, 'بعد التوقيع لا يُعدَّل التقرير إلا بتصحيح مسبَّب يحفظ النسخة الأصلية.', 'After signing, changes are only possible as a reasoned amendment that keeps the original.'))) {
                                await _save(sign: true);
                              }
                            },
                      child: Text(tr(context, 'توقيع', 'Sign')),
                    ),
                  ),
                ])
              else ...[
                OutlinedButton.icon(
                  icon: const Icon(Icons.history_edu),
                  label: Text(tr(context, 'حفظ التعديلات بوصفها تصحيحًا موثّقًا', 'Save changes as an amendment')),
                  onPressed: busy
                      ? null
                      : () async {
                          final reason = await promptText(context, tr(context, 'سبب التصحيح', 'Reason for amendment'), minLength: 5);
                          if (reason != null) await _save(amendReason: reason);
                        },
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  title: Text(tr(context, 'إتاحة التقرير للمريض', 'Release to patient')),
                  value: enc!['releasedToPatient'] == true,
                  onChanged: (v) async {
                    final r = await guard(context, () => apiOf(context).post('/encounters/${enc!['id']}/release', {'released': v}));
                    if (r != null) setState(() => enc = r as Map<String, dynamic>);
                  },
                ),
              ],
            ]),
          ),
        ),
      ]),
    );
  }
}

/// E-prescription (راجيتة) composer: complaint and diagnosis printed in English,
/// quick medicine entry, allergy screening with explicit override, save-and-print in one step.
class PrescriptionComposer extends StatefulWidget {
  const PrescriptionComposer({super.key, required this.patientId, required this.orgId, this.newPatient = false, this.dental = false});
  final String patientId;
  final String orgId;
  final bool newPatient;
  final bool dental;
  @override
  State<PrescriptionComposer> createState() => _PrescriptionComposerState();
}

const _commonComplaints = ['Fever', 'Cough', 'Sore throat', 'Headache', 'Abdominal pain', 'Back pain', 'Chest pain', 'Shortness of breath', 'Vomiting', 'Diarrhea', 'Dizziness', 'Joint pain', 'Skin rash', 'Follow-up'];
const _commonDiagnoses = ['Upper respiratory tract infection', 'Acute tonsillitis', 'Acute gastroenteritis', 'Hypertension', 'Type 2 diabetes mellitus', 'Urinary tract infection', 'Migraine', 'Iron deficiency anemia', 'Gastritis', 'Low back pain', 'Allergic rhinitis', 'Bronchial asthma'];

class _PrescriptionComposerState extends State<PrescriptionComposer> {
  final items = <Map<String, dynamic>>[];
  final notes = TextEditingController();
  final complaint = TextEditingController();
  final diagnosis = TextEditingController();
  final idempotencyKey = Api.newKey(); // one key for this prescription, reused on retry
  bool busy = false;
  Map<String, dynamic>? patient;

  @override
  void initState() {
    super.initState();
    apiOf(context).get('/patients/${widget.patientId}').then((p) {
      if (!mounted) return;
      final m = p as Map<String, dynamic>;
      // diagnoses recorded in the file today are pre-filled on the prescription
      final today = dateStr(baghdadNow());
      final fresh = ((m['conditions'] as List?) ?? const []).cast<Map<String, dynamic>>().where((c) => dateStr(toLocal(c['createdAt'])) == today).map((c) => '${c['name']}');
      if (diagnosis.text.isEmpty && fresh.isNotEmpty) diagnosis.text = fresh.join(', ');
      setState(() => patient = m);
    }).catchError((_) {});
  }

  /// Two compact scrollable rows of quick picks.
  Widget _chipRow(List<Widget> chips) {
    final half = (chips.length / 2).ceil();
    Widget row(List<Widget> c) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [for (final w in c) Padding(padding: const EdgeInsetsDirectional.only(end: 6), child: w)]),
        );
    return Column(children: [row(chips.sublist(0, half)), const SizedBox(height: 6), row(chips.sublist(half))]);
  }

  void _append(TextEditingController c, String v) {
    final t = c.text.trim();
    c.text = t.isEmpty ? v : (t.split(', ').contains(v) ? t : '$t, $v');
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final p = patient;
    final conditions = ((p?['conditions'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final allergies = ((p?['allergies'] as List?) ?? const []).cast<Map<String, dynamic>>();
    Widget en(TextEditingController c, String label, String hint) => TextField(
          controller: c,
          textDirection: TextDirection.ltr,
          maxLines: null,
          decoration: InputDecoration(labelText: label, hintText: hint, hintTextDirection: TextDirection.ltr),
        );
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'الراجيتة', 'Prescription'))),
      floatingActionButton: FloatingActionButton.extended(onPressed: _addItem, icon: const Icon(Icons.add), label: Text(tr(context, 'إضافة دواء', 'Add medicine'))),
      body: PageBody(children: [
        if (p != null)
          Card(
            color: EnkColors.teal.withValues(alpha: 0.06),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (widget.newPatient)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(children: [
                      const Icon(Icons.check_circle, color: EnkColors.success, size: 20),
                      const SizedBox(width: 6),
                      Expanded(child: Text(tr(context, 'أُنشئ الملف وتولّد الرقم الطبي', 'File created, medical number issued'), style: const TextStyle(color: EnkColors.success, fontWeight: FontWeight.w600))),
                    ]),
                  ),
                Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${p['firstNameAr']} ${p['lastNameAr']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
                      Text('${p['sex'] == 'MALE' ? tr(context, 'ذكر', 'Male') : tr(context, 'أنثى', 'Female')} · ${tr(context, '${ageFrom(p['birthDate'])} سنة', '${ageFrom(p['birthDate'])} y')} · ${p['enkiduId']}'),
                    ]),
                  ),
                  IconButton.filledTonal(
                    tooltip: tr(context, 'البطاقة والباركود', 'Card & barcode'),
                    icon: const Icon(Icons.qr_code_2_rounded),
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => MedicalCardScreen(patient: p))),
                  ),
                ]),
                if (allergies.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text('${tr(context, 'حساسية', 'Allergy')}: ${allergies.map((a) => a['substance']).join('، ')}', style: const TextStyle(color: EnkColors.danger, fontWeight: FontWeight.w600)),
                  ),
              ]),
            ),
          ),
        Section(
          title: tr(context, 'الشكوى والتشخيص (تُطبع بالإنجليزية)', 'Complaint & diagnosis (printed in English)'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            en(complaint, 'C/O — Chief complaint', 'e.g. Fever and cough for 3 days'),
            const SizedBox(height: 6),
            _chipRow([for (final c in (widget.dental ? dentalComplaints : _commonComplaints)) ActionChip(label: Text(c), onPressed: () => _append(complaint, c))]),
            const SizedBox(height: 14),
            en(diagnosis, 'Dx — Diagnosis', 'e.g. Acute tonsillitis'),
            const SizedBox(height: 6),
            _chipRow([
              for (final c in conditions) ActionChip(avatar: const Icon(Icons.history, size: 16), label: Text('${c['name']}'), onPressed: () => _append(diagnosis, '${c['name']}')),
              for (final d in (widget.dental ? dentalDiagnoses : _commonDiagnoses)) ActionChip(label: Text(d), onPressed: () => _append(diagnosis, d)),
            ]),
          ]),
        ),
        Section(
          title: 'Rx',
          trailing: TextButton.icon(onPressed: _addItem, icon: const Icon(Icons.add), label: Text(tr(context, 'دواء', 'Medicine'))),
          child: Column(children: [
            if (widget.dental) ...[
              Align(alignment: AlignmentDirectional.centerStart, child: Text(tr(context, 'أدوية الأسنان الشائعة — لمسة واحدة للإضافة', 'Common dental medicines — one tap'), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5))),
              const SizedBox(height: 6),
              _chipRow([
                for (final m in dentalQuickMeds)
                  ActionChip(
                    avatar: const Icon(Icons.add, size: 16),
                    label: Text('${m.$1}${m.$2 == '-' ? '' : ' ${m.$2}'}'),
                    onPressed: () => setState(() => items.add({
                          'medicationName': m.$3 == 'Mouthwash' || m.$3 == 'Gel' ? m.$1 : '${m.$3} ${m.$1}',
                          'genericName': m.$1,
                          'strength': m.$2,
                          'dosageForm': m.$3,
                          'route': m.$3 == 'Mouthwash' || m.$3 == 'Gel' ? 'topical' : 'oral',
                          'frequency': m.$4,
                          'durationDays': m.$5,
                          'quantity': 1,
                          'instructions': ?m.$6,
                        })),
                  ),
              ]),
              const SizedBox(height: 10),
            ],
            if (items.isEmpty) Text(tr(context, 'أضف الأدوية؛ يُفحص كل دواء مقابل حساسية المريض المسجّلة.', 'Add medicines; each is screened against recorded allergies.')),
            for (var i = 0; i < items.length; i++)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(child: Text('${i + 1}')),
                title: Text('${items[i]['medicationName']} ${items[i]['strength']}', textDirection: TextDirection.ltr, textAlign: TextAlign.start),
                subtitle: Text('${items[i]['frequency']} · ${items[i]['durationDays']} ${tr(context, 'يوم', 'days')}${items[i]['instructions'] != null ? ' · ${items[i]['instructions']}' : ''}', textDirection: TextDirection.ltr, textAlign: TextAlign.start),
                trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => setState(() => items.removeAt(i))),
              ),
          ]),
        ),
        if (widget.dental) ...[
          Text(tr(context, 'تعليمات ما بعد الجلسة / القلع', 'Post-op instructions'), style: const TextStyle(fontWeight: FontWeight.w600)),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final i in postOpInstructions)
              ActionChip(label: Text(i, style: const TextStyle(fontSize: 12)), onPressed: () => setState(() => notes.text = notes.text.trim().isEmpty ? i : '${notes.text.trim()}\n$i')),
          ]),
        ],
        TextField(controller: notes, maxLines: widget.dental ? 4 : 2, decoration: InputDecoration(labelText: widget.dental ? tr(context, 'تعليمات للمريض', 'Patient instructions') : tr(context, 'ملاحظات للمريض أو الصيدلاني (اختياري)', 'Notes (optional)'))),
        FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
          onPressed: busy || items.isEmpty ? null : () => _submit(),
          icon: const Icon(Icons.print_rounded),
          label: Text(tr(context, 'حفظ وطباعة الراجيتة', 'Save & print')),
        ),
        Text(tr(context, 'تُحفظ الوصفة في سجل العيادة وملف المريض تلقائيًّا. فحص التداخلات بين الأدوية غير متاح بعد.', 'Saved to the clinic record and patient file automatically. Drug–drug interaction checking is not available yet.'), style: Theme.of(context).textTheme.bodySmall),
      ]),
    );
  }

  Future<void> _submit({String? overrideReason}) async {
    setState(() => busy = true);
    try {
      final rx = await apiOf(context).post('/prescriptions', {
        'patientId': widget.patientId,
        'orgId': widget.orgId,
        'items': items,
        if (notes.text.trim().isNotEmpty) 'notes': notes.text.trim(),
        if (complaint.text.trim().isNotEmpty) 'chiefComplaint': complaint.text.trim(),
        if (diagnosis.text.trim().isNotEmpty) 'diagnosis': diagnosis.text.trim(),
        'allergyOverrideReason': ?overrideReason,
        'idempotencyKey': idempotencyKey,
      }) as Map<String, dynamic>;
      if (!mounted) return;
      toast(context, tr(context, 'حُفظت الوصفة ${rx['rxNumber']}', 'Saved ${rx['rxNumber']}'));
      try {
        await printPrescription(context, rx);
      } catch (_) {/* printing can be retried from the prescription view */}
      if (!mounted) return;
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => PrescriptionView(id: rx['id'] as String)));
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'ALLERGY_CONFLICT') {
        final conflicts = (e.details['conflicts'] as List).cast<Map>();
        final reason = await showDialog<String>(
          context: context,
          builder: (c) {
            final ctrl = TextEditingController();
            return AlertDialog(
              icon: const Icon(Icons.warning_amber, color: EnkColors.danger, size: 36),
              title: Text(tr(context, 'تعارض مع حساسية مسجّلة', 'Allergy conflict')),
              content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final x in conflicts) Text('• ${x['medication']} ↔ ${x['allergy']} (${x['severity']})'),
                const SizedBox(height: 12),
                TextField(controller: ctrl, maxLines: 2, decoration: InputDecoration(labelText: tr(context, 'سبب المتابعة رغم التعارض (10 أحرف على الأقل)', 'Reason to proceed (min. 10 chars)'))),
              ]),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c), child: Text(tr(context, 'تعديل الوصفة', 'Revise'))),
                FilledButton(style: FilledButton.styleFrom(backgroundColor: EnkColors.danger), onPressed: () => ctrl.text.trim().length >= 10 ? Navigator.pop(c, ctrl.text.trim()) : null, child: Text(tr(context, 'متابعة بمسؤوليتي', 'Proceed'))),
              ],
            );
          },
        );
        if (reason != null) return _submit(overrideReason: reason);
      } else {
        toast(context, errorText(context, e), error: true);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _addItem() async {
    final name = TextEditingController();
    final strength = TextEditingController();
    final generic = TextEditingController();
    final days = TextEditingController(text: '5');
    final extra = TextEditingController();
    String form = 'Tab.';
    String freq = '1 x 3';
    const forms = ['Tab.', 'Cap.', 'Syrup', 'Inj.', 'Drops', 'Cream', 'Oint.', 'Supp.', 'Inhaler', 'Sachet'];
    const freqs = ['1 x 1', '1 x 2', '1 x 3', '1 x 4', 'Every 6 h', 'At bedtime', 'When needed (PRN)'];
    const tips = ['After meals', 'Before meals', 'On empty stomach', 'Plenty of water'];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(tr(context, 'دواء', 'Medicine')),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    TextField(controller: name, autofocus: true, decoration: InputDecoration(labelText: tr(context, 'اسم الدواء', 'Medicine name'), hintText: 'Augmentin')),
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(child: TextField(controller: strength, decoration: InputDecoration(labelText: tr(context, 'التركيز', 'Strength'), hintText: '625 mg'))),
                      const SizedBox(width: 8),
                      Expanded(child: TextField(controller: generic, decoration: InputDecoration(labelText: tr(context, 'الاسم العلمي', 'Generic')))),
                    ]),
                  ]),
                ),
                const SizedBox(height: 10),
                Wrap(spacing: 6, runSpacing: 6, children: [for (final f in forms) ChoiceChip(label: Text(f, textDirection: TextDirection.ltr), selected: form == f, onSelected: (_) => set(() => form = f))]),
                const SizedBox(height: 10),
                Text(tr(context, 'الجرعة', 'Dose'), style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Wrap(spacing: 6, runSpacing: 6, children: [for (final f in freqs) ChoiceChip(label: Text(f, textDirection: TextDirection.ltr), selected: freq == f, onSelected: (_) => set(() => freq = f))]),
                const SizedBox(height: 10),
                TextField(controller: days, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'المدة بالأيام', 'Duration (days)'))),
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final t in tips) ActionChip(label: Text(t), onPressed: () => set(() => extra.text = extra.text.trim().isEmpty ? t : '${extra.text.trim()}, $t')),
                ]),
                const SizedBox(height: 6),
                TextField(controller: extra, textDirection: TextDirection.ltr, decoration: InputDecoration(labelText: tr(context, 'تعليمات (اختياري)', 'Instructions (optional)'))),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr(context, 'تراجع', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr(context, 'إضافة', 'Add'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final d = int.tryParse(days.text.trim());
    if (name.text.trim().length < 2 || d == null || d < 1) {
      if (mounted) toast(context, tr(context, 'اكتب اسم الدواء والمدة', 'Enter the medicine name and duration'), error: true);
      return;
    }
    const routes = {'Inj.': 'injection', 'Drops': 'drops', 'Cream': 'topical', 'Oint.': 'topical', 'Supp.': 'rectal', 'Inhaler': 'inhalation'};
    setState(() => items.add({
          'medicationName': '$form ${name.text.trim()}',
          'genericName': generic.text.trim().length >= 2 ? generic.text.trim() : name.text.trim(),
          'strength': strength.text.trim().isEmpty ? '-' : strength.text.trim(),
          'dosageForm': form,
          'route': routes[form] ?? 'oral',
          'frequency': freq,
          'durationDays': d,
          'quantity': 1,
          if (extra.text.trim().isNotEmpty) 'instructions': extra.text.trim(),
        }));
  }
}
