import { Body, Controller, Get, Param, ParseUUIDPipe, Post, Query } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Appointment } from '@prisma/client';
import { IsDateString, IsOptional, IsString, IsUUID, Length, MaxLength } from 'class-validator';
import { AccessService, CLINICIAN_ROLES } from '../access/access.service';
import { AuditService } from '../audit/audit.service';
import { AuthUser, CurrentUser, Err } from '../common/http';
import { baghdadDayRange, isValidDateStr, toBaghdad } from '../common/iraq';
import { PrismaService, isExclusionViolation, isUniqueViolation } from '../common/prisma.service';
import { computeSlots } from '../doctors/doctors.controller';
import { SubscriptionsService } from '../finance/subscriptions.service';
import { NotificationService } from '../notifications/notifications';

class BookDto {
  @IsUUID() doctorUserId: string;
  @IsUUID() orgId: string;
  @IsDateString() startsAt: string;
  @IsOptional() @IsUUID() patientId?: string; // dependent, or a patient registered by front-desk staff
  @IsOptional() @IsString() @MaxLength(300) reason?: string;
  @IsString() @Length(8, 80) idempotencyKey: string;
}
class CancelDto {
  @IsOptional() @IsString() @MaxLength(300) reason?: string;
}
class RescheduleDto {
  @IsDateString() startsAt: string;
}

const FRONT_DESK = ['RECEPTIONIST', 'NURSE', 'ORG_OWNER'] as const;
const LIVE = ['BOOKED', 'CHECKED_IN'] as const;
const GRANT_AFTER_VISIT_HOURS = 24 * 30;

