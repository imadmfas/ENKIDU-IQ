import { Body, Controller, Get, Param, ParseUUIDPipe, Put, Query } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Type } from 'class-transformer';
import { ArrayMaxSize, IsArray, IsEmail, IsIn, IsInt, IsOptional, IsString, IsUUID, Length, Max, MaxLength, Min, ValidateNested } from 'class-validator';
import { AccessService, CLINICIAN_ROLES } from '../access/access.service';
import { AuditService } from '../audit/audit.service';
import { AuthUser, CurrentUser, Err, pageParams, Public } from '../common/http';
import { GOVERNORATES, baghdadDayRange, fromBaghdad, isValidDateStr, normalizeIraqiMobile, toBaghdad } from '../common/iraq';
import { PrismaService } from '../common/prisma.service';
import { SubscriptionsService } from '../finance/subscriptions.service';

export const ACADEMIC_TITLES = ['PRACTITIONER', 'SPECIALIST', 'CONSULTANT'] as const;
export const CREDENTIAL_KINDS = ['SYNDICATE_ID', 'PRACTICE_LICENSE', 'BOARD_CERTIFICATE', 'NATIONAL_ID', 'OTHER'] as const;
class CredentialDocDto {
  @IsIn(CREDENTIAL_KINDS as unknown as string[]) kind: string;
  @IsUUID('4') fileId: string;
}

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
  @IsOptional() @IsArray() @ArrayMaxSize(10) @IsUUID('4', { each: true }) credentialFileIds?: string[];
  /** Typed documents; when given they replace credentialFileIds. */
  @IsOptional() @IsArray() @ArrayMaxSize(12) @ValidateNested({ each: true }) @Type(() => CredentialDocDto) credentialDocs?: CredentialDocDto[];
  @IsOptional() @IsIn(ACADEMIC_TITLES as unknown as string[]) academicTitle?: string;
  @IsOptional() @IsString() @MaxLength(20) whatsappPhone?: string;
  @IsOptional() @IsEmail() @MaxLength(120) email?: string;
  @IsOptional() @IsIn(['TIMED', 'QUEUE']) bookingMode?: 'TIMED' | 'QUEUE';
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

const CREDENTIAL_FIELDS = ['kind', 'specialty', 'licenseNumber', 'syndicateNumber', 'credentialFileIds', 'academicTitle'] as const;
/** The two documents every doctor must upload before review. */
const REQUIRED_DOCS = ['SYNDICATE_ID', 'PRACTICE_LICENSE'] as const;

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
  async upsertProfile(@CurrentUser() user: AuthUser, @Body() body: DoctorProfileDto) {
    const { email, credentialDocs, ...dto } = body;
    if (credentialDocs) {
      const missing = REQUIRED_DOCS.filter((k) => !credentialDocs.some((d) => d.kind === k));
      if (missing.length) throw Err.bad('CREDENTIAL_DOCS_MISSING', 'Syndicate ID and practice licence are required', { missing });
      dto.credentialFileIds = [...new Set(credentialDocs.map((d) => d.fileId))];
    }
    const fileIds = dto.credentialFileIds ?? [];
    if (!fileIds.length) throw Err.bad('CREDENTIAL_FILE_REQUIRED');
    const files = await this.prisma.fileObject.count({ where: { id: { in: fileIds }, ownerUserId: user.id } });
    if (files !== fileIds.length) throw Err.bad('CREDENTIAL_FILE_INVALID');
    if (dto.whatsappPhone) {
      const w = normalizeIraqiMobile(dto.whatsappPhone);
      if (!w) throw Err.bad('INVALID_WHATSAPP_NUMBER');
      dto.whatsappPhone = w;
    }
    const existing = await this.prisma.doctorProfile.findUnique({ where: { userId: user.id } });
    const credentialsChanged =
      !existing ||
      CREDENTIAL_FIELDS.some((f) => JSON.stringify((existing as unknown as Record<string, unknown>)[f] ?? null) !== JSON.stringify((dto as unknown as Record<string, unknown>)[f] ?? null));
    const data = {
      ...dto,
      credentialFileIds: fileIds,
      languages: dto.languages ?? ['ar'],
      ...(credentialDocs ? { credentialDocs: credentialDocs.map((d) => ({ kind: d.kind, fileId: d.fileId })) } : {}),
    };
    const profile = await this.prisma.doctorProfile.upsert({
      where: { userId: user.id },
      create: { ...data, userId: user.id },
      update: credentialsChanged ? { ...data, verificationStatus: 'PENDING', verifiedAt: null, verifiedById: null } : data,
    });
    if (email !== undefined) await this.prisma.user.update({ where: { id: user.id }, data: { email: email || null } });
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
    const slots = await computeSlots(this.prisma, userId, orgId, date, this.subs);
    const mode = (await this.prisma.doctorProfile.findUnique({ where: { userId }, select: { bookingMode: true } }))?.bookingMode ?? 'TIMED';
    if (mode !== 'QUEUE') return { date, orgId, mode, slots };
    // Queue clinics: one entry per working window; the patient gets the next turn and an estimated time.
    const { from, to } = baghdadDayRange(date);
    const booked = await this.prisma.appointment.count({ where: { doctorUserId: userId, status: { in: [...SLOT_HOLDING] }, startsAt: { gte: from, lt: to } } });
    const windows = await this.prisma.doctorAvailability.findMany({ where: { doctorUserId: userId, orgId, weekday: new Date(`${date}T12:00:00Z`).getUTCDay() }, orderBy: { startMinute: 'asc' } });
    const hhmm = (m: number) => `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`;
    const queue = windows
      .map((w) => {
        const inWindow = slots.filter((s) => { const [h, mi] = s.localTime.split(':').map(Number); const m = h * 60 + mi; return m >= w.startMinute && m < w.endMinute; });
        if (!inWindow.length) return null;
        return { ...inWindow[0], queue: true, window: `${hhmm(w.startMinute)}–${hhmm(w.endMinute)}`, estimatedTime: inWindow[0].localTime, remaining: inWindow.length, nextTurn: booked + 1 };
      })
      .filter((x) => x !== null);
    return { date, orgId, mode, slots: queue };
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
