import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../auth/devices.dart';

import '../../core/api.dart';
import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../admin/admin_workspace.dart';
import '../common/notifications_screen.dart';
import '../blood/blood_workspace.dart';
import '../doctor/doctor_workspace.dart';
import '../finance/finance_workspace.dart';
import '../home/landing_screen.dart';
import '../org/frontdesk_workspace.dart';
import '../org/lab_workspace.dart';
import '../org/org_admin_workspace.dart';
import '../patient/patient_workspace.dart';
import '../pharmacy/pharmacy_workspace.dart';

/// One app, several workspaces. People see only the workspaces the server grants them.
class HomeShell extends StatelessWidget {
  const HomeShell({super.key});

  static String label(BuildContext c, Workspace w) => switch (w) {
        Workspace.patient => tr(c, 'صحتي', 'My health'),
        Workspace.doctor => tr(c, 'عيادتي', 'My practice'),
        Workspace.dentist => tr(c, 'عيادة الأسنان', 'Dental clinic'),
        Workspace.blood => tr(c, 'بنك الدم', 'Blood bank'),
        Workspace.frontDesk => tr(c, 'الاستقبال', 'Front desk'),
        Workspace.pharmacy => tr(c, 'الصيدلية', 'Pharmacy'),
        Workspace.lab => tr(c, 'المختبر والأشعة', 'Lab & imaging'),
        Workspace.orgAdmin => tr(c, 'منشأتي', 'My organisation'),
        Workspace.platformAdmin => tr(c, 'إدارة المنصة', 'Platform admin'),
        Workspace.finance => tr(c, 'لوحة الشريكين', 'Partners board'),
      };

