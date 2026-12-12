import { Body, Controller, Get, HttpCode, Param, ParseUUIDPipe, Post, Put } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Type } from 'class-transformer';
import { IsBoolean, IsIn, IsInt, IsOptional, IsString, IsUUID, Length, Matches, Max, MaxLength, Min, ValidateNested } from 'class-validator';
import { AccessService, CLINICIAN_ROLES } from '../access/access.service';
import { AuditService } from '../audit/audit.service';
import { AuthUser, CurrentUser, Err } from '../common/http';
import { CryptoService } from '../common/crypto.service';
import { baghdadDayRange, normalizeIraqiMobile, toBaghdad } from '../common/iraq';
import { PrismaService } from '../common/prisma.service';
import { NotificationService } from '../notifications/notifications';

const FRONT_DESK = ['RECEPTIONIST', 'NURSE', 'ORG_OWNER'] as const;
const GRANT_HOURS = 24 * 30;

class NewPersonDto {
  @IsString() @Length(2, 60) firstNameAr: string;
  @IsString() @Length(2, 60) lastNameAr: string;
  @IsIn(['MALE', 'FEMALE']) sex: 'MALE' | 'FEMALE';
  @IsInt() @Min(0) @Max(120) ageYears: number;
  @IsOptional() @IsString() @MaxLength(20) phone?: string;
}
class WalkInDto {
  @IsUUID() orgId: string;
  /** Required when reception adds the patient; defaults to the caller when the doctor does. */
  @IsOptional() @IsUUID() doctorUserId?: string;
  /** Medical number from the patient's card (barcode) — reuses the existing file. */
  @IsOptional() @Matches(/^ENK-IQ-[A-Z0-9-]{4,12}$/) enkiduId?: string;
  @IsOptional() @ValidateNested() @Type(() => NewPersonDto) patient?: NewPersonDto;
  @IsOptional() @IsString() @MaxLength(300) reason?: string;
  @IsOptional() @IsIn(['NEW', 'FOLLOW_UP']) visitType?: 'NEW' | 'FOLLOW_UP';
  /** The doctor is seeing the patient right now (doctor only). */
  @IsOptional() @IsBoolean() startNow?: boolean;
}
class MoveDto {
  @IsIn(['up', 'down']) direction: 'up' | 'down';
}
class StaffPinDto {
  @Matches(/^\d{4,8}$/) pin: string;
}

/**
 * The clinic's front desk (reception) and its privacy boundary:
 * walk-ins without an electronic booking, queue ordering, staff PINs and the access log.
 * Reception never receives diagnoses, records or the clinic's money figures.
 */
