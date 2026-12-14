import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../blood/blood_workspace.dart';
import '../clinic/directory.dart';
import '../stores/stores.dart';
import '../common/chat.dart';
import '../common/record_views.dart';
import 'booking.dart';
import 'patient_profile.dart';
import 'privacy.dart';

class PatientWorkspace extends StatefulWidget {
  const PatientWorkspace({super.key});
  @override
  State<PatientWorkspace> createState() => _PatientWorkspaceState();
}

class _PatientWorkspaceState extends State<PatientWorkspace> {
  int tab = 0;
  void goTo(int i) => setState(() => tab = i);

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    if (s.patient == null) return const PatientSetup();
    final pages = [const _Home(), const DoctorSearch(), TimelineView(patientId: s.patient!['id'] as String), const ConversationsView()];
    return Scaffold(
      body: IndexedStack(index: tab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: [
          NavigationDestination(icon: const Icon(Icons.home_outlined), selectedIcon: const Icon(Icons.home), label: tr(context, 'الرئيسية', 'Home')),
          NavigationDestination(icon: const Icon(Icons.search), label: tr(context, 'ابحث عن طبيب', 'Find a doctor')),
          NavigationDestination(icon: const Icon(Icons.folder_shared_outlined), selectedIcon: const Icon(Icons.folder_shared), label: tr(context, 'سجلي', 'My record')),
          NavigationDestination(icon: const Icon(Icons.chat_bubble_outline), selectedIcon: const Icon(Icons.chat_bubble), label: tr(context, 'الرسائل', 'Messages')),
        ],
      ),
    );
  }
}

class _Home extends StatelessWidget {
  const _Home();

  static String _greeting(BuildContext c) {
    final h = baghdadNow().hour;
    if (h < 12) return tr(c, 'صباح الخير', 'Good morning');
    if (h < 18) return tr(c, 'نهارك سعيد', 'Good afternoon');
    return tr(c, 'مساء الخير', 'Good evening');
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    final pid = s.patient!['id'] as String;
    return Loader<List<dynamic>>(
      load: () async => [
        await s.api.get('/patients/me'),
        await s.api.get('/appointments/mine'),
        await s.api.get('/patients/$pid/prescriptions'),
        await s.api.get('/patients/$pid/timeline'),
      ],
      builder: (context, data, reload) {
        final me = data[0] as Map<String, dynamic>;
        final appts = (data[1] as List).cast<Map<String, dynamic>>();
        final rx = (data[2] as List).cast<Map<String, dynamic>>();
        final timeline = ((data[3] as Map)['items'] as List).cast<Map<String, dynamic>>();
        final upcoming = appts.where((a) => ['REQUESTED', 'WAITLISTED', 'BOOKED', 'CHECKED_IN', 'IN_EXAM'].contains(a['status']) && toLocal(a['startsAt']).isAfter(baghdadNow().subtract(const Duration(hours: 2)))).toList()
          ..sort((a, b) => (a['startsAt'] as String).compareTo(b['startsAt'] as String));
        final allergies = (me['allergies'] as List).cast<Map<String, dynamic>>();
        final meds = [
          for (final r in rx.where((r) => ['ACTIVE', 'PARTIALLY_DISPENSED', 'DISPENSED'].contains(r['status'])))
            for (final i in (r['items'] as List).cast<Map<String, dynamic>>()) {...i, 'rxId': r['id']},
        ];
        final recent = timeline.where((t) => t['kind'] == 'ENCOUNTER' || t['kind'] == 'DOCUMENT').take(3).toList();
        final cs = Theme.of(context).colorScheme;

        return PageBody(onRefresh: reload, children: [
          // Greeting
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_greeting(context), style: TextStyle(color: cs.onSurfaceVariant)),
                Text('${me['firstNameAr']} 👋', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
              ]),
            ),
            FilledButton.icon(
              onPressed: () => _open(context, ShareQrScreen(patientId: pid)),
              icon: const Icon(Icons.qr_code_2_rounded),
              label: Text(tr(context, 'شارك سجلي', 'Share')),
            ),
          ]),
          _IdentityCard(name: '${me['firstNameAr']} ${me['lastNameAr']}', enkiduId: me['enkiduId'] as String, bloodType: me['bloodType'] as String?, age: ageFrom(me['birthDate']), allergies: allergies.length),

