import { Controller, Get, HttpCode, Injectable, Logger, Param, ParseUUIDPipe, Post, Query } from '@nestjs/common';
import { Cron, CronExpression } from '@nestjs/schedule';
import { ApiTags } from '@nestjs/swagger';
import { Prisma } from '@prisma/client';
import { AuthUser, CurrentUser, Err, pageParams } from '../common/http';
import { toBaghdad } from '../common/iraq';
import { PrismaService } from '../common/prisma.service';
import { RealtimeHub } from '../messaging/realtime.hub';
import { WhatsAppReminderSender, weekdayAr } from './whatsapp-reminders';

/**
 * Notifications are stored in-app and pushed over the realtime socket.
 * Titles and bodies are generic by design ("you have a new result") so that
 * nothing clinical appears on lock screens, SMS or e-mail subjects.
 * Mobile push (FCM/APNs) is an adapter to be added once store accounts exist.
 */
@Injectable()
export class NotificationService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly hub: RealtimeHub,
  ) {}

  async notify(userId: string, type: string, title: string, body: string, data?: Record<string, unknown>) {
    const n = await this.prisma.notification.create({
      data: { userId, type, title, body, data: (data as Prisma.InputJsonValue) ?? undefined },
    });
    this.hub.emitToUser(userId, 'notification:new', { id: n.id, type });
    return n;
  }

  async notifyMany(userIds: string[], type: string, title: string, body: string, data?: Record<string, unknown>) {
    for (const id of new Set(userIds)) await this.notify(id, type, title, body, data);
  }
}

@ApiTags('notifications')
@Controller('notifications')
export class NotificationsController {
  constructor(private readonly prisma: PrismaService) {}

  @Get()
  async list(@CurrentUser() user: AuthUser, @Query() q: { page?: string; pageSize?: string }) {
    const { skip, take } = pageParams(q);
    const [items, unread] = await Promise.all([
      this.prisma.notification.findMany({ where: { userId: user.id }, orderBy: { createdAt: 'desc' }, skip, take }),
      this.prisma.notification.count({ where: { userId: user.id, readAt: null } }),
    ]);
    return { items, unread };
  }

  @Post(':id/read')
  @HttpCode(204)
  async read(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    const r = await this.prisma.notification.updateMany({ where: { id, userId: user.id }, data: { readAt: new Date() } });
    if (!r.count) throw Err.notFound();
  }

  @Post('read-all')
  @HttpCode(204)
  async readAll(@CurrentUser() user: AuthUser) {
    await this.prisma.notification.updateMany({ where: { userId: user.id, readAt: null }, data: { readAt: new Date() } });
  }
}

/** Medication and appointment reminders. Runs every minute; each firing is idempotent. */
@Injectable()
export class ReminderScheduler {
  private readonly logger = new Logger('Reminders');
  constructor(
    private readonly prisma: PrismaService,
    private readonly notifications: NotificationService,
    private readonly whatsapp: WhatsAppReminderSender,
  ) {}

  @Cron(CronExpression.EVERY_MINUTE)
  async tick(now = new Date()) {
    if (process.env.DISABLE_SCHEDULER === 'true') return;
    try {
      await this.medication(now);
      await this.appointments(now);
      await this.agenda(now);
    } catch (e) {
      this.logger.error(`Reminder tick failed: ${(e as Error).message}`);
    }
  }

  async medication(now: Date) {
    const local = toBaghdad(now);
    const minuteStart = new Date(Math.floor(now.getTime() / 60_000) * 60_000);
    const due = await this.prisma.medicationReminder.findMany({
      where: {
        active: true,
        times: { has: local.hhmm },
        startDate: { lte: new Date(local.dateStr) },
        OR: [{ endDate: null }, { endDate: { gte: new Date(local.dateStr) } }],
        AND: [{ OR: [{ lastFiredAt: null }, { lastFiredAt: { lt: minuteStart } }] }],
      },
      include: { patient: { select: { userId: true, caregivers: { where: { revokedAt: null }, select: { caregiverUserId: true } } } } },
    });
    for (const r of due) {
      // Claim the firing atomically so concurrent instances cannot double-send.
      const claimed = await this.prisma.medicationReminder.updateMany({
        where: { id: r.id, OR: [{ lastFiredAt: null }, { lastFiredAt: { lt: minuteStart } }] },
        data: { lastFiredAt: now },
      });
      if (!claimed.count) continue;
      const targets = [r.patient.userId, ...r.patient.caregivers.map((c) => c.caregiverUserId)].filter(Boolean) as string[];
      await this.notifications.notifyMany(targets, 'MEDICATION_REMINDER', 'تذكير بموعد الدواء', 'حان موعد جرعتك', { reminderId: r.id });
    }
  }

