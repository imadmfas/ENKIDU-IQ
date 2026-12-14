import { Body, Controller, Delete, Get, HttpCode, Param, ParseUUIDPipe, Patch, Post, Put, Query } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { InvestigationKind, InvestigationStatus } from '@prisma/client';
import { ArrayMaxSize, IsArray, IsBoolean, IsDateString, IsEnum, IsIn, IsInt, IsOptional, IsString, IsUUID, Length, Matches, Max, MaxLength, Min } from 'class-validator';
import { AccessService, CLINICIAN_ROLES } from '../access/access.service';
import { AuditService } from '../audit/audit.service';
import { AuthUser, CurrentUser, Err } from '../common/http';
import { baghdadDayRange, fromBaghdad, isValidDateStr, toBaghdad } from '../common/iraq';
import { PrismaService } from '../common/prisma.service';
import { NotificationService } from '../notifications/notifications';
import { clinicInsights } from './insights';

class SettingsDto {
  @IsOptional() @IsBoolean() autoAcceptBookings?: boolean;
  @IsOptional() @IsInt() @Min(0) @Max(10_000_000) consultationFeeIqd?: number;
  @IsOptional() @IsInt() @Min(1) @Max(20) chairs?: number;
  @IsOptional() @IsBoolean() shareReasonWithStaff?: boolean;
}
class ClosureDto {
  @IsDateString() fromDate: string;
  @IsDateString() toDate: string;
  @IsOptional() @IsString() @MaxLength(200) reason?: string;
}
class AgendaDto {
  @IsIn(['SURGERY', 'MEETING', 'CALL', 'OTHER']) kind: string;
  @IsString() @Length(2, 200) title: string;
  @IsOptional() @IsString() @MaxLength(200) location?: string;
  @IsDateString() at: string;
  @IsOptional() @IsInt() @Min(0) @Max(10_080) remindMinutes?: number;
  @IsOptional() @IsString() @MaxLength(1000) notes?: string;
}
class InvestigationDto {
  @IsUUID() orgId: string;
  @IsEnum(InvestigationKind) kind: InvestigationKind;
  @IsString() @Length(2, 200) name: string;
  @IsOptional() @IsBoolean() urgent?: boolean;
  @IsOptional() @IsUUID() encounterId?: string;
  /** Lab or imaging centre to send the order to instantly. */
  @IsOptional() @IsUUID() targetOrgId?: string;
  @IsOptional() @IsString() @MaxLength(500) notes?: string;
}
class InvestigationUpdateDto {
  @IsOptional() @IsEnum(InvestigationStatus) status?: InvestigationStatus;
  @IsOptional() @IsString() @MaxLength(2000) resultSummary?: string;
  @IsOptional() @IsUUID() resultDocumentId?: string;
  /** Images, DICOM slices or reports to add to the order. */
  @IsOptional() @IsArray() @ArrayMaxSize(60) @IsUUID('4', { each: true }) documentIds?: string[];
}
class ExpenseDto {
  @Matches(/^\d{4}-(0[1-9]|1[0-2])$/) period: string;
  @IsIn(['RENT', 'ELECTRICITY', 'SALARIES', 'SUPPLIES', 'DENTAL_LAB', 'MAINTENANCE', 'OTHER']) category: string;
  @IsInt() @Min(1) @Max(1_000_000_000) amountIqd: number;
  @IsOptional() @IsString() @MaxLength(300) note?: string;
}

const CLINIC_OWNERS = ['ORG_OWNER', 'DOCTOR', 'DENTIST'] as const;
/** Staff of a lab or imaging centre who receive and fulfil orders. */
const CENTRE_ROLES = ['ORG_OWNER', 'LAB_MANAGER', 'LAB_TECH', 'RADIOLOGIST', 'RECEPTIONIST'] as const;

/**
 * The doctor's clinic cockpit: live patient flow, requests, investigations,
 * agenda, closures and the clinic's own accounts with smart analysis.
 */
