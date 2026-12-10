import { Body, Controller, Get, Param, ParseUUIDPipe, Post, Query } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Type } from 'class-transformer';
import { ArrayMaxSize, ArrayMinSize, IsArray, IsInt, IsOptional, IsString, IsUUID, Length, Max, MaxLength, Min, ValidateNested } from 'class-validator';
import { AccessService, CLINICIAN_ROLES } from '../access/access.service';
import { AuditService } from '../audit/audit.service';
import { CryptoService } from '../common/crypto.service';
import { AuthUser, ClientIp, CurrentUser, Err, Public } from '../common/http';
import { PrismaService, isUniqueViolation } from '../common/prisma.service';
import { NotificationService } from '../notifications/notifications';
import { findAllergyConflicts } from './allergy-check';

class ItemDto {
  @IsString() @Length(2, 150) medicationName: string;
  @IsString() @Length(2, 150) genericName: string;
  @IsOptional() @IsString() @MaxLength(150) brandName?: string;
  @IsString() @Length(1, 60) strength: string;
  @IsString() @Length(2, 60) dosageForm: string;
  @IsString() @Length(2, 60) route: string;
  @IsString() @Length(2, 120) frequency: string;
  @IsInt() @Min(1) @Max(365) durationDays: number;
  @IsInt() @Min(1) @Max(10000) quantity: number;
  @IsOptional() @IsInt() @Min(0) @Max(12) refills?: number;
  @IsOptional() @IsString() @MaxLength(500) instructions?: string;
}

class CreateRxDto {
  @IsUUID() patientId: string;
  @IsUUID() orgId: string;
  @IsOptional() @IsUUID() encounterId?: string;
  @IsArray() @ArrayMinSize(1) @ArrayMaxSize(15) @ValidateNested({ each: true }) @Type(() => ItemDto) items: ItemDto[];
  @IsOptional() @IsString() @MaxLength(1000) notes?: string;
  @IsOptional() @IsString() @MaxLength(300) chiefComplaint?: string;
  @IsOptional() @IsString() @MaxLength(300) diagnosis?: string;
  @IsOptional() @IsString() @Length(10, 500) allergyOverrideReason?: string;
  @IsOptional() @IsUUID() targetPharmacyId?: string;
  @IsString() @Length(8, 80) idempotencyKey: string;
}
class CancelRxDto {
  @IsString() @Length(5, 300) reason: string;
}
class SendDto {
  @IsUUID() pharmacyOrgId: string;
}
class LookupDto {
  @IsUUID() pharmacyOrgId: string;
  @IsString() @Length(5, 200) code: string; // QR payload ENKIDU:RX:<rx>:<token> or the rx number
  @IsOptional() @IsString() @MaxLength(100) token?: string;
}
class DispenseLine {
  @IsUUID() itemId: string;
  @IsInt() @Min(1) @Max(10000) quantity: number;
  @IsOptional() @IsString() @MaxLength(60) batchNumber?: string;
}
class DispenseDto {
  @IsUUID() pharmacyOrgId: string;
  @IsArray() @ArrayMinSize(1) @ArrayMaxSize(15) @ValidateNested({ each: true }) @Type(() => DispenseLine) lines: DispenseLine[];
  @IsOptional() @IsString() @MaxLength(1000) counselingNote?: string;
  @IsString() @Length(8, 80) idempotencyKey: string;
}

const RX_VALID_DAYS = 30;

/**
 * Electronic prescribing and pharmacy dispensing.
 * Drug–drug interaction checking is NOT performed: no licensed medication knowledge
 * base is connected yet, and the API says so explicitly (interactionCheck: "UNAVAILABLE").
 */
