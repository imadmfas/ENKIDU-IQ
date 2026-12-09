import { Body, Controller, Get, Param, ParseUUIDPipe, Post, Put } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Type } from 'class-transformer';
import { ArrayMaxSize, IsArray, IsBoolean, IsNumber, IsObject, IsOptional, IsString, IsUUID, Length, Matches, Max, MaxLength, Min, ValidateNested } from 'class-validator';
import { AccessService, CLINICIAN_ROLES } from '../access/access.service';
import { AuditService, canonical } from '../audit/audit.service';
import { CryptoService } from '../common/crypto.service';
import { AuthUser, ClientIp, CurrentUser, Err } from '../common/http';
import { PrismaService } from '../common/prisma.service';
import { NotificationService } from '../notifications/notifications';

class Vitals {
  @IsOptional() @IsNumber() @Min(40) @Max(300) bpSystolic?: number;
  @IsOptional() @IsNumber() @Min(20) @Max(200) bpDiastolic?: number;
  @IsOptional() @IsNumber() @Min(20) @Max(250) heartRate?: number;
  @IsOptional() @IsNumber() @Min(4) @Max(80) respiratoryRate?: number;
  @IsOptional() @IsNumber() @Min(30) @Max(45) temperatureC?: number;
  @IsOptional() @IsNumber() @Min(50) @Max(100) spo2?: number;
  @IsOptional() @IsNumber() @Min(0.3) @Max(400) weightKg?: number;
  @IsOptional() @IsNumber() @Min(20) @Max(250) heightCm?: number;
  @IsOptional() @IsNumber() @Min(10) @Max(800) glucoseMgDl?: number;
}

class Diagnosis {
  @IsOptional() @Matches(/^[A-Z][0-9]{2}(\.[0-9A-Z]{1,4})?$/) icd10?: string;
  @IsString() @Length(2, 300) text: string;
  @IsOptional() @IsBoolean() primary?: boolean;
}

/** Structured note: chief complaint, HPI, history, examination and the SOAP sections. */
class EncounterContent {
  @IsOptional() @IsString() @MaxLength(500) chiefComplaint?: string;
  @IsOptional() @IsString() @MaxLength(5000) historyOfPresentIllness?: string;
  @IsOptional() @IsString() @MaxLength(5000) pastMedicalHistory?: string;
  @IsOptional() @ValidateNested() @Type(() => Vitals) vitals?: Vitals;
  @IsOptional() @IsString() @MaxLength(5000) physicalExamination?: string;
  @IsOptional() @IsString() @MaxLength(5000) subjective?: string;
  @IsOptional() @IsString() @MaxLength(5000) objective?: string;
  @IsOptional() @IsString() @MaxLength(5000) assessment?: string;
  @IsOptional() @IsString() @MaxLength(5000) plan?: string;
  @IsOptional() @IsArray() @ArrayMaxSize(20) @ValidateNested({ each: true }) @Type(() => Diagnosis) diagnoses?: Diagnosis[];
  @IsOptional() @IsArray() @ArrayMaxSize(20) @IsString({ each: true }) differentialDiagnosis?: string[];
  @IsOptional() @IsString() @MaxLength(3000) procedures?: string;
  @IsOptional() @IsString() @MaxLength(3000) followUpInstructions?: string;
  @IsOptional() @IsString() @MaxLength(60) template?: string;
}

class CreateEncounterDto {
  @IsUUID() patientId: string;
  @IsUUID() orgId: string;
  @IsOptional() @IsUUID() appointmentId?: string;
  @IsObject() @ValidateNested() @Type(() => EncounterContent) content: EncounterContent;
}
class DraftDto {
  @IsObject() @ValidateNested() @Type(() => EncounterContent) content: EncounterContent;
}
class AmendDto extends DraftDto {
  @IsString() @Length(5, 500) reason: string;
}
class ReleaseDto {
  @IsBoolean() released: boolean;
}

/**
 * Clinical documentation with an immutable signed history.
 * Draft → Sign (version frozen by DB trigger) → Amend (new signed version with reason).
 */
