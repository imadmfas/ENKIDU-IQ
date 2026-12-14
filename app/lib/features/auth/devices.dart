import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

/// A readable name for this device, shown in "My devices".
String deviceLabel() {
  if (kIsWeb) return 'متصفح الويب';
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => 'هاتف Android',
    TargetPlatform.iOS => 'iPhone',
    TargetPlatform.windows => 'حاسبة Windows',
    TargetPlatform.macOS => 'Mac',
    TargetPlatform.linux => 'حاسبة Linux',
    _ => 'جهاز',
  };
}

/// Signed-in devices, remote sign-out, and what to do when a phone is lost or stolen.
class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key});
  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  Key k = UniqueKey();

  @override
  Widget build(BuildContext context) {
    final api = context.read<Session>().api;
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'أجهزتي والأمان', 'My devices & security'))),
      body: Loader<List>(
        key: k,
        load: () async => await api.get('/auth/sessions') as List,
        builder: (context, list, reload) {
          final sessions = list.cast<Map<String, dynamic>>();
          final others = sessions.where((x) => x['current'] != true).length;
          return PageBody(maxWidth: 640, onRefresh: reload, children: [
            Card(
              color: EnkColors.danger.withValues(alpha: 0.05),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    const Icon(Icons.phonelink_erase_rounded, color: EnkColors.danger),
                    const SizedBox(width: 8),
                    Expanded(child: Text(tr(context, 'ضاع هاتفك أو سُرق أو تعطلت الحاسبة؟', 'Lost or stolen device?'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
                  ]),
                  const SizedBox(height: 10),
                  for (final (i, t) in [
                    tr(context, 'بيانات المرضى والعيادة محفوظة على خادم المنصة، لا على الجهاز، فلا يضيع منها شيء.', 'Patient and clinic data live on the server, not the device — nothing is lost.'),
                    tr(context, 'ادخل من أي جهاز جديد برقم هاتفك ورمز واتساب، ثم برمز الطبيب (PIN)، فتظهر عيادتك كاملة كما تركتها.', 'Sign in on any new device with your number + WhatsApp code, then your PIN — everything is there.'),
                    tr(context, 'من هذه الشاشة اضغط «إخراج كل الأجهزة الأخرى»، فيُقفل الجهاز المفقود فورًا وتُمسح بياناته المحفوظة عليه عند أول اتصال.', 'Tap “Sign out all other devices”: the lost device is cut off and its local copy is wiped when it next connects.'),
                    tr(context, 'إن ضاعت الشريحة مع الهاتف: اطلب من مزوّد الخدمة إصدار بديل بالرقم نفسه، أو تواصل مع إدارة المنصة لتُخرج كل الأجهزة بعد التحقق من هويتك.', 'If the SIM was lost too: get a replacement SIM, or ask the platform to sign everything out after verifying you.'),
                  ].indexed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        CircleAvatar(radius: 11, backgroundColor: EnkColors.teal, child: Text('${i + 1}', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700))),
                        const SizedBox(width: 10),
                        Expanded(child: Text(t, style: const TextStyle(height: 1.5))),
                      ]),
                    ),
                  const SizedBox(height: 4),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: EnkColors.danger, minimumSize: const Size.fromHeight(48)),
                    icon: const Icon(Icons.logout_rounded),
                    label: Text(tr(context, 'إخراج كل الأجهزة الأخرى ($others)', 'Sign out all other devices ($others)')),
                    onPressed: others == 0
                        ? null
                        : () async {
                            final ok = await showDialog<bool>(
                              context: context,
                              builder: (c) => AlertDialog(
                                title: Text(tr(c, 'إخراج $others جهاز؟', 'Sign out $others devices?')),
                                content: Text(tr(c, 'يبقى هذا الجهاز وحده مفتوحًا. أي جهاز آخر يحتاج دخولًا جديدًا برمز واتساب.', 'Only this device stays signed in.')),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr(c, 'تراجع', 'Cancel'))),
                                  FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr(c, 'إخراج', 'Sign out'))),
                                ],
                              ),
                            );
                            if (ok != true || !context.mounted) return;
                            await guard(context, () => api.post('/auth/sessions/revoke-others'), success: tr(context, 'أُخرجت الأجهزة الأخرى', 'Other devices signed out'));
                            await reload();
                          },
                  ),
                ]),
              ),
            ),
            Section(
              title: tr(context, 'الأجهزة المسجّل دخولها', 'Signed-in devices'),
              child: Column(children: [
                for (final x in sessions)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(_icon('${x['deviceLabel'] ?? ''}'), color: x['current'] == true ? EnkColors.teal : null),
                    title: Text('${x['deviceLabel'] ?? tr(context, 'جهاز', 'Device')}${x['current'] == true ? tr(context, ' — هذا الجهاز', ' — this device') : ''}'),
                    subtitle: Text(tr(context, 'آخر استخدام ${fmtDateTime(context, x['lastUsedAt'])} · منذ ${fmtDate(context, x['createdAt'])}', 'Last used ${fmtDateTime(context, x['lastUsedAt'])}')),
                    trailing: x['current'] == true
                        ? null
                        : IconButton(
                            tooltip: tr(context, 'إخراج هذا الجهاز', 'Sign out this device'),
                            icon: const Icon(Icons.close_rounded, color: EnkColors.danger),
                            onPressed: () async {
                              await guard(context, () => api.delete('/auth/sessions/${x['id']}'), success: tr(context, 'أُخرج الجهاز', 'Signed out'));
                              await reload();
                            },
                          ),
                  ),
              ]),
            ),
            Card(
              child: ListTile(
                leading: const Icon(Icons.cloud_done_rounded, color: EnkColors.success),
                title: Text(tr(context, 'أين تُحفظ بياناتي؟', 'Where is my data?')),
                subtitle: Text(tr(context, 'على خادم المنصة بتشفير للحقول الحساسة وسجل تدقيق لا يُعدَّل. الجهاز يحتفظ بنسخة مؤقتة مشفّرة للعمل دون إنترنت فقط.', 'On the server, with field encryption and a tamper-proof audit log. Devices keep only an encrypted offline copy.')),
              ),
            ),
          ]);
        },
      ),
    );
  }

  IconData _icon(String label) {
    if (label.contains('Windows') || label.contains('حاسبة') || label.contains('Mac')) return Icons.computer_rounded;
    if (label.contains('متصفح')) return Icons.language_rounded;
    return Icons.smartphone_rounded;
  }
}
