import { Body, Controller, Delete, Get, HttpCode, NotFoundException, Param, ParseUUIDPipe, Post, Query } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import { IsOptional, IsString, Length, Matches, MaxLength } from 'class-validator';
import { loadConfig } from '../common/config';
import { AuthUser, ClientIp, CurrentUser, Public } from '../common/http';
import { normalizeIraqiMobile } from '../common/iraq';
import { AuthService } from './auth.service';
import { ConsoleOtpSender } from './otp-sender';

class RequestOtpDto {
  @IsString() @MaxLength(20) phone: string;
}
class VerifyOtpDto {
  @IsString() @MaxLength(20) phone: string;
  @Matches(/^\d{6}$/) code: string;
  @IsOptional() @IsString() @Length(3, 120) fullNameAr?: string;
  @IsOptional() @IsString() @MaxLength(80) deviceLabel?: string;
}
class DemoDto {
  @IsString() @MaxLength(20) persona: string;
}
class PinUnlockDto {
  @IsString() @MaxLength(200) refreshToken: string;
  @Matches(/^\d{4,8}$/) pin: string;
}
class SetPinDto {
  @Matches(/^\d{4,8}$/) pin: string;
  @IsOptional() @Matches(/^\d{4,8}$/) currentPin?: string;
}
class RefreshDto {
  @IsString() @MaxLength(200) refreshToken: string;
}

@ApiTags('auth')
@Controller('auth')
export class AuthController {
  constructor(private readonly auth: AuthService) {}

  @Public()
  @Throttle({ default: { limit: 5, ttl: 60_000 } })
  @Post('otp/request')
  @HttpCode(200)
  request(@Body() dto: RequestOtpDto) {
    return this.auth.requestOtp(dto.phone);
  }

  @Public()
  @Throttle({ default: { limit: 10, ttl: 60_000 } })
  @Post('otp/verify')
  @HttpCode(200)
  verify(@Body() dto: VerifyOtpDto, @ClientIp() ip?: string) {
    return this.auth.verifyOtp(dto, ip);
  }

  @Public()
  @Throttle({ default: { limit: 30, ttl: 60_000 } })
  @Post('demo')
  @HttpCode(200)
  demo(@Body() dto: DemoDto, @ClientIp() ip?: string) {
    return this.auth.demoLogin(dto.persona, ip);
  }

  @Public()
  @Throttle({ default: { limit: 20, ttl: 60_000 } })
  @Post('refresh')
  @HttpCode(200)
  refresh(@Body() dto: RefreshDto) {
    return this.auth.refresh(dto.refreshToken);
  }

  /** Clinic gate: unlock a device session with the account's PIN. */
  @Public()
  @Throttle({ default: { limit: 10, ttl: 60_000 } })
  @Post('pin/unlock')
  @HttpCode(200)
  pinUnlock(@Body() dto: PinUnlockDto, @ClientIp() ip?: string) {
    return this.auth.pinUnlock(dto.refreshToken, dto.pin, ip);
  }

  @Post('lock')
  @HttpCode(200)
  lock(@CurrentUser() user: AuthUser) {
    return this.auth.lock(user.id, user.sessionId);
  }

  @Post('pin')
  @HttpCode(200)
  setPin(@CurrentUser() user: AuthUser, @Body() dto: SetPinDto) {
    return this.auth.setPin(user.id, dto.pin, dto.currentPin);
  }

  @Post('logout')
  @HttpCode(204)
  async logout(@CurrentUser() user: AuthUser) {
    await this.auth.revokeSession(user.id, user.sessionId);
  }

  @Get('sessions')
  async sessions(@CurrentUser() user: AuthUser) {
    return (await this.auth.listSessions(user.id)).map((s) => ({ ...s, current: s.id === user.sessionId }));
  }

  @Post('sessions/revoke-others')
  revokeOthers(@CurrentUser() user: AuthUser) {
    return this.auth.revokeOthers(user.id, user.sessionId);
  }

  @Delete('sessions/:id')
  @HttpCode(204)
  async revoke(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string) {
    await this.auth.revokeSession(user.id, id);
  }

  /**
   * Local development only: lets a developer read the last code without WhatsApp.
   * Disabled unless DEV_OTP_ENDPOINT=true, and impossible in production.
   */
  @Public()
  @Get('dev/last-otp')
  devOtp(@Query('phone') phone: string) {
    const cfg = loadConfig();
    if (cfg.env === 'production' || process.env.DEV_OTP_ENDPOINT !== 'true' || cfg.otpDriver !== 'console') {
      throw new NotFoundException();
    }
    const p = normalizeIraqiMobile(phone);
    return { code: p ? ConsoleOtpSender.outbox.get(p) ?? null : null };
  }
}
