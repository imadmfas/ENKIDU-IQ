import { CanActivate, ExecutionContext, Injectable, UnauthorizedException } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { JwtService } from '@nestjs/jwt';
import { AuthUser, IS_PUBLIC } from '../common/http';
import { PrismaService } from '../common/prisma.service';

/**
 * Global guard. Every route requires a valid access token unless marked @Public().
 * The session row is checked on each request so revocation takes effect immediately,
 * and roles are read fresh from the database (never trusted from the token).
 */
@Injectable()
export class AuthGuard implements CanActivate {
  constructor(
    private readonly reflector: Reflector,
    private readonly jwt: JwtService,
    private readonly prisma: PrismaService,
  ) {}

  async canActivate(ctx: ExecutionContext): Promise<boolean> {
    const isPublic = this.reflector.getAllAndOverride<boolean>(IS_PUBLIC, [ctx.getHandler(), ctx.getClass()]);
    if (isPublic) return true;

    const req = ctx.switchToHttp().getRequest();
    const header: string | undefined = req.headers.authorization;
    if (!header?.startsWith('Bearer ')) throw new UnauthorizedException({ code: 'AUTH_REQUIRED' });
    req.user = await this.resolve(header.slice(7));
    return true;
  }

  async resolve(token: string): Promise<AuthUser> {
    let payload: { sub: string; sid: string };
    try {
      payload = await this.jwt.verifyAsync(token);
    } catch {
      throw new UnauthorizedException({ code: 'TOKEN_INVALID' });
    }
    const session = await this.prisma.session.findUnique({
      where: { id: payload.sid },
      include: { user: true },
    });
    if (!session || session.revokedAt || session.expiresAt < new Date() || session.userId !== payload.sub) {
      throw new UnauthorizedException({ code: 'SESSION_INVALID' });
    }
    if (session.user.status !== 'ACTIVE') throw new UnauthorizedException({ code: 'ACCOUNT_SUSPENDED' });
    if (session.user.pinHash && !pinUnlocked(session.pinUnlockedAt)) throw new UnauthorizedException({ code: 'PIN_REQUIRED' });
    return {
      id: session.user.id,
      sessionId: session.id,
      platformRoles: session.user.platformRoles,
      status: session.user.status,
      fullNameAr: session.user.fullNameAr,
    };
  }
}

/** A PIN unlock holds for a working day; inactivity locks are applied by the client calling /auth/lock. */
export const PIN_UNLOCK_TTL_MS = 12 * 3600_000;
export function pinUnlocked(at: Date | null | undefined): boolean {
  return !!at && Date.now() - at.getTime() < PIN_UNLOCK_TTL_MS;
}
