import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../common/chat.dart';
import '../common/scan_input.dart';
import '../dental/dental_modules.dart';
import 'clinic_modules.dart';
import 'cockpit.dart';
import 'patient_chart.dart';

class DoctorWorkspace extends StatefulWidget {
  const DoctorWorkspace({super.key, this.dental = false});
  /// Dentists get their own cockpit (chairs, tooth chart) and a treatment-plans tab.
  final bool dental;
  @override
  State<DoctorWorkspace> createState() => _DoctorWorkspaceState();
}

class _DoctorWorkspaceState extends State<DoctorWorkspace> {
  int tab = 0;
  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    if (!s.doctorVerified) return const DoctorProfileScreen();
    return Scaffold(
      body: IndexedStack(index: tab, children: [
        ClinicCockpit(dental: widget.dental),
        widget.dental ? const TreatmentPlansTab() : const InvestigationsTracker(),
        const ClinicFinanceScreen(),
        const ConversationsView(),
        const ClinicSettingsScreen(),
      ]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: [
          NavigationDestination(icon: const Icon(Icons.dashboard_outlined), selectedIcon: const Icon(Icons.dashboard_rounded), label: tr(context, 'العيادة', 'Clinic')),
          widget.dental
              ? NavigationDestination(icon: const Icon(Icons.checklist_rtl_outlined), selectedIcon: const Icon(Icons.checklist_rtl_rounded), label: tr(context, 'خطط العلاج', 'Plans'))
              : NavigationDestination(icon: const Icon(Icons.biotech_outlined), selectedIcon: const Icon(Icons.biotech_rounded), label: tr(context, 'الفحوصات', 'Tests')),
          NavigationDestination(icon: const Icon(Icons.account_balance_wallet_outlined), selectedIcon: const Icon(Icons.account_balance_wallet_rounded), label: tr(context, 'الحسابات', 'Accounts')),
          NavigationDestination(icon: const Icon(Icons.chat_bubble_outline), selectedIcon: const Icon(Icons.chat_bubble_rounded), label: tr(context, 'الرسائل', 'Messages')),
          NavigationDestination(icon: const Icon(Icons.tune_outlined), selectedIcon: const Icon(Icons.tune_rounded), label: tr(context, 'الإعدادات', 'Settings')),
        ],
      ),
    );
  }
}

// Legacy schedule view kept for reference by other screens.
class _Today extends StatefulWidget {
  const _Today();
  @override
  State<_Today> createState() => _TodayState();
}

class _TodayState extends State<_Today> {
  DateTime day = baghdadNow();
  Key k = UniqueKey();

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Row(children: [
          IconButton(tooltip: tr(context, 'اليوم السابق', 'Previous day'), icon: const Icon(Icons.navigate_before), onPressed: () => setState(() {
                day = day.subtract(const Duration(days: 1));
                k = UniqueKey();
              })),
          Expanded(child: Text(fmtDate(context, '${dateStr(day)}T09:00:00Z'), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
          IconButton(tooltip: tr(context, 'اليوم التالي', 'Next day'), icon: const Icon(Icons.navigate_next), onPressed: () => setState(() {
                day = day.add(const Duration(days: 1));
                k = UniqueKey();
              })),
          const SizedBox(width: 8),
          FilledButton.tonalIcon(
            icon: const Icon(Icons.qr_code_scanner),
            label: Text(tr(context, 'فتح ملف مريض', 'Open patient')),
            onPressed: () async {
              final code = await scanOrPasteCode(context, title: tr(context, 'رمز مشاركة المريض', 'Patient share code'));
              if (code == null || !context.mounted) return;
              final r = await guard(context, () => api.post('/patients/share/redeem', {'token': code}));
              if (r != null && context.mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => PatientChartScreen(patientId: (r as Map)['patientId'] as String)));
            },
          ),
        ]),
      ),
      Expanded(
        child: Loader<List<dynamic>>(
          key: k,
          load: () async => await api.get('/appointments/doctor', query: {'date': dateStr(day)}) as List,
          empty: EmptyState(icon: Icons.event_available, title: tr(context, 'لا مواعيد في هذا اليوم', 'No appointments this day'), body: tr(context, 'حدّد أوقات دوامك من «ملفي المهني» ليحجز المرضى.', 'Set your hours in Profile so patients can book.')),
          builder: (context, list, reload) => PageBody(onRefresh: reload, children: [
            for (final a in list.cast<Map<String, dynamic>>())
              Card(
                child: ListTile(
                  leading: CircleAvatar(child: Text(a['queueNumber']?.toString() ?? fmtTime(a['startsAt']), style: const TextStyle(fontSize: 12))),
                  title: Text('${(a['patient'] as Map)['firstNameAr']} ${(a['patient'] as Map)['lastNameAr']}'),
                  subtitle: Text('${fmtTime(a['startsAt'])} · ${(a['org'] as Map)['nameAr']}${a['reason'] != null ? ' · ${a['reason']}' : ''}'),
                  trailing: StatusChip(a['status'] as String),
                  onTap: () async {
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => PatientChartScreen(patientId: (a['patient'] as Map)['id'] as String, appointment: a)));
                    await reload();
                  },
                ),
              ),
          ]),
        ),
      ),
    ]);
  }
}

