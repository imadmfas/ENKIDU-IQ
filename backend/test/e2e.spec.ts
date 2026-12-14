/**
 * End-to-end tests against a real PostgreSQL database.
 * They exercise the safety properties required by spec §29: privacy, tenant isolation,
 * concurrency, idempotency, immutability and the contract's financial rules.
 * All people and numbers here are synthetic.
 */
import { ReminderScheduler } from '../src/notifications/notifications';
import { INestApplication } from '@nestjs/common';
import { PrismaClient } from '@prisma/client';
import { Api, PDF, configureTestEnv, fakePhone, key, resetDatabase } from './helpers';

configureTestEnv();

// Imported after env configuration on purpose.
import { ConsoleOtpSender } from '../src/auth/otp-sender';
import { createApp } from '../src/bootstrap';
import { normalizeIraqiMobile, toBaghdad } from '../src/common/iraq';

let app: INestApplication;
let db: PrismaClient;

async function login(phone: string, name = 'مستخدم تجريبي'): Promise<Api> {
  const anon = new Api(app);
  await anon.post('/auth/otp/request', { phone }).expect(200);
  const code = ConsoleOtpSender.outbox.get(normalizeIraqiMobile(phone)!)!;
  const res = await anon.post('/auth/otp/verify', { phone, code, fullNameAr: name, deviceLabel: 'jest' }).expect(200);
  return new Api(app, res.body.accessToken);
}

async function userId(api: Api) {
  return (await api.get('/me').expect(200)).body.id as string;
}

// Shared world
let admin: Api, docA: Api, docB: Api, pat1: Api, pat2: Api, pharmacist: Api, labTech: Api, recepY: Api;
let docAId: string, docBId: string, pharmacistId: string;
let clinicX: string, clinicY: string, pharmacy: string, lab: string;
let p1: string, p2: string;
const tomorrow = toBaghdad(new Date(Date.now() + 86400_000));

beforeAll(async () => {
  resetDatabase();
  db = new PrismaClient({ datasources: { db: { url: process.env.DATABASE_URL } } });
  app = await createApp();
  await app.init();

  const adminPhone = fakePhone();
  await db.user.create({ data: { phone: normalizeIraqiMobile(adminPhone)!, fullNameAr: 'مشرف المنصة', platformRoles: ['SUPER_ADMIN'] } });
  admin = await login(adminPhone);
}, 120_000);

afterAll(async () => {
  await app?.close();
  await db?.$disconnect();
});

async function makeDoctor(name: string) {
  const api = await login(fakePhone(), name);
  const file = await api.upload('CREDENTIAL', PDF).expect(201);
  await api
    .put('/doctors/me/profile', { kind: 'DOCTOR', specialty: 'طب الأسرة', licenseNumber: `LIC-${key().slice(0, 6)}`, governorate: 'بغداد', credentialFileIds: [file.body.id], consultationFeeIqd: 25000 })
    .expect(200);
  const id = await userId(api);
  await admin.post(`/admin/doctors/${id}/verify`, { decision: 'VERIFIED' }).expect(201);
  return { api, id };
}

async function makeOrg(owner: Api, type: string, nameAr: string) {
  const res = await owner.post('/orgs', { type, nameAr, governorate: 'بغداد', city: 'الكرادة' }).expect(201);
  await admin.post(`/admin/orgs/${res.body.id}/verify`, { decision: 'VERIFIED' }).expect(201);
  return res.body.id as string;
}

describe('authentication', () => {
  it('rejects non-Iraqi numbers and requires a name for new accounts', async () => {
    const anon = new Api(app);
    await anon.post('/auth/otp/request', { phone: '+14155550000' }).expect(400);
    const phone = fakePhone();
    await anon.post('/auth/otp/request', { phone }).expect(200);
    const code = ConsoleOtpSender.outbox.get(normalizeIraqiMobile(phone)!)!;
    const r = await anon.post('/auth/otp/verify', { phone, code }).expect(400);
    expect(r.body.code).toBe('NAME_REQUIRED');
    const wrong = code === '000000' ? '111111' : '000000';
    await anon.post('/auth/otp/verify', { phone, code: wrong, fullNameAr: 'اسم' }).expect(400);
    await anon.post('/auth/otp/verify', { phone, code, fullNameAr: 'اسم جديد' }).expect(200);
    // a code is single-use
    await anon.post('/auth/otp/verify', { phone, code, fullNameAr: 'اسم جديد' }).expect(400);
  });

  it('rotates refresh tokens and revokes on logout', async () => {
    const anon = new Api(app);
    const phone = fakePhone();
    await anon.post('/auth/otp/request', { phone }).expect(200);
    const code = ConsoleOtpSender.outbox.get(normalizeIraqiMobile(phone)!)!;
    const s = (await anon.post('/auth/otp/verify', { phone, code, fullNameAr: 'تجربة الجلسات' }).expect(200)).body;
    const r1 = (await anon.post('/auth/refresh', { refreshToken: s.refreshToken }).expect(200)).body;
    await anon.post('/auth/refresh', { refreshToken: s.refreshToken }).expect(403); // old one is dead
    const api = new Api(app, r1.accessToken);
    await api.get('/me').expect(200);
    await api.post('/auth/logout').expect(204);
    await api.get('/me').expect(401);
  });

  it('has no password-less demo entry outside a staging trial', async () => {
    await new Api(app).post('/auth/demo', { persona: 'doctor' }).expect(404);
  });

  it('requires authentication for private routes', async () => {
    await new Api(app).get('/me').expect(401);
    await new Api(app, 'garbage').get('/me').expect(401);
  });
});

describe('setup of a small synthetic network', () => {
  it('creates verified doctors, organisations, staff and patients', async () => {
    ({ api: docA, id: docAId } = await makeDoctor('د. أحمد التجريبي'));
    ({ api: docB, id: docBId } = await makeDoctor('د. بشرى التجريبية'));
    clinicX = await makeOrg(docA, 'CLINIC', 'عيادة إكس');
    clinicY = await makeOrg(docB, 'CLINIC', 'عيادة واي');
    await docA.post(`/orgs/${clinicX}/members`, { phone: (await docA.get('/me')).body.phone, role: 'DOCTOR' }).expect(201);
    await docB.post(`/orgs/${clinicY}/members`, { phone: (await docB.get('/me')).body.phone, role: 'DOCTOR' }).expect(201);

    const pharmOwner = await login(fakePhone(), 'مالك الصيدلية');
    pharmacy = await makeOrg(pharmOwner, 'PHARMACY', 'صيدلية الرافدين التجريبية');
    const phPhone = fakePhone();
    pharmacist = await login(phPhone, 'صيدلاني تجريبي');
    pharmacistId = await userId(pharmacist);
    await pharmOwner.post(`/orgs/${pharmacy}/members`, { phone: phPhone, role: 'PHARMACIST' }).expect(201);

    const labOwner = await login(fakePhone(), 'مالك المختبر');
    lab = await makeOrg(labOwner, 'LABORATORY', 'مختبر تجريبي');
    const ltPhone = fakePhone();
    labTech = await login(ltPhone, 'فني مختبر');
    await labOwner.post(`/orgs/${lab}/members`, { phone: ltPhone, role: 'LAB_TECH' }).expect(201);

    const rPhone = fakePhone();
    recepY = await login(rPhone, 'موظفة استقبال');
    await docB.post(`/orgs/${clinicY}/members`, { phone: rPhone, role: 'RECEPTIONIST' }).expect(201);

    pat1 = await login(fakePhone(), 'مريض أول');
    pat2 = await login(fakePhone(), 'مريضة ثانية');
    p1 = (await pat1.post('/patients/me', { firstNameAr: 'سالم', lastNameAr: 'تجريبي', sex: 'MALE', birthDate: '1990-05-01', governorate: 'بغداد' }).expect(201)).body.id;
    p2 = (await pat2.post('/patients/me', { firstNameAr: 'ليلى', lastNameAr: 'تجريبية', sex: 'FEMALE', birthDate: '1985-02-11' }).expect(201)).body.id;
    const me = (await pat1.get('/patients/me').expect(200)).body;
    expect(me.enkiduId).toMatch(/^ENK-IQ-[2-9A-HJKMNP-Z]{4}-[2-9A-HJKMNP-Z]{4}$/);
  }, 120_000);

  it('started a free three-month trial on verification', async () => {
    const sub = (await docA.get('/subscriptions/me').expect(200)).body.current;
    expect(sub.effectiveStatus).toBe('TRIAL');
    const months = (new Date(sub.endsAt).getTime() - new Date(sub.startsAt).getTime()) / (30 * 86400_000);
    expect(months).toBeGreaterThan(2.9);
  });
});

