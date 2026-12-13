/**
 * Centralised, validated configuration. The process refuses to start with
 * missing or weak secrets so that no default credential can reach production.
 */
export interface AppConfig {
  env: 'development' | 'test' | 'production';
  port: number;
  databaseUrl: string;
  jwtSecret: string;
  dataKey: Buffer; // 32 bytes, AES-256-GCM key for clinical/message text
  otpDriver: 'console' | 'whatsapp' | 'staging';
  /** 'staging' = public demo with synthetic data only; 'live' = real patients. */
  deployment: 'live' | 'staging';
  stagingTestPhones: string[];
  /** Staging only: one-tap entry as a demo persona, no OTP (trial period). */
  demoOpenAccess: boolean;
  whatsapp: { token?: string; phoneNumberId?: string; template?: string; lang: string; reminderTemplate?: string; reminderLang: string };
  storageDir: string;
  corsOrigins: string[];
  publicAppUrl: string;
}

let cached: AppConfig | undefined;

export function loadConfig(env: NodeJS.ProcessEnv = process.env): AppConfig {
  if (cached) return cached;
  const mode = (env.NODE_ENV ?? 'development') as AppConfig['env'];
  const missing = (k: string) => {
    throw new Error(`Missing required environment variable ${k}`);
  };

  const jwtSecret = env.JWT_SECRET ?? missing('JWT_SECRET');
  if (jwtSecret.length < 32) throw new Error('JWT_SECRET must be at least 32 characters');

  const dataKeyB64 = env.DATA_ENCRYPTION_KEY ?? missing('DATA_ENCRYPTION_KEY');
  const dataKey = Buffer.from(dataKeyB64, 'base64');
  if (dataKey.length !== 32) throw new Error('DATA_ENCRYPTION_KEY must be 32 bytes, base64-encoded');

  const otpDriver = (env.OTP_DRIVER ?? 'console') as AppConfig['otpDriver'];
  if (mode === 'production' && otpDriver === 'console') {
    throw new Error('OTP_DRIVER=console is not allowed in production');
  }
  const deployment = (env.DEPLOYMENT_KIND ?? 'live') as AppConfig['deployment'];
  if (otpDriver === 'staging' && deployment !== 'staging') {
    // The staging driver shows codes on screen; it must never run against real patients.
    throw new Error('OTP_DRIVER=staging requires DEPLOYMENT_KIND=staging');
  }
  const stagingTestPhones = (env.STAGING_TEST_PHONES ?? '').split(',').map((s) => s.trim()).filter(Boolean);
  if (otpDriver === 'staging' && !stagingTestPhones.length) throw new Error('OTP_DRIVER=staging requires STAGING_TEST_PHONES');
  const demoOpenAccess = env.DEMO_OPEN_ACCESS === 'true';
  if (demoOpenAccess && deployment !== 'staging') throw new Error('DEMO_OPEN_ACCESS requires DEPLOYMENT_KIND=staging');
  if (otpDriver === 'whatsapp' && (!env.WHATSAPP_TOKEN || !env.WHATSAPP_PHONE_NUMBER_ID || !env.WHATSAPP_OTP_TEMPLATE)) {
    throw new Error('OTP_DRIVER=whatsapp requires WHATSAPP_TOKEN, WHATSAPP_PHONE_NUMBER_ID and WHATSAPP_OTP_TEMPLATE');
  }

  cached = {
    env: mode,
    port: Number(env.PORT ?? 3000),
    databaseUrl: env.DATABASE_URL ?? missing('DATABASE_URL'),
    jwtSecret,
    dataKey,
    otpDriver,
    deployment,
    stagingTestPhones,
    demoOpenAccess,
    whatsapp: {
      token: env.WHATSAPP_TOKEN,
      phoneNumberId: env.WHATSAPP_PHONE_NUMBER_ID,
      template: env.WHATSAPP_OTP_TEMPLATE,
      lang: env.WHATSAPP_OTP_LANG ?? 'ar',
      // Approved "utility" template for visit reminders (5 body params: name, doctor, clinic, date, time).
      reminderTemplate: env.WHATSAPP_REMINDER_TEMPLATE,
      reminderLang: env.WHATSAPP_REMINDER_LANG ?? 'ar',
    },
    storageDir: env.STORAGE_DIR ?? './storage',
    corsOrigins: (env.CORS_ORIGINS ?? '').split(',').map((s) => s.trim()).filter(Boolean),
    publicAppUrl: env.PUBLIC_APP_URL ?? 'http://localhost:8080',
  };
  return cached;
}

/** Test helper: lets the e2e suite inject configuration. */
export function resetConfigCache() {
  cached = undefined;
}
