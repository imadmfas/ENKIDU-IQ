import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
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

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    final p = s.patient!;
    return Loader<List<dynamic>>(
      load: () async => [await s.api.get('/patients/me'), await s.api.get('/appointments/mine')],
      builder: (context, data, reload) {
        final me = data[0] as Map<String, dynamic>;
        final appts = (data[1] as List).cast<Map<String, dynamic>>();
        final upcoming = appts.where((a) => ['BOOKED', 'CHECKED_IN'].contains(a['status']) && toLocal(a['startsAt']).isAfter(baghdadNow().subtract(const Duration(hours: 2)))).toList()
          ..sort((a, b) => (a['startsAt'] as String).compareTo(b['startsAt'] as String));
        final allergies = (me['allergies'] as List).cast<Map<String, dynamic>>();
        return PageBody(onRefresh: reload, children: [
          _IdentityCard(name: '${me['firstNameAr']} ${me['lastNameAr']}', enkiduId: p['enkiduId'] as String, bloodType: me['bloodType'] as String?),
          Wrap(spacing: 10, runSpacing: 10, children: [
            _Quick(icon: Icons.qr_code_2, label: tr(context, 'شارك سجلي مع طبيب', 'Share with a doctor'), onTap: () => _open(context, ShareQrScreen(patientId: p['id'] as String))),
            _Quick(icon: Icons.health_and_safety_outlined, label: tr(context, 'الحساسية والأمراض', 'Allergies & conditions'), onTap: () => _open(context, const HealthProfileScreen())),
            _Quick(icon: Icons.alarm, label: tr(context, 'تذكير الدواء', 'Medication reminders'), onTap: () => _open(context, RemindersScreen(patientId: p['id'] as String))),
            _Quick(icon: Icons.visibility_outlined, label: tr(context, 'من اطّلع على سجلي', 'Who viewed my record'), onTap: () => _open(context, PrivacyScreen(patientId: p['id'] as String))),
            _Quick(icon: Icons.family_restroom, label: tr(context, 'أفراد أسرتي', 'My family'), onTap: () => _open(context, const DependentsScreen())),
            _Quick(icon: Icons.upload_file, label: tr(context, 'رفع تقرير أو تحليل', 'Upload a report'), onTap: () => _open(context, UploadDocumentScreen(patientId: p['id'] as String))),
          ]),
          Section(
            title: tr(context, 'مواعيدي القادمة', 'Upcoming appointments'),
            child: upcoming.isEmpty
                ? EmptyState(icon: Icons.event_outlined, title: tr(context, 'لا مواعيد قادمة', 'No upcoming appointments'), body: tr(context, 'ابحث عن طبيب واحجز موعدك في دقيقة', 'Find a doctor and book in a minute'))
                : Column(children: [for (final a in upcoming) AppointmentTile(a: a, onChanged: reload)]),
          ),
          if (allergies.isNotEmpty)
            Section(
              title: tr(context, 'الحساسية المسجّلة', 'Recorded allergies'),
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                for (final a in allergies) Chip(avatar: const Icon(Icons.warning_amber, size: 18, color: EnkColors.danger), label: Text(a['substance'] as String)),
              ]),
            ),
        ]);
      },
    );
  }

  static void _open(BuildContext c, Widget w) => Navigator.push(c, MaterialPageRoute(builder: (_) => w));
}

class _IdentityCard extends StatelessWidget {
  const _IdentityCard({required this.name, required this.enkiduId, this.bloodType});
  final String name;
  final String enkiduId;
  final String? bloodType;
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(colors: [EnkColors.teal, EnkColors.lapis], begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(padding: const EdgeInsets.all(6), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)), child: const EnkiduMark(size: 28)),
          const SizedBox(width: 10),
          Text(tr(context, 'بطاقة إنكيدو الصحية', 'Enkidu health card'), style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600)),
          const Spacer(),
          if (bloodType != null) Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4), decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(20)), child: Text(bloodType!, textDirection: TextDirection.ltr, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
        ]),
        const SizedBox(height: 18),
        Text(name, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        SelectableText(enkiduId, style: const TextStyle(color: Colors.white, fontSize: 18, letterSpacing: 1.5, fontWeight: FontWeight.w500), textDirection: TextDirection.ltr),
        const SizedBox(height: 10),
        Text(tr(context, 'هذا الرقم للتعريف فقط ولا يفتح سجلك. للمشاركة استعمل رمز QR المؤقت.', 'This number identifies you but does not open your record. Use the temporary QR to share.'), style: const TextStyle(color: Colors.white70, fontSize: 12)),
      ]),
    );
  }
}

class _Quick extends StatelessWidget {
  const _Quick({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: 160,
      height: 96,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Icon(icon, color: cs.primary),
              Text(label, maxLines: 2, style: const TextStyle(fontWeight: FontWeight.w600, height: 1.2)),
            ]),
          ),
        ),
      ),
    );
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
