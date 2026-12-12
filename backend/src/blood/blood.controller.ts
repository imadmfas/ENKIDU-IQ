import { Body, Controller, Get, HttpCode, Param, ParseUUIDPipe, Patch, Post, Put, Query } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import { BloodPledgeStatus, BloodRequestStatus, BloodUrgency, Prisma } from '@prisma/client';
import { IsBoolean, IsDateString, IsEnum, IsIn, IsInt, IsOptional, IsString, IsUUID, Max, MaxLength, Min } from 'class-validator';
import { AccessService } from '../access/access.service';
import { AuditService } from '../audit/audit.service';
import { AuthUser, CurrentUser, Err } from '../common/http';
import { CryptoService } from '../common/crypto.service';
import { GOVERNORATES } from '../common/iraq';
import { PrismaService } from '../common/prisma.service';
import { NotificationService } from '../notifications/notifications';

export const BLOOD_TYPES = ['O-', 'O+', 'A-', 'A+', 'B-', 'B+', 'AB-', 'AB+'] as const;
type BloodType = (typeof BLOOD_TYPES)[number];

/** Red-cell compatibility: which donor types a recipient can receive. */
export const RECEIVES_FROM: Record<BloodType, BloodType[]> = {
  'O-': ['O-'],
  'O+': ['O-', 'O+'],
  'A-': ['O-', 'A-'],
  'A+': ['O-', 'O+', 'A-', 'A+'],
  'B-': ['O-', 'B-'],
  'B+': ['O-', 'O+', 'B-', 'B+'],
  'AB-': ['O-', 'A-', 'B-', 'AB-'],
  'AB+': [...BLOOD_TYPES],
};
export const canDonate = (donor: string, recipient: string) => (RECEIVES_FROM[recipient as BloodType] ?? []).includes(donor as BloodType);

/** Whole-blood rest interval used by blood services: 90 days for men, 120 for women. */
export function nextEligibleDate(lastDonationAt: Date | null, sex: string): Date | null {
  if (!lastDonationAt) return null;
  return new Date(lastDonationAt.getTime() + (sex === 'FEMALE' ? 120 : 90) * 86400_000);
}
const isEligibleNow = (d: { lastDonationAt: Date | null; sex: string }) => {
  const n = nextEligibleDate(d.lastDonationAt, d.sex);
  return !n || n <= new Date();
};

const STAFF_ROLES = ['ORG_OWNER', 'DOCTOR', 'NURSE', 'LAB_MANAGER', 'LAB_TECH'] as const;
const LOW_STOCK = 10;
const URGENCY_HOURS: Record<BloodUrgency, number> = { CRITICAL: 12, URGENT: 24, SCHEDULED: 72 };

class DonorDto {
  @IsIn(BLOOD_TYPES as unknown as string[]) bloodType: string;
  @IsIn(['MALE', 'FEMALE']) sex: string;
  @IsIn(GOVERNORATES as unknown as string[]) governorate: string;
  @IsOptional() @IsString() @MaxLength(60) city?: string;
  @IsOptional() @IsDateString() lastDonationAt?: string;
  @IsOptional() @IsBoolean() available?: boolean;
  @IsOptional() @IsBoolean() notifyCompatibleOnly?: boolean;
}
class RequestDto {
  @IsUUID() orgId: string;
  @IsIn(BLOOD_TYPES as unknown as string[]) bloodType: string;
  @IsInt() @Min(1) @Max(50) units: number;
  @IsEnum(BloodUrgency) urgency: BloodUrgency;
  @IsOptional() @IsString() @MaxLength(80) department?: string;
  /** The hospital's own reference (never a patient name). */
  @IsOptional() @IsString() @MaxLength(40) caseRef?: string;
  @IsOptional() @IsString() @MaxLength(300) note?: string;
}
class RequestUpdateDto {
  @IsOptional() @IsIn(['FULFILLED', 'CANCELLED']) status?: BloodRequestStatus;
  @IsOptional() @IsInt() @Min(0) @Max(50) unitsSecured?: number;
}
class PledgeUpdateDto {
  @IsIn(['ARRIVED', 'DONATED', 'CANCELLED']) status: BloodPledgeStatus;
}
class InventoryDto {
  @IsIn(BLOOD_TYPES as unknown as string[]) bloodType: string;
  @IsOptional() @IsInt() @Min(-500) @Max(500) delta?: number;
  @IsOptional() @IsInt() @Min(0) @Max(5000) units?: number;
}

