/**
 * Synthetic demo network for the STAGING environment only (DEPLOYMENT_KIND=staging).
 * Every person and organisation here is fictional; phone numbers are the 0770 000 000x test range.
 * Idempotent: safe to run on every start.
 */
import { PrismaClient } from '@prisma/client';
import { canonical } from '../audit/audit.service';
import { CryptoService } from '../common/crypto.service';
import { fromBaghdad, toBaghdad } from '../common/iraq';
import { LedgerService } from '../finance/ledger.service';
import { PrismaService } from '../common/prisma.service';

export const DEMO_PHONES = {
  partner1: '+9647700000001',
  partner2: '+9647700000002',
  doctor: '+9647700000003',
  pharmacist: '+9647700000004',
  patient: '+9647700000005',
  receptionist: '+9647700000006',
  labTech: '+9647700000007',
};

export async function seedDemo(prisma: PrismaClient) {
  if (process.env.DEPLOYMENT_KIND !== 'staging') throw new Error('Demo data is only allowed in staging');
  const user = async (phone: string, fullNameAr: string, platformRoles: ('PLATFORM_OWNER' | 'SUPER_ADMIN')[] = []) =>
    prisma.user.upsert({ where: { phone }, update: {}, create: { phone, fullNameAr, platformRoles } });

  const p1 = await user(DEMO_PHONES.partner1, 'الطرف الأول (تجريبي)', ['PLATFORM_OWNER']);
  const p2 = await user(DEMO_PHONES.partner2, 'الطرف الثاني (تجريبي)', ['PLATFORM_OWNER']);
  for (const [u, n] of [[p1, 1], [p2, 2]] as const) {
    if (!(await prisma.partner.findUnique({ where: { partyNumber: n } }))) {
      await prisma.partner.create({ data: { userId: u.id, partyNumber: n, displayName: u.fullNameAr } });
    }
  }

  const doctor = await user(DEMO_PHONES.doctor, 'د. سارة عبد الكريم (تجريبي)');
  const pharmacist = await user(DEMO_PHONES.pharmacist, 'صيدلاني تجريبي');
  const patientUser = await user(DEMO_PHONES.patient, 'علي حسن (تجريبي)');
  const receptionist = await user(DEMO_PHONES.receptionist, 'موظفة استقبال (تجريبي)');
  const labTech = await user(DEMO_PHONES.labTech, 'فني مختبر (تجريبي)');

  await prisma.doctorProfile.upsert({
    where: { userId: doctor.id },
    update: {},
    create: {
      userId: doctor.id,
      specialty: 'الطب الباطني',
      subspecialty: 'أمراض القلب',
      licenseNumber: 'DEMO-0001',
      governorate: 'بغداد',
      consultationFeeIqd: 25000,
      yearsExperience: 12,
      bio: 'حساب تجريبي لأغراض العرض فقط.',
      verificationStatus: 'VERIFIED',
      verifiedById: p2.id,
      verifiedAt: new Date(),
      credentialFileIds: [],
    },
  });
  if (!(await prisma.subscription.findFirst({ where: { subscriberUserId: doctor.id } }))) {
    const endsAt = new Date();
    endsAt.setUTCMonth(endsAt.getUTCMonth() + 3);
    await prisma.subscription.create({ data: { subscriberUserId: doctor.id, planCode: 'DOCTOR_TRIAL_3M', status: 'TRIAL', startsAt: new Date(), endsAt } });
  }

  const org = async (type: 'CLINIC' | 'PHARMACY' | 'LABORATORY', nameAr: string, city: string, ownerId: string) => {
    const existing = await prisma.organization.findFirst({ where: { nameAr, type } });
    return (
      existing ??
      prisma.organization.create({ data: { type, nameAr, governorate: 'بغداد', city, status: 'VERIFIED', verifiedAt: new Date(), createdById: ownerId } })
    );
  };
  const clinic = await org('CLINIC', 'عيادة الرافدين التخصصية (تجريبية)', 'المنصور', doctor.id);
  const pharmacy = await org('PHARMACY', 'صيدلية النور (تجريبية)', 'الكرادة', pharmacist.id);
  const lab = await org('LABORATORY', 'مختبر دجلة (تجريبي)', 'الأعظمية', labTech.id);

  const member = (orgId: string, userId: string, role: 'ORG_OWNER' | 'DOCTOR' | 'PHARMACIST' | 'RECEPTIONIST' | 'LAB_MANAGER' | 'LAB_TECH') =>
    prisma.membership.upsert({ where: { orgId_userId_role: { orgId, userId, role } }, update: { active: true }, create: { orgId, userId, role } });
  await member(clinic.id, doctor.id, 'ORG_OWNER');
  await member(clinic.id, doctor.id, 'DOCTOR');
  await member(clinic.id, receptionist.id, 'RECEPTIONIST');
  await member(pharmacy.id, pharmacist.id, 'ORG_OWNER');
  await member(pharmacy.id, pharmacist.id, 'PHARMACIST');
  await member(lab.id, labTech.id, 'ORG_OWNER');
  await member(lab.id, labTech.id, 'LAB_TECH');

  if (!(await prisma.doctorAvailability.count({ where: { doctorUserId: doctor.id } }))) {
    await prisma.doctorAvailability.createMany({
      data: [0, 1, 2, 3, 4, 6].map((weekday) => ({ doctorUserId: doctor.id, orgId: clinic.id, weekday, startMinute: 16 * 60, endMinute: 21 * 60, slotMinutes: 20 })),
    });
  }

  if (!(await prisma.patient.findUnique({ where: { userId: patientUser.id } }))) {
    const p = await prisma.patient.create({
      data: {
        enkiduId: 'ENK-IQ-DEMO-0005',
        userId: patientUser.id,
        firstNameAr: 'علي',
        lastNameAr: 'حسن',
        sex: 'MALE',
        birthDate: new Date('1988-03-14'),
        phone: DEMO_PHONES.patient,
        governorate: 'بغداد',
        bloodType: 'O+',
        createdById: patientUser.id,
      },
    });
    await prisma.allergy.create({ data: { patientId: p.id, substance: 'Penicillin', severity: 'SEVERE', source: 'PATIENT_REPORTED', recordedById: patientUser.id } });
  }
  await seedDemoActivity(prisma, { doctorId: doctor.id, clinicId: clinic.id, pharmacyId: pharmacy.id, patientUserId: patientUser.id, partnerIds: [p1.id, p2.id] });
  console.log('Staging demo network ready (synthetic data).');
}