          // Next appointment
          if (upcoming.isNotEmpty)
            _NextAppointment(a: upcoming.first, onChanged: reload)
          else
            _CtaCard(
              icon: Icons.calendar_month_rounded,
              color: EnkColors.teal,
              title: tr(context, 'احجز موعدك القادم', 'Book your next visit'),
              body: tr(context, 'ابحث عن طبيب حسب الاختصاص والمحافظة واحجز في دقيقة.', 'Find a doctor by specialty and governorate and book in a minute.'),
              action: tr(context, 'ابحث عن طبيب', 'Find a doctor'),
              onTap: () => context.findAncestorStateOfType<_PatientWorkspaceState>()?.goTo(1),
            ),

          // Services grid
          _ServicesGrid(items: [
            _Service(Icons.medication_rounded, const Color(0xFF2E7D32), tr(context, 'تذكير الدواء', 'Reminders'), () => _open(context, RemindersScreen(patientId: pid))),
            _Service(Icons.health_and_safety_rounded, const Color(0xFFE2557A), tr(context, 'الحساسية والأمراض', 'Allergies'), () => _open(context, const HealthProfileScreen())),
            _Service(Icons.upload_file_rounded, const Color(0xFF0277BD), tr(context, 'رفع تحليل', 'Upload result'), () => _open(context, UploadDocumentScreen(patientId: pid))),
            _Service(Icons.family_restroom_rounded, const Color(0xFF6D4CC2), tr(context, 'أسرتي', 'Family'), () => _open(context, const DependentsScreen())),
            _Service(Icons.visibility_rounded, EnkColors.lapis, tr(context, 'من اطّلع على سجلي', 'Access log'), () => _open(context, PrivacyScreen(patientId: pid))),
            _Service(Icons.chat_rounded, EnkColors.gold, tr(context, 'راسل طبيبك', 'Message doctor'), () => context.findAncestorStateOfType<_PatientWorkspaceState>()?.goTo(3)),
            _Service(Icons.bloodtype_rounded, const Color(0xFFC9567F), tr(context, 'بنك الدم', 'Blood bank'), () => openBloodBank(context)),
            _Service(Icons.storefront_rounded, const Color(0xFF00838F), tr(context, 'دليل العيادات', 'Clinics'), () => _open(context, const ClinicDirectoryScreen())),
            _Service(Icons.vaccines_rounded, const Color(0xFF0277BD), tr(context, 'عيادات تمريضية', 'Nursing'), () => _open(context, const ClinicDirectoryScreen(category: 'NURSING'))),
            _Service(Icons.face_retouching_natural_rounded, const Color(0xFFC2185B), tr(context, 'تجميل وليزر', 'Beauty & laser'), () => _open(context, const ClinicDirectoryScreen(category: 'COSMETIC'))),
            _Service(Icons.inventory_2_rounded, const Color(0xFF00695C), tr(context, 'مستلزمات طبية', 'Medical supplies'), () => _open(context, const ClinicDirectoryScreen(category: 'MEDICAL_SUPPLY'))),
            _Service(Icons.child_care_rounded, const Color(0xFFD06A95), tr(context, 'حليب الأطفال', 'Baby formula'), () => _open(context, const ClinicDirectoryScreen(category: 'BABY_STORE'))),
            _Service(Icons.shopping_bag_outlined, const Color(0xFF5D4037), tr(context, 'طلباتي من المتاجر', 'My orders'), () => _open(context, const MyStoreOrdersScreen())),
          ]),

          // Current medicines
          Section(
            title: tr(context, 'أدويتي الحالية', 'My medicines'),
            child: meds.isEmpty
                ? Text(tr(context, 'لا توجد وصفات فعّالة', 'No active prescriptions'), style: TextStyle(color: cs.onSurfaceVariant))
                : Column(children: [
                    for (final m in meds.take(4))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(color: const Color(0xFF2E7D32).withValues(alpha: 0.1), borderRadius: BorderRadius.circular(14)),
                          child: const Icon(Icons.medication_rounded, color: Color(0xFF2E7D32)),
                        ),
                        title: Text('${m['medicationName']} ${m['strength']}', textDirection: TextDirection.ltr, textAlign: TextAlign.start, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text('${m['frequency']}'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _open(context, PrescriptionView(id: m['rxId'] as String)),
                      ),
                  ]),
          ),

