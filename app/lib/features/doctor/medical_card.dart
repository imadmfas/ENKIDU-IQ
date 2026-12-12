import 'package:barcode/barcode.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../core/ui.dart';
import '../patient/booking.dart';
import '../dental/dental_chart.dart';
import 'patient_chart.dart';

/// Quick walk-in file: name, sex, age, optional phone. On save the medical number is
/// issued and the doctor lands straight on the prescription.
class NewPatientFileScreen extends StatefulWidget {
  const NewPatientFileScreen({super.key, required this.orgId, this.dental = false});
  final String orgId;
  final bool dental;
  @override
  State<NewPatientFileScreen> createState() => _NewPatientFileScreenState();
}

class _NewPatientFileScreenState extends State<NewPatientFileScreen> {
  final first = TextEditingController();
  final last = TextEditingController();
  final age = TextEditingController();
  final phone = TextEditingController();
  String sex = 'MALE';
  bool busy = false;

  Future<void> _save() async {
    final a = int.tryParse(age.text.trim());
    if (first.text.trim().length < 2 || last.text.trim().length < 2 || a == null || a < 0 || a > 120) {
      toast(context, tr(context, 'اكتب الاسم واسم العائلة والعمر', 'Enter first name, family name and age'), error: true);
      return;
    }
    setState(() => busy = true);
    // The file is opened as a walk-in visit already with the doctor, so the visit,
    // its fee and the queue all stay in the clinic's day.
    final r = await guard(context, () => apiOf(context).post('/clinic/walk-in', {
          'orgId': widget.orgId,
          'startNow': true,
          'visitType': 'NEW',
          'patient': {
            'firstNameAr': first.text.trim(),
            'lastNameAr': last.text.trim(),
            'sex': sex,
            'ageYears': a,
            if (phone.text.trim().isNotEmpty) 'phone': phone.text.trim(),
          },
        }));
    if (!mounted) return;
    setState(() => busy = false);
    if (r == null) return;
    final v = (r as Map).cast<String, dynamic>();
    if (v['newFile'] == false) toast(context, tr(context, 'لهذا الهاتف ملف سابق في عيادتك؛ فُتح الملف نفسه.', 'Existing file for this phone was opened.'));
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => widget.dental
            ? DentalChartScreen(patientId: v['patientId'] as String, appointment: v, newPatient: v['newFile'] == true)
            : PrescriptionComposer(patientId: v['patientId'] as String, orgId: widget.orgId, newPatient: v['newFile'] == true, dental: false),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr(context, 'ملف مريض جديد', 'New patient file'))),
        body: PageBody(maxWidth: 560, children: [
          Text(widget.dental ? tr(context, 'بعد الحفظ يتولّد الرقم الطبي والباركود، ويُفتح مخطط الأسنان مباشرة.', 'Saving issues the medical number and opens the dental chart.') : tr(context, 'بعد الحفظ يتولّد الرقم الطبي والباركود، وتنتقل مباشرة إلى الراجيتة.', 'Saving issues the medical number and opens the prescription.')),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(child: TextField(controller: first, autofocus: true, textInputAction: TextInputAction.next, decoration: InputDecoration(labelText: tr(context, 'الاسم', 'First name')))),
                  const SizedBox(width: 10),
                  Expanded(child: TextField(controller: last, textInputAction: TextInputAction.next, decoration: InputDecoration(labelText: tr(context, 'اسم الأب أو العائلة', 'Family name')))),
                ]),
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(
                    child: SegmentedButton<String>(
                      segments: [
                        ButtonSegment(value: 'MALE', label: Text(tr(context, 'ذكر', 'Male'))),
                        ButtonSegment(value: 'FEMALE', label: Text(tr(context, 'أنثى', 'Female'))),
                      ],
                      selected: {sex},
                      onSelectionChanged: (v) => setState(() => sex = v.first),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 110,
                    child: TextField(controller: age, keyboardType: TextInputType.number, textInputAction: TextInputAction.next, decoration: InputDecoration(labelText: tr(context, 'العمر', 'Age'), suffixText: tr(context, 'سنة', 'y'))),
                  ),
                ]),
                const SizedBox(height: 14),
                TextField(controller: phone, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: tr(context, 'الهاتف (اختياري)', 'Phone (optional)'))),
                const SizedBox(height: 18),
                FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  onPressed: busy ? null : _save,
                  icon: const Icon(Icons.arrow_forward_rounded),
                  label: Text(widget.dental ? tr(context, 'حفظ وفتح مخطط الأسنان', 'Save & open dental chart') : tr(context, 'حفظ والانتقال إلى الراجيتة', 'Save & write prescription')),
                ),
              ]),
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

