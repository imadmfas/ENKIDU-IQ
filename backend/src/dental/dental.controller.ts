import { Body, Controller, Get, Param, ParseUUIDPipe, Patch, Post, Query } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { DentalTreatmentStatus, Prisma, ToothCondition } from '@prisma/client';
import { Type } from 'class-transformer';
import { IsEnum, IsIn, IsInt, IsObject, IsOptional, IsString, IsUUID, Length, Matches, Max, MaxLength, Min, ValidateNested } from 'class-validator';
import { AccessService, CLINICIAN_ROLES } from '../access/access.service';
import { AuditService } from '../audit/audit.service';
import { AuthUser, CurrentUser, Err } from '../common/http';
import { PrismaService } from '../common/prisma.service';

/** FDI two-digit tooth numbers: permanent 11–48, primary 51–85. */
export function isFdiTooth(n: number): boolean {
  const q = Math.floor(n / 10);
  const t = n % 10;
  if (q >= 1 && q <= 4) return t >= 1 && t <= 8;
  if (q >= 5 && q <= 8) return t >= 1 && t <= 5;
  return false;
}

export const DENTAL_PROCEDURES = [
  'EXAM', 'SCALING', 'FILLING', 'RCT', 'RETREATMENT', 'PULPOTOMY', 'EXTRACTION', 'SURGICAL_EXTRACTION', 'CROWN', 'BRIDGE', 'IMPLANT',
  'VENEER', 'WHITENING', 'DENTURE', 'ORTHO', 'FLUORIDE', 'SEALANT', 'XRAY', 'OTHER',
] as const;

/** What a completed procedure does to the tooth on the chart. */
const RESULTING_CONDITION: Partial<Record<(typeof DENTAL_PROCEDURES)[number], ToothCondition>> = {
  FILLING: 'FILLED',
  RCT: 'ROOT_CANAL',
  RETREATMENT: 'ROOT_CANAL',
  EXTRACTION: 'MISSING',
  SURGICAL_EXTRACTION: 'MISSING',
  CROWN: 'CROWN',
  BRIDGE: 'BRIDGE',
  IMPLANT: 'IMPLANT',
};

class PlanDto {
  @IsIn(DENTAL_PROCEDURES as unknown as string[]) procedure: string;
  @IsOptional() @IsInt() @Min(0) @Max(100_000_000) feeIqd?: number;
  @IsOptional() @IsInt() @Min(1) @Max(50) sessionsPlanned?: number;
  @IsOptional() @IsIn(['PLANNED', 'IN_PROGRESS', 'DONE']) status?: DentalTreatmentStatus;
}
class ToothDto {
  @IsUUID() orgId: string;
  @IsInt() tooth: number;
  @IsEnum(ToothCondition) condition: ToothCondition;
  @IsOptional() @Matches(/^[MDOIBLP]{1,5}$/) surfaces?: string;
  @IsOptional() @IsString() @MaxLength(200) diagnosis?: string;
  @IsOptional() @IsString() @MaxLength(1000) note?: string;
  @IsOptional() @IsObject() details?: Record<string, unknown>;
  @IsOptional() @ValidateNested() @Type(() => PlanDto) plan?: PlanDto;
}
class TreatmentDto {
  @IsUUID() orgId: string;
  @IsOptional() @IsInt() tooth?: number;
  @IsIn(DENTAL_PROCEDURES as unknown as string[]) procedure: string;
  @IsOptional() @IsString() @MaxLength(200) diagnosis?: string;
  @IsOptional() @IsInt() @Min(0) @Max(100_000_000) feeIqd?: number;
  @IsOptional() @IsInt() @Min(1) @Max(50) sessionsPlanned?: number;
  @IsOptional() @IsString() @MaxLength(1000) notes?: string;
  @IsOptional() @IsIn(['PLANNED', 'IN_PROGRESS', 'DONE']) status?: DentalTreatmentStatus;
}
class TreatmentUpdateDto {
  @IsOptional() @IsEnum(DentalTreatmentStatus) status?: DentalTreatmentStatus;
  @IsOptional() @IsInt() @Min(0) @Max(50) sessionsDone?: number;
  @IsOptional() @IsInt() @Min(0) @Max(100_000_000) feeIqd?: number;
  @IsOptional() @IsString() @MaxLength(1000) notes?: string;
}
class PaymentDto {
  @IsInt() @Min(1) @Max(100_000_000) amountIqd: number;
}
class ExamDto {
  @IsUUID() orgId: string;
  @IsObject() data: Record<string, unknown>;
}
class ChairDto {
  @IsInt() @Min(1) @Max(20) chair: number;
}