describe('privacy and access control', () => {
  it('nobody without a care relationship can open a chart — not even admins', async () => {
    await docB.get(`/patients/${p1}`).expect(404);
    await admin.get(`/patients/${p1}`).expect(404);
    await pharmacist.get(`/patients/${p1}`).expect(404);
    await pat2.get(`/patients/${p1}`).expect(404);
    await pat1.get(`/patients/${p1}`).expect(200);
  });

  it('there is no lookup of patients by Enkidu ID', async () => {
    const me = (await pat1.get('/patients/me')).body;
    await docB.get(`/patients/${me.enkiduId}`).expect(400); // not a UUID: no such route semantics
    await docB.get(`/patients?enkiduId=${me.enkiduId}`).expect(404);
  });

  it('organisations are isolated from one another', async () => {
    await recepY.get(`/orgs/${clinicX}/appointments?date=${tomorrow.dateStr}`).expect(403);
    await recepY.get(`/orgs/${clinicY}/appointments?date=${tomorrow.dateStr}`).expect(200);
  });
});

describe('appointments', () => {
  let apptId: string;
  let slot: string;

  it('publishes availability and offers slots', async () => {
    await docA.put('/doctors/me/availability', { orgId: clinicX, items: [{ weekday: tomorrow.weekday, startMinute: 8 * 60, endMinute: 14 * 60, slotMinutes: 30 }] }).expect(200);
    const res = await new Api(app).get(`/public/doctors/${docAId}/slots?orgId=${clinicX}&date=${tomorrow.dateStr}`).expect(200);
    expect(res.body.slots.length).toBe(12);
    slot = res.body.slots[0].startsAt;
  });

  it('prevents double booking under concurrency', async () => {
    // Six simultaneous attempts on the same slot: exactly one may succeed, the rest get a clean 409.
    const attempts = await Promise.all(
      Array.from({ length: 6 }, (_, i) => (i % 2 ? pat2 : pat1).post('/appointments', { doctorUserId: docAId, orgId: clinicX, startsAt: slot, idempotencyKey: key() })),
    );
    const statuses = attempts.map((r) => r.status).sort();
    expect(statuses).toEqual([201, 409, 409, 409, 409, 409]);
    const winner = attempts.find((r) => r.status === 201)!;
    // make sure p1 owns an appointment with doctor A for the rest of the suite
    if (winner.body.patientId !== p1) {
      const res = await new Api(app).get(`/public/doctors/${docAId}/slots?orgId=${clinicX}&date=${tomorrow.dateStr}`);
      const r = await pat1.post('/appointments', { doctorUserId: docAId, orgId: clinicX, startsAt: res.body.slots[0].startsAt, idempotencyKey: key() }).expect(201);
      apptId = r.body.id;
    } else apptId = winner.body.id;
  });

  it('returns the same booking for a retried request (idempotency)', async () => {
    const res = await new Api(app).get(`/public/doctors/${docAId}/slots?orgId=${clinicX}&date=${tomorrow.dateStr}`);
    const k = key();
    const first = await pat1.post('/appointments', { doctorUserId: docAId, orgId: clinicX, startsAt: res.body.slots[1].startsAt, idempotencyKey: k }).expect(201);
    const again = await pat1.post('/appointments', { doctorUserId: docAId, orgId: clinicX, startsAt: res.body.slots[1].startsAt, idempotencyKey: k }).expect(201);
    expect(again.body.id).toBe(first.body.id);
    await pat1.post(`/appointments/${first.body.id}/cancel`, { reason: 'تجربة' }).expect(201);
  });

  it('booking gives the doctor (only) access to the chart', async () => {
    await docA.get(`/patients/${p1}`).expect(200);
    await docB.get(`/patients/${p1}`).expect(404);
    const day = (await docA.get(`/appointments/doctor?date=${tomorrow.dateStr}`).expect(200)).body;
    expect(day.some((a: { id: string }) => a.id === apptId)).toBe(true);
  });
});

