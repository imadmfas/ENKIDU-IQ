# Deployment Guide

## 0. Current staging environment
- Web app: https://imadmfas.github.io/ENKIDU-IQ/ (built by `pages.yml`)
- API: https://enkidu-iq-api-staging.onrender.com (Render Blueprint `render.yaml`, free plans)
- Open trial: `DEMO_OPEN_ACCESS=true` — no sign-in; visitors pick a role (patient, doctor, pharmacy, reception, lab, platform admin, partners) on the home page and can switch at any time. Turn it off (remove the variable) to return to phone sign-in.
- Mode: `DEPLOYMENT_KIND=staging`, `OTP_DRIVER=staging` — only the test numbers 0770 000 0001…0007 can sign in, and the code is shown on screen. Synthetic demo data is seeded on start. **Never enter real patient data here.**

## 1. Components
- **API**: `backend/Dockerfile` (Node 22, non-root user, runs migrations on start, health check at `/health`).
- **Database**: PostgreSQL 16 with the `btree_gist` extension (available on all mainstream managed PostgreSQL services).
- **Files**: a persistent volume mounted at `/data/storage` (beta). Move to S3-compatible storage before public release.
- **Apps**: Flutter builds produced by GitHub Actions (`release-builds.yml`) and the web/PWA via `pages.yml`.

## 2. Required environment (see `backend/.env.example`)
| Variable | Notes |
|---|---|
| `DATABASE_URL` | Use TLS (`?sslmode=require`) to the managed database |
| `JWT_SECRET` | `openssl rand -hex 32` |
| `DATA_ENCRYPTION_KEY` | `openssl rand -base64 32` — **back it up offline; losing it makes notes and messages unreadable** |
| `OTP_DRIVER=whatsapp` | with `WHATSAPP_TOKEN`, `WHATSAPP_PHONE_NUMBER_ID`, `WHATSAPP_OTP_TEMPLATE` (an approved *authentication* template with a copy-code button) |
| `WHATSAPP_REMINDER_TEMPLATE` (optional) | approved *utility* template for visit reminders, 5 body variables: patient name, doctor, clinic, day+date, time (e.g. «مرحباً {{1}}، نذكّرك بموعد مراجعتك لدى د. {{2}} في {{3}} يوم {{4}} الساعة {{5}}»). Uses the same token/number as OTP. When unset, clinics send reminders from their own phone with the one-tap wa.me button and patients still get in-app reminders. |
| `CORS_ORIGINS` | The web app origin(s) only |
| `PARTNER1_PHONE`, `PARTNER2_PHONE` | Used once by `npm run seed` to create the two partners |

The server refuses to start in production with the console OTP driver or with weak secrets.

## 3. First deployment
```bash
docker build -t enkidu-api ./backend
docker run -d --name enkidu-api -p 3000:3000 --env-file .env -v enkidu-files:/data/storage enkidu-api
docker exec enkidu-api npx ts-node prisma/seed.ts   # or run the seed from CI once
curl https://api.<domain>/health
```
Then set the repository variable `API_BASE_URL=https://api.<domain>` and run the *Deploy web app* workflow.

## 4. Backups and recovery
- Daily encrypted logical backups (`pg_dump -Fc`) plus provider point-in-time recovery.
- Keep `DATA_ENCRYPTION_KEY` separately from database backups.
- Quarterly restore test into a scratch database, then run `GET /api/v1/admin/audit/verify` and `GET /api/v1/finance/ledger/verify` to prove both chains are intact.

## 5. Mobile release keys
Android release signing currently uses the debug key (beta only). For Google Play, create an upload keystore, store it as repository secrets, and keep an offline copy with both partners.
