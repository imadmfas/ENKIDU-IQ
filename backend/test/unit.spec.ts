import { canonical, chainHash } from '../src/audit/audit.service';
import { fromBaghdad, normalizeIraqiMobile, toBaghdad } from '../src/common/iraq';
import { computeSettlement } from '../src/finance/ledger.service';
import { findAllergyConflicts } from '../src/prescriptions/allergy-check';
import { parseRxCode, remainingQty } from '../src/prescriptions/prescriptions.controller';

describe('Iraqi phone numbers', () => {
  it.each([
    ['07701234567', '+9647701234567'],
    ['7701234567', '+9647701234567'],
    ['+964 770 123 4567', '+9647701234567'],
    ['009647801234567', '+9647801234567'],
    ['٠٧٧٠١٢٣٤٥٦٧', '+9647701234567'],
  ])('%s → %s', (input, out) => expect(normalizeIraqiMobile(input)).toBe(out));

  it.each(['0770123456', '+14155550000', '06123456789', '', 'abc'])('rejects %s', (input) => expect(normalizeIraqiMobile(input)).toBeNull());
});

describe('Baghdad time', () => {
  it('converts local wall time to UTC (+03:00, no DST)', () => {
    expect(fromBaghdad('2026-12-10', 9 * 60).toISOString()).toBe('2026-12-10T06:00:00.000Z');
    expect(toBaghdad(new Date('2026-12-31T22:30:00Z')).dateStr).toBe('2027-01-01');
    expect(toBaghdad(new Date('2026-07-01T21:00:00Z')).hhmm).toBe('00:00');
  });
});

describe('settlement arithmetic (contract art. 5)', () => {
  it('matches the contract worked example', () => {
    const r = computeSettlement({ revenueIqd: 1_000_000n, deductionsIqd: 200_000n, firstPartyBps: 7000, recoveryBps: 0, principalIqd: 1_500_000n, recoveredSoFarIqd: 0n });
    expect(r).toEqual({ netIqd: 800_000n, recoveryIqd: 0n, distributableIqd: 800_000n, firstPartyIqd: 560_000n, secondPartyIqd: 240_000n });
  });

  it('withholds investment recovery before the split and stops at the principal', () => {
    const r = computeSettlement({ revenueIqd: 1_000_000n, deductionsIqd: 0n, firstPartyBps: 7000, recoveryBps: 5000, principalIqd: 1_500_000n, recoveredSoFarIqd: 1_200_000n });
    expect(r.recoveryIqd).toBe(300_000n);
    expect(r.distributableIqd).toBe(700_000n);
    expect(r.firstPartyIqd + r.secondPartyIqd).toBe(700_000n);
  });

  it('distributes nothing when the month made a loss', () => {
    const r = computeSettlement({ revenueIqd: 100n, deductionsIqd: 500n, firstPartyBps: 7000, recoveryBps: 5000, principalIqd: 1_500_000n, recoveredSoFarIqd: 0n });
    expect(r.netIqd).toBe(-400n);
    expect(r.firstPartyIqd).toBe(0n);
    expect(r.secondPartyIqd).toBe(0n);
  });

  it('shares always sum exactly (no lost dinar)', () => {
    for (const n of [1n, 7n, 999_999n, 1_234_567n]) {
      const r = computeSettlement({ revenueIqd: n, deductionsIqd: 0n, firstPartyBps: 7000, recoveryBps: 0, principalIqd: 0n, recoveredSoFarIqd: 0n });
      expect(r.firstPartyIqd + r.secondPartyIqd).toBe(n);
    }
  });
});

describe('allergy screen', () => {
  const allergies = [{ substance: 'Penicillin', severity: 'SEVERE', source: 'CLINICIAN_VERIFIED' }];
  it('flags name matches in either direction and ignores case', () => {
    expect(findAllergyConflicts([{ medicationName: 'PENICILLIN V 250', genericName: 'phenoxymethylpenicillin' }], allergies)).toHaveLength(1);
  });
  it('does not flag unrelated medicines', () => {
    expect(findAllergyConflicts([{ medicationName: 'Paracetamol', genericName: 'paracetamol' }], allergies)).toHaveLength(0);
  });
  it('normalises Arabic spelling', () => {
    expect(findAllergyConflicts([{ medicationName: 'أسبرين', genericName: 'aspirin' }], [{ substance: 'اسبرين', severity: 'MILD', source: 'PATIENT_REPORTED' }])).toHaveLength(1);
  });
});