@ApiTags('front-desk')
@Controller()
export class DeskController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly access: AccessService,
    private readonly audit: AuditService,
    private readonly crypto: CryptoService,
    private readonly notifications: NotificationService,
  ) {}

  /** Doctors working in the organisation (for reception's "send to" choice). */
  @Get('orgs/:orgId/doctors')
  async doctors(@CurrentUser() user: AuthUser, @Param('orgId', ParseUUIDPipe) orgId: string) {
    await this.access.requireOrgRole(user.id, orgId, [...FRONT_DESK, ...CLINICIAN_ROLES]);
    const ms = await this.prisma.membership.findMany({ where: { orgId, active: true, role: { in: ['DOCTOR', 'DENTIST'] } }, include: { user: { select: { id: true, fullNameAr: true, doctorProfile: { select: { specialty: true, kind: true } } } } } });
    const seen = new Set<string>();
    return ms.filter((m) => !seen.has(m.userId) && seen.add(m.userId)).map((m) => ({ userId: m.userId, fullNameAr: m.user.fullNameAr, specialty: m.user.doctorProfile?.specialty, kind: m.user.doctorProfile?.kind }));
  }

  /** A patient who arrives without a booking joins today's queue straight away. */
  @Post('clinic/walk-in')
  async walkIn(@CurrentUser() user: AuthUser, @Body() dto: WalkInDto) {
    const isDesk = await this.access.hasOrgRole(user.id, dto.orgId, [...FRONT_DESK]);
    const isClinician = await this.access.hasOrgRole(user.id, dto.orgId, [...CLINICIAN_ROLES]);
    if (!isDesk && !isClinician) throw Err.forbidden('ORG_ROLE_REQUIRED');
    const doctorUserId = dto.doctorUserId ?? (isClinician ? user.id : undefined);
    if (!doctorUserId) throw Err.bad('DOCTOR_REQUIRED');
    if (!(await this.access.hasOrgRole(doctorUserId, dto.orgId, [...CLINICIAN_ROLES]))) throw Err.bad('DOCTOR_NOT_IN_CLINIC');
    const profile = await this.prisma.doctorProfile.findUnique({ where: { userId: doctorUserId } });
    if (profile?.verificationStatus !== 'VERIFIED') throw Err.bad('DOCTOR_NOT_VERIFIED');

    // Identify the patient: card number, an earlier visitor with the same phone, or a new file.
    let patientId: string | null = null;
    let created = false;
    if (dto.enkiduId) {
      const p = await this.prisma.patient.findUnique({ where: { enkiduId: dto.enkiduId }, select: { id: true, mergedIntoId: true } });
      if (!p) throw Err.notFound('PATIENT_NOT_FOUND');
      patientId = p.mergedIntoId ?? p.id;
    } else if (dto.patient) {
      const phone = dto.patient.phone ? normalizeIraqiMobile(dto.patient.phone) : null;
      if (dto.patient.phone && !phone) throw Err.bad('INVALID_PHONE');
      if (phone) {
        const known = await this.prisma.patient.findFirst({ where: { phone, mergedIntoId: null, appointments: { some: { orgId: dto.orgId } } }, select: { id: true } });
        patientId = known?.id ?? null;
      }
      if (!patientId) {
        const now = new Date();
        const p = await this.createPatient({
          firstNameAr: dto.patient.firstNameAr.trim(),
          lastNameAr: dto.patient.lastNameAr.trim(),
          sex: dto.patient.sex,
          birthDate: new Date(Date.UTC(now.getUTCFullYear() - dto.patient.ageYears, now.getUTCMonth(), now.getUTCDate())),
          birthDateEstimated: true,
          phone,
          createdById: user.id,
        });
        patientId = p.id;
        created = true;
      }
    } else {
      throw Err.bad('PATIENT_REQUIRED');
    }

    const day = toBaghdad(new Date()).dateStr;
    const { from, to } = baghdadDayRange(day);
    const appt = await this.prisma.$transaction(async (tx) => {
      await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtext(${`${doctorUserId}:${day}`}))`;
      const open = await tx.appointment.findFirst({ where: { patientId: patientId!, doctorUserId, startsAt: { gte: from, lt: to }, status: { in: ['CHECKED_IN', 'IN_EXAM'] } } });
      if (open) throw Err.conflict('ALREADY_IN_QUEUE', 'Already in the queue', { appointmentId: open.id, patientId: open.patientId });
      const max = await tx.appointment.aggregate({ _max: { queueNumber: true }, where: { doctorUserId, startsAt: { gte: from, lt: to } } });
      const now = new Date();
      const startNow = !!dto.startNow && user.id === doctorUserId;
      const a = await tx.appointment.create({
        data: {
          patientId: patientId!,
          doctorUserId,
          orgId: dto.orgId,
          startsAt: now,
          endsAt: new Date(now.getTime() + 15 * 60_000),
          reason: dto.reason,
          status: startNow ? 'IN_EXAM' : 'CHECKED_IN',
          walkIn: true,
          arrivedAt: now,
          examStartedAt: startNow ? now : null,
          queueNumber: (max._max.queueNumber ?? 0) + 1,
          visitType: dto.visitType ?? (created ? 'NEW' : 'FOLLOW_UP'),
          feeIqd: profile.consultationFeeIqd ?? null,
          createdById: user.id,
        },
      });
      await tx.careGrant.create({ data: { patientId: patientId!, granteeUserId: doctorUserId, orgId: dto.orgId, source: 'APPOINTMENT', scope: 'CLINICAL', expiresAt: new Date(Date.now() + GRANT_HOURS * 3600_000) } });
      if (user.id !== doctorUserId) {
        await tx.careGrant.create({ data: { patientId: patientId!, granteeUserId: user.id, orgId: dto.orgId, source: 'REGISTRATION', scope: isClinician ? 'CLINICAL' : 'FRONT_DESK', expiresAt: new Date(Date.now() + GRANT_HOURS * 3600_000) } });
      }
      await this.audit.record({ actorUserId: user.id, action: 'APPOINTMENT_WALK_IN', resourceType: 'appointment', resourceId: a.id, patientId: patientId!, orgId: dto.orgId, meta: { created } }, tx);
      return a;
    });
    const p = await this.prisma.patient.findUnique({ where: { id: patientId }, select: { firstNameAr: true, lastNameAr: true, enkiduId: true } });
    if (user.id !== doctorUserId) {
      await this.notifications.notify(doctorUserId, 'PATIENT_ARRIVED', 'مراجع جديد بدون حجز', `${p?.firstNameAr ?? ''} ${p?.lastNameAr ?? ''} في صالة الانتظار — دوره ${appt.queueNumber}`, { appointmentId: appt.id });
    }
    return { ...appt, reason: isClinician ? appt.reason : null, patient: p, newFile: created };
  }

  /** Reorder the waiting room. */
  @Post('appointments/:id/queue-move')
  @HttpCode(200)
  async move(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: MoveDto) {
    const a = await this.prisma.appointment.findUnique({ where: { id } });
    if (!a) throw Err.notFound();
    if (a.doctorUserId !== user.id && !(await this.access.hasOrgRole(user.id, a.orgId, [...FRONT_DESK]))) throw Err.notFound();
    if (a.status !== 'CHECKED_IN' || a.queueNumber == null) throw Err.conflict('NOT_WAITING');
    const { from, to } = baghdadDayRange(toBaghdad(a.startsAt).dateStr);
    return this.prisma.$transaction(async (tx) => {
      const other = await tx.appointment.findFirst({
        where: { doctorUserId: a.doctorUserId, status: 'CHECKED_IN', startsAt: { gte: from, lt: to }, queueNumber: dto.direction === 'up' ? { lt: a.queueNumber! } : { gt: a.queueNumber! } },
        orderBy: { queueNumber: dto.direction === 'up' ? 'desc' : 'asc' },
      });
      if (!other) return a;
      await tx.appointment.update({ where: { id: other.id }, data: { queueNumber: a.queueNumber } });
      const moved = await tx.appointment.update({ where: { id }, data: { queueNumber: other.queueNumber } });
      await this.audit.record({ actorUserId: user.id, action: 'QUEUE_REORDER', resourceType: 'appointment', resourceId: id, orgId: a.orgId }, tx);
      return moved;
    });
  }

  /** Clinic staff with their own sign-in on this organisation (for PIN management). */
  @Get('orgs/:orgId/staff')
  async staff(@CurrentUser() user: AuthUser, @Param('orgId', ParseUUIDPipe) orgId: string) {
    await this.access.requireOrgRole(user.id, orgId, ['ORG_OWNER']);
    const ms = await this.prisma.membership.findMany({ where: { orgId, active: true }, include: { user: { select: { id: true, fullNameAr: true, phone: true, pinHash: true } } } });
    const byUser = new Map<string, { userId: string; fullNameAr: string; phone: string; roles: string[]; pinSet: boolean }>();
    for (const m of ms) {
      const e = byUser.get(m.userId) ?? { userId: m.userId, fullNameAr: m.user.fullNameAr, phone: m.user.phone, roles: [], pinSet: !!m.user.pinHash };
      e.roles.push(m.role);
      byUser.set(m.userId, e);
    }
    return [...byUser.values()];
  }

  /** The clinic owner sets or resets a receptionist's/nurse's PIN. */
  @Put('orgs/:orgId/staff/:userId/pin')
  async staffPin(@CurrentUser() user: AuthUser, @Param('orgId', ParseUUIDPipe) orgId: string, @Param('userId', ParseUUIDPipe) target: string, @Body() dto: StaffPinDto) {
    await this.access.requireOrgRole(user.id, orgId, ['ORG_OWNER']);
    if (target === user.id) throw Err.bad('USE_OWN_PIN_ENDPOINT');
    const roles = (await this.prisma.membership.findMany({ where: { userId: target, active: true }, select: { role: true, orgId: true } }));
    if (!roles.some((r) => r.orgId === orgId && ['RECEPTIONIST', 'NURSE'].includes(r.role))) throw Err.notFound();
    // Never let one clinic take over an account that is a clinician or owner anywhere.
    if (roles.some((r) => ['ORG_OWNER', 'DOCTOR', 'DENTIST', 'PHARMACIST', 'LAB_MANAGER'].includes(r.role))) throw Err.forbidden('STAFF_ONLY');
    await this.prisma.user.update({ where: { id: target }, data: { pinHash: this.crypto.hashPin(dto.pin), pinFailures: 0, pinLockedUntil: null } });
    await this.prisma.session.updateMany({ where: { userId: target, revokedAt: null }, data: { pinUnlockedAt: null } });
    await this.audit.record({ actorUserId: user.id, action: 'STAFF_PIN_SET', resourceType: 'user', resourceId: target, orgId });
    return { pinSet: true };
  }

  /** Who opened the clinic, when, and failed attempts (owner only). */
  @Get('orgs/:orgId/security-log')
  async securityLog(@CurrentUser() user: AuthUser, @Param('orgId', ParseUUIDPipe) orgId: string) {
    await this.access.requireOrgRole(user.id, orgId, ['ORG_OWNER']);
    const members = (await this.prisma.membership.findMany({ where: { orgId, active: true }, select: { userId: true } })).map((m) => m.userId);
    const events = await this.prisma.auditEvent.findMany({
      where: { actorUserId: { in: members }, action: { in: ['PIN_UNLOCK', 'PIN_FAILED', 'PIN_LOCKOUT', 'SESSION_LOCK', 'PIN_SET', 'STAFF_PIN_SET', 'LOGIN', 'DEMO_LOGIN'] } },
      orderBy: { at: 'desc' },
      take: 100,
      select: { id: true, action: true, actorUserId: true, at: true },
    });
    const users = await this.prisma.user.findMany({ where: { id: { in: members } }, select: { id: true, fullNameAr: true } });
    return events.map((e) => ({ ...e, id: e.id.toString(), actorName: users.find((u) => u.id === e.actorUserId)?.fullNameAr }));
  }

  private async createPatient(data: { firstNameAr: string; lastNameAr: string; sex: 'MALE' | 'FEMALE'; birthDate: Date; birthDateEstimated: boolean; phone: string | null; createdById: string }) {
    for (let i = 0; i < 5; i++) {
      const enkiduId = this.crypto.enkiduPatientId();
      try {
        return await this.prisma.patient.create({ data: { ...data, enkiduId } });
      } catch (e) {
        if ((e as { code?: string }).code !== 'P2002') throw e;
      }
    }
    throw Err.conflict('ID_GENERATION_FAILED');
  }
}

