import { Body, Controller, Get, HttpCode, Param, ParseUUIDPipe, Post, Query } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { IsOptional, IsString, IsUUID, Length, MaxLength } from 'class-validator';
import { AccessService } from '../access/access.service';
import { AuditService } from '../audit/audit.service';
import { CryptoService } from '../common/crypto.service';
import { AuthUser, CurrentUser, Err } from '../common/http';
import { PrismaService, isUniqueViolation } from '../common/prisma.service';
import { NotificationService } from '../notifications/notifications';
import { RealtimeHub } from './realtime.hub';

class StartDto {
  @IsUUID() userId: string;
}
class SendDto {
  @IsOptional() @IsString() @Length(1, 4000) body?: string;
  @IsOptional() @IsUUID() fileId?: string;
  @IsString() @Length(8, 80) clientId: string;
}
class ReportDto {
  @IsString() @MaxLength(500) reason: string;
}

/**
 * Secure messaging. Message bodies are encrypted at rest with application-level
 * AES-256-GCM; the server can decrypt them (it is not end-to-end encrypted) so that
 * clinically relevant conversations remain part of the lawful record.
 * Who may talk to whom:
 *  - patient (or caregiver) ↔ a verified doctor who currently holds a care grant for that patient;
 *  - verified clinicians and staff of verified organisations ↔ each other (referrals, clarification).
 */