describe('prescription helpers', () => {
  it('parses QR payloads', () => {
    expect(parseRxCode('ENKIDU:RX:RX-261209-ABCDEF:tok_123')).toEqual({ rxNumber: 'RX-261209-ABCDEF', token: 'tok_123' });
    expect(parseRxCode('RX-261209-ABCDEF', 't')).toEqual({ rxNumber: 'RX-261209-ABCDEF', token: 't' });
  });
  it('counts refills in the dispensable quantity', () => {
    expect(remainingQty({ quantity: 10, refills: 2, dispenses: [{ quantity: 10 }, { quantity: 5 }] })).toBe(15);
  });
});

describe('hash chain', () => {
  it('is independent of key order and sensitive to any change', () => {
    expect(canonical({ b: 1, a: [2, { d: 3, c: 4 }] })).toBe(canonical({ a: [2, { c: 4, d: 3 }], b: 1 }));
    const h1 = chainHash('0', { a: 1 });
    expect(chainHash('0', { a: 2 })).not.toBe(h1);
    expect(chainHash('1', { a: 1 })).not.toBe(h1);
  });
});

describe('configuration safety', () => {
  const base = { JWT_SECRET: 'x'.repeat(40), DATA_ENCRYPTION_KEY: Buffer.alloc(32, 1).toString('base64'), DATABASE_URL: 'postgresql://x' };
  // eslint-disable-next-line @typescript-eslint/no-require-imports
  const { loadConfig, resetConfigCache } = require('../src/common/config');
  afterEach(() => resetConfigCache());

  it('refuses the on-screen staging OTP driver outside a staging deployment', () => {
    expect(() => loadConfig({ ...base, NODE_ENV: 'production', OTP_DRIVER: 'staging', STAGING_TEST_PHONES: '07700000001' })).toThrow(/DEPLOYMENT_KIND=staging/);
  });
  it('refuses the console driver in production', () => {
    expect(() => loadConfig({ ...base, NODE_ENV: 'production', OTP_DRIVER: 'console' })).toThrow(/not allowed in production/);
  });
  it('refuses weak secrets', () => {
    expect(() => loadConfig({ ...base, JWT_SECRET: 'short' })).toThrow(/JWT_SECRET/);
  });
  it('refuses open demo access outside staging', () => {
    expect(() => loadConfig({ ...base, NODE_ENV: 'production', OTP_DRIVER: 'whatsapp', WHATSAPP_TOKEN: 't', WHATSAPP_PHONE_NUMBER_ID: '1', WHATSAPP_OTP_TEMPLATE: 'x', DEMO_OPEN_ACCESS: 'true' })).toThrow(/DEMO_OPEN_ACCESS/);
  });
  it('accepts a staging deployment with test numbers', () => {
    const c = loadConfig({ ...base, NODE_ENV: 'production', OTP_DRIVER: 'staging', DEPLOYMENT_KIND: 'staging', STAGING_TEST_PHONES: '07700000001,07700000002' });
    expect(c.deployment).toBe('staging');
    expect(c.stagingTestPhones).toHaveLength(2);
  });
});

describe('clinic smart analysis', () => {
  // eslint-disable-next-line @typescript-eslint/no-require-imports
  const { clinicInsights } = require('../src/clinic/insights');
  const base = { visits: 40, completedVisits: 36, noShows: 6, paidVisits: 36, revenueIqd: 900000, unpaidIqd: 50000, expensesIqd: 1200000, expensesByCategory: { RENT: 700000, SALARIES: 500000 }, netIqd: -300000, avgWaitMinutes: 42, previous: { revenueIqd: 0, expensesIqd: 0, netIqd: 0 }, daysInMonth: 31, elapsedDays: 31 };
  it('flags a loss, break-even, unpaid fees, high salaries, no-shows and long waits', () => {
    const titles = clinicInsights(base).map((i: { title: string }) => i.title).join(' | ');
    expect(titles).toMatch(/خسارة/);
    expect(titles).toMatch(/نقطة التعادل: 48/); // 1,200,000 / 25,000
    expect(titles).toMatch(/غير محصّلة/);
    expect(titles).toMatch(/الرواتب/);
    expect(titles).toMatch(/عدم الحضور 15/);
    expect(titles).toMatch(/الانتظار 42/);
  });
});
