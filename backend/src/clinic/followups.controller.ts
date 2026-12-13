import { Body, Controller, Get, HttpCode, Param, ParseUUIDPipe, Post, Put, Query } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { IsBoolean, IsInt, IsOptional, IsString, IsUUID, Matches, Max, MaxLength, Min } from 'class-validator';
import { AccessService } from '../access/access.service';
import { AuditService } from '../audit/audit.service';
import { AuthUser, CurrentUser, Err } from '../common/http';
import { fromBaghdad, isValidDateStr, toBaghdad } from '../common/iraq';
import { PrismaService, isExclusionViolation } from '../common/prisma.service';
import { computeSlots } from '../doctors/doctors.controller';
import { SubscriptionsService } from '../finance/subscriptions.service';
import { NotificationService } from '../notifications/notifications';
import { WhatsAppReminderSender, reminderText, waLink, weekdayAr } from '../notifications/whatsapp-reminders';

class FollowUpDto {
  @IsOptional() @IsInt() @Min(1) @Max(365) afterDays?: number;
  @IsOptional() @IsString() date?: string; // YYYY-MM-DD (Baghdad)
  @IsOptional() @Matches(/^([01]\d|2[0-3]):[0-5]\d$/) time?: string; // HH:MM (Baghdad)
  @IsOptional() @IsString() @MaxLength(300) note?: string;
}
class ListDto {
  @IsUUID() orgId: string;
}
class ReminderPrefDto {
  @IsBoolean() whatsapp: boolean;
}

const FRONT_DESK = ['RECEPTIONIST', 'NURSE', 'ORG_OWNER'] as const;
const GRANT_AFTER_VISIT_HOURS = 24 * 30;
const DAY = 86_400_000;

function plusDays(dateStr: string, n: number) {
  return new Date(new Date(`${dateStr}T12:00:00Z`).getTime() + n * DAY).toISOString().slice(0, 10);
}
const minuteOf = (hhmm: string) => Number(hhmm.slice(0, 2)) * 60 + Number(hhmm.slice(3, 5));
const plainName = (n: string) => n.replace(/^د\.\s*/, '');

/**
 * Follow-up visits ("مراجعة"): the doctor sets the next review when the visit ends, the
 * patient is reminded (in-app, and on WhatsApp when configured), and the clinic sees who
 * missed a follow-up so it can call them back.
 */
