import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/ui.dart';
import '../common/record_views.dart';
import 'privacy.dart';

/// Demographics form used for one's own record and for dependants.
class DemographicsForm extends StatefulWidget {
  const DemographicsForm({super.key, required this.onSubmit, required this.submitLabel, this.extra, this.initialName, this.requireGovernorate = false});
  final Future<void> Function(Map<String, dynamic>) onSubmit;
  final String submitLabel;
  final Widget? extra;
  final String? initialName;
  final bool requireGovernorate;
  @override
  State<DemographicsForm> createState() => _DemographicsFormState();
}

class _DemographicsFormState extends State<DemographicsForm> {
  final first = TextEditingController();
  final last = TextEditingController();
  String sex = 'MALE';
  DateTime? birth;
  String? gov;
  String? blood;
  bool busy = false;
  bool ageOnly = false;
  final age = TextEditingController();

  @override
  void initState() {
    super.initState();
    final parts = (widget.initialName ?? '').replaceAll(RegExp(r'\(.*?\)'), '').trim().split(RegExp(r'\s+')).where((x) => x.isNotEmpty).toList();
    if (parts.isNotEmpty) first.text = parts.first;
    if (parts.length > 1) last.text = parts.sublist(1).join(' ');
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: TextField(controller: first, decoration: InputDecoration(labelText: tr(context, 'الاسم الأول', 'First name')))),
        const SizedBox(width: 12),
        Expanded(child: TextField(controller: last, decoration: InputDecoration(labelText: tr(context, 'اسم العائلة', 'Family name')))),
      ]),
      const SizedBox(height: 12),
      SegmentedButton<String>(
        segments: [ButtonSegment(value: 'MALE', label: Text(tr(context, 'ذكر', 'Male'))), ButtonSegment(value: 'FEMALE', label: Text(tr(context, 'أنثى', 'Female')))],
        selected: {sex},
        onSelectionChanged: (v) => setState(() => sex = v.first),
      ),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          child: ageOnly
              ? TextField(controller: age, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'العمر بالسنوات', 'Age in years'), prefixIcon: const Icon(Icons.cake_outlined)))
              : OutlinedButton.icon(
                  icon: const Icon(Icons.cake_outlined),
                  label: Text(birth == null ? tr(context, 'تاريخ الميلاد', 'Date of birth') : dateStr(birth!)),
                  onPressed: () async {
                    final d = await showDatePicker(context: context, firstDate: DateTime(1900), lastDate: DateTime.now(), initialDate: birth ?? DateTime(1990), initialEntryMode: DatePickerEntryMode.input);
                    if (d != null) setState(() => birth = d);
                  },
                ),
        ),
        const SizedBox(width: 8),
        FilterChip(label: Text(tr(context, 'العمر فقط', 'Age only')), selected: ageOnly, onSelected: (v) => setState(() => ageOnly = v)),
      ]),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        initialValue: gov,
        decoration: InputDecoration(labelText: tr(context, 'المحافظة', 'Governorate')),
        items: [for (final g in governorates) DropdownMenuItem(value: g, child: Text(g))],
        onChanged: (v) => setState(() => gov = v),
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        initialValue: blood,
        decoration: InputDecoration(labelText: tr(context, 'فصيلة الدم (اختياري)', 'Blood type (optional)')),
        items: [for (final b in ['A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-']) DropdownMenuItem(value: b, child: Text(b, textDirection: TextDirection.ltr))],
        onChanged: (v) => setState(() => blood = v),
      ),
      ?widget.extra,
      const SizedBox(height: 18),
      FilledButton(
        onPressed: busy
            ? null
            : () async {
                final years = int.tryParse(age.text.trim());
                if (first.text.trim().length < 2 || last.text.trim().length < 2 || (ageOnly ? (years == null || years > 120) : birth == null)) {
                  toast(context, tr(context, 'أكمل الاسم والعمر أو تاريخ الميلاد', 'Complete name and age or date of birth'), error: true);
                  return;
                }
                if (widget.requireGovernorate && gov == null) {
                  toast(context, tr(context, 'اختر محافظتك لعرض أقرب الأطباء والصيدليات', 'Choose your governorate'), error: true);
                  return;
                }
                setState(() => busy = true);
                await widget.onSubmit({
                  'firstNameAr': first.text.trim(),
                  'lastNameAr': last.text.trim(),
                  'sex': sex,
                  if (ageOnly) 'ageYears': years else 'birthDate': dateStr(birth!),
                  'governorate': ?gov,
                  'bloodType': ?blood,
                });
                if (mounted) setState(() => busy = false);
              },
        child: Text(widget.submitLabel),
      ),
    ]);
  }
}

