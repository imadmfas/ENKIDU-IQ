import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

/// Shared executive board for the two partners (contract arts. 5, 7, 9).
/// Shows money only — never patient information.
class FinanceWorkspace extends StatelessWidget {
  const FinanceWorkspace({super.key});
  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: Column(children: [
        TabBar(isScrollable: true, tabs: [
          Tab(text: tr(context, 'الملخص', 'Overview')),
          Tab(text: tr(context, 'قرارات مشتركة', 'Joint decisions')),
          Tab(text: tr(context, 'السجل المالي', 'Ledger')),
          Tab(text: tr(context, 'التسويات الشهرية', 'Settlements')),
        ]),
        const Expanded(child: TabBarView(children: [_Overview(), _Governance(), _Ledger(), _Settlements()])),
      ]),
    );
  }
}

const _kindLabels = <String, List<String>>{
  'REVENUE_SUBSCRIPTION': ['اشتراكات', 'Subscriptions'],
  'REVENUE_CONSULTATION_COMMISSION': ['عمولات استشارات', 'Consultation commissions'],
  'REVENUE_ADVERTISING': ['إعلانات', 'Advertising'],
  'REVENUE_PARTNERSHIP': ['شراكات تجارية', 'Partnerships'],
  'EXPENSE_MARKETING': ['ترويج وإعلان', 'Marketing'],
  'EXPENSE_HOSTING': ['استضافة وتجديد', 'Hosting'],
  'EXPENSE_EXTERNAL_SERVICE': ['خدمات خارجية', 'External services'],
  'EXPENSE_OPERATING': ['مصروفات تشغيلية', 'Operating'],
  'REFUND': ['مبالغ مستردة', 'Refunds'],
};
String _kind(BuildContext c, String k) => _kindLabels[k] == null ? k : tr(c, _kindLabels[k]![0], _kindLabels[k]![1]);

class _Overview extends StatelessWidget {
  const _Overview();
  @override
  Widget build(BuildContext context) {
    return Loader<Map<String, dynamic>>(
      load: () async => await apiOf(context).get('/finance/dashboard') as Map<String, dynamic>,
      builder: (context, d, reload) {
        final policy = d['policy'] as Map<String, dynamic>?;
        final totals = d['totals'] as Map<String, dynamic>;
        final rows = (d['byPeriod'] as List).cast<Map<String, dynamic>>();
        final periods = rows.map((r) => r['period'] as String).toSet().toList()..sort((a, b) => b.compareTo(a));
        return PageBody(onRefresh: reload, children: [
          if (policy != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(tr(context, 'سياسة التوزيع النافذة (الإصدار ${policy['version']})', 'Active distribution policy (v${policy['version']})'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(child: _Big(label: tr(context, 'الطرف الأول', 'First party'), value: '${(policy['firstPartyBps'] as int) / 100}%')),
                    Expanded(child: _Big(label: tr(context, 'الطرف الثاني', 'Second party'), value: '${(policy['secondPartyBps'] as int) / 100}%')),
                    Expanded(child: _Big(label: tr(context, 'نسبة استرداد الاستثمار', 'Investment recovery'), value: '${(policy['recoveryBps'] as int) / 100}%')),
                  ]),
                  const SizedBox(height: 10),
                  LinearProgressIndicator(
                    value: (int.parse('${policy['investmentPrincipalIqd']}') == 0) ? 0 : int.parse('${totals['recoveredIqd']}') / int.parse('${policy['investmentPrincipalIqd']}'),
                    minHeight: 8,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  const SizedBox(height: 6),
                  Text(tr(context, 'المسترد ${fmtIqd(totals['recoveredIqd'])} من ${fmtIqd(policy['investmentPrincipalIqd'])}', 'Recovered ${fmtIqd(totals['recoveredIqd'])} of ${fmtIqd(policy['investmentPrincipalIqd'])}')),
                  if (policy['recoveryBps'] == 0) Text(tr(context, 'نسبة الاستقطاع لاسترداد الاستثمار لم يُتفق عليها بعد (المادة 4/3)؛ تُحدَّد بقرار مشترك.', 'Recovery rate not yet agreed (art. 4/3); set it by joint decision.'), style: const TextStyle(color: EnkColors.warning)),
                ]),
              ),
            ),
          Wrap(spacing: 12, runSpacing: 12, children: [
            _Pill(icon: Icons.how_to_vote_outlined, label: tr(context, 'قرارات بانتظار الموافقة', 'Pending decisions'), value: '${d['pendingGovernance']}'),
            _Pill(icon: Icons.receipt_long_outlined, label: tr(context, 'دفعات بانتظار المراجعة', 'Payments to review'), value: '${d['pendingPayments']}'),
            _Pill(icon: Icons.person_outline, label: tr(context, 'ما وُزّع للطرف الأول', 'Paid to first party'), value: fmtIqd(totals['paidFirstPartyIqd'])),
            _Pill(icon: Icons.person_outline, label: tr(context, 'ما وُزّع للطرف الثاني', 'Paid to second party'), value: fmtIqd(totals['paidSecondPartyIqd'])),
          ]),
          for (final p in periods)
            Section(
              title: p,
              child: Column(children: [
                for (final r in rows.where((r) => r['period'] == p))
                  Row(children: [Expanded(child: Text(_kind(context, r['kind'] as String))), Text(fmtIqd(r['amountIqd']), style: TextStyle(color: '${r['amountIqd']}'.startsWith('-') ? EnkColors.danger : EnkColors.success, fontWeight: FontWeight.w600))]),
              ]),
            ),
        ]);
      },
    );
  }
}

