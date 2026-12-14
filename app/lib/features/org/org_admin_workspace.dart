import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../clinic/directory.dart';
import '../clinic/follow_ups.dart';
import '../stores/stores.dart';

/// Organisation owners: create a clinic/pharmacy/lab, see its verification status, manage staff.
class OrgAdminWorkspace extends StatefulWidget {
  const OrgAdminWorkspace({super.key});
  @override
  State<OrgAdminWorkspace> createState() => _OrgAdminWorkspaceState();
}

class _OrgAdminWorkspaceState extends State<OrgAdminWorkspace> {
  Key k = UniqueKey();
  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add_business_outlined),
        label: Text(tr(context, 'منشأة جديدة', 'New organisation')),
        onPressed: () async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => const CreateOrgScreen()));
          setState(() => k = UniqueKey());
        },
      ),
      body: Loader<List<dynamic>>(
        key: k,
        load: () async => (await api.get('/orgs/mine') as List).where((m) => (m as Map)['role'] == 'ORG_OWNER').toList(),
        empty: EmptyState(icon: Icons.apartment, title: tr(context, 'لا منشآت بعد', 'No organisations yet')),
        builder: (context, list, reload) => PageBody(onRefresh: reload, children: [
          for (final m in list.cast<Map<String, dynamic>>())
            Card(
              child: ExpansionTile(
                leading: const Icon(Icons.apartment),
                title: Text('${(m['org'] as Map)['nameAr']}'),
                subtitle: Text('${(m['org'] as Map)['type']} · ${(m['org'] as Map)['city']}'),
                trailing: StatusChip((m['org'] as Map)['status'] as String),
                children: [
                  if (isStore(m['org'] as Map))
                    ListTile(
                      leading: const Icon(Icons.shopping_bag_rounded, color: EnkColors.teal),
                      title: Text(tr(context, 'الطلبات والمنتجات والأسعار', 'Orders, products & prices')),
                      trailing: const Icon(Icons.chevron_left_rounded),
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => StoreManageScreen(org: m['org'] as Map))),
                    ),
                  if (['CLINIC', 'HOSPITAL', 'MEDICAL_SUPPLY', 'BABY_STORE'].contains((m['org'] as Map)['type']))
                    ListTile(
                      leading: const Icon(Icons.storefront_rounded, color: EnkColors.teal),
                      title: Text(tr(context, 'الملف التعريفي العام', 'Public profile')),
                      subtitle: Text(tr(context, 'النبذة والخدمات والموقع والدردشة — يظهر في دليل العيادات', 'About, services, map and chat — shown in the directory')),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ClinicProfileEditor(orgId: (m['org'] as Map)['id'] as String))),
                    ),
                  if (['CLINIC', 'HOSPITAL'].contains((m['org'] as Map)['type']) && (m['org'] as Map)['status'] == 'VERIFIED')
                    ListTile(
                      leading: const Icon(Icons.event_repeat_rounded, color: EnkColors.teal),
                      title: Text(tr(context, 'المراجعات والتذكير', 'Follow-ups & reminders')),
                      trailing: const Icon(Icons.chevron_left_rounded),
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => FollowUpsScreen(orgId: (m['org'] as Map)['id'] as String))),
                    ),
                  _Members(orgId: (m['org'] as Map)['id'] as String, type: (m['org'] as Map)['type'] as String),
                ],
              ),
            ),
        ]),
      ),
    );
  }
}

class _Members extends StatefulWidget {
  const _Members({required this.orgId, required this.type});
  final String orgId;
  final String type;
  @override
  State<_Members> createState() => _MembersState();
}

class _MembersState extends State<_Members> {
  Key k = UniqueKey();

  static const roles = <String, List<String>>{
    'DOCTOR': ['طبيب', 'Doctor'],
    'DENTIST': ['طبيب أسنان', 'Dentist'],
    'NURSE': ['ممرض', 'Nurse'],
    'RECEPTIONIST': ['استقبال', 'Reception'],
    'PHARMACIST': ['صيدلاني', 'Pharmacist'],
    'LAB_MANAGER': ['مدير مختبر', 'Lab manager'],
    'LAB_TECH': ['فني مختبر', 'Lab technician'],
    'RADIOLOGIST': ['أخصائي أشعة', 'Radiologist'],
    'ORG_OWNER': ['مالك', 'Owner'],
  };

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Loader<List<dynamic>>(
      key: k,
      load: () async => await api.get('/orgs/${widget.orgId}/members') as List,
      builder: (context, list, reload) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final m in list.cast<Map<String, dynamic>>())
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('${(m['user'] as Map)['fullNameAr']}'),
              subtitle: Text(tr(context, roles[m['role']]?[0] ?? '${m['role']}', roles[m['role']]?[1] ?? '${m['role']}')),
              trailing: IconButton(
                icon: const Icon(Icons.person_remove_outlined),
                onPressed: () async {
                  await guard(context, () => api.delete('/orgs/${widget.orgId}/members/${m['membershipId']}'));
                  setState(() => k = UniqueKey());
                },
              ),
            ),
          OutlinedButton.icon(icon: const Icon(Icons.person_add_alt), label: Text(tr(context, 'إضافة موظف', 'Add staff')), onPressed: () => _add(context)),
        ]),
      ),
    );
  }

  Future<void> _add(BuildContext context) async {
    final phone = TextEditingController();
    String role = widget.type == 'PHARMACY' ? 'PHARMACIST' : (widget.type == 'LABORATORY' ? 'LAB_TECH' : (storeTypes.contains(widget.type) ? 'RECEPTIONIST' : 'DOCTOR'));
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(tr(context, 'إضافة موظف', 'Add staff')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: phone, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: tr(context, 'رقم هاتفه المسجّل في إنكيدو', 'Their Enkidu phone number'))),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(initialValue: role, items: [for (final e in roles.entries) DropdownMenuItem(value: e.key, child: Text(tr(context, e.value[0], e.value[1])))], onChanged: (v) => set(() => role = v!)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr(context, 'تراجع', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr(context, 'إضافة', 'Add'))),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    await guard(context, () => apiOf(context).post('/orgs/${widget.orgId}/members', {'phone': phone.text, 'role': role}), success: tr(context, 'أُضيف', 'Added'));
    if (context.mounted) await context.read<Session>().refreshMe();
    setState(() => k = UniqueKey());
  }
}

