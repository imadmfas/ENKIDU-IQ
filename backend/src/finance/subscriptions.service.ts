import { Injectable } from '@nestjs/common';
import { Subscription } from '@prisma/client';
import { PrismaService, Tx } from '../common/prisma.service';

export const TRIAL_PLAN = 'DOCTOR_TRIAL_3M';
export const GRACE_DAYS = 15;

/**
 * Subscription state. An expired subscription only stops *new bookings*; it never
 * blocks a clinician from reading or documenting existing records (spec §17).
 */
@Injectable()
export class SubscriptionsService {
  constructor(private readonly prisma: PrismaService) {}

  effectiveStatus(s: Subscription, now = new Date()) {
    if (s.status === 'CANCELLED') return 'CANCELLED';
    if (s.endsAt > now) return s.status === 'TRIAL' ? 'TRIAL' : 'ACTIVE';
    if (now.getTime() - s.endsAt.getTime() <= GRACE_DAYS * 86400_000) return 'GRACE';
    return 'EXPIRED';
  }

  async current(userId: string) {
    const s = await this.prisma.subscription.findFirst({ where: { subscriberUserId: userId }, orderBy: { endsAt: 'desc' } });
    return s ? { ...s, effectiveStatus: this.effectiveStatus(s) } : null;
  }

  async canAcceptBookings(doctorUserId: string) {
    const s = await this.current(doctorUserId);
    return !!s && ['TRIAL', 'ACTIVE', 'GRACE'].includes(s.effectiveStatus);
  }

  /** Called when a doctor is verified for the first time: three free months. */
  async ensureTrial(userId: string, tx: Tx) {
    const existing = await tx.subscription.findFirst({ where: { subscriberUserId: userId } });
    if (existing) return existing;
    const plan = await tx.subscriptionPlan.findUnique({ where: { code: TRIAL_PLAN } });
    const months = plan?.periodMonths ?? 3;
    const startsAt = new Date();
    const endsAt = new Date(startsAt);
    endsAt.setUTCMonth(endsAt.getUTCMonth() + months);
    return tx.subscription.create({ data: { subscriberUserId: userId, planCode: TRIAL_PLAN, status: 'TRIAL', startsAt, endsAt } });
  }

  /** Extends from the later of now / current end, so renewing early never loses days. */
  async extend(userId: string, planCode: string, months: number, tx: Tx) {
    const last = await tx.subscription.findFirst({ where: { subscriberUserId: userId }, orderBy: { endsAt: 'desc' } });
    const base = last && last.endsAt > new Date() ? last.endsAt : new Date();
    const endsAt = new Date(base);
    endsAt.setUTCMonth(endsAt.getUTCMonth() + months);
    return tx.subscription.create({ data: { subscriberUserId: userId, planCode, status: 'ACTIVE', startsAt: base, endsAt } });
  }
}