          // Recent notes & results
          if (recent.isNotEmpty)
            Section(
              title: tr(context, 'آخر التقارير والنتائج', 'Latest reports & results'),
              trailing: TextButton(onPressed: () => context.findAncestorStateOfType<_PatientWorkspaceState>()?.goTo(2), child: Text(tr(context, 'السجل كاملًا', 'Full record'))),
              child: Column(children: [
                for (final r in recent)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(color: EnkColors.lapis.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(14)),
                      child: Icon(r['kind'] == 'ENCOUNTER' ? Icons.description_rounded : Icons.science_rounded, color: EnkColors.lapis),
                    ),
                    title: Text(r['kind'] == 'ENCOUNTER' ? tr(context, 'تقرير زيارة', 'Visit note') : '${r['title']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text([fmtDate(context, r['at']), if (r['doctor'] != null) r['doctor'] as String].join(' · ')),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _open(
                      context,
                      r['kind'] == 'ENCOUNTER' ? EncounterView(id: r['id'] as String) : DocumentView(patientId: pid, documentId: r['id'] as String, title: '${r['title']}'),
                    ),
                  ),
              ]),
            ),

          // Health tip / emergency
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: EnkColors.danger.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(18), border: Border.all(color: EnkColors.danger.withValues(alpha: 0.18))),
            child: Row(children: [
              const Icon(Icons.emergency_rounded, color: EnkColors.danger),
              const SizedBox(width: 12),
              Expanded(child: Text(tr(context, 'في الحالات الطارئة اتصل بالطوارئ 911 أو الإسعاف 122، ولا تعتمد على الرسائل.', 'In an emergency call 911 or ambulance 122 — do not rely on messages.'))),
            ]),
          ),
        ]);
      },
    );
  }

  static void _open(BuildContext c, Widget w) => Navigator.push(c, MaterialPageRoute(builder: (_) => w));
}

class _IdentityCard extends StatelessWidget {
  const _IdentityCard({required this.name, required this.enkiduId, this.bloodType, required this.age, required this.allergies});
  final String name;
  final String enkiduId;
  final String? bloodType;
  final int age;
  final int allergies;
  @override
  Widget build(BuildContext context) {
    Widget stat(String label, String value) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
            const SizedBox(height: 2),
            Text(value, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
          ]),
        );
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(colors: [EnkColors.teal, Color(0xFF14558F), EnkColors.lapis], begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd),
        boxShadow: [BoxShadow(color: EnkColors.lapis.withValues(alpha: 0.25), blurRadius: 24, offset: const Offset(0, 10))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(padding: const EdgeInsets.all(6), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)), child: const EnkiduMark(size: 26)),
          const SizedBox(width: 10),
          Text(tr(context, 'بطاقة إنكيدو الصحية', 'Enkidu health card'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
          const Spacer(),
          const Icon(Icons.contactless_rounded, color: Colors.white70),
        ]),
        const SizedBox(height: 18),
        Text(name, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        SelectableText(enkiduId, style: const TextStyle(color: Colors.white, fontSize: 16, letterSpacing: 1.6, fontWeight: FontWeight.w500), textDirection: TextDirection.ltr),
        const SizedBox(height: 16),
        Row(children: [
          stat(tr(context, 'فصيلة الدم', 'Blood type'), bloodType == null ? '—' : tr(context, '${bloodType!.replaceAll(RegExp(r'[+-]'), '')} ${bloodType!.endsWith('+') ? 'موجب' : 'سالب'}', bloodType!)),
          stat(tr(context, 'العمر', 'Age'), '$age'),
          stat(tr(context, 'الحساسية', 'Allergies'), '$allergies'),
        ]),
      ]),
    );
  }
}

class _NextAppointment extends StatelessWidget {
  const _NextAppointment({required this.a, required this.onChanged});
  final Map<String, dynamic> a;
  final Future<void> Function() onChanged;
  @override
  Widget build(BuildContext context) {
    final org = a['org'] as Map<String, dynamic>?;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text(a['visitType'] == 'FOLLOW_UP' ? tr(context, 'موعد مراجعتك القادمة', 'Your next follow-up') : tr(context, 'موعدك القادم', 'Next appointment'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const Spacer(),
            StatusChip(a['status'] as String),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Container(
              width: 64,
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(color: EnkColors.teal.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(16)),
              child: Column(children: [
                Text('${toLocal(a['startsAt']).day}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: EnkColors.teal)),
                Text(fmtTime(a['startsAt']), style: const TextStyle(color: EnkColors.teal, fontWeight: FontWeight.w600)),
              ]),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${a['doctorName'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                Text('${org?['nameAr'] ?? ''}${org?['city'] != null ? ' — ${org!['city']}' : ''}'),
                Text(fmtDate(context, a['startsAt']), style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                if (a['queueNumber'] != null) Text(tr(context, 'رقم دورك: ${a['queueNumber']}', 'Queue number: ${a['queueNumber']}'), style: const TextStyle(fontWeight: FontWeight.w700, color: EnkColors.teal)),
              ]),
            ),
          ]),
          if (a['status'] == 'BOOKED') ...[
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: FilledButton.icon(
                  icon: const Icon(Icons.how_to_reg_rounded),
                  label: Text(tr(context, 'تسجيل الحضور', 'Check in')),
                  onPressed: () async {
                    final r = await guard(context, () => apiOf(context).post('/appointments/${a['id']}/check-in'));
                    if (r != null && context.mounted) toast(context, tr(context, 'رقم دورك: ${(r as Map)['queueNumber']}', 'Your queue number: ${r['queueNumber']}'));
                    await onChanged();
                  },
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton(
                onPressed: () async {
                  if (!await confirm(context, tr(context, 'إلغاء الموعد؟', 'Cancel appointment?'), tr(context, 'سيُبلَّغ الطبيب بالإلغاء.', 'The doctor will be notified.'), danger: true)) return;
                  if (!context.mounted) return;
                  await guard(context, () => apiOf(context).post('/appointments/${a['id']}/cancel', {}), success: tr(context, 'أُلغي الموعد', 'Cancelled'));
                  await onChanged();
                },
                child: Text(tr(context, 'إلغاء', 'Cancel')),
              ),
            ]),
          ],
        ]),
      ),
    );
  }
}

