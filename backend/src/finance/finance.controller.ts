import { Body, Controller, Get, Param, ParseUUIDPipe, Post, Query, ServiceUnavailableException } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { GovernanceType, LedgerKind, PaymentMethod, Prisma } from '@prisma/client';
import { IsEnum, IsIn, IsInt, IsObject, IsOptional, IsString, IsUUID, Length, Matches, Max, MaxLength, Min } from 'class-validator';
import { AuditService, canonical } from '../audit/audit.service';
import { CryptoService } from '../common/crypto.service';
import { AuthUser, CurrentUser, Err, hasPlatformRole, jsonSafe, requirePlatformRole } from '../common/http';
import { toBaghdad } from '../common/iraq';
import { PrismaService, Tx } from '../common/prisma.service';
import { NotificationService } from '../notifications/notifications';
import { EXPENSE_KINDS, LedgerService, REVENUE_KINDS, computeSettlement } from './ledger.service';
import { SubscriptionsService } from './subscriptions.service';

class GovernanceDto {
  @IsEnum(GovernanceType) type: GovernanceType;
  @IsString() @Length(3, 200) title: string;
  @IsObject() payload: Record<string, unknown>;
}
class RejectDto {
  @IsString() @Length(3, 500) reason: string;
}
class RevenueEntryDto {
  @IsIn(['REVENUE_ADVERTISING', 'REVENUE_PARTNERSHIP', 'REVENUE_CONSULTATION_COMMISSION']) kind: LedgerKind;
  @IsInt() @Min(1) @Max(10_000_000_000) amountIqd: number;
  @IsString() @Length(3, 300) description: string;
  @IsOptional() @Matches(/^\d{4}-\d{2}-\d{2}$/) occurredOn?: string;
}
class SettlementDto {
  @Matches(/^\d{4}-(0[1-9]|1[0-2])$/) period: string;
}
class PaymentDto {
  @IsIn(['SUBSCRIPTION']) purpose: string;
  @IsString() @MaxLength(60) planCode: string;
  @IsEnum(PaymentMethod) method: PaymentMethod;
  @IsOptional() @IsUUID() receiptFileId?: string;
  @IsString() @Length(8, 80) idempotencyKey: string;
}
class ReviewDto {
  @IsIn(['CONFIRMED', 'REJECTED']) decision: 'CONFIRMED' | 'REJECTED';
  @IsOptional() @IsString() @MaxLength(500) note?: string;
}

/**
 * Finance & partnership governance (contract arts. 4, 5, 7 and 9).
 * - Revenue enters the ledger automatically when a payment is confirmed, or is posted
 *   by a partner/finance admin; it can never be edited or deleted.
 * - Expenses, ledger corrections, revenue-split changes, pricing, payment destinations
 *   and partner rights take effect only after BOTH partners approve.
 * - Settlements are computed from the ledger by a pure, tested function and frozen.
 * - Nothing here exposes clinical data.
 */