  static IconData icon(Workspace w) => switch (w) {
        Workspace.patient => Icons.favorite_outline,
        Workspace.doctor => Icons.medical_services_outlined,
        Workspace.dentist => Icons.sentiment_satisfied_alt_outlined,
        Workspace.blood => Icons.bloodtype_outlined,
        Workspace.frontDesk => Icons.event_available_outlined,
        Workspace.pharmacy => Icons.local_pharmacy_outlined,
        Workspace.lab => Icons.biotech_outlined,
        Workspace.orgAdmin => Icons.apartment_outlined,
        Workspace.platformAdmin => Icons.admin_panel_settings_outlined,
        Workspace.finance => Icons.account_balance_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    final w = s.current ?? Workspace.patient;
    final body = switch (w) {
      Workspace.patient => const PatientWorkspace(),
      Workspace.doctor => const DoctorWorkspace(),
      Workspace.dentist => const DoctorWorkspace(dental: true),
      Workspace.blood => const BloodWorkspace(),
      Workspace.frontDesk => const FrontDeskWorkspace(),
      Workspace.pharmacy => const PharmacyWorkspace(),
      Workspace.lab => const LabWorkspace(),
      Workspace.orgAdmin => const OrgAdminWorkspace(),
      Workspace.platformAdmin => const AdminWorkspace(),
      Workspace.finance => const FinanceWorkspace(),
    };
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 12,
        title: Row(children: [
          const EnkiduMark(size: 30),
          const SizedBox(width: 10),
          Flexible(child: Text(label(context, w), overflow: TextOverflow.ellipsis)),
        ]),
        actions: [
          if (s.demoMode)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 4),
              child: FilledButton.tonalIcon(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 12)),
                icon: const Icon(Icons.swap_horiz_rounded, size: 20),
                label: Text(tr(context, 'تبديل الدور', 'Switch role')),
                onPressed: () => showPersonaSwitcher(context),
              ),
            ),
          if (s.pinSet)
            IconButton(
              tooltip: tr(context, 'قفل العيادة وتبديل المستخدم', 'Lock & switch user'),
              icon: const Icon(Icons.lock_outline_rounded),
              onPressed: s.lockNow,
            ),
          IconButton(
            tooltip: tr(context, 'التنبيهات', 'Notifications'),
            icon: const Icon(Icons.notifications_none),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const NotificationsScreen())),
          ),
          PopupMenuButton<String>(
            tooltip: tr(context, 'الحساب', 'Account'),
            icon: CircleAvatar(radius: 16, child: Text(s.name.isEmpty ? '?' : s.name.characters.first)),
            itemBuilder: (_) => [
              PopupMenuItem(enabled: false, child: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w700))),
              PopupMenuItem(value: 'lang', child: ListTile(leading: const Icon(Icons.translate), title: Text(s.locale.languageCode == 'ar' ? 'English' : 'العربية'))),
              PopupMenuItem(value: 'devices', child: ListTile(leading: const Icon(Icons.devices_rounded), title: Text(tr(context, 'أجهزتي والأمان', 'My devices')))),
              PopupMenuItem(
                value: 'out',
                child: ListTile(
                  leading: Icon(s.demoMode ? Icons.home_outlined : Icons.logout),
                  title: Text(s.demoMode ? tr(context, 'العودة إلى الصفحة الرئيسية', 'Back to home page') : tr(context, 'تسجيل الخروج', 'Sign out')),
                ),
              ),
            ],
            onSelected: (v) {
              if (v == 'lang') s.toggleLocale();
              if (v == 'devices') Navigator.push(context, MaterialPageRoute(builder: (_) => const DevicesScreen()));
              if (v == 'out') s.signOut();
            },
          ),
          const SizedBox(width: 8),
        ],
        bottom: s.workspaces.length > 1
            ? PreferredSize(
                preferredSize: const Size.fromHeight(52),
                child: SizedBox(
                  height: 52,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    children: [
                      for (final x in s.workspaces)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(end: 8),
                          child: ChoiceChip(
                            avatar: Icon(icon(x), size: 18),
                            label: Text(label(context, x)),
                            selected: x == w,
                            onSelected: (_) => s.switchTo(x),
                          ),
                        ),
                    ],
                  ),
                ),
              )
            : null,
      ),
      body: Column(children: [
        ValueListenableBuilder<OfflineState>(
          valueListenable: s.api.offline,
          builder: (context, o, _) {
            if (!o.offline && o.pending == 0) return const SizedBox.shrink();
            return Material(
              color: o.offline ? const Color(0xFFFFF4E5) : const Color(0xFFE8F5E9),
              child: InkWell(
                onTap: s.api.syncNow,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Row(children: [
                    Icon(o.offline ? Icons.cloud_off_rounded : Icons.cloud_sync_rounded, size: 20, color: o.offline ? const Color(0xFFB54708) : EnkColors.success),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        o.offline
                            ? tr(context, 'تعمل دون إنترنت — تعرض آخر نسخة محفوظة${o.pending > 0 ? '، و${o.pending} عملية بانتظار الرفع' : ''}', 'Offline — showing the last saved copy${o.pending > 0 ? ', ${o.pending} pending' : ''}')
                            : tr(context, 'عاد الاتصال — جارٍ رفع ${o.pending} عملية…', 'Back online — uploading ${o.pending}…'),
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(tr(context, 'مزامنة', 'Sync'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  ]),
                ),
              ),
            );
          },
        ),
        Expanded(child: Listener(behavior: HitTestBehavior.translucent, onPointerDown: (_) => s.touch(), child: KeyedSubtree(key: ValueKey(w), child: body))),
      ]),
    );
  }
}

/// Bottom sheet listing the trial personas; one tap switches.
Future<void> showPersonaSwitcher(BuildContext context) async {
  final s = context.read<Session>();
  final chosen = await showModalBottomSheet<Persona>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr(context, 'جرّب دورًا آخر', 'Try another role'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          for (final p in demoPersonas)
            Builder(builder: (_) {
              final i = personaInfo[p.id]!;
              return ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: CircleAvatar(backgroundColor: i.color.withValues(alpha: 0.12), child: personaGlyph(i, 22)),
                title: Text(tr(context, i.ar, i.en), style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(tr(context, i.descAr, i.descEn)),
                trailing: s.persona == p.id ? const Icon(Icons.check_circle, color: Colors.teal) : null,
                onTap: () => Navigator.pop(c, p),
              );
            }),
        ]),
      ),
    ),
  );
  if (chosen == null || !context.mounted) return;
  await guard(context, () => s.enterDemo(chosen));
}
