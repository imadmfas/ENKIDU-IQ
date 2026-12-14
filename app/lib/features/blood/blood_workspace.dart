import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData, rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';

import '../../core/api.dart';
import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

/// Soft rose instead of alarm red: calmer on the eyes and less distressing for patients.
const bloodRed = Color(0xFFC9567F);
const bloodPink = Color(0xFFFCE4EC);
const bloodInk = Color(0xFF8A2D52);
const bloodTypes = ['O-', 'O+', 'A-', 'A+', 'B-', 'B+', 'AB-', 'AB+'];
const receivesFrom = {
  'O-': ['O-'],
  'O+': ['O-', 'O+'],
  'A-': ['O-', 'A-'],
  'A+': ['O-', 'O+', 'A-', 'A+'],
  'B-': ['O-', 'B-'],
  'B+': ['O-', 'O+', 'B-', 'B+'],
  'AB-': ['O-', 'A-', 'B-', 'AB-'],
  'AB+': bloodTypes,
};
const urgencyLabels = {'CRITICAL': ['حرج جدًّا (إنقاذ حياة)', 'Critical'], 'URGENT': ['طارئ (خلال ساعات)', 'Urgent'], 'SCHEDULED': ['مجدول للعمليات', 'Scheduled']};
/// Keeps a blood type such as AB− readable inside Arabic text.
String bt(Object? t) => '\u2066$t\u2069';

Color urgencyColor(String u) => u == 'CRITICAL' ? bloodRed : (u == 'URGENT' ? const Color(0xFFE67E22) : EnkColors.lapis);

/// Blood bank network inside Enkidu: open to everyone, hospitals and banks launch calls,
/// compatible donors nearby are alerted, and stock per blood type is visible across Iraq.
class BloodWorkspace extends StatefulWidget {
  const BloodWorkspace({super.key});
  @override
  State<BloodWorkspace> createState() => _BloodWorkspaceState();
}

class _BloodWorkspaceState extends State<BloodWorkspace> {
  int tab = 0;
  List<Map<String, dynamic>> myOrgs = const [];

  @override
  void initState() {
    super.initState();
    apiOf(context).get('/blood/my-orgs').then((r) {
      if (mounted) setState(() => myOrgs = (r as List).cast<Map<String, dynamic>>().where((o) => o['status'] == 'VERIFIED').toList());
    }).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Column(children: [
          const _Ticker(),
          Expanded(
            child: IndexedStack(index: tab, children: [
              BloodCallsTab(myOrgs: myOrgs),
              const DonorCardTab(),
              BanksTab(myOrgs: myOrgs),
            ]),
          ),
        ]),
        bottomNavigationBar: NavigationBar(
          selectedIndex: tab,
          onDestinationSelected: (i) => setState(() => tab = i),
          destinations: [
            NavigationDestination(icon: const Icon(Icons.campaign_outlined), selectedIcon: const Icon(Icons.campaign_rounded, color: bloodRed), label: tr(context, 'النداءات', 'Calls')),
            NavigationDestination(icon: const Icon(Icons.badge_outlined), selectedIcon: const Icon(Icons.badge_rounded, color: bloodRed), label: tr(context, 'بطاقة المتبرع', 'Donor card')),
            NavigationDestination(icon: const Icon(Icons.local_hospital_outlined), selectedIcon: const Icon(Icons.local_hospital_rounded, color: bloodRed), label: tr(context, 'المصارف والتوافق', 'Banks')),
          ],
        ),
      );
}

/// Live emergency strip.
class _Ticker extends StatefulWidget {
  const _Ticker();
  @override
  State<_Ticker> createState() => _TickerState();
}

class _TickerState extends State<_Ticker> {
  List<Map<String, dynamic>> items = const [];
  int i = 0;
  Timer? t, poll;

  @override
  void initState() {
    super.initState();
    _load();
    t = Timer.periodic(const Duration(seconds: 4), (_) {
      if (mounted && items.isNotEmpty) setState(() => i = (i + 1) % items.length);
    });
    poll = Timer.periodic(const Duration(minutes: 1), (_) => _load());
  }

  Future<void> _load() async {
    try {
      final o = await apiOf(context).get('/blood/overview') as Map<String, dynamic>;
      if (mounted) setState(() => items = (o['ticker'] as List).cast<Map<String, dynamic>>());
    } catch (_) {}
  }

  @override
  void dispose() {
    t?.cancel();
    poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final it = items.isEmpty ? null : items[i % items.length];
    final text = it == null
        ? tr(context, 'لا نداءات طارئة الآن', 'No emergency calls right now')
        : '${it['urgency'] == 'CRITICAL' ? tr(context, 'حرج جدًّا', 'Critical') : tr(context, 'عاجل', 'Urgent')}: ${tr(context, 'مطلوب فصيلة', 'Needed')} ${bt(it['bloodType'])} — ${it['orgName'] ?? ''} (${it['city'] ?? it['governorate']}) — ${it['unitsSecured']}/${it['units']} ${tr(context, 'وحدات', 'units')}';
    return Container(
      color: bloodPink,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      child: Row(children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(color: bloodRed, borderRadius: BorderRadius.circular(20)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.circle, color: Colors.white, size: 8),
            const SizedBox(width: 4),
            Text(tr(context, 'نداءات مباشرة', 'Live'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 11.5)),
          ]),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 400),
            transitionBuilder: (c, a) => FadeTransition(opacity: a, child: SlideTransition(position: Tween(begin: const Offset(0, 0.6), end: Offset.zero).animate(a), child: c)),
            child: Text(text, key: ValueKey(text), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: bloodInk, fontWeight: FontWeight.w600, fontSize: 12.5)),
          ),
        ),
      ]),
    );
  }
}

// ─────────────────────────── Calls ───────────────────────────

class BloodCallsTab extends StatefulWidget {
  const BloodCallsTab({super.key, required this.myOrgs});
  final List<Map<String, dynamic>> myOrgs;
  @override
  State<BloodCallsTab> createState() => _BloodCallsTabState();
}

class _BloodCallsTabState extends State<BloodCallsTab> {
  String? type;
  String? gov;
  String? urgency;
  bool compatible = false;
  Key k = UniqueKey();

