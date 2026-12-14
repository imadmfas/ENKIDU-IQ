/**
 * Builds small synthetic DICOM images (no real patient data) for the demo:
 * an axial head CT phantom and a brain MRI phantom, 256×256, uncompressed,
 * explicit VR little endian — the same layout most CT/MR scanners export.
 */

type El = { group: number; element: number; vr: string; value: Buffer };

const LONG_VR = new Set(['OB', 'OW', 'OF', 'SQ', 'UT', 'UN']);

function pad(b: Buffer, vr: string) {
  if (b.length % 2 === 0) return b;
  return Buffer.concat([b, Buffer.from([vr === 'UI' || vr === 'OB' ? 0 : 0x20])]);
}
const str = (vr: string, s: string) => pad(Buffer.from(s, 'latin1'), vr);
const us = (n: number) => {
  const b = Buffer.alloc(2);
  b.writeUInt16LE(n);
  return b;
};
const ul = (n: number) => {
  const b = Buffer.alloc(4);
  b.writeUInt32LE(n);
  return b;
};

function encode(els: El[]) {
  const parts: Buffer[] = [];
  for (const e of els.sort((a, b) => a.group - b.group || a.element - b.element)) {
    const head = Buffer.alloc(LONG_VR.has(e.vr) ? 12 : 8);
    head.writeUInt16LE(e.group, 0);
    head.writeUInt16LE(e.element, 2);
    head.write(e.vr, 4, 'latin1');
    if (LONG_VR.has(e.vr)) head.writeUInt32LE(e.value.length, 8);
    else head.writeUInt16LE(e.value.length, 6);
    parts.push(head, e.value);
  }
  return Buffer.concat(parts);
}

/** Deterministic pseudo-random noise so the phantom looks like a scan. */
function noise(seed: number) {
  let x = seed;
  return () => {
    x = (x * 1103515245 + 12345) & 0x7fffffff;
    return x / 0x7fffffff - 0.5;
  };
}

const inEllipse = (x: number, y: number, cx: number, cy: number, rx: number, ry: number) => ((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2 <= 1;

function headCt(size: number) {
  const px = Buffer.alloc(size * size * 2);
  const rnd = noise(7);
  const c = size / 2;
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      let hu = -1000; // air
      if (inEllipse(x, y, c, c, size * 0.4, size * 0.46)) hu = 40; // scalp / soft tissue
      if (inEllipse(x, y, c, c, size * 0.37, size * 0.43)) hu = 900; // skull
      if (inEllipse(x, y, c, c, size * 0.33, size * 0.39)) hu = 32; // brain
      if (inEllipse(x, y, c, c - size * 0.02, size * 0.27, size * 0.33) && !inEllipse(x, y, c, c - size * 0.02, size * 0.24, size * 0.3)) hu = 26; // grey matter ring
      if (inEllipse(x, y, c - size * 0.06, c - size * 0.03, size * 0.035, size * 0.11) || inEllipse(x, y, c + size * 0.06, c - size * 0.03, size * 0.035, size * 0.11)) hu = 6; // ventricles
      if (Math.abs(x - c) < 1.2 && inEllipse(x, y, c, c, size * 0.33, size * 0.39)) hu = 60; // falx
      if (inEllipse(x, y, c + size * 0.14, c + size * 0.12, size * 0.04, size * 0.035)) hu = 70; // a small hyperdense focus
      if (hu > -1000) hu += Math.round(rnd() * 8);
      px.writeInt16LE(hu + 1024, (y * size + x) * 2);
    }
  }
  return px;
}

function brainMr(size: number) {
  const px = Buffer.alloc(size * size * 2);
  const rnd = noise(11);
  const c = size / 2;
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      let v = 0;
      if (inEllipse(x, y, c, c, size * 0.4, size * 0.46)) v = 520; // fat / scalp bright on T1
      if (inEllipse(x, y, c, c, size * 0.37, size * 0.43)) v = 60; // cortical bone dark
      if (inEllipse(x, y, c, c, size * 0.33, size * 0.39)) v = 330; // grey matter
      if (inEllipse(x, y, c, c, size * 0.25, size * 0.31)) v = 430; // white matter
      if (inEllipse(x, y, c - size * 0.06, c - size * 0.03, size * 0.035, size * 0.11) || inEllipse(x, y, c + size * 0.06, c - size * 0.03, size * 0.035, size * 0.11)) v = 90; // CSF dark on T1
      if (v > 0) v = Math.max(0, v + Math.round(rnd() * 30));
      px.writeUInt16LE(v, (y * size + x) * 2);
    }
  }
  return px;
}

export function phantomDicom(kind: 'CT' | 'MR', uidRoot = '2.25.' + Date.now()) {
  const size = 256;
  const sopClass = kind === 'CT' ? '1.2.840.10008.5.1.4.1.1.2' : '1.2.840.10008.5.1.4.1.1.4';
  const sopInstance = `${uidRoot}.${kind === 'CT' ? 1 : 2}`;
  const ts = '1.2.840.10008.1.2.1';
  const metaBody = encode([
    { group: 2, element: 1, vr: 'OB', value: Buffer.from([0, 1]) },
    { group: 2, element: 2, vr: 'UI', value: str('UI', sopClass) },
    { group: 2, element: 3, vr: 'UI', value: str('UI', sopInstance) },
    { group: 2, element: 0x10, vr: 'UI', value: str('UI', ts) },
  ]);
  const meta = Buffer.concat([encode([{ group: 2, element: 0, vr: 'UL', value: ul(metaBody.length) }]), metaBody]);
  const ct = kind === 'CT';
  const data = encode([
    { group: 8, element: 0x16, vr: 'UI', value: str('UI', sopClass) },
    { group: 8, element: 0x18, vr: 'UI', value: str('UI', sopInstance) },
    { group: 8, element: 0x60, vr: 'CS', value: str('CS', kind) },
    { group: 8, element: 0x1030, vr: 'LO', value: str('LO', ct ? 'DEMO HEAD CT (SYNTHETIC)' : 'DEMO BRAIN MRI T1 (SYNTHETIC)') },
    { group: 0x10, element: 0x10, vr: 'PN', value: str('PN', 'DEMO^PHANTOM') },
    { group: 0x28, element: 2, vr: 'US', value: us(1) },
    { group: 0x28, element: 4, vr: 'CS', value: str('CS', 'MONOCHROME2') },
    { group: 0x28, element: 0x10, vr: 'US', value: us(size) },
    { group: 0x28, element: 0x11, vr: 'US', value: us(size) },
    { group: 0x28, element: 0x100, vr: 'US', value: us(16) },
    { group: 0x28, element: 0x101, vr: 'US', value: us(ct ? 12 : 16) },
    { group: 0x28, element: 0x102, vr: 'US', value: us(ct ? 11 : 15) },
    { group: 0x28, element: 0x103, vr: 'US', value: us(ct ? 1 : 0) },
    { group: 0x28, element: 0x1050, vr: 'DS', value: str('DS', ct ? '40' : '300') },
    { group: 0x28, element: 0x1051, vr: 'DS', value: str('DS', ct ? '80' : '600') },
    { group: 0x28, element: 0x1052, vr: 'DS', value: str('DS', ct ? '-1024' : '0') },
    { group: 0x28, element: 0x1053, vr: 'DS', value: str('DS', '1') },
    { group: 0x7fe0, element: 0x10, vr: 'OW', value: ct ? headCt(size) : brainMr(size) },
  ]);
  return Buffer.concat([Buffer.alloc(128), Buffer.from('DICM', 'latin1'), meta, data]);
}
