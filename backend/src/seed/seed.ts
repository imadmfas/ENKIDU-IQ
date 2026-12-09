/**
 * Idempotent production-safe seed:
 *  - subscription plans (three-month free trial; annual plan priced later through governance);
 *  - revenue policy v1 from the contract (70% / 30%, 1,500,000 IQD investment principal);
 *  - the two partners, when their phone numbers are supplied through environment variables.
 * No demo users or clinical data are created here; staging demo data lives in demo-seed.ts.
 * Compiled into dist/ so it can run inside the production image: `node dist/seed/seed.js`.
 */
import { PrismaClient } from '@prisma/client';

const prisma = new PrismaClient();

function iraqiPhone(raw?: string) {
  if (!raw) return null;
  let s = raw.replace(/[\s\-()]/g, '').replace(/^\+/, '').replace(/^00/, '').replace(/^964/, '').replace(/^0/, '');
  return /^7[3-9]\d{8}$/.test(s) ? `+964${s}` : null;
}

async function main() {
  await prisma.subscriptionPlan.upsert({
    where: { code: 'DOCTOR_TRIAL_3M' },
    update: {},
    create: { code: 'DOCTOR_TRIAL_3M', nameAr: 'تجربة مجانية لثلاثة أشهر', audience: 'DOCTOR', priceIqd: 0, periodMonths: 3 },
  });
  await prisma.subscriptionPlan.upsert({
    where: { code: 'DOCTOR_ANNUAL' },
    update: {},
    // Price to be agreed by both partners through a PRICING governance request.
    create: { code: 'DOCTOR_ANNUAL', nameAr: 'الاشتراك السنوي للطبيب', audience: 'DOCTOR', priceIqd: 0, periodMonths: 12, active: false },
  });

  if (!(await prisma.revenuePolicy.findFirst())) {
    await prisma.revenuePolicy.create({
      data: {
        version: 1,
        firstPartyBps: 7000,
        secondPartyBps: 3000,
        investmentPrincipalIqd: 1_500_000n,
        // Contract art. 4(3) leaves the periodic recovery rate to the parties' agreement.
        // 0 until both partners approve a REVENUE_POLICY request that sets it.
        recoveryBps: 0,
        effectiveFrom: '2026-12',
        note: 'Contract of 2026-12-07, arts. 4–5. Recovery rate pending partners’ agreement.',
      },
    });
  }

  const partners = [
    { party: 1, phone: iraqiPhone(process.env.PARTNER1_PHONE), name: process.env.PARTNER1_NAME ?? 'الطرف الأول' },
    { party: 2, phone: iraqiPhone(process.env.PARTNER2_PHONE), name: process.env.PARTNER2_NAME ?? 'الطرف الثاني' },
  ];
  for (const p of partners) {
    if (!p.phone) {
      console.log(`Partner ${p.party}: PARTNER${p.party}_PHONE not set — skipped`);
      continue;
    }
    const user = await prisma.user.upsert({
      where: { phone: p.phone },
      update: {},
      create: { phone: p.phone, fullNameAr: p.name, platformRoles: ['PLATFORM_OWNER'] },
    });
    if (!user.platformRoles.includes('PLATFORM_OWNER')) {
      await prisma.user.update({ where: { id: user.id }, data: { platformRoles: [...user.platformRoles, 'PLATFORM_OWNER'] } });
    }
    const existing = await prisma.partner.findUnique({ where: { partyNumber: p.party } });
    if (!existing) await prisma.partner.create({ data: { userId: user.id, partyNumber: p.party, displayName: p.name } });
    console.log(`Partner ${p.party} ready (…${p.phone.slice(-4)})`);
  }
}

main()
  .then(async () => {
    if (process.env.DEPLOYMENT_KIND === 'staging' && process.env.SEED_DEMO === 'true') {
      const { seedDemo } = await import('./demo-seed');
      await seedDemo(prisma);
    }
  })
  .catch((e) => {
    console.error(e);
    process.exit(1);
  })
  .finally(() => prisma.$disconnect());