  void _reload() => setState(() => k = UniqueKey());

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Loader<List<dynamic>>(
      key: k,
      load: () async => [
        await api.get('/blood/overview'),
        await api.get('/blood/requests', query: {'bloodType': ?type, 'governorate': ?gov, 'urgency': ?urgency, if (compatible) 'compatible': '1'}),
      ],
      builder: (context, d, reload) {
        final o = d[0] as Map<String, dynamic>;
        final calls = (d[1] as List).cast<Map<String, dynamic>>();
        return PageBody(maxWidth: 1000, onRefresh: reload, children: [
          Row(children: [
            Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: bloodRed.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(14)), child: const Icon(Icons.bloodtype_rounded, color: bloodRed, size: 30)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr(context, 'بنك الدم', 'Blood bank'), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: bloodRed)),
                Text(tr(context, 'شبكة الإنقاذ ومصارف الدم العراقية', 'Iraq\'s rescue and blood bank network'), style: Theme.of(context).textTheme.bodySmall),
              ]),
            ),
          ]),
          LayoutBuilder(builder: (context, c) {
            final w = (c.maxWidth - 10) / 2;
            Widget tile(IconData icon, Color color, String label, String value, String sub) => SizedBox(
                  width: c.maxWidth > 700 ? (c.maxWidth - 30) / 4 : w,
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [Icon(icon, color: color, size: 20), const SizedBox(width: 6), Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)))]),
                        const SizedBox(height: 6),
                        Text(value, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: color)),
                        Text(sub, style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                      ]),
                    ),
                  ),
                );
            return Wrap(spacing: 10, runSpacing: 10, children: [
              tile(Icons.campaign_rounded, bloodRed, tr(context, 'نداءات الاستغاثة النشطة', 'Active calls'), '${o['openCalls']}', tr(context, '${o['criticalCalls']} حرج جدًّا', '${o['criticalCalls']} critical')),
              tile(Icons.water_drop_rounded, EnkColors.teal, tr(context, 'وحدات الدم المتوفرة', 'Units on shelves'), '${o['unitsAvailable']}', tr(context, 'في المصارف والمستشفيات المسجّلة', 'In registered banks')),
              tile(Icons.volunteer_activism_rounded, EnkColors.lapis, tr(context, 'متبرعون مؤهلون الآن', 'Eligible donors'), '${o['eligibleDonors']}', tr(context, 'أنهوا فترة الراحة ومتاحون', 'Rested and available')),
              tile(Icons.favorite_rounded, EnkColors.success, tr(context, 'تبرعات مكتملة', 'Completed donations'), '${o['donationsLast30Days']}', tr(context, 'خلال آخر 30 يومًا', 'Last 30 days')),
            ]);
          }),
          if (widget.myOrgs.isNotEmpty)
            Card(
              color: bloodRed.withValues(alpha: 0.05),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: bloodRed.withValues(alpha: 0.3))),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                leading: const CircleAvatar(backgroundColor: bloodRed, child: Icon(Icons.sensors_rounded, color: Colors.white)),
                title: Text(tr(context, 'إطلاق نداء استغاثة عاجل', 'Launch an emergency call'), style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(tr(context, 'يصل التنبيه فورًا للمتبرعين المتوافقين في المحافظة', 'Compatible donors in the governorate are alerted at once')),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => LaunchCallScreen(orgs: widget.myOrgs)));
                  if (ok == true) _reload();
                },
              ),
            ),
          Section(
            title: tr(context, 'نداءات التبرع العاجلة في مستشفيات العراق', 'Urgent donation calls'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(tr(context, 'مرتبة حسب الأولوية — تبرعك بوحدة واحدة قد ينقذ حياة ثلاثة أشخاص.', 'Sorted by priority.'), style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  Padding(padding: const EdgeInsetsDirectional.only(end: 6), child: ChoiceChip(label: Text(tr(context, 'الكل', 'All')), selected: type == null, onSelected: (_) => setState(() {
                        type = null;
                        k = UniqueKey();
                      }))),
                  for (final t in bloodTypes)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 6),
                      child: ChoiceChip(label: Text(t, textDirection: TextDirection.ltr), selected: type == t, onSelected: (_) => setState(() {
                            type = t;
                            k = UniqueKey();
                          })),
                    ),
                ]),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: DropdownButtonFormField<String?>(
                    initialValue: gov,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: tr(context, 'المحافظة', 'Governorate'), isDense: true),
                    items: [DropdownMenuItem(value: null, child: Text(tr(context, 'كل محافظات العراق', 'All'))), for (final g in governorates) DropdownMenuItem(value: g, child: Text(g))],
                    onChanged: (v) => setState(() {
                      gov = v;
                      k = UniqueKey();
                    }),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<String?>(
                    initialValue: urgency,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: tr(context, 'درجة الخطورة', 'Urgency'), isDense: true),
                    items: [DropdownMenuItem(value: null, child: Text(tr(context, 'جميع الدرجات', 'All'))), for (final e in urgencyLabels.entries) DropdownMenuItem(value: e.key, child: Text(tr(context, e.value[0], e.value[1]), overflow: TextOverflow.ellipsis))],
                    onChanged: (v) => setState(() {
                      urgency = v;
                      k = UniqueKey();
                    }),
                  ),
                ),
              ]),
              const SizedBox(height: 6),
              FilterChip(
                avatar: const Icon(Icons.auto_awesome, size: 16),
                label: Text(tr(context, 'المطابق لفصيلتي فقط', 'Matching my blood type')),
                selected: compatible,
                onSelected: (v) => setState(() {
                  compatible = v;
                  k = UniqueKey();
                }),
              ),
              const SizedBox(height: 8),
              if (calls.isEmpty) EmptyState(icon: Icons.check_circle_outline, title: tr(context, 'لا نداءات بهذه المواصفات الآن', 'No calls match')),
              for (final c in calls) CallCard(c: c, onChanged: _reload),
            ]),
          ),
        ]);
      },
    );
  }
}

String agoText(BuildContext context, String iso) {
  final m = DateTime.now().toUtc().difference(DateTime.parse(iso).toUtc()).inMinutes;
  if (m < 60) return tr(context, 'منذ $m دقيقة', '$m min ago');
  if (m < 1440) return tr(context, 'منذ ${m ~/ 60} ساعة', '${m ~/ 60} h ago');
  return tr(context, 'منذ ${m ~/ 1440} يوم', '${m ~/ 1440} d ago');
}