describe('clinic cockpit', () => {
  it('manual confirmation: patient bookings arrive as requests the doctor accepts or wait-lists', async () => {
    await docA.put('/doctors/me/settings', { autoAcceptBookings: false, consultationFeeIqd: 30000 }).expect(200);
    const slots = (await new Api(app).get(`/public/doctors/${docAId}/slots?orgId=${clinicX}&date=${tomorrow.dateStr}`)).body.slots;
    const r = (await pat2.post('/appointments', { doctorUserId: docAId, orgId: clinicX, startsAt: slots[5].startsAt, idempotencyKey: key() }).expect(201)).body;
    expect(r.status).toBe('REQUESTED');
    expect(r.feeIqd).toBe(30000);
    // a requested booking still holds the slot
    const after = (await new Api(app).get(`/public/doctors/${docAId}/slots?orgId=${clinicX}&date=${tomorrow.dateStr}`)).body.slots;
    expect(after.some((x: { startsAt: string }) => x.startsAt === slots[5].startsAt)).toBe(false);
    await docA.post(`/appointments/${r.id}/waitlist`).expect(201);
    const board = (await docA.get(`/clinic/board?date=${tomorrow.dateStr}`).expect(200)).body;
    expect(board.requests.some((x: { id: string; status: string }) => x.id === r.id && x.status === 'WAITLISTED')).toBe(true);
    const accepted = (await docA.post(`/appointments/${r.id}/accept`).expect(201)).body;
    expect(accepted.status).toBe('BOOKED');
    await pat2.post(`/appointments/${r.id}/accept`).expect(404); // patients cannot accept
    await docA.put('/doctors/me/settings', { autoAcceptBookings: true }).expect(200);
  });

  it('patient flow: arrival notifies the doctor, then exam room, fee and completion', async () => {
    const today = toBaghdad(new Date()).dateStr;
    // book directly for today through the database helper path: use the doctor's own booking for a near slot
    await docA.put('/doctors/me/availability', { orgId: clinicX, items: [{ weekday: tomorrow.weekday, startMinute: 8 * 60, endMinute: 14 * 60, slotMinutes: 30 }, { weekday: toBaghdad(new Date()).weekday, startMinute: 0, endMinute: 1440, slotMinutes: 30 }] }).expect(200);
    const slots = (await new Api(app).get(`/public/doctors/${docAId}/slots?orgId=${clinicX}&date=${today}`)).body.slots;
    if (!slots.length) return; // end of the Baghdad day: nothing bookable today
    const a = (await pat1.post('/appointments', { doctorUserId: docAId, orgId: clinicX, startsAt: slots[0].startsAt, idempotencyKey: key() }).expect(201)).body;
    const checked = (await pat1.post(`/appointments/${a.id}/check-in`).expect(201)).body;
    expect(checked.arrivedAt).toBeTruthy();
    const notes = (await docA.get('/notifications').expect(200)).body.items;
    expect(notes.some((n: { type: string }) => n.type === 'PATIENT_ARRIVED')).toBe(true);
    expect((await docA.post(`/appointments/${a.id}/start-exam`).expect(201)).body.status).toBe('IN_EXAM');
    await docA.post(`/appointments/${a.id}/payment`, { feeIqd: 30000, paid: true }).expect(201);
    await docA.post(`/appointments/${a.id}/complete`).expect(201);
    const board = (await docA.get(`/clinic/board?date=${today}`).expect(200)).body;
    expect(board.stats.completed).toBeGreaterThanOrEqual(1);
    expect(board.stats.revenuePaidIqd).toBeGreaterThanOrEqual(30000);
  });

  it('walk-in file with age only, then a prescription carrying complaint and diagnosis', async () => {
    await docA.post('/patients', { orgId: clinicX, firstNameAr: 'حسين', lastNameAr: 'علي', sex: 'MALE' }).expect(400);
    const p = (await docA.post('/patients', { orgId: clinicX, firstNameAr: 'حسين', lastNameAr: 'علي', sex: 'MALE', ageYears: 40 }).expect(201)).body;
    expect(p.birthDateEstimated).toBe(true);
    expect(new Date().getUTCFullYear() - new Date(p.birthDate).getUTCFullYear()).toBe(40);
    expect(p.enkiduId).toMatch(/^ENK-IQ-/);
    const rx = (await docA
      .post('/prescriptions', {
        patientId: p.id,
        orgId: clinicX,
        chiefComplaint: 'Sore throat and fever for 3 days',
        diagnosis: 'Acute tonsillitis',
        items: [{ medicationName: 'Paracetamol', genericName: 'paracetamol', strength: '500 mg', dosageForm: 'tablet', route: 'oral', frequency: '1 x 3', durationDays: 5, quantity: 1 }],
        idempotencyKey: key(),
      })
      .expect(201)).body;
    expect(rx.diagnosis).toBe('Acute tonsillitis');
    expect(rx.chiefComplaint).toContain('Sore throat');
    expect(rx.patient.birthDateEstimated).toBe(true);
    const list = (await docA.get(`/patients/${p.id}/prescriptions`).expect(200)).body;
    expect(list[0].diagnosis).toBe('Acute tonsillitis');
  });

  it('dentistry: odontogram, treatment plan with instalments, exam and chair', async () => {
    const p = (await docA.post('/patients', { orgId: clinicX, firstNameAr: 'سجى', lastNameAr: 'محمد', sex: 'FEMALE', ageYears: 22 }).expect(201)).body;
    await docA.post(`/patients/${p.id}/dental/teeth`, { orgId: clinicX, tooth: 19, condition: 'CARIES' }).expect(400);
    const r = (await docA
      .post(`/patients/${p.id}/dental/teeth`, { orgId: clinicX, tooth: 16, condition: 'CARIES', surfaces: 'MO', diagnosis: 'Irreversible pulpitis', details: { canals: 3 }, plan: { procedure: 'RCT', feeIqd: 150000, sessionsPlanned: 3 } })
      .expect(201)).body;
    expect(r.treatment.status).toBe('PLANNED');
    await docA.post(`/dental/treatments/${r.treatment.id}/payments`, { amountIqd: 50000 }).expect(201);
    await docA.post(`/dental/treatments/${r.treatment.id}/payments`, { amountIqd: 200000 }).expect(422); // over the balance
    const progressed = (await docA.patch(`/dental/treatments/${r.treatment.id}`, { sessionsDone: 1 }).expect(200)).body;
    expect(progressed.status).toBe('IN_PROGRESS');
    expect(progressed.balanceIqd).toBe(100000);
    await docA.patch(`/dental/treatments/${r.treatment.id}`, { status: 'DONE' }).expect(200);
    const chart = (await docA.get(`/patients/${p.id}/dental`).expect(200)).body;
    expect(chart.teeth.find((t: { tooth: number }) => t.tooth === 16).condition).toBe('ROOT_CANAL');
    const extraction = (await docA.post(`/patients/${p.id}/dental/teeth`, { orgId: clinicX, tooth: 48, condition: 'IMPACTED', plan: { procedure: 'SURGICAL_EXTRACTION', status: 'DONE', feeIqd: 75000 } }).expect(201)).body;
    expect(extraction.record.condition).toBe('MISSING');
    await docA.post(`/patients/${p.id}/dental/exams`, { orgId: clinicX, data: { bop: 'localized', angleClass: 'I' } }).expect(201);
    const mine = (await docA.get('/dental/treatments?scope=balance').expect(200)).body;
    expect(mine.totals.outstandingIqd).toBeGreaterThanOrEqual(100000 + 75000);
    await pat2.get(`/patients/${p.id}/dental`).expect(404);
    const fin = (await docA.get(`/clinic/${clinicX}/finance`).expect(200)).body;
    expect(fin.treatmentRevenueIqd).toBeGreaterThanOrEqual(50000);
  });

  it('clinic gate: PIN lock, unlock and lockout', async () => {
    const anon = new Api(app);
    const phone = fakePhone();
    await anon.post('/auth/otp/request', { phone }).expect(200);
    const code = ConsoleOtpSender.outbox.get(normalizeIraqiMobile(phone)!)!;
    const s = (await anon.post('/auth/otp/verify', { phone, code, fullNameAr: 'مستخدم القفل' }).expect(200)).body;
    const api = new Api(app, s.accessToken);
    await api.post('/auth/pin', { pin: '1234' }).expect(400); // too weak
    await api.post('/auth/pin', { pin: '2580' }).expect(200);
    await api.post('/auth/pin', { pin: '1357' }).expect(403); // current PIN needed to change it
    await api.get('/me').expect(200); // a fresh OTP sign-in counts as unlocked
    await api.post('/auth/lock').expect(200);
    const locked = await api.get('/me').expect(401);
    expect(locked.body.code).toBe('PIN_REQUIRED');
    expect((await anon.post('/auth/refresh', { refreshToken: s.refreshToken }).expect(401)).body.code).toBe('PIN_REQUIRED');
    const wrong = (await anon.post('/auth/pin/unlock', { refreshToken: s.refreshToken, pin: '0000' }).expect(403)).body;
    expect(wrong.code).toBe('PIN_WRONG');
    expect(wrong.remaining).toBe(4);
    const ok = (await anon.post('/auth/pin/unlock', { refreshToken: s.refreshToken, pin: '2580' }).expect(200)).body;
    await new Api(app, ok.accessToken).get('/me').expect(200);
    await anon.post('/auth/pin/unlock', { refreshToken: s.refreshToken, pin: '2580' }).expect(403); // rotated
    for (let i = 0; i < 5; i++) await anon.post('/auth/pin/unlock', { refreshToken: ok.refreshToken, pin: '9999' }).expect(403);
    expect((await anon.post('/auth/pin/unlock', { refreshToken: ok.refreshToken, pin: '2580' }).expect(403)).body.code).toBe('PIN_LOCKED');
  });

  it('reception: walk-ins, queue order and no access to records, reasons or money', async () => {
    const docBId2 = docBId;
    // Reception adds a walk-in for Dr B without a booking.
    const w1 = (await recepY.post('/clinic/walk-in', { orgId: clinicY, doctorUserId: docBId2, patient: { firstNameAr: 'عباس', lastNameAr: 'جاسم', sex: 'MALE', ageYears: 50, phone: '07812345670' }, reason: 'متابعة نفسية' }).expect(201)).body;
    expect(w1.status).toBe('CHECKED_IN');
    expect(w1.walkIn).toBe(true);
    expect(w1.reason).toBeNull();
    const w2 = (await recepY.post('/clinic/walk-in', { orgId: clinicY, doctorUserId: docBId2, patient: { firstNameAr: 'هدى', lastNameAr: 'سالم', sex: 'FEMALE', ageYears: 31 } }).expect(201)).body;
    expect(w2.queueNumber).toBe(w1.queueNumber + 1);
    // Same phone again today while still waiting → already in the queue.
    await recepY.post('/clinic/walk-in', { orgId: clinicY, doctorUserId: docBId2, patient: { firstNameAr: 'عباس', lastNameAr: 'جاسم', sex: 'MALE', ageYears: 50, phone: '07812345670' } }).expect(409);
    // Reception reorders the waiting room.
    const moved = (await recepY.post(`/appointments/${w2.id}/queue-move`, { direction: 'up' }).expect(200)).body;
    expect(moved.queueNumber).toBe(w1.queueNumber);
    // Reception cannot open the chart of the patient it registered.
    await recepY.get(`/patients/${w1.patientId}`).expect(404);
    await recepY.get(`/patients/${w1.patientId}/timeline`).expect(404);
    // …nor see the reason the doctor wrote, nor the clinic's money.
    const today = toBaghdad(new Date()).dateStr;
    const day = (await recepY.get(`/orgs/${clinicY}/appointments?date=${today}`).expect(200)).body as { id: string; reason: string | null }[];
    expect(day.find((a) => a.id === w1.id)!.reason).toBeNull();
    await recepY.get(`/clinic/${clinicY}/finance`).expect(403);
    await recepY.get('/clinic/board').expect(403);
    // The doctor sees the reason and can work on the chart.
    const docDay = (await docB.get(`/orgs/${clinicY}/appointments?date=${today}`).expect(200)).body as { id: string; reason: string | null }[];
    expect(docDay.find((a) => a.id === w1.id)!.reason).toBe('متابعة نفسية');
    await docB.get(`/patients/${w1.patientId}`).expect(200);
    // Only the owner manages staff PINs and reads the access log.
    const staff = (await docB.get(`/orgs/${clinicY}/staff`).expect(200)).body as { userId: string; roles: string[] }[];
    const rec = staff.find((x) => x.roles.includes('RECEPTIONIST'))!;
    await recepY.get(`/orgs/${clinicY}/staff`).expect(403);
    await docB.put(`/orgs/${clinicY}/staff/${rec.userId}/pin`, { pin: '4826' }).expect(200);
    expect((await recepY.get('/me').expect(401)).body.code).toBe('PIN_REQUIRED');
    await docB.put(`/orgs/${clinicY}/staff/${docBId2}/pin`, { pin: '4826' }).expect(400);
    const log = (await docB.get(`/orgs/${clinicY}/security-log`).expect(200)).body as { action: string }[];
    expect(log.some((e) => e.action === 'STAFF_PIN_SET')).toBe(true);
  });

  it('closures remove the day from booking', async () => {
    const c = (await docA.post('/doctors/me/closures', { fromDate: tomorrow.dateStr, toDate: tomorrow.dateStr, reason: 'مؤتمر' }).expect(201)).body;
    const slots = (await new Api(app).get(`/public/doctors/${docAId}/slots?orgId=${clinicX}&date=${tomorrow.dateStr}`)).body.slots;
    expect(slots).toHaveLength(0);
    expect(c.affectedAppointments).toBeGreaterThanOrEqual(1);
    await docA.delete(`/doctors/me/closures/${c.id}`).expect(204);
  });

  it('agenda items and investigations: the lab posts a result and the doctor is told', async () => {
    await docA.post('/doctors/me/agenda', { kind: 'SURGERY', title: 'عملية مرارة', location: 'مستشفى تجريبي', at: new Date(Date.now() + 86400_000).toISOString() }).expect(201);
    expect((await docA.get('/doctors/me/agenda').expect(200)).body.length).toBeGreaterThanOrEqual(1);
    const o = (await docA.post(`/patients/${p1}/investigations`, { orgId: clinicX, kind: 'LAB', name: 'CBC', urgent: true }).expect(201)).body;
    await labTech.patch(`/investigations/${o.id}`, { resultSummary: 'Hb 13.5' }).expect(404); // no grant yet
    const t = (await pat1.post(`/patients/${p1}/share-tokens`, { grantHours: 2 }).expect(201)).body;
    await labTech.post('/patients/share/redeem', { token: t.qrPayload, orgId: lab }).expect(201);
    const done = (await labTech.patch(`/investigations/${o.id}`, { resultSummary: 'Hb 13.5' }).expect(200)).body;
    expect(done.status).toBe('RESULT_READY');
    await labTech.patch(`/investigations/${o.id}`, { status: 'REVIEWED' }).expect(403);
    expect((await docA.get('/notifications').expect(200)).body.items.some((n: { type: string }) => n.type === 'RESULT_READY')).toBe(true);
    expect((await docA.get('/clinic/investigations?status=ready').expect(200)).body.some((x: { id: string }) => x.id === o.id)).toBe(true);
    await docA.patch(`/investigations/${o.id}`, { status: 'REVIEWED' }).expect(200);
  });

  it('clinic accounts: expenses, revenue and the smart analysis', async () => {
    const period = toBaghdad(new Date()).period;
    await docA.post(`/clinic/${clinicX}/expenses`, { period, category: 'RENT', amountIqd: 500000 }).expect(201);
    await docA.post(`/clinic/${clinicX}/expenses`, { period, category: 'SALARIES', amountIqd: 300000 }).expect(201);
    const f = (await docA.get(`/clinic/${clinicX}/finance?period=${period}`).expect(200)).body;
    expect(f.expensesIqd).toBe(800000);
    expect(f.expensesByCategory.RENT).toBe(500000);
    expect(Array.isArray(f.insights) && f.insights.length).toBeTruthy();
    await docB.get(`/clinic/${clinicX}/finance`).expect(403); // other clinics' accounts are private
    await pat1.get(`/clinic/${clinicX}/expenses`).expect(403);
  });
});