class _CtaCard extends StatelessWidget {
  const _CtaCard({required this.icon, required this.color, required this.title, required this.body, required this.action, required this.onTap});
  final IconData icon;
  final Color color;
  final String title, body, action;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            CircleAvatar(radius: 26, backgroundColor: color.withValues(alpha: 0.12), child: Icon(icon, color: color, size: 28)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 2),
                Text(body, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13)),
              ]),
            ),
            const SizedBox(width: 8),
            FilledButton(onPressed: onTap, child: Text(action)),
          ]),
        ),
      );
}

class _Service {
  const _Service(this.icon, this.color, this.label, this.onTap);
  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;
}

class _ServicesGrid extends StatelessWidget {
  const _ServicesGrid({required this.items});
  final List<_Service> items;
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth > 600 ? 6 : 3;
      final w = (c.maxWidth - (cols - 1) * 10) / cols;
      return Wrap(spacing: 10, runSpacing: 10, children: [
        for (final it in items)
          SizedBox(
            width: w,
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: it.onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
                  child: Column(children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(color: it.color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(16)),
                      child: Icon(it.icon, color: it.color, size: 26),
                    ),
                    const SizedBox(height: 8),
                    Text(it.label, textAlign: TextAlign.center, maxLines: 2, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, height: 1.25)),
                  ]),
                ),
              ),
            ),
          ),
      ]);
    });
  }
}

class AppointmentTile extends StatelessWidget {
  const AppointmentTile({super.key, required this.a, required this.onChanged});
  final Map<String, dynamic> a;
  final Future<void> Function() onChanged;
  @override
  Widget build(BuildContext context) {
    final org = a['org'] as Map<String, dynamic>?;
    final canAct = a['status'] == 'BOOKED';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(child: Text(fmtTime(a['startsAt']), style: const TextStyle(fontSize: 11))),
      title: Text('${a['doctorName'] ?? ''}'),
      subtitle: Text('${fmtDate(context, a['startsAt'])} · ${org?['nameAr'] ?? ''}${a['queueNumber'] != null ? ' · ${tr(context, 'دورك', 'Queue')} ${a['queueNumber']}' : ''}'),
      trailing: canAct
          ? PopupMenuButton<String>(
              itemBuilder: (_) => [
                PopupMenuItem(value: 'checkin', child: Text(tr(context, 'تسجيل الحضور', 'Check in'))),
                PopupMenuItem(value: 'cancel', child: Text(tr(context, 'إلغاء الموعد', 'Cancel'))),
              ],
              onSelected: (v) async {
                final api = apiOf(context);
                if (v == 'cancel' && await confirm(context, tr(context, 'إلغاء الموعد؟', 'Cancel appointment?'), tr(context, 'سيُبلَّغ الطبيب بالإلغاء.', 'The doctor will be notified.'), danger: true)) {
                  if (!context.mounted) return;
                  await guard(context, () => api.post('/appointments/${a['id']}/cancel', {}), success: tr(context, 'أُلغي الموعد', 'Cancelled'));
                }
                if (v == 'checkin' && context.mounted) {
                  final r = await guard(context, () => api.post('/appointments/${a['id']}/check-in'));
                  if (r != null && context.mounted) toast(context, tr(context, 'رقم دورك: ${(r as Map)['queueNumber']}', 'Your queue number: ${r['queueNumber']}'));
                }
                await onChanged();
              },
            )
          : StatusChip(a['status'] as String),
    );
  }
}