/**
 * Dentistry: interactive odontogram (append-only history), treatment plans with
 * sessions, fees and instalments, comprehensive dental exams, and dental chairs.
 */
@ApiTags('dental')
@Controller()
export class DentalController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly access: AccessService,
    private readonly audit: AuditService,
  ) {}

  private async requireWrite(user: AuthUser, patientId: string, orgId: string, action: string) {
    await this.access.requireVerifiedClinician(user.id);
    await this.access.requireOrgRole(user.id, orgId, CLINICIAN_ROLES);
    if ((await this.access.requireChart(user, patientId, action)) !== 'GRANT') throw Err.forbidden('CLINICAL_ACCESS_REQUIRED');
  }

  @Get('patients/:id/dental')
  async chart(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) patientId: string) {
    await this.access.requireChart(user, patientId, 'DENTAL_READ');
    const [records, treatments, exams] = await Promise.all([
      this.prisma.dentalToothRecord.findMany({ where: { patientId }, orderBy: { createdAt: 'desc' }, take: 500 }),
      this.prisma.dentalTreatment.findMany({ where: { patientId }, include: { payments: { orderBy: { createdAt: 'asc' } } }, orderBy: { createdAt: 'desc' } }),
      this.prisma.dentalExam.findMany({ where: { patientId }, orderBy: { createdAt: 'desc' }, take: 5 }),
    ]);
    const current = new Map<number, (typeof records)[number]>();
    for (const r of records) if (!current.has(r.tooth)) current.set(r.tooth, r);
    return {
      teeth: [...current.values()].sort((a, b) => a.tooth - b.tooth),
      history: records.slice(0, 60),
      treatments: treatments.map(withBalance),
      exams,
    };
  }

  /** Records a tooth's state and, optionally, plans or completes a procedure on it in one step. */
  @Post('patients/:id/dental/teeth')
  async recordTooth(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) patientId: string, @Body() dto: ToothDto) {
    if (!isFdiTooth(dto.tooth)) throw Err.bad('INVALID_TOOTH');
    await this.requireWrite(user, patientId, dto.orgId, 'DENTAL_WRITE');
    return this.prisma.$transaction(async (tx) => {
      let treatment = null;
      if (dto.plan) {
        treatment = await tx.dentalTreatment.create({
          data: {
            patientId,
            orgId: dto.orgId,
            dentistUserId: user.id,
            tooth: dto.tooth,
            procedure: dto.plan.procedure,
            diagnosis: dto.diagnosis,
            feeIqd: dto.plan.feeIqd,
            sessionsPlanned: dto.plan.sessionsPlanned ?? 1,
            status: dto.plan.status ?? 'PLANNED',
            sessionsDone: dto.plan.status === 'DONE' ? (dto.plan.sessionsPlanned ?? 1) : 0,
            completedAt: dto.plan.status === 'DONE' ? new Date() : null,
          },
        });
      }
      const doneCondition = dto.plan?.status === 'DONE' ? RESULTING_CONDITION[dto.plan.procedure as keyof typeof RESULTING_CONDITION] : undefined;
      const record = await tx.dentalToothRecord.create({
        data: {
          patientId,
          orgId: dto.orgId,
          tooth: dto.tooth,
          condition: doneCondition ?? dto.condition,
          surfaces: dto.surfaces,
          diagnosis: dto.diagnosis,
          note: dto.note,
          details: (dto.details ?? undefined) as Prisma.InputJsonValue | undefined,
          treatmentId: treatment?.id,
          recordedById: user.id,
        },
      });
      await this.audit.record({ actorUserId: user.id, action: 'DENTAL_TOOTH_RECORD', resourceType: 'dental_tooth', resourceId: record.id, patientId, orgId: dto.orgId, meta: { tooth: dto.tooth } }, tx);
      return { record, treatment: treatment && withBalance({ ...treatment, payments: [] }) };
    });
  }

  @Post('patients/:id/dental/treatments')
  async addTreatment(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) patientId: string, @Body() dto: TreatmentDto) {
    if (dto.tooth !== undefined && !isFdiTooth(dto.tooth)) throw Err.bad('INVALID_TOOTH');
    await this.requireWrite(user, patientId, dto.orgId, 'DENTAL_WRITE');
    const t = await this.prisma.dentalTreatment.create({
      data: {
        patientId,
        orgId: dto.orgId,
        dentistUserId: user.id,
        tooth: dto.tooth,
        procedure: dto.procedure,
        diagnosis: dto.diagnosis,
        feeIqd: dto.feeIqd,
        sessionsPlanned: dto.sessionsPlanned ?? 1,
        notes: dto.notes,
        status: dto.status ?? 'PLANNED',
      },
    });
    await this.audit.record({ actorUserId: user.id, action: 'DENTAL_TREATMENT_ADD', resourceType: 'dental_treatment', resourceId: t.id, patientId, orgId: dto.orgId });
    return withBalance({ ...t, payments: [] });
  }

  @Patch('dental/treatments/:id')
  async updateTreatment(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: TreatmentUpdateDto) {
    const t = await this.ownTreatment(user, id);
    const status = dto.status ?? (dto.sessionsDone !== undefined && dto.sessionsDone > 0 && t.status === 'PLANNED' ? 'IN_PROGRESS' : t.status);
    const updated = await this.prisma.$transaction(async (tx) => {
      const u = await tx.dentalTreatment.update({
        where: { id },
        data: {
          status,
          sessionsDone: status === 'DONE' ? Math.max(dto.sessionsDone ?? t.sessionsDone, t.sessionsPlanned) : dto.sessionsDone,
          feeIqd: dto.feeIqd,
          notes: dto.notes,
          completedAt: status === 'DONE' && !t.completedAt ? new Date() : undefined,
        },
        include: { payments: true },
      });
      const cond = RESULTING_CONDITION[t.procedure as keyof typeof RESULTING_CONDITION];
      if (status === 'DONE' && t.status !== 'DONE' && t.tooth && cond) {
        await tx.dentalToothRecord.create({ data: { patientId: t.patientId, orgId: t.orgId, tooth: t.tooth, condition: cond, treatmentId: t.id, recordedById: user.id, note: t.procedure } });
      }
      return u;
    });
    await this.audit.record({ actorUserId: user.id, action: 'DENTAL_TREATMENT_UPDATE', resourceType: 'dental_treatment', resourceId: id, patientId: t.patientId, orgId: t.orgId, meta: { status } });
    return withBalance(updated);
  }

  /** Instalment / payment against a treatment's fee. */
  @Post('dental/treatments/:id/payments')
  async pay(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: PaymentDto) {
    const t = await this.ownTreatment(user, id, ['ORG_OWNER', 'DOCTOR', 'DENTIST', 'RECEPTIONIST']);
    const paid = (await this.prisma.dentalPayment.aggregate({ where: { treatmentId: id }, _sum: { amountIqd: true } }))._sum.amountIqd ?? 0;
    if (t.feeIqd != null && paid + dto.amountIqd > t.feeIqd) throw Err.unprocessable('OVERPAYMENT', 'Payment exceeds the remaining balance', { remaining: t.feeIqd - paid });
    await this.prisma.dentalPayment.create({ data: { treatmentId: id, orgId: t.orgId, amountIqd: dto.amountIqd, receivedById: user.id } });
    await this.audit.record({ actorUserId: user.id, action: 'DENTAL_PAYMENT', resourceType: 'dental_treatment', resourceId: id, patientId: t.patientId, orgId: t.orgId, meta: { amountIqd: dto.amountIqd } });
    return withBalance(await this.prisma.dentalTreatment.findUniqueOrThrow({ where: { id }, include: { payments: true } }));
  }

  /** The dentist's open plans and outstanding instalments across patients. */
  @Get('dental/treatments')
  async mine(@CurrentUser() user: AuthUser, @Query('scope') scope?: string) {
    await this.access.requireVerifiedClinician(user.id);
    const rows = await this.prisma.dentalTreatment.findMany({
      where: { dentistUserId: user.id, ...(scope === 'all' ? {} : { status: { in: ['PLANNED', 'IN_PROGRESS', 'DONE'] } }) },
      include: { payments: true },
      orderBy: { updatedAt: 'desc' },
      take: 300,
    });
    const patients = await this.prisma.patient.findMany({ where: { id: { in: [...new Set(rows.map((r) => r.patientId))] } }, select: { id: true, enkiduId: true, firstNameAr: true, lastNameAr: true, phone: true } });
    const byId = new Map(patients.map((p) => [p.id, p]));
    const list = rows.map((r) => ({ ...withBalance(r), patient: byId.get(r.patientId) }));
    const filtered = scope === 'balance' ? list.filter((r) => r.balanceIqd > 0) : scope === 'all' ? list : list.filter((r) => r.status !== 'DONE' || r.balanceIqd > 0);
    return {
      items: filtered,
      totals: {
        open: list.filter((r) => r.status === 'PLANNED' || r.status === 'IN_PROGRESS').length,
        outstandingIqd: list.reduce((s, r) => s + Math.max(0, r.balanceIqd), 0),
        plannedValueIqd: list.filter((r) => r.status !== 'DONE').reduce((s, r) => s + (r.feeIqd ?? 0), 0),
      },
    };
  }

  @Post('patients/:id/dental/exams')
  async exam(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) patientId: string, @Body() dto: ExamDto) {
    await this.requireWrite(user, patientId, dto.orgId, 'DENTAL_WRITE');
    if (JSON.stringify(dto.data).length > 20_000) throw Err.bad('EXAM_TOO_LARGE');
    const e = await this.prisma.dentalExam.create({ data: { patientId, orgId: dto.orgId, dentistUserId: user.id, data: dto.data as Prisma.InputJsonValue } });
    await this.audit.record({ actorUserId: user.id, action: 'DENTAL_EXAM', resourceType: 'dental_exam', resourceId: e.id, patientId, orgId: dto.orgId });
    return e;
  }

  /** Seat a patient in a dental chair. */
  @Post('appointments/:id/chair')
  async chair(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: ChairDto) {
    const a = await this.prisma.appointment.findUnique({ where: { id } });
    if (!a) throw Err.notFound();
    if (a.doctorUserId !== user.id) await this.access.requireOrgRole(user.id, a.orgId, ['ORG_OWNER', 'RECEPTIONIST', 'NURSE']).catch(() => {
      throw Err.notFound();
    });
    const profile = await this.prisma.doctorProfile.findUnique({ where: { userId: a.doctorUserId } });
    if (profile && dto.chair > profile.chairs) throw Err.bad('NO_SUCH_CHAIR');
    return this.prisma.appointment.update({ where: { id }, data: { chair: dto.chair } });
  }

  private async ownTreatment(user: AuthUser, id: string, roles: string[] = ['ORG_OWNER', 'DOCTOR', 'DENTIST']) {
    const t = await this.prisma.dentalTreatment.findUnique({ where: { id } });
    if (!t) throw Err.notFound();
    if (t.dentistUserId !== user.id) {
      await this.access.requireOrgRole(user.id, t.orgId, roles as never).catch(() => {
        throw Err.notFound();
      });
    }
    return t;
  }
}

function withBalance<T extends { feeIqd: number | null; payments: { amountIqd: number }[] }>(t: T) {
  const paidIqd = t.payments.reduce((s, p) => s + p.amountIqd, 0);
  return { ...t, paidIqd, balanceIqd: (t.feeIqd ?? 0) - paidIqd };
}