class _Big extends StatelessWidget {
  const _Big({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Column(children: [Text(value, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)), Text(label, textAlign: TextAlign.center)]);
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label, required this.value});
  final IconData icon;
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => SizedBox(width: 210, child: Card(child: ListTile(leading: Icon(icon), title: Text(value, style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text(label))));
}

class _Governance extends StatefulWidget {
  const _Governance();
  @override
  State<_Governance> createState() => _GovernanceState();
}

class _GovernanceState extends State<_Governance> {
  Key k = UniqueKey();
  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    final s = context.read<Session>();
    return Scaffold(
      floatingActionButton: s.isPartner ? FloatingActionButton.extended(onPressed: _propose, icon: const Icon(Icons.add), label: Text(tr(context, 'اقتراح قرار', 'Propose'))) : null,
      body: Loader<List<dynamic>>(
        key: k,
        load: () async => await api.get('/governance') as List,
        empty: EmptyState(icon: Icons.handshake_outlined, title: tr(context, 'لا قرارات بعد', 'No decisions yet'), body: tr(context, 'المصروفات وتغيير النسب والأسعار وحقوق الشريكين لا تنفذ إلا بموافقة الطرفين.', 'Expenses, split, pricing and partner rights take effect only with both partners’ approval.')),
        builder: (context, list, reload) => PageBody(onRefresh: reload, children: [
          for (final g in list.cast<Map<String, dynamic>>())
            Card(
              child: ListTile(
                title: Text('${g['title']}'),
                subtitle: Text('${g['type']} · ${fmtDate(context, g['createdAt'])} · ${tr(context, 'موافقات', 'approvals')}: ${(g['approvals'] as List).length}/2${g['rejectReason'] != null ? '\n${g['rejectReason']}' : ''}'),
                trailing: g['status'] == 'PENDING' && s.isPartner && !(g['approvals'] as List).contains(s.me!['id'])
                    ? Wrap(spacing: 4, children: [
                        IconButton(icon: const Icon(Icons.close, color: EnkColors.danger), onPressed: () async {
                          final r = await promptText(context, tr(context, 'سبب الرفض', 'Reason'), minLength: 3);
                          if (r == null || !context.mounted) return;
                          await guard(context, () => api.post('/governance/${g['id']}/reject', {'reason': r}));
                          setState(() => k = UniqueKey());
                        }),
                        IconButton(icon: const Icon(Icons.check, color: EnkColors.success), onPressed: () async {
                          if (!await confirm(context, tr(context, 'الموافقة على القرار؟', 'Approve?'), '${g['title']}\n${g['payload']}')) return;
                          if (!context.mounted) return;
                          await guard(context, () => api.post('/governance/${g['id']}/approve'), success: tr(context, 'سُجّلت موافقتك', 'Approval recorded'));
                          setState(() => k = UniqueKey());
                        }),
                      ])
                    : StatusChip(g['status'] as String),
              ),
            ),
        ]),
      ),
    );
  }

  Future<void> _propose() async {
    String type = 'EXPENSE';
    final title = TextEditingController();
    final amount = TextEditingController();
    final desc = TextEditingController();
    final first = TextEditingController(text: '70');
    final recovery = TextEditingController(text: '0');
    String expenseKind = 'EXPENSE_MARKETING';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(tr(context, 'اقتراح قرار مشترك', 'Propose a joint decision')),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                initialValue: type,
                items: [
                  DropdownMenuItem(value: 'EXPENSE', child: Text(tr(context, 'مصروف', 'Expense'))),
                  DropdownMenuItem(value: 'REVENUE_POLICY', child: Text(tr(context, 'نسب التوزيع والاسترداد', 'Split & recovery'))),
                ],
                onChanged: (v) => set(() => type = v!),
              ),
              const SizedBox(height: 10),
              TextField(controller: title, decoration: InputDecoration(labelText: tr(context, 'العنوان', 'Title'))),
              const SizedBox(height: 10),
              if (type == 'EXPENSE') ...[
                DropdownButtonFormField<String>(initialValue: expenseKind, items: [for (final k in ['EXPENSE_MARKETING', 'EXPENSE_HOSTING', 'EXPENSE_EXTERNAL_SERVICE', 'EXPENSE_OPERATING']) DropdownMenuItem(value: k, child: Text(_kind(context, k)))], onChanged: (v) => set(() => expenseKind = v!)),
                const SizedBox(height: 10),
                TextField(controller: amount, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'المبلغ (د.ع)', 'Amount (IQD)'))),
                const SizedBox(height: 10),
                TextField(controller: desc, decoration: InputDecoration(labelText: tr(context, 'الوصف', 'Description'))),
              ] else ...[
                TextField(controller: first, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'نسبة الطرف الأول %', 'First party %'))),
                const SizedBox(height: 10),
                TextField(controller: recovery, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'نسبة استقطاع الاسترداد من صافي الشهر %', 'Monthly recovery %'))),
              ],
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr(context, 'تراجع', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr(context, 'إرسال للشريك', 'Send to partner'))),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final now = baghdadNow();
    final next = DateTime(now.year, now.month + 1);
    final payload = type == 'EXPENSE'
        ? {'kind': expenseKind, 'amountIqd': int.tryParse(amount.text) ?? 0, 'description': desc.text.trim()}
        : {'firstPartyBps': ((double.tryParse(first.text) ?? 70) * 100).round(), 'recoveryBps': ((double.tryParse(recovery.text) ?? 0) * 100).round(), 'effectiveFrom': '${next.year}-${next.month.toString().padLeft(2, '0')}'};
    await guard(context, () => apiOf(context).post('/governance', {'type': type, 'title': title.text.trim(), 'payload': payload}), success: tr(context, 'أُرسل للشريك للموافقة', 'Sent for approval'));
    setState(() => k = UniqueKey());
  }
}