describe('clinical documentation', () => {
  let encId: string;
  it('drafts, signs and freezes a SOAP note', async () => {
    const r = await docA
      .post('/encounters', { patientId: p1, orgId: clinicX, content: { chiefComplaint: 'صداع', subjective: 'منذ يومين', vitals: { bpSystolic: 120, bpDiastolic: 80 }, assessment: 'صداع توتري', plan: 'راحة', diagnoses: [{ icd10: 'G44.2', text: 'Tension-type headache', primary: true }] } })
      .expect(201);
    encId = r.body.id;
    await docA.put(`/encounters/${encId}/draft`, { content: { chiefComplaint: 'صداع شديد', assessment: 'صداع توتري', plan: 'راحة وسوائل' } }).expect(200);
    await pat1.get(`/encounters/${encId}`).expect(404); // draft is invisible to the patient
    await docA.post(`/encounters/${encId}/sign`).expect(201);
    const edit = await docA.put(`/encounters/${encId}/draft`, { content: { chiefComplaint: 'تغيير صامت' } });
    expect(edit.status).toBe(409);
  });

  it('the database itself refuses to alter a signed version', async () => {
    await expect(db.$executeRawUnsafe(`UPDATE encounter_versions SET content_hash='x' WHERE encounter_id='${encId}'`)).rejects.toThrow(/cannot be modified/);
  });

  it('stores clinical text encrypted at rest', async () => {
    const v = await db.encounterVersion.findFirstOrThrow({ where: { encounterId: encId } });
    expect(v.contentCipher.startsWith('v1.')).toBe(true);
    expect(v.contentCipher).not.toContain('صداع');
  });

  it('corrections create a traceable amendment', async () => {
    await docA.post(`/encounters/${encId}/amend`, { reason: 'تصحيح الخطة', content: { chiefComplaint: 'صداع شديد', assessment: 'صداع توتري', plan: 'باراسيتامول عند الحاجة' } }).expect(201);
    const versions = (await docA.get(`/encounters/${encId}/versions`).expect(200)).body;
    expect(versions.map((v: { version: number }) => v.version)).toEqual([1, 2]);
    expect(versions[1].amendmentReason).toBe('تصحيح الخطة');
    await pat1.get(`/encounters/${encId}`).expect(404);
    await docA.post(`/encounters/${encId}/release`, { released: true }).expect(201);
    const seen = (await pat1.get(`/encounters/${encId}`).expect(200)).body;
    expect(seen.content.plan).toBe('باراسيتامول عند الحاجة');
  });
});

