import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'api.dart';
import 'session.dart';
import 'theme.dart';

/// Bilingual text: Arabic first, English second. (Kurdish is planned via ARB files.)
String tr(BuildContext context, String ar, String en) => context.read<Session>().locale.languageCode == 'ar' ? ar : en;

Api apiOf(BuildContext context) => context.read<Session>().api;

/// Server error codes → human messages.
String errorText(BuildContext context, Object e) {
  if (e is! ApiException) return tr(context, 'حدث خطأ غير متوقع', 'Unexpected error');
  const m = <String, List<String>>{
    'NETWORK': ['تعذّر الاتصال بالخادم، تحقّق من الإنترنت', 'Cannot reach the server; check your connection'],
    'INVALID_PHONE': ['أدخل رقم هاتف عراقيًّا صحيحًا، مثل 0770 123 4567', 'Enter a valid Iraqi mobile number'],
    'OTP_INVALID': ['الرمز غير صحيح أو انتهت صلاحيته', 'Code is invalid or expired'],
    'OTP_RATE_LIMITED': ['طلبت رموزًا كثيرة، حاول بعد قليل', 'Too many codes requested; try later'],
    'OTP_DELIVERY_FAILED': ['تعذّر إرسال الرمز عبر واتساب', 'Could not send the WhatsApp code'],
    'NAME_REQUIRED': ['هذا حساب جديد، أدخل اسمك الكامل', 'New account: enter your full name'],
    'SLOT_UNAVAILABLE': ['حُجز هذا الموعد للتو، اختر وقتًا آخر', 'That slot was just taken; pick another'],
    'ALLERGY_CONFLICT': ['الدواء يطابق حساسية مسجّلة لدى المريض', 'Medication matches a recorded allergy'],
    'CLINICIAN_NOT_VERIFIED': ['حسابك المهني بانتظار التوثيق', 'Your professional account awaits verification'],
    'ORG_ROLE_REQUIRED': ['لا تملك صلاحية في هذه المنشأة', 'You have no role in this organisation'],
    'ORG_NOT_VERIFIED': ['المنشأة بانتظار التوثيق', 'Organisation awaits verification'],
    'PATIENT_NOT_FOUND': ['لا يوجد سجل متاح لك', 'No record available to you'],
    'SHARE_TOKEN_INVALID': ['رمز المشاركة غير صالح أو استُعمل سابقًا', 'Share code invalid or already used'],
    'QUANTITY_EXCEEDS_REMAINING': ['الكمية أكبر من المتبقي في الوصفة', 'Quantity exceeds what remains'],
    'RX_ALREADY_DISPENSED': ['صُرفت الوصفة بالكامل', 'Prescription fully dispensed'],
    'RX_CANCELLED': ['الوصفة ملغاة', 'Prescription cancelled'],
    'RX_EXPIRED': ['انتهت صلاحية الوصفة', 'Prescription expired'],
    'RX_NOT_FOUND': ['لم يُعثر على الوصفة أو الرمز غير مطابق', 'Prescription not found or code mismatch'],
    'USER_NOT_REGISTERED': ['صاحب الرقم لا يملك حسابًا في إنكيدو بعد', 'That number has no Enkidu account yet'],
    'CONVERSATION_NOT_ALLOWED': ['المراسلة متاحة مع طبيبك المعالج فقط', 'Messaging is available with your treating doctor only'],
    'GATEWAY_NOT_CONFIGURED': ['الدفع الإلكتروني غير متاح بعد', 'Online payment not yet available'],
    'PARTNER_REQUIRED': ['هذا الإجراء للشريكين فقط', 'Partners only'],
    'PERIOD_NOT_CLOSED': ['لا تُسوّى إلا الأشهر المنتهية', 'Only completed months can be settled'],
    'ALREADY_SETTLED': ['سُوّي هذا الشهر سابقًا', 'Month already settled'],
    'VALIDATION': ['تحقّق من الحقول المدخلة', 'Please check the fields'],
  };
  final pair = m[e.code];
  if (pair != null) return tr(context, pair[0], pair[1]);
  if (e.status == 403) return tr(context, 'ليست لديك صلاحية لهذا الإجراء', 'You are not allowed to do this');
  if (e.status == 404) return tr(context, 'غير موجود أو غير متاح لك', 'Not found or not available to you');
  return tr(context, 'تعذّر إكمال الطلب (${e.code})', 'Request failed (${e.code})');
}

void toast(BuildContext context, String text, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), backgroundColor: error ? EnkColors.danger : null, behavior: SnackBarBehavior.floating));
}