@ApiTags('prescriptions')
@Controller()
export class PrescriptionsController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly access: AccessService,
    private readonly audit: AuditService,
    private readonly crypto: CryptoService,
    private readonly notifications: NotificationService,
  ) {}

  @Post('prescriptions')
  async create(@CurrentUser() user: AuthUser, @Body() dto: CreateRxDto) {
    const prior = await this.prisma.prescription.findUnique({ where: { idempotencyKey: dto.idempotencyKey } });
    if (prior) {
      if (prior.prescriberUserId !== user.id) throw Err.conflict('IDEMPOTENCY_KEY_REUSED');
      return this.view(user, prior.id);
    }
    await this.access.requireVerifiedClinician(user.id);
    await this.access.requireOrgRole(user.id, dto.orgId, CLINICIAN_ROLES);
    if ((await this.access.requireChart(user, dto.patientId, 'RX_PREPARE')) !== 'GRANT') throw Err.forbidden('CLINICAL_ACCESS_REQUIRED');
    if (dto.encounterId) {
      const e = await this.prisma.encounter.findFirst({ where: { id: dto.encounterId, patientId: dto.patientId, doctorUserId: user.id } });
      if (!e) throw Err.bad('ENCOUNTER_MISMATCH');
    }
    if (dto.targetPharmacyId) await this.requirePharmacy(dto.targetPharmacyId);

    const allergies = await this.prisma.allergy.findMany({ where: { patientId: dto.patientId, retractedAt: null } });
    const conflicts = findAllergyConflicts(dto.items, allergies);
    if (conflicts.length && !dto.allergyOverrideReason) {
      throw Err.unprocessable('ALLERGY_CONFLICT', 'Medication matches a recorded allergy; confirm with allergyOverrideReason', { conflicts });
    }

    const token = this.crypto.token(16);
    try {
      const rx = await this.prisma.$transaction(async (tx) => {
        const created = await tx.prescription.create({
          data: {
            rxNumber: `RX-${new Date().toISOString().slice(2, 10).replace(/-/g, '')}-${this.crypto.randomCode(6)}`,
            patientId: dto.patientId,
            prescriberUserId: user.id,
            orgId: dto.orgId,
            encounterId: dto.encounterId,
            notes: dto.notes,
            chiefComplaint: dto.chiefComplaint?.trim() || null,
            diagnosis: dto.diagnosis?.trim() || null,
            verifyTokenHash: this.crypto.mac(token),
            verifyTokenCipher: this.crypto.encrypt(token),
            targetPharmacyId: dto.targetPharmacyId,
            allergyOverride: conflicts.length ? dto.allergyOverrideReason : null,
            idempotencyKey: dto.idempotencyKey,
            expiresAt: new Date(Date.now() + RX_VALID_DAYS * 86400_000),
            items: { create: dto.items.map((i) => ({ ...i, refills: i.refills ?? 0 })) },
          },
        });
        await this.audit.record(
          { actorUserId: user.id, action: 'RX_CREATE', resourceType: 'prescription', resourceId: created.id, patientId: dto.patientId, orgId: dto.orgId, meta: { allergyOverride: conflicts.length > 0 } },
          tx,
        );
        return created;
      });
      const p = await this.prisma.patient.findUnique({ where: { id: dto.patientId }, select: { userId: true } });
      if (p?.userId) await this.notifications.notify(p.userId, 'RX_ISSUED', 'وصفة طبية جديدة', 'صدرت لك وصفة طبية إلكترونية', { prescriptionId: rx.id });
      if (dto.targetPharmacyId) await this.notifyPharmacy(dto.targetPharmacyId, rx.id);
      return this.view(user, rx.id);
    } catch (e) {
      if (isUniqueViolation(e)) {
        const again = await this.prisma.prescription.findUnique({ where: { idempotencyKey: dto.idempotencyKey } });
        if (again?.prescriberUserId === user.id) return this.view(user, again.id);
      }
      throw e;
    }
  }

  @Get('prescriptions/:id')
  get(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @ClientIp() ip?: string) {
    return this.view(user, id, ip);
  }

  @Get('patients/:patientId/prescriptions')
  async forPatient(@CurrentUser() user: AuthUser, @Param('patientId', ParseUUIDPipe) patientId: string, @ClientIp() ip?: string) {
    await this.access.requireChart(user, patientId, 'RX_LIST', ip);
    const rows = await this.prisma.prescription.findMany({ where: { patientId }, include: { items: true }, orderBy: { createdAt: 'desc' }, take: 200 });
    return rows.map(({ verifyTokenCipher: _c, verifyTokenHash: _h, ...r }) => r);
  }

  @Post('prescriptions/:id/cancel')
  async cancel(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: CancelRxDto) {
    const rx = await this.prisma.prescription.findUnique({ where: { id } });
    if (!rx || rx.prescriberUserId !== user.id) throw Err.notFound();
    if (rx.status === 'CANCELLED' || rx.status === 'DISPENSED') throw Err.conflict('RX_NOT_CANCELLABLE');
    await this.prisma.prescription.update({ where: { id }, data: { status: 'CANCELLED', cancelReason: dto.reason, cancelledAt: new Date() } });
    await this.audit.record({ actorUserId: user.id, action: 'RX_CANCEL', resourceType: 'prescription', resourceId: id, patientId: rx.patientId, orgId: rx.orgId });
    return this.view(user, id);
  }

  /** Patient (or prescriber) sends the prescription to a chosen verified pharmacy. */
  @Post('prescriptions/:id/send')
  async send(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: SendDto) {
    const rx = await this.prisma.prescription.findUnique({ where: { id } });
    if (!rx) throw Err.notFound();
    const rel = await this.access.chartRelation(user.id, rx.patientId);
    if (!(rel === 'SELF' || rel === 'CAREGIVER' || rx.prescriberUserId === user.id)) throw Err.notFound();
    if (!['ACTIVE', 'PARTIALLY_DISPENSED'].includes(rx.status)) throw Err.conflict('RX_NOT_ACTIVE');
    await this.requirePharmacy(dto.pharmacyOrgId);
    await this.prisma.prescription.update({ where: { id }, data: { targetPharmacyId: dto.pharmacyOrgId } });
    await this.audit.record({ actorUserId: user.id, action: 'RX_SEND', resourceType: 'prescription', resourceId: id, patientId: rx.patientId, orgId: dto.pharmacyOrgId });
    await this.notifyPharmacy(dto.pharmacyOrgId, id);
    return { ok: true };
  }

  // ─────────────────────────────── Pharmacy ───────────────────────────────

  @Get('pharmacy/:orgId/queue')
  async queue(@CurrentUser() user: AuthUser, @Param('orgId', ParseUUIDPipe) orgId: string) {
    await this.access.requireOrgRole(user.id, orgId, ['PHARMACIST'], { orgTypes: ['PHARMACY', 'HOSPITAL'] });
    const rows = await this.prisma.prescription.findMany({
      where: { targetPharmacyId: orgId, status: { in: ['ACTIVE', 'PARTIALLY_DISPENSED'] }, expiresAt: { gt: new Date() } },
      orderBy: { createdAt: 'asc' },
      take: 200,
    });
    return Promise.all(rows.map((r) => this.pharmacyView(r.id)));
  }

  /** Scanning the QR on a printed prescription gives the pharmacy need-to-know access to that prescription only. */
  @Post('pharmacy/prescriptions/lookup')
  async lookup(@CurrentUser() user: AuthUser, @Body() dto: LookupDto) {
    await this.access.requireOrgRole(user.id, dto.pharmacyOrgId, ['PHARMACIST'], { orgTypes: ['PHARMACY', 'HOSPITAL'] });
    const { rxNumber, token } = parseRxCode(dto.code, dto.token);
    const rx = await this.prisma.prescription.findUnique({ where: { rxNumber } });
    if (!rx || !token || !this.crypto.macEquals(token, rx.verifyTokenHash)) throw Err.notFound('RX_NOT_FOUND');
    if (rx.targetPharmacyId && rx.targetPharmacyId !== dto.pharmacyOrgId && rx.status !== 'ACTIVE') {
      throw Err.conflict('RX_HELD_BY_OTHER_PHARMACY');
    }
    if (rx.targetPharmacyId !== dto.pharmacyOrgId) {
      await this.prisma.prescription.update({ where: { id: rx.id }, data: { targetPharmacyId: dto.pharmacyOrgId } });
    }
    await this.audit.record({ actorUserId: user.id, action: 'RX_PHARMACY_LOOKUP', resourceType: 'prescription', resourceId: rx.id, patientId: rx.patientId, orgId: dto.pharmacyOrgId });
    return this.pharmacyView(rx.id);
  }

  /**
   * Dispensing is atomic: the prescription row is locked, remaining quantities are
   * checked against everything already dispensed, and each line carries an
   * idempotency key so a retried request after a dropped connection is harmless.
   */
  @Post('pharmacy/prescriptions/:id/dispense')
  async dispense(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: DispenseDto) {
    await this.access.requireOrgRole(user.id, dto.pharmacyOrgId, ['PHARMACIST'], { orgTypes: ['PHARMACY', 'HOSPITAL'] });
    const already = await this.prisma.dispense.findUnique({ where: { idempotencyKey: `${dto.idempotencyKey}:${dto.lines[0].itemId}` } });
    if (already) return this.pharmacyView(id);

    try {
      await this.dispenseTx(user, id, dto);
    } catch (e) {
      // A concurrent retry with the same key won the race: the dispense already happened once.
      if (isUniqueViolation(e)) return this.pharmacyView(id);
      throw e;
    }
    return this.pharmacyView(id);
  }

  private async dispenseTx(user: AuthUser, id: string, dto: DispenseDto) {
    await this.prisma.$transaction(async (tx) => {
      const locked = await tx.$queryRaw<{ id: string }[]>`SELECT id FROM prescriptions WHERE id = ${id}::uuid FOR UPDATE`;
      if (!locked.length) throw Err.notFound();
      const rx = await tx.prescription.findUniqueOrThrow({ where: { id }, include: { items: { include: { dispenses: true } } } });
      if (rx.targetPharmacyId !== dto.pharmacyOrgId) throw Err.notFound('RX_NOT_FOUND');
      if (rx.status === 'CANCELLED') throw Err.conflict('RX_CANCELLED');
      if (rx.status === 'DISPENSED') throw Err.conflict('RX_ALREADY_DISPENSED');
      if (rx.expiresAt < new Date()) throw Err.conflict('RX_EXPIRED');

      const seen = new Set<string>();
      for (const line of dto.lines) {
        if (seen.has(line.itemId)) throw Err.bad('DUPLICATE_LINE');
        seen.add(line.itemId);
        const item = rx.items.find((i) => i.id === line.itemId);
        if (!item) throw Err.bad('ITEM_NOT_IN_PRESCRIPTION');
        const remaining = remainingQty(item);
        if (line.quantity > remaining) throw Err.conflict('QUANTITY_EXCEEDS_REMAINING', undefined, { itemId: item.id, remaining });
        await tx.dispense.create({
          data: {
            prescriptionItemId: item.id,
            pharmacyOrgId: dto.pharmacyOrgId,
            pharmacistUserId: user.id,
            quantity: line.quantity,
            batchNumber: line.batchNumber,
            counselingNote: dto.counselingNote,
            idempotencyKey: `${dto.idempotencyKey}:${item.id}`,
          },
        });
      }
      const fresh = await tx.prescriptionItem.findMany({ where: { prescriptionId: id }, include: { dispenses: true } });
      const done = fresh.every((i) => remainingQty(i) === 0);
      await tx.prescription.update({ where: { id }, data: { status: done ? 'DISPENSED' : 'PARTIALLY_DISPENSED' } });
      await this.audit.record({ actorUserId: user.id, action: 'RX_DISPENSE', resourceType: 'prescription', resourceId: id, patientId: rx.patientId, orgId: dto.pharmacyOrgId, meta: { lines: dto.lines.length, complete: done } }, tx);
    });
  }

  /** Anyone holding the paper prescription can confirm it is genuine — without seeing who it is for. */
  @Public()
  @Get('public/prescriptions/verify')
  async verify(@Query('code') code: string, @Query('token') token?: string) {
    const parsed = parseRxCode(code ?? '', token);
    const rx = parsed.rxNumber ? await this.prisma.prescription.findUnique({ where: { rxNumber: parsed.rxNumber }, include: { items: { select: { id: true } } } }) : null;
    if (!rx || !parsed.token || !this.crypto.macEquals(parsed.token, rx.verifyTokenHash)) return { valid: false };
    const doctor = await this.prisma.doctorProfile.findUnique({ where: { userId: rx.prescriberUserId }, include: { user: { select: { fullNameAr: true } } } });
    return {
      valid: true,
      rxNumber: rx.rxNumber,
      status: rx.status,
      issuedAt: rx.createdAt,
      expiresAt: rx.expiresAt,
      prescriber: doctor ? { name: doctor.user.fullNameAr, specialty: doctor.specialty, verified: doctor.verificationStatus === 'VERIFIED' } : null,
      itemCount: rx.items.length,
    };
  }

  // ─────────────────────────────── helpers ───────────────────────────────

  private async view(user: AuthUser, id: string, ip?: string) {
    const rx = await this.prisma.prescription.findUnique({ where: { id }, include: { items: { include: { dispenses: true } } } });
    if (!rx) throw Err.notFound();
    if (rx.prescriberUserId !== user.id) await this.access.requireChart(user, rx.patientId, 'RX_READ', ip);
    const [patient, prescriber, org] = await Promise.all([
      this.prisma.patient.findUniqueOrThrow({ where: { id: rx.patientId }, select: { enkiduId: true, firstNameAr: true, lastNameAr: true, firstNameEn: true, lastNameEn: true, sex: true, birthDate: true, birthDateEstimated: true } }),
      this.prisma.doctorProfile.findUnique({ where: { userId: rx.prescriberUserId }, include: { user: { select: { fullNameAr: true, fullNameEn: true } } } }),
      this.prisma.organization.findUnique({ where: { id: rx.orgId }, select: { nameAr: true, nameEn: true, address: true, city: true, governorate: true, phone: true } }),
    ]);
    const token = this.crypto.decrypt(rx.verifyTokenCipher);
    const { verifyTokenCipher: _c, verifyTokenHash: _h, ...rest } = rx;
    return {
      ...rest,
      items: rx.items.map(({ dispenses, ...i }) => ({ ...i, dispensedQuantity: dispenses.reduce((s, d) => s + d.quantity, 0), remainingQuantity: remainingQty({ ...i, dispenses }) })),
      patient,
      prescriber: prescriber && { name: prescriber.user.fullNameAr, nameEn: prescriber.user.fullNameEn, specialty: prescriber.specialty, licenseNumber: prescriber.licenseNumber },
      org,
      qrPayload: `ENKIDU:RX:${rx.rxNumber}:${token}`,
      interactionCheck: 'UNAVAILABLE',
    };
  }

  /** Minimum necessary for dispensing: identity, age, sex, allergies and the items. No diagnoses or history. */
  private async pharmacyView(id: string) {
    const rx = await this.prisma.prescription.findUniqueOrThrow({ where: { id }, include: { items: { include: { dispenses: true } } } });
    const [patient, allergies, prescriber] = await Promise.all([
      this.prisma.patient.findUniqueOrThrow({ where: { id: rx.patientId }, select: { firstNameAr: true, lastNameAr: true, sex: true, birthDate: true } }),
      this.prisma.allergy.findMany({ where: { patientId: rx.patientId, retractedAt: null }, select: { substance: true, severity: true, source: true } }),
      this.prisma.user.findUnique({ where: { id: rx.prescriberUserId }, select: { fullNameAr: true } }),
    ]);
    return {
      id: rx.id,
      rxNumber: rx.rxNumber,
      status: rx.status,
      createdAt: rx.createdAt,
      expiresAt: rx.expiresAt,
      notes: rx.notes,
      prescriberName: prescriber?.fullNameAr,
      patient,
      allergies,
      items: rx.items.map(({ dispenses, ...i }) => ({ ...i, dispensedQuantity: dispenses.reduce((s, d) => s + d.quantity, 0), remainingQuantity: remainingQty({ ...i, dispenses }) })),
    };
  }

  private async requirePharmacy(orgId: string) {
    const org = await this.prisma.organization.findFirst({ where: { id: orgId, status: 'VERIFIED', type: { in: ['PHARMACY', 'HOSPITAL'] } } });
    if (!org) throw Err.bad('PHARMACY_INVALID');
    return org;
  }

  private async notifyPharmacy(orgId: string, rxId: string) {
    const staff = await this.prisma.membership.findMany({ where: { orgId, role: 'PHARMACIST', active: true }, select: { userId: true } });
    await this.notifications.notifyMany(staff.map((s) => s.userId), 'RX_RECEIVED', 'وصفة واردة', 'وصلت وصفة إلكترونية جديدة إلى الصيدلية', { prescriptionId: rxId });
  }
}

export function remainingQty(item: { quantity: number; refills: number; dispenses: { quantity: number }[] }) {
  const allowed = item.quantity * (1 + item.refills);
  return allowed - item.dispenses.reduce((s, d) => s + d.quantity, 0);
}

export function parseRxCode(code: string, token?: string): { rxNumber: string; token?: string } {
  const m = /^ENKIDU:RX:(RX-[0-9]{6}-[0-9A-Z]{6}):([A-Za-z0-9_-]+)$/.exec(code.trim());
  if (m) return { rxNumber: m[1], token: m[2] };
  return { rxNumber: code.trim(), token };
}