describe('e-prescribing and dispensing', () => {
  let rx: { id: string; qrPayload: string; items: { id: string }[] };

  it('blocks a prescription that matches a recorded allergy unless the doctor overrides', async () => {
    await pat1.post(`/patients/${p1}/allergies`, { substance: 'Amoxicillin', severity: 'SEVERE' }).expect(201);
    const body = {
      patientId: p1,
      orgId: clinicX,
      items: [{ medicationName: 'Amoxicillin 500mg', genericName: 'amoxicillin', strength: '500 mg', dosageForm: 'capsule', route: 'oral', frequency: 'كل 8 ساعات', durationDays: 7, quantity: 21 }],
      idempotencyKey: key(),
    };
    const blocked = await docA.post('/prescriptions', body).expect(422);
    expect(blocked.body.code).toBe('ALLERGY_CONFLICT');
    const ok = await docA.post('/prescriptions', { ...body, allergyOverrideReason: 'تم التحقق من عدم وجود تحسس حقيقي بعد الفحص' }).expect(201);
    rx = ok.body;
    expect(ok.body.interactionCheck).toBe('UNAVAILABLE');
    expect(rx.qrPayload).toMatch(/^ENKIDU:RX:RX-\d{6}-[0-9A-Z]{6}:/);
  });

  it('public verification confirms authenticity without revealing the patient', async () => {
    const v = (await new Api(app).get(`/public/prescriptions/verify?code=${encodeURIComponent(rx.qrPayload)}`).expect(200)).body;
    expect(v.valid).toBe(true);
    expect(JSON.stringify(v)).not.toContain('سالم');
    const bad = (await new Api(app).get(`/public/prescriptions/verify?code=${encodeURIComponent(rx.qrPayload.slice(0, -2) + 'zz')}`).expect(200)).body;
    expect(bad.valid).toBe(false);
  });

  it('pharmacist gets need-to-know data only', async () => {
    const view = (await pharmacist.post('/pharmacy/prescriptions/lookup', { pharmacyOrgId: pharmacy, code: rx.qrPayload }).expect(201)).body;
    expect(view.allergies[0].substance).toBe('Amoxicillin');
    expect(view).not.toHaveProperty('encounter');
    expect(JSON.stringify(view)).not.toContain('صداع'); // no diagnoses or notes
    await pharmacist.get(`/patients/${p1}`).expect(404);
  });

  it('dispenses partially, never twice, never more than prescribed', async () => {
    const itemId = rx.items[0].id;
    const k = key();
    const [a, b] = await Promise.all([
      pharmacist.post(`/pharmacy/prescriptions/${rx.id}/dispense`, { pharmacyOrgId: pharmacy, lines: [{ itemId, quantity: 10 }], idempotencyKey: k }),
      pharmacist.post(`/pharmacy/prescriptions/${rx.id}/dispense`, { pharmacyOrgId: pharmacy, lines: [{ itemId, quantity: 10 }], idempotencyKey: k }),
    ]);
    expect([a.status, b.status].filter((s) => s === 201).length).toBeGreaterThanOrEqual(1);
    const total = await db.dispense.aggregate({ _sum: { quantity: true }, where: { prescriptionItemId: itemId } });
    expect(total._sum.quantity).toBe(10);
    const over = await pharmacist.post(`/pharmacy/prescriptions/${rx.id}/dispense`, { pharmacyOrgId: pharmacy, lines: [{ itemId, quantity: 12 }], idempotencyKey: key() });
    expect(over.status).toBe(409);
    const rest = await pharmacist.post(`/pharmacy/prescriptions/${rx.id}/dispense`, { pharmacyOrgId: pharmacy, lines: [{ itemId, quantity: 11 }], idempotencyKey: key() }).expect(201);
    expect(rest.body.status).toBe('DISPENSED');
    await pharmacist.post(`/pharmacy/prescriptions/${rx.id}/dispense`, { pharmacyOrgId: pharmacy, lines: [{ itemId, quantity: 1 }], idempotencyKey: key() }).expect(409);
  });

  it('laboratory staff and other doctors cannot alter a prescription', async () => {
    await labTech.post(`/prescriptions/${rx.id}/cancel`, { reason: 'محاولة غير مصرح بها' }).expect(404);
    await docB.post(`/prescriptions/${rx.id}/cancel`, { reason: 'محاولة غير مصرح بها' }).expect(404);
  });
});

describe('QR sharing, revocation and emergency access', () => {
  it('a one-time QR token grants time-limited access that the patient can revoke', async () => {
    const t = (await pat2.post(`/patients/${p2}/share-tokens`, { grantHours: 2 }).expect(201)).body;
    expect(t.qrPayload).toMatch(/^ENKIDU:SHARE:/);
    const g = (await docB.post('/patients/share/redeem', { token: t.qrPayload }).expect(201)).body;
    await docB.get(`/patients/${p2}`).expect(200);
    await docA.post('/patients/share/redeem', { token: t.qrPayload }).expect(400); // single use
    await pat2.delete(`/patients/${p2}/grants/${g.grantId}`).expect(204);
    await docB.get(`/patients/${p2}`).expect(404);
  });

  it('emergency access is justified, audited, notified and not revocable by the patient', async () => {
    await docB.post(`/patients/${p1}/emergency-access`, { justification: 'قصير' }).expect(400);
    const g = (await docB.post(`/patients/${p1}/emergency-access`, { justification: 'المريض فاقد للوعي في الطوارئ ويحتاج معرفة الحساسية' }).expect(201)).body;
    await docB.get(`/patients/${p1}`).expect(200);
    const notes = (await pat1.get('/notifications').expect(200)).body.items;
    expect(notes.some((n: { type: string }) => n.type === 'EMERGENCY_ACCESS')).toBe(true);
    await pat1.delete(`/patients/${p1}/grants/${g.grantId}`).expect(404);
    const log = (await pat1.get(`/patients/${p1}/access-log`).expect(200)).body;
    expect(log.some((e: { action: string }) => e.action === 'EMERGENCY_ACCESS')).toBe(true);
  });
});

describe('blood bank network', () => {
  it('runs a call from launch to donation, with matching, rest intervals and stock', async () => {
    const owner = await login(fakePhone(), 'مدير مصرف الدم');
    const bank = await makeOrg(owner, 'BLOOD_BANK', 'مصرف دم تجريبي');
    const orgInfo = ((await owner.get('/blood/my-orgs').expect(200)).body as { id: string; governorate: string }[]).find((o) => o.id === bank)!;
    // Donors: compatible O- in the same governorate, incompatible A+, and one who donated recently.
    const d1 = await login(fakePhone(), 'متبرع أول');
    await d1.put('/blood/donor', { bloodType: 'O-', sex: 'MALE', governorate: orgInfo.governorate }).expect(200);
    const d2 = await login(fakePhone(), 'متبرع ثانٍ');
    await d2.put('/blood/donor', { bloodType: 'A+', sex: 'FEMALE', governorate: orgInfo.governorate }).expect(200);
    const d3 = await login(fakePhone(), 'متبرع ثالث');
    await d3.put('/blood/donor', { bloodType: 'O-', sex: 'MALE', governorate: orgInfo.governorate, lastDonationAt: new Date(Date.now() - 20 * 86400_000).toISOString() }).expect(200);
    // A clinic cannot launch blood calls; an ordinary user cannot either.
    await d1.post('/blood/requests', { orgId: bank, bloodType: 'O+', units: 2, urgency: 'CRITICAL' }).expect(403);
    await docA.post('/blood/requests', { orgId: clinicX, bloodType: 'O+', units: 2, urgency: 'CRITICAL' }).expect(400);
    const r = (await owner.post('/blood/requests', { orgId: bank, bloodType: 'O+', units: 2, urgency: 'CRITICAL', department: 'الطوارئ', caseRef: 'CASE-4412' }).expect(201)).body;
    expect(r.alerted).toBe(1); // only d1: compatible and rested
    const seen = (await d1.get('/blood/requests?compatible=1').expect(200)).body as { id: string; compatibleWithMe: boolean; caseRef: string }[];
    const mine = seen.find((x) => x.id === r.id)!;
    expect(mine.compatibleWithMe).toBe(true);
    expect(mine.caseRef).not.toBe('CASE-4412'); // masked for the public
    await d2.post(`/blood/requests/${r.id}/pledge`).expect(422); // A+ cannot give to O+
    const rest = (await d3.post(`/blood/requests/${r.id}/pledge`).expect(422)).body;
    expect(rest.code).toBe('REST_INTERVAL');
    const p = (await d1.post(`/blood/requests/${r.id}/pledge`).expect(201)).body;
    expect(p.passCode).toMatch(/^PASS-/);
    // The bank sees the responder with a phone number; other donors cannot read the list.
    const list = (await owner.get(`/blood/requests/${r.id}/pledges`).expect(200)).body;
    expect(list[0].phone).toMatch(/^\+964/);
    await d2.get(`/blood/requests/${r.id}/pledges`).expect(404);
    await owner.patch(`/blood/pledges/${p.id}`, { status: 'DONATED' }).expect(200);
    const card = (await d1.get('/blood/donor').expect(200)).body;
    expect(card.donor.eligibleNow).toBe(false);
    expect(card.donor.donations).toBe(1);
    // Stock
    await owner.put(`/blood/inventory/${bank}`, { bloodType: 'O-', units: 6 }).expect(200);
    const st = (await owner.put(`/blood/inventory/${bank}`, { bloodType: 'O-', delta: -10 }).expect(200)).body;
    expect(st.units).toBe(0);
    await d1.put(`/blood/inventory/${bank}`, { bloodType: 'O-', units: 99 }).expect(403);
    const banks = (await d1.get('/blood/banks').expect(200)).body as { id: string; low: string[] }[];
    expect(banks.find((b) => b.id === bank)!.low).toContain('O-');
    const ov = (await d1.get('/blood/overview').expect(200)).body;
    expect(ov.openCalls).toBeGreaterThanOrEqual(1);
  });
});

