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

  // Today's clinic flow (varied states) and tomorrow's bookings — rebuilt whenever today has none.
  const today = toBaghdad(new Date());
  const todayRange = { from: fromBaghdad(today.dateStr, 0), to: fromBaghdad(today.dateStr, 24 * 60) };
  // Demo data v2 (clinic cockpit): refresh the synthetic doctor's current and future bookings once.
  const version = await prisma.platformSetting.findUnique({ where: { key: 'demo_data_version' } });
  if ((version?.value as number | undefined) !== 2) {
    await prisma.appointment.deleteMany({ where: { doctorUserId: ids.doctorId, startsAt: { gte: todayRange.from } } });
    await prisma.platformSetting.upsert({ where: { key: 'demo_data_version' }, create: { key: 'demo_data_version', value: 2 }, update: { value: 2 } });
  }
  const todayCount = await prisma.appointment.count({ where: { doctorUserId: ids.doctorId, startsAt: { gte: todayRange.from, lt: todayRange.to } } });
  if (todayCount === 0) {
    const tomorrow = toBaghdad(new Date(Date.now() + 86400_000)).dateStr;
    const fee = 25000;
    const now = Date.now();
    const plan: { date: string; minute: number; status: 'COMPLETED' | 'IN_EXAM' | 'CHECKED_IN' | 'BOOKED' | 'REQUESTED'; reason: string; visitType: string }[] = [
      { date: today.dateStr, minute: 16 * 60, status: 'COMPLETED', reason: 'مراجعة ضغط الدم', visitType: 'FOLLOW_UP' },
      { date: today.dateStr, minute: 16 * 60 + 20, status: 'IN_EXAM', reason: 'ألم في الصدر عند الجهد', visitType: 'NEW' },
      { date: today.dateStr, minute: 16 * 60 + 40, status: 'CHECKED_IN', reason: 'نتائج تحليل السكر', visitType: 'FOLLOW_UP' },
      { date: today.dateStr, minute: 17 * 60, status: 'CHECKED_IN', reason: 'صداع متكرر', visitType: 'NEW' },
      { date: today.dateStr, minute: 17 * 60 + 40, status: 'BOOKED', reason: 'خفقان', visitType: 'NEW' },
      { date: today.dateStr, minute: 18 * 60 + 20, status: 'REQUESTED', reason: 'استشارة قبل عملية', visitType: 'NEW' },
      { date: tomorrow, minute: 16 * 60, status: 'BOOKED', reason: 'مراجعة', visitType: 'FOLLOW_UP' },
      { date: tomorrow, minute: 16 * 60 + 40, status: 'BOOKED', reason: 'فحص دوري', visitType: 'NEW' },
    ];
    let i = 0;
    let queue = 0;
    for (const slot of plan) {
      const p = patients[i % patients.length];
      const startsAt = fromBaghdad(slot.date, slot.minute);
      const arrived = ['COMPLETED', 'IN_EXAM', 'CHECKED_IN'].includes(slot.status);
      if (arrived) queue++;
      await prisma.appointment
        .create({
          data: {
            patientId: p.id,
            doctorUserId: ids.doctorId,
            orgId: ids.clinicId,
            startsAt,
            endsAt: new Date(startsAt.getTime() + 20 * 60_000),
            reason: slot.reason,
            status: slot.status,
            visitType: slot.visitType,
            feeIqd: slot.visitType === 'FOLLOW_UP' ? 0 : fee,
            paid: slot.status === 'COMPLETED' || slot.status === 'IN_EXAM',
            queueNumber: arrived ? queue : null,
            arrivedAt: arrived ? new Date(now - (40 - i * 10) * 60_000) : null,
            examStartedAt: slot.status === 'COMPLETED' || slot.status === 'IN_EXAM' ? new Date(now - (25 - i * 10) * 60_000) : null,
            completedAt: slot.status === 'COMPLETED' ? new Date(now - 10 * 60_000) : null,
            createdById: p.userId ?? ids.doctorId,
          },
        })
        .catch(() => undefined);
      i++;
    }
  }

  // Doctor's agenda, investigations and clinic expenses.
  if (!(await prisma.agendaItem.count({ where: { doctorUserId: ids.doctorId } }))) {
    const in2days = new Date(Date.now() + 2 * 86400_000);
    in2days.setUTCHours(6, 0, 0, 0); // 09:00 Baghdad
    const in5days = new Date(Date.now() + 5 * 86400_000);
    in5days.setUTCHours(11, 0, 0, 0);
    await prisma.agendaItem.createMany({
      data: [
        { doctorUserId: ids.doctorId, kind: 'SURGERY', title: 'قسطرة قلبية للمريض مصطفى جاسم', location: 'مستشفى ابن البيطار — بغداد', at: in2days, remindMinutes: 24 * 60 },
        { doctorUserId: ids.doctorId, kind: 'MEETING', title: 'اجتماع اللجنة العلمية', location: 'نقابة الأطباء', at: in5days, remindMinutes: 120 },
      ],
    });
  }
  if (!(await prisma.investigationOrder.count({ where: { orderedById: ids.doctorId } }))) {
    await prisma.investigationOrder.createMany({
      data: [
        { patientId: main.id, orderedById: ids.doctorId, orgId: ids.clinicId, kind: 'ECG', name: 'تخطيط قلب كهربائي', status: 'RESULT_READY', resultSummary: 'نظم جيبي طبيعي، لا تغيّرات إقفارية حادة' },
        { patientId: main.id, orderedById: ids.doctorId, orgId: ids.clinicId, kind: 'LAB', name: 'دهون الدم الشاملة (Lipid profile)', status: 'IN_PROGRESS' },
        { patientId: patients[1].id, orderedById: ids.doctorId, orgId: ids.clinicId, kind: 'ULTRASOUND', name: 'سونار البطن', status: 'ORDERED', urgent: true },
        { patientId: patients[2].id, orderedById: ids.doctorId, orgId: ids.clinicId, kind: 'RADIOLOGY', name: 'أشعة صدر', status: 'ORDERED' },
        { patientId: patients[3].id, orderedById: ids.doctorId, orgId: ids.clinicId, kind: 'LAB', name: 'السكر التراكمي HbA1c', status: 'RESULT_READY', resultSummary: 'HbA1c = 7.4%' },
      ],
    });
  }
  const period = toBaghdad(new Date()).period;
  if (!(await prisma.clinicExpense.count({ where: { orgId: ids.clinicId, period } }))) {
    await prisma.clinicExpense.createMany({
      data: [
        { orgId: ids.clinicId, period, category: 'RENT', amountIqd: 750000, note: 'إيجار العيادة', createdById: ids.doctorId },
        { orgId: ids.clinicId, period, category: 'ELECTRICITY', amountIqd: 180000, note: 'كهرباء ومولدة', createdById: ids.doctorId },
        { orgId: ids.clinicId, period, category: 'SALARIES', amountIqd: 600000, note: 'سكرتيرة وممرض', createdById: ids.doctorId },
        { orgId: ids.clinicId, period, category: 'SUPPLIES', amountIqd: 95000, note: 'مستلزمات طبية', createdById: ids.doctorId },
      ],
    });
  }
  // Past completed paid visits this month so the accounts have revenue to analyse.
  const monthStart = fromBaghdad(`${period}-01`, 0);
  const pastPaid = await prisma.appointment.count({ where: { orgId: ids.clinicId, paid: true, startsAt: { gte: monthStart, lt: todayRange.from } } });
  if (pastPaid === 0 && today.day > 1) {
    for (let d = 1; d < today.day; d++) {
      const date = `${period}-${String(d).padStart(2, '0')}`;
      for (let k = 0; k < 4; k++) {
        const startsAt = fromBaghdad(date, 9 * 60 + k * 20); // morning slots, outside the demo booking hours
        await prisma.appointment
          .create({
            data: {
              patientId: patients[(d + k) % patients.length].id,
              doctorUserId: ids.doctorId,
              orgId: ids.clinicId,
              startsAt,
              endsAt: new Date(startsAt.getTime() + 20 * 60_000),
              status: k === 3 && d % 3 === 0 ? 'NO_SHOW' : 'COMPLETED',
              feeIqd: 25000,
              paid: !(k === 3 && d % 3 === 0),
              arrivedAt: startsAt,
              examStartedAt: new Date(startsAt.getTime() + (8 + k * 3) * 60_000),
              completedAt: new Date(startsAt.getTime() + 20 * 60_000),
              createdById: ids.doctorId,
            },
          })
          .catch(() => undefined);
      }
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
