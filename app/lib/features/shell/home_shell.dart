import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/ui.dart';
import '../admin/admin_workspace.dart';
import '../common/notifications_screen.dart';
import '../doctor/doctor_workspace.dart';
import '../finance/finance_workspace.dart';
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
              PopupMenuItem(value: 'out', child: ListTile(leading: const Icon(Icons.logout), title: Text(tr(context, 'تسجيل الخروج', 'Sign out')))),
            ],
            onSelected: (v) {
              if (v == 'lang') s.toggleLocale();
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
      body: KeyedSubtree(key: ValueKey(w), child: body),
    );
  }
}
