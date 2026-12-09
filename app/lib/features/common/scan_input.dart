import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/ui.dart';

bool get cameraScanSupported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

/// Reads an Enkidu QR code: camera on phones, paste/type everywhere else.
Future<String?> scanOrPasteCode(BuildContext context, {required String title}) async {
  if (cameraScanSupported) {
    final useCamera = await showModalBottomSheet<bool>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.qr_code_scanner), title: Text(tr(context, 'مسح بالكاميرا', 'Scan with camera')), onTap: () => Navigator.pop(c, true)),
          ListTile(leading: const Icon(Icons.keyboard), title: Text(tr(context, 'لصق الرمز', 'Paste the code')), onTap: () => Navigator.pop(c, false)),
        ]),
      ),
    );
    if (useCamera == null || !context.mounted) return null;
    if (useCamera) return Navigator.push<String>(context, MaterialPageRoute(builder: (_) => _ScannerPage(title: title)));
  }
  if (!context.mounted) return null;
  return promptText(context, title, hint: 'ENKIDU:…', minLength: 10);
}

class _ScannerPage extends StatefulWidget {
  const _ScannerPage({required this.title});
  final String title;
  @override
  State<_ScannerPage> createState() => _ScannerPageState();
}

class _ScannerPageState extends State<_ScannerPage> {
  bool done = false;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: MobileScanner(
          onDetect: (capture) {
            final v = capture.barcodes.firstOrNull?.rawValue;
            if (v != null && v.startsWith('ENKIDU:') && !done) {
              done = true;
              Navigator.pop(context, v);
            }
          },
        ),
      );
}
