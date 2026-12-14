import { Global, Module } from '@nestjs/common';
import { APP_GUARD } from '@nestjs/core';
import { JwtModule } from '@nestjs/jwt';
import { ScheduleModule } from '@nestjs/schedule';
import { ThrottlerGuard, ThrottlerModule } from '@nestjs/throttler';
import { AccessService } from './access/access.service';
import { AdminController } from './admin/admin.controller';
import { AppointmentsController } from './appointments/appointments.controller';
import { AuditService } from './audit/audit.service';
import { AuthController } from './auth/auth.controller';
import { AuthGuard } from './auth/auth.guard';
import { AuthService } from './auth/auth.service';
import { ClinicController } from './clinic/clinic.controller';
import { DeskController } from './clinic/desk.controller';
import { BloodController } from './blood/blood.controller';
import { DentalController } from './dental/dental.controller';
import { ConsoleOtpSender, OtpSender, WhatsAppOtpSender } from './auth/otp-sender';
import { loadConfig } from './common/config';
import { CryptoService } from './common/crypto.service';
import { PrismaService } from './common/prisma.service';
import { DoctorsController } from './doctors/doctors.controller';
import { EncountersController } from './encounters/encounters.controller';
import { FilesController } from './files/files.controller';
import { FinanceController } from './finance/finance.controller';
import { LedgerService } from './finance/ledger.service';
import { SubscriptionsService } from './finance/subscriptions.service';
import { MessagingController } from './messaging/messaging.controller';
import { RealtimeHub } from './messaging/realtime.hub';
import { NotificationService, NotificationsController, ReminderScheduler } from './notifications/notifications';
import { WhatsAppReminderSender } from './notifications/whatsapp-reminders';
import { FollowUpsController } from './clinic/followups.controller';
import { ClinicDirectoryController } from './clinic/directory.controller';
import { StoresController } from './clinic/stores.controller';
import { OrgsController } from './orgs/orgs.controller';
import { PatientsController } from './patients/patients.controller';
import { PrescriptionsController } from './prescriptions/prescriptions.controller';
import { UsersController } from './users/users.controller';

/**
 * Modular monolith. Domain boundaries are kept by folder (auth, patients, appointments,
 * encounters, prescriptions, messaging, finance …) so modules can later be extracted.
 */
@Global()
@Module({
  imports: [
    JwtModule.registerAsync({ useFactory: () => ({ secret: loadConfig().jwtSecret, signOptions: { issuer: 'enkidu-iq' }, verifyOptions: { issuer: 'enkidu-iq' } }) }),
    ThrottlerModule.forRoot({ throttlers: [{ ttl: 60_000, limit: 300 }], skipIf: () => process.env.NODE_ENV === 'test' }),
    ScheduleModule.forRoot(),
  ],
  controllers: [
    FollowUpsController,
    ClinicDirectoryController,
    StoresController,
    UsersController,
    AuthController,
    OrgsController,
    DoctorsController,
    PatientsController,
    AppointmentsController,
    ClinicController,
    DeskController,
    BloodController,
    DentalController,
    EncountersController,
    PrescriptionsController,
    FilesController,
    MessagingController,
    NotificationsController,
    FinanceController,
    AdminController,
  ],
  providers: [
    PrismaService,
    CryptoService,
    AuditService,
    AccessService,
    AuthService,
    AuthGuard,
    { provide: OtpSender, useFactory: () => (loadConfig().otpDriver === 'whatsapp' ? new WhatsAppOtpSender() : new ConsoleOtpSender()) },
    RealtimeHub,
    NotificationService,
    ReminderScheduler,
    WhatsAppReminderSender,
    SubscriptionsService,
    LedgerService,
    { provide: APP_GUARD, useClass: ThrottlerGuard },
    { provide: APP_GUARD, useExisting: AuthGuard },
  ],
  exports: [PrismaService, CryptoService],
})
export class AppModule {}
