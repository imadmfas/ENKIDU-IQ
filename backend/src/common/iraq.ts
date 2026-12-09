/** Iraq-specific helpers: phone numbers, governorates, local time (Asia/Baghdad, UTC+3, no DST). */

export const BAGHDAD_OFFSET_MINUTES = 180;

export const GOVERNORATES = [
  'بغداد', 'البصرة', 'نينوى', 'أربيل', 'السليمانية', 'دهوك', 'كركوك', 'الأنبار', 'بابل', 'كربلاء',
  'النجف', 'واسط', 'صلاح الدين', 'ديالى', 'ذي قار', 'ميسان', 'المثنى', 'القادسية', 'حلبجة',
] as const;

/**
 * Normalises Iraqi mobile numbers to E.164 (+9647XXXXXXXXX).
 * Accepts 07XXXXXXXXX, 7XXXXXXXXX, 9647XXXXXXXXX, +9647XXXXXXXXX, 009647…, with Arabic-Indic digits.
 * Returns null when the input is not a valid Iraqi mobile number.
 */
export function normalizeIraqiMobile(input: string): string | null {
  if (!input) return null;
  let s = input
    .replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660))
    .replace(/[۰-۹]/g, (d) => String(d.charCodeAt(0) - 0x06f0))
    .replace(/[\s\-()]/g, '');
  if (s.startsWith('+')) s = s.slice(1);
  if (s.startsWith('00')) s = s.slice(2);
  if (s.startsWith('964')) s = s.slice(3);
  if (s.startsWith('0')) s = s.slice(1);
  // Iraqi mobiles: 10 digits starting with 7 (75x, 77x, 78x, 79x …)
  if (!/^7[3-9]\d{8}$/.test(s)) return null;
  return `+964${s}`;
}

/** Converts a UTC instant to Baghdad wall-clock parts. */
export function toBaghdad(d: Date) {
  const local = new Date(d.getTime() + BAGHDAD_OFFSET_MINUTES * 60_000);
  return {
    year: local.getUTCFullYear(),
    month: local.getUTCMonth() + 1,
    day: local.getUTCDate(),
    weekday: local.getUTCDay(),
    minuteOfDay: local.getUTCHours() * 60 + local.getUTCMinutes(),
    hhmm: `${String(local.getUTCHours()).padStart(2, '0')}:${String(local.getUTCMinutes()).padStart(2, '0')}`,
    dateStr: local.toISOString().slice(0, 10),
    period: local.toISOString().slice(0, 7),
  };
}

/** Builds the UTC instant for a Baghdad local date (YYYY-MM-DD) and minute of day. */
export function fromBaghdad(dateStr: string, minuteOfDay: number): Date {
  const [y, m, d] = dateStr.split('-').map(Number);
  return new Date(Date.UTC(y, m - 1, d, 0, minuteOfDay) - BAGHDAD_OFFSET_MINUTES * 60_000);
}

export function baghdadDayRange(dateStr: string): { from: Date; to: Date } {
  return { from: fromBaghdad(dateStr, 0), to: fromBaghdad(dateStr, 24 * 60) };
}

export function isValidDateStr(s: string): boolean {
  return /^\d{4}-\d{2}-\d{2}$/.test(s) && !Number.isNaN(Date.parse(s));
}