@ApiTags('encounters')
@Controller()
export class EncountersController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly access: AccessService,
    private readonly audit: AuditService,
    private readonly crypto: CryptoService,
    private readonly notifications: NotificationService,
  ) {}

  @Post('encounters')
  async create(@CurrentUser() user: AuthUser, @Body() dto: CreateEncounterDto) {
    await this.access.requireVerifiedClinician(user.id);
    await this.access.requireOrgRole(user.id, dto.orgId, CLINICIAN_ROLES);
    const rel = await this.access.requireChart(user, dto.patientId, 'ENCOUNTER_CREATE');
    if (rel !== 'GRANT') throw Err.forbidden('CLINICAL_ACCESS_REQUIRED');
    if (dto.appointmentId) {
      const a = await this.prisma.appointment.findFirst({ where: { id: dto.appointmentId, patientId: dto.patientId, doctorUserId: user.id } });
      if (!a) throw Err.bad('APPOINTMENT_MISMATCH');
    }
    const e = await this.prisma.$transaction(async (tx) => {
      const enc = await tx.encounter.create({ data: { patientId: dto.patientId, doctorUserId: user.id, orgId: dto.orgId, appointmentId: dto.appointmentId } });
      await tx.encounterVersion.create({ data: { encounterId: enc.id, version: 1, authorId: user.id, ...this.seal(dto.content) } });
      return enc;
    });
    return this.view(user, e.id);
  }

  @Put('encounters/:id/draft')
  async saveDraft(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: DraftDto) {
    const e = await this.ownEncounter(user, id);
    if (e.status !== 'DRAFT') throw Err.conflict('ENCOUNTER_SIGNED', 'Use an amendment to correct a signed note');
    await this.prisma.encounterVersion.update({ where: { encounterId_version: { encounterId: id, version: 1 } }, data: this.seal(dto.content) });
    return this.view(user, id);
  }

  @Post('encounters/:id/sign')
  async sign(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    const e = await this.ownEncounter(user, id);
    if (e.status !== 'DRAFT') throw Err.conflict('ENCOUNTER_SIGNED');
    const now = new Date();
    await this.prisma.$transaction(async (tx) => {
      await tx.encounterVersion.update({ where: { encounterId_version: { encounterId: id, version: 1 } }, data: { signedAt: now } });
      await tx.encounter.update({ where: { id }, data: { status: 'SIGNED', signedAt: now } });
      await this.audit.record({ actorUserId: user.id, action: 'ENCOUNTER_SIGN', resourceType: 'encounter', resourceId: id, patientId: e.patientId, orgId: e.orgId }, tx);
    });
    return this.view(user, id);
  }

  @Post('encounters/:id/amend')
  async amend(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: AmendDto) {
    const e = await this.ownEncounter(user, id);
    if (e.status !== 'SIGNED') throw Err.conflict('ENCOUNTER_NOT_SIGNED', 'Edit the draft instead');
    await this.prisma.$transaction(async (tx) => {
      const next = e.currentVersion + 1;
      await tx.encounterVersion.create({
        data: { encounterId: id, version: next, authorId: user.id, amendmentReason: dto.reason, signedAt: new Date(), ...this.seal(dto.content) },
      });
      // Optimistic concurrency: only advance if nobody amended in between.
      const r = await tx.encounter.updateMany({ where: { id, currentVersion: e.currentVersion }, data: { currentVersion: next } });
      if (!r.count) throw Err.conflict('CONCURRENT_AMENDMENT');
      await this.audit.record({ actorUserId: user.id, action: 'ENCOUNTER_AMEND', resourceType: 'encounter', resourceId: id, patientId: e.patientId, orgId: e.orgId, meta: { version: next } }, tx);
    });
    return this.view(user, id);
  }

  @Post('encounters/:id/release')
  async release(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: ReleaseDto) {
    const e = await this.ownEncounter(user, id);
    if (e.status !== 'SIGNED') throw Err.conflict('ENCOUNTER_NOT_SIGNED');
    await this.prisma.encounter.update({ where: { id }, data: { releasedToPatient: dto.released } });
    const p = await this.prisma.patient.findUnique({ where: { id: e.patientId }, select: { userId: true } });
    if (dto.released && p?.userId) await this.notifications.notify(p.userId, 'NOTE_RELEASED', 'تقرير زيارة جديد', 'أصبح تقرير زيارتك متاحًا في سجلك', { encounterId: id });
    return this.view(user, id);
  }

  @Get('encounters/:id')
  get(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @ClientIp() ip?: string) {
    return this.view(user, id, ip);
  }

  @Get('encounters/:id/versions')
  async versions(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    const e = await this.prisma.encounter.findUnique({ where: { id } });
    if (!e) throw Err.notFound();
    const rel = await this.access.requireChart(user, e.patientId, 'ENCOUNTER_HISTORY_READ');
    if (rel !== 'GRANT') throw Err.notFound();
    const rows = await this.prisma.encounterVersion.findMany({ where: { encounterId: id }, orderBy: { version: 'asc' } });
    return rows.map((v) => ({ version: v.version, authorId: v.authorId, signedAt: v.signedAt, amendmentReason: v.amendmentReason, contentHash: v.contentHash, content: this.open(v.contentCipher) }));
  }

  // ─────────────────────────────── helpers ───────────────────────────────

  private seal(content: EncounterContent) {
    const json = canonical(content);
    return { contentCipher: this.crypto.encrypt(json), contentHash: this.crypto.sha256(json) };
  }

  private open(cipher: string) {
    return JSON.parse(this.crypto.decrypt(cipher));
  }

  private async ownEncounter(user: AuthUser, id: string) {
    const e = await this.prisma.encounter.findUnique({ where: { id } });
    if (!e || e.doctorUserId !== user.id) throw Err.notFound();
    await this.access.requireVerifiedClinician(user.id);
    return e;
  }

  private async view(user: AuthUser, id: string, ip?: string) {
    const e = await this.prisma.encounter.findUnique({ where: { id } });
    if (!e) throw Err.notFound();
    const rel = await this.access.requireChart(user, e.patientId, 'ENCOUNTER_READ', ip);
    const isAuthor = e.doctorUserId === user.id;
    if (rel === 'GRANT' && e.status === 'DRAFT' && !isAuthor) throw Err.notFound();
    if (rel !== 'GRANT' && !(e.status === 'SIGNED' && e.releasedToPatient)) throw Err.notFound();
    const v = await this.prisma.encounterVersion.findUniqueOrThrow({ where: { encounterId_version: { encounterId: id, version: e.currentVersion } } });
    const doctor = await this.prisma.user.findUnique({ where: { id: e.doctorUserId }, select: { fullNameAr: true } });
    return { ...e, doctorName: doctor?.fullNameAr, content: this.open(v.contentCipher), contentHash: v.contentHash, amendmentReason: v.amendmentReason };
  }
}
