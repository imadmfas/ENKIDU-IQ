import { Body, Controller, Get, Param, ParseUUIDPipe, Post, Res, UploadedFile, UseInterceptors } from '@nestjs/common';
import { FileInterceptor } from '@nestjs/platform-express';
import { ApiTags } from '@nestjs/swagger';
import { DocumentKind } from '@prisma/client';
import { IsBoolean, IsDateString, IsEnum, IsIn, IsOptional, IsString, IsUUID, Length } from 'class-validator';
import type { Response } from 'express';
import { mkdir, readFile, writeFile } from 'fs/promises';
import { join } from 'path';
import { AccessService } from '../access/access.service';
import { AuditService } from '../audit/audit.service';
import { loadConfig } from '../common/config';
import { CryptoService } from '../common/crypto.service';
import { AuthUser, ClientIp, CurrentUser, Err, hasPlatformRole } from '../common/http';
import { PrismaService } from '../common/prisma.service';
import { NotificationService } from '../notifications/notifications';

const MAX_BYTES = 15 * 1024 * 1024;
const PURPOSES = ['CREDENTIAL', 'MEDICAL_DOCUMENT', 'MESSAGE_ATTACHMENT', 'PAYMENT_RECEIPT'] as const;

/** Allowed types, verified against the file's leading bytes — the client-declared type is not trusted. */
const SIGNATURES: { mime: string; test: (b: Buffer) => boolean }[] = [
  { mime: 'application/pdf', test: (b) => b.subarray(0, 5).toString('latin1') === '%PDF-' },
  { mime: 'image/jpeg', test: (b) => b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff },
  { mime: 'image/png', test: (b) => b.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) },
  { mime: 'image/webp', test: (b) => b.subarray(0, 4).toString('latin1') === 'RIFF' && b.subarray(8, 12).toString('latin1') === 'WEBP' },
  { mime: 'application/dicom', test: (b) => b.length > 132 && b.subarray(128, 132).toString('latin1') === 'DICM' },
  { mime: 'audio/mp4', test: (b) => b.subarray(4, 8).toString('latin1') === 'ftyp' },
  { mime: 'audio/ogg', test: (b) => b.subarray(0, 4).toString('latin1') === 'OggS' },
];

class UploadDto {
  @IsIn(PURPOSES as unknown as string[]) purpose: (typeof PURPOSES)[number];
}
class AttachDocumentDto {
  @IsEnum(DocumentKind) kind: DocumentKind;
  @IsString() @Length(2, 200) title: string;
  @IsUUID() fileId: string;
  @IsOptional() @IsUUID() orgId?: string;
  @IsOptional() @IsDateString() studyDate?: string;
  @IsOptional() @IsBoolean() releasedToPatient?: boolean;
}

/**
 * Files are stored outside any public path, named by random id, and served only
 * after an authorisation check tied to what references them.
 * Storage is local disk for the beta; an S3-compatible adapter and malware scanning
 * (e.g. ClamAV) are listed as release blockers in docs/release-checklist.md.
 */
@ApiTags('files')
@Controller()
export class FilesController {
  constructor(
    private readonly prisma: PrismaService,
    private readonly access: AccessService,
    private readonly audit: AuditService,
    private readonly crypto: CryptoService,
    private readonly notifications: NotificationService,
  ) {}

  @Post('files')
  @UseInterceptors(FileInterceptor('file', { limits: { fileSize: MAX_BYTES, files: 1 } }))
  async upload(@CurrentUser() user: AuthUser, @UploadedFile() file: Express.Multer.File | undefined, @Body() dto: UploadDto) {
    if (!file?.buffer?.length) throw Err.bad('FILE_REQUIRED');
    const sig = SIGNATURES.find((s) => s.test(file.buffer));
    if (!sig) throw Err.bad('FILE_TYPE_NOT_ALLOWED');
    const dir = loadConfig().storageDir;
    await mkdir(dir, { recursive: true });
    const key = this.crypto.token(24);
    await writeFile(join(dir, key), file.buffer, { mode: 0o600 });
    const row = await this.prisma.fileObject.create({
      data: { ownerUserId: user.id, storageKey: key, mimeType: sig.mime, sizeBytes: file.size, sha256: this.crypto.sha256(file.buffer), purpose: dto.purpose },
    });
    return { id: row.id, mimeType: row.mimeType, sizeBytes: row.sizeBytes, sha256: row.sha256 };
  }

