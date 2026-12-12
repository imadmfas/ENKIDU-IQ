import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'core/api.dart';
import 'core/session.dart';
import 'core/theme.dart';
import 'features/auth/clinic_gate.dart';
import 'features/auth/login_screen.dart';
import 'features/home/landing_screen.dart';
import 'features/shell/home_shell.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final session = Session(Api())..bootstrap();
  runApp(ChangeNotifierProvider.value(value: session, child: const EnkiduApp()));
}

class EnkiduApp extends StatelessWidget {
  const EnkiduApp({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    return MaterialApp(
      title: 'Enkidu IQ — إنكيدو',
      debugShowCheckedModeBanner: false,
      locale: s.locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate],
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      builder: (context, child) {
        // Respect the user's accessibility text size but keep layouts usable.
        final mq = MediaQuery.of(context);
        return MediaQuery(data: mq.copyWith(textScaler: mq.textScaler.clamp(minScaleFactor: 0.9, maxScaleFactor: 1.6)), child: child!);
      },
      home: s.loading
          ? const _Splash()
          : s.locked && !s.addingAccount
              ? const ClinicGate()
              : s.addingAccount
                  ? const _AddAccount()
                  : s.signedIn
              ? const HomeShell()
              : s.demoMode
                  ? const LandingScreen()
                  : const LoginScreen(),
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash();
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(child: Image.asset('assets/brand/enkidu-mark.png', width: 96, semanticLabel: 'Enkidu IQ')),
      );
}

/// Sign in another clinic account (e.g. the secretary) on this device.
class _AddAccount extends StatelessWidget {
  const _AddAccount();
  @override
  Widget build(BuildContext context) => Stack(children: [
        const LoginScreen(),
        SafeArea(
          child: Align(
            alignment: AlignmentDirectional.topStart,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: IconButton.filledTonal(icon: const Icon(Icons.close), onPressed: context.read<Session>().cancelAddAccount),
            ),
          ),
        ),
      ]);
}