@ApiTags('clinic')
@Controller()
export class ClinicController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly access: AccessService,
    private readonly audit: AuditService,
    private readonly notifications: NotificationService,
  ) {}

  // ───────────────────────────── Live board ─────────────────────────────

  @Get('clinic/board')
  async board(@CurrentUser() user: AuthUser, @Query('date') date?: string) {
    const profile = await this.access.requireVerifiedClinician(user.id);
    const day = date && isValidDateStr(date) ? date : toBaghdad(new Date()).dateStr;
    const { from, to } = baghdadDayRange(day);
    const dental = profile.kind === 'DENTIST';
    const [dentalPaid, sessionsDone] = dental
      ? await Promise.all([
          this.prisma.dentalPayment.aggregate({ where: { treatment: { dentistUserId: user.id }, createdAt: { gte: from, lt: to } }, _sum: { amountIqd: true } }),
          this.prisma.dentalTreatment.count({ where: { dentistUserId: user.id, updatedAt: { gte: from, lt: to }, sessionsDone: { gt: 0 } } }),
        ])
      : [null, 0];
    const [visits, requests, openInv, readyInv, agenda] = await Promise.all([
      this.prisma.appointment.findMany({
        where: { doctorUserId: user.id, startsAt: { gte: from, lt: to }, status: { notIn: ['REQUESTED', 'WAITLISTED'] } },
        include: { patient: { select: { id: true, enkiduId: true, firstNameAr: true, lastNameAr: true, sex: true, birthDate: true, phone: true, bloodType: true } }, org: { select: { id: true, nameAr: true } } },
        orderBy: { startsAt: 'asc' },
      }),
      this.prisma.appointment.findMany({
        where: { doctorUserId: user.id, status: { in: ['REQUESTED', 'WAITLISTED'] }, startsAt: { gte: baghdadDayRange(toBaghdad(new Date()).dateStr).from } },
        include: { patient: { select: { id: true, enkiduId: true, firstNameAr: true, lastNameAr: true, sex: true, birthDate: true, phone: true } }, org: { select: { nameAr: true } } },
        orderBy: { startsAt: 'asc' },
      }),
      this.prisma.investigationOrder.count({ where: { orderedById: user.id, status: { in: ['ORDERED', 'IN_PROGRESS'] } } }),
      this.prisma.investigationOrder.count({ where: { orderedById: user.id, status: 'RESULT_READY' } }),
      this.prisma.agendaItem.findMany({ where: { doctorUserId: user.id, doneAt: null, at: { gte: from, lt: new Date(to.getTime() + 7 * 86400_000) } }, orderBy: { at: 'asc' }, take: 10 }),
    ]);
    const waits = visits.filter((v) => v.arrivedAt).map((v) => ((v.examStartedAt ?? new Date()).getTime() - v.arrivedAt!.getTime()) / 60_000);
    const count = (s: string) => visits.filter((v) => v.status === s).length;
    return {
      date: day,
      kind: profile.kind,
      chairs: profile.chairs,
      stats: {
        total: visits.length,
        booked: count('BOOKED'),
        waiting: count('CHECKED_IN'),
        inExam: count('IN_EXAM'),
        completed: count('COMPLETED'),
        noShow: count('NO_SHOW'),
        cancelled: count('CANCELLED'),
        avgWaitMinutes: waits.length ? Math.round(waits.reduce((a, b) => a + b, 0) / waits.length) : null,
        revenuePaidIqd: visits.filter((v) => v.paid).reduce((s, v) => s + (v.feeIqd ?? 0), 0) + (dentalPaid?._sum.amountIqd ?? 0),
        treatmentPaymentsIqd: dentalPaid?._sum.amountIqd ?? 0,
        treatmentSessions: sessionsDone,
        revenueUnpaidIqd: visits.filter((v) => !v.paid && ['CHECKED_IN', 'IN_EXAM', 'COMPLETED'].includes(v.status)).reduce((s, v) => s + (v.feeIqd ?? 0), 0),
        pendingRequests: requests.filter((r) => r.status === 'REQUESTED').length,
        waitlisted: requests.filter((r) => r.status === 'WAITLISTED').length,
        investigationsOpen: openInv,
        resultsReady: readyInv,
      },
      visits,
      requests,
      agenda,
    };
  }

  // ───────────────────────── Settings & closures ─────────────────────────

  @Get('doctors/me/settings')
  async settings(@CurrentUser() user: AuthUser) {
    const p = await this.access.requireVerifiedClinician(user.id);
    return { autoAcceptBookings: p.autoAcceptBookings, consultationFeeIqd: p.consultationFeeIqd, chairs: p.chairs, kind: p.kind, shareReasonWithStaff: p.shareReasonWithStaff };
  }

  @Put('doctors/me/settings')
  async saveSettings(@CurrentUser() user: AuthUser, @Body() dto: SettingsDto) {
    await this.access.requireVerifiedClinician(user.id);
    const p = await this.prisma.doctorProfile.update({ where: { userId: user.id }, data: dto });
    return { autoAcceptBookings: p.autoAcceptBookings, consultationFeeIqd: p.consultationFeeIqd, chairs: p.chairs, kind: p.kind, shareReasonWithStaff: p.shareReasonWithStaff };
  }

  @Get('doctors/me/closures')
  closures(@CurrentUser() user: AuthUser) {
    return this.prisma.clinicClosure.findMany({ where: { doctorUserId: user.id, toDate: { gte: new Date(toBaghdad(new Date()).dateStr) } }, orderBy: { fromDate: 'asc' } });
  }

  @Post('doctors/me/closures')
  async addClosure(@CurrentUser() user: AuthUser, @Body() dto: ClosureDto) {
    await this.access.requireVerifiedClinician(user.id);
    if (dto.toDate < dto.fromDate) throw Err.bad('INVALID_RANGE');
    const c = await this.prisma.clinicClosure.create({ data: { doctorUserId: user.id, fromDate: new Date(dto.fromDate), toDate: new Date(dto.toDate), reason: dto.reason } });
    // Existing bookings inside the closure are not cancelled silently: they are returned for the doctor to handle.
    const affected = await this.prisma.appointment.count({
      where: { doctorUserId: user.id, status: { in: ['REQUESTED', 'BOOKED'] }, startsAt: { gte: fromBaghdad(dto.fromDate.slice(0, 10), 0), lt: fromBaghdad(dto.toDate.slice(0, 10), 24 * 60) } },
    });
    return { ...c, affectedAppointments: affected };
  }

  @Delete('doctors/me/closures/:id')
  @HttpCode(204)
  async removeClosure(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    const r = await this.prisma.clinicClosure.deleteMany({ where: { id, doctorUserId: user.id } });
    if (!r.count) throw Err.notFound();
  }

  // ─────────────────────────────── Agenda ───────────────────────────────

  @Get('doctors/me/agenda')
  agenda(@CurrentUser() user: AuthUser) {
    return this.prisma.agendaItem.findMany({ where: { doctorUserId: user.id, OR: [{ doneAt: null }, { at: { gte: new Date(Date.now() - 7 * 86400_000) } }] }, orderBy: { at: 'asc' }, take: 100 });
  }

  @Post('doctors/me/agenda')
  async addAgenda(@CurrentUser() user: AuthUser, @Body() dto: AgendaDto) {
    await this.access.requireVerifiedClinician(user.id);
    return this.prisma.agendaItem.create({ data: { ...dto, at: new Date(dto.at), doctorUserId: user.id } });
  }

  @Patch('doctors/me/agenda/:id/done')
  async agendaDone(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    const r = await this.prisma.agendaItem.updateMany({ where: { id, doctorUserId: user.id }, data: { doneAt: new Date() } });
    if (!r.count) throw Err.notFound();
    return { ok: true };
  }

  @Delete('doctors/me/agenda/:id')
  @HttpCode(204)
  async removeAgenda(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    const r = await this.prisma.agendaItem.deleteMany({ where: { id, doctorUserId: user.id } });
    if (!r.count) throw Err.notFound();
  }

  // ──────────────────────────── Investigations ────────────────────────────

  @Post('patients/:id/investigations')
  async order(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) patientId: string, @Body() dto: InvestigationDto) {
    await this.access.requireVerifiedClinician(user.id);
    await this.access.requireOrgRole(user.id, dto.orgId, CLINICIAN_ROLES);
    if ((await this.access.requireChart(user, patientId, 'INVESTIGATION_ORDER')) !== 'GRANT') throw Err.forbidden('CLINICAL_ACCESS_REQUIRED');
    let target: { id: string; nameAr: string; type: string } | null = null;
    if (dto.targetOrgId) {
      target = await this.prisma.organization.findFirst({ where: { id: dto.targetOrgId, status: 'VERIFIED', type: { in: ['LABORATORY', 'RADIOLOGY', 'HOSPITAL'] } }, select: { id: true, nameAr: true, type: true } });
      if (!target) throw Err.bad('TARGET_CENTRE_INVALID');
    }
    const o = await this.prisma.investigationOrder.create({
      data: { patientId, orderedById: user.id, orgId: dto.orgId, kind: dto.kind, name: dto.name, urgent: dto.urgent ?? false, encounterId: dto.encounterId, targetOrgId: target?.id, notes: dto.notes },
    });
    await this.audit.record({ actorUserId: user.id, action: 'INVESTIGATION_ORDER', resourceType: 'investigation', resourceId: o.id, patientId, orgId: dto.orgId, ...(target ? { meta: { targetOrgId: target.id } } : {}) });
    if (target) {
      // The centre's staff get access to this patient's file for 30 days and an instant alert.
      const staff = await this.prisma.membership.findMany({ where: { orgId: target.id, active: true, role: { in: [...CENTRE_ROLES] } }, select: { userId: true } });
      const expiresAt = new Date(Date.now() + 30 * 86_400_000);
      for (const m of staff) {
        await this.prisma.careGrant.create({ data: { patientId, granteeUserId: m.userId, orgId: target.id, source: 'REFERRAL', expiresAt } });
      }
      const p = await this.prisma.patient.findUnique({ where: { id: patientId }, select: { firstNameAr: true, lastNameAr: true } });
      await this.notifications.notifyMany(
        staff.map((m) => m.userId),
        'INVESTIGATION_INCOMING',
        dto.urgent ? 'طلب عاجل جديد' : 'طلب جديد',
        `${dto.name} — ${p?.firstNameAr ?? ''} ${p?.lastNameAr ?? ''}`,
        { investigationId: o.id },
      );
    }
    return o;
  }

  /** Orders sent to a lab or imaging centre, for its staff. */
  @Get('orgs/:orgId/incoming-investigations')
  async incoming(@CurrentUser() user: AuthUser, @Param('orgId', ParseUUIDPipe) orgId: string, @Query('status') status?: string) {
    await this.access.requireOrgRole(user.id, orgId, [...CENTRE_ROLES]);
    const where = status === 'done' ? { status: { in: ['RESULT_READY', 'REVIEWED', 'CANCELLED'] as InvestigationStatus[] } } : { status: { in: ['ORDERED', 'IN_PROGRESS'] as InvestigationStatus[] } };
    const rows = await this.prisma.investigationOrder.findMany({ where: { targetOrgId: orgId, ...where }, orderBy: [{ urgent: 'desc' }, { createdAt: status === 'done' ? 'desc' : 'asc' }], take: 200 });
    const patients = await this.prisma.patient.findMany({ where: { id: { in: [...new Set(rows.map((r) => r.patientId))] } }, select: { id: true, firstNameAr: true, lastNameAr: true, enkiduId: true, sex: true, birthDate: true } });
    const doctors = await this.prisma.user.findMany({ where: { id: { in: [...new Set(rows.map((r) => r.orderedById))] } }, select: { id: true, fullNameAr: true } });
    const clinics = await this.prisma.organization.findMany({ where: { id: { in: [...new Set(rows.map((r) => r.orgId))] } }, select: { id: true, nameAr: true } });
    return rows.map((r) => ({
      ...r,
      patient: patients.find((p) => p.id === r.patientId),
      doctorName: doctors.find((d) => d.id === r.orderedById)?.fullNameAr,
      clinicName: clinics.find((c) => c.id === r.orgId)?.nameAr,
    }));
  }

  /** Verified lab and imaging centres a doctor can send orders to. */
  @Get('investigations/centres')
  async centres(@Query('kind') kind?: string, @Query('governorate') governorate?: string) {
    const types = kind === 'LAB' ? ['LABORATORY', 'HOSPITAL'] : ['RADIOLOGY', 'HOSPITAL'];
    return this.prisma.organization.findMany({
      where: { status: 'VERIFIED', type: { in: types as ('LABORATORY' | 'RADIOLOGY' | 'HOSPITAL')[] }, ...(governorate ? { governorate } : {}) },
      select: { id: true, nameAr: true, type: true, governorate: true, city: true },
      orderBy: { nameAr: 'asc' },
      take: 200,
    });
  }

  @Get('patients/:id/investigations')
  async forPatient(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) patientId: string) {
    await this.access.requireChart(user, patientId, 'INVESTIGATION_LIST');
    return this.prisma.investigationOrder.findMany({ where: { patientId }, orderBy: { createdAt: 'desc' } });
  }

  /** The doctor's tracker: everything ordered, newest results first. */
  @Get('clinic/investigations')
  async mine(@CurrentUser() user: AuthUser, @Query('status') status?: string) {
    await this.access.requireVerifiedClinician(user.id);
    const where =
      status === 'open' ? { status: { in: ['ORDERED', 'IN_PROGRESS', 'RESULT_READY'] as InvestigationStatus[] } } : status === 'ready' ? { status: 'RESULT_READY' as InvestigationStatus } : {};
    const rows = await this.prisma.investigationOrder.findMany({ where: { orderedById: user.id, ...where }, orderBy: [{ updatedAt: 'desc' }], take: 200 });
    const patients = await this.prisma.patient.findMany({ where: { id: { in: [...new Set(rows.map((r) => r.patientId))] } }, select: { id: true, firstNameAr: true, lastNameAr: true, enkiduId: true } });
    return rows.map((r) => ({ ...r, patient: patients.find((p) => p.id === r.patientId) }));
  }

  /** Ordering doctor, or lab/imaging staff who hold a grant for the patient, update the order. */
  @Patch('investigations/:id')
  async updateInvestigation(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: InvestigationUpdateDto) {
    const o = await this.prisma.investigationOrder.findUnique({ where: { id } });
    if (!o) throw Err.notFound();
    const isOrderer = o.orderedById === user.id;
    if (!isOrderer) {
      const rel = await this.access.chartRelation(user.id, o.patientId);
      const labStaff = await this.prisma.membership.findFirst({
        where: { userId: user.id, active: true, role: { in: [...CENTRE_ROLES] }, org: { status: 'VERIFIED' }, ...(o.targetOrgId ? { orgId: o.targetOrgId } : { role: { in: ['LAB_MANAGER', 'LAB_TECH', 'RADIOLOGIST'] } }) },
      });
      if (rel !== 'GRANT' || !labStaff) throw Err.notFound();
      if (dto.status === 'REVIEWED' || dto.status === 'CANCELLED') throw Err.forbidden('ORDERING_DOCTOR_ONLY');
    }
    if (dto.resultDocumentId) {
      const doc = await this.prisma.medicalDocument.findFirst({ where: { id: dto.resultDocumentId, patientId: o.patientId } });
      if (!doc) throw Err.bad('DOCUMENT_INVALID');
    }
    if (dto.documentIds?.length) {
      const n = await this.prisma.medicalDocument.count({ where: { id: { in: dto.documentIds }, patientId: o.patientId } });
      if (n !== new Set(dto.documentIds).size) throw Err.bad('DOCUMENT_INVALID');
    }
    const status = dto.status ?? (dto.resultSummary || dto.resultDocumentId || dto.documentIds?.length ? 'RESULT_READY' : o.status);
    const updated = await this.prisma.investigationOrder.update({
      where: { id },
      data: {
        status,
        resultSummary: dto.resultSummary ?? undefined,
        resultDocumentId: dto.resultDocumentId ?? dto.documentIds?.[0] ?? undefined,
        documentIds: dto.documentIds?.length ? [...new Set([...o.documentIds, ...dto.documentIds])] : undefined,
      },
    });
    await this.audit.record({ actorUserId: user.id, action: 'INVESTIGATION_UPDATE', resourceType: 'investigation', resourceId: id, patientId: o.patientId, meta: { status } });
    if (!isOrderer && status === 'RESULT_READY') {
      await this.notifications.notify(o.orderedById, 'RESULT_READY', 'نتيجة فحص جاهزة', `وصلت نتيجة: ${o.name}`, { investigationId: id });
    }
    return updated;
  }

  // ─────────────────────────── Clinic accounts ───────────────────────────

  @Get('clinic/:orgId/expenses')
  async expenses(@CurrentUser() user: AuthUser, @Param('orgId', ParseUUIDPipe) orgId: string, @Query('period') period?: string) {
    await this.access.requireOrgRole(user.id, orgId, [...CLINIC_OWNERS]);
    return this.prisma.clinicExpense.findMany({ where: { orgId, ...(period ? { period } : {}) }, orderBy: [{ period: 'desc' }, { createdAt: 'desc' }], take: 300 });
  }

  @Post('clinic/:orgId/expenses')
  async addExpense(@CurrentUser() user: AuthUser, @Param('orgId', ParseUUIDPipe) orgId: string, @Body() dto: ExpenseDto) {
    await this.access.requireOrgRole(user.id, orgId, [...CLINIC_OWNERS]);
    return this.prisma.clinicExpense.create({ data: { ...dto, orgId, createdById: user.id } });
  }

  @Delete('clinic/:orgId/expenses/:id')
  @HttpCode(204)
  async removeExpense(@CurrentUser() user: AuthUser, @Param('orgId', ParseUUIDPipe) orgId: string, @Param('id', ParseUUIDPipe) id: string) {
    await this.access.requireOrgRole(user.id, orgId, [...CLINIC_OWNERS]);
    const r = await this.prisma.clinicExpense.deleteMany({ where: { id, orgId } });
    if (!r.count) throw Err.notFound();
  }

  /** Monthly clinic statement plus the smart analysis. */
  @Get('clinic/:orgId/finance')
  async finance(@CurrentUser() user: AuthUser, @Param('orgId', ParseUUIDPipe) orgId: string, @Query('period') period?: string) {
    await this.access.requireOrgRole(user.id, orgId, [...CLINIC_OWNERS]);
    const p = period && /^\d{4}-(0[1-9]|1[0-2])$/.test(period) ? period : toBaghdad(new Date()).period;
    const month = await this.monthFigures(orgId, p);
    const [y, m] = p.split('-').map(Number);
    const prevPeriod = `${m === 1 ? y - 1 : y}-${String(m === 1 ? 12 : m - 1).padStart(2, '0')}`;
    const previous = await this.monthFigures(orgId, prevPeriod);
    const now = toBaghdad(new Date());
    const daysInMonth = new Date(Date.UTC(y, m, 0)).getUTCDate();
    const elapsedDays = p === now.period ? now.day : p < now.period ? daysInMonth : 0;
    return { period: p, ...month, previous: { period: prevPeriod, revenueIqd: previous.revenueIqd, expensesIqd: previous.expensesIqd, netIqd: previous.netIqd }, insights: clinicInsights({ ...month, previous, daysInMonth, elapsedDays }) };
  }

  private async monthFigures(orgId: string, period: string) {
    const from = fromBaghdad(`${period}-01`, 0);
    const [y, m] = period.split('-').map(Number);
    const to = fromBaghdad(`${m === 12 ? y + 1 : y}-${String(m === 12 ? 1 : m + 1).padStart(2, '0')}-01`, 0);
    const [visits, expenses, treatmentPaid] = await Promise.all([
      this.prisma.appointment.findMany({ where: { orgId, startsAt: { gte: from, lt: to } }, select: { status: true, feeIqd: true, paid: true, arrivedAt: true, examStartedAt: true, visitType: true } }),
      this.prisma.clinicExpense.findMany({ where: { orgId, period } }),
      this.prisma.dentalPayment.aggregate({ where: { orgId, createdAt: { gte: from, lt: to } }, _sum: { amountIqd: true } }),
    ]);
    const seen = visits.filter((v) => v.status === 'COMPLETED');
    const treatmentRevenueIqd = treatmentPaid._sum.amountIqd ?? 0; // dental instalments
    const revenueIqd = visits.filter((v) => v.paid).reduce((s, v) => s + (v.feeIqd ?? 0), 0) + treatmentRevenueIqd;
    const unpaidIqd = seen.filter((v) => !v.paid).reduce((s, v) => s + (v.feeIqd ?? 0), 0);
    const byCategory: Record<string, number> = {};
    for (const e of expenses) byCategory[e.category] = (byCategory[e.category] ?? 0) + e.amountIqd;
    const expensesIqd = Object.values(byCategory).reduce((a, b) => a + b, 0);
    const booked = visits.filter((v) => !['REQUESTED', 'WAITLISTED', 'CANCELLED'].includes(v.status)).length;
    const waits = visits.filter((v) => v.arrivedAt && v.examStartedAt).map((v) => (v.examStartedAt!.getTime() - v.arrivedAt!.getTime()) / 60_000);
    return {
      visits: booked,
      completedVisits: seen.length,
      noShows: visits.filter((v) => v.status === 'NO_SHOW').length,
      paidVisits: visits.filter((v) => v.paid).length,
      revenueIqd,
      treatmentRevenueIqd,
      unpaidIqd,
      expensesIqd,
      expensesByCategory: byCategory,
      netIqd: revenueIqd - expensesIqd,
      avgWaitMinutes: waits.length ? Math.round(waits.reduce((a, b) => a + b, 0) / waits.length) : null,
    };
  }
}
