import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/ui.dart';
import '../imaging/imaging.dart';
import '../common/record_views.dart';
import '../common/scan_input.dart';
import '../patient/patient_profile.dart';

/// Beta laboratory / imaging workspace: identify the patient by their QR, then
/// attach validated reports and images to the record. The full LIS/RIS workflow
/// (orders, samples, QC, validation) is scheduled for phase 2.
class LabWorkspace extends StatefulWidget {
  const LabWorkspace({super.key});
  @override
  State<LabWorkspace> createState() => _LabWorkspaceState();
}

class _LabWorkspaceState extends State<LabWorkspace> {
  String? orgId;
  final recent = <Map<String, dynamic>>[];

  @override
  Widget build(BuildContext context) {
    final orgs = context.watch<Session>().orgsWithRoles(['LAB_MANAGER', 'LAB_TECH', 'RADIOLOGIST']);
    orgId ??= orgs.first['id'] as String;
    return PageBody(children: [
      if (orgs.length > 1) DropdownButtonFormField<String>(initialValue: orgId, items: [for (final o in orgs) DropdownMenuItem(value: o['id'] as String, child: Text('${o['nameAr']}'))], onChanged: (v) => setState(() => orgId = v)),
      Section(title: tr(context, 'الطلبات الواردة من الأطباء', 'Orders from doctors'), child: CentreInbox(key: ValueKey(orgId), orgId: orgId!)),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(children: [
            const Icon(Icons.biotech_outlined, size: 48),
            const SizedBox(height: 10),
            Text(tr(context, 'امسح رمز المراجع لإرفاق النتائج بسجله', 'Scan the patient’s code to attach results'), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 14),
            FilledButton.icon(
              icon: const Icon(Icons.qr_code_scanner),
              label: Text(tr(context, 'مسح الرمز', 'Scan code')),
              onPressed: () async {
                final code = await scanOrPasteCode(context, title: tr(context, 'رمز مشاركة المراجع', 'Patient share code'));
                if (code == null || !context.mounted) return;
                final r = await guard(context, () => apiOf(context).post('/patients/share/redeem', {'token': code, 'orgId': orgId}));
                if (r == null || !context.mounted) return;
                final pid = (r as Map)['patientId'] as String;
                setState(() => recent.insert(0, {'patientId': pid, 'expiresAt': r['expiresAt']}));
              },
            ),
          ]),
        ),
      ),
      for (final x in recent)
        Card(
          child: ListTile(
            leading: const Icon(Icons.person_outline),
            title: Text(tr(context, 'مراجع مُصرَّح به', 'Authorised patient')),
            subtitle: Text(tr(context, 'الصلاحية حتى ${fmtDateTime(context, x['expiresAt'])}', 'Access until ${fmtDateTime(context, x['expiresAt'])}')),
            trailing: Wrap(spacing: 6, children: [
              FilledButton.tonal(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => UploadDocumentScreen(patientId: x['patientId'] as String, orgId: orgId))), child: Text(tr(context, 'إرفاق نتيجة', 'Attach'))),
              OutlinedButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => Scaffold(appBar: AppBar(), body: TimelineView(patientId: x['patientId'] as String)))), child: Text(tr(context, 'السجل', 'Record'))),
            ]),
          ),
        ),
    ]);
  }
}
