import 'package:barcode/barcode.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../core/ui.dart';
import '../patient/booking.dart';
import '../patient/patient_profile.dart';

/// Creates a patient file in the doctor's clinic: full name, medical number, barcode.
class NewPatientFileScreen extends StatefulWidget {
  const NewPatientFileScreen({super.key, required this.orgId});
  final String orgId;
  @override
  State<NewPatientFileScreen> createState() => _NewPatientFileScreenState();
}

class _NewPatientFileScreenState extends State<NewPatientFileScreen> {
  final phone = TextEditingController();
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr(context, 'ملف مريض جديد', 'New patient file'))),
        body: PageBody(maxWidth: 560, children: [
          Text(tr(context, 'يحصل المريض على رقم طبي دائم وباركود يُطبع على بطاقته.', 'The patient gets a permanent medical number and a printable barcode.')),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: DemographicsForm(
                submitLabel: tr(context, 'إنشاء الملف', 'Create file'),
                extra: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: TextField(controller: phone, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: tr(context, 'هاتف المريض (اختياري)', 'Patient phone (optional)'))),
                ),
                onSubmit: (body) async {
                  final r = await guard(context, () => apiOf(context).post('/patients', {...body, 'orgId': widget.orgId, if (phone.text.trim().isNotEmpty) 'phone': phone.text.trim()}));
                  if (r != null && context.mounted) {
                    if ((r as Map)['possibleDuplicate'] == true) {
                      toast(context, tr(context, 'قد يكون للمريض ملف سابق؛ يمكن ربطه برمز QR الخاص به.', 'This patient may already have a file; link it with their QR.'));
                    }
                    Navigator.pop(context, r.cast<String, dynamic>());
                  }
                },
              ),
            ),
          ),
        ]),
      );
}

/// On-screen medical card with Code-128 barcode of the medical number, printable as PDF.
class MedicalCardScreen extends StatelessWidget {
  const MedicalCardScreen({super.key, required this.patient, this.offerBooking = false});
  final Map<String, dynamic> patient;
  final bool offerBooking;

  @override
  Widget build(BuildContext context) {
    final id = patient['enkiduId'] as String;
    final name = '${patient['firstNameAr']} ${patient['lastNameAr']}';
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'البطاقة الطبية', 'Medical card'))),
      body: PageBody(maxWidth: 560, children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const EnkiduMark(size: 32),
                const SizedBox(width: 10),
                Text(tr(context, 'ملف طبي — إنكيدو', 'Medical file — Enkidu'), style: const TextStyle(fontWeight: FontWeight.w700)),
              ]),
              const Divider(height: 26),
              KeyValue(tr(context, 'الاسم الكامل', 'Full name'), name),
              KeyValue(tr(context, 'الرقم الطبي', 'Medical number'), id),
              if (patient['birthDate'] != null) KeyValue(tr(context, 'العمر', 'Age'), '${ageFrom(patient['birthDate'])}'),
              const SizedBox(height: 16),
              Container(
                color: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
                child: Column(children: [
                  SizedBox(height: 70, child: CustomPaint(size: const Size(double.infinity, 70), painter: _BarcodePainter(id))),
                  const SizedBox(height: 4),
                  Text(id, textDirection: TextDirection.ltr, style: const TextStyle(color: Colors.black, letterSpacing: 2, fontWeight: FontWeight.w600)),
                ]),
              ),
            ]),
          ),
        ),
        Wrap(spacing: 10, runSpacing: 10, children: [
          FilledButton.icon(icon: const Icon(Icons.print_rounded), label: Text(tr(context, 'طباعة البطاقة', 'Print card')), onPressed: () => _print(name, id)),
          OutlinedButton.icon(icon: const Icon(Icons.copy), label: Text(tr(context, 'نسخ الرقم', 'Copy number')), onPressed: () => copyText(context, id)),
          if (offerBooking && patient['id'] != null)
            OutlinedButton.icon(
              icon: const Icon(Icons.event_available_rounded),
              label: Text(tr(context, 'حجز موعد له', 'Book a visit')),
              onPressed: () {
                final me = (patient['createdById'] as String?);
                if (me != null) Navigator.push(context, MaterialPageRoute(builder: (_) => DoctorDetail(userId: me, patientId: patient['id'] as String)));
              },
            ),
        ]),
      ]),
    );
  }

  Future<void> _print(String name, String id) async {
    final font = pw.Font.ttf(await rootBundle.load('assets/fonts/IBMPlexSansArabic-Bold.ttf'));
    final logo = pw.MemoryImage((await rootBundle.load('assets/brand/enkidu-mark.png')).buffer.asUint8List());
    final doc = pw.Document(theme: pw.ThemeData.withFont(base: font, bold: font));
    doc.addPage(pw.Page(
      pageFormat: const PdfPageFormat(85.6 * PdfPageFormat.mm, 54 * PdfPageFormat.mm, marginAll: 4 * PdfPageFormat.mm),
      textDirection: pw.TextDirection.rtl,
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        pw.Row(children: [pw.Image(logo, width: 16), pw.SizedBox(width: 4), pw.Text('إنكيدو — ملف طبي', style: pw.TextStyle(fontSize: 8, color: PdfColor.fromHex('#0B7A72')))]),
        pw.SizedBox(height: 6),
        pw.Text(name, style: const pw.TextStyle(fontSize: 12)),
        pw.Spacer(),
        pw.BarcodeWidget(barcode: Barcode.code128(), data: id, height: 34, drawText: true, textStyle: const pw.TextStyle(fontSize: 7)),
      ]),
    ));
    await Printing.layoutPdf(name: '$id.pdf', onLayout: (_) async => doc.save());
  }
}

class _BarcodePainter extends CustomPainter {
  _BarcodePainter(this.data);
  final String data;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.black;
    for (final e in Barcode.code128().make(data, width: size.width, height: size.height, drawText: false)) {
      if (e is BarcodeBar && e.black) canvas.drawRect(Rect.fromLTWH(e.left, e.top, e.width, e.height), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _BarcodePainter old) => old.data != data;
}

