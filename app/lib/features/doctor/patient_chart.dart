import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'clinic_modules.dart';
import 'medical_card.dart';

import '../../core/api.dart';
import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../common/chat.dart';
import '../common/record_views.dart';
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
                  subtitle: Text([fmtDate(context, o['createdAt']), if (o['resultSummary'] != null) '${o['resultSummary']}'].join(' · ')),
                  trailing: InvestigationStatusPill(o['status'] as String),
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
                      await guard(context, () => api.post('/appointments/${appt['id']}/complete'), success: tr(context, 'اكتمل الموعد', 'Completed'));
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

/// E-prescription composer with allergy screening and explicit override.
class PrescriptionComposer extends StatefulWidget {
  const PrescriptionComposer({super.key, required this.patientId, required this.orgId});
  final String patientId;
  final String orgId;
  @override
  State<PrescriptionComposer> createState() => _PrescriptionComposerState();
}

class _PrescriptionComposerState extends State<PrescriptionComposer> {
  final items = <Map<String, dynamic>>[];
  final notes = TextEditingController();
  final idempotencyKey = Api.newKey(); // one key for this prescription, reused on retry
  bool busy = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'وصفة إلكترونية', 'E-prescription'))),
      floatingActionButton: FloatingActionButton.extended(onPressed: _addItem, icon: const Icon(Icons.add), label: Text(tr(context, 'إضافة دواء', 'Add medicine'))),
      body: PageBody(children: [
        if (items.isEmpty) EmptyState(icon: Icons.medication_outlined, title: tr(context, 'أضف الأدوية', 'Add medicines'), body: tr(context, 'يُفحص كل دواء مقابل حساسية المريض المسجّلة.', 'Each medicine is screened against recorded allergies.')),
        for (var i = 0; i < items.length; i++)
          Card(
            child: ListTile(
              leading: CircleAvatar(child: Text('${i + 1}')),
              title: Text('${items[i]['medicationName']} ${items[i]['strength']}', textDirection: TextDirection.ltr, textAlign: TextAlign.start),
              subtitle: Text('${items[i]['frequency']} · ${items[i]['durationDays']} ${tr(context, 'يوم', 'days')} · ${tr(context, 'الكمية', 'Qty')} ${items[i]['quantity']}'),
              trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => setState(() => items.removeAt(i))),
            ),
          ),
        if (items.isNotEmpty) ...[
          TextField(controller: notes, maxLines: 2, decoration: InputDecoration(labelText: tr(context, 'ملاحظات للمريض أو الصيدلاني', 'Notes for patient or pharmacist'))),
          Text(tr(context, 'فحص التداخلات بين الأدوية غير متاح بعد (لا توجد قاعدة بيانات دوائية مرخّصة مرتبطة).', 'Drug–drug interaction checking is not available yet (no licensed drug database connected).'), style: const TextStyle(color: EnkColors.warning)),
          FilledButton.icon(onPressed: busy ? null : () => _submit(), icon: const Icon(Icons.send), label: Text(tr(context, 'إصدار الوصفة', 'Issue prescription'))),
        ],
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
        'allergyOverrideReason': ?overrideReason,
        'idempotencyKey': idempotencyKey,
      }) as Map<String, dynamic>;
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
    final c = {for (final k in ['medicationName', 'genericName', 'strength', 'dosageForm', 'route', 'frequency', 'durationDays', 'quantity', 'refills', 'instructions']) k: TextEditingController()};
    c['dosageForm']!.text = 'tablet';
    c['route']!.text = tr(context, 'فموي', 'oral');
    c['refills']!.text = '0';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(context, 'دواء', 'Medicine')),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final e in [
                ['medicationName', tr(context, 'اسم الدواء', 'Medicine name')],
                ['genericName', tr(context, 'الاسم العلمي', 'Generic name')],
                ['strength', tr(context, 'التركيز، مثل 500 mg', 'Strength, e.g. 500 mg')],
                ['dosageForm', tr(context, 'الشكل الصيدلاني', 'Dosage form')],
                ['route', tr(context, 'طريقة الإعطاء', 'Route')],
                ['frequency', tr(context, 'الجرعة والتكرار، مثل حبة كل 8 ساعات', 'Dose & frequency')],
                ['durationDays', tr(context, 'المدة بالأيام', 'Duration (days)')],
                ['quantity', tr(context, 'الكمية', 'Quantity')],
                ['refills', tr(context, 'عدد مرات إعادة الصرف', 'Refills')],
                ['instructions', tr(context, 'تعليمات إضافية', 'Instructions')],
              ])
                Padding(padding: const EdgeInsets.only(bottom: 8), child: TextField(controller: c[e[0]], decoration: InputDecoration(labelText: e[1]), keyboardType: ['durationDays', 'quantity', 'refills'].contains(e[0]) ? TextInputType.number : null)),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr(context, 'تراجع', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr(context, 'إضافة', 'Add'))),
        ],
      ),
    );
    if (ok != true) return;
    final d = int.tryParse(c['durationDays']!.text), q = int.tryParse(c['quantity']!.text);
    if (c['medicationName']!.text.trim().length < 2 || c['genericName']!.text.trim().length < 2 || c['strength']!.text.trim().isEmpty || c['frequency']!.text.trim().length < 2 || d == null || q == null) {
      if (mounted) toast(context, tr(context, 'أكمل اسم الدواء والاسم العلمي والتركيز والجرعة والمدة والكمية', 'Complete name, generic, strength, dose, duration and quantity'), error: true);
      return;
    }
    setState(() => items.add({
          'medicationName': c['medicationName']!.text.trim(),
          'genericName': c['genericName']!.text.trim(),
          'strength': c['strength']!.text.trim(),
          'dosageForm': c['dosageForm']!.text.trim(),
          'route': c['route']!.text.trim(),
          'frequency': c['frequency']!.text.trim(),
          'durationDays': d,
          'quantity': q,
          'refills': int.tryParse(c['refills']!.text) ?? 0,
          if (c['instructions']!.text.trim().isNotEmpty) 'instructions': c['instructions']!.text.trim(),
        }));
  }
}