class CallCard extends StatelessWidget {
  const CallCard({super.key, required this.c, required this.onChanged});
  final Map<String, dynamic> c;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final u = c['urgency'] as String;
    final units = c['units'] as int, secured = c['unitsSecured'] as int;
    final pct = units == 0 ? 0.0 : (secured / units).clamp(0, 1).toDouble();
    final my = c['myPledge'] as Map<String, dynamic>?;
    final open = c['status'] == 'OPEN';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: urgencyColor(u).withValues(alpha: 0.35))),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 58,
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(color: bloodRed, borderRadius: BorderRadius.circular(14)),
              child: Column(children: [
                Text(tr(context, 'فصيلة', 'Type'), style: const TextStyle(color: Colors.white70, fontSize: 10.5)),
                Text('${c['bloodType']}', textDirection: TextDirection.ltr, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
              ]),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(spacing: 6, runSpacing: 4, children: [
                  _pill(tr(context, urgencyLabels[u]![0].split(' ').first == 'حرج' ? 'حرج جدًّا' : urgencyLabels[u]![0].split(' (').first, urgencyLabels[u]![1]), urgencyColor(u)),
                  if (c['compatibleWithMe'] == true) _pill(tr(context, 'متوافق معك ✓', 'Compatible ✓'), EnkColors.success),
                  if (!open) _pill(tr(context, c['status'] == 'FULFILLED' ? 'اكتمل' : 'مغلق', c['status'] == 'FULFILLED' ? 'Fulfilled' : 'Closed'), Colors.grey),
                ]),
                const SizedBox(height: 4),
                Text('${c['orgName'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                Text('📍 ${c['city'] ?? ''}، ${c['governorate']}${c['department'] != null ? ' · ${c['department']}' : ''}', style: const TextStyle(fontSize: 12.5)),
                if (c['note'] != null) Text('${c['note']}', style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                Text([agoText(context, c['createdAt'] as String), if (c['caseRef'] != null) '${c['caseRef']}'].join(' · '), style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ]),
            ),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            Text(tr(context, 'المطلوب: $units وحدات (تم تأمين $secured)', 'Needed: $units (secured $secured)'), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
            const Spacer(),
            Text(tr(context, '${c['responders']} مستجيب', '${c['responders']} responding'), style: const TextStyle(fontSize: 12)),
          ]),
          const SizedBox(height: 6),
          LinearProgressIndicator(value: pct, minHeight: 7, borderRadius: BorderRadius.circular(6), color: pct >= 1 ? EnkColors.success : bloodRed, backgroundColor: bloodRed.withValues(alpha: 0.1)),
          const SizedBox(height: 12),
          Row(children: [
            IconButton.outlined(
              tooltip: tr(context, 'نسخ النداء لمشاركته', 'Copy to share'),
              icon: const Icon(Icons.share_outlined),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: 'نداء تبرع بالدم — مطلوب فصيلة ${c['bloodType']} في ${c['orgName']} (${c['city']}، ${c['governorate']}). المطلوب $units وحدات. ساهم عبر تطبيق إنكيدو ← بنك الدم.'));
                toast(context, tr(context, 'نُسخ النداء؛ الصقه في واتساب أو فيسبوك', 'Copied'));
              },
            ),
            const SizedBox(width: 8),
            if (c['canManage'] == true)
              Expanded(
                child: FilledButton.tonalIcon(
                  icon: const Icon(Icons.groups_rounded),
                  label: Text(tr(context, 'المستجيبون وإدارة النداء', 'Responders & manage')),
                  onPressed: () async {
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => RespondersScreen(call: c)));
                    onChanged();
                  },
                ),
              )
            else if (my != null)
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: EnkColors.success, minimumSize: const Size(0, 48)),
                  icon: const Icon(Icons.confirmation_number_outlined),
                  label: Text(tr(context, 'تذكرتك ${my['passCode']}', 'Your ticket ${my['passCode']}')),
                  onPressed: () => showTicket(context, c, my, onChanged),
                ),
              )
            else if (open)
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: bloodRed, minimumSize: const Size(0, 48)),
                  icon: const Icon(Icons.volunteer_activism_rounded),
                  label: Text(tr(context, 'أنا جاهز للتبرع الآن', 'I can donate now')),
                  onPressed: () => _pledge(context),
                ),
              ),
          ]),
        ]),
      ),
    );
  }

  Widget _pill(String t, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
        child: Text(t, style: TextStyle(color: c, fontSize: 11.5, fontWeight: FontWeight.w700)),
      );

  Future<void> _pledge(BuildContext context) async {
    final ok = await showEligibilityCheck(context, title: tr(context, 'قبل أن تتوجه إلى المستشفى', 'Before you go'));
    if (!ok || !context.mounted) return;
    try {
      final p = await apiOf(context).post('/blood/requests/${c['id']}/pledge') as Map<String, dynamic>;
      if (!context.mounted) return;
      await showTicket(context, c, p, onChanged);
      onChanged();
    } on ApiException catch (e) {
      if (!context.mounted) return;
      if (e.code == 'DONOR_PROFILE_REQUIRED') {
        toast(context, tr(context, 'أنشئ بطاقة المتبرع أولًا من «بطاقة المتبرع».', 'Create your donor card first.'), error: true);
      } else if (e.code == 'NOT_COMPATIBLE') {
        toast(context, tr(context, 'فصيلتك لا تُعطى لهذه الحالة. شاهد النداءات المتوافقة معك.', 'Your type is not compatible with this call.'), error: true);
      } else if (e.code == 'REST_INTERVAL') {
        toast(context, tr(context, 'لم تنتهِ فترة الراحة منذ تبرعك الأخير؛ يحين موعدك في ${fmtDate(context, e.details['eligibleFrom'])}.', 'Too soon after your last donation.'), error: true);
      } else {
        toast(context, errorText(context, e), error: true);
      }
    }
  }
}

/// Self-check before donating. Answers stay on the device.
Future<bool> showEligibilityCheck(BuildContext context, {required String title}) async {
  final checks = [
    tr(context, 'عمري بين 18 و65 سنة، ووزني أكثر من 50 كغم', 'I am 18–65 and over 50 kg'),
    tr(context, 'لا أعاني من حمّى أو التهاب حاد أو فقر دم حاليًا', 'No fever, acute infection or anaemia now'),
    tr(context, 'مضت فترة الراحة منذ آخر تبرع (3 أشهر للرجال، 4 للنساء)', 'Rest interval since my last donation has passed'),
    tr(context, 'لم أُجرِ عملية جراحية كبرى خلال الأشهر الستة الماضية', 'No major surgery in the last 6 months'),
  ];
  final v = List<bool>.filled(checks.length, false);
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(tr(context, 'فحص الأهلية السريع — أجب بصدق حفاظًا على سلامتك وسلامة المريض. لا تُحفظ إجاباتك.', 'Quick eligibility check — your answers are not stored.'), style: Theme.of(context).textTheme.bodySmall),
              for (var i = 0; i < checks.length; i++) CheckboxListTile(contentPadding: EdgeInsets.zero, value: v[i], title: Text(checks[i], style: const TextStyle(fontSize: 13.5)), onChanged: (x) => set(() => v[i] = x ?? false)),
              Text(tr(context, 'يُجري المصرف فحصه الطبي النهائي قبل سحب الدم.', 'The bank does the final medical check.'), style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr(context, 'ليس الآن', 'Not now'))),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: bloodRed), onPressed: v.every((x) => x) ? () => Navigator.pop(c, true) : null, child: Text(tr(context, 'أنا مؤهل، تابع', 'I\'m eligible'))),
        ],
      ),
    ),
  );
  return ok == true;
}

