import { Body, Controller, Get, Patch } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { IsEmail, IsIn, IsOptional, IsString, Length, MaxLength } from 'class-validator';
import { AuthUser, CurrentUser, Public } from '../common/http';
import { loadConfig } from '../common/config';
import { GOVERNORATES } from '../common/iraq';
import { PrismaService } from '../common/prisma.service';
import { SubscriptionsService } from '../finance/subscriptions.service';

class UpdateMeDto {
  @IsOptional() @IsString() @Length(3, 120) fullNameAr?: string;
  @IsOptional() @IsString() @MaxLength(120) fullNameEn?: string;
  @IsOptional() @IsEmail() email?: string;
  @IsOptional() @IsIn(['ar', 'en', 'ku']) locale?: string;
}

@ApiTags('me')
@Controller()
export class UsersController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly subs: SubscriptionsService,
  ) {}

  /** One call that tells the apps which workspaces to show this person. */
  @Get('me')
  async me(@CurrentUser() user: AuthUser) {
    const [u, patient, doctor, memberships, partner, dependents] = await Promise.all([
      this.prisma.user.findUniqueOrThrow({ where: { id: user.id }, select: { id: true, phone: true, fullNameAr: true, fullNameEn: true, email: true, locale: true, platformRoles: true, pinHash: true } }),
      this.prisma.patient.findUnique({ where: { userId: user.id }, select: { id: true, enkiduId: true } }),
      this.prisma.doctorProfile.findUnique({ where: { userId: user.id }, select: { verificationStatus: true, specialty: true, kind: true, verificationNote: true } }),
      this.prisma.membership.findMany({ where: { userId: user.id, active: true }, include: { org: { select: { id: true, nameAr: true, type: true, status: true } } } }),
      this.prisma.partner.findUnique({ where: { userId: user.id }, select: { partyNumber: true } }),
      this.prisma.patientCaregiver.count({ where: { caregiverUserId: user.id, revokedAt: null } }),
    ]);
    const { pinHash, ...rest } = u;
    return {
      ...rest,
      pinSet: !!pinHash,
      patient,
      doctor,
      subscription: doctor ? await this.subs.current(user.id) : null,
      memberships: memberships.map((m) => ({ role: m.role, org: m.org })),
      partner,
      dependents,
    };
  }

  @Patch('me')
  update(@CurrentUser() user: AuthUser, @Body() dto: UpdateMeDto) {
    return this.prisma.user.update({ where: { id: user.id }, data: dto, select: { id: true, fullNameAr: true, fullNameEn: true, email: true, locale: true } });
  }

  @Public()
  @Get('public/reference')
  reference() {
    return {
      environment: loadConfig().deployment,
      demoOpenAccess: loadConfig().demoOpenAccess,
      governorates: GOVERNORATES,
      currency: 'IQD',
      timezone: 'Asia/Baghdad',
      messagingDisclaimer: {
        ar: 'المراسلة ليست خدمة طوارئ. في الحالات الطارئة اتصل بالطوارئ الموحّد 911 أو الإسعاف 122، أو توجّه إلى أقرب مستشفى.',
        en: 'Messaging is not an emergency service. In an emergency call 911 (unified) or 122 (ambulance), or go to the nearest hospital.',
      },
    };
  }

  @Public()
  @Get('health')
  async health() {
    await this.prisma.$queryRaw`SELECT 1`;
    return { status: 'ok', time: new Date().toISOString() };
  }
}
