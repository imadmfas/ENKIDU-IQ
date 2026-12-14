import 'dart:typed_data';

/// A decoded single-frame greyscale DICOM image (CT, MR, X-ray, …).
class DicomImage {
  DicomImage({required this.rows, required this.cols, required this.values, required this.windowCenter, required this.windowWidth, this.modality, this.description, this.monochrome1 = false});
  final int rows;
  final int cols;

  /// Pixel values after rescale (Hounsfield units for CT).
  final Float32List values;
  final double windowCenter;
  final double windowWidth;
  final String? modality;
  final String? description;
  final bool monochrome1;

  /// Greyscale → RGBA bytes for the given window.
  Uint8List render({required double center, required double width, bool invert = false}) {
    final out = Uint8List(rows * cols * 4);
    final lo = center - width / 2;
    final scale = 255 / (width <= 1 ? 1 : width);
    final flip = invert != monochrome1;
    for (var i = 0; i < values.length; i++) {
      var g = ((values[i] - lo) * scale).round();
      if (g < 0) g = 0;
      if (g > 255) g = 255;
      if (flip) g = 255 - g;
      final o = i * 4;
      out[o] = g;
      out[o + 1] = g;
      out[o + 2] = g;
      out[o + 3] = 255;
    }
    return out;
  }
}

class DicomException implements Exception {
  DicomException(this.code);

  /// NOT_DICOM | COMPRESSED | UNSUPPORTED | CORRUPT
  final String code;
  @override
  String toString() => 'DicomException($code)';
}

bool looksLikeDicom(Uint8List b) => b.length > 132 && b[128] == 0x44 && b[129] == 0x49 && b[130] == 0x43 && b[131] == 0x4D;

const _longVr = {'OB', 'OW', 'OF', 'SQ', 'UT', 'UN', 'OD', 'OL', 'UC', 'UR', 'OV'};
const _uncompressed = {'1.2.840.10008.1.2', '1.2.840.10008.1.2.1'};

/// Minimal parser for uncompressed little-endian DICOM (explicit or implicit VR).
/// Compressed transfer syntaxes (JPEG, JPEG 2000, RLE) are reported, not decoded.
DicomImage decodeDicom(Uint8List bytes) {
  if (!looksLikeDicom(bytes)) throw DicomException('NOT_DICOM');
  final bd = ByteData.sublistView(bytes);
  var pos = 132;
  String transferSyntax = '1.2.840.10008.1.2.1';
  bool explicit = true;
  int rows = 0, cols = 0, bitsAllocated = 16, pixelRepresentation = 0, samples = 1;
  double slope = 1, intercept = 0;
  double? wc, ww;
  String? photometric, modality, description;
  Uint8List? pixels;

  String str(int off, int len) => String.fromCharCodes(bytes.sublist(off, off + len)).replaceAll('\u0000', '').trim();
  double? num(String s) => double.tryParse(s.split('\\').first.trim());

  bool inMeta = true;
  while (pos + 8 <= bytes.length) {
    final group = bd.getUint16(pos, Endian.little);
    final element = bd.getUint16(pos + 2, Endian.little);
    if (inMeta && group != 0x0002) {
      inMeta = false;
      explicit = transferSyntax != '1.2.840.10008.1.2';
    }
    final useExplicit = inMeta || explicit;
    String vr = '';
    int len;
    int valueOff;
    if (useExplicit) {
      vr = String.fromCharCodes(bytes.sublist(pos + 4, pos + 6));
      if (_longVr.contains(vr)) {
        len = bd.getUint32(pos + 8, Endian.little);
        valueOff = pos + 12;
      } else {
        len = bd.getUint16(pos + 6, Endian.little);
        valueOff = pos + 8;
      }
    } else {
      len = bd.getUint32(pos + 4, Endian.little);
      valueOff = pos + 8;
    }
    // Items / sequences of undefined length: step inside and keep scanning.
    if (len == 0xFFFFFFFF) {
      if (group == 0x7FE0 && element == 0x0010) throw DicomException('COMPRESSED');
      pos = valueOff;
      continue;
    }
    if (group == 0xFFFE) {
      pos = valueOff;
      continue;
    }
    if (valueOff + len > bytes.length) {
      if (group == 0x7FE0) throw DicomException('CORRUPT');
      break;
    }
    if (vr == 'SQ') {
      pos = valueOff; // walk through defined-length sequences element by element
      continue;
    }
    int u16() => bd.getUint16(valueOff, Endian.little);
    switch ((group << 16) | element) {
      case 0x00020010:
        transferSyntax = str(valueOff, len);
      case 0x00080060:
        modality = str(valueOff, len);
      case 0x00081030:
        description = str(valueOff, len);
      case 0x0008103E:
        description ??= str(valueOff, len);
      case 0x00280002:
        samples = u16();
      case 0x00280004:
        photometric = str(valueOff, len);
      case 0x00280010:
        rows = u16();
      case 0x00280011:
        cols = u16();
      case 0x00280100:
        bitsAllocated = u16();
      case 0x00280103:
        pixelRepresentation = u16();
      case 0x00281050:
        wc = num(str(valueOff, len));
      case 0x00281051:
        ww = num(str(valueOff, len));
      case 0x00281052:
        intercept = num(str(valueOff, len)) ?? 0;
      case 0x00281053:
        slope = num(str(valueOff, len)) ?? 1;
      case 0x7FE00010:
        pixels = bytes.sublist(valueOff, valueOff + len);
    }
    if (pixels != null) break;
    pos = valueOff + len;
  }
  if (!_uncompressed.contains(transferSyntax)) throw DicomException('COMPRESSED');
  if (pixels == null || rows == 0 || cols == 0) throw DicomException('CORRUPT');
  if (samples != 1 || (bitsAllocated != 8 && bitsAllocated != 16)) throw DicomException('UNSUPPORTED');

  final n = rows * cols;
  final px = pixels;
  final need = n * (bitsAllocated ~/ 8);
  if (px.length < need) throw DicomException('CORRUPT');
  final values = Float32List(n);
  final pd = ByteData.sublistView(px);
  double mn = double.infinity, mx = -double.infinity;
  for (var i = 0; i < n; i++) {
    final raw = bitsAllocated == 8 ? px[i] : (pixelRepresentation == 1 ? pd.getInt16(i * 2, Endian.little) : pd.getUint16(i * 2, Endian.little));
    final v = raw * slope + intercept;
    values[i] = v;
    if (v < mn) mn = v;
    if (v > mx) mx = v;
  }
  return DicomImage(
    rows: rows,
    cols: cols,
    values: values,
    windowCenter: wc ?? (mn + mx) / 2,
    windowWidth: ww ?? (mx - mn).clamp(1, double.infinity),
    modality: modality,
    description: description,
    monochrome1: photometric == 'MONOCHROME1',
  );
}
