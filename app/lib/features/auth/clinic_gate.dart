import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/api.dart';
import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/tooth_icon.dart';
import '../../core/ui.dart';

/// The clinic gate: one device, separate PINs for the doctor and the secretary.
/// What each sees after unlocking is decided by the server for that person's account.
class ClinicGate extends StatefulWidget {
  const ClinicGate({super.key});
  @override
  State<ClinicGate> createState() => _ClinicGateState();
}

class _ClinicGateState extends State<ClinicGate> {
  String? selected;
  final pin = TextEditingController();
  bool show = false, busy = false;
  String? error;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    final accounts = s.gateAccounts;
    selected ??= accounts.isNotEmpty ? (s.api.activeUserId != null && s.api.accounts.containsKey(s.api.activeUserId) ? s.api.activeUserId : accounts.first.key) : null;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 26, 20, 20),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(26),
                    gradient: const LinearGradient(colors: [EnkColors.lapis, EnkColors.teal], begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd),
                  ),
                  child: Column(children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(20)),
                      child: const Icon(Icons.shield_moon_rounded, color: Colors.white, size: 40),
                    ),
                    const SizedBox(height: 12),
                    Text(tr(context, 'بوابة العيادة', 'Clinic gate'), style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(tr(context, 'العيادة مقفلة لحماية خصوصية المرضى والبيانات الطبية والمالية', 'Locked to protect patients, records and finances'), textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
                  ]),
                ),
                const SizedBox(height: 18),
                Text(tr(context, 'اختر صفتك للدخول', 'Who is signing in?'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                const SizedBox(height: 10),
                if (accounts.isEmpty)
                  Text(tr(context, 'لا حسابات محفوظة على هذا الجهاز.', 'No accounts on this device.'))
                else
                  Row(children: [
                    for (final a in accounts) ...[
                      Expanded(child: _RoleCard(id: a.key, account: a.value, selected: selected == a.key, onTap: () => setState(() {
                            selected = a.key;
                            error = null;
                            pin.clear();
                          }))),
                      if (a != accounts.last) const SizedBox(width: 10),
                    ],
                  ]),
                const SizedBox(height: 18),
                TextField(
                  controller: pin,
                  obscureText: !show,
                  keyboardType: TextInputType.number,
                  maxLength: 8,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 22, letterSpacing: 8, fontWeight: FontWeight.w700),
                  onSubmitted: (_) => _unlock(s),
                  decoration: InputDecoration(
                    labelText: tr(context, 'الرمز السري (PIN)', 'PIN'),
                    counterText: '',
                    errorText: error,
                    prefixIcon: const Icon(Icons.lock_outline),
                    suffixIcon: IconButton(icon: Icon(show ? Icons.visibility_off : Icons.visibility), onPressed: () => setState(() => show = !show)),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                  onPressed: busy || selected == null ? null : () => _unlock(s),
                  icon: busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.lock_open_rounded),
                  label: Text(tr(context, 'فتح قفل العيادة والدخول', 'Unlock and enter')),
                ),
                const SizedBox(height: 14),
                if (s.demoMode)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: EnkColors.gold.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(14), border: Border.all(color: EnkColors.gold.withValues(alpha: 0.35))),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(tr(context, 'رموز التجربة', 'Trial PINs'), style: const TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text(tr(context, 'الطبيب: 1234 — الاستقبال والسكرتير: 0000', 'Doctor: 1234 — Reception: 0000')),
                      Text(tr(context, 'في الاستعمال الفعلي يضع كل شخص رمزه، ويغيّره الطبيب من «الإعدادات».', 'In real use each person sets their own PIN.'), style: Theme.of(context).textTheme.bodySmall),
                    ]),
                  ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: EnkColors.teal.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(14)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _point(Icons.medical_information_outlined, tr(context, 'الطبيب: الملفات والتشخيص والوصفات والحسابات.', 'Doctor: records, diagnoses, prescriptions and accounts.')),
                    _point(Icons.event_available_outlined, tr(context, 'الاستقبال: الحجوزات والطابور وإضافة المراجعين فقط، بلا ملفات طبية ولا أرقام مالية.', 'Reception: bookings and the queue only — no records, no money figures.')),
                    _point(Icons.timer_outlined, tr(context, 'تُقفل العيادة تلقائيًّا بعد مدة من عدم الاستعمال.', 'Locks itself after inactivity.')),
                  ]),
                ),
                const SizedBox(height: 10),
                Wrap(alignment: WrapAlignment.center, spacing: 6, children: [
                  if (!s.demoMode) TextButton.icon(icon: const Icon(Icons.person_add_alt), label: Text(tr(context, 'إضافة حساب لهذا الجهاز', 'Add an account to this device')), onPressed: s.startAddAccount),
                  if (s.demoMode) TextButton.icon(icon: const Icon(Icons.home_outlined), label: Text(tr(context, 'العودة إلى صفحة التجربة', 'Back to the trial page')), onPressed: s.leaveDemoClinic),
                  TextButton.icon(icon: const Icon(Icons.translate), label: Text(s.locale.languageCode == 'ar' ? 'English' : 'العربية'), onPressed: s.toggleLocale),
                ]),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _point(IconData i, String t) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(i, size: 18, color: EnkColors.teal), const SizedBox(width: 8), Expanded(child: Text(t, style: const TextStyle(fontSize: 12.5)))]),
      );

  Future<void> _unlock(Session s) async {
    if (selected == null || pin.text.length < 4) {
      setState(() => error = tr(context, 'أدخل الرمز (4 أرقام أو أكثر)', 'Enter your PIN'));
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await s.unlock(selected!, pin.text);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        pin.clear();
        error = switch (e.code) {
          'PIN_WRONG' => (e.details['remaining'] as int?) != null && (e.details['remaining'] as int) > 0
              ? tr(context, 'رمز غير صحيح — بقيت ${e.details['remaining']} محاولات', 'Wrong PIN — ${e.details['remaining']} tries left')
              : tr(context, 'رمز غير صحيح — أُقفل الحساب 15 دقيقة', 'Wrong PIN — locked for 15 minutes'),
          'PIN_LOCKED' => tr(context, 'أُقفل الدخول مؤقتًا بعد محاولات خاطئة. حاول بعد 15 دقيقة.', 'Temporarily locked after wrong tries.'),
          'SESSION_INVALID' => tr(context, 'انتهت جلسة هذا الحساب على الجهاز؛ سجّل الدخول برقم الهاتف من جديد.', 'This account must sign in again.'),
          _ => errorText(context, e),
        };
      });
      if (e.code == 'SESSION_INVALID') await s.forgetDeviceAccount(selected!);
      return;
    } catch (e) {
      if (mounted) setState(() => error = errorText(context, e));
    }
    if (mounted) setState(() => busy = false);
  }
}

