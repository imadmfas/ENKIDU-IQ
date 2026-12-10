import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/ui.dart';
import '../patient/booking.dart';
import '../patient/patient_profile.dart';

/// Reception: today's queue, check-in, walk-in registration and booking on behalf of patients.
class FrontDeskWorkspace extends StatefulWidget {
  const FrontDeskWorkspace({super.key});
  @override
  State<FrontDeskWorkspace> createState() => _FrontDeskWorkspaceState();
}

class _FrontDeskWorkspaceState extends State<FrontDeskWorkspace> {
  String? orgId;
  DateTime day = baghdadNow();
  Key k = UniqueKey();

  @override
  Widget build(BuildContext context) {
    final orgs = context.watch<Session>().orgsWithRoles(['RECEPTIONIST', 'NURSE']);
    orgId ??= orgs.first['id'] as String;
    final api = apiOf(context);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (orgs.length > 1)
            SizedBox(width: 240, child: DropdownButtonFormField<String>(initialValue: orgId, items: [for (final o in orgs) DropdownMenuItem(value: o['id'] as String, child: Text('${o['nameAr']}'))], onChanged: (v) => setState(() {
                    orgId = v;
                    k = UniqueKey();
                  }))),
          OutlinedButton.icon(
            icon: const Icon(Icons.calendar_month),
            label: Text(dateStr(day)),
            onPressed: () async {
              final d = await showDatePicker(context: context, firstDate: DateTime(2026), lastDate: DateTime(2030), initialDate: day);
              if (d != null) {
                setState(() {
                day = d;
                k = UniqueKey();
              });
              }
            },
          ),
          FilledButton.icon(icon: const Icon(Icons.person_add_alt), label: Text(tr(context, 'تسجيل مراجع جديد', 'Register walk-in')), onPressed: () => _register(context)),
        ]),
      ),
      Expanded(
        child: Loader<List<dynamic>>(
          key: k,
          load: () async => await api.get('/orgs/$orgId/appointments', query: {'date': dateStr(day)}) as List,
          empty: EmptyState(icon: Icons.event_note, title: tr(context, 'لا مواعيد', 'No appointments')),
          builder: (context, list, reload) => PageBody(onRefresh: reload, children: [
            for (final a in list.cast<Map<String, dynamic>>())
              Card(
                child: ListTile(
                  leading: CircleAvatar(child: Text(a['queueNumber']?.toString() ?? fmtTime(a['startsAt']), style: const TextStyle(fontSize: 12))),
                  title: Text('${(a['patient'] as Map)['firstNameAr']} ${(a['patient'] as Map)['lastNameAr']}'),
                  subtitle: Text('${fmtTime(a['startsAt'])} · ${a['doctorName'] ?? ''}'),
                  trailing: a['status'] == 'BOOKED'
                      ? Row(mainAxisSize: MainAxisSize.min, children: [
                          TextButton(onPressed: () async {
                            await guard(context, () => api.post('/appointments/${a['id']}/check-in'));
                            await reload();
                          }, child: Text(tr(context, 'حضور', 'Check in'))),
                          IconButton(tooltip: tr(context, 'لم يحضر', 'No-show'), icon: const Icon(Icons.person_off_outlined), onPressed: () async {
                            await guard(context, () => api.post('/appointments/${a['id']}/no-show'));
                            await reload();
                          }),
                        ])
                      : ['REQUESTED', 'WAITLISTED'].contains(a['status'])
                          ? TextButton(onPressed: () async {
                              await guard(context, () => api.post('/appointments/${a['id']}/accept'));
                              await reload();
                            }, child: Text(tr(context, 'تأكيد الحجز', 'Confirm')))
                          : StatusChip(a['status'] as String),
                ),
              ),
          ]),
        ),
      ),
    ]);
  }

  Future<void> _register(BuildContext context) async {
    final phone = TextEditingController();
    final p = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (c) => Scaffold(
          appBar: AppBar(title: Text(tr(context, 'تسجيل مراجع', 'Register patient'))),
          body: PageBody(maxWidth: 560, children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: DemographicsForm(
                  submitLabel: tr(context, 'تسجيل', 'Register'),
                  extra: Padding(padding: const EdgeInsets.only(top: 12), child: TextField(controller: phone, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: tr(context, 'هاتف المراجع (اختياري)', 'Patient phone (optional)')))),
                  onSubmit: (body) async {
                    final r = await guard(c, () => apiOf(c).post('/patients', {...body, 'orgId': orgId, if (phone.text.trim().isNotEmpty) 'phone': phone.text.trim()}));
                    if (r != null && c.mounted) Navigator.pop(c, r as Map<String, dynamic>);
                  },
                ),
              ),
            ),
          ]),
        ),
      ),
    );
    if (p == null || !context.mounted) return;
    if (p['possibleDuplicate'] == true) {
      toast(context, tr(context, 'قد يكون للمراجع سجل سابق في المنصة؛ اطلب منه مشاركة رمز QR لربط السجلات.', 'This person may already have a record; ask them to share their QR to link records.'));
    }
    final doctorId = await _pickDoctor(context);
    if (doctorId == null || !context.mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => DoctorDetail(userId: doctorId, patientId: p['id'] as String)));
    setState(() => k = UniqueKey());
  }

  Future<String?> _pickDoctor(BuildContext context) async {
    final api = apiOf(context);
    final docs = await guard(context, () async => ((await api.get('/public/doctors', query: {'pageSize': '100'}) as Map)['items'] as List).cast<Map>());
    if (docs == null || !context.mounted) return null;
    return showModalBottomSheet<String>(
      context: context,
      builder: (c) => ListView(children: [
        Padding(padding: const EdgeInsets.all(16), child: Text(tr(context, 'احجز له موعدًا مع', 'Book with'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18))),
        for (final d in docs) ListTile(title: Text('${d['fullNameAr']}'), subtitle: Text('${d['specialty']}'), onTap: () => Navigator.pop(c, d['userId'] as String)),
      ]),
    );
  }
}
