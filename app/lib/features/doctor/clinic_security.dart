import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../auth/devices.dart';

/// Security & privacy for the clinic: the doctor's PIN, auto-lock, the secretary's PIN,
/// what reception may see, and who opened the clinic.
class ClinicSecuritySection extends StatefulWidget {
  const ClinicSecuritySection({super.key, required this.shareReason, required this.onChanged});
  final bool shareReason;
  final VoidCallback onChanged;
  @override
  State<ClinicSecuritySection> createState() => _ClinicSecuritySectionState();
}

class _ClinicSecuritySectionState extends State<ClinicSecuritySection> {
  Key k = UniqueKey();

  static const actions = {
    'PIN_UNLOCK': ['فتح العيادة', 'Unlocked'],
    'PIN_FAILED': ['محاولة برمز خاطئ', 'Wrong PIN'],
    'PIN_LOCKOUT': ['إيقاف مؤقت بعد محاولات خاطئة', 'Locked out'],
    'SESSION_LOCK': ['قفل العيادة', 'Locked'],
    'PIN_SET': ['تغيير الرمز', 'PIN changed'],
    'STAFF_PIN_SET': ['تعيين رمز موظف', 'Staff PIN set'],
    'LOGIN': ['تسجيل دخول برقم الهاتف', 'Phone sign-in'],
    'DEMO_LOGIN': ['دخول تجريبي', 'Trial sign-in'],
  };

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    final org = s.orgsWithRoles(['ORG_OWNER']).where((o) => o['type'] == 'CLINIC' || o['type'] == 'HOSPITAL').firstOrNull;
    return Section(
      title: tr(context, 'الأمان والخصوصية', 'Security & privacy'),
      trailing: const Icon(Icons.shield_outlined, color: EnkColors.teal),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.phonelink_lock_rounded, color: EnkColors.teal),
          title: Text(tr(context, 'أجهزتي — ضياع الهاتف أو سرقته', 'My devices — lost phone')),
          subtitle: Text(tr(context, 'إخراج الجهاز المفقود عن بُعد واسترجاع العيادة على جهاز جديد', 'Remote sign-out and recovery on a new device')),
          trailing: const Icon(Icons.chevron_left_rounded),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DevicesScreen())),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(s.pinSet ? Icons.lock_rounded : Icons.lock_open_rounded, color: s.pinSet ? EnkColors.success : EnkColors.warning),
          title: Text(tr(context, 'رمز الطبيب (PIN)', 'Doctor PIN')),
          subtitle: Text(s.pinSet ? tr(context, 'مفعّل — لا تُفتح العيادة على هذا الجهاز إلا به', 'On — the clinic opens only with it') : tr(context, 'غير مفعّل — فعّله ليُقفل ملف المرضى والحسابات عن غيرك', 'Off — turn it on to keep records and money private')),
          trailing: FilledButton.tonal(onPressed: () => _setMyPin(s), child: Text(s.pinSet ? tr(context, 'تغيير', 'Change') : tr(context, 'تفعيل', 'Turn on'))),
        ),
        if (s.pinSet)
          DropdownButtonFormField<int>(
            initialValue: s.autoLockMinutes,
            decoration: InputDecoration(labelText: tr(context, 'القفل التلقائي عند عدم النشاط', 'Auto-lock when idle'), prefixIcon: const Icon(Icons.timer_outlined)),
            items: [
              for (final m in [1, 2, 5, 10, 30]) DropdownMenuItem(value: m, child: Text(tr(context, 'بعد $m دقائق', 'After $m min'))),
              DropdownMenuItem(value: 0, child: Text(tr(context, 'بلا قفل تلقائي', 'Never'))),
            ],
            onChanged: (v) => s.setAutoLock(v ?? 5),
          ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr(context, 'إظهار سبب الزيارة للاستقبال', 'Show visit reasons to reception')),
          subtitle: Text(tr(context, 'الأفضل إيقافه لعيادات الطب النفسي والعقم والنسائية والجراحة.', 'Best off for psychiatry, fertility, gynaecology and surgery.')),
          value: widget.shareReason,
          onChanged: (v) async {
            await guard(context, () => apiOf(context).put('/doctors/me/settings', {'shareReasonWithStaff': v}));
            widget.onChanged();
          },
        ),
        if (org != null) ...[
          const Divider(height: 26),
          Text(tr(context, 'حسابات الاستقبال والسكرتير', 'Reception accounts'), style: const TextStyle(fontWeight: FontWeight.w700)),
          Text(tr(context, 'لكل سكرتير حسابه ورمزه. يرى الحجوزات والطابور فقط، ولا يرى الملفات الطبية ولا التشخيص ولا الإيرادات. أضف السكرتير من «منشأتي» ثم عيّن رمزه هنا.', 'Each secretary has their own account and PIN, and sees bookings and the queue only.'), style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 6),
          Loader<List<dynamic>>(
            key: k,
            load: () async => await apiOf(context).get('/orgs/${org['id']}/staff') as List,
            builder: (context, staff, reload) {
              final desk = staff.cast<Map<String, dynamic>>().where((m) => (m['roles'] as List).any((r) => r == 'RECEPTIONIST' || r == 'NURSE')).toList();
              if (desk.isEmpty) return Text(tr(context, 'لا يوجد سكرتير مضاف بعد.', 'No reception staff yet.'));
              return Column(children: [
                for (final m in desk)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const CircleAvatar(child: Icon(Icons.support_agent_rounded)),
                    title: Text('${m['fullNameAr']}'),
                    subtitle: Text(m['pinSet'] == true ? tr(context, 'له رمز دخول', 'PIN set') : tr(context, 'لم يُعيَّن رمزه بعد', 'No PIN yet')),
                    trailing: OutlinedButton(onPressed: () => _setStaffPin(org['id'] as String, m), child: Text(m['pinSet'] == true ? tr(context, 'إعادة تعيين', 'Reset') : tr(context, 'تعيين رمز', 'Set PIN'))),
                  ),
              ]);
            },
          ),
          const Divider(height: 26),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            leading: const Icon(Icons.history_rounded),
            title: Text(tr(context, 'سجل الدخول والخصوصية', 'Access log')),
            subtitle: Text(tr(context, 'من فتح العيادة ومتى، والمحاولات الخاطئة', 'Who opened the clinic, when, and failed tries')),
            children: [
              Loader<List<dynamic>>(
                load: () async => await apiOf(context).get('/orgs/${org['id']}/security-log') as List,
                builder: (context, log, _) => Column(children: [
                  for (final e in log.cast<Map<String, dynamic>>().take(30))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        (e['action'] as String).contains('FAIL') || e['action'] == 'PIN_LOCKOUT' ? Icons.warning_amber_rounded : Icons.check_circle_outline,
                        color: (e['action'] as String).contains('FAIL') || e['action'] == 'PIN_LOCKOUT' ? EnkColors.danger : EnkColors.success,
                        size: 20,
                      ),
                      title: Text('${tr(context, actions[e['action']]?[0] ?? '${e['action']}', actions[e['action']]?[1] ?? '${e['action']}')} — ${e['actorName'] ?? ''}'),
                      subtitle: Text(fmtDateTime(context, e['at'])),
                    ),
                ]),
              ),
            ],
          ),
        ],
      ]),
    );
  }

  Future<String?> _pinDialog({required String title, bool askCurrent = false, List<TextEditingController>? out}) async {
    final cur = TextEditingController(), a = TextEditingController(), b = TextEditingController();
    String? err;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(title),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            if (askCurrent) TextField(controller: cur, obscureText: true, keyboardType: TextInputType.number, maxLength: 8, decoration: InputDecoration(labelText: tr(context, 'الرمز الحالي', 'Current PIN'), counterText: '')),
            TextField(controller: a, obscureText: true, keyboardType: TextInputType.number, maxLength: 8, decoration: InputDecoration(labelText: tr(context, 'الرمز الجديد (4–8 أرقام)', 'New PIN (4–8 digits)'), counterText: '')),
            TextField(controller: b, obscureText: true, keyboardType: TextInputType.number, maxLength: 8, decoration: InputDecoration(labelText: tr(context, 'أعد كتابة الرمز', 'Repeat PIN'), counterText: '', errorText: err)),
            Text(tr(context, 'تجنّب الرموز السهلة مثل 1234 و0000.', 'Avoid easy PINs like 1234.'), style: Theme.of(context).textTheme.bodySmall),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr(context, 'تراجع', 'Cancel'))),
            FilledButton(
              onPressed: () {
                if (!RegExp(r'^\d{4,8}$').hasMatch(a.text) || a.text != b.text) {
                  set(() => err = tr(context, 'الرمزان غير متطابقين أو قصيران', 'PINs differ or too short'));
                  return;
                }
                Navigator.pop(c, true);
              },
              child: Text(tr(context, 'حفظ', 'Save')),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return null;
    out?.add(cur);
    return a.text;
  }

  Future<void> _setMyPin(Session s) async {
    final holder = <TextEditingController>[];
    final pin = await _pinDialog(title: tr(context, 'رمز الطبيب', 'Doctor PIN'), askCurrent: s.pinSet, out: holder);
    if (pin == null || !mounted) return;
    final r = await guard(
      context,
      () => apiOf(context).post('/auth/pin', {'pin': pin, if (s.pinSet) 'currentPin': holder.first.text}),
      success: tr(context, 'حُفظ الرمز. استعمله لفتح العيادة.', 'PIN saved'),
    );
    if (r != null) await s.refreshMe();
  }

  Future<void> _setStaffPin(String orgId, Map<String, dynamic> m) async {
    final pin = await _pinDialog(title: tr(context, 'رمز ${m['fullNameAr']}', 'PIN for ${m['fullNameAr']}'));
    if (pin == null || !mounted) return;
    await guard(context, () => apiOf(context).put('/orgs/$orgId/staff/${m['userId']}/pin', {'pin': pin}), success: tr(context, 'عُيّن الرمز؛ سيُطلب منه عند الدخول.', 'PIN set'));
    setState(() => k = UniqueKey());
  }
}