class PatientSetup extends StatefulWidget {
  const PatientSetup({super.key});
  @override
  State<PatientSetup> createState() => _PatientSetupState();
}

class _PatientSetupState extends State<PatientSetup> {
  final allergies = <String>{};
  bool none = false;
  static const common = ['البنسلين', 'الأسبرين', 'السلفا', 'الإيبوبروفين', 'المكسرات', 'البيض'];

  @override
  Widget build(BuildContext context) {
    final s = context.read<Session>();
    return PageBody(maxWidth: 560, children: [
      EmptyState(icon: Icons.badge_outlined, title: tr(context, 'أنشئ سجلك الصحي — أقل من دقيقة', 'Create your health record — under a minute'), body: tr(context, 'سيحصل سجلك على رقم إنكيدو دائم. إن كانت عيادة قد سجّلتك مسبقًا برقم هاتفك فسيُربط سجلك تلقائيًّا.', 'You will get a permanent Enkidu ID. If a clinic already registered you with this phone, that record will be linked.')),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: DemographicsForm(
            initialName: s.me?['fullNameAr'] as String?,
            requireGovernorate: true,
            submitLabel: tr(context, 'إنشاء السجل', 'Create record'),
            extra: Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(tr(context, 'هل لديك حساسية من دواء أو طعام؟ (اختياري)', 'Any drug or food allergy? (optional)'), style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  FilterChip(label: Text(tr(context, 'لا توجد', 'None')), selected: none, onSelected: (v) => setState(() {
                        none = v;
                        if (v) allergies.clear();
                      })),
                  for (final a in common)
                    FilterChip(label: Text(a), selected: allergies.contains(a), onSelected: (v) => setState(() {
                          v ? allergies.add(a) : allergies.remove(a);
                          if (v) none = false;
                        })),
                ]),
              ]),
            ),
            onSubmit: (body) async {
              final r = await guard(context, () => s.api.post('/patients/me', body));
              if (r == null) return;
              for (final a in allergies) {
                await s.api.post('/patients/${(r as Map)['id']}/allergies', {'substance': a, 'severity': 'MODERATE'});
              }
              await s.refreshMe();
              if (!context.mounted) return;
              final add = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  icon: const Icon(Icons.family_restroom_rounded, size: 36),
                  title: Text(tr(c, 'أُنشئ سجلك ✓', 'Record created ✓')),
                  content: Text(tr(c, 'هل تريد إضافة أفراد عائلتك (الوالدين أو الأبناء) لتحجز لهم من حسابك نفسه؟', 'Add family members (parents or children) to book for them from this account?')),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr(c, 'لاحقًا', 'Later'))),
                    FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr(c, 'إضافة الآن', 'Add now'))),
                  ],
                ),
              );
              if (add == true && context.mounted) {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const DependentsScreen()));
              }
            },
          ),
        ),
      ),
    ]);
  }
}

class HealthProfileScreen extends StatefulWidget {
  const HealthProfileScreen({super.key});
  @override
  State<HealthProfileScreen> createState() => _HealthProfileScreenState();
}