@ApiTags('finance')
@Controller()
export class FinanceController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly ledger: LedgerService,
    private readonly subs: SubscriptionsService,
    private readonly audit: AuditService,
    private readonly crypto: CryptoService,
    private readonly notifications: NotificationService,
  ) {}

  // ─────────────────────────── Subscriptions ───────────────────────────

  @Get('subscriptions/me')
  async mySubscription(@CurrentUser() user: AuthUser) {
    return { current: await this.subs.current(user.id), plans: await this.prisma.subscriptionPlan.findMany({ where: { active: true } }) };
  }

  @Post('payments')
  async pay(@CurrentUser() user: AuthUser, @Body() dto: PaymentDto) {
    const prior = await this.prisma.payment.findUnique({ where: { idempotencyKey: dto.idempotencyKey } });
    if (prior) {
      if (prior.payerUserId !== user.id) throw Err.conflict('IDEMPOTENCY_KEY_REUSED');
      return jsonSafe(prior);
    }
    if (dto.method === 'RAFIDAIN_MASTERCARD') {
      // No merchant account or official API credentials yet — never simulate a successful charge.
      throw new ServiceUnavailableException({ code: 'GATEWAY_NOT_CONFIGURED', message: 'Online card payment is not yet available' });
    }
    const plan = await this.prisma.subscriptionPlan.findFirst({ where: { code: dto.planCode, active: true } });
    if (!plan) throw Err.bad('PLAN_INVALID');
    if (plan.priceIqd === 0) throw Err.bad('PLAN_IS_FREE');
    if (!dto.receiptFileId) throw Err.bad('RECEIPT_REQUIRED');
    const f = await this.prisma.fileObject.findFirst({ where: { id: dto.receiptFileId, ownerUserId: user.id, purpose: 'PAYMENT_RECEIPT' } });
    if (!f) throw Err.bad('RECEIPT_INVALID');
    const p = await this.prisma.payment.create({
      data: { payerUserId: user.id, purpose: dto.purpose, referenceId: plan.code, amountIqd: BigInt(plan.priceIqd), method: dto.method, receiptFileId: f.id, idempotencyKey: dto.idempotencyKey },
    });
    await this.audit.record({ actorUserId: user.id, action: 'PAYMENT_SUBMIT', resourceType: 'payment', resourceId: p.id });
    return jsonSafe(p);
  }

  @Get('admin/payments')
  async payments(@CurrentUser() user: AuthUser, @Query('status') status?: string) {
    requirePlatformRole(user, 'FINANCE_ADMIN', 'PLATFORM_OWNER', 'AUDITOR');
    const rows = await this.prisma.payment.findMany({
      where: status ? { status: status as never } : {},
      orderBy: { createdAt: 'desc' },
      take: 200,
    });
    return jsonSafe(rows);
  }

  @Post('admin/payments/:id/review')
  async review(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: ReviewDto) {
    requirePlatformRole(user, 'FINANCE_ADMIN', 'PLATFORM_OWNER');
    const result = await this.prisma.$transaction(async (tx) => {
      const p = await tx.payment.findUnique({ where: { id } });
      if (!p) throw Err.notFound();
      if (p.payerUserId === user.id) throw Err.forbidden('CANNOT_REVIEW_OWN_PAYMENT');
      const r = await tx.payment.updateMany({ where: { id, status: 'PENDING_REVIEW' }, data: { status: dto.decision, reviewedById: user.id, reviewNote: dto.note, reviewedAt: new Date() } });
      if (!r.count) throw Err.conflict('PAYMENT_ALREADY_REVIEWED');
      if (dto.decision === 'CONFIRMED') {
        const plan = await tx.subscriptionPlan.findUniqueOrThrow({ where: { code: p.referenceId! } });
        await this.subs.extend(p.payerUserId, plan.code, plan.periodMonths, tx);
        await this.ledger.post({ kind: 'REVENUE_SUBSCRIPTION', amountIqd: p.amountIqd, description: `اشتراك ${plan.nameAr}`, paymentId: p.id, createdById: user.id }, tx);
      }
      await this.audit.record({ actorUserId: user.id, action: `PAYMENT_${dto.decision}`, resourceType: 'payment', resourceId: id }, tx);
      return p;
    });
    await this.notifications.notify(result.payerUserId, 'PAYMENT_REVIEWED', 'مراجعة الدفع', dto.decision === 'CONFIRMED' ? 'تم تأكيد دفعتك وتجديد اشتراكك' : 'لم تُقبل الدفعة، راجع الملاحظة', { paymentId: id });
    return { ok: true };
  }

  // ───────────────────────────── Ledger ─────────────────────────────

  @Get('finance/ledger')
  async ledgerList(@CurrentUser() user: AuthUser, @Query('period') period?: string) {
    await this.requireFinanceViewer(user);
    return jsonSafe(await this.prisma.ledgerEntry.findMany({ where: period ? { period } : {}, orderBy: { id: 'asc' }, take: 2000 }));
  }

  @Get('finance/ledger/verify')
  async ledgerVerify(@CurrentUser() user: AuthUser) {
    await this.requireFinanceViewer(user);
    return this.ledger.verify();
  }

  /** Non-payment revenue (advertising, partnerships …). Revenue can be added by either side but never removed unilaterally. */
  @Post('finance/revenue')
  async revenue(@CurrentUser() user: AuthUser, @Body() dto: RevenueEntryDto) {
    if (!(await this.partnerOf(user.id)) && !hasPlatformRole(user, 'FINANCE_ADMIN')) throw Err.forbidden('PARTNER_OR_FINANCE_REQUIRED');
    const e = await this.prisma.$transaction((tx) =>
      this.ledger.post({ kind: dto.kind, amountIqd: BigInt(dto.amountIqd), description: dto.description, occurredAt: dto.occurredOn ? new Date(`${dto.occurredOn}T09:00:00Z`) : undefined, createdById: user.id }, tx),
    );
    await this.audit.record({ actorUserId: user.id, action: 'LEDGER_REVENUE', resourceType: 'ledger_entry', resourceId: e.id.toString() });
    await this.notifyPartners(user.id, 'FINANCE_ENTRY', 'قيد مالي جديد', 'أُضيف قيد إيراد جديد إلى السجل المالي');
    return jsonSafe(e);
  }

  // ──────────────────────────── Governance ────────────────────────────

  @Get('governance')
  async governanceList(@CurrentUser() user: AuthUser) {
    await this.requireFinanceViewer(user);
    return this.prisma.governanceRequest.findMany({ orderBy: { createdAt: 'desc' }, take: 200 });
  }

  @Post('governance')
  async propose(@CurrentUser() user: AuthUser, @Body() dto: GovernanceDto) {
    const partner = await this.requirePartner(user.id);
    validatePayload(dto.type, dto.payload);
    const req = await this.prisma.governanceRequest.create({
      data: { type: dto.type, title: dto.title, payload: dto.payload as Prisma.InputJsonValue, createdById: user.id, approvals: [partner.userId] },
    });
    await this.audit.record({ actorUserId: user.id, action: 'GOVERNANCE_PROPOSE', resourceType: 'governance', resourceId: req.id, meta: { type: dto.type } });
    await this.notifyPartners(user.id, 'GOVERNANCE_PENDING', 'قرار بانتظار موافقتك', dto.title, { governanceId: req.id });
    return req;
  }

  @Post('governance/:id/approve')
  async approve(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    await this.requirePartner(user.id);
    const partners = await this.prisma.partner.findMany();
    if (partners.length !== 2) throw Err.conflict('PARTNERS_NOT_CONFIGURED');
    return this.prisma.$transaction(async (tx) => {
      const locked = await tx.$queryRaw<{ id: string }[]>`SELECT id FROM governance_requests WHERE id = ${id}::uuid FOR UPDATE`;
      if (!locked.length) throw Err.notFound();
      const req = await tx.governanceRequest.findUniqueOrThrow({ where: { id } });
      if (req.status !== 'PENDING') throw Err.conflict('GOVERNANCE_CLOSED');
      const approvals = [...new Set([...req.approvals, user.id])];
      const unanimous = partners.every((p) => approvals.includes(p.userId));
      if (!unanimous) {
        return tx.governanceRequest.update({ where: { id }, data: { approvals } });
      }
      await this.execute(req.type, req.payload as Record<string, unknown>, req.id, user.id, tx);
      const done = await tx.governanceRequest.update({ where: { id }, data: { approvals, status: 'EXECUTED', executedAt: new Date() } });
      await this.audit.record({ actorUserId: user.id, action: 'GOVERNANCE_EXECUTE', resourceType: 'governance', resourceId: id, meta: { type: req.type } }, tx);
      return done;
    });
  }

  @Post('governance/:id/reject')
  async reject(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: RejectDto) {
    await this.requirePartner(user.id);
    const r = await this.prisma.governanceRequest.updateMany({ where: { id, status: 'PENDING' }, data: { status: 'REJECTED', rejectedById: user.id, rejectReason: dto.reason } });
    if (!r.count) throw Err.conflict('GOVERNANCE_CLOSED');
    await this.audit.record({ actorUserId: user.id, action: 'GOVERNANCE_REJECT', resourceType: 'governance', resourceId: id });
    return { ok: true };
  }

  // ──────────────────────────── Settlements ────────────────────────────

  @Post('finance/settlements')
  async settle(@CurrentUser() user: AuthUser, @Body() dto: SettlementDto) {
    if (!(await this.partnerOf(user.id)) && !hasPlatformRole(user, 'FINANCE_ADMIN')) throw Err.forbidden('PARTNER_OR_FINANCE_REQUIRED');
    if (dto.period >= toBaghdad(new Date()).period) throw Err.bad('PERIOD_NOT_CLOSED', 'Only completed months can be settled');
    const s = await this.prisma.$transaction(async (tx) => {
      await tx.$executeRaw`SELECT pg_advisory_xact_lock(7420003)`;
      if (await tx.monthlySettlement.findUnique({ where: { period: dto.period } })) throw Err.conflict('ALREADY_SETTLED');
      const later = await tx.monthlySettlement.findFirst({ where: { period: { gt: dto.period } } });
      if (later) throw Err.conflict('LATER_PERIOD_SETTLED');
      const policy = await tx.revenuePolicy.findFirst({ where: { effectiveFrom: { lte: dto.period } }, orderBy: { version: 'desc' } });
      if (!policy) throw Err.conflict('NO_REVENUE_POLICY');
      const entries = await tx.ledgerEntry.findMany({ where: { period: dto.period } });
      const revenue = entries.filter((e) => REVENUE_KINDS.includes(e.kind) || e.kind === 'REFUND').reduce((s, e) => s + e.amountIqd, 0n);
      const deductions = -entries.filter((e) => EXPENSE_KINDS.includes(e.kind)).reduce((s, e) => s + e.amountIqd, 0n);
      const recovered = (await tx.monthlySettlement.aggregate({ _sum: { recoveryIqd: true } }))._sum.recoveryIqd ?? 0n;
      const r = computeSettlement({ revenueIqd: revenue, deductionsIqd: deductions, firstPartyBps: policy.firstPartyBps, recoveryBps: policy.recoveryBps, principalIqd: policy.investmentPrincipalIqd, recoveredSoFarIqd: recovered });
      const lastLedgerId = entries.reduce((m, e) => (e.id > m ? e.id : m), 0n);
      const body = { period: dto.period, policyVersion: policy.version, revenueIqd: revenue, deductionsIqd: deductions, ...r, lastLedgerId };
      return tx.monthlySettlement.create({
        data: { ...body, hash: this.crypto.sha256(canonical(jsonSafe(body))), createdById: user.id },
      });
    });
    await this.audit.record({ actorUserId: user.id, action: 'SETTLEMENT_CREATE', resourceType: 'settlement', resourceId: s.id });
    await this.notifyPartners(user.id, 'SETTLEMENT', 'تسوية شهرية', `صدرت تسوية شهر ${dto.period}`);
    return jsonSafe(s);
  }

  @Get('finance/settlements')
  async settlements(@CurrentUser() user: AuthUser) {
    await this.requireFinanceViewer(user);
    return jsonSafe(await this.prisma.monthlySettlement.findMany({ orderBy: { period: 'desc' } }));
  }

  /** Executive dashboard shared by both partners — aggregates only, never patient data. */
  @Get('finance/dashboard')
  async dashboard(@CurrentUser() user: AuthUser) {
    await this.requireFinanceViewer(user);
    const [policy, byPeriod, recovered, pendingGov, pendingPayments, partners] = await Promise.all([
      this.prisma.revenuePolicy.findFirst({ orderBy: { version: 'desc' } }),
      this.prisma.ledgerEntry.groupBy({ by: ['period', 'kind'], _sum: { amountIqd: true }, orderBy: { period: 'desc' } }),
      this.prisma.monthlySettlement.aggregate({ _sum: { recoveryIqd: true, firstPartyIqd: true, secondPartyIqd: true } }),
      this.prisma.governanceRequest.count({ where: { status: 'PENDING' } }),
      this.prisma.payment.count({ where: { status: 'PENDING_REVIEW' } }),
      this.prisma.partner.findMany({ select: { partyNumber: true, displayName: true } }),
    ]);
    return jsonSafe({
      policy,
      partners,
      byPeriod: byPeriod.map((r) => ({ period: r.period, kind: r.kind, amountIqd: r._sum.amountIqd ?? 0n })),
      totals: {
        recoveredIqd: recovered._sum.recoveryIqd ?? 0n,
        outstandingRecoveryIqd: policy ? policy.investmentPrincipalIqd - (recovered._sum.recoveryIqd ?? 0n) : null,
        paidFirstPartyIqd: recovered._sum.firstPartyIqd ?? 0n,
        paidSecondPartyIqd: recovered._sum.secondPartyIqd ?? 0n,
      },
      pendingGovernance: pendingGov,
      pendingPayments,
    });
  }

  // ─────────────────────────────── helpers ───────────────────────────────

  private async execute(type: GovernanceType, payload: Record<string, unknown>, requestId: string, actorId: string, tx: Tx) {
    switch (type) {
      case 'REVENUE_POLICY': {
        const last = await tx.revenuePolicy.findFirst({ orderBy: { version: 'desc' } });
        await tx.revenuePolicy.create({
          data: {
            version: (last?.version ?? 0) + 1,
            firstPartyBps: Number(payload.firstPartyBps),
            secondPartyBps: 10000 - Number(payload.firstPartyBps),
            recoveryBps: Number(payload.recoveryBps),
            investmentPrincipalIqd: BigInt(String(payload.investmentPrincipalIqd ?? last?.investmentPrincipalIqd ?? 0)),
            effectiveFrom: String(payload.effectiveFrom),
            governanceRequestId: requestId,
            note: payload.note ? String(payload.note) : null,
          },
        });
        return;
      }
      case 'EXPENSE':
        await this.ledger.post({ kind: payload.kind as LedgerKind, amountIqd: -BigInt(String(payload.amountIqd)), description: String(payload.description), occurredAt: payload.occurredOn ? new Date(`${payload.occurredOn}T09:00:00Z`) : undefined, createdById: actorId }, tx);
        return;
      case 'LEDGER_CORRECTION': {
        const orig = await tx.ledgerEntry.findUnique({ where: { id: BigInt(String(payload.entryId)) } });
        if (!orig) throw Err.notFound('LEDGER_ENTRY_NOT_FOUND');
        const already = await tx.ledgerEntry.findFirst({ where: { reversesId: orig.id } });
        if (already) throw Err.conflict('ALREADY_REVERSED');
        await this.ledger.post({ kind: orig.kind, amountIqd: -orig.amountIqd, description: `تصحيح القيد ${orig.id}: ${String(payload.reason)}`, reversesId: orig.id, createdById: actorId }, tx);
        return;
      }
      case 'PRICING':
        await tx.subscriptionPlan.update({ where: { code: String(payload.planCode) }, data: { priceIqd: Number(payload.priceIqd), active: payload.active === undefined ? undefined : Boolean(payload.active) } });
        return;
      case 'PAYMENT_DESTINATION':
        await tx.platformSetting.upsert({
          where: { key: `payment_destination:${String(payload.method)}` },
          create: { key: `payment_destination:${String(payload.method)}`, value: payload as Prisma.InputJsonValue, governanceRequestId: requestId },
          update: { value: payload as Prisma.InputJsonValue, governanceRequestId: requestId },
        });
        return;
      case 'PARTNER_RIGHTS': {
        const target = await tx.user.findUniqueOrThrow({ where: { id: String(payload.userId) } });
        const role = payload.role as never;
        const roles = payload.action === 'GRANT_ROLE' ? [...new Set([...target.platformRoles, role])] : target.platformRoles.filter((r) => r !== role);
        await tx.user.update({ where: { id: target.id }, data: { platformRoles: roles } });
        return;
      }
    }
  }

  private async partnerOf(userId: string) {
    return this.prisma.partner.findUnique({ where: { userId } });
  }

  private async requirePartner(userId: string) {
    const p = await this.partnerOf(userId);
    if (!p) throw Err.forbidden('PARTNER_REQUIRED');
    return p;
  }

  private async requireFinanceViewer(user: AuthUser) {
    if (await this.partnerOf(user.id)) return;
    requirePlatformRole(user, 'FINANCE_ADMIN', 'AUDITOR');
  }

  private async notifyPartners(exceptUserId: string, type: string, title: string, body: string, data?: Record<string, unknown>) {
    const ps = await this.prisma.partner.findMany();
    await this.notifications.notifyMany(ps.map((p) => p.userId).filter((id) => id !== exceptUserId), type, title, body, data);
  }
}

