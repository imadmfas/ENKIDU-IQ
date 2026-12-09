/**
 * Synthetic demo network for the STAGING environment only (DEPLOYMENT_KIND=staging).
 * Every person and organisation here is fictional; phone numbers are the 0770 000 000x test range.
 * Idempotent: safe to run on every start.
 */
import { PrismaClient } from '@prisma/client';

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
  console.log('Staging demo network ready (synthetic data).');
}