class _HealthProfileScreenState extends State<HealthProfileScreen> {
  Key k = UniqueKey();

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'الحساسية والأمراض المزمنة', 'Allergies & chronic conditions'))),
      body: Loader<Map<String, dynamic>>(
        key: k,
        load: () async => await api.get('/patients/me') as Map<String, dynamic>,
        builder: (context, me, reload) {
          final allergies = (me['allergies'] as List).cast<Map<String, dynamic>>();
          final conditions = (me['conditions'] as List).cast<Map<String, dynamic>>();
          return PageBody(onRefresh: reload, children: [
            Text(tr(context, 'ما تضيفه هنا يظهر بوسم «أدخله المريض»، وما يثبته الطبيب يظهر بوسم «موثّق طبيًّا».', 'Items you add are marked patient-reported; items a doctor confirms are marked clinician-verified.')),
            Section(
              title: tr(context, 'الحساسية', 'Allergies'),
              trailing: IconButton(icon: const Icon(Icons.add_circle_outline), onPressed: () => _addAllergy(me['id'] as String)),
              child: allergies.isEmpty
                  ? Text(tr(context, 'لا توجد حساسية مسجّلة', 'No allergies recorded'))
                  : Column(children: [
                      for (final a in allergies)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.warning_amber),
                          title: Text(a['substance'] as String),
                          subtitle: Text([a['reaction'], a['severity']].whereType<String>().join(' · ')),
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            StatusChip(a['source'] as String),
                            if (a['source'] == 'PATIENT_REPORTED')
                              IconButton(
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () async {
                                  await guard(context, () => api.delete('/patients/${me['id']}/allergies/${a['id']}'));
                                  setState(() => k = UniqueKey());
                                },
                              ),
                          ]),
                        ),
                    ]),
            ),
            Section(
              title: tr(context, 'الأمراض المزمنة', 'Chronic conditions'),
              trailing: IconButton(
                icon: const Icon(Icons.add_circle_outline),
                onPressed: () async {
                  final name = await promptText(context, tr(context, 'اسم المرض', 'Condition'), minLength: 2);
                  if (name == null || !context.mounted) return;
                  await guard(context, () => api.post('/patients/${me['id']}/conditions', {'name': name}));
                  setState(() => k = UniqueKey());
                },
              ),
              child: conditions.isEmpty
                  ? Text(tr(context, 'لا أمراض مسجّلة', 'None recorded'))
                  : Column(children: [
                      for (final c in conditions) ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.monitor_heart_outlined), title: Text(c['name'] as String), trailing: StatusChip(c['source'] as String)),
                    ]),
            ),
          ]);
        },
      ),
    );
  }

  Future<void> _addAllergy(String patientId) async {
    final substance = TextEditingController();
    final reaction = TextEditingController();
    String severity = 'UNKNOWN';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(tr(context, 'إضافة حساسية', 'Add allergy')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: substance, decoration: InputDecoration(labelText: tr(context, 'المادة أو الدواء', 'Substance or medicine'))),
            const SizedBox(height: 10),
            TextField(controller: reaction, decoration: InputDecoration(labelText: tr(context, 'التفاعل (اختياري)', 'Reaction (optional)'))),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: severity,
              items: [
                DropdownMenuItem(value: 'MILD', child: Text(tr(context, 'خفيفة', 'Mild'))),
                DropdownMenuItem(value: 'MODERATE', child: Text(tr(context, 'متوسطة', 'Moderate'))),
                DropdownMenuItem(value: 'SEVERE', child: Text(tr(context, 'شديدة', 'Severe'))),
                DropdownMenuItem(value: 'UNKNOWN', child: Text(tr(context, 'غير معروفة', 'Unknown'))),
              ],
              onChanged: (v) => set(() => severity = v!),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr(context, 'تراجع', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr(context, 'حفظ', 'Save'))),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    await guard(context, () => apiOf(context).post('/patients/$patientId/allergies', {'substance': substance.text.trim(), if (reaction.text.trim().isNotEmpty) 'reaction': reaction.text.trim(), 'severity': severity}));
    setState(() => k = UniqueKey());
  }
}

class RemindersScreen extends StatefulWidget {
  const RemindersScreen({super.key, required this.patientId});
  final String patientId;
  @override
  State<RemindersScreen> createState() => _RemindersScreenState();
}