/** Rejects malformed proposals up front so an approved request can always execute. */
export function validatePayload(type: GovernanceType, p: Record<string, unknown>) {
  const int = (v: unknown, min: number, max: number) => Number.isInteger(v) && (v as number) >= min && (v as number) <= max;
  const ok = (() => {
    switch (type) {
      case 'REVENUE_POLICY':
        return int(p.firstPartyBps, 0, 10000) && int(p.recoveryBps, 0, 10000) && typeof p.effectiveFrom === 'string' && /^\d{4}-(0[1-9]|1[0-2])$/.test(p.effectiveFrom) && (p.investmentPrincipalIqd === undefined || int(p.investmentPrincipalIqd, 0, 1e12));
      case 'EXPENSE':
        return EXPENSE_KINDS.includes(p.kind as LedgerKind) && int(p.amountIqd, 1, 1e10) && typeof p.description === 'string' && p.description.length >= 3;
      case 'LEDGER_CORRECTION':
        return /^\d+$/.test(String(p.entryId)) && typeof p.reason === 'string' && p.reason.length >= 5;
      case 'PRICING':
        return typeof p.planCode === 'string' && int(p.priceIqd, 0, 1e9);
      case 'PAYMENT_DESTINATION':
        return typeof p.method === 'string' && typeof p.details === 'string' && p.details.length >= 3;
      case 'PARTNER_RIGHTS':
        return ['GRANT_ROLE', 'REVOKE_ROLE'].includes(String(p.action)) && typeof p.userId === 'string' && typeof p.role === 'string';
    }
  })();
  if (!ok) throw Err.bad('GOVERNANCE_PAYLOAD_INVALID');
}