/// Professional profile, credential upload, verification status, availability and subscription.
class DoctorProfileScreen extends StatefulWidget {
  const DoctorProfileScreen({super.key});
  @override
  State<DoctorProfileScreen> createState() => _DoctorProfileScreenState();
}

class _DoctorProfileScreenState extends State<DoctorProfileScreen> {
  final specialty = TextEditingController();
  final subspecialty = TextEditingController();
  final license = TextEditingController();
  final syndicate = TextEditingController();
  final fee = TextEditingController();
  final years = TextEditingController();
  final bio = TextEditingController();
  final whatsapp = TextEditingController();
  final email = TextEditingController();
  String kind = 'DOCTOR';
  String? title;
  String bookingMode = 'TIMED';
  String? gov;
  List<String> files = [];
  /// kind → fileId for the typed credential documents.
  final docs = <String, String>{};
  bool loaded = false;
  bool busy = false;
  Map<String, dynamic>? profile;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await apiOf(context).get('/doctors/me/profile') as Map<String, dynamic>?;
    if (!mounted) return;
    setState(() {
      profile = p;
      loaded = true;
      if (p != null) {
        kind = p['kind'] as String;
        specialty.text = p['specialty'] as String;
        subspecialty.text = (p['subspecialty'] as String?) ?? '';
        license.text = p['licenseNumber'] as String;
        syndicate.text = (p['syndicateNumber'] as String?) ?? '';
        fee.text = p['consultationFeeIqd']?.toString() ?? '';
        years.text = p['yearsExperience']?.toString() ?? '';
        bio.text = (p['bio'] as String?) ?? '';
        gov = p['governorate'] as String;
        files = (p['credentialFileIds'] as List).cast<String>();
        title = p['academicTitle'] as String?;
        bookingMode = (p['bookingMode'] as String?) ?? 'TIMED';
        whatsapp.text = (p['whatsappPhone'] as String?) ?? '';
        docs.clear();
        for (final d in ((p['credentialDocs'] as List?) ?? const [])) {
          docs[(d as Map)['kind'] as String] = d['fileId'] as String;
        }
      }
      final me = context.read<Session>().me;
      if (email.text.isEmpty) email.text = (me?['email'] as String?) ?? '';
      if (whatsapp.text.isEmpty) whatsapp.text = (me?['phone'] as String?) ?? '';
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!loaded) return const Padding(padding: EdgeInsets.all(16), child: Skeleton());
    final s = context.watch<Session>();
    final status = profile?['verificationStatus'] as String?;
    return PageBody(children: [
      if (status == null)
        EmptyState(icon: Icons.verified_user_outlined, title: tr(context, 'انضم بصفتك طبيبًا', 'Join as a doctor'), body: tr(context, 'أدخل بياناتك المهنية وارفع صورة إجازة ممارسة المهنة. تراجعها إدارة المنصة يدويًّا قبل تفعيل الصلاحيات السريرية.', 'Enter your details and upload your practice licence. The platform verifies them manually before clinical privileges are enabled.'))
      else
        Card(
          child: ListTile(
            leading: Icon(status == 'VERIFIED' ? Icons.verified : Icons.hourglass_top, color: status == 'VERIFIED' ? EnkColors.success : EnkColors.warning),
            title: Text(tr(context, 'حالة التوثيق', 'Verification status')),
            subtitle: profile?['verificationNote'] != null ? Text('${profile!['verificationNote']}') : null,
            trailing: StatusChip(status),
          ),
        ),
      if (s.doctor != null && s.me?['subscription'] != null) _SubscriptionCard(sub: s.me!['subscription'] as Map<String, dynamic>),
      _JoinSteps(profileDone: profile != null, docsDone: docs.containsKey('SYNDICATE_ID') && docs.containsKey('PRACTICE_LICENSE') || files.isNotEmpty, verified: status == 'VERIFIED', hasClinic: s.orgsWithRoles(['DOCTOR', 'DENTIST']).isNotEmpty),
      Section(
        title: tr(context, 'البيانات المهنية', 'Professional details'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SegmentedButton<String>(
            segments: [ButtonSegment(value: 'DOCTOR', label: Text(tr(context, 'طبيب', 'Physician'))), ButtonSegment(value: 'DENTIST', label: Text(tr(context, 'طبيب أسنان', 'Dentist')))],
            selected: {kind},
            onSelectionChanged: (v) => setState(() => kind = v.first),
          ),
          const SizedBox(height: 12),
          Text(tr(context, 'اللقب العلمي', 'Academic title'), style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          SegmentedButton<String>(
            emptySelectionAllowed: true,
            segments: [
              ButtonSegment(value: 'PRACTITIONER', label: Text(tr(context, 'ممارس', 'Practitioner'))),
              ButtonSegment(value: 'SPECIALIST', label: Text(tr(context, 'أخصائي', 'Specialist'))),
              ButtonSegment(value: 'CONSULTANT', label: Text(tr(context, 'استشاري', 'Consultant'))),
            ],
            selected: {?title},
            onSelectionChanged: (v) => setState(() => title = v.isEmpty ? null : v.first),
          ),
          const SizedBox(height: 12),
          TextField(controller: specialty, decoration: InputDecoration(labelText: tr(context, 'الاختصاص', 'Specialty'))),
          const SizedBox(height: 12),
          TextField(controller: subspecialty, decoration: InputDecoration(labelText: tr(context, 'الاختصاص الدقيق (اختياري)', 'Subspecialty (optional)'))),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: TextField(controller: license, decoration: InputDecoration(labelText: tr(context, 'رقم إجازة الممارسة', 'Licence number')))),
            const SizedBox(width: 12),
            Expanded(child: TextField(controller: syndicate, decoration: InputDecoration(labelText: tr(context, 'رقم هوية النقابة', 'Syndicate ID')))),
          ]),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(initialValue: gov, decoration: InputDecoration(labelText: tr(context, 'المحافظة', 'Governorate')), items: [for (final g in governorates) DropdownMenuItem(value: g, child: Text(g))], onChanged: (v) => setState(() => gov = v)),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: TextField(controller: fee, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'أجرة الكشف (د.ع)', 'Fee (IQD)')))),
            const SizedBox(width: 12),
            Expanded(child: TextField(controller: years, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'سنوات الخبرة', 'Years of experience')))),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: TextField(controller: whatsapp, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: tr(context, 'رقم الواتساب', 'WhatsApp number'), prefixIcon: const Icon(Icons.chat_rounded)))),
            const SizedBox(width: 12),
            Expanded(child: TextField(controller: email, keyboardType: TextInputType.emailAddress, decoration: InputDecoration(labelText: tr(context, 'البريد الإلكتروني', 'Email'), prefixIcon: const Icon(Icons.alternate_email_rounded)))),
          ]),
          const SizedBox(height: 12),
          TextField(controller: bio, maxLines: 3, decoration: InputDecoration(labelText: tr(context, 'نبذة تظهر للمرضى', 'Short bio for patients'))),
          const SizedBox(height: 16),
          Text(tr(context, 'الوثائق الثبوتية', 'Credentials'), style: const TextStyle(fontWeight: FontWeight.w700)),
          Text(tr(context, 'تراجعها إدارة المنصة يدويًّا، ولا يراها أحد غيرها.', 'Reviewed manually by the platform only.'), style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 6),
          for (final d in credentialKinds)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(docs.containsKey(d.$1) ? Icons.check_circle_rounded : d.$4 ? Icons.radio_button_unchecked : Icons.add_circle_outline, color: docs.containsKey(d.$1) ? EnkColors.success : null),
              title: Text('${tr(context, d.$2, d.$3)}${d.$4 ? ' *' : ''}'),
              subtitle: Text(docs.containsKey(d.$1) ? tr(context, 'مرفوعة', 'Uploaded') : (d.$4 ? tr(context, 'مطلوبة', 'Required') : tr(context, 'اختيارية', 'Optional'))),
              trailing: TextButton(
                onPressed: () async {
                  final r = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png']);
                  if (r == null || !context.mounted) return;
                  final bytes = await r.readAsBytes();
                  if (!context.mounted) return;
                  final f = await guard(context, () => apiOf(context).upload('CREDENTIAL', bytes, r.name));
                  if (f != null) setState(() => docs[d.$1] = f['id'] as String);
                },
                child: Text(docs.containsKey(d.$1) ? tr(context, 'استبدال', 'Replace') : tr(context, 'رفع', 'Upload')),
              ),
            ),
          const SizedBox(height: 12),
          Text(tr(context, 'نوع الحجز في عيادتك', 'How patients book'), style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'TIMED', icon: const Icon(Icons.schedule_rounded), label: Text(tr(context, 'مواعيد بالساعة', 'Timed slots'))),
              ButtonSegment(value: 'QUEUE', icon: const Icon(Icons.format_list_numbered_rounded), label: Text(tr(context, 'طابور بالأسبقية', 'Queue'))),
            ],
            selected: {bookingMode},
            onSelectionChanged: (v) => setState(() => bookingMode = v.first),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              bookingMode == 'QUEUE'
                  ? tr(context, 'يختار المريض اليوم فقط ويأخذ رقم دوره مع وقت حضور تقريبي.', 'Patients pick a day and get a turn number with an estimated time.')
                  : tr(context, 'يختار المريض ساعة محددة من جدولك.', 'Patients pick an exact time.'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: busy
                ? null
                : () async {
                    final legacy = docs.isEmpty && files.isNotEmpty;
                    if (gov == null || (!legacy && !(docs.containsKey('SYNDICATE_ID') && docs.containsKey('PRACTICE_LICENSE')))) {
                      toast(context, tr(context, 'اختر المحافظة وارفع هوية النقابة وإجازة ممارسة المهنة', 'Choose governorate and upload the syndicate ID and practice licence'), error: true);
                      return;
                    }
                    setState(() => busy = true);
                    final r = await guard(
                      context,
                      () => apiOf(context).put('/doctors/me/profile', {
                        'kind': kind,
                        'specialty': specialty.text.trim(),
                        if (subspecialty.text.trim().isNotEmpty) 'subspecialty': subspecialty.text.trim(),
                        'licenseNumber': license.text.trim(),
                        if (syndicate.text.trim().isNotEmpty) 'syndicateNumber': syndicate.text.trim(),
                        if (int.tryParse(fee.text) != null) 'consultationFeeIqd': int.parse(fee.text),
                        if (int.tryParse(years.text) != null) 'yearsExperience': int.parse(years.text),
                        if (bio.text.trim().isNotEmpty) 'bio': bio.text.trim(),
                        'governorate': gov,
                        if (legacy) 'credentialFileIds': files else 'credentialDocs': [for (final e in docs.entries) {'kind': e.key, 'fileId': e.value}],
                        'academicTitle': ?title,
                        if (whatsapp.text.trim().isNotEmpty) 'whatsappPhone': whatsapp.text.trim(),
                        if (email.text.trim().isNotEmpty) 'email': email.text.trim(),
                        'bookingMode': bookingMode,
                      }),
                      success: tr(context, 'حُفظت البيانات', 'Saved'),
                    );
                    if (r != null) {
                      await s.refreshMe();
                      await _load();
                    }
                    if (mounted) setState(() => busy = false);
                  },
            child: Text(tr(context, 'حفظ وإرسال للتوثيق', 'Save & submit for verification')),
          ),
          if (status == 'VERIFIED') Padding(padding: const EdgeInsets.only(top: 8), child: Text(tr(context, 'تغيير الاختصاص أو الإجازة أو المرفقات يعيد الحساب إلى المراجعة.', 'Changing specialty, licence or attachments sends the account back for review.'), style: Theme.of(context).textTheme.bodySmall)),
        ]),
      ),
      if (status == 'VERIFIED') const AvailabilityEditor(),
    ]);
  }
}

