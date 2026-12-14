import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/theme.dart';
import '../../core/ui.dart';
import '../imaging/imaging.dart';
import 'rx_pdf.dart';

/// Chronological personal health record. The server decides what each viewer may see.
class TimelineView extends StatelessWidget {
  const TimelineView({super.key, required this.patientId});
  final String patientId;

  static IconData _icon(String kind) => switch (kind) {
        'APPOINTMENT' => Icons.event_outlined,
        'ENCOUNTER' => Icons.description_outlined,
        'PRESCRIPTION' => Icons.medication_outlined,
        _ => Icons.insert_drive_file_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Loader<Map<String, dynamic>>(
      load: () async => await api.get('/patients/$patientId/timeline') as Map<String, dynamic>,
      builder: (context, d, reload) {
        final items = (d['items'] as List).cast<Map<String, dynamic>>();
        if (items.isEmpty) {
          return EmptyState(icon: Icons.folder_open, title: tr(context, 'سجلك فارغ حتى الآن', 'Your record is empty so far'), body: tr(context, 'ستظهر هنا زياراتك ووصفاتك وتحاليلك تباعًا.', 'Visits, prescriptions and results will appear here.'));
        }
        return PageBody(onRefresh: reload, children: [
          for (final it in items)
            Card(
              child: ListTile(
                leading: CircleAvatar(child: Icon(_icon(it['kind'] as String))),
                title: Text(_title(context, it)),
                subtitle: Text([fmtDate(context, it['at']), if (it['doctor'] != null) it['doctor'] as String].join(' · ')),
                trailing: it['status'] != null ? StatusChip(it['status'] as String) : (it['source'] != null ? StatusChip(it['source'] as String) : null),
                onTap: () => _open(context, it),
              ),
            ),
        ]);
      },
    );
  }

  String _title(BuildContext c, Map<String, dynamic> it) => switch (it['kind']) {
        'APPOINTMENT' => tr(c, 'موعد', 'Appointment'),
        'ENCOUNTER' => tr(c, 'تقرير زيارة', 'Visit note'),
        'PRESCRIPTION' => '${tr(c, 'وصفة', 'Prescription')}: ${(it['medications'] as List).join('، ')}',
        _ => '${it['title']}',
      };

  void _open(BuildContext context, Map<String, dynamic> it) {
    final id = it['id'] as String;
    Widget? page = switch (it['kind']) {
      'ENCOUNTER' => EncounterView(id: id),
      'PRESCRIPTION' => PrescriptionView(id: id),
      'DOCUMENT' => DocumentView(patientId: patientId, documentId: id, title: it['title'] as String),
      _ => null,
    };
    if (page != null) Navigator.push(context, MaterialPageRoute(builder: (_) => page));
  }
}

class EncounterView extends StatelessWidget {
  const EncounterView({super.key, required this.id});
  final String id;
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'تقرير الزيارة', 'Visit note'))),
      body: Loader<Map<String, dynamic>>(
        load: () async => await apiOf(context).get('/encounters/$id') as Map<String, dynamic>,
        builder: (context, e, _) => PageBody(children: [EncounterContentCard(e: e)]),
      ),
    );
  }
}