class _Ledger extends StatelessWidget {
  const _Ledger();
  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Loader<List<dynamic>>(
      load: () async => [await api.get('/finance/ledger'), await api.get('/finance/ledger/verify')],
      builder: (context, d, reload) {
        final rows = (d[0] as List).cast<Map<String, dynamic>>().reversed.toList();
        final ok = (d[1] as Map)['ok'] == true;
        return PageBody(onRefresh: reload, children: [
          Card(
            child: ListTile(
              leading: Icon(ok ? Icons.verified : Icons.gpp_bad, color: ok ? EnkColors.success : EnkColors.danger),
              title: Text(ok ? tr(context, 'السجل المالي سليم ولم يُعدَّل', 'Ledger chain intact') : tr(context, 'تنبيه: سلسلة السجل غير متطابقة', 'Warning: ledger chain mismatch')),
              subtitle: Text(tr(context, 'كل قيد مرتبط ببصمة القيد السابق، ولا يمكن حذف قيد أو تعديله.', 'Each entry is chained to the previous one; entries cannot be edited or deleted.')),
            ),
          ),
          for (final r in rows)
            Card(
              child: ListTile(
                title: Text('${r['description']}'),
                subtitle: Text('#${r['id']} · ${_kind(context, r['kind'] as String)} · ${fmtDate(context, r['occurredAt'])}'),
                trailing: Text(fmtIqd(r['amountIqd']), style: TextStyle(fontWeight: FontWeight.w700, color: '${r['amountIqd']}'.startsWith('-') ? EnkColors.danger : EnkColors.success)),
              ),
            ),
        ]);
      },
    );
  }
}