Future<void> showTicket(BuildContext context, Map<String, dynamic> call, Map<String, dynamic> pledge, VoidCallback onChanged) => showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.favorite_rounded, color: bloodRed, size: 40),
        title: Text(tr(context, 'شكرًا لك! تذكرة التبرع', 'Thank you! Your ticket')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            decoration: BoxDecoration(color: bloodRed.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(14), border: Border.all(color: bloodRed.withValues(alpha: 0.4))),
            child: Text('${pledge['passCode']}', textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, letterSpacing: 2, color: bloodRed)),
          ),
          const SizedBox(height: 12),
          Text(tr(context, 'توجّه إلى ${call['orgName']} (${call['city'] ?? ''}${call['address'] != null ? '، ${call['address']}' : ''}) وأظهر هذا الرمز في قسم التبرع. أُبلغ فريق المستشفى وقد يتصل بك على هاتفك.', 'Go to ${call['orgName']} and show this code. The team may call you.'), textAlign: TextAlign.center),
        ]),
        actions: [
          if (pledge['status'] == 'PLEDGED' && pledge['id'] != null)
            TextButton(
              onPressed: () async {
                await guard(context, () => apiOf(context).post('/blood/pledges/${pledge['id']}/cancel'), success: tr(context, 'أُلغي استعدادك', 'Cancelled'));
                if (c.mounted) Navigator.pop(c);
                onChanged();
              },
              child: Text(tr(context, 'لن أتمكن من الحضور', 'I can\'t come')),
            ),
          FilledButton(onPressed: () => Navigator.pop(c), child: Text(tr(context, 'حسنًا', 'OK'))),
        ],
      ),
    );

/// Hospital / blood bank staff launch a call.
class LaunchCallScreen extends StatefulWidget {
  const LaunchCallScreen({super.key, required this.orgs});
  final List<Map<String, dynamic>> orgs;
  @override
  State<LaunchCallScreen> createState() => _LaunchCallScreenState();
}

class _LaunchCallScreenState extends State<LaunchCallScreen> {
  late String orgId = widget.orgs.first['id'] as String;
  String type = 'O+';
  String urgency = 'CRITICAL';
  final units = TextEditingController(text: '2'), dept = TextEditingController(), caseRef = TextEditingController(), note = TextEditingController();
  bool busy = false;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr(context, 'إطلاق نداء استغاثة عاجل', 'Emergency call'))),
        body: PageBody(maxWidth: 640, children: [
          DropdownButtonFormField<String>(
            initialValue: orgId,
            isExpanded: true,
            decoration: InputDecoration(labelText: tr(context, 'المستشفى أو مصرف الدم', 'Hospital or bank')),
            items: [for (final o in widget.orgs) DropdownMenuItem(value: o['id'] as String, child: Text('${o['nameAr']} — ${o['city']}', overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setState(() => orgId = v!),
          ),
          Text(tr(context, 'فصيلة الدم المطلوبة', 'Blood type needed'), style: const TextStyle(fontWeight: FontWeight.w700)),
          Wrap(spacing: 6, runSpacing: 6, children: [for (final t in bloodTypes) ChoiceChip(label: Text(t, textDirection: TextDirection.ltr, style: const TextStyle(fontWeight: FontWeight.w800)), selected: type == t, selectedColor: bloodRed.withValues(alpha: 0.2), onSelected: (_) => setState(() => type = t))]),
          Text(tr(context, 'يُرسل التنبيه إلى المتبرعين بالفصائل: ${receivesFrom[type]!.map(bt).join('، ')}', 'Alerts donors of: ${receivesFrom[type]!.join(', ')}'), style: Theme.of(context).textTheme.bodySmall),
          Row(children: [
            SizedBox(width: 130, child: TextField(controller: units, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr(context, 'عدد الوحدات', 'Units')))),
            const SizedBox(width: 10),
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: urgency,
                isExpanded: true,
                decoration: InputDecoration(labelText: tr(context, 'درجة الاستعجال', 'Urgency')),
                items: [for (final e in urgencyLabels.entries) DropdownMenuItem(value: e.key, child: Text(tr(context, e.value[0], e.value[1])))],
                onChanged: (v) => setState(() => urgency = v!),
              ),
            ),
          ]),
          TextField(controller: dept, decoration: InputDecoration(labelText: tr(context, 'القسم الطبي', 'Department'), hintText: tr(context, 'الطوارئ والإنعاش', 'Emergency'))),
          TextField(controller: caseRef, decoration: InputDecoration(labelText: tr(context, 'رقم ملف الحالة لدى المستشفى (اختياري)', 'Case reference (optional)'), helperText: tr(context, 'لا تكتب اسم المريض؛ يظهر الرقم للعامة مُخفى الجزء الأول.', 'Never the patient name.'))),
          TextField(controller: note, maxLines: 2, decoration: InputDecoration(labelText: tr(context, 'ملاحظات الحالة', 'Notes'), hintText: tr(context, 'عملية جراحية طارئة', 'Emergency surgery'))),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: bloodRed, minimumSize: const Size.fromHeight(54)),
            onPressed: busy ? null : _send,
            icon: const Icon(Icons.sensors_rounded),
            label: Text(tr(context, 'بث النداء العاجل وإرسال الإشعارات الفورية', 'Broadcast the call')),
          ),
        ]),
      );

  Future<void> _send() async {
    final n = int.tryParse(units.text);
    if (n == null || n < 1 || n > 50) return toast(context, tr(context, 'عدد الوحدات بين 1 و50', 'Units 1–50'), error: true);
    setState(() => busy = true);
    final r = await guard(context, () => apiOf(context).post('/blood/requests', {
          'orgId': orgId,
          'bloodType': type,
          'units': n,
          'urgency': urgency,
          if (dept.text.trim().isNotEmpty) 'department': dept.text.trim(),
          if (caseRef.text.trim().isNotEmpty) 'caseRef': caseRef.text.trim(),
          if (note.text.trim().isNotEmpty) 'note': note.text.trim(),
        }));
    if (!mounted) return;
    setState(() => busy = false);
    if (r != null) {
      toast(context, tr(context, 'بُثّ النداء ووصل التنبيه إلى ${(r as Map)['alerted']} متبرعًا متوافقًا ومؤهلًا', 'Broadcast to ${r['alerted']} donors'));
      Navigator.pop(context, true);
    }
  }
}