class EncounterContentCard extends StatelessWidget {
  const EncounterContentCard({super.key, required this.e});
  final Map<String, dynamic> e;
  @override
  Widget build(BuildContext context) {
    final c = (e['content'] as Map?)?.cast<String, dynamic>() ?? {};
    final vitals = (c['vitals'] as Map?)?.cast<String, dynamic>();
    final dx = ((c['diagnoses'] as List?) ?? const []).cast<Map>();
    Widget block(String label, String? v) => v == null || v.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(v),
            ]),
          );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('${e['doctorName'] ?? ''}', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
            StatusChip(e['status'] as String),
          ]),
          Text(fmtDateTime(context, e['signedAt'] ?? e['createdAt'])),
          if ((e['currentVersion'] as int? ?? 1) > 1)
            Padding(padding: const EdgeInsets.only(top: 6), child: Text(tr(context, 'مُعدَّل (الإصدار ${e['currentVersion']}): ${e['amendmentReason'] ?? ''}', 'Amended (v${e['currentVersion']}): ${e['amendmentReason'] ?? ''}'), style: const TextStyle(color: EnkColors.warning))),
          const Divider(height: 28),
          block(tr(context, 'الشكوى الرئيسية', 'Chief complaint'), c['chiefComplaint'] as String?),
          block(tr(context, 'القصة المرضية', 'History of present illness'), c['historyOfPresentIllness'] as String?),
          block(tr(context, 'S — الأعراض كما يصفها المريض', 'S — Subjective'), c['subjective'] as String?),
          if (vitals != null && vitals.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                if (vitals['bpSystolic'] != null) Chip(label: Text('BP ${vitals['bpSystolic']}/${vitals['bpDiastolic'] ?? '-'}')),
                if (vitals['heartRate'] != null) Chip(label: Text('HR ${vitals['heartRate']}')),
                if (vitals['temperatureC'] != null) Chip(label: Text('T ${vitals['temperatureC']}°C')),
                if (vitals['spo2'] != null) Chip(label: Text('SpO₂ ${vitals['spo2']}%')),
                if (vitals['weightKg'] != null) Chip(label: Text('${vitals['weightKg']} kg')),
                if (vitals['glucoseMgDl'] != null) Chip(label: Text('Glu ${vitals['glucoseMgDl']}')),
              ]),
            ),
          block(tr(context, 'O — الفحص والمعطيات', 'O — Objective'), [c['objective'], c['physicalExamination']].whereType<String>().join('\n')),
          block(tr(context, 'A — التقييم', 'A — Assessment'), c['assessment'] as String?),
          if (dx.isNotEmpty)
            block(tr(context, 'التشخيص', 'Diagnosis'), dx.map((d) => '${d['icd10'] != null ? '[${d['icd10']}] ' : ''}${d['text']}').join('\n')),
          block(tr(context, 'P — الخطة', 'P — Plan'), c['plan'] as String?),
          block(tr(context, 'تعليمات المتابعة', 'Follow-up'), c['followUpInstructions'] as String?),
        ]),
      ),
    );
  }
}

class PrescriptionView extends StatelessWidget {
  const PrescriptionView({super.key, required this.id});
  final String id;
  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'الوصفة الطبية', 'Prescription'))),
      body: Loader<Map<String, dynamic>>(
        load: () async => await api.get('/prescriptions/$id') as Map<String, dynamic>,
        builder: (context, rx, reload) {
          final items = (rx['items'] as List).cast<Map<String, dynamic>>();
          final patient = rx['patient'] as Map<String, dynamic>;
          return PageBody(onRefresh: reload, children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Expanded(child: SelectableText('${rx['rxNumber']}', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                    StatusChip(rx['status'] as String),
                  ]),
                  const SizedBox(height: 8),
                  KeyValue(tr(context, 'المريض', 'Patient'), '${patient['firstNameAr']} ${patient['lastNameAr']}'),
                  KeyValue(tr(context, 'الطبيب', 'Prescriber'), '${(rx['prescriber'] as Map?)?['name'] ?? ''}'),
                  KeyValue(tr(context, 'التاريخ', 'Date'), fmtDate(context, rx['createdAt'])),
                  KeyValue(tr(context, 'صالحة حتى', 'Valid until'), fmtDate(context, rx['expiresAt'])),
                  if (rx['chiefComplaint'] != null) KeyValue('C/O', '${rx['chiefComplaint']}'),
                  if (rx['diagnosis'] != null) KeyValue('Dx', '${rx['diagnosis']}'),
                  const Divider(height: 26),
                  for (final i in items)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.medication),
                      title: Text('${i['medicationName']} ${i['strength']}', textDirection: TextDirection.ltr, textAlign: TextAlign.start),
                      subtitle: Text('${i['frequency']} · ${tr(context, '${i['durationDays']} يوم', '${i['durationDays']} days')} · ${i['route']}${i['instructions'] != null ? '\n${i['instructions']}' : ''}'),
                      trailing: Text('${i['dispensedQuantity']}/${(i['quantity'] as int) * (1 + (i['refills'] as int))}'),
                    ),
                  if (rx['notes'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('${rx['notes']}')),
                ]),
              ),
            ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(children: [
                  Text(tr(context, 'رمز الصيدلية', 'Pharmacy code'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 10),
                  Container(color: Colors.white, padding: const EdgeInsets.all(8), child: QrImageView(data: rx['qrPayload'] as String, size: 200)),
                  const SizedBox(height: 10),
                  Text(tr(context, 'يمسحه الصيدلاني للتحقق من الوصفة وصرفها. لا يحتوي على أي معلومة طبية.', 'The pharmacist scans it to verify and dispense. It holds no medical information.'), textAlign: TextAlign.center),
                  const SizedBox(height: 14),
                  Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
                    FilledButton.icon(icon: const Icon(Icons.print_outlined), label: Text(tr(context, 'طباعة / PDF', 'Print / PDF')), onPressed: () => printPrescription(context, rx)),
                    OutlinedButton.icon(icon: const Icon(Icons.local_pharmacy_outlined), label: Text(tr(context, 'إرسال إلى صيدلية', 'Send to a pharmacy')), onPressed: () => _send(context, rx['id'] as String)),
                  ]),
                ]),
              ),
            ),
            Text(tr(context, 'تنبيه: فحص التداخلات الدوائية غير مفعّل بعد في المنصة؛ يعتمد على الطبيب والصيدلاني.', 'Note: drug-interaction checking is not yet enabled; it relies on the doctor and pharmacist.'), style: Theme.of(context).textTheme.bodySmall),
          ]);
        },
      ),
    );
  }

  Future<void> _send(BuildContext context, String rxId) async {
    final api = apiOf(context);
    final list = await guard(context, () async => (await api.get('/public/orgs', query: {'type': 'PHARMACY', 'pageSize': '100'}) as Map)['items'] as List);
    if (list == null || !context.mounted) return;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => ListView(children: [
        Padding(padding: const EdgeInsets.all(16), child: Text(tr(context, 'اختر الصيدلية', 'Choose pharmacy'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18))),
        for (final p in list.cast<Map>()) ListTile(leading: const Icon(Icons.local_pharmacy), title: Text('${p['nameAr']}'), subtitle: Text('${p['governorate']} · ${p['city']}'), onTap: () => Navigator.pop(c, p['id'] as String)),
      ]),
    );
    if (chosen == null || !context.mounted) return;
    await guard(context, () => api.post('/prescriptions/$rxId/send', {'pharmacyOrgId': chosen}), success: tr(context, 'أُرسلت الوصفة إلى الصيدلية', 'Sent to pharmacy'));
  }
}

