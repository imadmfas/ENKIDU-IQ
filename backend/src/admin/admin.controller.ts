import { Body, Controller, Get, Param, ParseUUIDPipe, Post, Put, Query } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { PlatformRole, VerificationStatus } from '@prisma/client';
import { ArrayMaxSize, IsArray, IsEnum, IsIn, IsOptional, IsString, MaxLength } from 'class-validator';
import { AuditService } from '../audit/audit.service';
import { AuthUser, CurrentUser, Err, hasPlatformRole, pageParams, requirePlatformRole } from '../common/http';
import { normalizeIraqiMobile } from '../common/iraq';
import { PrismaService } from '../common/prisma.service';
import { SubscriptionsService } from '../finance/subscriptions.service';
import { NotificationService } from '../notifications/notifications';

class DecisionDto {
  @IsIn(['VERIFIED', 'REJECTED', 'SUSPENDED']) decision: VerificationStatus;
  @IsOptional() @IsString() @MaxLength(500) note?: string;
}
class RolesDto {
  @IsArray() @ArrayMaxSize(6) @IsEnum(PlatformRole, { each: true }) roles: PlatformRole[];
}

const VERIFIERS: PlatformRole[] = ['PLATFORM_OWNER', 'SUPER_ADMIN'];

/**
 * Platform administration. Note what is absent: no endpoint here returns clinical
 * records, notes, prescriptions or messages. Administrative power ≠ clinical access.
 */
