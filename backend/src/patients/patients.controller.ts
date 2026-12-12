import { Body, Controller, Delete, Get, HttpCode, Param, ParseUUIDPipe, Patch, Post, Query } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { AllergySeverity, Sex } from '@prisma/client';
import { ValidateIf, ArrayMaxSize, IsArray, IsDateString, IsEnum, IsIn, IsInt, IsOptional, IsString, IsUUID, Length, Matches, Max, MaxLength, Min } from 'class-validator';
import { CLINICIAN_ROLES, AccessService } from '../access/access.service';
import { AuditService } from '../audit/audit.service';
import { CryptoService } from '../common/crypto.service';
import { AuthUser, ClientIp, CurrentUser, Err, pageParams } from '../common/http';
import { GOVERNORATES, normalizeIraqiMobile } from '../common/iraq';
import { PrismaService, isUniqueViolation } from '../common/prisma.service';
import { NotificationService } from '../notifications/notifications';

const BLOOD_TYPES = ['A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-'];

class PatientDemographicsDto {
  @IsString() @Length(2, 60) firstNameAr: string;
  @IsString() @Length(2, 60) lastNameAr: string;
  @IsOptional() @IsString() @MaxLength(60) firstNameEn?: string;
  @IsOptional() @IsString() @MaxLength(60) lastNameEn?: string;
  @IsEnum(Sex) sex: Sex;
  /** Exact date of birth, or ageYears when only the age is known. */
  @ValidateIf((o) => o.ageYears === undefined || o.ageYears === null) @IsDateString() birthDate?: string;
  @IsOptional() @IsInt() @Min(0) @Max(120) ageYears?: number;
  @IsOptional() @IsIn(GOVERNORATES as unknown as string[]) governorate?: string;
  @IsOptional() @IsIn(BLOOD_TYPES) bloodType?: string;
  @IsOptional() @IsString() @MaxLength(100) emergencyContactName?: string;
  @IsOptional() @IsString() @MaxLength(20) emergencyContactPhone?: string;
}

class DependentDto extends PatientDemographicsDto {
  @IsOptional() @IsString() @Length(2, 60) relationship?: string;
}

class StaffRegisterPatientDto extends PatientDemographicsDto {
  @IsUUID() orgId: string;
  @IsOptional() @IsString() @MaxLength(20) phone?: string;
}

class UpdateSelfDto {
  @IsOptional() @IsIn(GOVERNORATES as unknown as string[]) governorate?: string;
  @IsOptional() @IsIn(BLOOD_TYPES) bloodType?: string;
  @IsOptional() @IsString() @MaxLength(100) emergencyContactName?: string;
  @IsOptional() @IsString() @MaxLength(20) emergencyContactPhone?: string;
  @IsOptional() @IsString() @MaxLength(60) firstNameEn?: string;
  @IsOptional() @IsString() @MaxLength(60) lastNameEn?: string;
}

class AllergyDto {
  @IsString() @Length(2, 120) substance: string;
  @IsOptional() @IsString() @MaxLength(300) reaction?: string;
  @IsOptional() @IsEnum(AllergySeverity) severity?: AllergySeverity;
}

class ConditionDto {
  @IsString() @Length(2, 200) name: string;
  @IsOptional() @Matches(/^[A-Z][0-9]{2}(\.[0-9A-Z]{1,4})?$/) icd10?: string;
  @IsOptional() chronic?: boolean;
}

class ShareTokenDto {
  @IsInt() @Min(1) @Max(72) grantHours: number;
}
class RedeemDto {
  @IsString() @Length(20, 100) token: string;
  @IsOptional() @IsUUID() orgId?: string;
}
class EmergencyDto {
  @IsString() @Length(20, 1000) justification: string;
}
class CaregiverDto {
  @IsString() @MaxLength(20) phone: string;
  @IsString() @Length(2, 60) relationship: string;
}
class ReminderDto {
  @IsString() @Length(2, 120) label: string;
  @IsArray() @ArrayMaxSize(8) @Matches(/^([01]\d|2[0-3]):[0-5]\d$/, { each: true }) times: string[];
  @IsDateString() startDate: string;
  @IsOptional() @IsDateString() endDate?: string;
}

const SHARE_TOKEN_TTL_MS = 10 * 60_000;
const REGISTRATION_GRANT_HOURS = 24 * 30;
const EMERGENCY_GRANT_HOURS = 2;