/**
 * Blood bank network: emergency calls from hospitals and blood banks, matched
 * volunteer donors, pledges with a pass code, and shelf stock per blood type.
 * Patients are never identified; donors' phones reach only the requesting team after they pledge.
 */
@ApiTags('blood')
@Controller('blood')
export class BloodController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly access: AccessService,
    private readonly audit: AuditService,
    private readonly crypto: CryptoService,
    private readonly notifications: NotificationService,
  ) {}

  @Get('overview')
  async overview() {
    await this.expire();
    const since = new Date(Date.now() - 30 * 86400_000);
    const [open, critical, stock, donors, donations, ticker] = await Promise.all([
      this.prisma.bloodRequest.count({ where: { status: 'OPEN' } }),
      this.prisma.bloodRequest.count({ where: { status: 'OPEN', urgency: 'CRITICAL' } }),
      this.prisma.bloodInventory.aggregate({ _sum: { units: true } }),
      this.prisma.bloodDonor.findMany({ where: { available: true }, select: { lastDonationAt: true, sex: true } }),
      this.prisma.bloodPledge.count({ where: { status: 'DONATED', updatedAt: { gte: since } } }),
      this.prisma.bloodRequest.findMany({ where: { status: 'OPEN' }, orderBy: [{ urgency: 'asc' }, { createdAt: 'desc' }], take: 8, select: { id: true, bloodType: true, units: true, unitsSecured: true, urgency: true, governorate: true, orgId: true } }),
    ]);
    const orgs = await this.orgNames(ticker.map((t) => t.orgId));
    return {
      openCalls: open,
      criticalCalls: critical,
      unitsAvailable: stock._sum.units ?? 0,
      eligibleDonors: donors.filter(isEligibleNow).length,
      donationsLast30Days: donations,
      ticker: ticker.map((t) => ({ ...t, orgName: orgs.get(t.orgId)?.nameAr, city: orgs.get(t.orgId)?.city })),
    };
  }

  @Get('requests')
  async list(
    @CurrentUser() user: AuthUser,
    @Query('bloodType') bloodType?: string,
    @Query('governorate') governorate?: string,
    @Query('urgency') urgency?: string,
    @Query('compatible') compatible?: string,
    @Query('mine') mine?: string,
  ) {
    await this.expire();
    const donor = await this.prisma.bloodDonor.findUnique({ where: { userId: user.id } });
    const staffOrgs = await this.staffOrgIds(user.id);
    const where: Prisma.BloodRequestWhereInput =
      mine === '1'
        ? { orgId: { in: staffOrgs }, createdAt: { gte: new Date(Date.now() - 14 * 86400_000) } }
        : {
            status: 'OPEN',
            ...(bloodType && (BLOOD_TYPES as readonly string[]).includes(bloodType) ? { bloodType } : {}),
            ...(governorate ? { governorate } : {}),
            ...(urgency && urgency in URGENCY_HOURS ? { urgency: urgency as BloodUrgency } : {}),
            ...(compatible === '1' && donor ? { bloodType: { in: BLOOD_TYPES.filter((r) => canDonate(donor.bloodType, r)) } } : {}),
          };
    const rows = await this.prisma.bloodRequest.findMany({
      where,
      orderBy: [{ status: 'asc' }, { urgency: 'asc' }, { createdAt: 'desc' }],
      take: 100,
      include: { pledges: { where: { status: { not: 'CANCELLED' } }, select: { donorUserId: true, status: true, passCode: true, id: true } } },
    });
    const orgs = await this.orgNames(rows.map((r) => r.orgId));
    return rows.map(({ pledges, ...r }) => {
      const my = pledges.find((p) => p.donorUserId === user.id);
      return {
        ...r,
        caseRef: staffOrgs.includes(r.orgId) ? r.caseRef : r.caseRef ? r.caseRef.replace(/.(?=.{4})/g, '•') : null,
        orgName: orgs.get(r.orgId)?.nameAr,
        city: orgs.get(r.orgId)?.city,
        address: orgs.get(r.orgId)?.address,
        orgType: orgs.get(r.orgId)?.type,
        responders: pledges.length,
        compatibleWithMe: donor ? canDonate(donor.bloodType, r.bloodType) : null,
        myPledge: my ? { id: my.id, status: my.status, passCode: my.passCode } : null,
        canManage: staffOrgs.includes(r.orgId),
      };
    });
  }

  /** A hospital or blood bank launches an emergency call; matched donors in the governorate are alerted. */
  @Post('requests')
  @Throttle({ default: { limit: 10, ttl: 3600_000 } })
  async create(@CurrentUser() user: AuthUser, @Body() dto: RequestDto) {
    await this.access.requireOrgRole(user.id, dto.orgId, [...STAFF_ROLES]);
    const org = await this.prisma.organization.findUniqueOrThrow({ where: { id: dto.orgId } });
    if (!['HOSPITAL', 'BLOOD_BANK'].includes(org.type)) throw Err.bad('HOSPITAL_OR_BLOOD_BANK_ONLY');
    if (org.status !== 'VERIFIED') throw Err.forbidden('ORG_NOT_VERIFIED');
    const r = await this.prisma.bloodRequest.create({
      data: {
        orgId: org.id,
        createdById: user.id,
        bloodType: dto.bloodType,
        units: dto.units,
        urgency: dto.urgency,
        department: dto.department?.trim() || null,
        caseRef: dto.caseRef?.trim() || null,
        note: dto.note?.trim() || null,
        governorate: org.governorate,
        expiresAt: new Date(Date.now() + URGENCY_HOURS[dto.urgency] * 3600_000),
      },
    });
    await this.audit.record({ actorUserId: user.id, action: 'BLOOD_REQUEST_CREATE', resourceType: 'blood_request', resourceId: r.id, orgId: org.id, meta: { bloodType: r.bloodType, units: r.units, urgency: r.urgency } });
    const alerted = await this.alertDonors(r, org.nameAr);
    return { ...r, alerted };
  }

  @Patch('requests/:id')
  async update(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: RequestUpdateDto) {
    const r = await this.ownRequest(user, id);
    const done = dto.status ?? (dto.unitsSecured !== undefined && dto.unitsSecured >= r.units ? 'FULFILLED' : undefined);
    const u = await this.prisma.bloodRequest.update({ where: { id }, data: { unitsSecured: dto.unitsSecured, status: done, closedAt: done ? new Date() : undefined } });
    if (done) await this.closePledges(u.id, u.status);
    await this.audit.record({ actorUserId: user.id, action: 'BLOOD_REQUEST_UPDATE', resourceType: 'blood_request', resourceId: id, orgId: r.orgId, meta: { status: u.status, unitsSecured: u.unitsSecured } });
    return u;
  }

  /** "I'm ready to donate now": checks compatibility and the rest interval, returns a pass code for the bank. */
  @Post('requests/:id/pledge')
  async pledge(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    const donor = await this.prisma.bloodDonor.findUnique({ where: { userId: user.id } });
    if (!donor) throw Err.unprocessable('DONOR_PROFILE_REQUIRED', 'Create your donor card first');
    const r = await this.prisma.bloodRequest.findUnique({ where: { id } });
    if (!r || r.status !== 'OPEN') throw Err.notFound('REQUEST_CLOSED');
    if (!canDonate(donor.bloodType, r.bloodType)) throw Err.unprocessable('NOT_COMPATIBLE', 'Your blood type cannot be given to this patient');
    const next = nextEligibleDate(donor.lastDonationAt, donor.sex);
    if (next && next > new Date()) throw Err.unprocessable('REST_INTERVAL', 'Too soon after your last donation', { eligibleFrom: next.toISOString() });
    const existing = await this.prisma.bloodPledge.findUnique({ where: { requestId_donorUserId: { requestId: id, donorUserId: user.id } } });
    if (existing && existing.status !== 'CANCELLED') return existing;
    const passCode = `PASS-${this.crypto.randomCode(4)}`;
    const p = existing
      ? await this.prisma.bloodPledge.update({ where: { id: existing.id }, data: { status: 'PLEDGED', passCode } })
      : await this.prisma.bloodPledge.create({ data: { requestId: id, donorUserId: user.id, passCode } });
    await this.audit.record({ actorUserId: user.id, action: 'BLOOD_PLEDGE', resourceType: 'blood_request', resourceId: id, orgId: r.orgId });
    const staff = await this.prisma.membership.findMany({ where: { orgId: r.orgId, active: true, role: { in: [...STAFF_ROLES] } }, select: { userId: true } });
    await this.notifications.notifyMany(staff.map((s) => s.userId), 'BLOOD_PLEDGE', 'متبرع في الطريق', `متبرع بفصيلة ${donor.bloodType} استجاب لندائكم ${r.bloodType} — رمز التذكرة ${passCode}`, { requestId: id });
    return p;
  }

  @Post('pledges/:id/cancel')
  @HttpCode(200)
  async cancelPledge(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    const p = await this.prisma.bloodPledge.findUnique({ where: { id } });
    if (!p || p.donorUserId !== user.id) throw Err.notFound();
    if (p.status !== 'PLEDGED') throw Err.conflict('PLEDGE_NOT_CANCELLABLE');
    return this.prisma.bloodPledge.update({ where: { id }, data: { status: 'CANCELLED' } });
  }

  /** The requesting team's responders list, with phones so they can call the donor in. */
  @Get('requests/:id/pledges')
  async pledges(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    await this.ownRequest(user, id);
    const ps = await this.prisma.bloodPledge.findMany({ where: { requestId: id }, orderBy: { createdAt: 'asc' } });
    const users = await this.prisma.user.findMany({ where: { id: { in: ps.map((p) => p.donorUserId) } }, select: { id: true, fullNameAr: true, phone: true } });
    const donors = await this.prisma.bloodDonor.findMany({ where: { userId: { in: ps.map((p) => p.donorUserId) } }, select: { userId: true, bloodType: true, donorCode: true } });
    return ps.map((p) => {
      const u = users.find((x) => x.id === p.donorUserId);
      const d = donors.find((x) => x.userId === p.donorUserId);
      return { ...p, name: u?.fullNameAr, phone: p.status === 'CANCELLED' ? null : u?.phone, bloodType: d?.bloodType, donorCode: d?.donorCode };
    });
  }

  @Patch('pledges/:id')
  async updatePledge(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: PledgeUpdateDto) {
    const p = await this.prisma.bloodPledge.findUnique({ where: { id }, include: { request: true } });
    if (!p) throw Err.notFound();
    await this.ownRequest(user, p.requestId);
    if (p.status === 'DONATED') throw Err.conflict('ALREADY_DONATED');
    return this.prisma.$transaction(async (tx) => {
      const u = await tx.bloodPledge.update({ where: { id }, data: { status: dto.status } });
      if (dto.status === 'DONATED') {
        const today = new Date(new Date().toISOString().slice(0, 10));
        await tx.bloodDonor.update({ where: { userId: p.donorUserId }, data: { lastDonationAt: today } });
        const secured = Math.min(p.request.units, p.request.unitsSecured + 1);
        await tx.bloodRequest.update({ where: { id: p.requestId }, data: { unitsSecured: secured, ...(secured >= p.request.units ? { status: 'FULFILLED', closedAt: new Date() } : {}) } });
        await this.notifications.notify(p.donorUserId, 'BLOOD_THANKS', 'شكرًا لتبرعك', 'سُجّل تبرعك. يحين موعد تبرعك القادم بعد فترة الراحة المحددة لك.', { requestId: p.requestId });
      }
      await this.audit.record({ actorUserId: user.id, action: 'BLOOD_PLEDGE_UPDATE', resourceType: 'blood_pledge', resourceId: id, orgId: p.request.orgId, meta: { status: dto.status } }, tx);
      return u;
    });
  }

  // ───────── donor card ─────────

  @Get('donor')
  async myDonor(@CurrentUser() user: AuthUser) {
    const d = await this.prisma.bloodDonor.findUnique({ where: { userId: user.id } });
    if (!d) {
      const patient = await this.prisma.patient.findFirst({ where: { userId: user.id }, select: { bloodType: true, sex: true, governorate: true } });
      return { donor: null, suggested: patient };
    }
    const [pledges, donations] = await Promise.all([
      this.prisma.bloodPledge.findMany({ where: { donorUserId: user.id }, orderBy: { createdAt: 'desc' }, take: 20, include: { request: { select: { bloodType: true, orgId: true, status: true, urgency: true } } } }),
      this.prisma.bloodPledge.count({ where: { donorUserId: user.id, status: 'DONATED' } }),
    ]);
    const orgs = await this.orgNames(pledges.map((p) => p.request.orgId));
    const next = nextEligibleDate(d.lastDonationAt, d.sex);
    const me = await this.prisma.user.findUniqueOrThrow({ where: { id: user.id }, select: { fullNameAr: true } });
    return {
      donor: { ...d, name: me.fullNameAr, eligibleNow: isEligibleNow(d), nextEligibleAt: next, donations },
      pledges: pledges.map((p) => ({ id: p.id, status: p.status, passCode: p.passCode, createdAt: p.createdAt, bloodType: p.request.bloodType, requestStatus: p.request.status, orgName: orgs.get(p.request.orgId)?.nameAr })),
    };
  }

  @Put('donor')
  async saveDonor(@CurrentUser() user: AuthUser, @Body() dto: DonorDto) {
    const data = {
      bloodType: dto.bloodType,
      sex: dto.sex,
      governorate: dto.governorate,
      city: dto.city?.trim() || null,
      lastDonationAt: dto.lastDonationAt ? new Date(dto.lastDonationAt.slice(0, 10)) : undefined,
      available: dto.available,
      notifyCompatibleOnly: dto.notifyCompatibleOnly,
    };
    if (data.lastDonationAt && data.lastDonationAt > new Date()) throw Err.bad('FUTURE_DATE');
    const d = await this.prisma.bloodDonor.upsert({
      where: { userId: user.id },
      update: data,
      create: { ...data, userId: user.id, donorCode: `DW-${this.crypto.randomCode(4)}-${this.crypto.randomCode(4)}`, available: dto.available ?? true, notifyCompatibleOnly: dto.notifyCompatibleOnly ?? true },
    });
    await this.audit.record({ actorUserId: user.id, action: 'BLOOD_DONOR_SAVE', resourceType: 'blood_donor', resourceId: d.id });
    return d;
  }

  // ───────── stock and directory ─────────

  /** Every blood bank and hospital with stock, by governorate; staff see which ones they can edit. */
  @Get('banks')
  async banks(@CurrentUser() user: AuthUser, @Query('governorate') governorate?: string) {
    const orgs = await this.prisma.organization.findMany({
      where: { status: 'VERIFIED', type: { in: ['BLOOD_BANK', 'HOSPITAL'] }, ...(governorate ? { governorate } : {}) },
      select: { id: true, nameAr: true, type: true, governorate: true, city: true, address: true, phone: true },
      orderBy: [{ type: 'asc' }, { governorate: 'asc' }],
      take: 200,
    });
    const stock = await this.prisma.bloodInventory.findMany({ where: { orgId: { in: orgs.map((o) => o.id) } } });
    const mine = await this.staffOrgIds(user.id);
    return orgs
      .map((o) => {
        const s = Object.fromEntries(BLOOD_TYPES.map((t) => [t, stock.find((x) => x.orgId === o.id && x.bloodType === t)?.units ?? 0]));
        const tracked = stock.some((x) => x.orgId === o.id);
        return { ...o, stock: tracked ? s : null, low: tracked ? BLOOD_TYPES.filter((t) => s[t] < LOW_STOCK) : [], canManage: mine.includes(o.id) };
      })
      .filter((o) => o.type === 'BLOOD_BANK' || o.stock || o.canManage);
  }

  @Put('inventory/:orgId')
  async setStock(@CurrentUser() user: AuthUser, @Param('orgId', ParseUUIDPipe) orgId: string, @Body() dto: InventoryDto) {
    await this.access.requireOrgRole(user.id, orgId, [...STAFF_ROLES]);
    const org = await this.prisma.organization.findUniqueOrThrow({ where: { id: orgId } });
    if (!['HOSPITAL', 'BLOOD_BANK'].includes(org.type)) throw Err.bad('HOSPITAL_OR_BLOOD_BANK_ONLY');
    if (dto.units === undefined && dto.delta === undefined) throw Err.bad('UNITS_OR_DELTA_REQUIRED');
    const row = await this.prisma.$transaction(async (tx) => {
      const cur = await tx.bloodInventory.findUnique({ where: { orgId_bloodType: { orgId, bloodType: dto.bloodType } } });
      const units = Math.max(0, dto.units ?? (cur?.units ?? 0) + (dto.delta ?? 0));
      return tx.bloodInventory.upsert({ where: { orgId_bloodType: { orgId, bloodType: dto.bloodType } }, update: { units, updatedById: user.id }, create: { orgId, bloodType: dto.bloodType, units, updatedById: user.id } });
    });
    await this.audit.record({ actorUserId: user.id, action: 'BLOOD_STOCK', resourceType: 'blood_inventory', resourceId: `${orgId}:${dto.bloodType}`, orgId, meta: { units: row.units } });
    return { ...row, low: row.units < LOW_STOCK };
  }

  /** Hospitals and banks where the caller can launch calls or edit stock. */
  @Get('my-orgs')
  async myOrgs(@CurrentUser() user: AuthUser) {
    const ids = await this.staffOrgIds(user.id);
    return this.prisma.organization.findMany({ where: { id: { in: ids } }, select: { id: true, nameAr: true, type: true, governorate: true, city: true, status: true } });
  }

  // ───────── helpers ─────────

  private async alertDonors(r: { id: string; bloodType: string; units: number; urgency: BloodUrgency; governorate: string }, orgName: string) {
    const compatibleTypes = BLOOD_TYPES.filter((d) => canDonate(d, r.bloodType));
    const donors = await this.prisma.bloodDonor.findMany({
      where: { governorate: r.governorate, available: true, OR: [{ bloodType: { in: compatibleTypes } }, { notifyCompatibleOnly: false }] },
      select: { userId: true, lastDonationAt: true, sex: true, bloodType: true },
      take: 2000,
    });
    const targets = donors.filter((d) => isEligibleNow(d) && canDonate(d.bloodType, r.bloodType)).map((d) => d.userId);
    const label = r.urgency === 'CRITICAL' ? 'نداء استغاثة حرج' : r.urgency === 'URGENT' ? 'نداء تبرع طارئ' : 'طلب تبرع مجدول';
    await this.notifications.notifyMany(targets, 'BLOOD_CALL', `${label}: فصيلة ${r.bloodType}`, `${orgName} يحتاج ${r.units} وحدات. فصيلتك متوافقة — افتح «بنك الدم» إن كنت قادرًا على التبرع.`, { requestId: r.id });
    return targets.length;
  }

  private async ownRequest(user: AuthUser, id: string) {
    const r = await this.prisma.bloodRequest.findUnique({ where: { id } });
    if (!r) throw Err.notFound();
    if (!(await this.access.hasOrgRole(user.id, r.orgId, [...STAFF_ROLES]))) throw Err.notFound();
    return r;
  }

  private async staffOrgIds(userId: string) {
    const ms = await this.prisma.membership.findMany({ where: { userId, active: true, role: { in: [...STAFF_ROLES] }, org: { type: { in: ['HOSPITAL', 'BLOOD_BANK'] } } }, select: { orgId: true } });
    return [...new Set(ms.map((m) => m.orgId))];
  }

  private async orgNames(ids: string[]) {
    const orgs = await this.prisma.organization.findMany({ where: { id: { in: [...new Set(ids)] } }, select: { id: true, nameAr: true, city: true, address: true, type: true } });
    return new Map(orgs.map((o) => [o.id, o]));
  }

  private async closePledges(requestId: string, status: BloodRequestStatus) {
    if (status === 'CANCELLED') await this.prisma.bloodPledge.updateMany({ where: { requestId, status: 'PLEDGED' }, data: { status: 'CANCELLED' } });
  }

  private async expire() {
    await this.prisma.bloodRequest.updateMany({ where: { status: 'OPEN', expiresAt: { lt: new Date() } }, data: { status: 'EXPIRED', closedAt: new Date() } });
  }
}
