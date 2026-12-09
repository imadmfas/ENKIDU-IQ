<p align="center"><img src="brand/enkidu-logo.png" alt="Enkidu IQ" width="520"></p>

# Enkidu IQ — إنكيدو للرعاية الصحية

منصة صحية رقمية متكاملة للعراق، تربط المرضى والأطباء والعيادات والصيدليات والمختبرات ومراكز الأشعة في منظومة واحدة آمنة، وتعمل على أندرويد وآيفون وويندوز والويب.

An integrated, Arabic-first digital-health platform for Iraq connecting patients, doctors, clinics, pharmacies, laboratories and imaging centres — on Android, iOS, Windows and the web.

> **Status: Phase 1 functional beta (in development).** Not yet approved for clinical use. See [`docs/release-checklist.md`](docs/release-checklist.md) for open blockers.

**النسخة التجريبية على الإنترنت · Live demo:** https://imadmfas.github.io/ENKIDU-IQ/ (بيانات تجريبية فقط · synthetic data only)

## ما يعمل الآن · What works today
- **الدخول برقم الهاتف ورمز واتساب** · phone sign-in with WhatsApp one-time codes, session management.
- **بطاقة إنكيدو الصحية** برقم دائم `ENK-IQ-XXXX-XXXX` يعرّف المريض ولا يفتح سجله · permanent patient ID that identifies but never unlocks a record.
- **مشاركة السجل برمز QR مؤقت** يُستعمل مرة واحدة، وسجل يُظهر للمريض من اطّلع على ملفه · one-time QR sharing, patient-visible access log, revocable permissions, audited emergency access.
- **البحث عن الأطباء وحجز المواعيد** مع منع الحجز المزدوج على مستوى قاعدة البيانات · doctor discovery and booking with database-level double-booking prevention, check-in queue.
- **التقرير الطبي بصيغة SOAP**: مسودة ثم توقيع يجمّد النص، والتصحيح يحفظ النسخة الأصلية · signed, versioned clinical notes.
- **الوصفة الإلكترونية** مع تنبيه الحساسية وطباعة PDF عربية إنجليزية برمز تحقق · e-prescriptions with allergy screening, bilingual PDF and verification QR.
- **الصيدلية**: مسح الوصفة وصرف جزئي دون تكرار، وعرض الحد الأدنى اللازم من بيانات المريض · need-to-know dispensing, no double dispensing.
- **المراسلة الآمنة** بين المريض وطبيبه المعالج · encrypted-at-rest messaging.
- **تذكير الدواء والمواعيد** · medication and appointment reminders.
- **لوحة الشريكين**: سجل مالي لا يُعدَّل، وتوزيع 70٪ / 30٪ وفق العقد، وقرارات لا تنفذ إلا بموافقة الطرفين · partners' board with an append-only ledger, 70/30 settlement and two-partner governance.

<p align="center"><img src="brand/screens-doctor.png" width="420" alt="Doctor workspace"> <img src="brand/screens-pharmacy.png" width="420" alt="Pharmacy workspace"></p>

## Repository layout
```
backend/   NestJS + Prisma + PostgreSQL API (modular monolith) — tests in backend/test
app/       Flutter app for Android, iOS, Windows and Web/PWA
brand/     Logo, icons and brand guide
docs/      Architecture & ERD, threat model, permissions, contract traceability, deployment, release checklist, OpenAPI
```

## Run locally
```bash
# API
cd backend && npm ci && cp .env.example .env   # fill JWT_SECRET and DATA_ENCRYPTION_KEY
npx prisma migrate deploy && npx ts-node prisma/seed.ts
DEV_OTP_ENDPOINT=true npm run dev                # http://localhost:3000/api/docs
npm test                                         # needs a PostgreSQL database named enkidu_test

# App
cd app && flutter pub get
flutter run -d chrome --dart-define=API_BASE_URL=http://localhost:3000
```

## Documentation
- [Architecture & ERD](docs/architecture.md)
- [Threat model](docs/security/threat-model.md)
- [Roles & permissions](docs/roles-and-permissions.md)
- [Contract traceability](docs/contract-traceability.md)
- [Deployment](docs/deployment.md)
- [Release checklist & blockers](docs/release-checklist.md)
- [Brand guide](brand/README.md)

## Principles
Patient privacy · clinical safety · no fabricated medical data · no simulated payments · no claimed certifications · every sensitive action audited.

## Ownership
Joint project of the two contract parties (contract of 2026-12-07). Source-code intellectual property belongs to the second party (art. 6/2). All rights reserved; not open source.