const credentialKinds = <(String, String, String, bool)>[
  ('SYNDICATE_ID', 'هوية نقابة الأطباء سارية المفعول', 'Medical syndicate ID (valid)', true),
  ('PRACTICE_LICENSE', 'إجازة فتح العيادة أو كتاب ممارسة المهنة', 'Clinic licence / practice letter (MoH)', true),
  ('BOARD_CERTIFICATE', 'شهادة الاختصاص أو البورد', 'Specialty / board certificate', false),
  ('NATIONAL_ID', 'الهوية الشخصية أو جواز السفر', 'National ID or passport', false),
];

/// The three steps to join: details, documents, clinic & schedule.
class _JoinSteps extends StatelessWidget {
  const _JoinSteps({required this.profileDone, required this.docsDone, required this.verified, required this.hasClinic});
  final bool profileDone, docsDone, verified, hasClinic;
  @override
  Widget build(BuildContext context) {
    Widget step(int n, String ar, String en, bool done, {bool active = false}) => Expanded(
          child: Column(children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: done ? EnkColors.success : (active ? EnkColors.teal : Theme.of(context).colorScheme.surfaceContainerHighest),
              child: done ? const Icon(Icons.check_rounded, color: Colors.white, size: 18) : Text('$n', style: TextStyle(color: active ? Colors.white : null, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(height: 4),
            Text(tr(context, ar, en), textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5)),
          ]),
        );
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          step(1, 'البيانات المهنية', 'Details', profileDone, active: !profileDone),
          step(2, 'الوثائق والتوثيق', 'Documents', verified, active: profileDone && !verified),
          step(3, 'العيادة والجدول', 'Clinic & hours', verified && hasClinic, active: verified && !hasClinic),
        ]),
      ),
    );
  }
}

