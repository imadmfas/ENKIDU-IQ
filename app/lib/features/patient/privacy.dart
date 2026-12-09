import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/theme.dart';
import '../../core/ui.dart';

/// Temporary QR: one use, ten minutes, grants a clinician time-limited access.
/// The code contains only a random token — no name, ID number or diagnosis.
class ShareQrScreen extends StatefulWidget {
  const ShareQrScreen({super.key, required this.patientId});
  final String patientId;
  @override
  State<ShareQrScreen> createState() => _ShareQrScreenState();
}

class _ShareQrScreenState extends State<ShareQrScreen> {
  int hours = 24;
  Map<String, dynamic>? token;
  Timer? timer;
  Duration left = Duration.zero;

  Future<void> _issue() async {
    final r = await guard(context, () => apiOf(context).post('/patients/${widget.patientId}/share-tokens', {'grantHours': hours}));
    if (r == null) return;
    setState(() => token = r as Map<String, dynamic>);
    timer?.cancel();
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final exp = DateTime.parse(token!['expiresAt'] as String);
      setState(() => left = exp.difference(DateTime.now()));
      if (left.isNegative) {
        timer?.cancel();
        setState(() => token = null);
      }
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'مشاركة سجلي', 'Share my record'))),
      body: PageBody(maxWidth: 520, children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(children: [
              if (token == null) ...[
                Text(tr(context, 'اعرض الرمز على الطبيب أو المختبر ليمسحه. يُستعمل مرة واحدة وتنتهي صلاحيته بعد 10 دقائق.', 'Show this code to the doctor or lab to scan. Single use, expires in 10 minutes.'), textAlign: TextAlign.center),
                const SizedBox(height: 16),
                Text(tr(context, 'مدة اطّلاعهم على سجلك', 'How long they may view your record')),
                const SizedBox(height: 8),
                SegmentedButton<int>(
                  segments: [
                    ButtonSegment(value: 2, label: Text(tr(context, 'ساعتان', '2 h'))),
                    ButtonSegment(value: 24, label: Text(tr(context, 'يوم', '1 day'))),
                    ButtonSegment(value: 72, label: Text(tr(context, '3 أيام', '3 days'))),
                  ],
                  selected: {hours},
                  onSelectionChanged: (v) => setState(() => hours = v.first),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(onPressed: _issue, icon: const Icon(Icons.qr_code_2), label: Text(tr(context, 'إنشاء الرمز', 'Create code'))),
              ] else ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                  child: QrImageView(
                    data: token!['qrPayload'] as String,
                    size: 260,
                    eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: EnkColors.ink),
                    dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: EnkColors.ink),
                    embeddedImage: const AssetImage('assets/brand/enkidu-mark.png'),
                    embeddedImageStyle: const QrEmbeddedImageStyle(size: Size(44, 44)),
                    errorCorrectionLevel: QrErrorCorrectLevel.H,
                  ),
                ),
                const SizedBox(height: 12),
                Text(tr(context, 'ينتهي خلال ${left.inMinutes}:${(left.inSeconds % 60).toString().padLeft(2, '0')}', 'Expires in ${left.inMinutes}:${(left.inSeconds % 60).toString().padLeft(2, '0')}'), style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                TextButton.icon(onPressed: () => copyText(context, token!['qrPayload'] as String), icon: const Icon(Icons.copy), label: Text(tr(context, 'نسخ الرمز لإرساله نصًّا', 'Copy code as text'))),
              ],
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Active sharing permissions (revocable) and the access history of the record.
class PrivacyScreen extends StatefulWidget {
  const PrivacyScreen({super.key, required this.patientId});
  final String patientId;
  @override
  State<PrivacyScreen> createState() => _PrivacyScreenState();
}

class _PrivacyScreenState extends State<PrivacyScreen> {
  Key k = UniqueKey();

  static const _actions = <String, List<String>>{
    'CHART_READ': ['اطّلع على ملفك', 'Viewed your chart'],
    'TIMELINE_READ': ['اطّلع على سجلك الزمني', 'Viewed your timeline'],
    'ENCOUNTER_READ': ['قرأ تقرير زيارة', 'Read a visit note'],
    'ENCOUNTER_CREATE': ['أنشأ تقرير زيارة', 'Created a visit note'],
    'ENCOUNTER_SIGN': ['وقّع تقرير زيارة', 'Signed a visit note'],
    'RX_CREATE': ['أصدر وصفة', 'Issued a prescription'],
    'RX_PHARMACY_LOOKUP': ['فتحت صيدلية وصفتك', 'A pharmacy opened your prescription'],
    'RX_DISPENSE': ['صُرف دواء', 'Medicine dispensed'],
    'SHARE_TOKEN_REDEEM': ['استعمل رمز المشاركة', 'Used your share code'],
    'EMERGENCY_ACCESS': ['وصول طارئ', 'Emergency access'],
    'APPOINTMENT_BOOK': ['حجز موعدًا', 'Booked an appointment'],
    'DOCUMENT_ADD': ['أضاف وثيقة', 'Added a document'],
  };

  @override
  Widget build(BuildContext context) {
    final api = apiOf(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'الخصوصية والوصول', 'Privacy & access'))),
      body: Loader<List<dynamic>>(
        key: k,
        load: () async => [await api.get('/patients/${widget.patientId}/grants'), await api.get('/patients/${widget.patientId}/access-log')],
        builder: (context, d, reload) {
          final grants = (d[0] as List).cast<Map<String, dynamic>>();
          final log = (d[1] as List).cast<Map<String, dynamic>>();
          return PageBody(onRefresh: reload, children: [
            Section(
              title: tr(context, 'من يستطيع الاطّلاع الآن', 'Who can view now'),
              child: grants.isEmpty
                  ? Text(tr(context, 'لا أحد حاليًّا', 'Nobody right now'))
                  : Column(children: [
                      for (final g in grants)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(g['source'] == 'EMERGENCY' ? Icons.emergency_outlined : Icons.verified_user_outlined, color: g['source'] == 'EMERGENCY' ? EnkColors.danger : null),
                          title: Text(((g['grantee'] as Map?)?['fullNameAr'] as String?) ?? '—'),
                          subtitle: Text(tr(context, 'حتى ${fmtDateTime(context, g['expiresAt'])}', 'Until ${fmtDateTime(context, g['expiresAt'])}')),
                          trailing: g['source'] == 'EMERGENCY'
                              ? Tooltip(message: tr(context, 'وصول طارئ ينتهي تلقائيًّا ويُراجَع', 'Emergency access expires and is reviewed'), child: const Icon(Icons.lock_clock))
                              : TextButton(
                                  onPressed: () async {
                                    if (!await confirm(context, tr(context, 'إيقاف المشاركة؟', 'Stop sharing?'), tr(context, 'لن يتمكن من فتح سجلك بعد الآن.', 'They will no longer be able to open your record.'), danger: true)) return;
                                    if (!context.mounted) return;
                                    await guard(context, () => api.delete('/patients/${widget.patientId}/grants/${g['id']}'));
                                    setState(() => k = UniqueKey());
                                  },
                                  child: Text(tr(context, 'إيقاف', 'Revoke')),
                                ),
                        ),
                    ]),
            ),
            Section(
              title: tr(context, 'سجل الوصول', 'Access history'),
              child: log.isEmpty
                  ? Text(tr(context, 'لم يطّلع أحد على سجلك بعد', 'Nobody has viewed your record yet'))
                  : Column(children: [
                      for (final e in log)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text('${e['actor'] ?? '—'}'),
                          subtitle: Text(_actions[e['action']] == null ? '${e['action']}' : tr(context, _actions[e['action']]![0], _actions[e['action']]![1])),
                          trailing: Text(fmtDateTime(context, e['at']), style: Theme.of(context).textTheme.bodySmall),
                        ),
                    ]),
            ),
          ]);
        },
      ),
    );
  }
}