let rec2: Api;
describe('follow-up visits and reminders', () => {
  it('the doctor sets the next review; reminders fire; missed follow-ups surface with a WhatsApp link', async () => {
    const rPhone2 = fakePhone();
    rec2 = await login(rPhone2, 'استقبال ثانية');
    await docB.post(`/orgs/${clinicY}/members`, { phone: rPhone2, role: 'RECEPTIONIST' }).expect(201);
    const w = (await rec2.post('/clinic/walk-in', { orgId: clinicY, doctorUserId: docBId, patient: { firstNameAr: 'رعد', lastNameAr: 'حميد', sex: 'MALE', ageYears: 58, phone: '07801112233' } }).expect(201)).body;
    await docB.post(`/appointments/${w.id}/complete`).expect(201);
    const f = (await docB.post(`/appointments/${w.id}/follow-up`, { afterDays: 20, time: '17:00' }).expect(201)).body;
    expect(f.daysLeft).toBeGreaterThanOrEqual(20);
    expect(f.waLink).toMatch(/^https:\/\/wa\.me\/9647801112233\?text=/);
    expect(decodeURIComponent(f.waLink)).toContain('رعد');
    // Setting it again replaces the earlier follow-up instead of stacking two.
    const f2 = (await docB.post(`/appointments/${w.id}/follow-up`, { afterDays: 14 }).expect(201)).body;
    expect(f2.replaced).toBe(1);
    const list = (await rec2.get(`/clinic/follow-ups?orgId=${clinicY}`).expect(200)).body;
    expect(list.upcoming.map((x: { id: string }) => x.id)).toContain(f2.id);
    expect(list.upcoming.map((x: { id: string }) => x.id)).not.toContain(f.id);
    expect(list.whatsappAutomatic).toBe(false);
    await pat1.get(`/clinic/follow-ups?orgId=${clinicY}`).expect(403);
    await pat1.post(`/appointments/${w.id}/follow-up`, { afterDays: 5 }).expect(404);
    // A follow-up that passed without a visit appears as missed, with a call-back message.
    const past = await db.appointment.create({ data: { patientId: w.patientId, doctorUserId: docBId, orgId: clinicY, startsAt: new Date(Date.now() - 3 * 86400_000), endsAt: new Date(Date.now() - 3 * 86400_000 + 900_000), status: 'BOOKED', visitType: 'FOLLOW_UP', createdById: docBId } });
    const other = await db.patient.create({ data: { enkiduId: `ENK-IQ-T${Date.now() % 10000}-FUP1`, firstNameAr: 'لمى', lastNameAr: 'حسن', sex: 'FEMALE', birthDate: new Date('1990-01-01'), phone: '+9647801112244', createdById: docBId } });
    const missed = await db.appointment.create({ data: { patientId: other.id, doctorUserId: docBId, orgId: clinicY, startsAt: new Date(Date.now() - 2 * 86400_000), endsAt: new Date(Date.now() - 2 * 86400_000 + 900_000), status: 'NO_SHOW', visitType: 'FOLLOW_UP', createdById: docBId } });
    const l2 = (await docB.get(`/clinic/follow-ups?orgId=${clinicY}`).expect(200)).body;
    const ids = l2.missed.map((x: { id: string }) => x.id);
    expect(ids).toContain(missed.id);
    expect(ids).not.toContain(past.id); // patient already has a later booking
    expect(decodeURIComponent(l2.missed.find((x: { id: string }) => x.id === missed.id).waLink)).toContain('فاتك موعد المراجعة');
    await rec2.post(`/appointments/${missed.id}/whatsapp-sent`).expect(204);
    // The scheduler reminds within 24 hours (in-app; WhatsApp only when configured).
    const soon = await db.appointment.create({ data: { patientId: other.id, doctorUserId: docBId, orgId: clinicY, startsAt: new Date(Date.now() + 5 * 3600_000), endsAt: new Date(Date.now() + 5 * 3600_000 + 900_000), status: 'BOOKED', visitType: 'FOLLOW_UP', createdById: docBId } });
    await app.get(ReminderScheduler).appointments(new Date());
    const after = await db.appointment.findUniqueOrThrow({ where: { id: soon.id } });
    expect(after.reminderSentAt).not.toBeNull();
    expect(after.whatsappSentAt).toBeNull();
  });
});

describe('clinic directory (nursing, cosmetic, laser, hair, skin)', () => {
  it('the owner publishes a profile with services, location and chat; patients find it and write to it', async () => {
    await rec2.put(`/orgs/${clinicY}/profile`, { category: 'NURSING', audience: 'WOMEN', services: [], chatEnabled: true }).expect(403);
    const prof = (await docB.put(`/orgs/${clinicY}/profile`, {
      category: 'NURSING', audience: 'WOMEN', bio: 'عيادة تمريضية نسائية', hours: 'يوميًا ٨–١٠', whatsapp: '07701234999', latitude: 33.3, longitude: 44.4,
      services: [{ name: 'زرق إبرة', priceIqd: 3000 }, { name: 'تغيير ضماد' }], chatEnabled: true,
    }).expect(200)).body;
    expect(prof.whatsapp).toBe('+9647701234999');
    expect(prof.mapsLink).toContain('33.3,44.4');
    await docB.put(`/orgs/${clinicY}/profile`, { category: 'SPA', audience: 'ALL', services: [], chatEnabled: false }).expect(400);
    const anon = new Api(app);
    const found = (await anon.get('/public/clinics?category=NURSING&audience=WOMEN').expect(200)).body;
    expect(found.items.map((o: { id: string }) => o.id)).toContain(clinicY);
    const men = (await anon.get('/public/clinics?category=NURSING&audience=MEN').expect(200)).body;
    expect(men.items.map((o: { id: string }) => o.id)).not.toContain(clinicY);
    const page = (await anon.get(`/public/clinics/${clinicY}`).expect(200)).body;
    expect(page.services).toHaveLength(2);
    expect(page.doctors.length).toBeGreaterThanOrEqual(1);
    // Chat with the clinic (no prior care relationship needed).
    const stranger = await login(fakePhone(), 'مراجعة جديدة');
    const conv = (await stranger.post(`/clinics/${clinicY}/chat`).expect(201)).body;
    await stranger.post(`/conversations/${conv.id}/messages`, { body: 'هل يوجد زيارة منزلية؟', clientId: key() }).expect(201);
    const msgs = (await docB.get(`/conversations/${conv.id}/messages`).expect(200)).body;
    expect(msgs[0].body).toBe('هل يوجد زيارة منزلية؟');
    // Chat closed → no new threads.
    await docB.put(`/orgs/${clinicY}/profile`, { category: 'NURSING', audience: 'WOMEN', services: [], chatEnabled: false }).expect(200);
    await (await login(fakePhone(), 'آخر')).post(`/clinics/${clinicY}/chat`).expect(403);
  });
});