/// The requesting team's view of who is coming.
class RespondersScreen extends StatefulWidget {
  const RespondersScreen({super.key, required this.call});
  final Map<String, dynamic> call;
  @override
  State<RespondersScreen> createState() => _RespondersScreenState();
}

class _RespondersScreenState extends State<RespondersScreen> {
  Key k = UniqueKey();
  static const labels = {'PLEDGED': ['في الطريق', 'On the way'], 'ARRIVED': ['وصل', 'Arrived'], 'DONATED': ['تبرّع ✓', 'Donated ✓'], 'CANCELLED': ['اعتذر', 'Cancelled']};
  @override
  Widget build(BuildContext context) {
    final c = widget.call;
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'سجل المتبرعين المستجيبين', 'Responders'))),
      body: Loader<List<dynamic>>(
        key: k,
        load: () async => await api.get('/blood/requests/${c['id']}/pledges') as List,
        builder: (context, list, reload) => PageBody(onRefresh: reload, children: [
          Card(
            child: ListTile(
              leading: CircleAvatar(backgroundColor: bloodRed, child: Text('${c['bloodType']}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 13))),
              title: Text('${c['orgName']} — ${c['department'] ?? ''}'),
              subtitle: Text(tr(context, 'المطلوب ${c['units']} · المؤمَّن ${c['unitsSecured']} · ${c['caseRef'] ?? ''}', 'Needed ${c['units']} · secured ${c['unitsSecured']}')),
            ),
          ),
          Text(tr(context, 'تظهر أرقام الهواتف لفريقكم فقط، لأن المتبرع استجاب لندائكم. عند تأكيد التبرع تُحتسب الوحدة ويُحدَّث موعد راحة المتبرع.', 'Phones are visible to your team only.'), style: Theme.of(context).textTheme.bodySmall),
          if (list.isEmpty) EmptyState(icon: Icons.hourglass_empty_rounded, title: tr(context, 'لا مستجيبين بعد', 'No responders yet')),
          for (final p in list.cast<Map<String, dynamic>>())
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    CircleAvatar(backgroundColor: bloodRed.withValues(alpha: 0.1), child: Text('${p['bloodType'] ?? '?'}', style: const TextStyle(color: bloodRed, fontWeight: FontWeight.w800, fontSize: 12.5))),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${p['name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
                        Text('${p['passCode']} · ${p['donorCode'] ?? ''}', textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 12)),
                        if (p['phone'] != null)
                          InkWell(
                            onTap: () => copyText(context, '${p['phone']}'),
                            child: Text('${p['phone']}', textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 12.5, color: EnkColors.lapis, fontWeight: FontWeight.w600)),
                          ),
                      ]),
                    ),
                    Text(tr(context, labels[p['status']]![0], labels[p['status']]![1]), style: const TextStyle(fontWeight: FontWeight.w700)),
                  ]),
                  if (p['status'] == 'PLEDGED' || p['status'] == 'ARRIVED')
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Wrap(spacing: 8, children: [
                        if (p['status'] == 'PLEDGED') OutlinedButton(onPressed: () => _set(p, 'ARRIVED'), child: Text(tr(context, 'وصل', 'Arrived'))),
                        FilledButton(style: FilledButton.styleFrom(backgroundColor: EnkColors.success), onPressed: () => _set(p, 'DONATED'), child: Text(tr(context, 'تم التبرع', 'Donated'))),
                        TextButton(onPressed: () => _set(p, 'CANCELLED'), child: Text(tr(context, 'لم يحضر', 'No-show'))),
                      ]),
                    ),
                ]),
              ),
            ),
          if (c['status'] == 'OPEN')
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: () => _close('FULFILLED'), child: Text(tr(context, 'اكتمل النداء', 'Mark fulfilled')))),
              const SizedBox(width: 8),
              Expanded(child: TextButton(onPressed: () => _close('CANCELLED'), child: Text(tr(context, 'إلغاء النداء', 'Cancel call'), style: const TextStyle(color: EnkColors.danger)))),
            ]),
        ]),
      ),
    );
  }

  Future<void> _set(Map<String, dynamic> p, String status) async {
    await guard(context, () => apiOf(context).patch('/blood/pledges/${p['id']}', {'status': status}), success: tr(context, 'حُدّث', 'Updated'));
    setState(() => k = UniqueKey());
  }

  Future<void> _close(String status) async {
    final r = await guard(context, () => apiOf(context).patch('/blood/requests/${widget.call['id']}', {'status': status}), success: tr(context, 'أُغلق النداء', 'Closed'));
    if (r != null && mounted) Navigator.pop(context);
  }
}

// ─────────────────────────── Donor card ───────────────────────────

class DonorCardTab extends StatefulWidget {
  const DonorCardTab({super.key});
  @override
  State<DonorCardTab> createState() => _DonorCardTabState();
}

class _DonorCardTabState extends State<DonorCardTab> {
  Key k = UniqueKey();
  static const pledgeLabels = {'PLEDGED': ['مستعد', 'Pledged'], 'ARRIVED': ['وصلتَ', 'Arrived'], 'DONATED': ['تبرّعتَ ✓', 'Donated ✓'], 'CANCELLED': ['ملغى', 'Cancelled']};

