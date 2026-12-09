# Enkidu IQ — System Architecture

Status: **Phase 1 (functional beta)** · Last updated: 2026-12-10

## 1. Shape of the system

```mermaid
flowchart LR
  subgraph Clients["One Flutter codebase"]
    A[Android] --- I[iOS] --- W[Windows] --- B[Web / PWA]
  end
  Clients -- "HTTPS · JSON · Bearer JWT" --> API
  Clients -- "WebSocket (ids only)" --> RT
  subgraph Server["Modular monolith (NestJS + TypeScript)"]
    API[REST API /api/v1] --> AC[AccessService<br/>care-grant authorisation]
    RT[Realtime hub /ws]
    AC --> DOM[Domain modules]
    DOM --> AUD[Audit chain]
    DOM --> LED[Finance ledger]
  end
  DOM --> PG[(PostgreSQL 16)]
  DOM --> FS[(File storage<br/>disk → S3-compatible)]
  API -- OTP --> WA[WhatsApp Cloud API]
  API -. "adapter, not yet enabled" .-> PAY[Rafidain Mastercard gateway]
```

**Why a modular monolith.** One deployable unit is the simplest thing that can be secured, backed up and audited by a small team. Domain boundaries are enforced by folder and by the single `AccessService`, so modules (for example messaging or finance) can be extracted later without redesign.

**Why one Flutter codebase.** Android, iOS, Windows and Web share every screen and rule. The spec's preferred split (Flutter for mobile/desktop, Next.js for web) would double the UI work inside the four-month contract window; Flutter Web serves the web and PWA. A separate Next.js public website (SEO for doctor discovery) can be added later against the same API.

## 2. Backend modules (`backend/src`)

| Module | Responsibility |
|---|---|
| `auth` | Phone + WhatsApp OTP, access/refresh tokens with rotation, session list and revocation |
| `access` | The only place that decides who may see a patient (see §4) |
| `audit` | Hash-chained, append-only audit trail; chain verification |
| `patients` | Master Patient Index, Enkidu IDs, allergies/conditions (with provenance), caregivers & dependants, QR sharing, grants, access log, emergency access, reminders, timeline |
| `orgs` | Clinics, pharmacies, labs, radiology, hospitals; memberships and staff roles; public discovery |
| `doctors` | Professional profile, credential files, availability, public discovery, slot computation |
| `appointments` | Booking (idempotent, overlap-proof), cancel, reschedule, check-in queue numbers, no-show |
| `encounters` | SOAP notes: draft → sign (frozen) → amendments with reasons; release to patient |
| `prescriptions` | E-prescribing, allergy screen with override, QR verification, pharmacy transmission, atomic partial dispensing |
| `files` | Signature-checked uploads, authorised downloads, medical documents (lab/imaging reports and images) |
| `messaging` | Patient↔treating-doctor and professional↔professional chat; encrypted bodies; read receipts |
| `notifications` | In-app notifications (generic wording), medication and appointment reminders |
| `finance` | Subscriptions, manual payment review, append-only ledger, two-partner governance, monthly settlements |
| `admin` | Verification queues, user roles (partner rights protected), audit search, aggregate statistics |

API reference: `docs/api/openapi.json` (also served at `/api/docs` outside production).

## 3. Data model (ERD)

```mermaid
erDiagram
  USER ||--o{ SESSION : has
  USER ||--o{ MEMBERSHIP : holds
  ORGANIZATION ||--o{ MEMBERSHIP : employs
  USER ||--o| PATIENT : "own record"
  USER ||--o| DOCTOR_PROFILE : "professional"
  USER ||--o| PARTNER : "contract party"
  PATIENT ||--o{ PATIENT_CAREGIVER : "cared for by"
  PATIENT ||--o{ ALLERGY : has
  PATIENT ||--o{ CONDITION : has
  PATIENT ||--o{ CARE_GRANT : "shares with"
  PATIENT ||--o{ SHARE_TOKEN : issues
  PATIENT ||--o{ APPOINTMENT : books
  ORGANIZATION ||--o{ APPOINTMENT : hosts
  ORGANIZATION ||--o{ DOCTOR_AVAILABILITY : "hours at"
  PATIENT ||--o{ ENCOUNTER : has
  ENCOUNTER ||--|{ ENCOUNTER_VERSION : "versions (signed = frozen)"
  PATIENT ||--o{ PRESCRIPTION : receives
  PRESCRIPTION ||--|{ PRESCRIPTION_ITEM : contains
  PRESCRIPTION_ITEM ||--o{ DISPENSE : "dispensed as"
  PATIENT ||--o{ MEDICAL_DOCUMENT : has
  MEDICAL_DOCUMENT }o--|| FILE_OBJECT : stores
  CONVERSATION ||--|{ CONVERSATION_PARTICIPANT : between
  CONVERSATION ||--o{ MESSAGE : contains
  USER ||--o{ NOTIFICATION : receives
  PATIENT ||--o{ MEDICATION_REMINDER : sets
  USER ||--o{ SUBSCRIPTION : subscribes
  USER ||--o{ PAYMENT : pays
  PAYMENT ||--o| LEDGER_ENTRY : "posted as"
  GOVERNANCE_REQUEST ||--o| REVENUE_POLICY : "creates version"
  LEDGER_ENTRY }o--|| MONTHLY_SETTLEMENT : "summarised in"
  AUDIT_EVENT }o--o| PATIENT : "about"
```

