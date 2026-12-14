import 'dart:typed_data';

import 'package:enkidu_iq/features/imaging/dicom.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds a tiny explicit-VR little-endian CT image: 2×2, signed 16-bit, intercept -1024.
Uint8List tinyCt({String ts = '1.2.840.10008.1.2.1'}) {
  final b = BytesBuilder();
  b.add(Uint8List(128));
  b.add('DICM'.codeUnits);
  void el(int g, int e, String vr, List<int> v) {
    final long = {'OB', 'OW'}.contains(vr);
    final h = ByteData(long ? 12 : 8)
      ..setUint16(0, g, Endian.little)
      ..setUint16(2, e, Endian.little)
      ..setUint8(4, vr.codeUnitAt(0))
      ..setUint8(5, vr.codeUnitAt(1));
    if (long) {
      h.setUint32(8, v.length, Endian.little);
    } else {
      h.setUint16(6, v.length, Endian.little);
    }
    b.add(h.buffer.asUint8List());
    b.add(v);
  }

  List<int> s(String x) => (x.length.isOdd ? '$x\u0000' : x).codeUnits;
  List<int> u16(int n) => (ByteData(2)..setUint16(0, n, Endian.little)).buffer.asUint8List();
  el(2, 0x10, 'UI', s(ts));
  el(8, 0x60, 'CS', s('CT'));
  el(0x28, 0x10, 'US', u16(2));
  el(0x28, 0x11, 'US', u16(2));
  el(0x28, 0x100, 'US', u16(16));
  el(0x28, 0x103, 'US', u16(1));
  el(0x28, 0x1050, 'DS', s('40'));
  el(0x28, 0x1051, 'DS', s('80'));
  el(0x28, 0x1052, 'DS', s('-1024'));
  final px = ByteData(8);
  for (final (i, hu) in [-1000, 0, 40, 1000].indexed) {
    px.setInt16(i * 2, hu + 1024, Endian.little);
  }
  el(0x7FE0, 0x10, 'OW', px.buffer.asUint8List());
  return b.toBytes();
}

void main() {
  test('decodes an uncompressed CT slice into Hounsfield units', () {
    final img = decodeDicom(tinyCt());
    expect(img.rows, 2);
    expect(img.modality, 'CT');
    expect(img.values.toList(), [-1000, 0, 40, 1000]);
    expect(img.windowCenter, 40);
    final rgba = img.render(center: 40, width: 80);
    expect(rgba[0], 0); // air is black
    expect(rgba[12], 255); // bone is white
  });

  test('reports compressed images instead of drawing garbage', () {
    expect(() => decodeDicom(tinyCt(ts: '1.2.840.10008.1.2.4.50')), throwsA(isA<DicomException>().having((e) => e.code, 'code', 'COMPRESSED')));
    expect(looksLikeDicom(Uint8List(10)), isFalse);
  });
}