/**
 * Keeps the demo lively: upcoming appointments (re-created whenever none remain), a signed
 * visit note, an active prescription waiting at the pharmacy, a conversation and sample
 * finance entries. Everything is synthetic.
 */
async function seedDemoActivity(prisma: PrismaClient, ids: { doctorId: string; clinicId: string; pharmacyId: string; patientUserId: string; partnerIds: string[] }) {
  const crypto = new CryptoService();
  const main = await prisma.patient.findUniqueOrThrow({ where: { userId: ids.patientUserId } });

  // Extra synthetic patients for the doctor's and reception's day lists.
  const extras = [
    { enkiduId: 'ENK-IQ-DEMO-0011', firstNameAr: 'زينب', lastNameAr: 'كاظم', sex: 'FEMALE' as const, birthDate: '1979-07-02' },
    { enkiduId: 'ENK-IQ-DEMO-0012', firstNameAr: 'مصطفى', lastNameAr: 'جاسم', sex: 'MALE' as const, birthDate: '1995-11-20' },
    { enkiduId: 'ENK-IQ-DEMO-0013', firstNameAr: 'نور', lastNameAr: 'عبد الله', sex: 'FEMALE' as const, birthDate: '2001-01-09' },
  ];
  const patients = [main];
  for (const e of extras) {
    const p =
      (await prisma.patient.findUnique({ where: { enkiduId: e.enkiduId } })) ??
      (await prisma.patient.create({ data: { ...e, birthDate: new Date(e.birthDate), governorate: 'بغداد', createdById: ids.doctorId } }));
    patients.push(p);
  }
  // Long-lived demo grants so the doctor can open every demo chart.
  for (const p of patients) {
    const g = await prisma.careGrant.findFirst({ where: { patientId: p.id, granteeUserId: ids.doctorId, revokedAt: null, expiresAt: { gt: new Date() } } });
    if (!g) await prisma.careGrant.create({ data: { patientId: p.id, granteeUserId: ids.doctorId, orgId: ids.clinicId, source: 'REGISTRATION', expiresAt: new Date(Date.now() + 90 * 86400_000) } });
  }

  // Upcoming appointments today and tomorrow.
  const upcoming = await prisma.appointment.count({ where: { doctorUserId: ids.doctorId, status: { in: ['BOOKED', 'CHECKED_IN'] }, startsAt: { gt: new Date() } } });
  if (upcoming === 0) {
    const now = toBaghdad(new Date());
    const tomorrow = toBaghdad(new Date(Date.now() + 86400_000)).dateStr;
    const reasons = ['مراجعة ضغط الدم', 'ألم في الصدر عند الجهد', 'نتائج تحليل السكر', 'صداع متكرر'];
    const plan: { date: string; minute: number }[] = [];
    // Today: slots after now inside 16:00–21:00 (or none if the day is over); tomorrow: a full afternoon.
    for (let m = 16 * 60; m < 21 * 60 && plan.length < 5; m += 40) if (m > now.minuteOfDay + 20) plan.push({ date: now.dateStr, minute: m });
    for (let m = 16 * 60; m < 19 * 60; m += 40) plan.push({ date: tomorrow, minute: m });
    let i = 0;
    for (const slot of plan) {
      const p = patients[i % patients.length];
      const startsAt = fromBaghdad(slot.date, slot.minute);
      await prisma.appointment.create({
        data: { patientId: p.id, doctorUserId: ids.doctorId, orgId: ids.clinicId, startsAt, endsAt: new Date(startsAt.getTime() + 20 * 60_000), reason: reasons[i % reasons.length], createdById: p.userId ?? ids.doctorId },
      }).catch(() => undefined); // overlapping leftovers are skipped
      i++;
    }
  }

  // A signed, released visit note and an active prescription for the main patient.
  if (!(await prisma.encounter.findFirst({ where: { patientId: main.id } }))) {
    const content = {
      chiefComplaint: 'ألم صدري عند الجهد',
      subjective: 'ألم ضاغط منذ أسبوعين يزول بالراحة، لا يوجد ضيق نفس ليلي',
      vitals: { bpSystolic: 138, bpDiastolic: 86, heartRate: 82, spo2: 98, weightKg: 84 },
      objective: 'أصوات القلب طبيعية، لا وذمة في الطرفين',
      assessment: 'اشتباه ذبحة صدرية مستقرة',
      diagnoses: [{ icd10: 'I20.8', text: 'Stable angina (suspected)', primary: true }],
      plan: 'تخطيط قلب وجهد، أسبرين يومي، ستاتين مساءً، مراجعة بعد أسبوع',
      followUpInstructions: 'راجع الطوارئ فورًا إذا استمر الألم أكثر من 15 دقيقة',
    };
    const json = canonical(content);
    const signedAt = new Date(Date.now() - 3 * 86400_000);
    await prisma.encounter.create({
      data: {
        patientId: main.id,
        doctorUserId: ids.doctorId,
        orgId: ids.clinicId,
        status: 'SIGNED',
        signedAt,
        releasedToPatient: true,
        createdAt: signedAt,
        versions: { create: { version: 1, authorId: ids.doctorId, signedAt, contentCipher: crypto.encrypt(json), contentHash: crypto.sha256(json) } },
      },
    });
    const token = crypto.token(16);
    await prisma.prescription.create({
      data: {
        rxNumber: `RX-${toBaghdad(signedAt).dateStr.slice(2).replace(/-/g, '')}-DEMO01`,
        patientId: main.id,
        prescriberUserId: ids.doctorId,
        orgId: ids.clinicId,
        notes: 'مراجعة بعد أسبوع مع نتيجة التخطيط',
        verifyTokenHash: crypto.mac(token),
        verifyTokenCipher: crypto.encrypt(token),
        targetPharmacyId: ids.pharmacyId,
        createdAt: signedAt,
        expiresAt: new Date(Date.now() + 27 * 86400_000),
        items: {
          create: [
            { medicationName: 'Aspirin', genericName: 'acetylsalicylic acid', strength: '100 mg', dosageForm: 'tablet', route: 'فموي', frequency: 'حبة يوميًّا بعد الغداء', durationDays: 30, quantity: 30 },
            { medicationName: 'Atorvastatin', genericName: 'atorvastatin', strength: '20 mg', dosageForm: 'tablet', route: 'فموي', frequency: 'حبة مساءً', durationDays: 30, quantity: 30 },
          ],
        },
      },
    });
    await prisma.medicationReminder.create({ data: { patientId: main.id, label: 'أسبرين 100', times: ['14:00'], startDate: signedAt } });
  }

  // A conversation between the patient and the doctor.
  const pairKey = [ids.patientUserId, ids.doctorId].sort().join(':');
  if (!(await prisma.conversation.findUnique({ where: { pairKey } }))) {
    const c = await prisma.conversation.create({ data: { pairKey, participants: { create: [{ userId: ids.patientUserId }, { userId: ids.doctorId }] } } });
    const msgs: [string, string][] = [
      [ids.patientUserId, 'دكتورة، هل أتناول الأسبرين قبل الأكل أم بعده؟'],
      [ids.doctorId, 'بعد الأكل مباشرة، ومع كوب ماء. وأخبرني إن شعرت بألم في المعدة.'],
    ];
    let t = Date.now() - 2 * 86400_000;
    for (const [sender, body] of msgs) {
      await prisma.message.create({ data: { conversationId: c.id, senderUserId: sender, bodyCipher: crypto.encrypt(body), createdAt: new Date((t += 3600_000)) } });
    }
  }

  // Sample finance entries from last month so partners can try a settlement.
  if (!(await prisma.ledgerEntry.count())) {
    const ledger = new LedgerService(prisma as unknown as PrismaService);
    const last = new Date();
    last.setUTCDate(1);
    last.setUTCMonth(last.getUTCMonth() - 1);
    last.setUTCDate(15);
    await prisma.$transaction(async (tx) => {
      await ledger.post({ kind: 'REVENUE_ADVERTISING', amountIqd: 1_000_000n, description: 'إيراد إعلانات (تجريبي)', occurredAt: last, createdById: ids.partnerIds[0] }, tx);
      await ledger.post({ kind: 'EXPENSE_MARKETING', amountIqd: -200_000n, description: 'حملة ترويج (تجريبي)', occurredAt: last, createdById: ids.partnerIds[1] }, tx);
    });
    const period = toBaghdad(last).period;
    if (!(await prisma.revenuePolicy.findFirst({ where: { effectiveFrom: { lte: period } } }))) {
      const v = ((await prisma.revenuePolicy.aggregate({ _max: { version: true } }))._max.version ?? 0) + 1;
      await prisma.revenuePolicy.create({ data: { version: v, firstPartyBps: 7000, secondPartyBps: 3000, investmentPrincipalIqd: 1_500_000n, recoveryBps: 0, effectiveFrom: period, note: 'تجريبي: نسخة العقد لتجربة التسوية' } });
    }
  }
}
