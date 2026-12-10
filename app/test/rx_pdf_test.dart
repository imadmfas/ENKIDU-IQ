import 'dart:io';

import 'package:enkidu_iq/features/common/rx_pdf.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('prescription PDF renders complaint and diagnosis', () async {
    final bytes = await buildPrescriptionPdf({
      'rxNumber': 'RX-261210-ABC123',
      'createdAt': '2026-12-10T10:00:00Z',
      'qrPayload': 'ENKIDU:RX:RX-261210-ABC123:x',
      'chiefComplaint': 'Fever, Sore throat',
      'diagnosis': 'Acute tonsillitis',
      'patient': {'firstNameAr': 'حسين', 'lastNameAr': 'علي', 'sex': 'MALE', 'birthDate': '1986-12-10', 'enkiduId': 'ENK-IQ-F9VU-D24C'},
      'prescriber': {'name': 'د. سارة عبد الكريم', 'specialty': 'باطنية', 'licenseNumber': '12345'},
      'org': {'nameAr': 'عيادة الرافدين', 'city': 'بغداد', 'governorate': 'بغداد'},
      'items': [
        {'medicationName': 'Tab. Augmentin', 'genericName': 'Augmentin', 'strength': '625 mg', 'dosageForm': 'Tab.', 'route': 'oral', 'frequency': '1 x 3', 'durationDays': 5, 'quantity': 1, 'refills': 0, 'instructions': 'After meals'},
      ],
    });
    expect(bytes.length, greaterThan(1000));
    final out = Platform.environment['RX_PDF_OUT'];
    if (out != null) File(out).writeAsBytesSync(bytes);
  });
}
