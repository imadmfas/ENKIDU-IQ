import { Body, Controller, Get, Param, ParseUUIDPipe, Post, Put, Query } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Type } from 'class-transformer';
import { ArrayMaxSize, IsArray, IsBoolean, IsIn, IsInt, IsLatitude, IsLongitude, IsOptional, IsString, IsUUID, Length, Max, MaxLength, Min, ValidateNested } from 'class-validator';
import { AuditService } from '../audit/audit.service';
import { AuthUser, CurrentUser, Err, pageParams, Public } from '../common/http';
import { normalizeIraqiMobile } from '../common/iraq';
import { PrismaService, isUniqueViolation } from '../common/prisma.service';

export const CLINIC_CATEGORIES = ['GENERAL', 'DENTAL', 'NURSING', 'COSMETIC', 'LASER', 'HAIR_TRANSPLANT', 'SKIN_CARE', 'PHYSIO', 'MEDICAL_SUPPLY', 'BABY_STORE', 'OTHER'] as const;
export const AUDIENCES = ['ALL', 'MEN', 'WOMEN'] as const;

class ServiceDto {
  @IsString() @Length(2, 120) name: string;
  @IsOptional() @IsInt() @Min(0) @Max(100_000_000) priceIqd?: number;
  @IsOptional() @IsString() @MaxLength(200) note?: string;
}
class ProfileDto {
  @IsIn(CLINIC_CATEGORIES as unknown as string[]) category: string;
  @IsIn(AUDIENCES as unknown as string[]) audience: string;
  @IsOptional() @IsString() @MaxLength(1500) bio?: string;
  @IsOptional() @IsString() @MaxLength(300) hours?: string;
  @IsOptional() @IsString() @MaxLength(20) phone?: string;
  @IsOptional() @IsString() @MaxLength(20) whatsapp?: string;
  @IsOptional() @IsString() @MaxLength(300) address?: string;
  @IsOptional() @IsString() @MaxLength(200) landmark?: string;
  @IsOptional() @IsString() @MaxLength(500) mapUrl?: string;
  @IsOptional() @IsLatitude() latitude?: number;
  @IsOptional() @IsLongitude() longitude?: number;
  @IsArray() @ArrayMaxSize(60) @ValidateNested({ each: true }) @Type(() => ServiceDto) services: ServiceDto[];
  @IsBoolean() chatEnabled: boolean;
  @IsOptional() @IsUUID() chatContactUserId?: string;
}

const PUBLIC_SELECT = {
  id: true, type: true, nameAr: true, nameEn: true, governorate: true, city: true, address: true, phone: true,
  category: true, audience: true, bio: true, hours: true, whatsapp: true, mapUrl: true, latitude: true, longitude: true,
  services: true, chatEnabled: true, landmark: true,
} as const;

function mapsLink(o: { mapUrl: string | null; latitude: number | null; longitude: number | null }) {
  if (o.latitude != null && o.longitude != null) return `https://www.google.com/maps/search/?api=1&query=${o.latitude},${o.longitude}`;
  return o.mapUrl;
}
const publicView = <T extends { mapUrl: string | null; latitude: number | null; longitude: number | null }>(o: T) => ({ ...o, mapsLink: mapsLink(o) });

/**
 * Public clinic directory: nursing, cosmetic, laser, hair-transplant, skin-care and every
 * other verified clinic can publish an intro, services, hours, map location, phone/WhatsApp,
 * and open a chat with patients.
 */