  @override
  Widget build(BuildContext context) => Loader<Map<String, dynamic>>(
        key: k,
        load: () async => await apiOf(context).get('/blood/donor') as Map<String, dynamic>,
        builder: (context, d, reload) {
          final donor = d['donor'] as Map<String, dynamic>?;
          if (donor == null) {
            return PageBody(maxWidth: 640, children: [
              Card(
                color: bloodRed.withValues(alpha: 0.05),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(children: [
                    const Icon(Icons.volunteer_activism_rounded, color: bloodRed, size: 44),
                    const SizedBox(height: 8),
                    Text(tr(context, 'كن متبرعًا وأنقذ حياة', 'Become a donor'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(tr(context, 'سجّل فصيلتك ومحافظتك ليصلك نداء المستشفيات القريبة عندما تكون فصيلتك مطلوبة.', 'Register your type and governorate to get calls nearby.'), textAlign: TextAlign.center),
                  ]),
                ),
              ),
              DonorForm(suggested: d['suggested'] as Map<String, dynamic>?, onSaved: () => setState(() => k = UniqueKey())),
            ]);
          }
          final pledges = (d['pledges'] as List).cast<Map<String, dynamic>>();
          return PageBody(maxWidth: 640, onRefresh: reload, children: [
            DonorIdCard(donor: donor),
            Row(children: [
              Expanded(child: FilledButton.tonalIcon(icon: const Icon(Icons.print_outlined), label: Text(tr(context, 'طباعة البطاقة', 'Print card')), onPressed: () => printDonorCard(donor))),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton.icon(icon: const Icon(Icons.fact_check_outlined), label: Text(tr(context, 'فحص الأهلية', 'Eligibility')), onPressed: () => showEligibilityCheck(context, title: tr(context, 'فحص الأهلية الطبية السريع', 'Quick eligibility check')))),
            ]),
            Section(
              title: tr(context, 'إعدادات التنبيه', 'Alerts'),
              child: Column(children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr(context, 'متاح للتبرع', 'Available to donate')),
                  subtitle: Text(tr(context, 'أوقفه مؤقتًا إن كنت مسافرًا أو مريضًا', 'Pause when travelling or unwell')),
                  value: donor['available'] == true,
                  onChanged: (v) => _patch(donor, {'available': v}),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr(context, 'إشعار الفصائل المتوافقة فقط', 'Compatible calls only')),
                  subtitle: Text(tr(context, 'تصلك نداءات المرضى الذين تصلح فصيلتك لهم في محافظتك', 'Only calls your blood can serve')),
                  value: donor['notifyCompatibleOnly'] == true,
                  onChanged: (v) => _patch(donor, {'notifyCompatibleOnly': v}),
                ),
                Text(tr(context, 'تصلك التنبيهات داخل التطبيق الآن؛ رسائل واتساب والرسائل النصية تُضاف بعد ربط خدماتها.', 'In-app alerts now; WhatsApp/SMS once connected.'), style: Theme.of(context).textTheme.bodySmall),
              ]),
            ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              leading: const Icon(Icons.edit_outlined),
              title: Text(tr(context, 'تحديث بيانات المتبرع', 'Update donor details')),
              children: [DonorForm(existing: donor, onSaved: () => setState(() => k = UniqueKey()))],
            ),
            Section(
              title: tr(context, 'تبرعاتي واستجاباتي', 'My pledges'),
              child: pledges.isEmpty
                  ? Text(tr(context, 'لم تستجب لنداء بعد.', 'No pledges yet.'))
                  : Column(children: [
                      for (final p in pledges)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: CircleAvatar(backgroundColor: bloodRed.withValues(alpha: 0.1), child: Text('${p['bloodType']}', style: const TextStyle(color: bloodRed, fontWeight: FontWeight.w800, fontSize: 12))),
                          title: Text('${p['orgName'] ?? ''}'),
                          subtitle: Text('${fmtDate(context, p['createdAt'])} · ${p['passCode']}'),
                          trailing: Text(tr(context, pledgeLabels[p['status']]![0], pledgeLabels[p['status']]![1]), style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                    ]),
            ),
          ]);
        },
      );

  Future<void> _patch(Map<String, dynamic> donor, Map<String, dynamic> change) async {
    await guard(context, () => apiOf(context).put('/blood/donor', {'bloodType': donor['bloodType'], 'sex': donor['sex'], 'governorate': donor['governorate'], if (donor['city'] != null) 'city': donor['city'], ...change}));
    setState(() => k = UniqueKey());
  }
}

class DonorIdCard extends StatelessWidget {
  const DonorIdCard({super.key, required this.donor});
  final Map<String, dynamic> donor;
  @override
  Widget build(BuildContext context) {
    final eligible = donor['eligibleNow'] == true;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(colors: [Color(0xFF2B2E3A), Color(0xFF5B5F70)], begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.18), blurRadius: 16, offset: const Offset(0, 6))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Icon(Icons.water_drop_rounded, color: Colors.white),
          const SizedBox(width: 6),
          const Text('ENKIDU DONOR ID', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, letterSpacing: 1)),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(color: (eligible ? EnkColors.success : EnkColors.warning).withValues(alpha: 0.25), borderRadius: BorderRadius.circular(20)),
            child: Text(eligible ? tr(context, 'مؤهل للتبرع الآن', 'Eligible now') : tr(context, 'في فترة الراحة', 'Resting'), style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
          ),
        ]),
        const SizedBox(height: 16),
        Row(children: [
          Container(
            width: 72,
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(color: bloodRed, borderRadius: BorderRadius.circular(16)),
            child: Column(children: [
              Text(tr(context, 'الفصيلة', 'Type'), style: const TextStyle(color: Colors.white70, fontSize: 11)),
              Text('${donor['bloodType']}', textDirection: TextDirection.ltr, style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900)),
            ]),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${donor['name']}', style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
              Text('${tr(context, 'محافظة', 'Governorate')} ${donor['governorate']}${donor['city'] != null ? ' — ${donor['city']}' : ''}', style: const TextStyle(color: Colors.white70)),
              Text('${donor['donorCode']}', textDirection: TextDirection.ltr, style: const TextStyle(color: Colors.white70, letterSpacing: 1)),
            ]),
          ),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          _kv(tr(context, 'التبرعات', 'Donations'), '${donor['donations']}'),
          _kv(tr(context, 'آخر تبرع', 'Last'), donor['lastDonationAt'] == null ? '—' : fmtDate(context, donor['lastDonationAt'])),
          _kv(tr(context, 'التبرع القادم', 'Next'), eligible ? tr(context, 'متاح اليوم', 'Today') : fmtDate(context, donor['nextEligibleAt'])),
        ]),
      ]),
    );
  }

  Widget _kv(String k, String v) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(k, style: const TextStyle(color: Colors.white60, fontSize: 11)),
          Text(v, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
        ]),
      );
}