class _RemindersScreenState extends State<RemindersScreen> {
  Key k = UniqueKey();
  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'تذكير الدواء', 'Medication reminders'))),
      floatingActionButton: FloatingActionButton.extended(onPressed: _add, icon: const Icon(Icons.add_alarm), label: Text(tr(context, 'تذكير جديد', 'New reminder'))),
      body: Loader<List<dynamic>>(
        key: k,
        load: () async => await api.get('/patients/${widget.patientId}/reminders') as List,
        empty: EmptyState(icon: Icons.alarm, title: tr(context, 'لا تذكيرات بعد', 'No reminders yet'), body: tr(context, 'سيصلك تنبيه في الأوقات التي تحددها، دون ذكر اسم الدواء على شاشة القفل.', 'You will be alerted at the times you set, without showing the medicine on the lock screen.')),
        builder: (context, list, reload) => PageBody(onRefresh: reload, children: [
          for (final r in list.cast<Map<String, dynamic>>())
            Card(
              child: ListTile(
                leading: const Icon(Icons.medication_outlined),
                title: Text(r['label'] as String),
                subtitle: Text((r['times'] as List).join('  ·  '), textDirection: TextDirection.ltr),
                trailing: IconButton(
                  icon: const Icon(Icons.alarm_off),
                  onPressed: () async {
                    await guard(context, () => api.delete('/patients/${widget.patientId}/reminders/${r['id']}'));
                    setState(() => k = UniqueKey());
                  },
                ),
              ),
            ),
        ]),
      ),
    );
  }

  Future<void> _add() async {
    final label = await promptText(context, tr(context, 'اسم الدواء أو العلاج', 'Medicine or treatment'), minLength: 2);
    if (label == null || !mounted) return;
    final times = <String>[];
    while (true) {
      if (!mounted) return;
      final t = await showTimePicker(context: context, initialTime: const TimeOfDay(hour: 8, minute: 0), helpText: tr(context, 'وقت الجرعة (${times.length + 1})', 'Dose time (${times.length + 1})'));
      if (t == null) break;
      times.add('${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
      if (!mounted || !await confirm(context, tr(context, 'إضافة وقت آخر؟', 'Add another time?'), times.join(' · '), ok: tr(context, 'نعم', 'Yes'))) break;
    }
    if (times.isEmpty || !mounted) return;
    await guard(context, () => apiOf(context).post('/patients/${widget.patientId}/reminders', {'label': label, 'times': times, 'startDate': dateStr(baghdadNow())}), success: tr(context, 'أُضيف التذكير', 'Reminder added'));
    setState(() => k = UniqueKey());
  }
}

class DependentsScreen extends StatefulWidget {
  const DependentsScreen({super.key});
  @override
  State<DependentsScreen> createState() => _DependentsScreenState();
}

class _DependentsScreenState extends State<DependentsScreen> {
  Key k = UniqueKey();
  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'أفراد أسرتي', 'My family'))),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.person_add_alt),
        label: Text(tr(context, 'إضافة فرد', 'Add member')),
        onPressed: () async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => const _AddDependent()));
          setState(() => k = UniqueKey());
        },
      ),
      body: Loader<List<dynamic>>(
        key: k,
        load: () async => await api.get('/patients/me/dependents') as List,
        empty: EmptyState(icon: Icons.family_restroom, title: tr(context, 'أضف أطفالك أو والديك', 'Add your children or parents'), body: tr(context, 'تستطيع حجز مواعيدهم ومتابعة سجلاتهم بصفتك وليّ أمر.', 'Book appointments and follow their records as a caregiver.')),
        builder: (context, list, reload) => PageBody(onRefresh: reload, children: [
          for (final d in list.cast<Map<String, dynamic>>())
            Card(
              child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.child_care)),
                title: Text('${d['firstNameAr']} ${d['lastNameAr']}'),
                subtitle: Text('${d['relationship']} · ${d['enkiduId']}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DependentDetail(d: d))),
              ),
            ),
        ]),
      ),
    );
  }
}

class _AddDependent extends StatefulWidget {
  const _AddDependent();
  @override
  State<_AddDependent> createState() => _AddDependentState();
}

class _AddDependentState extends State<_AddDependent> {
  final rel = TextEditingController(text: 'ابن');
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr(context, 'إضافة فرد من الأسرة', 'Add family member'))),
        body: PageBody(maxWidth: 560, children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: DemographicsForm(
                submitLabel: tr(context, 'إضافة', 'Add'),
                extra: Padding(padding: const EdgeInsets.only(top: 12), child: TextField(controller: rel, decoration: InputDecoration(labelText: tr(context, 'صلة القرابة', 'Relationship')))),
                onSubmit: (body) async {
                  final r = await guard(context, () => apiOf(context).post('/patients/me/dependents', {...body, 'relationship': rel.text.trim()}));
                  if (r != null && context.mounted) Navigator.pop(context);
                },
              ),
            ),
          ),
        ]),
      );
}

