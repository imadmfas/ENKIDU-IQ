import { Injectable } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { createHash } from 'crypto';
import { PrismaService, Tx } from '../common/prisma.service';

export interface AuditInput {
  actorUserId?: string | null;
  action: string; // e.g. CHART_READ, RX_CREATE, EMERGENCY_ACCESS
  resourceType: string;
  resourceId?: string | null;
  patientId?: string | null;
  orgId?: string | null;
  ip?: string | null;
  meta?: Record<string, unknown>; // never put clinical content here
}

const AUDIT_LOCK = 7_420_001;
export const GENESIS = '0'.repeat(64);

/**
 * Tamper-evident audit trail. Every row stores the hash of the previous row,
 * writes are serialised with an advisory lock, and a DB trigger forbids
 * UPDATE/DELETE, so any alteration breaks the verifiable chain.
 */
@Injectable()
export class AuditService {
  constructor(private readonly prisma: PrismaService) {}

  async record(input: AuditInput, tx?: Tx): Promise<void> {
    if (tx) return this.write(tx, input);
    await this.prisma.$transaction((t) => this.write(t, input));
  }

  private async write(tx: Tx, input: AuditInput) {
    await tx.$executeRaw`SELECT pg_advisory_xact_lock(${AUDIT_LOCK})`;
    const last = await tx.auditEvent.findFirst({ orderBy: { id: 'desc' }, select: { hash: true } });
    const prevHash = last?.hash ?? GENESIS;
    const at = new Date();
    const body = {
      at: at.toISOString(),
      actorUserId: input.actorUserId ?? null,
      action: input.action,
      resourceType: input.resourceType,
      resourceId: input.resourceId ?? null,
      patientId: input.patientId ?? null,
      orgId: input.orgId ?? null,
      meta: input.meta ?? null,
    };
    const hash = chainHash(prevHash, body);
    await tx.auditEvent.create({
      data: {
        at,
        actorUserId: body.actorUserId,
        action: body.action,
        resourceType: body.resourceType,
        resourceId: body.resourceId,
        patientId: body.patientId,
        orgId: body.orgId,
        ip: input.ip ?? null,
        meta: (input.meta as Prisma.InputJsonValue) ?? Prisma.JsonNull,
        prevHash,
        hash,
      },
    });
  }

  /** Re-computes the whole chain; returns the first broken id, if any. */
  async verifyChain(): Promise<{ ok: boolean; checked: number; brokenAtId?: string }> {
    let prev = GENESIS;
    let checked = 0;
    let cursor: bigint | undefined;
    for (;;) {
      const rows = await this.prisma.auditEvent.findMany({
        where: cursor ? { id: { gt: cursor } } : undefined,
        orderBy: { id: 'asc' },
        take: 1000,
      });
      if (!rows.length) break;
      for (const r of rows) {
        const body = {
          at: r.at.toISOString(),
          actorUserId: r.actorUserId,
          action: r.action,
          resourceType: r.resourceType,
          resourceId: r.resourceId,
          patientId: r.patientId,
          orgId: r.orgId,
          meta: r.meta ?? null,
        };
        if (r.prevHash !== prev || chainHash(prev, body) !== r.hash) {
          return { ok: false, checked, brokenAtId: r.id.toString() };
        }
        prev = r.hash;
        checked++;
      }
      cursor = rows[rows.length - 1].id;
    }
    return { ok: true, checked };
  }
}

/** Deterministic JSON (sorted keys) so hashes are reproducible. */
export function canonical(value: unknown): string {
  if (value === null || typeof value !== 'object') return JSON.stringify(value ?? null);
  if (Array.isArray(value)) return `[${value.map(canonical).join(',')}]`;
  const obj = value as Record<string, unknown>;
  return `{${Object.keys(obj)
    .sort()
    .map((k) => `${JSON.stringify(k)}:${canonical(obj[k])}`)
    .join(',')}}`;
}

export function chainHash(prevHash: string, body: unknown): string {
  return createHash('sha256').update(prevHash).update('|').update(canonical(body)).digest('hex');
}
