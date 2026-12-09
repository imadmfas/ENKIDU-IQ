# Contract Requirements Traceability

Source: «عقد برمجة وتشغيل واستثمار مشترك لتطبيق Enkidu IQ», signed 2026-12-07.
Status: **Done** = implemented & tested · **Beta** = working, with listed limits · **Pending** = depends on an external decision or later phase.

## Article 2 — Application specification

| # | Requirement (contract wording, summarised) | Implementation | Status |
|---|---|---|---|
| 2.1 | Annual subscriptions for doctors of all specialties | `SubscriptionPlan`, `Subscription`, 3-month free trial on verification, grace period, manual payment review, renewal extends from the later of now/end | Beta — annual price to be set by joint PRICING decision |
| 2.2 | Accounts and files for doctors and patients | OTP accounts, Master Patient Index with permanent `ENK-IQ-XXXX-XXXX`, doctor profiles with credential verification | Done |
| 2.3 | Electronic payment and transaction management | Payments with idempotency, ledger posting, refunds via correction; Rafidain Mastercard adapter returns `GATEWAY_NOT_CONFIGURED` until a merchant account exists | Pending — merchant account |
| 2.4 | Electronic prescriptions: prepare, store, print | `prescriptions` module; bilingual A5 PDF with verification QR; pharmacy transmission; partial dispensing; duplicate-dispense prevention | Done (interaction checking Pending — licensed drug DB) |
| 2.5 | Medical history and health records | Allergies/conditions with provenance, SOAP encounters with versioned signatures, timeline | Done |
| 2.6 | Storing radiology, ultrasound, lab images and reports | Medical documents (PDF/JPEG/PNG/WebP/DICOM files) uploaded by patients or verified providers | Beta — full LIS/RIS workflow in phase 2 |
| 2.7 | Medication and treatment reminders | Patient/caregiver reminders, minute-precision scheduler, generic wording | Beta — mobile push adapter Pending |
| 2.8 | Private doctor–patient chat rooms | Encrypted-at-rest chat, realtime events, read receipts, de-duplicated sends, abuse report | Done (voice notes/attachments UI in phase 2) |
| 2.9 | Shared management dashboard for both parties with financial and administrative reports | Partners board: policy, recovery progress, per-period totals, governance, ledger, settlements; admin statistics | Done |
| 2.10 | Android, iOS, Windows and web | One Flutter codebase; CI builds web; manual workflow builds Android/Windows/iOS | Beta — store accounts & signing Pending |
| 2.11 | Continuous updates, fixes, data protection | CI on every push, automated tests, audit chain, threat model | Ongoing |

## Articles 3–12

| Article | Requirement | How the system reflects it | Status |
|---|---|---|---|
| 3 | 4 months: beta in 2 months, launch in 2 more | Phase plan in `docs/release-checklist.md`; beta target ≈ 2027-02-07 | On track for beta scope |
| 4.1–4.2 | 1,500,000 IQD for design, programming and first-year hosting | Infrastructure kept minimal (single container + managed PostgreSQL) | — |
| 4.3 | Recovery from net revenue before distribution, by agreed periodic deductions | `RevenuePolicy.investmentPrincipalIqd = 1,500,000`, `recoveryBps` applied before the split, capped at the principal | Done — **rate not yet agreed (seeded at 0%)** |
| 4.4 | Recovery tied to revenue; no personal liability | Recovery only from positive monthly net; losses distribute nothing | Done |
| 5.1–5.2 | Net revenue 70% / 30% on all current and future revenue | Revenue kinds: subscriptions, commissions, advertising, partnerships; versioned policy 7000/3000 bps | Done |
| 5.3 | Deduct approved marketing, hosting, renewals, external services, operating costs | Expense kinds; every expense requires both partners' approval | Done |
| 5.5 | Monthly settlement; both parties see all records | Settlements only for closed months, frozen with hash; ledger readable by both | Done |
| Worked example | 1,000,000 − 200,000 → 560,000 / 240,000 | Reproduced exactly by unit and end-to-end tests | Done |
| 6.2–6.3 | Source code IP belongs to the second party | Repository under the second party's account; licence `UNLICENSED` | — (recommend private repository) |
| 7.4 | Material decisions by both parties | `GovernanceRequest` (pricing, expenses, split, payment destinations, partner rights) | Done |
| 8.1 | Professional liability on clinicians | Signed notes and prescriptions bound to the verified author | Done |
| 8.3 | Confidentiality of medical, personal and financial data | Access model, encryption at rest, audit, need-to-know views | Done |
| 8.4 | Licences and verification of doctors | Manual verification workflow | Done (legal licences Pending) |
| 9.1–9.3 | No exclusion of a partner; no hiding of revenue | Partner roles protected from admin changes; ledger append-only; revenue reversal only by joint correction | Done |
| 10.4 | Rights and user-data protection survive termination | Data export/escrow procedure to be written | Pending |