Future<void> printDonorCard(Map<String, dynamic> d) async {
  final font = pw.Font.ttf(await rootBundle.load('assets/fonts/IBMPlexSansArabic-Bold.ttf'));
  final doc = pw.Document(theme: pw.ThemeData.withFont(base: font, bold: font));
  final red = PdfColor.fromHex('#C62828');
  doc.addPage(pw.Page(
    pageFormat: const PdfPageFormat(85.6 * PdfPageFormat.mm, 54 * PdfPageFormat.mm, marginAll: 4 * PdfPageFormat.mm),
    textDirection: pw.TextDirection.rtl,
    build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
      pw.Row(children: [
        pw.Text('بطاقة متبرع بالدم — إنكيدو', style: pw.TextStyle(fontSize: 8, color: red)),
        pw.Spacer(),
        pw.Text('ENKIDU DONOR ID', style: const pw.TextStyle(fontSize: 7)),
      ]),
      pw.SizedBox(height: 6),
      pw.Row(children: [
        pw.Container(
          width: 46,
          padding: const pw.EdgeInsets.symmetric(vertical: 6),
          decoration: pw.BoxDecoration(color: red, borderRadius: pw.BorderRadius.circular(6)),
          child: pw.Center(child: pw.Text('${d['bloodType']}', textDirection: pw.TextDirection.ltr, style: pw.TextStyle(color: PdfColors.white, fontSize: 18))),
        ),
        pw.SizedBox(width: 8),
        pw.Expanded(
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text('${d['name']}', style: const pw.TextStyle(fontSize: 11)),
            pw.Text('${d['governorate']}', style: const pw.TextStyle(fontSize: 8)),
          ]),
        ),
      ]),
      pw.Spacer(),
      pw.BarcodeWidget(barcode: pw.Barcode.code128(), data: '${d['donorCode']}', height: 24, drawText: true, textStyle: const pw.TextStyle(fontSize: 7)),
    ]),
  ));
  await Printing.layoutPdf(name: '${d['donorCode']}.pdf', onLayout: (_) async => doc.save());
}

class DonorForm extends StatefulWidget {
  const DonorForm({super.key, this.existing, this.suggested, required this.onSaved});
  final Map<String, dynamic>? existing, suggested;
  final VoidCallback onSaved;
  @override
  State<DonorForm> createState() => _DonorFormState();
}

class _DonorFormState extends State<DonorForm> {
  late String? type = (widget.existing?['bloodType'] ?? widget.suggested?['bloodType']) as String?;
  late String sex = (widget.existing?['sex'] ?? widget.suggested?['sex'] ?? 'MALE') as String;
  late String? gov = (widget.existing?['governorate'] ?? widget.suggested?['governorate']) as String?;
  late final city = TextEditingController(text: widget.existing?['city'] as String?);
  DateTime? last;
  bool neverDonated = false;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr(context, 'فصيلة دمك', 'Your blood type'), style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [for (final t in bloodTypes) ChoiceChip(label: Text(t, textDirection: TextDirection.ltr, style: const TextStyle(fontWeight: FontWeight.w800)), selected: type == t, selectedColor: bloodRed.withValues(alpha: 0.2), onSelected: (_) => setState(() => type = t))]),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: [ButtonSegment(value: 'MALE', label: Text(tr(context, 'ذكر (راحة 90 يومًا)', 'Male (90 days)'))), ButtonSegment(value: 'FEMALE', label: Text(tr(context, 'أنثى (راحة 120 يومًا)', 'Female (120 days)')))],
          selected: {sex},
          onSelectionChanged: (v) => setState(() => sex = v.first),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: DropdownButtonFormField<String>(
              initialValue: gov,
              isExpanded: true,
              decoration: InputDecoration(labelText: tr(context, 'المحافظة', 'Governorate')),
              items: [for (final g in governorates) DropdownMenuItem(value: g, child: Text(g))],
              onChanged: (v) => setState(() => gov = v),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: city, decoration: InputDecoration(labelText: tr(context, 'المدينة أو المنطقة', 'City')))),
        ]),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          icon: const Icon(Icons.event_outlined),
          label: Text(last != null ? '${tr(context, 'آخر تبرع', 'Last donation')}: ${dateStr(last!)}' : tr(context, 'تاريخ آخر تبرع (إن وُجد)', 'Last donation date (if any)')),
          onPressed: () async {
            final d = await showDatePicker(context: context, firstDate: DateTime(2015), lastDate: DateTime.now(), initialDate: DateTime.now());
            if (d != null) setState(() => last = d);
          },
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: bloodRed, minimumSize: const Size.fromHeight(50)),
          icon: const Icon(Icons.save_rounded),
          label: Text(widget.existing == null ? tr(context, 'إنشاء بطاقة المتبرع', 'Create donor card') : tr(context, 'حفظ', 'Save')),
          onPressed: () async {
            if (type == null || gov == null) return toast(context, tr(context, 'اختر الفصيلة والمحافظة', 'Choose type and governorate'), error: true);
            final r = await guard(
              context,
              () => apiOf(context).put('/blood/donor', {
                'bloodType': type,
                'sex': sex,
                'governorate': gov,
                if (city.text.trim().isNotEmpty) 'city': city.text.trim(),
                if (last != null) 'lastDonationAt': dateStr(last!),
              }),
              success: tr(context, 'حُفظت بطاقة المتبرع', 'Saved'),
            );
            if (r != null) widget.onSaved();
          },
        ),
      ]);
}

// ─────────────────────────── Banks & compatibility ───────────────────────────

class BanksTab extends StatefulWidget {
  const BanksTab({super.key, required this.myOrgs});
  final List<Map<String, dynamic>> myOrgs;
  @override
  State<BanksTab> createState() => _BanksTabState();
}

class _BanksTabState extends State<BanksTab> {
  String? gov;
  String recipient = 'A+';
  Key k = UniqueKey();

