import { UnauthorizedException, Injectable, ServiceUnavailableException } from '@nestjs/common';
import { loadConfig } from '../common/config';
import { JwtService } from '@nestjs/jwt';
import { AuditService } from '../audit/audit.service';
import { CryptoService } from '../common/crypto.service';
import { Err } from '../common/http';
import { normalizeIraqiMobile } from '../common/iraq';
import { pinUnlocked } from './auth.guard';
import { PrismaService } from '../common/prisma.service';
import { DEMO_PHONES } from '../seed/demo-seed';
import { OtpSender } from './otp-sender';

const OTP_TTL_MS = 5 * 60_000;
const OTP_MAX_ATTEMPTS = 5;
const OTP_MAX_PER_HOUR = 5;
const ACCESS_TTL = '15m';
const REFRESH_TTL_MS = 30 * 24 * 3600_000;

const PIN_MAX_FAILURES = 5;
const PIN_LOCK_MS = 15 * 60_000;
const WEAK_PINS = new Set(['0000', '1111', '2222', '3333', '4444', '5555', '6666', '7777', '8888', '9999', '1234', '4321', '123456', '000000', '111111', '654321']);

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
    // Demo clinic accounts carry a PIN, so the session starts locked behind the clinic gate.
    const tokens = await this.issueSession(user.id, `demo:${persona}`, !user.pinHash);
    await this.audit.record({ actorUserId: user.id, action: 'DEMO_LOGIN', resourceType: 'session', resourceId: tokens.sessionId, ip, meta: { persona } });
    return { ...tokens, user: { id: user.id, fullNameAr: user.fullNameAr, phone: user.phone }, persona, pinRequired: !!user.pinHash };
  }

  private async issueSession(userId: string, deviceLabel?: string, unlocked = true) {
    const refreshToken = this.crypto.token(48);
    const session = await this.prisma.session.create({
      data: {
        userId,
        tokenHash: this.crypto.mac(refreshToken),
        deviceLabel: deviceLabel?.slice(0, 80),
        expiresAt: new Date(Date.now() + REFRESH_TTL_MS),
        pinUnlockedAt: unlocked ? new Date() : null,
      },
    });
    const accessToken = await this.jwt.signAsync({ sub: userId, sid: session.id }, { expiresIn: ACCESS_TTL });
    return { accessToken, refreshToken, sessionId: session.id, accessExpiresInSeconds: 900 };
  }

  /** Refresh-token rotation: the presented token is revoked and replaced. */
  async refresh(refreshToken: string) {
    const session = await this.prisma.session.findUnique({ where: { tokenHash: this.crypto.mac(refreshToken) }, include: { user: { select: { pinHash: true } } } });
    if (!session || session.revokedAt || session.expiresAt < new Date()) throw Err.forbidden('SESSION_INVALID');
    if (session.user.pinHash && !pinUnlocked(session.pinUnlockedAt)) throw new UnauthorizedException({ code: 'PIN_REQUIRED' });
    const next = this.crypto.token(48);
    await this.prisma.session.update({
      where: { id: session.id },
      data: { tokenHash: this.crypto.mac(next), lastUsedAt: new Date() },
    });
    const accessToken = await this.jwt.signAsync({ sub: session.userId, sid: session.id }, { expiresIn: ACCESS_TTL });
    return { accessToken, refreshToken: next, sessionId: session.id, accessExpiresInSeconds: 900 };
  }

  /** Unlock a device session with the account's clinic PIN (5 wrong tries lock it for 15 minutes). */
  async pinUnlock(refreshToken: string, pin: string, ip?: string) {
    const session = await this.prisma.session.findUnique({ where: { tokenHash: this.crypto.mac(refreshToken) }, include: { user: true } });
    if (!session || session.revokedAt || session.expiresAt < new Date() || session.user.status !== 'ACTIVE') throw Err.forbidden('SESSION_INVALID');
    const u = session.user;
    if (!u.pinHash) throw Err.bad('PIN_NOT_SET');
    if (u.pinLockedUntil && u.pinLockedUntil > new Date()) {
      throw Err.forbidden('PIN_LOCKED', 'Too many wrong PINs', { retryAt: u.pinLockedUntil.toISOString() });
    }
    if (!this.crypto.verifyPin(pin, u.pinHash)) {
      const failures = u.pinFailures + 1;
      const lock = failures >= PIN_MAX_FAILURES;
      await this.prisma.user.update({ where: { id: u.id }, data: { pinFailures: lock ? 0 : failures, pinLockedUntil: lock ? new Date(Date.now() + PIN_LOCK_MS) : null } });
      await this.audit.record({ actorUserId: u.id, action: lock ? 'PIN_LOCKOUT' : 'PIN_FAILED', resourceType: 'session', resourceId: session.id, ip });
      throw Err.forbidden('PIN_WRONG', 'Wrong PIN', { remaining: lock ? 0 : PIN_MAX_FAILURES - failures });
    }
    await this.prisma.user.update({ where: { id: u.id }, data: { pinFailures: 0, pinLockedUntil: null } });
    const next = this.crypto.token(48);
    await this.prisma.session.update({ where: { id: session.id }, data: { tokenHash: this.crypto.mac(next), lastUsedAt: new Date(), pinUnlockedAt: new Date() } });
    await this.audit.record({ actorUserId: u.id, action: 'PIN_UNLOCK', resourceType: 'session', resourceId: session.id, ip });
    const accessToken = await this.jwt.signAsync({ sub: u.id, sid: session.id }, { expiresIn: ACCESS_TTL });
    return { accessToken, refreshToken: next, sessionId: session.id, accessExpiresInSeconds: 900 };
  }

  /** Lock this session now (inactivity or "lock & switch"): nothing works until the PIN is entered. */
  async lock(userId: string, sessionId: string) {
    const u = await this.prisma.user.findUnique({ where: { id: userId }, select: { pinHash: true } });
    if (!u?.pinHash) return { locked: false };
    await this.prisma.session.update({ where: { id: sessionId }, data: { pinUnlockedAt: null } });
    await this.audit.record({ actorUserId: userId, action: 'SESSION_LOCK', resourceType: 'session', resourceId: sessionId });
    return { locked: true };
  }

  async setPin(userId: string, pin: string, currentPin?: string) {
    const u = await this.prisma.user.findUniqueOrThrow({ where: { id: userId } });
    if (u.pinHash && !(currentPin && this.crypto.verifyPin(currentPin, u.pinHash))) throw Err.forbidden('PIN_WRONG', 'Current PIN is wrong');
    if (WEAK_PINS.has(pin)) throw Err.bad('PIN_TOO_WEAK');
    await this.prisma.user.update({ where: { id: userId }, data: { pinHash: this.crypto.hashPin(pin), pinFailures: 0, pinLockedUntil: null } });
    await this.audit.record({ actorUserId: userId, action: 'PIN_SET', resourceType: 'user', resourceId: userId });
    return { pinSet: true };
  }

  async revokeSession(userId: string, sessionId: string) {
    const res = await this.prisma.session.updateMany({
      where: { id: sessionId, userId, revokedAt: null },
      data: { revokedAt: new Date() },
    });
    if (!res.count) throw Err.notFound();
    await this.audit.record({ actorUserId: userId, action: 'SESSION_REVOKE', resourceType: 'session', resourceId: sessionId });
  }

  /** "I lost my phone": sign out every other device at once. */
  async revokeOthers(userId: string, currentSessionId: string) {
    const res = await this.prisma.session.updateMany({ where: { userId, revokedAt: null, id: { not: currentSessionId } }, data: { revokedAt: new Date() } });
    await this.audit.record({ actorUserId: userId, action: 'SESSION_REVOKE_OTHERS', resourceType: 'session', resourceId: currentSessionId, meta: { count: res.count } });
    return { revoked: res.count };
  }

  listSessions(userId: string) {
    return this.prisma.session.findMany({
      where: { userId, revokedAt: null, expiresAt: { gt: new Date() } },
      select: { id: true, deviceLabel: true, createdAt: true, lastUsedAt: true },
      orderBy: { lastUsedAt: 'desc' },
    });
  }
}
