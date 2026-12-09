/**
 * Conservative allergy screen: flags a prescribed medicine whose generic, brand or
 * display name contains (or is contained in) a recorded allergy substance.
 * It is a safety net that can only add warnings; it is not a pharmacological
 * cross-sensitivity engine (e.g. penicillin ↔ cephalosporin) and is labelled as such
 * in the clinician UI. A licensed terminology source is required for that level.
 */
export interface AllergyLike {
  substance: string;
  severity: string;
  source: string;
}
export interface ItemLike {
  medicationName: string;
  genericName: string;
  brandName?: string | null;
}

export function normalizeDrugText(s: string): string {
  return s
    .toLowerCase()
    .normalize('NFKD')
    .replace(/[ً-ٰٟ]/g, '') // Arabic diacritics
    .replace(/[أإآ]/g, 'ا')
    .replace(/ة/g, 'ه')
    .replace(/ى/g, 'ي')
    .replace(/[^a-z0-9؀-ۿ]+/g, ' ')
    .trim();
}

export function findAllergyConflicts(items: ItemLike[], allergies: AllergyLike[]) {
  const out: { medication: string; allergy: string; severity: string; source: string }[] = [];
  for (const a of allergies) {
    const sub = normalizeDrugText(a.substance);
    if (sub.length < 3) continue;
    for (const it of items) {
      const names = [it.medicationName, it.genericName, it.brandName ?? ''].map(normalizeDrugText).filter((n) => n.length >= 3);
      if (names.some((n) => n.includes(sub) || sub.includes(n))) {
        out.push({ medication: it.medicationName, allergy: a.substance, severity: a.severity, source: a.source });
      }
    }
  }
  return out;
}