  @override
  Widget build(BuildContext context) => Loader<List<dynamic>>(
        key: k,
        load: () async => await apiOf(context).get('/blood/banks', query: {'governorate': ?gov}) as List,
        builder: (context, list, reload) {
          final banks = list.cast<Map<String, dynamic>>();
          final mine = banks.where((b) => b['canManage'] == true).toList();
          return PageBody(maxWidth: 1000, onRefresh: reload, children: [
            Section(
              title: tr(context, 'مصفوفة التوافق بين فصائل الدم', 'Blood compatibility'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(tr(context, 'اختر فصيلة المريض لترى من يستطيع التبرع له.', 'Pick the patient\'s type to see who can give.'), style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [for (final t in bloodTypes) ChoiceChip(label: Text(t, textDirection: TextDirection.ltr, style: const TextStyle(fontWeight: FontWeight.w800)), selected: recipient == t, selectedColor: bloodRed.withValues(alpha: 0.2), onSelected: (_) => setState(() => recipient = t))]),
                const SizedBox(height: 10),
                Text(tr(context, 'يتلقى المريض ${bt(recipient)} من:', 'A $recipient patient can receive from:'), style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final t in bloodTypes)
                    Container(
                      width: 56,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: receivesFrom[recipient]!.contains(t) ? EnkColors.success.withValues(alpha: 0.15) : Colors.grey.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: receivesFrom[recipient]!.contains(t) ? EnkColors.success : Colors.transparent),
                      ),
                      child: Column(children: [
                        Text(t, textDirection: TextDirection.ltr, style: TextStyle(fontWeight: FontWeight.w900, color: receivesFrom[recipient]!.contains(t) ? EnkColors.success : Colors.grey)),
                        Icon(receivesFrom[recipient]!.contains(t) ? Icons.check : Icons.close, size: 14, color: receivesFrom[recipient]!.contains(t) ? EnkColors.success : Colors.grey),
                      ]),
                    ),
                ]),
                const SizedBox(height: 6),
                Text(tr(context, 'O− متبرع عام لكرات الدم الحمراء، وAB+ مستقبِل عام. يعتمد القرار النهائي على فحص التوافق في المصرف.', 'O− is the universal red-cell donor; AB+ the universal recipient. The bank\'s crossmatch decides.'), style: Theme.of(context).textTheme.bodySmall),
              ]),
            ),
            for (final b in mine) StockMatrix(bank: b, onChanged: () => setState(() => k = UniqueKey())),
            Section(
              title: tr(context, 'دليل مصارف الدم والمستشفيات', 'Blood banks directory'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                DropdownButtonFormField<String?>(
                  initialValue: gov,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tr(context, 'المحافظة', 'Governorate'), isDense: true),
                  items: [DropdownMenuItem(value: null, child: Text(tr(context, 'كل المحافظات', 'All'))), for (final g in governorates) DropdownMenuItem(value: g, child: Text(g))],
                  onChanged: (v) => setState(() {
                    gov = v;
                    k = UniqueKey();
                  }),
                ),
                const SizedBox(height: 8),
                if (banks.isEmpty) Text(tr(context, 'لا مصارف مسجّلة في هذه المحافظة بعد.', 'No registered banks here yet.')),
                for (final b in banks)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Row(children: [
                          Icon(b['type'] == 'BLOOD_BANK' ? Icons.bloodtype_rounded : Icons.local_hospital_rounded, color: bloodRed),
                          const SizedBox(width: 8),
                          Expanded(child: Text('${b['nameAr']}', style: const TextStyle(fontWeight: FontWeight.w800))),
                          Text('${b['governorate']}', style: const TextStyle(color: EnkColors.teal, fontWeight: FontWeight.w600, fontSize: 12.5)),
                        ]),
                        Text('📍 ${b['city']}${b['address'] != null ? ' — ${b['address']}' : ''}', style: const TextStyle(fontSize: 12.5)),
                        if (b['phone'] != null) InkWell(onTap: () => copyText(context, '${b['phone']}'), child: Text('☎ ${b['phone']}', textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 12.5, color: EnkColors.lapis))),
                        if (b['stock'] != null) ...[
                          const SizedBox(height: 8),
                          Wrap(spacing: 6, runSpacing: 6, children: [
                            for (final t in bloodTypes)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(color: ((b['low'] as List).contains(t) ? EnkColors.danger : EnkColors.success).withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10)),
                                child: Text('$t  ${(b['stock'] as Map)[t]}', textDirection: TextDirection.ltr, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: (b['low'] as List).contains(t) ? EnkColors.danger : EnkColors.success)),
                              ),
                          ]),
                        ],
                      ]),
                    ),
                  ),
              ]),
            ),
          ]);
        },
      );
}

/// Stock editor for the user's own bank or hospital.
class StockMatrix extends StatelessWidget {
  const StockMatrix({super.key, required this.bank, required this.onChanged});
  final Map<String, dynamic> bank;
  final VoidCallback onChanged;
  @override
  Widget build(BuildContext context) {
    final stock = (bank['stock'] as Map?) ?? {for (final t in bloodTypes) t: 0};
    final low = (bank['low'] as List?) ?? const [];
    return Section(
      title: tr(context, 'مصفوفة مخزون وحدات الدم — ${bank['nameAr']}', 'Stock — ${bank['nameAr']}'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr(context, 'حدّث المخزون مباشرة؛ يظهر تنبيه تلقائي عند انخفاض أي فصيلة عن 10 وحدات.', 'Alerts when a type drops below 10 units.'), style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        LayoutBuilder(builder: (context, c) {
          final w = (c.maxWidth - 10) / 2;
          return Wrap(spacing: 10, runSpacing: 10, children: [
            for (final t in bloodTypes)
              SizedBox(
                width: c.maxWidth > 700 ? (c.maxWidth - 30) / 4 : w,
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: (low.contains(t) ? EnkColors.danger : EnkColors.success).withValues(alpha: 0.4))),
                  child: Column(children: [
                    Row(children: [
                      Text(t, textDirection: TextDirection.ltr, style: const TextStyle(fontWeight: FontWeight.w900, color: bloodRed, fontSize: 16)),
                      const Spacer(),
                      Text(low.contains(t) ? tr(context, 'منخفض', 'Low') : tr(context, 'آمن', 'Safe'), style: TextStyle(fontSize: 11.5, color: low.contains(t) ? EnkColors.danger : EnkColors.success, fontWeight: FontWeight.w700)),
                    ]),
                    Text('${stock[t]}', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                    Text(tr(context, 'وحدة متوفرة', 'units'), style: const TextStyle(fontSize: 11)),
                    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      IconButton.outlined(icon: const Icon(Icons.remove), onPressed: () => _delta(context, t, -1)),
                      const SizedBox(width: 6),
                      IconButton.filledTonal(icon: const Icon(Icons.add), onPressed: () => _delta(context, t, 1)),
                    ]),
                  ]),
                ),
              ),
          ]);
        }),
        if (low.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: EnkColors.gold.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
            child: Text(tr(context, 'تنبيه تلقائي: الفصائل (${low.map(bt).join('، ')}) في مستوى منخفض وتحتاج حملة تبرع.', 'Low: ${low.join(', ')}')),
          ),
      ]),
    );
  }

  Future<void> _delta(BuildContext context, String t, int d) async {
    await guard(context, () => apiOf(context).put('/blood/inventory/${bank['id']}', {'bloodType': t, 'delta': d}));
    onChanged();
  }
}

/// Small helper so other workspaces can open the blood bank.
void openBloodBank(BuildContext context) => context.read<Session>().switchTo(Workspace.blood);