  @Get('files/:id')
  async download(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) id: string, @Res() res: Response, @ClientIp() ip?: string) {
    const f = await this.prisma.fileObject.findUnique({ where: { id } });
    if (!f || !(await this.canRead(user, f.id, f.ownerUserId, f.purpose))) throw Err.notFound();
    await this.audit.record({ actorUserId: user.id, action: 'FILE_READ', resourceType: 'file', resourceId: id, ip });
    const data = await readFile(join(loadConfig().storageDir, f.storageKey));
    res.setHeader('Content-Type', f.mimeType);
    res.setHeader('Content-Disposition', 'attachment');
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.send(data);
  }

  /** Attach lab/radiology reports, images or other documents to a patient record. */
  @Post('patients/:id/documents')
  async attach(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) patientId: string, @Body() dto: AttachDocumentDto) {
    const rel = await this.access.requireChart(user, patientId, 'DOCUMENT_ADD');
    const file = await this.prisma.fileObject.findFirst({ where: { id: dto.fileId, ownerUserId: user.id, purpose: 'MEDICAL_DOCUMENT' } });
    if (!file) throw Err.bad('FILE_INVALID');
    let source: 'PATIENT_REPORTED' | 'CLINICIAN_VERIFIED' = 'PATIENT_REPORTED';
    if (rel === 'GRANT') {
      if (!dto.orgId) throw Err.bad('ORG_REQUIRED');
      await this.access.requireOrgRole(user.id, dto.orgId, ['DOCTOR', 'DENTIST', 'RADIOLOGIST', 'LAB_MANAGER', 'LAB_TECH', 'NURSE']);
      source = 'CLINICIAN_VERIFIED';
    }
    const doc = await this.prisma.medicalDocument.create({
      data: {
        patientId,
        kind: dto.kind,
        title: dto.title,
        fileId: file.id,
        orgId: rel === 'GRANT' ? dto.orgId : null,
        uploadedById: user.id,
        source,
        releasedToPatient: dto.releasedToPatient ?? true,
        studyDate: dto.studyDate ? new Date(dto.studyDate) : null,
      },
    });
    await this.audit.record({ actorUserId: user.id, action: 'DOCUMENT_ADD', resourceType: 'medical_document', resourceId: doc.id, patientId, orgId: doc.orgId });
    const p = await this.prisma.patient.findUnique({ where: { id: patientId }, select: { userId: true } });
    if (source === 'CLINICIAN_VERIFIED' && doc.releasedToPatient && p?.userId) {
      await this.notifications.notify(p.userId, 'DOCUMENT_AVAILABLE', 'نتيجة جديدة', 'أُضيفت وثيقة جديدة إلى سجلك الطبي', { documentId: doc.id });
    }
    return doc;
  }

  @Get('patients/:id/documents')
  async list(@CurrentUser() user: AuthUser, @Param('id', ParseUUIDPipe) patientId: string, @ClientIp() ip?: string) {
    const rel = await this.access.requireChart(user, patientId, 'DOCUMENT_LIST', ip);
    return this.prisma.medicalDocument.findMany({
      where: { patientId, ...(rel === 'GRANT' ? {} : { releasedToPatient: true }) },
      orderBy: { createdAt: 'desc' },
    });
  }

  private async canRead(user: AuthUser, fileId: string, ownerId: string, purpose: string): Promise<boolean> {
    if (ownerId === user.id) return true;
    if (purpose === 'CREDENTIAL') return hasPlatformRole(user, 'PLATFORM_OWNER', 'SUPER_ADMIN');
    if (purpose === 'PAYMENT_RECEIPT') return hasPlatformRole(user, 'FINANCE_ADMIN', 'PLATFORM_OWNER');
    if (purpose === 'MEDICAL_DOCUMENT') {
      const docs = await this.prisma.medicalDocument.findMany({ where: { fileId }, select: { patientId: true, releasedToPatient: true } });
      for (const d of docs) {
        const rel = await this.access.chartRelation(user.id, d.patientId);
        if (rel === 'GRANT' || ((rel === 'SELF' || rel === 'CAREGIVER') && d.releasedToPatient)) return true;
      }
      return false;
    }
    if (purpose === 'MESSAGE_ATTACHMENT') {
      const m = await this.prisma.message.findFirst({
        where: { fileId, conversation: { participants: { some: { userId: user.id } } } },
        select: { id: true },
      });
      return !!m;
    }
    return false;
  }
}
