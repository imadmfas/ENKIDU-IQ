# Release Checklist & Known Blockers

Nothing below is claimed as complete unless ticked. Items marked **BLOCKER** must be resolved before any public (non-pilot) release.

## Phase 1 — functional beta (target ≈ 2027-02-07)
- [x] Architecture, data model, integrity rules, threat model
- [x] Authentication (WhatsApp OTP driver), sessions, roles, tenant isolation
- [x] Master Patient Index, QR sharing, access log, emergency access
- [x] Verified doctor accounts, organisations, availability, booking, queue
- [x] SOAP records with signatures and amendments
- [x] E-prescriptions, PDF, verification, pharmacy dispensing
- [x] Secure messaging, notifications, medication reminders
- [x] Subscriptions (free trial), manual payments, ledger, governance, settlements
- [x] Admin verification queues and statistics
- [x] Automated tests (51 API tests on PostgreSQL + app tests) in CI
- [x] Staging deployment (synthetic data): API on Render (free plan, Frankfurt) — https://enkidu-iq-api-staging.onrender.com ; web app on GitHub Pages — https://imadmfas.github.io/ENKIDU-IQ/
- [ ] Live deployment on paid plans (the free database expires 30 days after creation, 2027-01-09; uploads are not persistent; the service sleeps after 15 idle minutes)
- [ ] Domain + TLS — partners to purchase the domain
- [ ] WhatsApp Business account, verified sender number and approved OTP template — **BLOCKER for real logins**
- [ ] Seed the two partners' phone numbers (`PARTNER1_PHONE`, `PARTNER2_PHONE`)
- [ ] Controlled pilot with a small group of doctors and patients

## Phase 2 — release preparation
- [ ] Laboratory Information System workflow (orders → samples → QC → validation → release)
- [ ] Radiology workflow; DICOMweb/PACS integration (originals kept separate from previews)
- [ ] Pharmacy inventory (batches, expiry/FEFO, suppliers, POS, daily closing)
- [ ] Rafidain Mastercard merchant integration using official documentation — **BLOCKER for online payments**
- [ ] Mobile push (FCM/APNs) and optional SMS/e-mail channels
- [ ] Waiting lists, emergency scheduling rules, public holidays
- [ ] Voice notes and file attachments in chat UI
- [ ] Kurdish localisation (ARB migration of strings)
- [ ] Encrypted, time-limited offline access for clinicians
- [ ] Licensed medication knowledge base for interaction checking — **BLOCKER before marketing interaction checks** (until then the UI states they are unavailable)
- [ ] International benchmarking report (spec §2) from verified public documentation
- [ ] User manuals (patient, doctor, pharmacy, laboratory, administrator)

## Security & operations
- [ ] Independent penetration test (OWASP ASVS L2, MASVS L1) — **BLOCKER**
- [ ] Malware scanning of uploads; S3-compatible storage with encryption — **BLOCKER**
- [ ] Secrets in a secrets manager; key-rotation runbook
- [ ] Encrypted off-site backups with a tested restore — **BLOCKER**
- [ ] Load tests for 10k / 100k / 1M patient scenarios with defined objectives
- [ ] Monitoring and alerting without patient data in telemetry
- [ ] Make the GitHub repository private (source code is the second party's IP; contract art. 6.2)

## Legal (Iraq) — to be confirmed by a qualified Iraqi lawyer — **BLOCKERS**
- [ ] Legal basis and licensing for electronic prescriptions and telemedicine
- [ ] Medical-record retention periods and lawful-access procedures
- [ ] Data hosting and cross-border transfer (partners report no in-country hosting requirement; obtain written confirmation)
- [ ] Rules on advertising of healthcare services
- [ ] Controlled-medicine restrictions for e-prescribing
- [ ] Terms of use, privacy notice and consent texts in Arabic and English
- [ ] Agreed rate for investment recovery (contract art. 4/3) entered via joint governance

## Store submission
- [ ] Google Play developer account under the project; upload keystore held by both partners
- [ ] Apple Developer Program account; App Store privacy labels; health-app review notes
- [ ] Windows: MSIX packaging and code-signing certificate