@ApiTags('admin')
@Controller('admin')
export class AdminController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly notifications: NotificationService,
    private readonly subs: SubscriptionsService,
  ) {}

  @Get('me')
  async me(@CurrentUser() user: AuthUser) {
    const partner = await this.prisma.partner.findUnique({ where: { userId: user.id } });
    return { platformRoles: user.platformRoles, partner };
  }

  @Get('doctors')
  async doctors(@CurrentUser() user: AuthUser, @Query('status') status = 'PENDING') {
    requirePlatformRole(user, ...VERIFIERS, 'SUPPORT');
    return this.prisma.doctorProfile.findMany({
      where: { verificationStatus: status as VerificationStatus },
      include: { user: { select: { fullNameAr: true, phone: true, createdAt: true } } },
      orderBy: { createdAt: 'asc' },
      take: 200,
    });
  }

  @Post('doctors/:userId/verify')
  async verifyDoctor(@CurrentUser() user: AuthUser, @Param('userId', ParseUUIDPipe) userId: string, @Body() dto: DecisionDto) {
    requirePlatformRole(user, ...VERIFIERS);
    if (userId === user.id) throw Err.forbidden('CANNOT_VERIFY_SELF');
    await this.prisma.$transaction(async (tx) => {
      const p = await tx.doctorProfile.findUnique({ where: { userId } });
      if (!p) throw Err.notFound();
      await tx.doctorProfile.update({
        where: { userId },
        data: { verificationStatus: dto.decision, verificationNote: dto.note, verifiedById: user.id, verifiedAt: new Date() },
      });
      if (dto.decision === 'VERIFIED') await this.subs.ensureTrial(userId, tx);
      await this.audit.record({ actorUserId: user.id, action: `DOCTOR_${dto.decision}`, resourceType: 'doctor_profile', resourceId: userId, meta: { note: dto.note?.slice(0, 200) ?? null } }, tx);
    });
    const msg = dto.decision === 'VERIFIED' ? 'تم توثيق حسابك المهني، وبدأت فترتك المجانية' : 'تحتاج بيانات اعتمادك إلى مراجعة، اطّلع على الملاحظة';
    await this.notifications.notify(userId, 'DOCTOR_VERIFICATION', 'توثيق الحساب المهني', msg, { decision: dto.decision });
    return { ok: true };
  }

  @Get('orgs')
  orgs(@CurrentUser() user: AuthUser, @Query('status') status = 'PENDING') {
    requirePlatformRole(user, ...VERIFIERS, 'SUPPORT');
    return this.prisma.organization.findMany({ where: { status: status as VerificationStatus }, orderBy: { createdAt: 'asc' }, take: 200 });
  }

  @Post('orgs/:id/verify')
  async verifyOrg(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: DecisionDto) {
    requirePlatformRole(user, ...VERIFIERS);
    const org = await this.prisma.organization.update({ where: { id }, data: { status: dto.decision, verifiedAt: dto.decision === 'VERIFIED' ? new Date() : null } }).catch(() => null);
    if (!org) throw Err.notFound();
    await this.audit.record({ actorUserId: user.id, action: `ORG_${dto.decision}`, resourceType: 'organization', resourceId: id, orgId: id });
    await this.notifications.notify(org.createdById, 'ORG_VERIFICATION', 'توثيق المنشأة', dto.decision === 'VERIFIED' ? 'تم توثيق منشأتك' : 'تحتاج بيانات منشأتك إلى مراجعة', { orgId: id });
    return org;
  }

  @Get('users')
  async users(@CurrentUser() user: AuthUser, @Query('phone') phone?: string) {
    requirePlatformRole(user, ...VERIFIERS, 'SUPPORT', 'TECH_ADMIN');
    const p = phone ? normalizeIraqiMobile(phone) : null;
    if (!p) throw Err.bad('PHONE_QUERY_REQUIRED', 'Search by exact phone number only (no bulk listing)');
    return this.prisma.user.findMany({ where: { phone: p }, select: { id: true, fullNameAr: true, phone: true, status: true, platformRoles: true, createdAt: true } });
  }

  /** Partners' platform roles can only change through two-partner governance. */
  @Put('users/:id/roles')
  async setRoles(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: RolesDto) {
    requirePlatformRole(user, 'PLATFORM_OWNER', 'SUPER_ADMIN');
    if (await this.prisma.partner.findUnique({ where: { userId: id } })) throw Err.forbidden('PARTNER_RIGHTS_REQUIRE_GOVERNANCE');
    if (dto.roles.includes('PLATFORM_OWNER') && !hasPlatformRole(user, 'PLATFORM_OWNER')) throw Err.forbidden('OWNER_REQUIRED');
    const updated = await this.prisma.user.update({ where: { id }, data: { platformRoles: [...new Set(dto.roles)] }, select: { id: true, platformRoles: true } });
    await this.audit.record({ actorUserId: user.id, action: 'USER_ROLES_SET', resourceType: 'user', resourceId: id, meta: { roles: dto.roles } });
    return updated;
  }

  @Post('users/:id/suspend')
  async suspend(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    requirePlatformRole(user, 'PLATFORM_OWNER', 'SUPER_ADMIN');
    if (await this.prisma.partner.findUnique({ where: { userId: id } })) throw Err.forbidden('PARTNER_RIGHTS_REQUIRE_GOVERNANCE');
    await this.prisma.$transaction([
      this.prisma.user.update({ where: { id }, data: { status: 'SUSPENDED' } }),
      this.prisma.session.updateMany({ where: { userId: id, revokedAt: null }, data: { revokedAt: new Date() } }),
    ]);
    await this.audit.record({ actorUserId: user.id, action: 'USER_SUSPEND', resourceType: 'user', resourceId: id });
    return { ok: true };
  }

  /**
   * Lost phone *and* SIM: after verifying the doctor's identity in person or by video call,
   * the platform signs out every device on the account without suspending it.
   */
  @Post('users/:id/revoke-sessions')
  async revokeAll(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    requirePlatformRole(user, 'PLATFORM_OWNER', 'SUPER_ADMIN');
    const res = await this.prisma.session.updateMany({ where: { userId: id, revokedAt: null }, data: { revokedAt: new Date() } });
    await this.audit.record({ actorUserId: user.id, action: 'USER_SESSIONS_REVOKE', resourceType: 'user', resourceId: id, meta: { count: res.count } });
    return { revoked: res.count };
  }

  /** Audit metadata (who/what/when) for auditors — never the clinical content itself. */
  @Get('audit')
  async auditLog(@CurrentUser() user: AuthUser, @Query() q: { actorUserId?: string; patientId?: string; action?: string; page?: string }) {
    requirePlatformRole(user, 'AUDITOR', 'PLATFORM_OWNER');
    const { skip, take } = pageParams({ page: q.page, pageSize: 100 });
    const rows = await this.prisma.auditEvent.findMany({
      where: { actorUserId: q.actorUserId, patientId: q.patientId, action: q.action },
      orderBy: { id: 'desc' },
      skip,
      take,
    });
    await this.audit.record({ actorUserId: user.id, action: 'AUDIT_READ', resourceType: 'audit', meta: { filter: { actor: q.actorUserId ?? null, patient: q.patientId ?? null, action: q.action ?? null } } });
    return rows.map((r) => ({ ...r, id: r.id.toString() }));
  }

  @Get('audit/verify')
  verifyAudit(@CurrentUser() user: AuthUser) {
    requirePlatformRole(user, 'AUDITOR', 'PLATFORM_OWNER', 'TECH_ADMIN');
    return this.audit.verifyChain();
  }

  @Get('emergency-access')
  async emergencies(@CurrentUser() user: AuthUser) {
    requirePlatformRole(user, 'AUDITOR', 'PLATFORM_OWNER');
    const rows = await this.prisma.auditEvent.findMany({ where: { action: 'EMERGENCY_ACCESS' }, orderBy: { id: 'desc' }, take: 200 });
    return rows.map((r) => ({ ...r, id: r.id.toString() }));
  }

  /** Aggregate counts only. */
  @Get('stats')
  async stats(@CurrentUser() user: AuthUser) {
    requirePlatformRole(user, 'PLATFORM_OWNER', 'SUPER_ADMIN', 'FINANCE_ADMIN', 'TECH_ADMIN', 'AUDITOR');
    const monthStart = new Date();
    monthStart.setUTCDate(1);
    monthStart.setUTCHours(0, 0, 0, 0);
    const [users, patients, doctorsVerified, doctorsPending, orgs, apptsMonth, rxMonth] = await Promise.all([
      this.prisma.user.count(),
      this.prisma.patient.count(),
      this.prisma.doctorProfile.count({ where: { verificationStatus: 'VERIFIED' } }),
      this.prisma.doctorProfile.count({ where: { verificationStatus: 'PENDING' } }),
      this.prisma.organization.groupBy({ by: ['type', 'status'], _count: true }),
      this.prisma.appointment.count({ where: { createdAt: { gte: monthStart } } }),
      this.prisma.prescription.count({ where: { createdAt: { gte: monthStart } } }),
    ]);
    return { users, patients, doctorsVerified, doctorsPending, orgs: orgs.map((o) => ({ type: o.type, status: o.status, count: o._count })), appointmentsThisMonth: apptsMonth, prescriptionsThisMonth: rxMonth };
  }
}
