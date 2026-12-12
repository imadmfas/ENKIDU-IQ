import { BadRequestException, ConflictException, ForbiddenException, NotFoundException, UnprocessableEntityException, createParamDecorator, ExecutionContext, SetMetadata } from '@nestjs/common';
import { PlatformRole, UserStatus } from '@prisma/client';

/** The authenticated principal attached to each request by AuthGuard. */
export interface AuthUser {
  id: string;
  sessionId: string;
  platformRoles: PlatformRole[];
  status: UserStatus;
  fullNameAr: string;
}

export const IS_PUBLIC = 'isPublic';
export const Public = () => SetMetadata(IS_PUBLIC, true);

export const CurrentUser = createParamDecorator((_: unknown, ctx: ExecutionContext): AuthUser => {
  return ctx.switchToHttp().getRequest().user;
});

export const ClientIp = createParamDecorator((_: unknown, ctx: ExecutionContext): string | undefined => {
  const req = ctx.switchToHttp().getRequest();
  return req.ip;
});

/**
 * Errors carry a stable machine code; the apps translate codes to Arabic/English text.
 * Messages here are English developer hints only.
 */
export const Err = {
  bad: (code: string, message = code, extra: Record<string, unknown> = {}) => new BadRequestException({ code, message, ...extra }),
  forbidden: (code = 'FORBIDDEN', message = code, extra: Record<string, unknown> = {}) => new ForbiddenException({ code, message, ...extra }),
  notFound: (code = 'NOT_FOUND', message = code) => new NotFoundException({ code, message }),
  conflict: (code: string, message = code, extra: Record<string, unknown> = {}) => new ConflictException({ code, message, ...extra }),
  unprocessable: (code: string, message = code, extra: Record<string, unknown> = {}) =>
    new UnprocessableEntityException({ code, message, ...extra }),
};

export function hasPlatformRole(user: AuthUser, ...roles: PlatformRole[]): boolean {
  return user.platformRoles.some((r) => roles.includes(r));
}

export function requirePlatformRole(user: AuthUser, ...roles: PlatformRole[]) {
  if (!hasPlatformRole(user, ...roles)) throw Err.forbidden('PLATFORM_ROLE_REQUIRED');
}

export function pageParams(q: { page?: string | number; pageSize?: string | number }) {
  const page = Math.max(1, Number(q.page) || 1);
  const pageSize = Math.min(100, Math.max(1, Number(q.pageSize) || 20));
  return { skip: (page - 1) * pageSize, take: pageSize, page, pageSize };
}

/** Big integers (IQD amounts, ledger ids) are serialised as strings to avoid precision loss. */
export function jsonSafe<T>(value: T): T {
  return JSON.parse(JSON.stringify(value, (_k, v) => (typeof v === 'bigint' ? v.toString() : v)));
}
