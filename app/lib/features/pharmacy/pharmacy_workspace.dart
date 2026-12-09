import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/api.dart';
import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../common/scan_input.dart';

class PharmacyWorkspace extends StatefulWidget {
  const PharmacyWorkspace({super.key});
  @override
  State<PharmacyWorkspace> createState() => _PharmacyWorkspaceState();
}

class _PharmacyWorkspaceState extends State<PharmacyWorkspace> {
  String? orgId;
  Key k = UniqueKey();

  @override
  Widget build(BuildContext context) {
    final orgs = context.watch<Session>().orgsWithRoles(['PHARMACIST']);
    orgId ??= orgs.first['id'] as String;
    final api = apiOf(context);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (orgs.length > 1)
            SizedBox(
              width: 260,
              child: DropdownButtonFormField<String>(initialValue: orgId, items: [for (final o in orgs) DropdownMenuItem(value: o['id'] as String, child: Text('${o['nameAr']}'))], onChanged: (v) => setState(() {
                    orgId = v;
                    k = UniqueKey();
                  })),
            ),
          FilledButton.icon(
            icon: const Icon(Icons.qr_code_scanner),
            label: Text(tr(context, 'مسح وصفة', 'Scan prescription')),
            onPressed: () async {
              final code = await scanOrPasteCode(context, title: tr(context, 'رمز الوصفة', 'Prescription code'));
              if (code == null || !context.mounted) return;
              final rx = await guard(context, () => api.post('/pharmacy/prescriptions/lookup', {'pharmacyOrgId': orgId, 'code': code}));
              if (rx != null && context.mounted) {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => DispenseScreen(rx: rx as Map<String, dynamic>, pharmacyOrgId: orgId!)));
                setState(() => k = UniqueKey());
              }
            },
          ),
        ]),
      ),
      Expanded(
        child: Loader<List<dynamic>>(
          key: k,
          load: () async => await api.get('/pharmacy/$orgId/queue') as List,
          empty: EmptyState(icon: Icons.inbox_outlined, title: tr(context, 'لا وصفات واردة', 'No incoming prescriptions'), body: tr(context, 'تظهر هنا الوصفات التي يرسلها المرضى أو الأطباء إلى صيدليتك، ويمكنك مسح رمز أي وصفة ورقية.', 'Prescriptions sent to your pharmacy appear here; you can also scan any printed one.')),
          builder: (context, list, reload) => PageBody(onRefresh: reload, children: [
            for (final rx in list.cast<Map<String, dynamic>>())
              Card(
                child: ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.receipt_long)),
                  title: Text('${(rx['patient'] as Map)['firstNameAr']} ${(rx['patient'] as Map)['lastNameAr']}'),
                  subtitle: Text('${rx['rxNumber']} · ${rx['prescriberName'] ?? ''} · ${fmtDate(context, rx['createdAt'])}'),
                  trailing: StatusChip(rx['status'] as String),
                  onTap: () async {
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => DispenseScreen(rx: rx, pharmacyOrgId: orgId!)));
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

/// Need-to-know view for dispensing: identity, age, allergies and items — nothing else.
class DispenseScreen extends StatefulWidget {
  const DispenseScreen({super.key, required this.rx, required this.pharmacyOrgId});
  final Map<String, dynamic> rx;
  final String pharmacyOrgId;
  @override
  State<DispenseScreen> createState() => _DispenseScreenState();
}

class _DispenseScreenState extends State<DispenseScreen> {
  late Map<String, dynamic> rx = widget.rx;
  final qty = <String, TextEditingController>{};
  final batch = <String, TextEditingController>{};
  final counsel = TextEditingController();
  String key = Api.newKey();
  bool busy = false;

  @override
  Widget build(BuildContext context) {
    final items = (rx['items'] as List).cast<Map<String, dynamic>>();
    final allergies = (rx['allergies'] as List).cast<Map<String, dynamic>>();
    final p = rx['patient'] as Map<String, dynamic>;
    final open = ['ACTIVE', 'PARTIALLY_DISPENSED'].contains(rx['status']);
    return Scaffold(
      appBar: AppBar(title: Text('${rx['rxNumber']}')),
      body: PageBody(children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text('${p['firstNameAr']} ${p['lastNameAr']}', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
                StatusChip(rx['status'] as String),
              ]),
              Text('${p['sex'] == 'MALE' ? tr(context, 'ذكر', 'Male') : tr(context, 'أنثى', 'Female')} · ${tr(context, '${ageFrom(p['birthDate'])} سنة', '${ageFrom(p['birthDate'])} y')} · ${tr(context, 'الطبيب', 'Dr')}: ${rx['prescriberName'] ?? ''}'),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (allergies.isEmpty) Chip(label: Text(tr(context, 'لا حساسية مسجّلة', 'No recorded allergies'))),
                for (final a in allergies) Chip(backgroundColor: EnkColors.danger.withValues(alpha: 0.08), avatar: const Icon(Icons.warning_amber, color: EnkColors.danger, size: 18), label: Text('${a['substance']}')),
              ]),
              if (rx['notes'] != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text('${tr(context, 'ملاحظات', 'Notes')}: ${rx['notes']}')),
            ]),
          ),
        ),
        for (final i in items)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('${i['medicationName']} ${i['strength']} — ${i['dosageForm']}', textDirection: TextDirection.ltr, textAlign: TextAlign.start, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text('${i['genericName']} · ${i['frequency']} · ${i['durationDays']} ${tr(context, 'يوم', 'days')}'),
                if (i['instructions'] != null) Text('${i['instructions']}'),
                const SizedBox(height: 6),
                Text(tr(context, 'صُرف ${i['dispensedQuantity']} — المتبقي ${i['remainingQuantity']}', 'Dispensed ${i['dispensedQuantity']} — remaining ${i['remainingQuantity']}'), style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600)),
                if (open && (i['remainingQuantity'] as int) > 0) ...[
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(child: TextField(controller: qty.putIfAbsent(i['id'] as String, () => TextEditingController(text: '${i['remainingQuantity']}')), keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'الكمية المصروفة الآن', 'Quantity now')))),
                    const SizedBox(width: 10),
                    Expanded(child: TextField(controller: batch.putIfAbsent(i['id'] as String, () => TextEditingController()), decoration: InputDecoration(labelText: tr(context, 'رقم التشغيلة', 'Batch no.')))),
                  ]),
                ],
              ]),
            ),
          ),
        if (open) ...[
          TextField(controller: counsel, maxLines: 2, decoration: InputDecoration(labelText: tr(context, 'إرشاد المريض (اختياري)', 'Counselling note (optional)'))),
          FilledButton.icon(
            icon: const Icon(Icons.check),
            label: Text(tr(context, 'تأكيد الصرف', 'Confirm dispensing')),
            onPressed: busy
                ? null
                : () async {
                    final lines = [
                      for (final i in items)
                        if ((int.tryParse(qty[i['id']]?.text ?? '') ?? 0) > 0) {'itemId': i['id'], 'quantity': int.parse(qty[i['id']]!.text), if (batch[i['id']]!.text.trim().isNotEmpty) 'batchNumber': batch[i['id']]!.text.trim()},
                    ];
                    if (lines.isEmpty) return;
                    setState(() => busy = true);
                    final r = await guard(context, () => apiOf(context).post('/pharmacy/prescriptions/${rx['id']}/dispense', {'pharmacyOrgId': widget.pharmacyOrgId, 'lines': lines, if (counsel.text.trim().isNotEmpty) 'counselingNote': counsel.text.trim(), 'idempotencyKey': key}), success: tr(context, 'سُجّل الصرف', 'Dispensing recorded'));
                    setState(() {
                      busy = false;
                      if (r != null) {
                        rx = r as Map<String, dynamic>;
                        key = Api.newKey();
                        qty.clear();
                      }
                    });
                  },
          ),
        ],
      ]),
    );
  }
}
