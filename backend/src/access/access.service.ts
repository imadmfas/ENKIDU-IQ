import { Injectable } from '@nestjs/common';
import { OrgRole, OrgType } from '@prisma/client';
import { AuditService } from '../audit/audit.service';
import { AuthUser, Err } from '../common/http';
import { PrismaService } from '../common/prisma.service';

/** DESK: reception may book and queue the patient but never sees the chart. */
export type ChartRelation = 'SELF' | 'CAREGIVER' | 'GRANT' | 'DESK';

export const CLINICIAN_ROLES: OrgRole[] = ['DOCTOR', 'DENTIST'];
export const CARE_TEAM_ROLES: OrgRole[] = ['DOCTOR', 'DENTIST', 'NURSE', 'RADIOLOGIST', 'LAB_MANAGER', 'LAB_TECH', 'PHARMACIST'];

/**
 * Single place where authorisation decisions about patients and organisations are made.
 * Principles:
 *  - Platform/administrative roles never imply access to clinical records.
 *  - Clinicians reach a chart only through an explicit, expiring CareGrant
 *    (appointment, QR share, patient grant, referral, registration or audited emergency).
 *  - Knowing a patient's Enkidu ID grants nothing.
 */
@Injectable()
export class AccessService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly audit: AuditService,
  ) {}

  async chartRelation(userId: string, patientId: string): Promise<ChartRelation | null> {
    const patient = await this.prisma.patient.findUnique({ where: { id: patientId }, select: { userId: true } });
    if (!patient) return null;
    if (patient.userId === userId) return 'SELF';
    const cg = await this.prisma.patientCaregiver.findFirst({
      where: { patientId, caregiverUserId: userId, revokedAt: null },
      select: { id: true },
    });
    if (cg) return 'CAREGIVER';
    const grants = await this.prisma.careGrant.findMany({
      where: { patientId, granteeUserId: userId, revokedAt: null, expiresAt: { gt: new Date() } },
      select: { scope: true },
    });
    if (grants.some((g) => g.scope === 'CLINICAL')) return 'GRANT';
    return grants.length ? 'DESK' : null;
  }

  /** Throws 404 (not 403) when there is no relation, so record existence is not disclosed. */
  async requireChart(user: AuthUser, patientId: string, action: string, ip?: string): Promise<ChartRelation> {
    const rel = await this.chartRelation(user.id, patientId);
    if (!rel || rel === 'DESK') throw Err.notFound('PATIENT_NOT_FOUND');
    if (rel === 'GRANT') {
      await this.audit.record({ actorUserId: user.id, action, resourceType: 'patient', resourceId: patientId, patientId, ip });
    }
    return rel;
  }

  /** Patient themself or an authorised caregiver (for actions taken on the patient's behalf). */
  async requirePatientOrCaregiver(user: AuthUser, patientId: string) {
    const rel = await this.chartRelation(user.id, patientId);
    if (rel !== 'SELF' && rel !== 'CAREGIVER') throw Err.notFound('PATIENT_NOT_FOUND');
    return rel;
  }

  async myPatientId(userId: string): Promise<string | null> {
    const p = await this.prisma.patient.findUnique({ where: { userId }, select: { id: true } });
    return p?.id ?? null;
  }

  async verifiedClinician(userId: string) {
    const profile = await this.prisma.doctorProfile.findUnique({ where: { userId } });
    return profile?.verificationStatus === 'VERIFIED' ? profile : null;
  }

  async requireVerifiedClinician(userId: string) {
    const p = await this.verifiedClinician(userId);
    if (!p) throw Err.forbidden('CLINICIAN_NOT_VERIFIED');
    return p;
  }

  /** Active membership with one of the roles, inside an organisation that is verified. */
  async requireOrgRole(userId: string, orgId: string, roles: OrgRole[], opts: { orgTypes?: OrgType[]; requireVerifiedOrg?: boolean } = {}) {
    const m = await this.prisma.membership.findFirst({
      where: { userId, orgId, active: true, role: { in: roles } },
      include: { org: true },
    });
    if (!m) throw Err.forbidden('ORG_ROLE_REQUIRED');
    if ((opts.requireVerifiedOrg ?? true) && m.org.status !== 'VERIFIED') throw Err.forbidden('ORG_NOT_VERIFIED');
    if (opts.orgTypes && !opts.orgTypes.includes(m.org.type)) throw Err.forbidden('ORG_TYPE_MISMATCH');
    return m;
  }

  async hasOrgRole(userId: string, orgId: string, roles: OrgRole[]) {
    return !!(await this.prisma.membership.findFirst({
      where: { userId, orgId, active: true, role: { in: roles }, org: { status: 'VERIFIED' } },
      select: { id: true },
    }));
  }

  /** Grants (or extends) chart access for a clinician. */
  async grant(input: {
    patientId: string;
    granteeUserId: string;
    orgId?: string | null;
    source: 'APPOINTMENT' | 'QR_SHARE' | 'PATIENT_GRANT' | 'REFERRAL' | 'EMERGENCY' | 'REGISTRATION';
    hours: number;
    justification?: string;
    scope?: 'CLINICAL' | 'FRONT_DESK';
  }) {
    return this.prisma.careGrant.create({
      data: {
        patientId: input.patientId,
        granteeUserId: input.granteeUserId,
        orgId: input.orgId ?? null,
        source: input.source,
        scope: input.scope ?? 'CLINICAL',
        justification: input.justification,
        expiresAt: new Date(Date.now() + input.hours * 3600_000),
      },
    });
  }
}
