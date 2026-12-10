import { Injectable, ServiceUnavailableException } from '@nestjs/common';
import { loadConfig } from '../common/config';
import { JwtService } from '@nestjs/jwt';
import { AuditService } from '../audit/audit.service';
import { CryptoService } from '../common/crypto.service';
import { Err } from '../common/http';
import { normalizeIraqiMobile } from '../common/iraq';
import { PrismaService } from '../common/prisma.service';
import { DEMO_PHONES } from '../seed/demo-seed';
import { OtpSender } from './otp-sender';

const OTP_TTL_MS = 5 * 60_000;
const OTP_MAX_ATTEMPTS = 5;
const OTP_MAX_PER_HOUR = 5;
const ACCESS_TTL = '15m';
const REFRESH_TTL_MS = 30 * 24 * 3600_000;

@Injectable()
export class AuthService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly crypto: CryptoService,
    private readonly jwt: JwtService,
    private readonly sender: OtpSender,
    private readonly audit: AuditService,
  ) {}

  phoneOrThrow(raw: string): string {
    const phone = normalizeIraqiMobile(raw);
    if (!phone) throw Err.bad('INVALID_PHONE', 'Expected an Iraqi mobile number');
    return phone;
  }

  /** Always answers the same way whether or not an account exists (no enumeration). */
  async requestOtp(rawPhone: string) {
    const phone = this.phoneOrThrow(rawPhone);
    const cfg = loadConfig();
    const staging = cfg.otpDriver === 'staging';
    if (staging && !cfg.stagingTestPhones.map((p) => normalizeIraqiMobile(p)).includes(phone)) {
      throw Err.forbidden('STAGING_PHONE_NOT_ALLOWED', 'This demo environment accepts only the listed test numbers');
    }
    const recent = await this.prisma.otpChallenge.count({
      where: { phone, createdAt: { gt: new Date(Date.now() - 3600_000) } },
    });
    if (recent >= OTP_MAX_PER_HOUR) throw Err.bad('OTP_RATE_LIMITED', 'Too many codes requested; try again later');

    const code = this.crypto.otp();
    await this.prisma.otpChallenge.create({
      data: { phone, codeHash: this.crypto.mac(`${phone}|${code}`), expiresAt: new Date(Date.now() + OTP_TTL_MS) },
    });
    if (staging) {
      // Demo environment with synthetic data: the code is shown to the tester instead of being sent.
      return { sent: true, channel: 'staging', expiresInSeconds: OTP_TTL_MS / 1000, stagingCode: code };
    }
    try {
      await this.sender.send(phone, code);
    } catch {
      throw new ServiceUnavailableException({ code: 'OTP_DELIVERY_FAILED', message: 'Could not deliver the code' });
    }
    return { sent: true, channel: cfg.otpDriver === 'whatsapp' ? 'whatsapp' : 'development', expiresInSeconds: OTP_TTL_MS / 1000 };
  }

  async verifyOtp(input: { phone: string; code: string; fullNameAr?: string; deviceLabel?: string }, ip?: string) {
    const phone = this.phoneOrThrow(input.phone);
    const challenge = await this.prisma.otpChallenge.findFirst({
      where: { phone, consumedAt: null, expiresAt: { gt: new Date() } },
      orderBy: { createdAt: 'desc' },
    });
    if (!challenge || challenge.attempts >= OTP_MAX_ATTEMPTS) throw Err.bad('OTP_INVALID', 'Code invalid or expired');

    if (!this.crypto.macEquals(`${phone}|${input.code}`, challenge.codeHash)) {
      await this.prisma.otpChallenge.update({ where: { id: challenge.id }, data: { attempts: { increment: 1 } } });
      throw Err.bad('OTP_INVALID', 'Code invalid or expired');
    }

    let user = await this.prisma.user.findUnique({ where: { phone } });
    if (!user) {
      const name = input.fullNameAr?.trim();
      if (!name || name.length < 3) {
        // Code stays valid so the client can ask for the name and resubmit.
        throw Err.bad('NAME_REQUIRED', 'New account: fullNameAr is required');
      }
      user = await this.prisma.user.create({ data: { phone, fullNameAr: name } });
      await this.audit.record({ actorUserId: user.id, action: 'USER_REGISTER', resourceType: 'user', resourceId: user.id, ip });
    }
    if (user.status !== 'ACTIVE') throw Err.forbidden('ACCOUNT_SUSPENDED');

    await this.prisma.otpChallenge.update({ where: { id: challenge.id }, data: { consumedAt: new Date() } });
    const tokens = await this.issueSession(user.id, input.deviceLabel);
    await this.audit.record({ actorUserId: user.id, action: 'LOGIN', resourceType: 'session', resourceId: tokens.sessionId, ip });
    return { ...tokens, user: { id: user.id, fullNameAr: user.fullNameAr, phone: user.phone } };
  }

  /**
   * Trial period only (DEMO_OPEN_ACCESS on a staging deployment): enter as one of the
   * synthetic demo personas without a code. Refused everywhere else.
   */
  async demoLogin(persona: string, ip?: string) {
    const cfg = loadConfig();
    if (!cfg.demoOpenAccess || cfg.deployment !== 'staging') throw Err.notFound();
    const phone = DEMO_PHONES[persona as keyof typeof DEMO_PHONES];
    if (!phone) throw Err.bad('UNKNOWN_PERSONA');
    const user = await this.prisma.user.findUnique({ where: { phone } });
    if (!user) throw Err.notFound('DEMO_NOT_SEEDED');
    const tokens = await this.issueSession(user.id, `demo:${persona}`);
    await this.audit.record({ actorUserId: user.id, action: 'DEMO_LOGIN', resourceType: 'session', resourceId: tokens.sessionId, ip, meta: { persona } });
    return { ...tokens, user: { id: user.id, fullNameAr: user.fullNameAr, phone: user.phone }, persona };
  }

  private async issueSession(userId: string, deviceLabel?: string) {
    const refreshToken = this.crypto.token(48);
    const session = await this.prisma.session.create({
      data: {
        userId,
        tokenHash: this.crypto.mac(refreshToken),
        deviceLabel: deviceLabel?.slice(0, 80),
        expiresAt: new Date(Date.now() + REFRESH_TTL_MS),
      },
    });
    const accessToken = await this.jwt.signAsync({ sub: userId, sid: session.id }, { expiresIn: ACCESS_TTL });
    return { accessToken, refreshToken, sessionId: session.id, accessExpiresInSeconds: 900 };
  }

  /** Refresh-token rotation: the presented token is revoked and replaced. */
  async refresh(refreshToken: string) {
    const session = await this.prisma.session.findUnique({ where: { tokenHash: this.crypto.mac(refreshToken) } });
    if (!session || session.revokedAt || session.expiresAt < new Date()) throw Err.forbidden('SESSION_INVALID');
    const next = this.crypto.token(48);
    await this.prisma.session.update({
      where: { id: session.id },
      data: { tokenHash: this.crypto.mac(next), lastUsedAt: new Date() },
    });
    const accessToken = await this.jwt.signAsync({ sub: session.userId, sid: session.id }, { expiresIn: ACCESS_TTL });
    return { accessToken, refreshToken: next, sessionId: session.id, accessExpiresInSeconds: 900 };
  }

  async revokeSession(userId: string, sessionId: string) {
    const res = await this.prisma.session.updateMany({
      where: { id: sessionId, userId, revokedAt: null },
      data: { revokedAt: new Date() },
    });
    if (!res.count) throw Err.notFound();
    await this.audit.record({ actorUserId: userId, action: 'SESSION_REVOKE', resourceType: 'session', resourceId: sessionId });
  }

  listSessions(userId: string) {
    return this.prisma.session.findMany({
      where: { userId, revokedAt: null, expiresAt: { gt: new Date() } },
      select: { id: true, deviceLabel: true, createdAt: true, lastUsedAt: true },
      orderBy: { lastUsedAt: 'desc' },
    });
  }
}
