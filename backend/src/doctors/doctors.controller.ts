import { Body, Controller, Get, Param, ParseUUIDPipe, Put, Query } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Type } from 'class-transformer';
import { ArrayMaxSize, IsArray, IsIn, IsInt, IsOptional, IsString, IsUUID, Length, Max, MaxLength, Min, ValidateNested } from 'class-validator';
import { AccessService, CLINICIAN_ROLES } from '../access/access.service';
import { AuditService } from '../audit/audit.service';
import { AuthUser, CurrentUser, Err, pageParams, Public } from '../common/http';
import { GOVERNORATES, baghdadDayRange, fromBaghdad, isValidDateStr, toBaghdad } from '../common/iraq';
import { PrismaService } from '../common/prisma.service';
import { SubscriptionsService } from '../finance/subscriptions.service';

class DoctorProfileDto {
  @IsIn(['DOCTOR', 'DENTIST']) kind: 'DOCTOR' | 'DENTIST';
  @IsString() @Length(2, 100) specialty: string;
  @IsOptional() @IsString() @MaxLength(100) subspecialty?: string;
  @IsOptional() @IsString() @MaxLength(1000) qualifications?: string;
  @IsString() @Length(2, 60) licenseNumber: string;
  @IsOptional() @IsString() @MaxLength(60) syndicateNumber?: string;
  @IsOptional() @IsInt() @Min(0) @Max(70) yearsExperience?: number;
  @IsOptional() @IsInt() @Min(0) @Max(10_000_000) consultationFeeIqd?: number;
  @IsOptional() @IsArray() @ArrayMaxSize(6) @IsString({ each: true }) languages?: string[];
  @IsOptional() @IsString() @MaxLength(2000) bio?: string;
  @IsIn(GOVERNORATES as unknown as string[]) governorate: string;
  @IsArray() @ArrayMaxSize(10) @IsUUID('4', { each: true }) credentialFileIds: string[];
}

class AvailabilityItem {
  @IsInt() @Min(0) @Max(6) weekday: number;
  @IsInt() @Min(0) @Max(1439) startMinute: number;
  @IsInt() @Min(1) @Max(1440) endMinute: number;
  @IsInt() @Min(5) @Max(240) slotMinutes: number;
}
class AvailabilityDto {
  @IsUUID() orgId: string;
  @IsArray() @ArrayMaxSize(50) @ValidateNested({ each: true }) @Type(() => AvailabilityItem) items: AvailabilityItem[];
}

const CREDENTIAL_FIELDS = ['kind', 'specialty', 'licenseNumber', 'syndicateNumber', 'credentialFileIds'] as const;

@ApiTags('doctors')
@Controller()
export class DoctorsController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly access: AccessService,
    private readonly audit: AuditService,
    private readonly subs: SubscriptionsService,
  ) {}

  @Get('doctors/me/profile')
  async myProfile(@CurrentUser() user: AuthUser) {
    return (await this.prisma.doctorProfile.findUnique({ where: { userId: user.id } })) ?? null;
  }

  /** Changing credential fields after verification sends the profile back for review. */
  @Put('doctors/me/profile')
  async upsertProfile(@CurrentUser() user: AuthUser, @Body() dto: DoctorProfileDto) {
    const files = await this.prisma.fileObject.count({ where: { id: { in: dto.credentialFileIds }, ownerUserId: user.id } });
    if (files !== dto.credentialFileIds.length) throw Err.bad('CREDENTIAL_FILE_INVALID');
    const existing = await this.prisma.doctorProfile.findUnique({ where: { userId: user.id } });
    const credentialsChanged =
      !existing ||
      CREDENTIAL_FIELDS.some((f) => JSON.stringify((existing as unknown as Record<string, unknown>)[f] ?? null) !== JSON.stringify((dto as unknown as Record<string, unknown>)[f] ?? null));
    const data = { ...dto, languages: dto.languages ?? ['ar'] };
    const profile = await this.prisma.doctorProfile.upsert({
      where: { userId: user.id },
      create: { ...data, userId: user.id },
      update: credentialsChanged ? { ...data, verificationStatus: 'PENDING', verifiedAt: null, verifiedById: null } : data,
    });
    await this.audit.record({ actorUserId: user.id, action: 'DOCTOR_PROFILE_UPSERT', resourceType: 'doctor_profile', resourceId: user.id, meta: { credentialsChanged } });
    return profile;
  }

  @Put('doctors/me/availability')
  async setAvailability(@CurrentUser() user: AuthUser, @Body() dto: AvailabilityDto) {
    await this.access.requireVerifiedClinician(user.id);
    await this.access.requireOrgRole(user.id, dto.orgId, CLINICIAN_ROLES, { orgTypes: ['CLINIC', 'HOSPITAL', 'RADIOLOGY'] });
    for (const it of dto.items) {
      if (it.endMinute <= it.startMinute || it.endMinute - it.startMinute < it.slotMinutes) throw Err.bad('AVAILABILITY_INVALID_WINDOW');
    }
    await this.prisma.$transaction([
      this.prisma.doctorAvailability.deleteMany({ where: { doctorUserId: user.id, orgId: dto.orgId } }),
      this.prisma.doctorAvailability.createMany({ data: dto.items.map((i) => ({ ...i, doctorUserId: user.id, orgId: dto.orgId })) }),
    ]);
    return this.prisma.doctorAvailability.findMany({ where: { doctorUserId: user.id }, orderBy: [{ weekday: 'asc' }, { startMinute: 'asc' }] });
  }

  @Get('doctors/me/availability')
  availability(@CurrentUser() user: AuthUser) {
    return this.prisma.doctorAvailability.findMany({ where: { doctorUserId: user.id }, orderBy: [{ weekday: 'asc' }, { startMinute: 'asc' }] });
  }

  // ───────────────────────── Public discovery ─────────────────────────

  @Public()
  @Get('public/doctors')
  async discover(@Query() q: { specialty?: string; governorate?: string; q?: string; page?: string; pageSize?: string }) {
    const { skip, take, page } = pageParams(q);
    const where = {
      verificationStatus: 'VERIFIED' as const,
      ...(q.specialty ? { specialty: { contains: q.specialty, mode: 'insensitive' as const } } : {}),
      ...(q.governorate ? { governorate: q.governorate } : {}),
      ...(q.q ? { user: { fullNameAr: { contains: q.q, mode: 'insensitive' as const } } } : {}),
    };
    const [rows, total] = await Promise.all([
      this.prisma.doctorProfile.findMany({ where, skip, take, include: { user: { select: { fullNameAr: true, fullNameEn: true } } }, orderBy: { createdAt: 'asc' } }),
      this.prisma.doctorProfile.count({ where }),
    ]);
    return { items: rows.map(publicDoctor), total, page };
  }

  @Public()
  @Get('public/doctors/:userId')
  async doctor(@Param('userId', ParseUUIDPipe) userId: string) {
    const p = await this.prisma.doctorProfile.findFirst({
      where: { userId, verificationStatus: 'VERIFIED' },
      include: { user: { select: { fullNameAr: true, fullNameEn: true } } },
    });
    if (!p) throw Err.notFound();
    const locations = await this.prisma.membership.findMany({
      where: { userId, active: true, role: { in: CLINICIAN_ROLES }, org: { status: 'VERIFIED' } },
      select: { org: { select: { id: true, nameAr: true, nameEn: true, type: true, governorate: true, city: true, address: true, phone: true } } },
    });
    const schedule = await this.prisma.doctorAvailability.findMany({ where: { doctorUserId: userId }, orderBy: [{ weekday: 'asc' }, { startMinute: 'asc' }] });
    return { ...publicDoctor(p), qualifications: p.qualifications, bio: p.bio, locations: locations.map((l) => l.org), schedule };
  }

  /** Free slots for a Baghdad calendar day, excluding booked or past times. */
  @Public()
  @Get('public/doctors/:userId/slots')
  async slots(@Param('userId', ParseUUIDPipe) userId: string, @Query('orgId', ParseUUIDPipe) orgId: string, @Query('date') date: string) {
    if (!isValidDateStr(date)) throw Err.bad('INVALID_DATE');
    return { date, orgId, slots: await computeSlots(this.prisma, userId, orgId, date, this.subs) };
  }
}