class _RoleCard extends StatelessWidget {
  const _RoleCard({required this.id, required this.account, required this.selected, required this.onTap});
  final String id;
  final Map<String, dynamic> account;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final kind = account['kind'] as String?;
    final secretary = kind == 'secretary';
    final color = secretary ? EnkColors.lapis : EnkColors.teal;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.08) : Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: selected ? color : Theme.of(context).dividerColor, width: selected ? 2 : 1),
        ),
        child: Column(children: [
          CircleAvatar(
            radius: 24,
            backgroundColor: color.withValues(alpha: 0.12),
            child: kind == 'dentist' ? ToothIcon(size: 26, color: color) : Icon(secretary ? Icons.support_agent_rounded : Icons.medical_services_rounded, color: color),
          ),
          const SizedBox(height: 8),
          Text(
            secretary ? tr(context, 'الاستقبال والسكرتير', 'Reception') : (kind == 'dentist' ? tr(context, 'طبيب الأسنان (المدير)', 'Dentist (owner)') : tr(context, 'الطبيب (المدير)', 'Doctor (owner)')),
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          Text('${account['name']}', textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
          const SizedBox(height: 4),
          Text(secretary ? tr(context, 'حجوزات وطابور فقط', 'Bookings & queue') : tr(context, 'صلاحيات كاملة', 'Full access'), style: TextStyle(fontSize: 11.5, color: color, fontWeight: FontWeight.w600)),
        ]),
      ),
    );
  }
}