@ApiTags('patients')
@Controller('patients')
export class PatientsController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly access: AccessService,
    private readonly audit: AuditService,
    private readonly crypto: CryptoService,
    private readonly notifications: NotificationService,
  ) {}

  // ─────────────────────────── Self-service ───────────────────────────

  /**
   * Creates the caller's own patient record. If a clinic already registered a record
   * with this (OTP-verified) phone number, that record is claimed instead of duplicated.
   */
  @Post('me')
  async createSelf(@CurrentUser() user: AuthUser, @Body() dto: PatientDemographicsDto) {
    if (await this.access.myPatientId(user.id)) throw Err.conflict('PATIENT_EXISTS');
    const me = await this.prisma.user.findUniqueOrThrow({ where: { id: user.id } });
    const unclaimed = await this.prisma.patient.findFirst({ where: { phone: me.phone, userId: null, mergedIntoId: null } });
    if (unclaimed) {
      const p = await this.prisma.patient.update({ where: { id: unclaimed.id }, data: { userId: user.id } });
      await this.audit.record({ actorUserId: user.id, action: 'PATIENT_CLAIM', resourceType: 'patient', resourceId: p.id, patientId: p.id });
      return { ...p, claimedExisting: true };
    }
    const p = await this.createWithUniqueId({ ...pickDemographics(dto), ...resolveBirth(dto), phone: me.phone, userId: user.id, createdById: user.id });
    await this.audit.record({ actorUserId: user.id, action: 'PATIENT_CREATE_SELF', resourceType: 'patient', resourceId: p.id, patientId: p.id });
    return p;
  }

  @Get('me')
  async me(@CurrentUser() user: AuthUser) {
    const p = await this.prisma.patient.findUnique({
      where: { userId: user.id },
      include: { allergies: { where: { retractedAt: null } }, conditions: { where: { retractedAt: null } } },
    });
    if (!p) throw Err.notFound('PATIENT_PROFILE_MISSING');
    return p;
  }

  @Patch('me')
  async updateMe(@CurrentUser() user: AuthUser, @Body() dto: UpdateSelfDto) {
    const id = await this.access.myPatientId(user.id);
    if (!id) throw Err.notFound('PATIENT_PROFILE_MISSING');
    const data = { ...dto, emergencyContactPhone: dto.emergencyContactPhone ? normalizeIraqiMobile(dto.emergencyContactPhone) ?? dto.emergencyContactPhone : undefined };
    return this.prisma.patient.update({ where: { id }, data });
  }

  /** People the caller cares for (children, elderly parents …). */
  @Get('me/dependents')
  async dependents(@CurrentUser() user: AuthUser) {
    const rows = await this.prisma.patientCaregiver.findMany({
      where: { caregiverUserId: user.id, revokedAt: null },
      include: { patient: { select: { id: true, enkiduId: true, firstNameAr: true, lastNameAr: true, birthDate: true, sex: true } } },
    });
    return rows.map((r) => ({ relationship: r.relationship, ...r.patient }));
  }

  @Post(':id/caregivers')
  async addCaregiver(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: CaregiverDto) {
    if ((await this.access.chartRelation(user.id, id)) !== 'SELF') throw Err.notFound('PATIENT_NOT_FOUND');
    const phone = normalizeIraqiMobile(dto.phone);
    const cg = phone ? await this.prisma.user.findUnique({ where: { phone } }) : null;
    if (!cg || cg.id === user.id) throw Err.notFound('USER_NOT_REGISTERED');
    const row = await this.prisma.patientCaregiver.upsert({
      where: { patientId_caregiverUserId: { patientId: id, caregiverUserId: cg.id } },
      update: { revokedAt: null, relationship: dto.relationship },
      create: { patientId: id, caregiverUserId: cg.id, relationship: dto.relationship },
    });
    await this.audit.record({ actorUserId: user.id, action: 'CAREGIVER_ADD', resourceType: 'caregiver', resourceId: row.id, patientId: id });
    return row;
  }

  /** A caregiver can register a dependent (e.g. a child) who has no phone of their own. */
  @Post('me/dependents')
  async addDependent(@CurrentUser() user: AuthUser, @Body() dto: DependentDto) {
    const p = await this.createWithUniqueId({ ...pickDemographics(dto), ...resolveBirth(dto), createdById: user.id });
    await this.prisma.patientCaregiver.create({ data: { patientId: p.id, caregiverUserId: user.id, relationship: (dto.relationship ?? 'ولي أمر').slice(0, 60) } });
    await this.audit.record({ actorUserId: user.id, action: 'DEPENDENT_CREATE', resourceType: 'patient', resourceId: p.id, patientId: p.id });
    return p;
  }

  @Get(':id/caregivers')
  async caregivers(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    await this.access.requirePatientOrCaregiver(user, id);
    const rows = await this.prisma.patientCaregiver.findMany({ where: { patientId: id, revokedAt: null } });
    const users = await this.prisma.user.findMany({ where: { id: { in: rows.map((r) => r.caregiverUserId) } }, select: { id: true, fullNameAr: true } });
    return rows.map((r) => ({ id: r.id, relationship: r.relationship, caregiver: users.find((u) => u.id === r.caregiverUserId) }));
  }

  @Delete(':id/caregivers/:cgId')
  @HttpCode(204)
  async removeCaregiver(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Param('cgId', ParseUUIDPipe) cgId: string) {
    if ((await this.access.chartRelation(user.id, id)) !== 'SELF') throw Err.notFound('PATIENT_NOT_FOUND');
    const r = await this.prisma.patientCaregiver.updateMany({ where: { id: cgId, patientId: id, revokedAt: null }, data: { revokedAt: new Date() } });
    if (!r.count) throw Err.notFound();
    await this.audit.record({ actorUserId: user.id, action: 'CAREGIVER_REVOKE', resourceType: 'caregiver', resourceId: cgId, patientId: id });
  }

  // ────────────────────── QR sharing & access control ──────────────────────

  /**
   * Issues a one-time, 10-minute token shown as a QR code. The QR holds nothing
   * but this random token; it reveals no identity or clinical data.
   */
  @Post(':id/share-tokens')
  async shareToken(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: ShareTokenDto) {
    await this.access.requirePatientOrCaregiver(user, id);
    const token = this.crypto.token(24);
    const row = await this.prisma.shareToken.create({
      data: { patientId: id, tokenHash: this.crypto.mac(token), grantHours: dto.grantHours, expiresAt: new Date(Date.now() + SHARE_TOKEN_TTL_MS) },
    });
    await this.audit.record({ actorUserId: user.id, action: 'SHARE_TOKEN_ISSUE', resourceType: 'share_token', resourceId: row.id, patientId: id, meta: { grantHours: dto.grantHours } });
    return { qrPayload: `ENKIDU:SHARE:${token}`, token, expiresAt: row.expiresAt, grantHours: dto.grantHours };
  }

  /** A clinician (or lab/radiology/pharmacy staff) scans the patient's QR. */
  @Post('share/redeem')
  async redeem(@CurrentUser() user: AuthUser, @Body() dto: RedeemDto, @ClientIp() ip?: string) {
    const isClinician = !!(await this.access.verifiedClinician(user.id));
    if (!isClinician) {
      if (!dto.orgId) throw Err.forbidden('CLINICIAN_OR_ORG_REQUIRED');
      await this.access.requireOrgRole(user.id, dto.orgId, ['NURSE', 'RECEPTIONIST', 'LAB_MANAGER', 'LAB_TECH', 'RADIOLOGIST', 'PHARMACIST']);
    }
    const raw = dto.token.replace(/^ENKIDU:SHARE:/, '');
    const result = await this.prisma.$transaction(async (tx) => {
      const t = await tx.shareToken.findUnique({ where: { tokenHash: this.crypto.mac(raw) } });
      if (!t || t.usedAt || t.revokedAt || t.expiresAt < new Date()) return null;
      const used = await tx.shareToken.updateMany({ where: { id: t.id, usedAt: null }, data: { usedAt: new Date(), usedById: user.id } });
      if (!used.count) return null;
      const grant = await tx.careGrant.create({
        data: { patientId: t.patientId, granteeUserId: user.id, orgId: dto.orgId ?? null, source: 'QR_SHARE', expiresAt: new Date(Date.now() + t.grantHours * 3600_000) },
      });
      await this.audit.record({ actorUserId: user.id, action: 'SHARE_TOKEN_REDEEM', resourceType: 'care_grant', resourceId: grant.id, patientId: t.patientId, orgId: dto.orgId, ip }, tx);
      return { patientId: t.patientId, grantId: grant.id, expiresAt: grant.expiresAt };
    });
    if (!result) throw Err.bad('SHARE_TOKEN_INVALID', 'Token invalid, expired or already used');
    const p = await this.prisma.patient.findUnique({ where: { id: result.patientId }, select: { userId: true } });
    if (p?.userId) await this.notifications.notify(p.userId, 'RECORD_SHARED', 'مشاركة السجل', 'تمت مشاركة سجلك الطبي مع مقدم رعاية', { grantId: result.grantId });
    return result;
  }

  @Get(':id/grants')
  async grants(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    await this.access.requirePatientOrCaregiver(user, id);
    const rows = await this.prisma.careGrant.findMany({ where: { patientId: id, revokedAt: null, expiresAt: { gt: new Date() } }, orderBy: { createdAt: 'desc' } });
    const users = await this.prisma.user.findMany({ where: { id: { in: rows.map((r) => r.granteeUserId) } }, select: { id: true, fullNameAr: true } });
    return rows.map((r) => ({ ...r, grantee: users.find((u) => u.id === r.granteeUserId) }));
  }

  /** Patients may withdraw any sharing except audited emergency access, which expires by itself. */
  @Delete(':id/grants/:grantId')
  @HttpCode(204)
  async revokeGrant(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Param('grantId', ParseUUIDPipe) gid: string) {
    await this.access.requirePatientOrCaregiver(user, id);
    const r = await this.prisma.careGrant.updateMany({ where: { id: gid, patientId: id, revokedAt: null, source: { not: 'EMERGENCY' } }, data: { revokedAt: new Date() } });
    if (!r.count) throw Err.notFound();
    await this.audit.record({ actorUserId: user.id, action: 'GRANT_REVOKE', resourceType: 'care_grant', resourceId: gid, patientId: id });
  }

  /** Transparency: who looked at my record and when. */
  @Get(':id/access-log')
  async accessLog(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Query() q: { page?: string }) {
    await this.access.requirePatientOrCaregiver(user, id);
    const { skip, take } = pageParams({ page: q.page, pageSize: 50 });
    const rows = await this.prisma.auditEvent.findMany({
      where: { patientId: id, NOT: { actorUserId: user.id } },
      orderBy: { id: 'desc' },
      skip,
      take,
      select: { at: true, action: true, actorUserId: true },
    });
    const actors = await this.prisma.user.findMany({ where: { id: { in: rows.map((r) => r.actorUserId!).filter(Boolean) } }, select: { id: true, fullNameAr: true } });
    return rows.map((r) => ({ at: r.at, action: r.action, actor: actors.find((a) => a.id === r.actorUserId)?.fullNameAr ?? null }));
  }

  /** Break-glass: verified clinicians only, justified, short-lived, audited and reported to the patient. */
  @Post(':id/emergency-access')
  async emergency(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: EmergencyDto, @ClientIp() ip?: string) {
    await this.access.requireVerifiedClinician(user.id);
    const p = await this.prisma.patient.findUnique({ where: { id }, select: { userId: true } });
    if (!p) throw Err.notFound('PATIENT_NOT_FOUND');
    const grant = await this.access.grant({ patientId: id, granteeUserId: user.id, source: 'EMERGENCY', hours: EMERGENCY_GRANT_HOURS, justification: dto.justification });
    await this.audit.record({ actorUserId: user.id, action: 'EMERGENCY_ACCESS', resourceType: 'care_grant', resourceId: grant.id, patientId: id, ip, meta: { reviewRequired: true } });
    if (p.userId) await this.notifications.notify(p.userId, 'EMERGENCY_ACCESS', 'وصول طارئ إلى سجلك', 'اطّلع طبيب على سجلك بصلاحية الطوارئ، ويمكنك مراجعة سجل الوصول', { grantId: grant.id });
    return { grantId: grant.id, expiresAt: grant.expiresAt };
  }

  // ─────────────────────── Staff registration ───────────────────────

  /**
   * Walk-in registration by clinic staff. To avoid disclosing other people's records,
   * a probable duplicate is only signalled; linking an existing patient is done through
   * the patient's own QR share.
   */
  @Post()
  async staffRegister(@CurrentUser() user: AuthUser, @Body() dto: StaffRegisterPatientDto) {
    await this.access.requireOrgRole(user.id, dto.orgId, ['DOCTOR', 'DENTIST', 'NURSE', 'RECEPTIONIST'], { orgTypes: ['CLINIC', 'HOSPITAL', 'LABORATORY', 'RADIOLOGY'] });
    const phone = dto.phone ? normalizeIraqiMobile(dto.phone) : null;
    if (dto.phone && !phone) throw Err.bad('INVALID_PHONE');
    const birth = resolveBirth(dto);
    const sameName = birth.birthDateEstimated ? [] : [{ firstNameAr: dto.firstNameAr, lastNameAr: dto.lastNameAr, birthDate: birth.birthDate }];
    const dup = phone || sameName.length ? await this.prisma.patient.count({ where: { mergedIntoId: null, OR: [...(phone ? [{ phone }] : []), ...sameName] } }) : 0;
    const p = await this.createWithUniqueId({ ...pickDemographics(dto), ...birth, phone, createdById: user.id });
    // Reception registers and books patients but does not read their records.
    const clinician = await this.access.hasOrgRole(user.id, dto.orgId, [...CLINICIAN_ROLES]);
    await this.access.grant({ patientId: p.id, granteeUserId: user.id, orgId: dto.orgId, source: 'REGISTRATION', hours: REGISTRATION_GRANT_HOURS, scope: clinician ? 'CLINICAL' : 'FRONT_DESK' });
    await this.audit.record({ actorUserId: user.id, action: 'PATIENT_CREATE_STAFF', resourceType: 'patient', resourceId: p.id, patientId: p.id, orgId: dto.orgId, meta: { possibleDuplicate: dup > 0 } });
    return { ...p, possibleDuplicate: dup > 0 };
  }

  // ───────────────────────── Chart (authorised) ─────────────────────────

  @Get(':id')
  async chart(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @ClientIp() ip?: string) {
    const relation = await this.access.requireChart(user, id, 'CHART_READ', ip);
    const p = await this.prisma.patient.findUniqueOrThrow({
      where: { id },
      include: { allergies: { where: { retractedAt: null } }, conditions: { where: { retractedAt: null } } },
    });
    return { relation, ...p };
  }

  @Post(':id/allergies')
  async addAllergy(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: AllergyDto) {
    const source = await this.sourceFor(user, id, 'ALLERGY_ADD');
    return this.prisma.allergy.create({ data: { patientId: id, substance: dto.substance.trim(), reaction: dto.reaction, severity: dto.severity ?? 'UNKNOWN', source, recordedById: user.id } });
  }

  @Delete(':id/allergies/:aid')
  @HttpCode(204)
  async retractAllergy(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Param('aid', ParseUUIDPipe) aid: string) {
    const source = await this.sourceFor(user, id, 'ALLERGY_RETRACT');
    // Patients may only retract what they themselves reported.
    const where = source === 'CLINICIAN_VERIFIED' ? { id: aid, patientId: id } : { id: aid, patientId: id, source };
    const r = await this.prisma.allergy.updateMany({ where: { ...where, retractedAt: null }, data: { retractedAt: new Date() } });
    if (!r.count) throw Err.notFound();
  }

  @Post(':id/conditions')
  async addCondition(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: ConditionDto) {
    const source = await this.sourceFor(user, id, 'CONDITION_ADD');
    return this.prisma.condition.create({ data: { patientId: id, name: dto.name, icd10: dto.icd10, chronic: dto.chronic ?? true, source, recordedById: user.id } });
  }

  /** Chronological personal health record. Patients see only notes released to them. */
  @Get(':id/timeline')
  async timeline(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @ClientIp() ip?: string) {
    const rel = await this.access.requireChart(user, id, 'TIMELINE_READ', ip);
    const asClinician = rel === 'GRANT';
    const [appointments, encounters, prescriptions, documents] = await Promise.all([
      this.prisma.appointment.findMany({ where: { patientId: id }, orderBy: { startsAt: 'desc' }, take: 100 }),
      this.prisma.encounter.findMany({
        where: { patientId: id, ...(asClinician ? { OR: [{ status: 'SIGNED' }, { doctorUserId: user.id }] } : { status: 'SIGNED', releasedToPatient: true }) },
        orderBy: { createdAt: 'desc' },
        take: 100,
      }),
      this.prisma.prescription.findMany({ where: { patientId: id }, include: { items: true }, orderBy: { createdAt: 'desc' }, take: 100 }),
      this.prisma.medicalDocument.findMany({ where: { patientId: id, ...(asClinician ? {} : { releasedToPatient: true }) }, orderBy: { createdAt: 'desc' }, take: 100 }),
    ]);
    const people = await this.names([...appointments.map((a) => a.doctorUserId), ...encounters.map((e) => e.doctorUserId), ...prescriptions.map((p) => p.prescriberUserId)]);
    const items = [
      ...appointments.map((a) => ({ kind: 'APPOINTMENT', at: a.startsAt, id: a.id, status: a.status, doctor: people[a.doctorUserId] })),
      ...encounters.map((e) => ({ kind: 'ENCOUNTER', at: e.signedAt ?? e.createdAt, id: e.id, status: e.status, doctor: people[e.doctorUserId] })),
      ...prescriptions.map((p) => ({ kind: 'PRESCRIPTION', at: p.createdAt, id: p.id, status: p.status, rxNumber: p.rxNumber, doctor: people[p.prescriberUserId], medications: p.items.map((i) => i.medicationName) })),
      ...documents.map((d) => ({ kind: 'DOCUMENT', at: d.createdAt, id: d.id, documentKind: d.kind, title: d.title, source: d.source })),
    ].sort((a, b) => b.at.getTime() - a.at.getTime());
    return { relation: rel, items };
  }

  // ───────────────────────── Medication reminders ─────────────────────────

  @Get(':id/reminders')
  async reminders(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    await this.access.requirePatientOrCaregiver(user, id);
    return this.prisma.medicationReminder.findMany({ where: { patientId: id, active: true }, orderBy: { createdAt: 'desc' } });
  }

  @Post(':id/reminders')
  async addReminder(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: ReminderDto) {
    await this.access.requirePatientOrCaregiver(user, id);
    return this.prisma.medicationReminder.create({
      data: { patientId: id, label: dto.label, times: [...new Set(dto.times)].sort(), startDate: new Date(dto.startDate), endDate: dto.endDate ? new Date(dto.endDate) : null },
    });
  }

  @Delete(':id/reminders/:rid')
  @HttpCode(204)
  async stopReminder(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Param('rid', ParseUUIDPipe) rid: string) {
    await this.access.requirePatientOrCaregiver(user, id);
    const r = await this.prisma.medicationReminder.updateMany({ where: { id: rid, patientId: id }, data: { active: false } });
    if (!r.count) throw Err.notFound();
  }

  // ─────────────────────────────── helpers ───────────────────────────────

  private async sourceFor(user: AuthUser, patientId: string, action: string) {
    const rel = await this.access.requireChart(user, patientId, action);
    if (rel !== 'GRANT') return 'PATIENT_REPORTED' as const;
    if (!(await this.access.verifiedClinician(user.id))) throw Err.forbidden('CLINICIAN_NOT_VERIFIED');
    return 'CLINICIAN_VERIFIED' as const;
  }

  private async names(ids: string[]) {
    const rows = await this.prisma.user.findMany({ where: { id: { in: [...new Set(ids)] } }, select: { id: true, fullNameAr: true } });
    return Object.fromEntries(rows.map((r) => [r.id, r.fullNameAr]));
  }

  private async createWithUniqueId(data: Omit<Parameters<PrismaService['patient']['create']>[0]['data'], 'enkiduId'>) {
    for (let attempt = 0; attempt < 5; attempt++) {
      try {
        return await this.prisma.patient.create({ data: { ...data, enkiduId: this.crypto.enkiduPatientId() } as never });
      } catch (e) {
        if (!isUniqueViolation(e)) throw e;
      }
    }
    throw new Error('Could not allocate a unique Enkidu ID');
  }
}

/** Age-only entry is stored as an estimated date (today minus the age), flagged as such. */
function resolveBirth(d: PatientDemographicsDto): { birthDate: Date; birthDateEstimated: boolean } {
  if (d.birthDate) return { birthDate: new Date(d.birthDate), birthDateEstimated: false };
  if (d.ageYears === undefined || d.ageYears === null) throw Err.bad('BIRTH_DATE_OR_AGE_REQUIRED');
  const now = new Date();
  return { birthDate: new Date(Date.UTC(now.getUTCFullYear() - d.ageYears, now.getUTCMonth(), now.getUTCDate())), birthDateEstimated: true };
}

function pickDemographics(d: PatientDemographicsDto) {
  return {
    firstNameAr: d.firstNameAr,
    lastNameAr: d.lastNameAr,
    firstNameEn: d.firstNameEn,
    lastNameEn: d.lastNameEn,
    sex: d.sex,
    governorate: d.governorate,
    bloodType: d.bloodType,
    emergencyContactName: d.emergencyContactName,
    emergencyContactPhone: d.emergencyContactPhone,
  };
}
