import 'dart:io';

import 'package:enkidu_iq/features/dental/dental_data.dart';
import 'package:enkidu_iq/features/dental/dental_modules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('FDI quadrants read from the back tooth to the midline on the patient right', () {
    expect(quadrant(1, adult: true), [18, 17, 16, 15, 14, 13, 12, 11]);
    expect(quadrant(2, adult: true), [21, 22, 23, 24, 25, 26, 27, 28]);
    expect(quadrant(4, adult: false), [85, 84, 83, 82, 81]);
    expect(toothName(48).$2, 'Lower right third molar');
    expect(toothName(61).$1, contains('لبنية'));
  });

  test('treatment plan PDF renders', () async {
    final bytes = await buildTreatmentPlanPdf(
      patient: {'firstNameAr': 'مريم', 'lastNameAr': 'عبد الله', 'enkiduId': 'ENK-IQ-DENT-0021'},
      dentist: 'د. مريم الجبوري',
      treatments: [
        {'procedure': 'RCT', 'tooth': 16, 'diagnosis': 'Irreversible pulpitis', 'feeIqd': 150000, 'paidIqd': 50000, 'sessionsPlanned': 3, 'sessionsDone': 1, 'status': 'IN_PROGRESS'},
        {'procedure': 'CROWN', 'tooth': 36, 'feeIqd': 200000, 'paidIqd': 0, 'sessionsPlanned': 2, 'sessionsDone': 0, 'status': 'PLANNED'},
      ],
    );
    expect(bytes.length, greaterThan(1000));
    final out = Platform.environment['PLAN_PDF_OUT'];
    if (out != null) File(out).writeAsBytesSync(bytes);
  });
}