/** Statuses that occupy a time slot (mirrors the DB exclusion constraint). */
export const SLOT_HOLDING = ['REQUESTED', 'BOOKED', 'CHECKED_IN', 'IN_EXAM', 'COMPLETED'] as const;

export async function computeSlots(prisma: PrismaService, doctorUserId: string, orgId: string, date: string, subs: SubscriptionsService) {
  const profile = await prisma.doctorProfile.findFirst({ where: { userId: doctorUserId, verificationStatus: 'VERIFIED' } });
  if (!profile || !(await subs.canAcceptBookings(doctorUserId))) return [];
  // Clinic holidays / closures offer no slots.
  const closed = await prisma.clinicClosure.findFirst({ where: { doctorUserId, fromDate: { lte: new Date(date) }, toDate: { gte: new Date(date) } } });
  if (closed) return [];
  const weekday = new Date(`${date}T12:00:00Z`).getUTCDay();
  const windows = await prisma.doctorAvailability.findMany({ where: { doctorUserId, orgId, weekday, org: { status: 'VERIFIED' } } });
  const { from, to } = baghdadDayRange(date);
  const taken = await prisma.appointment.findMany({
    where: { doctorUserId, status: { in: [...SLOT_HOLDING] }, startsAt: { lt: to }, endsAt: { gt: from } },
    select: { startsAt: true, endsAt: true },
  });
  const now = Date.now();
  const out: { startsAt: string; endsAt: string; localTime: string }[] = [];
  for (const w of windows) {
    for (let m = w.startMinute; m + w.slotMinutes <= w.endMinute; m += w.slotMinutes) {
      const s = fromBaghdad(date, m);
      const e = fromBaghdad(date, m + w.slotMinutes);
      if (s.getTime() <= now) continue;
      if (taken.some((t) => t.startsAt < e && t.endsAt > s)) continue;
      out.push({ startsAt: s.toISOString(), endsAt: e.toISOString(), localTime: toBaghdad(s).hhmm });
    }
  }
  return out.sort((a, b) => a.startsAt.localeCompare(b.startsAt));
}

function publicDoctor(p: { userId: string; kind: string; specialty: string; subspecialty: string | null; governorate: string; consultationFeeIqd: number | null; yearsExperience: number | null; languages: string[]; user: { fullNameAr: string; fullNameEn: string | null } }) {
  return {
    userId: p.userId,
    fullNameAr: p.user.fullNameAr,
    fullNameEn: p.user.fullNameEn,
    kind: p.kind,
    specialty: p.specialty,
    subspecialty: p.subspecialty,
    governorate: p.governorate,
    consultationFeeIqd: p.consultationFeeIqd,
    yearsExperience: p.yearsExperience,
    languages: p.languages,
  };
}