@ApiTags('appointments')
@Controller()
export class AppointmentsController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly access: AccessService,
    private readonly audit: AuditService,
    private readonly notifications: NotificationService,
    private readonly subs: SubscriptionsService,
  ) {}

  /**
   * Booking is safe under concurrency and retries:
   *  - the slot must be one the doctor actually offers;
   *  - a Postgres exclusion constraint rejects overlapping live appointments;
   *  - an idempotency key makes a retried request return the original booking.
   */
  @Post('appointments')
  async book(@CurrentUser() user: AuthUser, @Body() dto: BookDto) {
    const prior = await this.prisma.appointment.findUnique({ where: { idempotencyKey: dto.idempotencyKey } });
    if (prior) {
      if (prior.createdById !== user.id) throw Err.conflict('IDEMPOTENCY_KEY_REUSED');
      return prior;
    }

    const patientId = await this.resolveBookingPatient(user, dto);
    const startsAt = new Date(dto.startsAt);
    const date = toBaghdad(startsAt).dateStr;
    const slot = (await computeSlots(this.prisma, dto.doctorUserId, dto.orgId, date, this.subs)).find((s) => s.startsAt === startsAt.toISOString());
    if (!slot) throw Err.conflict('SLOT_UNAVAILABLE');

    try {
      const appt = await this.prisma.$transaction(async (tx) => {
        // Serialise bookings per doctor: concurrent inserts racing on an exclusion
        // constraint can deadlock each other instead of failing cleanly.
        await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtext(${`appt:${dto.doctorUserId}`}))`;
        const a = await tx.appointment.create({
          data: {
            patientId,
            doctorUserId: dto.doctorUserId,
            orgId: dto.orgId,
            startsAt,
            endsAt: new Date(slot.endsAt),
            reason: dto.reason,
            idempotencyKey: dto.idempotencyKey,
            createdById: user.id,
          },
        });
        await tx.careGrant.create({
          data: {
            patientId,
            granteeUserId: dto.doctorUserId,
            orgId: dto.orgId,
            source: 'APPOINTMENT',
            expiresAt: new Date(a.endsAt.getTime() + GRANT_AFTER_VISIT_HOURS * 3600_000),
          },
        });
        await this.audit.record({ actorUserId: user.id, action: 'APPOINTMENT_BOOK', resourceType: 'appointment', resourceId: a.id, patientId, orgId: dto.orgId }, tx);
        return a;
      });
      await this.notifications.notify(dto.doctorUserId, 'APPOINTMENT_BOOKED', 'حجز جديد', `موعد جديد في ${slot.localTime}`, { appointmentId: appt.id });
      return appt;
    } catch (e) {
      if (isExclusionViolation(e)) throw Err.conflict('SLOT_UNAVAILABLE');
      if (isUniqueViolation(e)) {
        const again = await this.prisma.appointment.findUnique({ where: { idempotencyKey: dto.idempotencyKey } });
        if (again && again.createdById === user.id) return again;
      }
      throw e;
    }
  }

  @Get('appointments/mine')
  async mine(@CurrentUser() user: AuthUser) {
    const own = await this.access.myPatientId(user.id);
    const deps = await this.prisma.patientCaregiver.findMany({ where: { caregiverUserId: user.id, revokedAt: null }, select: { patientId: true } });
    const ids = [own, ...deps.map((d) => d.patientId)].filter(Boolean) as string[];
    const rows = await this.prisma.appointment.findMany({
      where: { patientId: { in: ids } },
      include: { org: { select: { nameAr: true, address: true, city: true } }, patient: { select: { firstNameAr: true, lastNameAr: true } } },
      orderBy: { startsAt: 'desc' },
      take: 200,
    });
    const doctors = await this.prisma.user.findMany({ where: { id: { in: rows.map((r) => r.doctorUserId) } }, select: { id: true, fullNameAr: true } });
    return rows.map((r) => ({ ...r, doctorName: doctors.find((d) => d.id === r.doctorUserId)?.fullNameAr }));
  }

  /** The doctor's own day list (Baghdad calendar date). */
  @Get('appointments/doctor')
  async doctorDay(@CurrentUser() user: AuthUser, @Query('date') date: string) {
    if (!isValidDateStr(date)) throw Err.bad('INVALID_DATE');
    await this.access.requireVerifiedClinician(user.id);
    const { from, to } = baghdadDayRange(date);
    return this.prisma.appointment.findMany({
      where: { doctorUserId: user.id, startsAt: { gte: from, lt: to } },
      include: { patient: { select: { id: true, enkiduId: true, firstNameAr: true, lastNameAr: true, sex: true, birthDate: true } }, org: { select: { nameAr: true } } },
      orderBy: { startsAt: 'asc' },
    });
  }

  /** Front-desk queue for one organisation and day. */
  @Get('orgs/:orgId/appointments')
  async orgDay(@CurrentUser() user: AuthUser, @Param('orgId', ParseUUIDPipe) orgId: string, @Query('date') date: string) {
    if (!isValidDateStr(date)) throw Err.bad('INVALID_DATE');
    await this.access.requireOrgRole(user.id, orgId, [...FRONT_DESK, ...CLINICIAN_ROLES]);
    const { from, to } = baghdadDayRange(date);
    const rows = await this.prisma.appointment.findMany({
      where: { orgId, startsAt: { gte: from, lt: to } },
      include: { patient: { select: { firstNameAr: true, lastNameAr: true, enkiduId: true } } },
      orderBy: [{ startsAt: 'asc' }],
    });
    const doctors = await this.prisma.user.findMany({ where: { id: { in: rows.map((r) => r.doctorUserId) } }, select: { id: true, fullNameAr: true } });
    return rows.map((r) => ({ ...r, doctorName: doctors.find((d) => d.id === r.doctorUserId)?.fullNameAr }));
  }

  @Post('appointments/:id/cancel')
  async cancel(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: CancelDto) {
    const a = await this.loadForActor(user, id);
    if (!LIVE.includes(a.status as (typeof LIVE)[number])) throw Err.conflict('APPOINTMENT_NOT_ACTIVE');
    const updated = await this.prisma.appointment.update({ where: { id }, data: { status: 'CANCELLED', cancelReason: dto.reason } });
    await this.audit.record({ actorUserId: user.id, action: 'APPOINTMENT_CANCEL', resourceType: 'appointment', resourceId: id, patientId: a.patientId, orgId: a.orgId });
    const notifyIds = [a.doctorUserId, (await this.prisma.patient.findUnique({ where: { id: a.patientId } }))?.userId].filter((x): x is string => !!x && x !== user.id);
    await this.notifications.notifyMany(notifyIds, 'APPOINTMENT_CANCELLED', 'إلغاء موعد', 'أُلغي أحد المواعيد', { appointmentId: id });
    return updated;
  }

  @Post('appointments/:id/reschedule')
  async reschedule(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: RescheduleDto) {
    const a = await this.loadForActor(user, id);
    if (a.status !== 'BOOKED') throw Err.conflict('APPOINTMENT_NOT_RESCHEDULABLE');
    const startsAt = new Date(dto.startsAt);
    const slot = (await computeSlots(this.prisma, a.doctorUserId, a.orgId, toBaghdad(startsAt).dateStr, this.subs)).find((s) => s.startsAt === startsAt.toISOString());
    if (!slot) throw Err.conflict('SLOT_UNAVAILABLE');
    try {
      const updated = await this.prisma.$transaction(async (tx) => {
        await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtext(${`appt:${a.doctorUserId}`}))`;
        return tx.appointment.update({ where: { id }, data: { startsAt, endsAt: new Date(slot.endsAt), reminderSentAt: null } });
      });
      await this.audit.record({ actorUserId: user.id, action: 'APPOINTMENT_RESCHEDULE', resourceType: 'appointment', resourceId: id, patientId: a.patientId, orgId: a.orgId });
      return updated;
    } catch (e) {
      if (isExclusionViolation(e)) throw Err.conflict('SLOT_UNAVAILABLE');
      throw e;
    }
  }

  /** Assigns the next queue number for that doctor and day, serialised by an advisory lock. */
  @Post('appointments/:id/check-in')
  async checkIn(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    const a = await this.loadForActor(user, id);
    if (a.status !== 'BOOKED') throw Err.conflict('APPOINTMENT_NOT_CHECKABLE');
    const day = toBaghdad(a.startsAt).dateStr;
    if (toBaghdad(new Date()).dateStr !== day) throw Err.conflict('CHECK_IN_ONLY_ON_DAY');
    const { from, to } = baghdadDayRange(day);
    return this.prisma.$transaction(async (tx) => {
      await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtext(${`${a.doctorUserId}:${day}`}))`;
      const max = await tx.appointment.aggregate({ _max: { queueNumber: true }, where: { doctorUserId: a.doctorUserId, startsAt: { gte: from, lt: to } } });
      const updated = await tx.appointment.update({ where: { id }, data: { status: 'CHECKED_IN', queueNumber: (max._max.queueNumber ?? 0) + 1 } });
      await this.audit.record({ actorUserId: user.id, action: 'APPOINTMENT_CHECK_IN', resourceType: 'appointment', resourceId: id, patientId: a.patientId, orgId: a.orgId }, tx);
      return updated;
    });
  }

  @Post('appointments/:id/complete')
  complete(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    return this.staffTransition(user, id, 'COMPLETED');
  }

  @Post('appointments/:id/no-show')
  noShow(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    return this.staffTransition(user, id, 'NO_SHOW');
  }

  // ─────────────────────────────── helpers ───────────────────────────────

  private async staffTransition(user: AuthUser, id: string, status: 'COMPLETED' | 'NO_SHOW') {
    const a = await this.prisma.appointment.findUnique({ where: { id } });
    if (!a) throw Err.notFound();
    const isDoctor = a.doctorUserId === user.id;
    if (!isDoctor && !(await this.access.hasOrgRole(user.id, a.orgId, [...FRONT_DESK]))) throw Err.notFound();
    if (!LIVE.includes(a.status as (typeof LIVE)[number])) throw Err.conflict('APPOINTMENT_NOT_ACTIVE');
    const updated = await this.prisma.appointment.update({ where: { id }, data: { status } });
    await this.audit.record({ actorUserId: user.id, action: `APPOINTMENT_${status}`, resourceType: 'appointment', resourceId: id, patientId: a.patientId, orgId: a.orgId });
    return updated;
  }

  /** Patient/caregiver, the doctor, or the organisation's front desk may act on an appointment. */
  private async loadForActor(user: AuthUser, id: string): Promise<Appointment> {
    const a = await this.prisma.appointment.findUnique({ where: { id } });
    if (!a) throw Err.notFound();
    if (a.doctorUserId === user.id) return a;
    const rel = await this.access.chartRelation(user.id, a.patientId);
    if (rel === 'SELF' || rel === 'CAREGIVER') return a;
    if (await this.access.hasOrgRole(user.id, a.orgId, [...FRONT_DESK])) return a;
    throw Err.notFound();
  }

  private async resolveBookingPatient(user: AuthUser, dto: BookDto): Promise<string> {
    if (!dto.patientId) {
      const own = await this.access.myPatientId(user.id);
      if (!own) throw Err.bad('PATIENT_PROFILE_MISSING');
      return own;
    }
    const rel = await this.access.chartRelation(user.id, dto.patientId);
    if (rel === 'SELF' || rel === 'CAREGIVER') return dto.patientId;
    // Front-desk staff booking for a patient they registered or who shared access with them.
    if (rel === 'GRANT' && (await this.access.hasOrgRole(user.id, dto.orgId, [...FRONT_DESK, ...CLINICIAN_ROLES]))) return dto.patientId;
    throw Err.notFound('PATIENT_NOT_FOUND');
  }
}