class DependentDetail extends StatelessWidget {
  const DependentDetail({super.key, required this.d});
  final Map<String, dynamic> d;
  @override
  Widget build(BuildContext context) {
    final id = d['id'] as String;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text('${d['firstNameAr']} ${d['lastNameAr']}'),
          bottom: TabBar(tabs: [Tab(text: tr(context, 'السجل', 'Record')), Tab(text: tr(context, 'التذكيرات', 'Reminders'))]),
        ),
        body: TabBarView(children: [_DependentTimeline(id: id), RemindersScreen(patientId: id)]),
      ),
    );
  }
}

class _DependentTimeline extends StatelessWidget {
  const _DependentTimeline({required this.id});
  final String id;
  @override
  Widget build(BuildContext context) => Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(spacing: 8, children: [
            OutlinedButton.icon(icon: const Icon(Icons.qr_code_2), label: Text(tr(context, 'رمز مشاركة', 'Share QR')), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ShareQrScreen(patientId: id)))),
          ]),
        ),
        Expanded(child: TimelineView(patientId: id)),
      ]);
}

class UploadDocumentScreen extends StatefulWidget {
  const UploadDocumentScreen({super.key, required this.patientId, this.orgId, this.initialKind});
  final String patientId;
  final String? orgId;
  final String? initialKind;
  @override
  State<UploadDocumentScreen> createState() => _UploadDocumentScreenState();
}

class _UploadDocumentScreenState extends State<UploadDocumentScreen> {
  final title = TextEditingController();
  late String kind = widget.initialKind ?? 'LAB_REPORT';
  PlatformFile? file;
  Uint8List? bytes;
  bool busy = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'رفع وثيقة طبية', 'Upload a medical document'))),
      body: PageBody(maxWidth: 560, children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              DropdownButtonFormField<String>(
                initialValue: kind,
                decoration: InputDecoration(labelText: tr(context, 'النوع', 'Type')),
                items: [
                  DropdownMenuItem(value: 'LAB_REPORT', child: Text(tr(context, 'نتيجة تحليل', 'Lab result'))),
                  DropdownMenuItem(value: 'RADIOLOGY_REPORT', child: Text(tr(context, 'تقرير أشعة أو سونار', 'Imaging report'))),
                  DropdownMenuItem(value: 'RADIOLOGY_IMAGE', child: Text(tr(context, 'صورة أشعة', 'Imaging picture'))),
                  DropdownMenuItem(value: 'MEDICAL_REPORT', child: Text(tr(context, 'تقرير طبي', 'Medical report'))),
                  DropdownMenuItem(value: 'OTHER', child: Text(tr(context, 'أخرى', 'Other'))),
                ],
                onChanged: (v) => setState(() => kind = v!),
              ),
              const SizedBox(height: 12),
              TextField(controller: title, decoration: InputDecoration(labelText: tr(context, 'العنوان، مثل: تحليل دم شامل', 'Title, e.g. Complete blood count'))),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.attach_file),
                label: Text(file?.name ?? tr(context, 'اختر ملف PDF أو صورة', 'Choose a PDF or image')),
                onPressed: () async {
                  final r = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png', 'webp', 'dcm']);
                  if (r == null) return;
                  final b = await r.readAsBytes();
                  setState(() {
                    file = r;
                    bytes = b;
                  });
                },
              ),
              const SizedBox(height: 8),
              Text(
                tr(context, 'الصور المضغوطة لا تعادل ملفات الأشعة الأصلية للتشخيص.', 'Compressed pictures are not equivalent to original diagnostic images.'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: busy || bytes == null || title.text.trim().length < 2
                    ? null
                    : () async {
                        setState(() => busy = true);
                        final api = apiOf(context);
                        final ok = await guard(context, () async {
                          final f = await api.upload('MEDICAL_DOCUMENT', bytes!, file!.name);
                          return api.post('/patients/${widget.patientId}/documents', {'kind': kind, 'title': title.text.trim(), 'fileId': f['id'], 'orgId': ?widget.orgId});
                        }, success: tr(context, 'رُفعت الوثيقة', 'Uploaded'));
                        if (mounted) setState(() => busy = false);
                        if (ok != null && context.mounted) Navigator.pop(context);
                      },
                child: Text(tr(context, 'رفع', 'Upload')),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