@ApiTags('follow-ups')
@Controller()
export class FollowUpsController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly access: AccessService,
    private readonly audit: AuditService,
    private readonly notifications: NotificationService,
    private readonly subs: SubscriptionsService,
    private readonly whatsapp: WhatsAppReminderSender,
  ) {}

  @Get('clinic/reminders/channel')
  channel() {
    return { whatsappAutomatic: this.whatsapp.enabled };
  }

  /** Schedule (or replace) the next review for the patient of this visit. */
  @Post('appointments/:id/follow-up')
  async schedule(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: FollowUpDto) {
    const a = await this.prisma.appointment.findUnique({ where: { id } });
    if (!a) throw Err.notFound();
    if (a.doctorUserId !== user.id && !(await this.access.hasOrgRole(user.id, a.orgId, [...FRONT_DESK]))) throw Err.notFound();
    if (!dto.afterDays && !dto.date) throw Err.bad('FOLLOW_UP_DATE_REQUIRED');
    if (dto.date && !isValidDateStr(dto.date)) throw Err.bad('INVALID_DATE');

    const today = toBaghdad(new Date()).dateStr;
    const target = dto.date ?? plusDays(today, dto.afterDays!);
    if (target <= today) throw Err.bad('FOLLOW_UP_MUST_BE_FUTURE');

    // Prefer a real slot from the doctor's timetable on that day (or the next days); otherwise
    // place it at the requested hour, stepping 15 minutes past any clash.
    let chosen: { startsAt: Date; endsAt: Date } | null = null;
    for (let i = 0; i < 7 && !chosen; i++) {
      const slots = await computeSlots(this.prisma, a.doctorUserId, a.orgId, plusDays(target, i), this.subs);
      if (!slots.length) continue;
      const pick = dto.time ? (slots.find((s) => s.localTime >= dto.time!) ?? slots[slots.length - 1]) : slots[0];
      chosen = { startsAt: new Date(pick.startsAt), endsAt: new Date(pick.endsAt) };
    }

    const previous = await this.prisma.appointment.findMany({
      where: { patientId: a.patientId, doctorUserId: a.doctorUserId, visitType: 'FOLLOW_UP', status: 'BOOKED', startsAt: { gt: new Date() } },
      select: { id: true },
    });

    const attempts = chosen ? [chosen] : Array.from({ length: 16 }, (_, k) => {
      const s = fromBaghdad(target, minuteOf(dto.time ?? '16:00') + k * 15);
      return { startsAt: s, endsAt: new Date(s.getTime() + 15 * 60_000) };
    });
    let created = null;
    for (const slot of attempts) {
      try {
        created = await this.prisma.$transaction(async (tx) => {
          await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtext(${`appt:${a.doctorUserId}`}))`;
          if (previous.length) {
            await tx.appointment.updateMany({ where: { id: { in: previous.map((p) => p.id) } }, data: { status: 'CANCELLED', cancelReason: 'استُبدل بموعد مراجعة جديد' } });
          }
          const f = await tx.appointment.create({
            data: {
              patientId: a.patientId,
              doctorUserId: a.doctorUserId,
              orgId: a.orgId,
              startsAt: slot.startsAt,
              endsAt: slot.endsAt,
              status: 'BOOKED',
              visitType: 'FOLLOW_UP',
              followUpOfId: a.id,
              chair: a.chair,
              reason: dto.note ?? 'مراجعة',
              createdById: user.id,
              feeIqd: null,
            },
          });
          await tx.careGrant.create({
            data: { patientId: a.patientId, granteeUserId: a.doctorUserId, orgId: a.orgId, source: 'APPOINTMENT', expiresAt: new Date(f.endsAt.getTime() + GRANT_AFTER_VISIT_HOURS * 3600_000) },
          });
          await this.audit.record({ actorUserId: user.id, action: 'FOLLOW_UP_SCHEDULE', resourceType: 'appointment', resourceId: f.id, patientId: a.patientId, orgId: a.orgId, meta: { from: a.id } }, tx);
          return f;
        });
        break;
      } catch (e) {
        if (!isExclusionViolation(e)) throw e;
      }
    }
    if (!created) throw Err.conflict('SLOT_UNAVAILABLE');

    const item = (await this.describe([created.id]))[0];
    const p = await this.prisma.patient.findUnique({ where: { id: a.patientId }, include: { caregivers: { where: { revokedAt: null } } } });
    const ids = [p?.userId, ...(p?.caregivers.map((c) => c.caregiverUserId) ?? [])].filter((x): x is string => !!x);
    await this.notifications.notifyMany(ids, 'FOLLOW_UP_SCHEDULED', 'تم تحديد موعد مراجعتك', `مراجعتك في ${item.clinicName} يوم ${weekdayAr(item.date)} ${item.date} الساعة ${item.time}`, { appointmentId: created.id });
    return { ...item, replaced: previous.length, whatsappAutomatic: this.whatsapp.enabled };
  }

  /** Upcoming follow-ups and the ones the patient missed, for the doctor or the clinic's front desk. */
  @Get('clinic/follow-ups')
  async list(@CurrentUser() user: AuthUser, @Query() q: ListDto) {
    const desk = await this.access.hasOrgRole(user.id, q.orgId, [...FRONT_DESK]);
    const doctor = await this.access.hasOrgRole(user.id, q.orgId, ['DOCTOR', 'DENTIST']);
    if (!desk && !doctor) throw Err.forbidden('ORG_ROLE_REQUIRED');
    const scope = { orgId: q.orgId, visitType: 'FOLLOW_UP', ...(desk ? {} : { doctorUserId: user.id }) };
    const now = Date.now();
    const [upcoming, past] = await Promise.all([
      this.prisma.appointment.findMany({
        where: { ...scope, status: 'BOOKED', startsAt: { gte: new Date(now - 2 * 3600_000), lte: new Date(now + 60 * DAY) } },
        orderBy: { startsAt: 'asc' },
        select: { id: true },
        take: 300,
      }),
      this.prisma.appointment.findMany({
        where: { ...scope, status: { in: ['BOOKED', 'NO_SHOW'] }, startsAt: { lt: new Date(now - 2 * 3600_000), gte: new Date(now - 90 * DAY) } },
        orderBy: { startsAt: 'desc' },
        select: { id: true, patientId: true, doctorUserId: true, startsAt: true },
        take: 300,
      }),
    ]);
    // A missed follow-up stops being "missed" once the patient has come back or re-booked.
    const missedIds: string[] = [];
    for (const m of past) {
      const back = await this.prisma.appointment.count({
        where: { patientId: m.patientId, doctorUserId: m.doctorUserId, startsAt: { gt: m.startsAt }, status: { in: ['BOOKED', 'CHECKED_IN', 'IN_EXAM', 'COMPLETED', 'REQUESTED'] } },
      });
      if (!back) missedIds.push(m.id);
    }
    return {
      whatsappAutomatic: this.whatsapp.enabled,
      upcoming: await this.describe(upcoming.map((u) => u.id)),
      missed: await this.describe(missedIds, true),
    };
  }

  /** The clinic sent the reminder from its own WhatsApp (wa.me link): keep a record. */
  @Post('appointments/:id/whatsapp-sent')
  @HttpCode(204)
  async markSent(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    const a = await this.prisma.appointment.findUnique({ where: { id } });
    if (!a) throw Err.notFound();
    if (a.doctorUserId !== user.id && !(await this.access.hasOrgRole(user.id, a.orgId, [...FRONT_DESK]))) throw Err.notFound();
    await this.prisma.appointment.update({ where: { id }, data: { whatsappSentAt: new Date() } });
    await this.audit.record({ actorUserId: user.id, action: 'REMINDER_WHATSAPP_MANUAL', resourceType: 'appointment', resourceId: id, patientId: a.patientId, orgId: a.orgId });
  }

  /** The patient can switch WhatsApp reminders off (in-app reminders stay). */
  @Get('me/reminder-settings')
  async myPrefs(@CurrentUser() user: AuthUser) {
    const p = await this.prisma.patient.findUnique({ where: { userId: user.id }, select: { whatsappReminders: true } });
    return { whatsapp: p?.whatsappReminders ?? true };
  }

  @Put('me/reminder-settings')
  async setPrefs(@CurrentUser() user: AuthUser, @Body() dto: ReminderPrefDto) {
    const p = await this.prisma.patient.findUnique({ where: { userId: user.id } });
    if (!p) throw Err.bad('PATIENT_PROFILE_MISSING');
    await this.prisma.patient.update({ where: { id: p.id }, data: { whatsappReminders: dto.whatsapp } });
    return { whatsapp: dto.whatsapp };
  }

  private async describe(ids: string[], missed = false) {
    if (!ids.length) return [];
    const rows = await this.prisma.appointment.findMany({
      where: { id: { in: ids } },
      include: { patient: { select: { id: true, enkiduId: true, firstNameAr: true, lastNameAr: true, phone: true, whatsappReminders: true, user: { select: { phone: true } } } }, org: { select: { nameAr: true } } },
    });
    const doctors = await this.prisma.user.findMany({ where: { id: { in: [...new Set(rows.map((r) => r.doctorUserId))] } }, select: { id: true, fullNameAr: true } });
    const dname = new Map(doctors.map((d) => [d.id, plainName(d.fullNameAr)]));
    const byId = new Map(rows.map((r) => [r.id, r]));
    return ids.map((id) => byId.get(id)!).filter(Boolean).map((r) => {
      const l = toBaghdad(r.startsAt);
      const phone = r.patient.phone ?? r.patient.user?.phone ?? null;
      const text = reminderText({ patientName: r.patient.firstNameAr, doctorName: dname.get(r.doctorUserId) ?? '', clinicName: r.org.nameAr, date: l.dateStr, time: l.hhmm }, missed);
      return {
        id: r.id,
        status: r.status,
        startsAt: r.startsAt,
        date: l.dateStr,
        time: l.hhmm,
        daysLeft: Math.round((new Date(`${l.dateStr}T12:00:00Z`).getTime() - new Date(`${toBaghdad(new Date()).dateStr}T12:00:00Z`).getTime()) / DAY),
        patientId: r.patient.id,
        patientName: `${r.patient.firstNameAr} ${r.patient.lastNameAr}`,
        enkiduId: r.patient.enkiduId,
        phone,
        whatsappOptIn: r.patient.whatsappReminders,
        doctorUserId: r.doctorUserId,
        doctorName: dname.get(r.doctorUserId) ?? '',
        clinicName: r.org.nameAr,
        reminderSentAt: r.reminderSentAt,
        whatsappSentAt: r.whatsappSentAt,
        message: text,
        waLink: waLink(phone, text),
      };
    });
  }
}