class _SubscriptionCard extends StatelessWidget {
  const _SubscriptionCard({required this.sub});
  final Map<String, dynamic> sub;
  @override
  Widget build(BuildContext context) => Card(
        child: ListTile(
          leading: const Icon(Icons.card_membership),
          title: Text(tr(context, 'الاشتراك', 'Subscription')),
          subtitle: Text(tr(context, 'ينتهي في ${fmtDate(context, sub['endsAt'])}', 'Ends ${fmtDate(context, sub['endsAt'])}')),
          trailing: StatusChip(sub['effectiveStatus'] as String),
        ),
      );
}

class AvailabilityEditor extends StatefulWidget {
  const AvailabilityEditor({super.key});
  @override
  State<AvailabilityEditor> createState() => _AvailabilityEditorState();
}

class _AvailabilityEditorState extends State<AvailabilityEditor> {
  String? orgId;
  final days = <int>{0, 1, 2, 3, 4}; // Sun–Thu
  TimeOfDay start = const TimeOfDay(hour: 16, minute: 0);
  TimeOfDay end = const TimeOfDay(hour: 21, minute: 0);
  int slot = 20;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    final orgs = s.orgsWithRoles(['DOCTOR', 'DENTIST']);
    const ar = ['الأحد', 'الإثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'];
    const en = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
    if (orgs.isEmpty) {
      return Section(
        title: tr(context, 'أوقات الدوام', 'Working hours'),
        child: Text(tr(context, 'أنشئ عيادتك من مساحة «منشأتي» (أو اطلب من مالك العيادة إضافتك)، وبعد توثيقها تستطيع تحديد أوقاتك هنا.', 'Create your clinic in “My organisation” (or ask its owner to add you). Once verified, set your hours here.')),
      );
    }
    orgId ??= orgs.first['id'] as String;
    return Section(
      title: tr(context, 'أوقات الدوام', 'Working hours'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DropdownButtonFormField<String>(initialValue: orgId, items: [for (final o in orgs) DropdownMenuItem(value: o['id'] as String, child: Text('${o['nameAr']}'))], onChanged: (v) => setState(() => orgId = v)),
        const SizedBox(height: 12),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (var d = 0; d < 7; d++) FilterChip(label: Text(tr(context, ar[d], en[d])), selected: days.contains(d), onSelected: (v) => setState(() => v ? days.add(d) : days.remove(d))),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: () async => _pick(true), child: Text('${tr(context, 'من', 'From')} ${start.format(context)}'))),
          const SizedBox(width: 8),
          Expanded(child: OutlinedButton(onPressed: () async => _pick(false), child: Text('${tr(context, 'إلى', 'To')} ${end.format(context)}'))),
        ]),
        const SizedBox(height: 12),
        DropdownButtonFormField<int>(
          initialValue: slot,
          decoration: InputDecoration(labelText: tr(context, 'مدة الموعد', 'Slot length')),
          items: [for (final m in [10, 15, 20, 30, 45, 60]) DropdownMenuItem(value: m, child: Text(tr(context, '$m دقيقة', '$m min')))],
          onChanged: (v) => setState(() => slot = v!),
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () => guard(
            context,
            () => apiOf(context).put('/doctors/me/availability', {
              'orgId': orgId,
              'items': [
                for (final d in days) {'weekday': d, 'startMinute': start.hour * 60 + start.minute, 'endMinute': end.hour * 60 + end.minute, 'slotMinutes': slot},
              ],
            }),
            success: tr(context, 'حُفظت أوقات الدوام وأصبحت متاحة للحجز', 'Hours saved and open for booking'),
          ),
          child: Text(tr(context, 'حفظ الأوقات', 'Save hours')),
        ),
      ]),
    );
  }

  Future<void> _pick(bool isStart) async {
    final t = await showTimePicker(context: context, initialTime: isStart ? start : end);
    if (t != null) setState(() => isStart ? start = t : end = t);
  }
}
