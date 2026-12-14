import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'devices.dart';

import '../../core/api.dart';
import '../../core/session.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';

/// Phone + WhatsApp one-time code. No passwords to forget or leak.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final phone = TextEditingController();
  final code = TextEditingController();
  final name = TextEditingController();
  int step = 0; // 0 phone, 1 code, 2 name (new account)
  bool busy = false;
  String? error;
  bool staging = false;

  @override
  void initState() {
    super.initState();
    apiOf(context).get('/public/reference').then((r) {
      if (mounted && (r as Map)['environment'] == 'staging') setState(() => staging = true);
    }).catchError((_) {});
  }

  Future<void> _request() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final r = await apiOf(context).post('/auth/otp/request', {'phone': phone.text}) as Map<String, dynamic>;
      // Staging (synthetic data only): the server returns the code instead of sending it.
      if (r['stagingCode'] != null) code.text = r['stagingCode'] as String;
      setState(() => step = 1);
    } catch (e) {
      setState(() => error = errorText(context, e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _verify() async {
    setState(() {
      busy = true;
      error = null;
    });
    final session = context.read<Session>();
    try {
      final res = await session.api.post('/auth/otp/verify', {
        'phone': phone.text,
        'code': code.text.trim(),
        if (name.text.trim().isNotEmpty) 'fullNameAr': name.text.trim(),
        'deviceLabel': deviceLabel(),
      }) as Map<String, dynamic>;
      await session.completeLogin(res);
    } on ApiException catch (e) {
      if (e.code == 'NAME_REQUIRED') {
        setState(() => step = 2);
      } else if (mounted) {
        setState(() => error = errorText(context, e));
      }
    } catch (e) {
      if (mounted) setState(() => error = errorText(context, e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final session = context.watch<Session>();
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton.icon(onPressed: session.toggleLocale, icon: const Icon(Icons.translate), label: Text(session.locale.languageCode == 'ar' ? 'English' : 'العربية')),
                ),
                const SizedBox(height: 8),
                const Center(child: EnkiduMark(size: 88)),
                const SizedBox(height: 16),
                Text('Enkidu IQ', textAlign: TextAlign.center, style: t.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
                Text(tr(context, 'إنكيدو للرعاية الصحية', 'Connected healthcare for Iraq'), textAlign: TextAlign.center, style: t.titleMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                const SizedBox(height: 24),
                if (staging) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: EnkColors.warning.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(14), border: Border.all(color: EnkColors.warning.withValues(alpha: 0.4))),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(tr(context, 'نسخة تجريبية للعرض — لا تُدخل بيانات مرضى حقيقية', 'Demo environment — do not enter real patient data'), style: const TextStyle(fontWeight: FontWeight.w700, color: EnkColors.warning)),
                      const SizedBox(height: 6),
                      Text(tr(context, 'أرقام الاختبار: 07700000001 و02 (الشريكان)، 03 (طبيب)، 04 (صيدلاني)، 05 (مريض)، 06 (استقبال)، 07 (مختبر). يظهر الرمز تلقائيًّا.', 'Test numbers: 07700000001 & 02 (partners), 03 doctor, 04 pharmacist, 05 patient, 06 reception, 07 lab. The code fills in automatically.'), style: const TextStyle(fontSize: 13)),
                    ]),
                  ),
                  const SizedBox(height: 16),
                ],
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: AnimatedSwitcher(duration: const Duration(milliseconds: 220), child: _stepBody(context)),
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: 12),
                  Text(error!, textAlign: TextAlign.center, style: const TextStyle(color: EnkColors.danger)),
                ],
                const SizedBox(height: 24),
                Text(
                  tr(context, 'بياناتك الطبية لا تُعرض لأي جهة دون إذنك، ويمكنك معرفة من اطّلع على سجلك.', 'Your medical data is never shown without your permission, and you can see who viewed it.'),
                  textAlign: TextAlign.center,
                  style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _stepBody(BuildContext context) {
    if (step == 0) {
      return Column(key: const ValueKey(0), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr(context, 'الدخول برقم الهاتف', 'Sign in with your phone'), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text(tr(context, 'سنرسل رمز تحقق من 6 أرقام إلى واتساب', 'We will send a 6-digit code to WhatsApp')),
        const SizedBox(height: 16),
        TextField(
          controller: phone,
          autofocus: true,
          keyboardType: TextInputType.phone,
          textDirection: TextDirection.ltr,
          autofillHints: const [AutofillHints.telephoneNumber],
          decoration: InputDecoration(labelText: tr(context, 'رقم الهاتف', 'Mobile number'), hintText: '07xx xxx xxxx', prefixIcon: const Icon(Icons.phone_iphone)),
          onSubmitted: (_) => _request(),
        ),
        const SizedBox(height: 16),
        FilledButton(onPressed: busy ? null : _request, child: busy ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5)) : Text(tr(context, 'إرسال الرمز', 'Send code'))),
      ]);
    }
    return Column(key: ValueKey(step), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(step == 1 ? tr(context, 'أدخل رمز التحقق', 'Enter the code') : tr(context, 'مرحبًا بك في إنكيدو', 'Welcome to Enkidu'), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Text(step == 1 ? tr(context, 'أُرسل رمز من ستة أرقام إلى ${phone.text}', 'A 6-digit code was sent to ${phone.text}') : tr(context, 'أدخل اسمك الكامل لإنشاء حسابك', 'Enter your full name to create your account')),
      const SizedBox(height: 16),
      TextField(
        controller: code,
        autofocus: true,
        keyboardType: TextInputType.number,
        maxLength: 6,
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
        autofillHints: const [AutofillHints.oneTimeCode],
        style: const TextStyle(fontSize: 24, letterSpacing: 10, fontWeight: FontWeight.w600),
        decoration: const InputDecoration(counterText: ''),
        onSubmitted: (_) => step == 1 ? _verify() : null,
      ),
      if (step == 2) ...[
        const SizedBox(height: 12),
        TextField(controller: name, decoration: InputDecoration(labelText: tr(context, 'الاسم الكامل', 'Full name'), prefixIcon: const Icon(Icons.person_outline)), onSubmitted: (_) => _verify()),
      ],
      const SizedBox(height: 16),
      FilledButton(onPressed: busy ? null : _verify, child: Text(step == 1 ? tr(context, 'تأكيد', 'Verify') : tr(context, 'إنشاء الحساب', 'Create account'))),
      TextButton(onPressed: busy ? null : () => setState(() => step = 0), child: Text(tr(context, 'تغيير الرقم', 'Change number'))),
    ]);
  }
}