Schema source of truth: `backend/prisma/schema.prisma`; migration with hand-written integrity rules: `backend/prisma/migrations/*_init/migration.sql`.

### Integrity rules enforced by PostgreSQL itself
- `appointments_no_overlap` — exclusion constraint (`btree_gist`): one doctor cannot hold two live appointments whose time ranges overlap, even under concurrent requests.
- Triggers forbid `UPDATE`/`DELETE` on `audit_events`, `ledger_entries`, `monthly_settlements`, `revenue_policies` and `dispenses`.
- A trigger forbids changing or deleting an `encounter_versions` row once `signed_at` is set.
- `CHECK` constraints: positive quantities, revenue split sums to 100%.
- Unique idempotency keys on appointments, prescriptions, dispenses, payments and messages.

## 4. Authorisation model

1. **Authentication** — every request carries a 15-minute JWT whose session row is re-checked on each call (instant revocation). Roles are read from the database, never from the token.
2. **Platform roles** (`PLATFORM_OWNER`, `SUPER_ADMIN`, `TECH_ADMIN`, `FINANCE_ADMIN`, `SUPPORT`, `AUDITOR`) govern administration only. **None of them opens a clinical record.**
3. **Organisation roles** (`ORG_OWNER`, `DOCTOR`, `DENTIST`, `PHARMACIST`, `LAB_MANAGER`, `LAB_TECH`, `RADIOLOGIST`, `NURSE`, `RECEPTIONIST`) apply inside one *verified* organisation; organisations are isolated from each other.
4. **Clinical access (ABAC)** — a clinician reaches a chart only through an active, expiring `CareGrant`: created by booking an appointment, by scanning the patient's one-time QR, by registering a walk-in, or by audited emergency access (2 h, justification required, patient notified, not revocable by the patient, listed for auditors). Patients and their caregivers can list and revoke grants.
5. **Need-to-know views** — pharmacists see identity, age, sex, allergies and the prescription items, never diagnoses or notes. Public prescription verification reveals validity and prescriber only.
6. **Non-disclosure** — when access is missing the API answers `404`, so the existence of a record is not revealed. The Enkidu patient ID is never accepted as a lookup key.

## 5. Encryption and secrets
- TLS terminates at the hosting edge (TLS 1.3 where supported); HSTS via Helmet.
- Clinical note content and message bodies: AES-256-GCM at application level, keys derived with HKDF from `DATA_ENCRYPTION_KEY`; content hash stored for integrity. Disk/volume encryption of the database host is a deployment requirement.
- OTP codes, refresh tokens, share tokens and prescription tokens are stored only as HMAC-SHA256 digests.
- Messaging is **not end-to-end encrypted**: the server can decrypt so that clinically relevant conversations remain part of the lawful record and can be produced under authorised access. This is a deliberate, documented trade-off (spec §13).

## 6. Iraq-specific behaviour
Asia/Baghdad time (UTC+3, no DST) for schedules, reminders and settlement periods; Iraqi mobile number normalisation (Arabic-Indic digits accepted); the 19 governorates; IQD integer money; Levantine/Iraqi month names in Arabic UI; idempotency keys on every write that a flaky connection might repeat.

## 7. Known architectural gaps (tracked in `docs/release-checklist.md`)
S3-compatible storage + malware scanning; push notifications (FCM/APNs); SMS/e-mail channels; HL7 FHIR façade; DICOM/PACS; licensed drug knowledge base; encrypted offline mode; Kurdish localisation; horizontal scaling of the realtime hub (Redis adapter).