class CreateOrgScreen extends StatefulWidget {
  const CreateOrgScreen({super.key});
  @override
  State<CreateOrgScreen> createState() => _CreateOrgScreenState();
}

class _CreateOrgScreenState extends State<CreateOrgScreen> {
  final name = TextEditingController();
  final city = TextEditingController();
  final address = TextEditingController();
  final phone = TextEditingController();
  String type = 'CLINIC';
  String? gov;

  @override
  Widget build(BuildContext context) {
    final s = context.read<Session>();
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'تسجيل منشأة', 'Register organisation'))),
      body: PageBody(maxWidth: 560, children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              DropdownButtonFormField<String>(
                initialValue: type,
                decoration: InputDecoration(labelText: tr(context, 'النوع', 'Type')),
                items: [
                  DropdownMenuItem(value: 'CLINIC', child: Text(tr(context, 'عيادة أو مجمع طبي', 'Clinic / medical centre'))),
                  DropdownMenuItem(value: 'PHARMACY', child: Text(tr(context, 'صيدلية', 'Pharmacy'))),
                  DropdownMenuItem(value: 'LABORATORY', child: Text(tr(context, 'مختبر', 'Laboratory'))),
                  DropdownMenuItem(value: 'RADIOLOGY', child: Text(tr(context, 'مركز أشعة', 'Radiology centre'))),
                  DropdownMenuItem(value: 'HOSPITAL', child: Text(tr(context, 'مستشفى', 'Hospital'))),
                  DropdownMenuItem(value: 'MEDICAL_SUPPLY', child: Text(tr(context, 'مكتب مستلزمات طبية', 'Medical supplies office'))),
                  DropdownMenuItem(value: 'BABY_STORE', child: Text(tr(context, 'محل حليب أطفال', 'Baby formula shop'))),
                ],
                onChanged: (v) => setState(() => type = v!),
              ),
              const SizedBox(height: 12),
              TextField(controller: name, decoration: InputDecoration(labelText: tr(context, 'الاسم', 'Name'))),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(initialValue: gov, decoration: InputDecoration(labelText: tr(context, 'المحافظة', 'Governorate')), items: [for (final g in governorates) DropdownMenuItem(value: g, child: Text(g))], onChanged: (v) => setState(() => gov = v)),
              const SizedBox(height: 12),
              TextField(controller: city, decoration: InputDecoration(labelText: tr(context, 'المدينة أو القضاء', 'City'))),
              const SizedBox(height: 12),
              TextField(controller: address, decoration: InputDecoration(labelText: tr(context, 'العنوان', 'Address'))),
              const SizedBox(height: 12),
              TextField(controller: phone, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: tr(context, 'هاتف المنشأة', 'Phone'))),
              const SizedBox(height: 16),
              Text(tr(context, 'تراجع إدارة المنصة بيانات المنشأة قبل تفعيلها.', 'The platform reviews the organisation before activation.'), style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: () async {
                  if (gov == null || name.text.trim().length < 2 || city.text.trim().length < 2) return;
                  final org = await guard(context, () => s.api.post('/orgs', {'type': type, 'nameAr': name.text.trim(), 'governorate': gov, 'city': city.text.trim(), if (address.text.trim().isNotEmpty) 'address': address.text.trim(), if (phone.text.trim().isNotEmpty) 'phone': phone.text.trim()}));
                  if (org == null) return;
                  // A doctor who opens a clinic practises in it.
                  if (s.doctor != null && ['CLINIC', 'HOSPITAL', 'RADIOLOGY'].contains(type)) {
                    await s.api.post('/orgs/${(org as Map)['id']}/members', {'phone': s.me!['phone'], 'role': s.doctor!['kind'] == 'DENTIST' ? 'DENTIST' : 'DOCTOR'}).catchError((_) => null);
                  }
                  await s.refreshMe();
                  if (context.mounted) Navigator.pop(context);
                },
                child: Text(tr(context, 'إرسال للتوثيق', 'Submit for verification')),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}
