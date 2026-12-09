# Threat Model — Enkidu IQ (Phase 1)

Method: assets → actors → STRIDE per trust boundary → controls → residual risk.
Status labels: **Done** (implemented and covered by automated tests), **Partial**, **Planned** (release blocker or later phase).

## Assets
1. Clinical records (notes, diagnoses, prescriptions, documents, images).
2. Identity data (names, phone numbers, dates of birth).
3. Messages between patients and clinicians.
4. Access history (who saw what).
5. Financial ledger, settlements and partner rights (contract of 2026-12-07).
6. Secrets: JWT secret, data-encryption key, WhatsApp token, future payment keys.

## Actors
Patients and caregivers · verified clinicians · unverified sign-ups · organisation staff · platform administrators · the two partners · external attackers · a malicious insider with database access · a lost or stolen phone.

## STRIDE analysis

| # | Threat | Example | Control | Status |
|---|---|---|---|---|
| S1 | Spoofing a user | Guessing an OTP | 6-digit OTP, 5-minute life, 5 attempts per code, 5 codes/hour/phone, IP throttling, HMAC-stored codes | Done |
| S2 | Spoofing a doctor | Fake licence | Manual credential review; clinical endpoints require `VERIFIED`; credential change resets to `PENDING` | Done (process depends on reviewers) |
| S3 | Session theft | Stolen refresh token | Rotation on every refresh (old token dies), server-side session check per request, device list & revoke | Done |
| T1 | Tampering with notes | Silent edit after signature | DB trigger freezes signed versions; amendments create new versions with reason | Done |
| T2 | Tampering with money | Editing/deleting ledger rows | Append-only triggers + hash chain + chain verification endpoint | Done |
| T3 | Unilateral contract changes | One partner changes 70/30 | Governance requires both partners; partner roles cannot be changed by admins | Done |
| T4 | Malicious uploads | Executable disguised as PDF | Magic-byte allow-list, 15 MB cap, random storage names, `nosniff`, attachment disposition | Partial — antivirus scanning Planned |
| R1 | Repudiation | "I never opened that chart" | Hash-chained audit of chart reads, prescriptions, dispensing, emergency access, admin actions; visible to the patient | Done |
| I1 | IDOR/BOLA | Changing a UUID in the URL | Every patient-scoped route goes through `AccessService`; 404 on no-access | Done |
| I2 | Patient enumeration | Searching by Enkidu ID or phone | No lookup by Enkidu ID; admin user search requires an exact phone; duplicate detection only returns a boolean | Done |
| I3 | Admin curiosity | Admin reads records or chats | Platform roles have no clinical access; conversations require participation | Done |
| I4 | Over-sharing to pharmacy | Pharmacist reads history | Need-to-know dispensing view; chart endpoints closed to pharmacists | Done |
| I5 | Data at rest | DB dump leaked | Notes and messages AES-256-GCM encrypted; secrets hashed | Partial — volume encryption & backup encryption are deployment duties |
| I6 | Leaky notifications | Diagnosis on lock screen | Generic notification wording; reminders omit medicine names | Done |
| I7 | Logs | Patient data in logs | Prisma query logging off; OTP not logged; errors without bodies | Done (review in pen-test) |
| D1 | Brute force / flooding | OTP or API flood | Global and per-route throttling | Partial — WAF/CDN at hosting edge Planned |
| D2 | Double actions on bad networks | Duplicate booking, dispensing, payment | Idempotency keys + unique constraints + row locks | Done |
| E1 | Privilege escalation | Admin grants self `PLATFORM_OWNER` | Owner role only by owners; partner rights only via governance | Done |
| E2 | Break-glass abuse | Emergency access misuse | Verified clinicians only, justification ≥ 20 chars, 2 h, patient notified, auditor list | Done (review process Planned) |

## Residual risks and required actions before public release
1. Independent penetration test (OWASP ASVS L2 / MASVS L1 scope).
2. Malware scanning of uploads; S3-compatible storage with server-side encryption.
3. Key management: move `DATA_ENCRYPTION_KEY` and `JWT_SECRET` to a secrets manager; documented rotation (key versioning prefix `v1.` is already in the ciphertext format).
4. Encrypted, off-site, restore-tested backups.
5. Clinical-safety review of the allergy screen wording (it is a name match, not a pharmacological engine).
6. Legal review of data hosting, retention periods and lawful-access procedures in Iraq.