/// Runs an API action with consistent error feedback. Returns null on failure.
Future<T?> guard<T>(BuildContext context, Future<T> Function() action, {String? success}) async {
  try {
    final r = await action();
    if (success != null && context.mounted) toast(context, success);
    return r;
  } catch (e) {
    if (e is ApiException && e.code == 'QUEUED_OFFLINE') {
      if (context.mounted) toast(context, tr(context, 'لا يوجد اتصال: حُفظت العملية على الجهاز وستُرفع تلقائيًّا عند عودة الإنترنت', 'Offline: saved on this device, will upload automatically'));
      return null;
    }
    if (context.mounted) toast(context, errorText(context, e), error: true);
    return null;
  }
}

// ─────────────────────────── formatting ───────────────────────────

const _baghdad = Duration(hours: 3);
DateTime toLocal(dynamic iso) => DateTime.parse(iso as String).toUtc().add(_baghdad);
/// Iraqi (Levantine) month names, as used in Iraq: كانون الثاني … كانون الأول.
const _iraqiMonths = ['كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];
String _date(BuildContext c, DateTime d) =>
    c.read<Session>().locale.languageCode == 'ar' ? '${d.day} ${_iraqiMonths[d.month - 1]} ${d.year}' : DateFormat('d MMM y', 'en').format(d);
String fmtDate(BuildContext c, dynamic iso) => _date(c, toLocal(iso));
String fmtDateTime(BuildContext c, dynamic iso) => '${_date(c, toLocal(iso))} – ${DateFormat('HH:mm').format(toLocal(iso))}';
String fmtTime(dynamic iso) => DateFormat('HH:mm').format(toLocal(iso));
String fmtIqd(dynamic v) => '${NumberFormat.decimalPattern('en').format(num.tryParse('$v') ?? 0)} د.ع';
String dateStr(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
DateTime baghdadNow() => DateTime.now().toUtc().add(_baghdad);
int ageFrom(dynamic iso) {
  final b = DateTime.parse(iso as String);
  final n = DateTime.now();
  return n.year - b.year - ((n.month < b.month || (n.month == b.month && n.day < b.day)) ? 1 : 0);
}

// ─────────────────────────── widgets ───────────────────────────

class EnkiduMark extends StatelessWidget {
  const EnkiduMark({super.key, this.size = 40});
  final double size;
  @override
  Widget build(BuildContext context) => Image.asset('assets/brand/enkidu-mark.png', width: size, height: size, semanticLabel: 'Enkidu IQ');
}

class Section extends StatelessWidget {
  const Section({super.key, required this.title, this.trailing, required this.child, this.padding = const EdgeInsets.all(16)});
  final String title;
  final Widget? trailing;
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: padding,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
            ?trailing,
          ]),
          const SizedBox(height: 12),
          child,
        ]),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.body, this.action});
  final IconData icon;
  final String title;
  final String? body;
  final Widget? action;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 24),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        CircleAvatar(radius: 32, backgroundColor: cs.primary.withValues(alpha: 0.1), child: Icon(icon, size: 30, color: cs.primary)),
        const SizedBox(height: 14),
        Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        if (body != null) ...[const SizedBox(height: 6), Text(body!, textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant))],
        if (action != null) ...[const SizedBox(height: 16), action!],
      ]),
    );
  }
}

/// Skeleton rows shown while loading (no spinners in the middle of the screen).
class Skeleton extends StatelessWidget {
  const Skeleton({super.key, this.rows = 4});
  final int rows;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.07);
    return Column(
      children: List.generate(
        rows,
        (i) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            Container(width: 44, height: 44, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(12))),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(height: 12, width: 180.0 - i * 20, color: c),
                const SizedBox(height: 8),
                Container(height: 10, width: 120, color: c),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Loads data once (and on pull-to-refresh) with loading / error / empty states.
class Loader<T> extends StatefulWidget {
  const Loader({super.key, required this.load, required this.builder, this.empty});
  final Future<T> Function() load;
  final Widget Function(BuildContext, T data, Future<void> Function() reload) builder;
  final Widget? empty;
  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  T? data;
  Object? error;
  bool busy = true;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    setState(() => busy = data == null);
    try {
      final d = await widget.load();
      if (mounted) {
        setState(() {
        data = d;
        error = null;
        busy = false;
      });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
        error = e;
        busy = false;
      });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (busy) return const Padding(padding: EdgeInsets.all(16), child: Skeleton());
    if (error != null && data == null) {
      return EmptyState(
        icon: Icons.cloud_off_outlined,
        title: errorText(context, error!),
        action: OutlinedButton.icon(onPressed: reload, icon: const Icon(Icons.refresh), label: Text(tr(context, 'إعادة المحاولة', 'Retry'))),
      );
    }
    final d = data as T;
    if (widget.empty != null && ((d is List && d.isEmpty) || (d is Map && d.isEmpty))) return widget.empty!;
    return widget.builder(context, d, reload);
  }
}

class StatusChip extends StatelessWidget {
  const StatusChip(this.status, {super.key});
  final String status;