@ApiTags('clinic directory')
@Controller()
export class ClinicDirectoryController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
  ) {}

  @Public()
  @Get('public/clinics')
  async directory(@Query() q: { category?: string; governorate?: string; audience?: string; q?: string; page?: string; pageSize?: string }) {
    const { skip, take, page } = pageParams(q);
    const where = {
      status: 'VERIFIED' as const,
      type: { in: ['CLINIC' as const, 'HOSPITAL' as const, 'MEDICAL_SUPPLY' as const, 'BABY_STORE' as const] },
      ...(q.category && (CLINIC_CATEGORIES as readonly string[]).includes(q.category) ? { category: q.category } : { category: { not: null } }),
      ...(q.governorate ? { governorate: q.governorate } : {}),
      ...(q.audience === 'MEN' || q.audience === 'WOMEN' ? { audience: { in: [q.audience, 'ALL'] } } : {}),
      ...(q.q ? { OR: [{ nameAr: { contains: q.q, mode: 'insensitive' as const } }, { nameEn: { contains: q.q, mode: 'insensitive' as const } }, { bio: { contains: q.q, mode: 'insensitive' as const } }] } : {}),
    };
    const [items, total] = await Promise.all([
      this.prisma.organization.findMany({ where, skip, take, orderBy: { nameAr: 'asc' }, select: PUBLIC_SELECT }),
      this.prisma.organization.count({ where }),
    ]);
    return { items: items.map(publicView), total, page };
  }

  @Public()
  @Get('public/clinics/:id')
  async clinic(@Param('id', ParseUUIDPipe) id: string) {
    const o = await this.prisma.organization.findFirst({ where: { id, status: 'VERIFIED' }, select: PUBLIC_SELECT });
    if (!o) throw Err.notFound();
    const doctors = await this.prisma.membership.findMany({
      where: { orgId: id, active: true, role: { in: ['DOCTOR', 'DENTIST'] }, user: { doctorProfile: { verificationStatus: 'VERIFIED' } } },
      select: { user: { select: { id: true, fullNameAr: true, doctorProfile: { select: { specialty: true, kind: true, consultationFeeIqd: true } } } } },
    });
    return {
      ...publicView(o),
      doctors: doctors.map((d) => ({ userId: d.user.id, fullNameAr: d.user.fullNameAr, specialty: d.user.doctorProfile?.specialty, kind: d.user.doctorProfile?.kind, consultationFeeIqd: d.user.doctorProfile?.consultationFeeIqd })),
    };
  }

  /** Open (or reuse) a chat thread between the user and the clinic's chat contact. */
  @Post('clinics/:id/chat')
  async chat(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    const o = await this.prisma.organization.findFirst({ where: { id, status: 'VERIFIED', chatEnabled: true } });
    if (!o) throw Err.forbidden('CLINIC_CHAT_UNAVAILABLE');
    const contact = o.chatContactUserId ?? o.createdById;
    if (contact === user.id) throw Err.bad('SELF_CONVERSATION');
    const pairKey = [user.id, contact].sort().join(':');
    const existing = await this.prisma.conversation.findUnique({ where: { pairKey } });
    if (existing) return { ...existing, contactUserId: contact, clinicName: o.nameAr };
    try {
      const c = await this.prisma.conversation.create({ data: { pairKey, participants: { create: [{ userId: user.id }, { userId: contact }] } } });
      return { ...c, contactUserId: contact, clinicName: o.nameAr };
    } catch (e) {
      if (isUniqueViolation(e)) return { ...(await this.prisma.conversation.findUniqueOrThrow({ where: { pairKey } })), contactUserId: contact, clinicName: o.nameAr };
      throw e;
    }
  }

  @Get('orgs/:id/profile')
  async getProfile(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    const org = await this.requireOwner(user.id, id);
    const members = await this.prisma.membership.findMany({ where: { orgId: id, active: true }, select: { role: true, user: { select: { id: true, fullNameAr: true } } } });
    return {
      ...publicView(await this.prisma.organization.findUniqueOrThrow({ where: { id }, select: { ...PUBLIC_SELECT, status: true, chatContactUserId: true } })),
      chatContactUserId: org.chatContactUserId ?? org.createdById,
      members: members.map((m) => ({ userId: m.user.id, fullNameAr: m.user.fullNameAr, role: m.role })),
    };
  }

  @Put('orgs/:id/profile')
  async putProfile(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: ProfileDto) {
    const org = await this.requireOwner(user.id, id);
    const phone = dto.phone ? normalizeIraqiMobile(dto.phone) ?? dto.phone.replace(/[^\d+]/g, '') : null;
    const whatsapp = dto.whatsapp ? normalizeIraqiMobile(dto.whatsapp) : null;
    if (dto.whatsapp && !whatsapp) throw Err.bad('INVALID_WHATSAPP_NUMBER');
    if (dto.mapUrl && !/^https:\/\//.test(dto.mapUrl)) throw Err.bad('INVALID_MAP_URL');
    if (dto.chatContactUserId) {
      const ok = await this.prisma.membership.count({ where: { orgId: id, userId: dto.chatContactUserId, active: true } });
      if (!ok) throw Err.bad('CHAT_CONTACT_NOT_MEMBER');
    }
    const updated = await this.prisma.organization.update({
      where: { id },
      data: {
        category: dto.category,
        audience: dto.audience,
        bio: dto.bio?.trim() || null,
        hours: dto.hours?.trim() || null,
        phone: phone ?? org.phone,
        whatsapp,
        address: dto.address?.trim() || org.address,
        landmark: dto.landmark?.trim() || null,
        mapUrl: dto.mapUrl || null,
        latitude: dto.latitude ?? null,
        longitude: dto.longitude ?? null,
        services: dto.services.map((s) => ({ name: s.name.trim(), priceIqd: s.priceIqd ?? null, note: s.note?.trim() || null })),
        chatEnabled: dto.chatEnabled,
        chatContactUserId: dto.chatContactUserId ?? org.chatContactUserId ?? org.createdById,
      },
      select: PUBLIC_SELECT,
    });
    await this.audit.record({ actorUserId: user.id, action: 'ORG_PROFILE_UPDATE', resourceType: 'organization', resourceId: id, orgId: id });
    return publicView(updated);
  }

  private async requireOwner(userId: string, orgId: string) {
    const m = await this.prisma.membership.findFirst({ where: { userId, orgId, role: 'ORG_OWNER', active: true }, include: { org: true } });
    if (!m) throw Err.forbidden('ORG_OWNER_REQUIRED');
    return m.org;
  }
}