  /** The doctor's own agenda (e.g. a surgery at a hospital), reminded ahead of time. */
  async agenda(now: Date) {
    const due = await this.prisma.$queryRaw<{ id: string; doctor_user_id: string; title: string; location: string | null }[]>`
      SELECT id, doctor_user_id, title, location FROM agenda_items
      WHERE done_at IS NULL AND reminded_at IS NULL AND at > ${now} AND at - (remind_minutes * interval '1 minute') <= ${now}
      LIMIT 200`;
    for (const a of due) {
      const claimed = await this.prisma.agendaItem.updateMany({ where: { id: a.id, remindedAt: null }, data: { remindedAt: now } });
      if (!claimed.count) continue;
      await this.notifications.notify(a.doctor_user_id, 'AGENDA_REMINDER', 'تذكير من جدولك', a.location ? `${a.title} — ${a.location}` : a.title, { agendaId: a.id });
    }
  }

  /**
   * Visit reminders to the patient (and caregivers):
   *  - follow-up visits get an early in-app reminder about three days ahead;
   *  - every booked visit gets an in-app reminder within the last 24 hours;
   *  - when automatic WhatsApp is configured, the same 24-hour reminder is sent on WhatsApp.
   */
  async appointments(now: Date) {
    const include = {
      patient: { select: { userId: true, firstNameAr: true, phone: true, whatsappReminders: true, user: { select: { phone: true } }, caregivers: { where: { revokedAt: null }, select: { caregiverUserId: true } } } },
      org: { select: { nameAr: true } },
    } as const;
    const recipients = (a: { patient: { userId: string | null; caregivers: { caregiverUserId: string }[] } }) =>
      [a.patient.userId, ...a.patient.caregivers.map((c) => c.caregiverUserId)].filter((x): x is string => !!x);
    const when = (d: Date) => {
      const l = toBaghdad(d);
      return `${weekdayAr(l.dateStr)} ${l.dateStr} الساعة ${l.hhmm}`;
    };

    const early = await this.prisma.appointment.findMany({
      where: { status: 'BOOKED', visitType: 'FOLLOW_UP', earlyReminderSentAt: null, startsAt: { gt: new Date(now.getTime() + 48 * 3600_000), lte: new Date(now.getTime() + 72 * 3600_000) } },
      include,
      take: 500,
    });
    for (const a of early) {
      const claimed = await this.prisma.appointment.updateMany({ where: { id: a.id, earlyReminderSentAt: null }, data: { earlyReminderSentAt: now } });
      if (!claimed.count) continue;
      await this.notifications.notifyMany(recipients(a), 'FOLLOW_UP_REMINDER', 'موعد مراجعتك يقترب', `مراجعتك في ${a.org.nameAr} يوم ${when(a.startsAt)}`, { appointmentId: a.id });
    }

    const soon = await this.prisma.appointment.findMany({
      where: { status: 'BOOKED', reminderSentAt: null, startsAt: { gt: now, lte: new Date(now.getTime() + 24 * 3600_000) } },
      include,
      take: 500,
    });
    const doctorNames = new Map<string, string>();
    for (const a of soon) {
      const claimed = await this.prisma.appointment.updateMany({ where: { id: a.id, reminderSentAt: null }, data: { reminderSentAt: now } });
      if (!claimed.count) continue;
      const followUp = a.visitType === 'FOLLOW_UP';
      await this.notifications.notifyMany(
        recipients(a),
        'APPOINTMENT_REMINDER',
        followUp ? 'تذكير بموعد المراجعة' : 'تذكير بموعد',
        `${followUp ? 'مراجعتك' : 'موعدك'} في ${a.org.nameAr} ${when(a.startsAt)}`,
        { appointmentId: a.id },
      );
      const phone = a.patient.phone ?? a.patient.user?.phone;
      if (!this.whatsapp.enabled || !a.patient.whatsappReminders || !phone || a.whatsappSentAt) continue;
      if (!doctorNames.has(a.doctorUserId)) {
        const d = await this.prisma.user.findUnique({ where: { id: a.doctorUserId }, select: { fullNameAr: true } });
        doctorNames.set(a.doctorUserId, (d?.fullNameAr ?? '').replace(/^د\.\s*/, ''));
      }
      const l = toBaghdad(a.startsAt);
      const sent = await this.whatsapp.send({ phone, patientName: a.patient.firstNameAr, doctorName: doctorNames.get(a.doctorUserId)!, clinicName: a.org.nameAr, date: l.dateStr, time: l.hhmm });
      if (sent) await this.prisma.appointment.update({ where: { id: a.id }, data: { whatsappSentAt: new Date() } });
    }
  }

}
