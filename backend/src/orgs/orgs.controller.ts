import { Body, Controller, Delete, Get, HttpCode, Param, ParseUUIDPipe, Post, Query } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { OrgRole, OrgType } from '@prisma/client';
import { IsEnum, IsIn, IsOptional, IsString, Length, MaxLength } from 'class-validator';
import { AuditService } from '../audit/audit.service';
import { AuthUser, CurrentUser, Err, pageParams, Public } from '../common/http';
import { GOVERNORATES, normalizeIraqiMobile } from '../common/iraq';
import { PrismaService } from '../common/prisma.service';
import { NotificationService } from '../notifications/notifications';

class CreateOrgDto {
  @IsEnum(OrgType) type: OrgType;
  @IsString() @Length(2, 150) nameAr: string;
  @IsOptional() @IsString() @MaxLength(150) nameEn?: string;
  @IsIn(GOVERNORATES as unknown as string[]) governorate: string;
  @IsString() @Length(2, 80) city: string;
  @IsOptional() @IsString() @MaxLength(300) address?: string;
  @IsOptional() @IsString() @MaxLength(20) phone?: string;
}

class AddMemberDto {
  @IsString() @MaxLength(20) phone: string;
  @IsEnum(OrgRole) role: OrgRole;
}

const ROLES_BY_TYPE: Record<OrgType, OrgRole[]> = {
  CLINIC: ['ORG_OWNER', 'DOCTOR', 'DENTIST', 'NURSE', 'RECEPTIONIST'],
  HOSPITAL: ['ORG_OWNER', 'DOCTOR', 'DENTIST', 'NURSE', 'RECEPTIONIST', 'PHARMACIST', 'LAB_MANAGER', 'LAB_TECH', 'RADIOLOGIST'],
  PHARMACY: ['ORG_OWNER', 'PHARMACIST'],
  LABORATORY: ['ORG_OWNER', 'LAB_MANAGER', 'LAB_TECH', 'RECEPTIONIST'],
  RADIOLOGY: ['ORG_OWNER', 'RADIOLOGIST', 'RECEPTIONIST', 'NURSE'],
  BLOOD_BANK: ['ORG_OWNER', 'DOCTOR', 'NURSE', 'LAB_MANAGER', 'LAB_TECH', 'RECEPTIONIST'],
  MEDICAL_SUPPLY: ['ORG_OWNER', 'RECEPTIONIST'], // receptionist = shop staff
  BABY_STORE: ['ORG_OWNER', 'RECEPTIONIST'],
};

@ApiTags('organizations')
@Controller()
export class OrgsController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
    private readonly notifications: NotificationService,
  ) {}

  @Post('orgs')
  async create(@CurrentUser() user: AuthUser, @Body() dto: CreateOrgDto) {
    const phone = dto.phone ? normalizeIraqiMobile(dto.phone) ?? dto.phone : undefined;
    const org = await this.prisma.$transaction(async (tx) => {
      const o = await tx.organization.create({ data: { ...dto, phone, createdById: user.id } });
      await tx.membership.create({ data: { orgId: o.id, userId: user.id, role: 'ORG_OWNER' } });
      return o;
    });
    await this.audit.record({ actorUserId: user.id, action: 'ORG_CREATE', resourceType: 'organization', resourceId: org.id, orgId: org.id });
    return org;
  }

  @Get('orgs/mine')
  async mine(@CurrentUser() user: AuthUser) {
    const ms = await this.prisma.membership.findMany({
      where: { userId: user.id, active: true },
      include: { org: true },
      orderBy: { createdAt: 'asc' },
    });
    return ms.map((m) => ({ membershipId: m.id, role: m.role, org: m.org }));
  }

  @Get('orgs/:id/members')
  async members(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    await this.requireOwner(user.id, id);
    const ms = await this.prisma.membership.findMany({
      where: { orgId: id, active: true },
      include: { user: { select: { id: true, fullNameAr: true, phone: true } } },
    });
    return ms.map((m) => ({ membershipId: m.id, role: m.role, user: m.user }));
  }

  /** The invited person must already have an Enkidu account (verified phone). */
  @Post('orgs/:id/members')
  async addMember(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: AddMemberDto) {
    const org = await this.requireOwner(user.id, id);
    if (!ROLES_BY_TYPE[org.type].includes(dto.role)) throw Err.bad('ROLE_NOT_ALLOWED_FOR_ORG_TYPE');
    const phone = normalizeIraqiMobile(dto.phone);
    const target = phone ? await this.prisma.user.findUnique({ where: { phone } }) : null;
    if (!target) throw Err.notFound('USER_NOT_REGISTERED', 'Ask the person to create an Enkidu account first');
    const m = await this.prisma.membership.upsert({
      where: { orgId_userId_role: { orgId: id, userId: target.id, role: dto.role } },
      update: { active: true },
      create: { orgId: id, userId: target.id, role: dto.role },
    });
    await this.audit.record({ actorUserId: user.id, action: 'ORG_MEMBER_ADD', resourceType: 'membership', resourceId: m.id, orgId: id, meta: { role: dto.role } });
    await this.notifications.notify(target.id, 'ORG_MEMBERSHIP', 'انضمام إلى منشأة', `أُضفت إلى ${org.nameAr}`, { orgId: id });
    return { membershipId: m.id, role: m.role, userId: target.id };
  }

  @Delete('orgs/:id/members/:membershipId')
  @HttpCode(204)
  async removeMember(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Param('membershipId', ParseUUIDPipe) mid: string) {
    await this.requireOwner(user.id, id);
    const m = await this.prisma.membership.findFirst({ where: { id: mid, orgId: id } });
    if (!m) throw Err.notFound();
    if (m.role === 'ORG_OWNER') {
      const owners = await this.prisma.membership.count({ where: { orgId: id, role: 'ORG_OWNER', active: true } });
      if (owners <= 1) throw Err.conflict('LAST_OWNER', 'An organisation must keep at least one owner');
    }
    await this.prisma.membership.update({ where: { id: mid }, data: { active: false } });
    await this.audit.record({ actorUserId: user.id, action: 'ORG_MEMBER_REMOVE', resourceType: 'membership', resourceId: mid, orgId: id });
  }

  // ───────────── Public discovery (verified organisations only) ─────────────

  @Public()
  @Get('public/orgs')
  async discover(@Query() q: { type?: OrgType; governorate?: string; q?: string; page?: string; pageSize?: string }) {
    const { skip, take, page } = pageParams(q);
    const where = {
      status: 'VERIFIED' as const,
      ...(q.type && Object.values(OrgType).includes(q.type) ? { type: q.type } : {}),
      ...(q.governorate ? { governorate: q.governorate } : {}),
      ...(q.q ? { OR: [{ nameAr: { contains: q.q, mode: 'insensitive' as const } }, { nameEn: { contains: q.q, mode: 'insensitive' as const } }] } : {}),
    };
    const [items, total] = await Promise.all([
      this.prisma.organization.findMany({
        where,
        skip,
        take,
        orderBy: { nameAr: 'asc' },
        select: { id: true, type: true, nameAr: true, nameEn: true, governorate: true, city: true, address: true, phone: true },
      }),
      this.prisma.organization.count({ where }),
    ]);
    return { items, total, page };
  }

  private async requireOwner(userId: string, orgId: string) {
    const m = await this.prisma.membership.findFirst({
      where: { userId, orgId, role: 'ORG_OWNER', active: true },
      include: { org: true },
    });
    if (!m) throw Err.forbidden('ORG_OWNER_REQUIRED');
    return m.org;
  }
}
