# Role & Permission Matrix

All rules are enforced on the server. "Grant" = an active, unexpired `CareGrant` for that patient (appointment, QR share, registration, emergency).

| Capability | Patient (self/caregiver) | Doctor / Dentist (verified) | Nurse / Reception | Pharmacist | Lab / Radiology staff | Org owner | Platform admins | Partners | Auditor |
|---|---|---|---|---|---|---|---|---|---|
| View own chart & timeline | ✔ | — | — | — | — | — | ✘ | ✘ | ✘ |
| View a patient's chart | — | with grant | with grant (registration/QR) | ✘ | with grant (QR) | ✘ | ✘ | ✘ | ✘ |
| Add allergy / condition | patient-reported | clinician-verified (grant) | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ |
| Write / sign / amend SOAP note | ✘ | own notes, grant + verified clinic | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ |
| Read released notes | ✔ | grant | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ |
| Issue / cancel prescription | ✘ | ✔ (grant, verified clinic) | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ |
| Send prescription to pharmacy | ✔ | ✔ | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ |
| Dispense (need-to-know view) | ✘ | ✘ | ✘ | ✔ (scanned code or sent to their pharmacy) | ✘ | ✘ | ✘ | ✘ | ✘ |
| Attach lab/imaging documents | patient-reported | ✔ | ✔ (nurse) | ✘ | ✔ | ✘ | ✘ | ✘ | ✘ |
| Book / cancel appointment | ✔ | ✔ | ✔ (own org) | ✘ | ✘ | ✔ (own org) | ✘ | ✘ | ✘ |
| Check-in & queue | ✔ (on the day) | ✔ | ✔ (own org) | ✘ | ✘ | ✔ | ✘ | ✘ | ✘ |
| Message | treating doctor only | patients with grant, professionals | professionals | professionals | professionals | ✘ | ✘ | ✘ | ✘ |
| Share via QR / revoke grants / see access log | ✔ | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ |
| Emergency (break-glass) access | ✘ | ✔ (audited, 2 h) | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ | review list |
| Manage organisation staff | ✘ | ✘ | ✘ | ✘ | ✘ | ✔ | ✘ | ✘ | ✘ |
| Verify doctors / organisations | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ | Owner, Super admin | (as owners) | ✘ |
| Assign platform roles | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ | Owner, Super admin (not on partners) | via governance | ✘ |
| Review manual payments | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ | Finance admin, Owner | ✘ | read |
| Ledger, dashboard, settlements | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ | Finance admin | ✔ | read |
| Expenses, split, pricing, payment destinations, partner rights | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ | ✘ | **both partners must approve** | ✘ |
| Audit log metadata & chain verification | own access log | ✘ | ✘ | ✘ | ✘ | ✘ | Owner, Tech (verify) | ✘ | ✔ |

Customer support, technical and financial administrators intentionally have **no** route to clinical content.