describe('doctor onboarding, queue booking, imaging orders, stores, lost device', () => {
  it('requires the syndicate ID and practice licence, stores title, WhatsApp and email', async () => {
    const api = await login(fakePhone(), 'د. منضم جديد');
    const f1 = (await api.upload('CREDENTIAL', PDF).expect(201)).body.id;
    const f2 = (await api.upload('CREDENTIAL', PDF).expect(201)).body.id;
    const base = { kind: 'DOCTOR', specialty: 'جراحة عامة', subspecialty: 'جراحة المناظير', licenseNumber: 'LIC-ON-1', governorate: 'الأنبار', academicTitle: 'CONSULTANT', whatsappPhone: '07701239876', email: 'dr.new@example.com', bookingMode: 'QUEUE' };
    const r1 = await api.put('/doctors/me/profile', { ...base, credentialDocs: [{ kind: 'SYNDICATE_ID', fileId: f1 }] }).expect(400);
    expect(r1.body.code ?? r1.body.error?.code).toBe('CREDENTIAL_DOCS_MISSING');
    const ok = (await api.put('/doctors/me/profile', { ...base, credentialDocs: [{ kind: 'SYNDICATE_ID', fileId: f1 }, { kind: 'PRACTICE_LICENSE', fileId: f2 }] }).expect(200)).body;
    expect(ok.academicTitle).toBe('CONSULTANT');
    expect(ok.whatsappPhone).toBe('+9647701239876');
    expect(ok.credentialFileIds).toHaveLength(2);
    expect(ok.verificationStatus).toBe('PENDING');
    expect((await api.get('/me').expect(200)).body.email).toBe('dr.new@example.com');
  });

  it('queue clinics give the patient a turn number instead of an hour', async () => {
    const d = await makeDoctor('د. طابور');
    const clinic = await makeOrg(d.api, 'CLINIC', 'عيادة الطابور');
    await d.api.post(`/orgs/${clinic}/members`, { phone: (await d.api.get('/me')).body.phone, role: 'DOCTOR' }).expect(201);
    const prof = (await d.api.get('/doctors/me/profile').expect(200)).body;
    const again = (await d.api.put('/doctors/me/profile', { kind: prof.kind, specialty: prof.specialty, licenseNumber: prof.licenseNumber, governorate: prof.governorate, credentialFileIds: prof.credentialFileIds, bookingMode: 'QUEUE' }).expect(200)).body;
    expect(again.verificationStatus).toBe('VERIFIED'); // booking mode is not a credential
    await d.api.put('/doctors/me/availability', { orgId: clinic, items: [{ weekday: tomorrow.weekday, startMinute: 16 * 60, endMinute: 20 * 60, slotMinutes: 15 }] }).expect(200);
    const s1 = (await pat1.get(`/public/doctors/${d.id}/slots?orgId=${clinic}&date=${tomorrow.dateStr}`).expect(200)).body;
    expect(s1.mode).toBe('QUEUE');
    expect(s1.slots).toHaveLength(1);
    expect(s1.slots[0]).toMatchObject({ queue: true, window: '16:00–20:00', nextTurn: 1, remaining: 16 });
    const a1 = (await pat1.post('/appointments', { doctorUserId: d.id, orgId: clinic, startsAt: s1.slots[0].startsAt, idempotencyKey: key() }).expect(201)).body;
    expect(a1.queueNumber).toBe(1);
    const s2 = (await pat2.get(`/public/doctors/${d.id}/slots?orgId=${clinic}&date=${tomorrow.dateStr}`).expect(200)).body;
    expect(s2.slots[0]).toMatchObject({ nextTurn: 2, remaining: 15, estimatedTime: '16:15' });
    const a2 = (await pat2.post('/appointments', { doctorUserId: d.id, orgId: clinic, startsAt: s2.slots[0].startsAt, idempotencyKey: key() }).expect(201)).body;
    expect(a2.queueNumber).toBe(2);
  });

  it('sends a lab/imaging order instantly to the centre, which attaches DICOM images and the report', async () => {
    const w = (await rec2.post('/clinic/walk-in', { orgId: clinicY, doctorUserId: docBId, patient: { firstNameAr: 'مها', lastNameAr: 'ياسين', sex: 'FEMALE', ageYears: 44 } }).expect(201)).body;
    const centres = (await docB.get('/investigations/centres?kind=LAB').expect(200)).body;
    expect(centres.map((c: { id: string }) => c.id)).toContain(lab);
    const o = (await docB.post(`/patients/${w.patientId}/investigations`, { orgId: clinicY, kind: 'LAB', name: 'CBC', urgent: true, targetOrgId: lab, notes: 'فقر دم؟' }).expect(201)).body;
    await docB.post(`/patients/${w.patientId}/investigations`, { orgId: clinicY, kind: 'LAB', name: 'x', targetOrgId: clinicX }).expect(400);
    const inbox = (await labTech.get(`/orgs/${lab}/incoming-investigations`).expect(200)).body;
    const row = inbox.find((x: { id: string }) => x.id === o.id);
    expect(row.patient.firstNameAr).toBe('مها');
    expect(row.urgent).toBe(true);
    await pat1.get(`/orgs/${lab}/incoming-investigations`).expect(403);
    // The centre uploads a DICOM slice and attaches it to the order.
    const dcm = Buffer.concat([Buffer.alloc(128), Buffer.from('DICM'), Buffer.alloc(64)]);
    const file = (await labTech.upload('MEDICAL_DOCUMENT', dcm, 'slice.dcm').expect(201)).body;
    expect(file.mimeType).toBe('application/dicom');
    const doc = (await labTech.post(`/patients/${w.patientId}/documents`, { fileId: file.id, kind: 'RADIOLOGY_IMAGE', title: 'شريحة', orgId: lab }).expect(201)).body;
    const done = (await labTech.patch(`/investigations/${o.id}`, { documentIds: [doc.id], resultSummary: 'Hb 10.9' }).expect(200)).body;
    expect(done.status).toBe('RESULT_READY');
    expect(done.documentIds).toEqual([doc.id]);
    await docB.get(`/files/${file.id}`).expect(200);
  });

  it('medical-supply and baby-formula shops take orders; buyers can only cancel pending ones', async () => {
    const owner = await login(fakePhone(), 'صاحب محل حليب');
    const store = await makeOrg(owner, 'BABY_STORE', 'محل حليب تجريبي');
    const p1 = (await owner.post(`/stores/${store}/products`, { name: 'حليب مرحلة 1', priceIqd: 18000, ageRange: '0–6 أشهر' }).expect(201)).body;
    const p2 = (await owner.post(`/stores/${store}/products`, { name: 'حليب خدّج', priceIqd: 26000, inStock: false }).expect(201)).body;
    await pat1.post(`/stores/${store}/products`, { name: 'xx', priceIqd: 1 }).expect(403);
    const cat = (await new Api(app).get(`/public/stores/${store}/products`).expect(200)).body;
    expect(cat).toHaveLength(2);
    await pat1.post(`/stores/${store}/orders`, { items: [{ productId: p2.id, qty: 1 }], fulfilment: 'PICKUP', phone: '07701112222' }).expect(409);
    await pat1.post(`/stores/${store}/orders`, { items: [{ productId: p1.id, qty: 1 }], fulfilment: 'DELIVERY', phone: '07701112222' }).expect(400);
    const o = (await pat1.post(`/stores/${store}/orders`, { items: [{ productId: p1.id, qty: 2 }], fulfilment: 'DELIVERY', address: 'الفلوجة', phone: '07701112222', idempotencyKey: key() }).expect(201)).body;
    expect(o.totalIqd).toBe(36000);
    const incoming = (await owner.get(`/stores/${store}/orders`).expect(200)).body;
    expect(incoming[0].buyerName).toBe('مريض أول');
    await owner.patch(`/stores/orders/${o.id}`, { status: 'DELIVERED' }).expect(409);
    await owner.patch(`/stores/orders/${o.id}`, { status: 'CONFIRMED' }).expect(200);
    await pat1.patch(`/stores/orders/${o.id}`, { status: 'CANCELLED' }).expect(403);
    await owner.patch(`/stores/orders/${o.id}`, { status: 'OUT_FOR_DELIVERY' }).expect(200);
    await owner.patch(`/stores/orders/${o.id}`, { status: 'DELIVERED' }).expect(200);
    const mine = (await pat1.get('/me/store-orders').expect(200)).body;
    expect(mine.find((x: { id: string }) => x.id === o.id).status).toBe('DELIVERED');
    await owner.put(`/orgs/${store}/profile`, { category: 'BABY_STORE', audience: 'ALL', services: [], chatEnabled: false }).expect(200);
    const dir = (await new Api(app).get('/public/clinics?category=BABY_STORE').expect(200)).body;
    expect(dir.items.map((x: { id: string }) => x.id)).toContain(store);
  });

  it('a doctor who lost a phone signs every other device out from a new one', async () => {
    const phone = fakePhone();
    const oldPhone = await login(phone, 'د. فقد هاتفه');
    const newPhone = await login(phone, 'د. فقد هاتفه');
    const list = (await newPhone.get('/auth/sessions').expect(200)).body;
    expect(list.filter((x: { current: boolean }) => x.current)).toHaveLength(1);
    expect(list.length).toBeGreaterThanOrEqual(2);
    const r = (await newPhone.post('/auth/sessions/revoke-others').expect(201)).body;
    expect(r.revoked).toBeGreaterThanOrEqual(1);
    await oldPhone.get('/me').expect(401);
    await newPhone.get('/me').expect(200);
  });
});

