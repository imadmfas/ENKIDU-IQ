import 'package:material_ui/material_ui.dart';

/// Shared vocabulary for the dental workspace (FDI numbering, conditions, procedures).

class ToothCondition {
  const ToothCondition(this.code, this.ar, this.en, this.color, this.badge);
  final String code, ar, en, badge;
  final Color color;
}

const toothConditions = <ToothCondition>[
  ToothCondition('SOUND', 'سليم', 'Sound', Color(0xFFF4F1EA), ''),
  ToothCondition('CARIES', 'تسوس / خراج', 'Caries', Color(0xFFE53950), 'CAR'),
  ToothCondition('FILLED', 'حشوة', 'Filling', Color(0xFF29A8E0), 'FIL'),
  ToothCondition('ROOT_CANAL', 'علاج عصب', 'Root canal', Color(0xFF8E44D8), 'RCT'),
  ToothCondition('CROWN', 'تاج', 'Crown', Color(0xFFF2A516), 'CRN'),
  ToothCondition('BRIDGE', 'جسر', 'Bridge', Color(0xFFD9822B), 'BRG'),
  ToothCondition('IMPLANT', 'زراعة', 'Implant', Color(0xFF16A085), 'IMP'),
  ToothCondition('MISSING', 'مفقود / مقلوع', 'Missing', Color(0xFF8C959F), 'X'),
  ToothCondition('FRACTURED', 'كسر', 'Fracture', Color(0xFFC0392B), 'FRX'),
  ToothCondition('MOBILE', 'متحرك', 'Mobile', Color(0xFFB5651D), 'MOB'),
  ToothCondition('IMPACTED', 'مطمور', 'Impacted', Color(0xFF5D6D7E), 'IMC'),
  ToothCondition('NEEDS_EXTRACTION', 'يحتاج قلع', 'To extract', Color(0xFF7B241C), 'EXT'),
];

ToothCondition conditionOf(String? code) => toothConditions.firstWhere((c) => c.code == code, orElse: () => toothConditions.first);

class DentalProcedure {
  const DentalProcedure(this.code, this.ar, this.en, this.sessions);
  final String code, ar, en;
  final int sessions;
}

const dentalProcedures = <DentalProcedure>[
  DentalProcedure('EXAM', 'فحص واستشارة', 'Examination', 1),
  DentalProcedure('SCALING', 'تنظيف وتلميع', 'Scaling & polishing', 1),
  DentalProcedure('FILLING', 'حشوة تجميلية', 'Composite filling', 1),
  DentalProcedure('RCT', 'علاج عصب وقنوات جذرية', 'Root canal treatment', 3),
  DentalProcedure('RETREATMENT', 'إعادة علاج عصب', 'RCT retreatment', 3),
  DentalProcedure('PULPOTOMY', 'بتر لب (أطفال)', 'Pulpotomy', 1),
  DentalProcedure('EXTRACTION', 'قلع', 'Extraction', 1),
  DentalProcedure('SURGICAL_EXTRACTION', 'قلع جراحي', 'Surgical extraction', 1),
  DentalProcedure('CROWN', 'تاج (زيركون / خزف)', 'Crown', 2),
  DentalProcedure('BRIDGE', 'جسر', 'Bridge', 3),
  DentalProcedure('IMPLANT', 'زراعة', 'Implant', 4),
  DentalProcedure('VENEER', 'قشور تجميلية', 'Veneer', 2),
  DentalProcedure('WHITENING', 'تبييض', 'Whitening', 1),
  DentalProcedure('DENTURE', 'طقم متحرك', 'Denture', 4),
  DentalProcedure('ORTHO', 'تقويم', 'Orthodontics', 12),
  DentalProcedure('FLUORIDE', 'فلورايد', 'Fluoride', 1),
  DentalProcedure('SEALANT', 'سد شقوق', 'Fissure sealant', 1),
  DentalProcedure('XRAY', 'أشعة', 'X-ray', 1),
  DentalProcedure('OTHER', 'إجراء آخر', 'Other', 1),
];

DentalProcedure procedureOf(String? code) => dentalProcedures.firstWhere((p) => p.code == code, orElse: () => dentalProcedures.last);