class DocumentView extends StatelessWidget {
  const DocumentView({super.key, required this.patientId, required this.documentId, required this.title});
  final String patientId;
  final String documentId;
  final String title;
  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Loader<Map<String, dynamic>>(
        load: () async {
          final docs = (await api.get('/patients/$patientId/documents') as List).cast<Map<String, dynamic>>();
          final d = docs.firstWhere((x) => x['id'] == documentId);
          return d;
        },
        builder: (context, d, _) => PageBody(children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                KeyValue(tr(context, 'النوع', 'Type'), switch (d['kind']) {
                  'LAB_REPORT' => tr(context, 'تقرير مختبر', 'Lab report'),
                  'RADIOLOGY_REPORT' => tr(context, 'تقرير أشعة', 'Imaging report'),
                  'RADIOLOGY_IMAGE' => tr(context, 'صورة أشعة / رنين / مفراس', 'Imaging study'),
                  'MEDICAL_REPORT' => tr(context, 'تقرير طبي', 'Medical report'),
                  _ => tr(context, 'وثيقة', 'Document'),
                }),
                KeyValue(tr(context, 'المصدر', 'Source'), d['source'] == 'CLINICIAN_VERIFIED' ? tr(context, 'جهة صحية موثّقة', 'Verified provider') : tr(context, 'رفعه المريض', 'Uploaded by patient')),
                KeyValue(tr(context, 'تاريخ الإضافة', 'Added'), fmtDate(context, d['createdAt'])),
                const SizedBox(height: 14),
                FilledButton.icon(
                  icon: const Icon(Icons.image_search_rounded),
                  label: Text(tr(context, 'عرض', 'View')),
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => StudyViewer(docs: [d], title: title))),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.download),
                  label: Text(tr(context, 'تنزيل أو مشاركة الملف', 'Download / share')),
                  onPressed: () async {
                    final bytes = await guard(context, () => api.download(d['fileId'] as String));
                    if (bytes != null && context.mounted) await shareBytes(context, bytes, '$title${d['kind'] == 'RADIOLOGY_IMAGE' ? '.dcm' : '.pdf'}');
                  },
                ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}