describe('secure messaging', () => {
  it('patient ↔ treating doctor only; bodies encrypted; admins cannot read', async () => {
    const conv = (await pat1.post('/conversations', { userId: docAId }).expect(201)).body;
    await pat2.post('/conversations', { userId: docBId }).expect(403); // grant was revoked earlier
    const clientId = key();
    await pat1.post(`/conversations/${conv.id}/messages`, { body: 'دكتور، هل أستمر بالدواء؟', clientId }).expect(201);
    const dup = (await pat1.post(`/conversations/${conv.id}/messages`, { body: 'دكتور، هل أستمر بالدواء؟', clientId }).expect(201)).body;
    expect(dup.duplicate).toBe(true);
    const raw = await db.message.findFirstOrThrow({ where: { conversationId: conv.id } });
    expect(raw.bodyCipher).not.toContain('دكتور');
    const msgs = (await docA.get(`/conversations/${conv.id}/messages`).expect(200)).body;
    expect(msgs).toHaveLength(1);
    expect(msgs[0].body).toBe('دكتور، هل أستمر بالدواء؟');
    await admin.get(`/conversations/${conv.id}/messages`).expect(404);
  });
});

describe('audit trail', () => {
  it('is hash-chained and cannot be edited', async () => {
    const v = (await db.auditEvent.count()) > 0;
    expect(v).toBe(true);
    await db.user.update({ where: { phone: (await db.user.findFirstOrThrow({ where: { platformRoles: { has: 'SUPER_ADMIN' } } })).phone }, data: { platformRoles: ['SUPER_ADMIN', 'AUDITOR'] } });
    const chain = (await admin.get('/admin/audit/verify').expect(200)).body;
    expect(chain.ok).toBe(true);
    await expect(db.$executeRawUnsafe(`UPDATE audit_events SET action='X'`)).rejects.toThrow(/append-only/);
    await expect(db.$executeRawUnsafe(`DELETE FROM audit_events`)).rejects.toThrow(/append-only/);
  });
});

describe('partnership finance (contract arts. 4, 5, 9)', () => {
  let partner1: Api, partner2: Api, p1Id: string;

  beforeAll(async () => {
    const ph1 = fakePhone();
    const ph2 = fakePhone();
    partner1 = await login(ph1, 'الطرف الأول');
    partner2 = await login(ph2, 'الطرف الثاني');
    p1Id = await userId(partner1);
    await db.partner.create({ data: { userId: p1Id, partyNumber: 1, displayName: 'الطرف الأول' } });
    await db.partner.create({ data: { userId: await userId(partner2), partyNumber: 2, displayName: 'الطرف الثاني' } });
  });

  it('reproduces the contract worked example: 1,000,000 revenue − 200,000 promotion → 560,000 / 240,000', async () => {
    // The seeded policy starts with the contract month (2026-12); a closed past month is needed for a
    // settlement, so both partners jointly approve the same 70/30 policy from 2026-11 for this test.
    const pol = (await partner1.post('/governance', { type: 'REVENUE_POLICY', title: 'سياسة العقد', payload: { firstPartyBps: 7000, recoveryBps: 0, effectiveFrom: '2026-11' } }).expect(201)).body;
    await partner2.post(`/governance/${pol.id}/approve`).expect(201);
    await partner1.post('/finance/revenue', { kind: 'REVENUE_ADVERTISING', amountIqd: 1_000_000, description: 'إيراد إعلانات تجريبي', occurredOn: '2026-11-15' }).expect(201);
    const g = (await partner1.post('/governance', { type: 'EXPENSE', title: 'حملة ترويج', payload: { kind: 'EXPENSE_MARKETING', amountIqd: 200_000, description: 'ترويج تجريبي', occurredOn: '2026-11-16' } }).expect(201)).body;
    expect(await db.ledgerEntry.count({ where: { kind: 'EXPENSE_MARKETING' } })).toBe(0); // one approval is not enough
    const done = (await partner2.post(`/governance/${g.id}/approve`).expect(201)).body;
    expect(done.status).toBe('EXECUTED');
    const s = (await partner2.post('/finance/settlements', { period: '2026-11' }).expect(201)).body;
    expect(s.netIqd).toBe('800000');
    expect(s.firstPartyIqd).toBe('560000');
    expect(s.secondPartyIqd).toBe('240000');
    await partner1.post('/finance/settlements', { period: '2026-11' }).expect(409);
  });

  it('a single partner cannot change the split, and admins cannot strip partner rights', async () => {
    const g = (await partner1.post('/governance', { type: 'REVENUE_POLICY', title: 'تغيير النسب', payload: { firstPartyBps: 9000, recoveryBps: 0, effectiveFrom: '2027-01' } }).expect(201)).body;
    await partner1.post(`/governance/${g.id}/approve`).expect(201);
    expect(await db.revenuePolicy.count()).toBe(2); // seed + the jointly approved one above
    await partner2.post(`/governance/${g.id}/reject`, { reason: 'غير موافق' }).expect(201);
    await admin.post('/governance', { type: 'REVENUE_POLICY', title: 'محاولة إدارية', payload: { firstPartyBps: 5000, recoveryBps: 0, effectiveFrom: '2027-01' } }).expect(403);
    await admin.put(`/admin/users/${p1Id}/roles`, { roles: [] }).expect(403);
  });

  it('the ledger is append-only and verifiable', async () => {
    expect((await partner1.get('/finance/ledger/verify').expect(200)).body.ok).toBe(true);
    await expect(db.$executeRawUnsafe(`UPDATE ledger_entries SET amount_iqd = 1`)).rejects.toThrow(/append-only/);
  });

  it('never simulates an online card payment', async () => {
    const r = await docA.post('/payments', { purpose: 'SUBSCRIPTION', planCode: 'DOCTOR_ANNUAL', method: 'RAFIDAIN_MASTERCARD', idempotencyKey: key() }).expect(503);
    expect(r.body.code).toBe('GATEWAY_NOT_CONFIGURED');
  });

  it('finance views are closed to clinicians and patients', async () => {
    await docA.get('/finance/dashboard').expect(403);
    await pat1.get('/finance/ledger').expect(403);
  });
});