const dentalDiagnoses = [
  'Reversible pulpitis',
  'Irreversible pulpitis',
  'Pulp necrosis',
  'Periapical abscess',
  'Deep caries',
  'Interproximal caries',
  'Fractured tooth',
  'Impacted third molar',
  'Pericoronitis',
  'Gingivitis',
  'Chronic periodontitis',
  'Dentin hypersensitivity',
  'Non-restorable tooth',
  'Missing tooth',
];

const dentalComplaints = ['Toothache', 'Sensitivity to cold', 'Swelling', 'Bleeding gums', 'Broken tooth', 'Bad breath', 'Pain on chewing', 'Loose tooth', 'Wisdom tooth pain', 'Check-up', 'Cosmetic'];

/// One-tap dental medicines: (name, strength, form, frequency, days, instructions).
const dentalQuickMeds = <(String, String, String, String, int, String?)>[
  ('Augmentin', '1 g', 'Tab.', '1 x 2', 7, 'After meals'),
  ('Amoxicillin', '500 mg', 'Cap.', '1 x 3', 5, null),
  ('Flagyl', '500 mg', 'Tab.', '1 x 3', 5, 'After meals'),
  ('Dalacin C', '300 mg', 'Cap.', '1 x 3', 5, null),
  ('Brufen', '600 mg', 'Tab.', '1 x 3', 3, 'After meals, when needed'),
  ('Cataflam', '50 mg', 'Tab.', '1 x 2', 3, 'After meals'),
  ('Paracetamol', '500 mg', 'Tab.', '1 x 3', 3, 'When needed'),
  ('Chlorhexidine 0.12% mouthwash', '-', 'Mouthwash', '1 x 2', 7, 'Rinse 30 s, do not swallow'),
  ('Oral anaesthetic gel', '-', 'Gel', '1 x 3', 3, 'Apply on the gum'),
];

const postOpInstructions = [
  'لا تتناول الطعام أو الشراب الساخن لمدة ساعتين بعد العلاج.',
  'اضغط على قطعة الشاش 30 دقيقة بعد القلع ولا تبصق بقوة.',
  'لا تمضمض في اليوم الأول بعد القلع، ثم مضمضة بماء دافئ وملح.',
  'تجنب التدخين والمشروبات الغازية 48 ساعة.',
  'التزم بالمضاد الحيوي كاملًا حتى نهاية المدة.',
  'استعمل الفرشاة والخيط برفق حول السن المعالج.',
];

bool isPermanent(int tooth) => tooth ~/ 10 <= 4;
bool isPosterior(int tooth) => isPermanent(tooth) ? tooth % 10 >= 4 : tooth % 10 >= 4;

/// Arabic / English tooth name from its FDI number.
(String, String) toothName(int tooth) {
  final q = tooth ~/ 10, t = tooth % 10;
  final upper = q == 1 || q == 2 || q == 5 || q == 6;
  final right = q == 1 || q == 4 || q == 5 || q == 8;
  const permAr = ['', 'قاطعة مركزية', 'قاطعة جانبية', 'ناب', 'ضاحك أول', 'ضاحك ثانٍ', 'رحى أولى', 'رحى ثانية', 'ضرس العقل'];
  const permEn = ['', 'Central incisor', 'Lateral incisor', 'Canine', 'First premolar', 'Second premolar', 'First molar', 'Second molar', 'Third molar'];
  const primAr = ['', 'قاطعة مركزية لبنية', 'قاطعة جانبية لبنية', 'ناب لبني', 'رحى أولى لبنية', 'رحى ثانية لبنية'];
  const primEn = ['', 'Primary central incisor', 'Primary lateral incisor', 'Primary canine', 'Primary first molar', 'Primary second molar'];
  final perm = q <= 4;
  final ar = '${perm ? permAr[t] : primAr[t]} ${upper ? 'علوية' : 'سفلية'} ${right ? 'يمنى' : 'يسرى'}';
  final en = '${upper ? 'Upper' : 'Lower'} ${right ? 'right' : 'left'} ${(perm ? permEn[t] : primEn[t]).toLowerCase()}';
  return (ar, en);
}

/// Display order of each quadrant as seen facing the patient.
List<int> quadrant(int q, {required bool adult}) {
  final n = adult ? 8 : 5;
  final base = adult ? q * 10 : (q + 4) * 10;
  final teeth = [for (var i = 1; i <= n; i++) base + i];
  // patient's right (Q1, Q4) is on the viewer's left: show from the back tooth to the midline
  return (q == 1 || q == 4) ? teeth.reversed.toList() : teeth;
}