class _Settlements extends StatefulWidget {
  const _Settlements();
  @override
  State<_Settlements> createState() => _SettlementsState();
}

class _SettlementsState extends State<_Settlements> {
  Key k = UniqueKey();
  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.calculate_outlined),
        label: Text(tr(context, 'تسوية شهر', 'Settle a month')),
        onPressed: () async {
          final now = baghdadNow();
          final prev = DateTime(now.year, now.month - 1);
          final p = '${prev.year}-${prev.month.toString().padLeft(2, '0')}';
          if (!await confirm(context, tr(context, 'تسوية شهر $p؟', 'Settle $p?'), tr(context, 'تُحسب التسوية من السجل المالي وتُجمَّد ولا تُعدَّل.', 'Computed from the ledger and frozen permanently.'))) return;
          if (!context.mounted) return;
          await guard(context, () => api.post('/finance/settlements', {'period': p}), success: tr(context, 'صدرت التسوية', 'Settlement issued'));
          setState(() => k = UniqueKey());
        },
      ),
      body: Loader<List<dynamic>>(
        key: k,
        load: () async => await api.get('/finance/settlements') as List,
        empty: EmptyState(icon: Icons.calculate_outlined, title: tr(context, 'لا تسويات بعد', 'No settlements yet')),
        builder: (context, list, reload) => PageBody(onRefresh: reload, children: [
          for (final s in list.cast<Map<String, dynamic>>())
            Section(
              title: '${s['period']}',
              child: Column(children: [
                KeyValue(tr(context, 'الإيرادات', 'Revenue'), fmtIqd(s['revenueIqd'])),
                KeyValue(tr(context, 'المستقطعات المعتمدة', 'Approved deductions'), fmtIqd(s['deductionsIqd'])),
                KeyValue(tr(context, 'الصافي', 'Net'), fmtIqd(s['netIqd'])),
                KeyValue(tr(context, 'استرداد الاستثمار', 'Investment recovery'), fmtIqd(s['recoveryIqd'])),
                const Divider(),
                KeyValue(tr(context, 'الطرف الأول', 'First party'), fmtIqd(s['firstPartyIqd'])),
                KeyValue(tr(context, 'الطرف الثاني', 'Second party'), fmtIqd(s['secondPartyIqd'])),
                KeyValue(tr(context, 'بصمة التسوية', 'Fingerprint'), '${(s['hash'] as String).substring(0, 16)}…'),
              ]),
            ),
        ]),
      ),
    );
  }
}
