import { Injectable } from '@nestjs/common';
import { LedgerKind } from '@prisma/client';
import { GENESIS, chainHash } from '../audit/audit.service';
import { toBaghdad } from '../common/iraq';
import { PrismaService, Tx } from '../common/prisma.service';

const LEDGER_LOCK = 7_420_002;

export const REVENUE_KINDS: LedgerKind[] = ['REVENUE_SUBSCRIPTION', 'REVENUE_CONSULTATION_COMMISSION', 'REVENUE_ADVERTISING', 'REVENUE_PARTNERSHIP'];
export const EXPENSE_KINDS: LedgerKind[] = ['EXPENSE_MARKETING', 'EXPENSE_HOSTING', 'EXPENSE_EXTERNAL_SERVICE', 'EXPENSE_OPERATING'];

export interface PostInput {
  kind: LedgerKind;
  amountIqd: bigint; // signed
  description: string;
  occurredAt?: Date;
  paymentId?: string;
  reversesId?: bigint;
  createdById: string;
}

/** Append-only, hash-chained ledger (UPDATE/DELETE are blocked by a DB trigger). */
@Injectable()
export class LedgerService {
  constructor(private readonly prisma: PrismaService) {}

  async post(input: PostInput, tx: Tx) {
    if (REVENUE_KINDS.includes(input.kind) && input.amountIqd < 0n && !input.reversesId) throw new Error('Revenue must be positive');
    if (EXPENSE_KINDS.includes(input.kind) && input.amountIqd > 0n && !input.reversesId) throw new Error('Expenses must be negative');
    await tx.$executeRaw`SELECT pg_advisory_xact_lock(${LEDGER_LOCK})`;
    const last = await tx.ledgerEntry.findFirst({ orderBy: { id: 'desc' }, select: { hash: true } });
    const prevHash = last?.hash ?? GENESIS;
    const occurredAt = input.occurredAt ?? new Date();
    const period = toBaghdad(occurredAt).period;
    const body = entryBody({ ...input, occurredAt, period });
    return tx.ledgerEntry.create({
      data: {
        occurredAt,
        period,
        kind: input.kind,
        amountIqd: input.amountIqd,
        description: input.description,
        paymentId: input.paymentId,
        reversesId: input.reversesId,
        createdById: input.createdById,
        prevHash,
        hash: chainHash(prevHash, body),
      },
    });
  }

  async verify() {
    const rows = await this.prisma.ledgerEntry.findMany({ orderBy: { id: 'asc' } });
    let prev = GENESIS;
    for (const r of rows) {
      const body = entryBody({ ...r, paymentId: r.paymentId ?? undefined, reversesId: r.reversesId ?? undefined });
      if (r.prevHash !== prev || chainHash(prev, body) !== r.hash) return { ok: false, checked: rows.indexOf(r), brokenAtId: r.id.toString() };
      prev = r.hash;
    }
    return { ok: true, checked: rows.length };
  }
}

function entryBody(e: { occurredAt: Date; period: string; kind: LedgerKind; amountIqd: bigint; description: string; paymentId?: string | null; reversesId?: bigint | null; createdById: string }) {
  return {
    occurredAt: e.occurredAt.toISOString(),
    period: e.period,
    kind: e.kind,
    amountIqd: e.amountIqd.toString(),
    description: e.description,
    paymentId: e.paymentId ?? null,
    reversesId: e.reversesId?.toString() ?? null,
    createdById: e.createdById,
  };
}

/**
 * Pure settlement arithmetic (contract arts. 4 & 5), kept free of I/O so it can be unit-tested.
 * net = revenue (incl. refunds) − approved deductions; investment recovery is withheld from net
 * before the 70/30 split, until the principal is recovered. Integer dinars, remainder to party 2
 * only after party 1's floor — so the two shares always sum exactly to the distributable amount.
 */
export function computeSettlement(args: {
  revenueIqd: bigint;
  deductionsIqd: bigint;
  firstPartyBps: number;
  recoveryBps: number;
  principalIqd: bigint;
  recoveredSoFarIqd: bigint;
}) {
  const net = args.revenueIqd - args.deductionsIqd;
  const positive = net > 0n ? net : 0n;
  const outstanding = args.principalIqd > args.recoveredSoFarIqd ? args.principalIqd - args.recoveredSoFarIqd : 0n;
  const wanted = (positive * BigInt(args.recoveryBps)) / 10000n;
  const recovery = wanted < outstanding ? wanted : outstanding;
  const distributable = positive - recovery;
  const first = (distributable * BigInt(args.firstPartyBps)) / 10000n;
  const second = distributable - first;
  return { netIqd: net, recoveryIqd: recovery, distributableIqd: distributable, firstPartyIqd: first, secondPartyIqd: second };
}