  static const _labels = <String, List<String>>{
    'BOOKED': ['محجوز', 'Booked'],
    'CHECKED_IN': ['في صالة الانتظار', 'In waiting room'],
    'IN_EXAM': ['داخل الفحص', 'In exam'],
    'REQUESTED': ['بانتظار الموافقة', 'Awaiting approval'],
    'WAITLISTED': ['قائمة الانتظار', 'Wait-listed'],
    'COMPLETED': ['مكتمل', 'Completed'],
    'CANCELLED': ['ملغى', 'Cancelled'],
    'NO_SHOW': ['لم يحضر', 'No-show'],
    'DRAFT': ['مسودة', 'Draft'],
    'SIGNED': ['موقّع', 'Signed'],
    'ACTIVE': ['فعّالة', 'Active'],
    'PARTIALLY_DISPENSED': ['صُرفت جزئيًّا', 'Partly dispensed'],
    'DISPENSED': ['صُرفت', 'Dispensed'],
    'PENDING': ['قيد المراجعة', 'Pending'],
    'VERIFIED': ['موثّق', 'Verified'],
    'REJECTED': ['مرفوض', 'Rejected'],
    'SUSPENDED': ['موقوف', 'Suspended'],
    'EXECUTED': ['نُفّذ', 'Executed'],
    'TRIAL': ['تجربة مجانية', 'Free trial'],
    'GRACE': ['فترة سماح', 'Grace'],
    'EXPIRED': ['منتهٍ', 'Expired'],
    'PATIENT_REPORTED': ['أدخله المريض', 'Patient-reported'],
    'CLINICIAN_VERIFIED': ['موثّق طبيًّا', 'Clinician-verified'],
    'PENDING_REVIEW': ['بانتظار المراجعة', 'Pending review'],
    'CONFIRMED': ['مؤكَّد', 'Confirmed'],
  };

  Color _color() {
    switch (status) {
      case 'CANCELLED':
      case 'REJECTED':
      case 'EXPIRED':
      case 'NO_SHOW':
      case 'SUSPENDED':
        return EnkColors.danger;
      case 'PENDING':
      case 'DRAFT':
      case 'PARTIALLY_DISPENSED':
      case 'GRACE':
      case 'PATIENT_REPORTED':
      case 'PENDING_REVIEW':
      case 'REQUESTED':
      case 'WAITLISTED':
        return EnkColors.warning;
      case 'IN_EXAM':
        return EnkColors.teal;
      case 'BOOKED':
      case 'TRIAL':
        return EnkColors.lapis;
      default:
        return EnkColors.success;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = _labels[status];
    final c = _color();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20)),
      child: Text(l == null ? status : tr(context, l[0], l[1]), style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}

class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.children, this.onRefresh, this.maxWidth = 920});
  final List<Widget> children;
  final Future<void> Function()? onRefresh;
  final double maxWidth;
  @override
  Widget build(BuildContext context) {
    final list = ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        for (final c in children)
          Center(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: SizedBox(width: double.infinity, child: Padding(padding: const EdgeInsets.only(bottom: 14), child: c)))),
      ],
    );
    return onRefresh == null ? list : RefreshIndicator(onRefresh: onRefresh!, child: list);
  }
}

Future<bool> confirm(BuildContext context, String title, String body, {String? ok, bool danger = false}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr(context, 'تراجع', 'Cancel'))),
        FilledButton(style: danger ? FilledButton.styleFrom(backgroundColor: EnkColors.danger) : null, onPressed: () => Navigator.pop(c, true), child: Text(ok ?? tr(context, 'تأكيد', 'Confirm'))),
      ],
    ),
  );
  return r ?? false;
}

Future<String?> promptText(BuildContext context, String title, {String? hint, int minLength = 1, int maxLines = 1}) async {
  final ctrl = TextEditingController();
  final r = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: TextField(controller: ctrl, autofocus: true, maxLines: maxLines, decoration: InputDecoration(hintText: hint)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: Text(tr(context, 'تراجع', 'Cancel'))),
        FilledButton(onPressed: () => ctrl.text.trim().length >= minLength ? Navigator.pop(c, ctrl.text.trim()) : null, child: Text(tr(context, 'حفظ', 'Save'))),
      ],
    ),
  );
  return r;
}

void copyText(BuildContext context, String text) {
  Clipboard.setData(ClipboardData(text: text));
  toast(context, tr(context, 'نُسخ', 'Copied'));
}

class KeyValue extends StatelessWidget {
  const KeyValue(this.k, this.v, {super.key});
  final String k;
  final String v;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 130, child: Text(k, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant))),
          Expanded(child: Text(v, style: const TextStyle(fontWeight: FontWeight.w500))),
        ]),
      );
}

const governorates = ['بغداد', 'البصرة', 'نينوى', 'أربيل', 'السليمانية', 'دهوك', 'كركوك', 'الأنبار', 'بابل', 'كربلاء', 'النجف', 'واسط', 'صلاح الدين', 'ديالى', 'ذي قار', 'ميسان', 'المثنى', 'القادسية', 'حلبجة'];
