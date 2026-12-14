/**
 * Synthetic demo network for the STAGING environment only (DEPLOYMENT_KIND=staging).
 * Every person and organisation here is fictional; phone numbers are the 0770 000 000x test range.
 * Idempotent: safe to run on every start.
 */
import { PrismaClient } from '@prisma/client';
import { canonical } from '../audit/audit.service';
import { canDonate } from '../blood/blood.controller';
import { CryptoService } from '../common/crypto.service';
import { fromBaghdad, toBaghdad } from '../common/iraq';
import { loadConfig } from '../common/config';
import { phantomDicom } from './dicom-phantom';
import { createHash, randomBytes } from 'node:crypto';
import { existsSync } from 'node:fs';
import { mkdir, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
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
  dentist: '+9647700000008',
  donor: '+9647700000009',
  bloodbank: '+9647700000010',
  clinicowner: '+9647700000011',
  storeowner: '+9647700000012',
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
  await prisma.doctorProfile.updateMany({ where: { userId: doctor.id, academicTitle: null }, data: { academicTitle: 'CONSULTANT', whatsappPhone: DEMO_PHONES.doctor } });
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
  await seedDentalDemo(prisma, { approverId: p2.id, receptionistId: receptionist.id });
  await seedDemoPins(prisma);
  await seedBloodDemo(prisma, { approverId: p2.id });
  await seedClinicDirectoryDemo(prisma, { clinicId: clinic.id, receptionistId: receptionist.id });
  await seedDemoActivity(prisma, { doctorId: doctor.id, clinicId: clinic.id, pharmacyId: pharmacy.id, patientUserId: patientUser.id, partnerIds: [p1.id, p2.id] });
  await seedImagingDemo(prisma, { doctorId: doctor.id, clinicId: clinic.id, labId: lab.id, labTechId: labTech.id, patientUserId: patientUser.id });
  await seedStoresDemo(prisma, { patientUserId: patientUser.id, doctorId: doctor.id, clinicId: clinic.id });
  // After the daily board reset above, which clears the doctor's appointments from today on.
  await seedFollowUpDemo(prisma, { doctorId: doctor.id, clinicId: clinic.id, patientUserId: patientUser.id });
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

/** A synthetic dental practice: dentist, two chairs, charted teeth, treatment plans with instalments. */
async function seedDentalDemo(prisma: PrismaClient, ids: { approverId: string; receptionistId: string }) {
  const dentist = await prisma.user.upsert({ where: { phone: DEMO_PHONES.dentist }, update: {}, create: { phone: DEMO_PHONES.dentist, fullNameAr: 'د. مريم الجبوري (تجريبي)', fullNameEn: 'Dr. Maryam Al-Jubouri' } });
  await prisma.doctorProfile.upsert({
    where: { userId: dentist.id },
    update: {},
    create: {
      userId: dentist.id,
      kind: 'DENTIST',
      specialty: 'طب الأسنان',
      subspecialty: 'علاج الجذور وتجميل الأسنان',
      licenseNumber: 'DEMO-DENT-01',
      governorate: 'بغداد',
      consultationFeeIqd: 15000,
      yearsExperience: 9,
      chairs: 2,
      bio: 'حساب تجريبي لأغراض العرض فقط.',
      verificationStatus: 'VERIFIED',
      verifiedById: ids.approverId,
      verifiedAt: new Date(),
      credentialFileIds: [],
    },
  });
  const nameAr = 'مركز ابتسامة الرافدين لطب الأسنان (تجريبي)';
  const clinic =
    (await prisma.organization.findFirst({ where: { nameAr, type: 'CLINIC' } })) ??
    (await prisma.organization.create({ data: { type: 'CLINIC', nameAr, governorate: 'بغداد', city: 'الحارثية', status: 'VERIFIED', verifiedAt: new Date(), createdById: dentist.id } }));
  for (const role of ['ORG_OWNER', 'DENTIST'] as const) {
    await prisma.membership.upsert({ where: { orgId_userId_role: { orgId: clinic.id, userId: dentist.id, role } }, update: { active: true }, create: { orgId: clinic.id, userId: dentist.id, role } });
  }
  await prisma.membership.upsert({ where: { orgId_userId_role: { orgId: clinic.id, userId: ids.receptionistId, role: 'RECEPTIONIST' } }, update: { active: true }, create: { orgId: clinic.id, userId: ids.receptionistId, role: 'RECEPTIONIST' } });
  if (!(await prisma.doctorAvailability.count({ where: { doctorUserId: dentist.id } }))) {
    await prisma.doctorAvailability.createMany({ data: [0, 1, 2, 3, 4, 6].map((weekday) => ({ doctorUserId: dentist.id, orgId: clinic.id, weekday, startMinute: 15 * 60, endMinute: 21 * 60, slotMinutes: 30 })) });
  }
  if (!(await prisma.subscription.findFirst({ where: { subscriberUserId: dentist.id } }))) {
    const endsAt = new Date();
    endsAt.setUTCMonth(endsAt.getUTCMonth() + 3);
    await prisma.subscription.create({ data: { subscriberUserId: dentist.id, planCode: 'DOCTOR_TRIAL_3M', status: 'TRIAL', startsAt: new Date(), endsAt } });
  }

  const people = [
    { enkiduId: 'ENK-IQ-DENT-0021', firstNameAr: 'مريم', lastNameAr: 'عبد الله', sex: 'FEMALE' as const, birthDate: '1998-04-11' },
    { enkiduId: 'ENK-IQ-DENT-0022', firstNameAr: 'كرار', lastNameAr: 'حيدر', sex: 'MALE' as const, birthDate: '1991-09-03' },
    { enkiduId: 'ENK-IQ-DENT-0023', firstNameAr: 'سجى', lastNameAr: 'محمد', sex: 'FEMALE' as const, birthDate: '2004-02-17' },
    { enkiduId: 'ENK-IQ-DENT-0024', firstNameAr: 'حسين', lastNameAr: 'فاضل', sex: 'MALE' as const, birthDate: '1982-12-25' },
  ];
  const patients = [];
  for (const e of people) {
    const p =
      (await prisma.patient.findUnique({ where: { enkiduId: e.enkiduId } })) ??
      (await prisma.patient.create({ data: { ...e, birthDate: new Date(e.birthDate), governorate: 'بغداد', createdById: dentist.id } }));
    patients.push(p);
    const g = await prisma.careGrant.findFirst({ where: { patientId: p.id, granteeUserId: dentist.id, revokedAt: null, expiresAt: { gt: new Date() } } });
    if (!g) await prisma.careGrant.create({ data: { patientId: p.id, granteeUserId: dentist.id, orgId: clinic.id, source: 'REGISTRATION', expiresAt: new Date(Date.now() + 90 * 86400_000) } });
  }
  const [maryam, karrar, saja, hussein] = patients;

  // Odontogram and treatment plans (once).
  if (!(await prisma.dentalTreatment.count({ where: { dentistUserId: dentist.id } }))) {
    const tooth = (patientId: string, n: number, condition: 'CARIES' | 'FILLED' | 'ROOT_CANAL' | 'CROWN' | 'MISSING' | 'IMPACTED' | 'NEEDS_EXTRACTION', extra: { surfaces?: string; diagnosis?: string; note?: string; details?: object } = {}) =>
      prisma.dentalToothRecord.create({ data: { patientId, orgId: clinic.id, tooth: n, condition, recordedById: dentist.id, ...extra } });
    await tooth(maryam.id, 16, 'ROOT_CANAL', { diagnosis: 'Irreversible pulpitis', details: { canals: 3, workingLengthMm: 20.5, pocketDepthMm: 3 } });
    await tooth(maryam.id, 26, 'CARIES', { surfaces: 'MO', diagnosis: 'Deep caries (D1/D2)' });
    await tooth(maryam.id, 36, 'CROWN', { diagnosis: 'Fractured cusp' });
    await tooth(maryam.id, 48, 'IMPACTED', { diagnosis: 'Impacted third molar', note: 'ضرس عقل سفلي مطمور جزئيًّا' });
    await tooth(karrar.id, 46, 'MISSING', { note: 'قُلع سابقًا' });
    await tooth(saja.id, 24, 'CARIES', { surfaces: 'D', diagnosis: 'Interproximal caries' });
    await tooth(hussein.id, 38, 'NEEDS_EXTRACTION', { diagnosis: 'Non-restorable tooth' });
    const plan = async (patientId: string, data: { tooth?: number; procedure: string; diagnosis?: string; feeIqd: number; sessionsPlanned: number; sessionsDone: number; status: 'PLANNED' | 'IN_PROGRESS' | 'DONE'; paid: number[] }) => {
      const t = await prisma.dentalTreatment.create({
        data: { patientId, orgId: clinic.id, dentistUserId: dentist.id, tooth: data.tooth, procedure: data.procedure, diagnosis: data.diagnosis, feeIqd: data.feeIqd, sessionsPlanned: data.sessionsPlanned, sessionsDone: data.sessionsDone, status: data.status, completedAt: data.status === 'DONE' ? new Date() : null },
      });
      for (const amountIqd of data.paid) await prisma.dentalPayment.create({ data: { treatmentId: t.id, orgId: clinic.id, amountIqd, receivedById: dentist.id } });
    };
    await plan(maryam.id, { tooth: 16, procedure: 'RCT', diagnosis: 'Irreversible pulpitis', feeIqd: 150000, sessionsPlanned: 3, sessionsDone: 1, status: 'IN_PROGRESS', paid: [50000] });
    await plan(maryam.id, { tooth: 26, procedure: 'FILLING', diagnosis: 'Deep caries', feeIqd: 50000, sessionsPlanned: 1, sessionsDone: 0, status: 'PLANNED', paid: [] });
    await plan(maryam.id, { tooth: 36, procedure: 'CROWN', diagnosis: 'Fractured cusp — zirconia', feeIqd: 200000, sessionsPlanned: 2, sessionsDone: 0, status: 'PLANNED', paid: [] });
    await plan(maryam.id, { tooth: 48, procedure: 'SURGICAL_EXTRACTION', diagnosis: 'Impacted third molar', feeIqd: 75000, sessionsPlanned: 1, sessionsDone: 0, status: 'PLANNED', paid: [] });
    await plan(karrar.id, { tooth: 46, procedure: 'IMPLANT', diagnosis: 'Missing tooth', feeIqd: 900000, sessionsPlanned: 4, sessionsDone: 1, status: 'IN_PROGRESS', paid: [300000, 150000] });
    await plan(saja.id, { procedure: 'SCALING', diagnosis: 'Gingivitis', feeIqd: 40000, sessionsPlanned: 1, sessionsDone: 1, status: 'DONE', paid: [40000] });
    await plan(hussein.id, { tooth: 38, procedure: 'EXTRACTION', diagnosis: 'Non-restorable tooth', feeIqd: 35000, sessionsPlanned: 1, sessionsDone: 0, status: 'PLANNED', paid: [] });
  }

  // Today's chairs and queue.
  const today = toBaghdad(new Date());
  const range = { from: fromBaghdad(today.dateStr, 0), to: fromBaghdad(today.dateStr, 24 * 60) };
  if (!(await prisma.appointment.count({ where: { doctorUserId: dentist.id, startsAt: { gte: range.from, lt: range.to } } }))) {
    const now = Date.now();
    const flow: { minute: number; p: (typeof patients)[number]; status: 'COMPLETED' | 'IN_EXAM' | 'CHECKED_IN' | 'BOOKED'; reason: string; chair: number | null }[] = [
      { minute: 15 * 60, p: saja, status: 'COMPLETED', reason: 'تنظيف وتلميع', chair: 2 },
      { minute: 15 * 60 + 30, p: maryam, status: 'IN_EXAM', reason: 'علاج عصب #16 — الجلسة الثانية', chair: 1 },
      { minute: 16 * 60, p: karrar, status: 'CHECKED_IN', reason: 'متابعة زراعة #46', chair: null },
      { minute: 16 * 60 + 30, p: hussein, status: 'CHECKED_IN', reason: 'قلع #38', chair: null },
      { minute: 17 * 60, p: maryam, status: 'BOOKED', reason: 'استشارة تقويم', chair: null },
    ];
    let q = 0;
    for (const [i, f] of flow.entries()) {
      const startsAt = fromBaghdad(today.dateStr, f.minute);
      const arrived = f.status !== 'BOOKED';
      if (arrived) q++;
      await prisma.appointment
        .create({
          data: {
            patientId: f.p.id,
            doctorUserId: dentist.id,
            orgId: clinic.id,
            startsAt,
            endsAt: new Date(startsAt.getTime() + 30 * 60_000),
            reason: f.reason,
            status: f.status,
            visitType: i === 0 ? 'NEW' : 'FOLLOW_UP',
            feeIqd: i === 0 ? 15000 : 0,
            paid: i === 0,
            chair: f.chair,
            queueNumber: arrived ? q : null,
            arrivedAt: arrived ? new Date(now - (50 - i * 10) * 60_000) : null,
            examStartedAt: f.status === 'COMPLETED' || f.status === 'IN_EXAM' ? new Date(now - (35 - i * 10) * 60_000) : null,
            completedAt: f.status === 'COMPLETED' ? new Date(now - 15 * 60_000) : null,
            createdById: dentist.id,
          },
        })
        .catch(() => undefined);
    }
  }
  const period = today.period;
  if (!(await prisma.clinicExpense.count({ where: { orgId: clinic.id, period } }))) {
    await prisma.clinicExpense.createMany({
      data: [
        { orgId: clinic.id, period, category: 'RENT', amountIqd: 900000, note: 'إيجار المركز', createdById: dentist.id },
        { orgId: clinic.id, period, category: 'SALARIES', amountIqd: 700000, note: 'مساعدة طبيب وسكرتيرة', createdById: dentist.id },
        { orgId: clinic.id, period, category: 'DENTAL_LAB', amountIqd: 250000, note: 'تيجان زيركون من مختبر التعويضات', createdById: dentist.id },
        { orgId: clinic.id, period, category: 'SUPPLIES', amountIqd: 180000, note: 'مواد حشوات وتخدير', createdById: dentist.id },
        { orgId: clinic.id, period, category: 'ELECTRICITY', amountIqd: 150000, note: 'كهرباء ومولدة', createdById: dentist.id },
      ],
    });
  }
}

/** Published demo PINs for the clinic gate (shown on the trial's lock screen). */
export const DEMO_PINS = { doctor: '1234', dentist: '1234', receptionist: '0000' } as const;

async function seedDemoPins(prisma: PrismaClient) {
  const crypto = new CryptoService();
  for (const [persona, pin] of Object.entries(DEMO_PINS)) {
    const phone = DEMO_PHONES[persona as keyof typeof DEMO_PHONES];
    const u = await prisma.user.findUnique({ where: { phone } });
    if (u && !u.pinHash) await prisma.user.update({ where: { id: u.id }, data: { pinHash: crypto.hashPin(pin) } });
  }
}

/** Synthetic blood network: banks and hospitals (all marked تجريبي), stock, open calls, donors and responders. */
async function seedBloodDemo(prisma: PrismaClient, ids: { approverId: string }) {
  const staff = await prisma.user.upsert({ where: { phone: DEMO_PHONES.bloodbank }, update: {}, create: { phone: DEMO_PHONES.bloodbank, fullNameAr: 'موظف مصرف الدم (تجريبي)' } });
  const donorUser = await prisma.user.upsert({ where: { phone: DEMO_PHONES.donor }, update: {}, create: { phone: DEMO_PHONES.donor, fullNameAr: 'حسين علي كريم (تجريبي)' } });
  const orgDefs = [
    { nameAr: 'مصرف الدم الوطني (تجريبي)', type: 'BLOOD_BANK' as const, governorate: 'بغداد', city: 'باب المعظم' },
    { nameAr: 'مستشفى دجلة العام (تجريبي)', type: 'HOSPITAL' as const, governorate: 'بغداد', city: 'الكرخ' },
    { nameAr: 'مستشفى الرافدين التعليمي (تجريبي)', type: 'HOSPITAL' as const, governorate: 'بابل', city: 'الحلة' },
    { nameAr: 'مستشفى شط العرب (تجريبي)', type: 'HOSPITAL' as const, governorate: 'البصرة', city: 'البصرة' },
    { nameAr: 'مصرف دم أربيل (تجريبي)', type: 'BLOOD_BANK' as const, governorate: 'أربيل', city: 'أربيل' },
    { nameAr: 'مستشفى الفرات العام (تجريبي)', type: 'HOSPITAL' as const, governorate: 'الأنبار', city: 'الفلوجة' },
  ];
  const orgs = [];
  for (const o of orgDefs) {
    const org =
      (await prisma.organization.findFirst({ where: { nameAr: o.nameAr, type: o.type } })) ??
      (await prisma.organization.create({ data: { ...o, status: 'VERIFIED', verifiedAt: new Date(), createdById: ids.approverId } }));
    orgs.push(org);
    for (const role of ['ORG_OWNER', 'LAB_TECH'] as const) {
      await prisma.membership.upsert({ where: { orgId_userId_role: { orgId: org.id, userId: staff.id, role } }, update: { active: true }, create: { orgId: org.id, userId: staff.id, role } });
    }
  }
  const types = ['O+', 'O-', 'A+', 'A-', 'B+', 'B-', 'AB+', 'AB-'];
  const stockByOrg = [
    [84, 6, 68, 12, 59, 8, 31, 4],
    [22, 3, 18, 2, 15, 1, 9, 0],
    [40, 5, 33, 7, 28, 6, 14, 3],
    [35, 2, 29, 9, 24, 4, 11, 2],
    [51, 9, 47, 11, 38, 7, 19, 5],
    [18, 2, 15, 3, 12, 1, 6, 1],
  ];
  for (const [i, org] of orgs.entries()) {
    if (await prisma.bloodInventory.count({ where: { orgId: org.id } })) continue;
    await prisma.bloodInventory.createMany({ data: types.map((t, j) => ({ orgId: org.id, bloodType: t, units: stockByOrg[i][j], updatedById: staff.id })) });
  }

  // Donors: the persona plus a synthetic crowd across governorates.
  const donorCode = () => `DW-${Math.random().toString(36).slice(2, 6).toUpperCase()}-${Math.random().toString(36).slice(2, 6).toUpperCase()}`;
  await prisma.bloodDonor.upsert({
    where: { userId: donorUser.id },
    update: {},
    create: { userId: donorUser.id, donorCode: 'DW-BG-4092', bloodType: 'O+', sex: 'MALE', governorate: 'بغداد', city: 'الكرادة', lastDonationAt: new Date(Date.now() - 140 * 86400_000) },
  });
  const govs = ['بغداد', 'بغداد', 'بغداد', 'بابل', 'البصرة', 'أربيل', 'الأنبار', 'النجف', 'نينوى'];
  const crowd = [];
  for (let i = 0; i < 48; i++) {
    const phone = `+9647700001${String(i).padStart(3, '0')}`;
    const u = await prisma.user.upsert({ where: { phone }, update: {}, create: { phone, fullNameAr: `متبرع تجريبي ${i + 1}` } });
    crowd.push(u);
    if (!(await prisma.bloodDonor.findUnique({ where: { userId: u.id } }))) {
      await prisma.bloodDonor.create({
        data: { userId: u.id, donorCode: donorCode(), bloodType: types[i % 8], sex: i % 3 === 0 ? 'FEMALE' : 'MALE', governorate: govs[i % govs.length], lastDonationAt: i % 5 === 0 ? new Date(Date.now() - 30 * 86400_000) : null },
      });
    }
  }

  // Open calls (long expiry so the trial stays populated), with some responders.
  if (!(await prisma.bloodRequest.count({ where: { orgId: { in: orgs.map((o) => o.id) }, status: 'OPEN' } }))) {
    const far = new Date(Date.now() + 30 * 86400_000);
    const calls = [
      { org: 2, bloodType: 'O-', units: 4, urgency: 'CRITICAL' as const, department: 'العمليات الجراحية', caseRef: 'CASE-4412', note: 'عملية قلب مفتوح طارئة', pledged: 1 },
      { org: 0, bloodType: 'AB-', units: 3, urgency: 'CRITICAL' as const, department: 'مركز الثلاسيميا', caseRef: 'CASE-8820', note: 'أطفال مرضى الثلاسيميا بحاجة لنقل دم عاجل', pledged: 1 },
      { org: 1, bloodType: 'B+', units: 3, urgency: 'CRITICAL' as const, department: 'الطوارئ والإنعاش', caseRef: 'CASE-1093', note: 'مصاب حادث سير', pledged: 2 },
      { org: 3, bloodType: 'A-', units: 2, urgency: 'URGENT' as const, department: 'الأورام', caseRef: 'CASE-5521', note: 'مريض يتلقى العلاج الكيميائي', pledged: 0 },
      { org: 5, bloodType: 'O+', units: 2, urgency: 'URGENT' as const, department: 'النسائية والتوليد', caseRef: 'CASE-3319', note: 'حالة ولادة قيصرية طارئة', pledged: 0 },
      { org: 4, bloodType: 'A+', units: 5, urgency: 'SCHEDULED' as const, department: 'العمليات', caseRef: 'CASE-7710', note: 'عمليات مجدولة هذا الأسبوع', pledged: 1 },
    ];
    let k = 0;
    for (const c of calls) {
      const r = await prisma.bloodRequest.create({
        data: { orgId: orgs[c.org].id, createdById: staff.id, bloodType: c.bloodType, units: c.units, urgency: c.urgency, department: c.department, caseRef: c.caseRef, note: c.note, governorate: orgs[c.org].governorate, expiresAt: far },
      });
      for (let j = 0; j < c.pledged; j++) {
        const compatible = crowd.filter((_, i) => canDonate(types[i % 8], c.bloodType));
        const u = compatible[k++ % compatible.length];
        await prisma.bloodPledge.create({ data: { requestId: r.id, donorUserId: u.id, passCode: `PASS-${7810 + k}`, status: j === 0 ? 'PLEDGED' : 'ARRIVED' } }).catch(() => undefined);
      }
    }
    // A completed call with donations, so the network shows past impact.
    const done = await prisma.bloodRequest.create({
      data: { orgId: orgs[0].id, createdById: staff.id, bloodType: 'O+', units: 2, unitsSecured: 2, urgency: 'URGENT', department: 'الطوارئ', caseRef: 'CASE-1200', governorate: orgs[0].governorate, expiresAt: far, status: 'FULFILLED', closedAt: new Date() },
    });
    for (const u of crowd.filter((_, i) => canDonate(types[i % 8], 'O+')).slice(0, 2)) await prisma.bloodPledge.create({ data: { requestId: done.id, donorUserId: u.id, passCode: `PASS-${Math.floor(1000 + Math.random() * 8999)}`, status: 'DONATED' } });
  }
}

/** Public clinic profiles: nursing (men/women), cosmetic, laser, hair transplant, skin care. Fictional. */
async function seedClinicDirectoryDemo(prisma: PrismaClient, ids: { clinicId: string; receptionistId: string }) {
  const owner = await prisma.user.upsert({ where: { phone: DEMO_PHONES.clinicowner }, update: {}, create: { phone: DEMO_PHONES.clinicowner, fullNameAr: 'مديرة المنشآت التجميلية والتمريضية (تجريبي)' } });
  const svc = (list: [string, number | null][]) => list.map(([name, priceIqd]) => ({ name, priceIqd, note: null }));
  const main = await prisma.organization.findUniqueOrThrow({ where: { id: ids.clinicId } });
  if (!main.category) {
    await prisma.organization.update({
      where: { id: main.id },
      data: {
        category: 'GENERAL', audience: 'ALL', chatEnabled: true, chatContactUserId: ids.receptionistId,
        bio: 'عيادة باطنية وقلبية تجريبية: فحص شامل، تخطيط قلب، ومتابعة الأمراض المزمنة مع تذكير المراجعين بمواعيدهم.',
        hours: 'السبت–الخميس ٤:٠٠–٩:٠٠ مساءً', address: 'المنصور — شارع ١٤ رمضان (عنوان تجريبي)', latitude: 33.3128, longitude: 44.3497,
        services: svc([['كشفية باطنية', 25000], ['تخطيط قلب ECG', 15000], ['إيكو القلب', 40000], ['متابعة ضغط وسكر', 10000]]),
      },
    });
  }
  const dental = await prisma.organization.findFirst({ where: { nameAr: 'مركز ابتسامة الرافدين لطب الأسنان (تجريبي)' } });
  if (dental && !dental.category) {
    await prisma.organization.update({
      where: { id: dental.id },
      data: { category: 'DENTAL', audience: 'ALL', bio: 'مركز أسنان تجريبي: حشوات، علاج عصب، تقويم، زراعة، وتبييض.', hours: 'يوميًا عدا الجمعة ٣:٠٠–١٠:٠٠ مساءً', latitude: 33.3236, longitude: 44.3364, services: svc([['كشف وفحص', 10000], ['حشوة ضوئية', 35000], ['علاج عصب', 125000], ['تبييض', 150000], ['زراعة سن', 650000]]) },
    });
  }
  const defs = [
    { nameAr: 'مركز لمسة للتجميل والليزر (تجريبي)', category: 'COSMETIC', audience: 'WOMEN', governorate: 'بغداد', city: 'زيونة', latitude: 33.3249, longitude: 44.4504, hours: 'السبت–الخميس ١١:٠٠ صباحًا–٨:٠٠ مساءً', bio: 'مركز تجميل نسائي بكادر نسائي بالكامل: حقن تجميلية، نضارة، وليزر إزالة الشعر بأجهزة حديثة. الاستشارة الأولى مجانية.', services: [['استشارة تجميلية', 0], ['بوتوكس (منطقة واحدة)', 150000], ['فيلر شفاه', 250000], ['هيدرافيشل', 60000], ['ليزر إزالة الشعر — الوجه', 35000], ['ليزر إزالة الشعر — جسم كامل', 200000]] },
    { nameAr: 'مركز ضياء لليزر (تجريبي)', category: 'LASER', audience: 'MEN', governorate: 'بغداد', city: 'الكرادة', latitude: 33.3005, longitude: 44.4223, hours: 'يوميًا ٢:٠٠–١٠:٠٠ مساءً', bio: 'مركز ليزر رجالي: إزالة الشعر، تحديد اللحية، وعلاج آثار حب الشباب بجلسات محددة المدة.', services: [['تحديد اللحية بالليزر', 30000], ['إزالة شعر الظهر', 75000], ['ليزر آثار حب الشباب', 90000], ['إزالة الوشم (جلسة)', 60000]] },
    { nameAr: 'مركز الياسمين لزراعة الشعر (تجريبي)', category: 'HAIR_TRANSPLANT', audience: 'ALL', governorate: 'أربيل', city: 'أربيل', latitude: 36.1911, longitude: 44.0092, hours: 'السبت–الخميس ٩:٠٠ صباحًا–٥:٠٠ مساءً', bio: 'زراعة الشعر بتقنيتي FUE وDHI مع متابعة بعد العملية لمدة سنة، وجلسات بلازما PRP.', services: [['استشارة وفحص فروة الرأس', 0], ['زراعة FUE', 1800000], ['زراعة DHI', 2400000], ['زراعة اللحية', 1200000], ['جلسة بلازما PRP', 75000]] },
    { nameAr: 'عيادة نضارة للعناية بالبشرة (تجريبية)', category: 'SKIN_CARE', audience: 'WOMEN', governorate: 'البصرة', city: 'العشار', latitude: 30.5085, longitude: 47.7804, hours: 'السبت–الخميس ١٠:٠٠ صباحًا–٧:٠٠ مساءً', bio: 'عناية بالبشرة بإشراف طبيبة جلدية: تنظيف عميق، تقشير، علاج التصبغات وحب الشباب، وبرامج منزلية.', services: [['تنظيف بشرة عميق', 40000], ['تقشير كيميائي', 70000], ['ميزوثيرابي', 120000], ['علاج التصبغات (جلسة)', 85000]] },
    { nameAr: 'عيادة الرحمة التمريضية — قسم الرجال (تجريبية)', category: 'NURSING', audience: 'MEN', governorate: 'الأنبار', city: 'الفلوجة', latitude: 33.3496, longitude: 43.7843, hours: 'يوميًا ٨:٠٠ صباحًا–١٢:٠٠ ليلًا', bio: 'خدمات تمريضية للرجال بكادر تمريضي ذكوري: زرق الإبر، المغذي، تغيير الضماد، والرعاية المنزلية لكبار السن.', services: [['زرق إبرة', 3000], ['تركيب مغذي', 10000], ['تغيير ضماد', 7000], ['قياس ضغط وسكر', 2000], ['زيارة تمريضية منزلية', 25000], ['تركيب قسطرة بولية', 15000]] },
    { nameAr: 'عيادة الرحمة التمريضية — قسم النساء (تجريبية)', category: 'NURSING', audience: 'WOMEN', governorate: 'الأنبار', city: 'الفلوجة', latitude: 33.3502, longitude: 43.7861, hours: 'يوميًا ٨:٠٠ صباحًا–١٠:٠٠ مساءً', bio: 'قسم نسائي مستقل بكادر تمريضي نسائي: زرق الإبر، المغذي، العناية بالجروح، ورعاية الأم بعد الولادة في البيت.', services: [['زرق إبرة', 3000], ['تركيب مغذي', 10000], ['العناية بالجروح', 7000], ['رعاية ما بعد الولادة (منزلية)', 30000], ['قياس ضغط وسكر', 2000]] },
    { nameAr: 'عيادة الشفاء التمريضية (تجريبية)', category: 'NURSING', audience: 'ALL', governorate: 'نينوى', city: 'الموصل', latitude: 36.3456, longitude: 43.1450, hours: 'يوميًا ٢٤ ساعة', bio: 'عيادة تمريضية على مدار الساعة بقسمين منفصلين للرجال والنساء.', services: [['زرق إبرة', 3000], ['تركيب مغذي', 10000], ['تخطيط قلب', 10000], ['زيارة منزلية', 25000]] },
  ] as const;
  for (const d of defs) {
    const exists = await prisma.organization.findFirst({ where: { nameAr: d.nameAr, type: 'CLINIC' } });
    if (exists) continue;
    const org = await prisma.organization.create({
      data: {
        type: 'CLINIC', nameAr: d.nameAr, governorate: d.governorate, city: d.city, address: `${d.city} (عنوان تجريبي)`, status: 'VERIFIED', verifiedAt: new Date(), createdById: owner.id,
        category: d.category, audience: d.audience, bio: d.bio, hours: d.hours, latitude: d.latitude, longitude: d.longitude,
        phone: DEMO_PHONES.clinicowner, whatsapp: DEMO_PHONES.clinicowner, chatEnabled: true, chatContactUserId: owner.id,
        services: svc(d.services.map(([n, p]) => [n, p] as [string, number])),
      },
    });
    await prisma.membership.create({ data: { orgId: org.id, userId: owner.id, role: 'ORG_OWNER' } });
  }
}

/** Follow-up visits for the demo doctor: some coming up, some missed, one for the patient persona. */
async function seedFollowUpDemo(prisma: PrismaClient, ids: { doctorId: string; clinicId: string; patientUserId: string }) {
  const today = toBaghdad(new Date()).dateStr;
  const day = (n: number) => new Date(new Date(`${today}T12:00:00Z`).getTime() + n * 86_400_000).toISOString().slice(0, 10);
  const people = [
    { enkiduId: 'ENK-IQ-DEMO-0201', firstNameAr: 'كريم', lastNameAr: 'ناصر', sex: 'MALE' as const, birthDate: '1961-04-11', phone: '+9647700002001', offset: 1, minute: 20 * 60 + 40, status: 'BOOKED' as const },
    { enkiduId: 'ENK-IQ-DEMO-0202', firstNameAr: 'سعاد', lastNameAr: 'إبراهيم', sex: 'FEMALE' as const, birthDate: '1970-09-23', phone: '+9647700002002', offset: 3, minute: 17 * 60, status: 'BOOKED' as const },
    { enkiduId: 'ENK-IQ-DEMO-0203', firstNameAr: 'عمر', lastNameAr: 'فاضل', sex: 'MALE' as const, birthDate: '1983-02-05', phone: '+9647700002003', offset: 12, minute: 18 * 60 + 20, status: 'BOOKED' as const },
    { enkiduId: 'ENK-IQ-DEMO-0204', firstNameAr: 'هدى', lastNameAr: 'سلمان', sex: 'FEMALE' as const, birthDate: '1958-12-30', phone: '+9647700002004', offset: -2, minute: 17 * 60 + 20, status: 'NO_SHOW' as const },
    { enkiduId: 'ENK-IQ-DEMO-0205', firstNameAr: 'جاسم', lastNameAr: 'محمد', sex: 'MALE' as const, birthDate: '1966-06-17', phone: '+9647700002005', offset: -5, minute: 19 * 60, status: 'BOOKED' as const },
  ];
  const make = async (patientId: string, offset: number, minute: number, status: 'BOOKED' | 'NO_SHOW') => {
    const startsAt = fromBaghdad(day(offset), minute);
    // Idempotent across daily restarts: one past (missed) and one upcoming follow-up per demo patient.
    const has = await prisma.appointment.count({
      where: { patientId, doctorUserId: ids.doctorId, visitType: 'FOLLOW_UP', startsAt: offset < 0 ? { lt: new Date() } : { gte: new Date() }, status: { in: ['BOOKED', 'NO_SHOW'] } },
    });
    if (has) return;
    try {
      await prisma.appointment.create({ data: { patientId, doctorUserId: ids.doctorId, orgId: ids.clinicId, startsAt, endsAt: new Date(startsAt.getTime() + 20 * 60_000), status, visitType: 'FOLLOW_UP', reason: 'مراجعة', createdById: ids.doctorId } });
      await prisma.careGrant.create({ data: { patientId, granteeUserId: ids.doctorId, orgId: ids.clinicId, source: 'APPOINTMENT', expiresAt: new Date(startsAt.getTime() + 30 * 86_400_000) } });
    } catch (e) {
      console.warn('follow-up demo skipped:', (e as Error).message.split('\n').slice(-3).join(' '));
    }
  };
  for (const pdef of people) {
    const { offset, minute, status, birthDate, ...data } = pdef;
    const p =
      (await prisma.patient.findUnique({ where: { enkiduId: data.enkiduId } })) ??
      (await prisma.patient.create({ data: { ...data, birthDate: new Date(birthDate), governorate: 'بغداد', createdById: ids.doctorId } }));
    await make(p.id, offset, minute, status);
  }
  const ali = await prisma.patient.findUnique({ where: { userId: ids.patientUserId } });
  if (ali) await make(ali.id, 20, 18 * 60 + 40, 'BOOKED');
}

/**
 * Imaging centre + orders sent instantly from the clinic: one CT and one MRI study (synthetic
 * DICOM phantoms) already reported, and orders still waiting at the lab and imaging centre.
 */
async function seedImagingDemo(prisma: PrismaClient, ids: { doctorId: string; clinicId: string; labId: string; labTechId: string; patientUserId: string }) {
  let centre = await prisma.organization.findFirst({ where: { nameAr: 'مركز الرافدين للأشعة والرنين والمفراس (تجريبي)', type: 'RADIOLOGY' } });
  if (!centre) {
    centre = await prisma.organization.create({ data: { type: 'RADIOLOGY', nameAr: 'مركز الرافدين للأشعة والرنين والمفراس (تجريبي)', governorate: 'بغداد', city: 'الحارثية', status: 'VERIFIED', verifiedAt: new Date(), createdById: ids.labTechId } });
  }
  for (const role of ['ORG_OWNER', 'RADIOLOGIST'] as const) {
    await prisma.membership.upsert({ where: { orgId_userId_role: { orgId: centre.id, userId: ids.labTechId, role } }, update: { active: true }, create: { orgId: centre.id, userId: ids.labTechId, role } });
  }
  const patient = await prisma.patient.findUnique({ where: { userId: ids.patientUserId } });
  if (!patient) return;
  const grant = (orgId: string) => prisma.careGrant.create({ data: { patientId: patient.id, granteeUserId: ids.labTechId, orgId, source: 'REFERRAL', expiresAt: new Date(Date.now() + 60 * 86_400_000) } });

  // Files live on the server disk; recreate them if a redeploy wiped the disk.
  const dir = loadConfig().storageDir;
  await mkdir(dir, { recursive: true });
  const ensureFile = async (key: string, kind: 'CT' | 'MR') => {
    const data = phantomDicom(kind, '2.25.20261214');
    if (!existsSync(join(dir, key))) await writeFile(join(dir, key), data, { mode: 0o600 });
    const f = await prisma.fileObject.findFirst({ where: { storageKey: key } });
    return f ?? prisma.fileObject.create({ data: { ownerUserId: ids.labTechId, storageKey: key, mimeType: 'application/dicom', sizeBytes: data.length, sha256: createHash('sha256').update(data).digest('hex'), purpose: 'MEDICAL_DOCUMENT' } });
  };
  const ct = await ensureFile('demo-phantom-head-ct.dcm', 'CT');
  const mr = await ensureFile('demo-phantom-brain-mr.dcm', 'MR');
  if (await prisma.investigationOrder.count({ where: { targetOrgId: centre.id } })) return;

  await grant(centre.id);
  await grant(ids.labId);
  const doc = (fileId: string, title: string) =>
    prisma.medicalDocument.create({ data: { patientId: patient.id, kind: 'RADIOLOGY_IMAGE', title, fileId, orgId: centre!.id, uploadedById: ids.labTechId, source: 'CLINICIAN_VERIFIED', studyDate: new Date() } });
  const d1 = await doc(ct.id, 'مفراس الرأس دون صبغة (صورة تجريبية)');
  const d2 = await doc(mr.id, 'رنين الدماغ T1 (صورة تجريبية)');
  await prisma.investigationOrder.createMany({
    data: [
      {
        patientId: patient.id, orderedById: ids.doctorId, orgId: ids.clinicId, targetOrgId: centre.id, kind: 'RADIOLOGY', name: 'مفراس الرأس CT + رنين الدماغ MRI', status: 'RESULT_READY',
        resultSummary: 'لا نزف حاد ولا تأثير كتلي. بؤرة صغيرة عالية الكثافة في الفص الجداري الأيمن تحتاج متابعة (نتيجة تجريبية).', documentIds: [d1.id, d2.id], resultDocumentId: d1.id,
      },
      { patientId: patient.id, orderedById: ids.doctorId, orgId: ids.clinicId, targetOrgId: centre.id, kind: 'RADIOLOGY', name: 'رنين الفقرات القطنية', status: 'ORDERED', urgent: true, notes: 'ألم أسفل الظهر مع تنميل في الساق اليسرى' },
      { patientId: patient.id, orderedById: ids.doctorId, orgId: ids.clinicId, targetOrgId: ids.labId, kind: 'LAB', name: 'صورة دم كاملة CBC + وظائف الكلى', status: 'ORDERED' },
    ],
  });
}

/** A medical-supplies office and a baby-formula shop with products and an open order. Fictional. */
async function seedStoresDemo(prisma: PrismaClient, ids: { patientUserId: string; doctorId: string; clinicId: string }) {
  const owner = await prisma.user.upsert({ where: { phone: DEMO_PHONES.storeowner }, update: {}, create: { phone: DEMO_PHONES.storeowner, fullNameAr: 'صاحب مكتب المستلزمات ومحل الحليب (تجريبي)' } });
  const stores = [
    {
      type: 'MEDICAL_SUPPLY' as const, nameAr: 'مكتب الحكمة للمستلزمات الطبية (تجريبي)', city: 'باب المعظم', lat: 33.3483, lng: 44.3870,
      bio: 'مستلزمات طبية وجراحية للعيادات والمستشفيات والمنازل: أجهزة قياس، مستهلكات، كراسي متحركة، ومستلزمات أسنان. التوصيل داخل بغداد.',
      products: [
        ['جهاز قياس ضغط إلكتروني', 'Omron', 'أجهزة قياس', 'قطعة', 45000],
        ['جهاز قياس السكر مع 50 شريط', 'Accu-Chek', 'أجهزة قياس', 'علبة', 38000],
        ['كفوف طبية نتريل (100 قطعة)', null, 'مستهلكات', 'علبة', 9000],
        ['كمامات طبية ثلاث طبقات (50)', null, 'مستهلكات', 'علبة', 4000],
        ['سرنجات 5 مل (100)', null, 'مستهلكات', 'كرتون', 12000],
        ['شاش معقّم 10×10 (100)', null, 'جروح وضمادات', 'علبة', 7500],
        ['خيوط جراحية 3/0 (12)', null, 'جراحة', 'علبة', 30000],
        ['جهاز أوكسجين نبضي (Oximeter)', null, 'أجهزة قياس', 'قطعة', 15000],
        ['كرسي متحرك قابل للطي', null, 'أجهزة ومعدات', 'قطعة', 185000],
        ['جهاز رذاذ (Nebulizer)', 'Omron', 'أجهزة ومعدات', 'قطعة', 60000],
      ] as [string, string | null, string, string, number][],
    },
    {
      type: 'BABY_STORE' as const, nameAr: 'محل براعم لحليب الأطفال (تجريبي)', city: 'اليرموك', lat: 33.2985, lng: 44.3432,
      bio: 'حليب أطفال بجميع المراحل وحليب خاص (خالٍ من اللاكتوز، مضاد للارتجاع، للأطفال الخدّج)، مع رضّاعات وحفاضات. نتأكد من تاريخ الصلاحية في كل علبة.',
      products: [
        ['حليب أطفال مرحلة 1 (0–6 أشهر) 400غ', 'Similac', 'مرحلة 1', 'علبة', 18000, '0–6 أشهر'],
        ['حليب أطفال مرحلة 2 (6–12 شهر) 400غ', 'Similac', 'مرحلة 2', 'علبة', 17500, '6–12 شهر'],
        ['حليب أطفال مرحلة 3 (1–3 سنوات) 400غ', 'Nan', 'مرحلة 3', 'علبة', 16000, '1–3 سنوات'],
        ['حليب خالٍ من اللاكتوز 400غ', 'Aptamil', 'حليب خاص', 'علبة', 22000, '0–12 شهر'],
        ['حليب مضاد للارتجاع AR 400غ', 'Nan', 'حليب خاص', 'علبة', 21000, '0–12 شهر'],
        ['حليب للخدّج Pre 400غ', 'Aptamil', 'حليب خاص', 'علبة', 26000, 'الخدّج'],
        ['رضّاعة زجاج 240 مل', 'Philips Avent', 'مستلزمات', 'قطعة', 9000, null],
        ['حفاضات مقاس 3 (60)', 'Pampers', 'حفاضات', 'كيس', 15000, '6–10 كغ'],
      ] as [string, string | null, string, string, number, string | null][],
    },
  ];
  for (const st of stores) {
    let org = await prisma.organization.findFirst({ where: { nameAr: st.nameAr, type: st.type } });
    if (!org) {
      org = await prisma.organization.create({
        data: {
          type: st.type, nameAr: st.nameAr, governorate: 'بغداد', city: st.city, address: `${st.city} (عنوان تجريبي)`, status: 'VERIFIED', verifiedAt: new Date(), createdById: owner.id,
          category: st.type, audience: 'ALL', bio: st.bio, hours: 'يوميًا ٩:٠٠ صباحًا–١٠:٠٠ مساءً', latitude: st.lat, longitude: st.lng, landmark: 'قرب الساحة العامة (تجريبي)',
          phone: DEMO_PHONES.storeowner, whatsapp: DEMO_PHONES.storeowner, chatEnabled: true, chatContactUserId: owner.id,
          services: [{ name: 'توصيل داخل بغداد', priceIqd: 5000, note: null }, { name: 'استلام من المحل', priceIqd: 0, note: null }],
        },
      });
      await prisma.membership.create({ data: { orgId: org.id, userId: owner.id, role: 'ORG_OWNER' } });
      for (const [name, brand, category, unit, priceIqd, ageRange] of st.products as [string, string | null, string, string, number, string | null | undefined][]) {
        await prisma.storeProduct.create({ data: { orgId: org.id, name, brand, category, unit, priceIqd, ageRange: ageRange ?? null, inStock: !name.includes('Pre') } });
      }
    }
    if (!(await prisma.storeOrder.count({ where: { orgId: org.id } }))) {
      const products = await prisma.storeProduct.findMany({ where: { orgId: org.id, inStock: true }, take: 2, orderBy: { priceIqd: 'asc' } });
      const items = products.map((p, i) => ({ productId: p.id, name: p.name, priceIqd: p.priceIqd, qty: i + 1 }));
      const byClinic = st.type === 'MEDICAL_SUPPLY';
      await prisma.storeOrder.create({
        data: {
          orderNumber: `ENK-S-DEMO-${randomBytes(2).toString('hex').toUpperCase()}`, orgId: org.id, buyerUserId: byClinic ? ids.doctorId : ids.patientUserId, buyerOrgId: byClinic ? ids.clinicId : null,
          items, totalIqd: items.reduce((t, i) => t + i.priceIqd * i.qty, 0), fulfilment: byClinic ? 'DELIVERY' : 'PICKUP', address: byClinic ? 'المنصور — عيادة الرافدين (تجريبي)' : null,
          phone: byClinic ? DEMO_PHONES.doctor : DEMO_PHONES.patient, note: byClinic ? 'يرجى التوصيل قبل الساعة الرابعة عصرًا' : null,
        },
      });
    }
  }
}
