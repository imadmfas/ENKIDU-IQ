import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart' show BuildContext;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

/// Bilingual (Arabic/English) printable prescription with a verification QR.
Future<void> printPrescription(BuildContext context, Map<String, dynamic> rx) async {
  final bytes = await buildPrescriptionPdf(rx);
  await Printing.layoutPdf(name: '${rx['rxNumber']}.pdf', onLayout: (_) async => bytes);
}

Future<Uint8List> buildPrescriptionPdf(Map<String, dynamic> rx) async {
  final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/IBMPlexSansArabic-Regular.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/IBMPlexSansArabic-Bold.ttf'));
  final logo = pw.MemoryImage((await rootBundle.load('assets/brand/enkidu-mark.png')).buffer.asUint8List());
  final teal = PdfColor.fromHex('#0B7A72');
  final grey = PdfColor.fromHex('#5B6B7A');

  final patient = rx['patient'] as Map<String, dynamic>;
  final prescriber = (rx['prescriber'] as Map?)?.cast<String, dynamic>() ?? {};
  final org = (rx['org'] as Map?)?.cast<String, dynamic>() ?? {};
  final items = (rx['items'] as List).cast<Map<String, dynamic>>();
  final created = DateTime.parse(rx['createdAt'] as String).toUtc().add(const Duration(hours: 3));
  final age = DateTime.now().year - DateTime.parse(patient['birthDate'] as String).year;

  final doc = pw.Document(theme: pw.ThemeData.withFont(base: regular, bold: bold), title: rx['rxNumber'] as String, author: 'Enkidu IQ');
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a5,
      textDirection: pw.TextDirection.rtl,
      margin: const pw.EdgeInsets.all(28),
      build: (c) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text('${prescriber['name'] ?? ''}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 14)),
              if (prescriber['nameEn'] != null) pw.Text('${prescriber['nameEn']}', textDirection: pw.TextDirection.ltr, style: pw.TextStyle(color: grey, fontSize: 9)),
              pw.Text('${prescriber['specialty'] ?? ''} — إجازة ${prescriber['licenseNumber'] ?? ''}', style: pw.TextStyle(color: grey, fontSize: 9)),
              pw.Text('${org['nameAr'] ?? ''} — ${org['city'] ?? ''}، ${org['governorate'] ?? ''}', style: pw.TextStyle(color: grey, fontSize: 9)),
            ]),
          ),
          pw.Image(logo, width: 40),
        ]),
        pw.Divider(color: teal, thickness: 1.5),
        pw.Row(children: [
          pw.Expanded(child: pw.Text('المريض: ${patient['firstNameAr']} ${patient['lastNameAr']}  —  العمر: $age  —  ${patient['sex'] == 'MALE' ? 'ذكر' : 'أنثى'}', style: const pw.TextStyle(fontSize: 10))),
          pw.Text('${created.year}/${created.month}/${created.day}', style: const pw.TextStyle(fontSize: 10)),
        ]),
        pw.Text('Medical No.: ${patient['enkiduId'] ?? ''}', textDirection: pw.TextDirection.ltr, style: pw.TextStyle(color: grey, fontSize: 9)),
        if (rx['chiefComplaint'] != null || rx['diagnosis'] != null) ...[
          pw.SizedBox(height: 8),
          pw.Container(
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(color: PdfColor.fromHex('#F1F7F6'), borderRadius: pw.BorderRadius.circular(6)),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
              if (rx['chiefComplaint'] != null) _enLine('C/O', '${rx['chiefComplaint']}', teal),
              if (rx['diagnosis'] != null) _enLine('Dx', '${rx['diagnosis']}', teal),
            ]),
          ),
        ],
        pw.SizedBox(height: 12),
        pw.Text('Rx', textAlign: pw.TextAlign.left, textDirection: pw.TextDirection.ltr, style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold, color: teal)),
        pw.SizedBox(height: 6),
        for (var i = 0; i < items.length; i++)
          pw.Container(
            margin: const pw.EdgeInsets.only(bottom: 8),
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColor.fromHex('#E2DED3')), borderRadius: pw.BorderRadius.circular(6)),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
              pw.Text('${i + 1}. ${items[i]['medicationName']}  ${items[i]['strength'] == '-' ? '' : items[i]['strength']}${'${items[i]['medicationName']}'.startsWith('${items[i]['dosageForm']}') ? '' : '  (${items[i]['dosageForm']})'}', textDirection: pw.TextDirection.ltr, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 11)),
              pw.Text('${items[i]['genericName']}', textDirection: pw.TextDirection.ltr, style: pw.TextStyle(color: grey, fontSize: 9)),
              pw.Text('${items[i]['frequency']}  —  for ${items[i]['durationDays']} days${(items[i]['quantity'] as int) > 1 ? '  —  Qty ${items[i]['quantity']}' : ''}${(items[i]['refills'] as int) > 0 ? '  —  Refills ${items[i]['refills']}' : ''}', textDirection: pw.TextDirection.ltr, style: const pw.TextStyle(fontSize: 10)),
              if (items[i]['instructions'] != null) pw.Text('${items[i]['instructions']}', textDirection: pw.TextDirection.ltr, style: const pw.TextStyle(fontSize: 10)),
            ]),
          ),
        if (rx['notes'] != null) pw.Text('ملاحظات: ${rx['notes']}', style: const pw.TextStyle(fontSize: 10)),
        pw.Spacer(),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: rx['qrPayload'] as String, width: 78, height: 78),
          pw.SizedBox(width: 12),
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text('رقم الوصفة: ${rx['rxNumber']}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10)),
              pw.Text('وصفة إلكترونية صادرة عبر منصة إنكيدو — يتحقق الصيدلاني منها بمسح الرمز.', style: pw.TextStyle(color: grey, fontSize: 8)),
              pw.Text('Electronic prescription issued via Enkidu IQ — scan to verify.', textDirection: pw.TextDirection.ltr, style: pw.TextStyle(color: grey, fontSize: 8)),
            ]),
          ),
        ]),
      ]),
    ),
  );
  return doc.save();
}

pw.Widget _enLine(String label, String value, PdfColor color) => pw.Directionality(
      textDirection: pw.TextDirection.ltr,
      child: pw.RichText(
        text: pw.TextSpan(children: [
          pw.TextSpan(text: '$label:  ', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: color, fontSize: 10.5)),
          pw.TextSpan(text: value, style: const pw.TextStyle(fontSize: 10.5)),
        ]),
      ),
    );

Future<void> shareBytes(BuildContext context, Uint8List bytes, String name) => Printing.sharePdf(bytes: bytes, filename: name);