@ApiTags('messaging')
@Controller('conversations')
export class MessagingController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly access: AccessService,
    private readonly audit: AuditService,
    private readonly crypto: CryptoService,
    private readonly notifications: NotificationService,
    private readonly hub: RealtimeHub,
  ) {}

  @Post()
  async start(@CurrentUser() user: AuthUser, @Body() dto: StartDto) {
    if (dto.userId === user.id) throw Err.bad('SELF_CONVERSATION');
    if (!(await this.mayConverse(user.id, dto.userId))) throw Err.forbidden('CONVERSATION_NOT_ALLOWED');
    const pairKey = [user.id, dto.userId].sort().join(':');
    const existing = await this.prisma.conversation.findUnique({ where: { pairKey } });
    if (existing) return existing;
    try {
      return await this.prisma.conversation.create({
        data: { pairKey, participants: { create: [{ userId: user.id }, { userId: dto.userId }] } },
      });
    } catch (e) {
      if (isUniqueViolation(e)) return this.prisma.conversation.findUniqueOrThrow({ where: { pairKey } });
      throw e;
    }
  }

  @Get()
  async list(@CurrentUser() user: AuthUser) {
    const parts = await this.prisma.conversationParticipant.findMany({
      where: { userId: user.id },
      include: { conversation: { include: { participants: { include: { user: { select: { id: true, fullNameAr: true } } } } } } },
    });
    const out = await Promise.all(
      parts.map(async (p) => {
        const last = await this.prisma.message.findFirst({ where: { conversationId: p.conversationId }, orderBy: { createdAt: 'desc' }, select: { createdAt: true, senderUserId: true } });
        const unread = await this.prisma.message.count({
          where: { conversationId: p.conversationId, senderUserId: { not: user.id }, ...(p.lastReadAt ? { createdAt: { gt: p.lastReadAt } } : {}) },
        });
        const other = p.conversation.participants.find((x) => x.userId !== user.id)?.user;
        return { id: p.conversationId, other, lastMessageAt: last?.createdAt ?? null, unread };
      }),
    );
    return out.sort((a, b) => (b.lastMessageAt?.getTime() ?? 0) - (a.lastMessageAt?.getTime() ?? 0));
  }

  @Get(':id/messages')
  async messages(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Query('before') before?: string) {
    await this.requireParticipant(user.id, id);
    const rows = await this.prisma.message.findMany({
      where: { conversationId: id, ...(before ? { createdAt: { lt: new Date(before) } } : {}) },
      orderBy: { createdAt: 'desc' },
      take: 50,
    });
    const other = await this.prisma.conversationParticipant.findFirst({ where: { conversationId: id, userId: { not: user.id } } });
    return rows.map((m) => ({
      id: m.id,
      senderUserId: m.senderUserId,
      body: m.bodyCipher ? this.crypto.decrypt(m.bodyCipher) : null,
      fileId: m.fileId,
      clientId: m.clientId,
      createdAt: m.createdAt,
      readByOther: !!other?.lastReadAt && other.lastReadAt >= m.createdAt,
    }));
  }

  @Post(':id/messages')
  async send(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Body() dto: SendDto) {
    await this.requireParticipant(user.id, id);
    if (!dto.body && !dto.fileId) throw Err.bad('EMPTY_MESSAGE');
    const other = await this.prisma.conversationParticipant.findFirstOrThrow({ where: { conversationId: id, userId: { not: user.id } } });
    if (!(await this.mayConverse(user.id, other.userId))) throw Err.forbidden('CONVERSATION_CLOSED');
    if (dto.fileId) {
      const f = await this.prisma.fileObject.findFirst({ where: { id: dto.fileId, ownerUserId: user.id, purpose: 'MESSAGE_ATTACHMENT' } });
      if (!f) throw Err.bad('FILE_INVALID');
    }
    const prior = await this.prisma.message.findUnique({ where: { clientId: `${user.id}:${dto.clientId}` } });
    if (prior) return { id: prior.id, createdAt: prior.createdAt, duplicate: true };
    const m = await this.prisma.message.create({
      data: { conversationId: id, senderUserId: user.id, bodyCipher: dto.body ? this.crypto.encrypt(dto.body) : null, fileId: dto.fileId, clientId: `${user.id}:${dto.clientId}` },
    });
    await this.prisma.conversationParticipant.update({ where: { conversationId_userId: { conversationId: id, userId: user.id } }, data: { lastReadAt: m.createdAt } });
    this.hub.emitToUser(other.userId, 'message:new', { conversationId: id, messageId: m.id });
    await this.notifications.notify(other.userId, 'MESSAGE', 'رسالة جديدة', `رسالة جديدة من ${user.fullNameAr}`, { conversationId: id });
    return { id: m.id, createdAt: m.createdAt };
  }

  @Post(':id/read')
  @HttpCode(204)
  async read(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    await this.requireParticipant(user.id, id);
    await this.prisma.conversationParticipant.update({ where: { conversationId_userId: { conversationId: id, userId: user.id } }, data: { lastReadAt: new Date() } });
    const other = await this.prisma.conversationParticipant.findFirst({ where: { conversationId: id, userId: { not: user.id } } });
    if (other) this.hub.emitToUser(other.userId, 'conversation:read', { conversationId: id });
  }

  @Post(':id/messages/:messageId/report')
  @HttpCode(204)
  async report(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Param('messageId', ParseUUIDPipe) mid: string, @Body() dto: ReportDto) {
    await this.requireParticipant(user.id, id);
    const m = await this.prisma.message.findFirst({ where: { id: mid, conversationId: id } });
    if (!m) throw Err.notFound();
    await this.audit.record({ actorUserId: user.id, action: 'MESSAGE_REPORT', resourceType: 'message', resourceId: mid, meta: { reason: dto.reason.slice(0, 200), reportedUserId: m.senderUserId } });
  }

  private async requireParticipant(userId: string, conversationId: string) {
    const p = await this.prisma.conversationParticipant.findUnique({ where: { conversationId_userId: { conversationId, userId } } });
    if (!p) throw Err.notFound();
  }

  private async isProfessional(userId: string) {
    if (await this.access.verifiedClinician(userId)) return true;
    return !!(await this.prisma.membership.findFirst({ where: { userId, active: true, role: { not: 'ORG_OWNER' }, org: { status: 'VERIFIED' } }, select: { id: true } }));
  }

  /** Patient side: own record or any dependant's record has an active grant for the doctor. */
  private async patientDoctorLink(patientUserId: string, doctorUserId: string) {
    if (!(await this.access.verifiedClinician(doctorUserId))) return false;
    const own = await this.access.myPatientId(patientUserId);
    const deps = await this.prisma.patientCaregiver.findMany({ where: { caregiverUserId: patientUserId, revokedAt: null }, select: { patientId: true } });
    const ids = [own, ...deps.map((d) => d.patientId)].filter(Boolean) as string[];
    if (!ids.length) return false;
    return !!(await this.prisma.careGrant.findFirst({
      where: { patientId: { in: ids }, granteeUserId: doctorUserId, revokedAt: null, expiresAt: { gt: new Date() } },
      select: { id: true },
    }));
  }

  private async mayConverse(a: string, b: string) {
    const [pa, pb] = await Promise.all([this.isProfessional(a), this.isProfessional(b)]);
    if (pa && pb) return true;
    if ((await this.clinicContact(a)) || (await this.clinicContact(b))) return true;
    return (await this.patientDoctorLink(a, b)) || (await this.patientDoctorLink(b, a));
  }

  /** The chat contact of a verified clinic that opened public chat may talk to anyone who writes to it. */
  private async clinicContact(userId: string) {
    return !!(await this.prisma.organization.findFirst({
      where: { status: 'VERIFIED', chatEnabled: true, OR: [{ chatContactUserId: userId }, { chatContactUserId: null, createdById: userId }] },
      select: { id: true },
    }));
  }
}
