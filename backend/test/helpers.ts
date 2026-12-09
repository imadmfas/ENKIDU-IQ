import { INestApplication } from '@nestjs/common';
import { execSync } from 'child_process';
import { randomBytes, randomUUID } from 'crypto';
import request from 'supertest';

export const TEST_DB = process.env.TEST_DATABASE_URL ?? 'postgresql://postgres@localhost:5432/enkidu_test';

export function configureTestEnv() {
  process.env.NODE_ENV = 'test';
  process.env.DATABASE_URL = TEST_DB;
  process.env.JWT_SECRET = randomBytes(32).toString('hex');
  process.env.DATA_ENCRYPTION_KEY = randomBytes(32).toString('base64');
  process.env.OTP_DRIVER = 'console';
  process.env.STORAGE_DIR = `/tmp/enkidu-test-storage-${process.pid}`;
  process.env.DISABLE_SCHEDULER = 'true';
}

/**
 * Recreates the disposable test schema. Guarded: only runs against a database whose
 * name ends in "_test", so it can never touch a development or production database.
 */
export function resetDatabase() {
  const dbName = new URL(TEST_DB).pathname.replace('/', '');
  if (!dbName.endsWith('_test')) throw new Error(`Refusing to reset non-test database "${dbName}"`);
  const env = { ...process.env, DATABASE_URL: TEST_DB };
  execSync('npx prisma db execute --stdin --schema prisma/schema.prisma', { env, input: 'DROP SCHEMA IF EXISTS public CASCADE; CREATE SCHEMA public;', stdio: ['pipe', 'pipe', 'pipe'] });
  execSync('npx prisma migrate deploy', { env, stdio: 'pipe' });
  execSync('npx ts-node src/seed/seed.ts', { env: { ...process.env, DATABASE_URL: TEST_DB }, stdio: 'pipe' });
}

let phoneCounter = 0;
/** Synthetic, clearly-fake Iraqi numbers (0770 000 xxxx) — never real people. */
export function fakePhone() {
  phoneCounter++;
  return `0770000${String(1000 + phoneCounter).padStart(4, '0')}`;
}

export const key = () => randomUUID();

export class Api {
  constructor(
    private readonly app: INestApplication,
    public token?: string,
  ) {}
  private h(r: request.Test) {
    return this.token ? r.set('Authorization', `Bearer ${this.token}`) : r;
  }
  get(path: string) {
    return this.h(request(this.app.getHttpServer()).get(`/api/v1${path}`));
  }
  post(path: string, body?: object) {
    return this.h(request(this.app.getHttpServer()).post(`/api/v1${path}`)).send(body ?? {});
  }
  put(path: string, body?: object) {
    return this.h(request(this.app.getHttpServer()).put(`/api/v1${path}`)).send(body ?? {});
  }
  patch(path: string, body?: object) {
    return this.h(request(this.app.getHttpServer()).patch(`/api/v1${path}`)).send(body ?? {});
  }
  delete(path: string) {
    return this.h(request(this.app.getHttpServer()).delete(`/api/v1${path}`));
  }
  upload(purpose: string, buf: Buffer, name = 'f.pdf') {
    return this.h(request(this.app.getHttpServer()).post('/api/v1/files')).field('purpose', purpose).attach('file', buf, name);
  }
}

export const PDF = Buffer.from('%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF\n');
