# LAIS.RDA — Land Acquisition Information System

A self-contained, local demonstration of an end-to-end land-acquisition workspace. It uses a PowerShell HTTP API, a JSON file store, and a dependency-free browser interface; no accounts, paid services, external APIs, or secrets are required.

> **Requirements source:** The source PDF is not present in this repository. This prototype follows the detailed LAM 001–028 workflow summary supplied in the request. It is a demonstrator, not a legal interpretation, complete statutory implementation or production system. Confirm each rule, notice period, form and statutory mapping against the controlling documents and authorized counsel before operational use.

## Run locally

On Windows with Windows PowerShell 5.1 or PowerShell 7:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\server.ps1
```

Open [http://127.0.0.1:5080](http://127.0.0.1:5080). The first run copies `data\demo-data.json` to `.data\acquisitions.json`; subsequent workflow updates persist in that local file. Delete that specific `.data\acquisitions.json` file to reset the demo to its seed data.

The server binds to loopback only. Keep it local; it is not intended to be exposed to a network.

## Demo access

Staff sign in with a role and the shared demo-only password `Demo-Only-NotASecret-2026!`. Available roles are Acquisition Officer, Lands Division, Highway / Project, Survey, Valuation, Line Ministry, Land Ministry, Legal, and Accounts. Passwords are stored as per-account salted PBKDF2-SHA256 hashes; five unsuccessful attempts temporarily lock that role/email and client address. Signed-in staff can change their password; doing so invalidates the account's existing sessions and rotates the current session. Sessions are held in memory, expire after eight hours, and use HttpOnly, SameSite=Strict cookies. This is demo authentication, not organizational SSO.

The first server run copies `data\demo-users.json` to `.data\users.json`. Password changes persist in that local file. To reset demo accounts and passwords, stop the server and delete the specific `.data\users.json` file; the seed accounts and shared demo password are copied again at next start. To reset uploaded test documents, stop the server and remove the specific `.data\documents` directory. Do not use the published demo credential for any real account.

Lands Division has a restricted **User management** area for listing fictional staff and claimant portal accounts, creating staff accounts with existing roles, editing staff profile/role, activating or deactivating accounts, clearing staff lockouts, and resetting staff passwords. Passwords must be 12–128 characters and contain uppercase, lowercase, a number, and a symbol; created or reset credentials can require a password change at next sign-in. Account changes are saved in `.data\users.json` or `.data\acquisitions.json` and recorded in the local security audit trail. The directory intentionally omits claimant NICs and does not provide claimant password operations.

Claimants use the separate status service: the server verifies a fictional seeded NIC, then issues a claimant-scoped session.

The claimant demo accepts fictional seed NICs such as `000000000V`. After verification, the response is limited to that claimant's name, claim reference, lot, status, preferred language and update date. It does not expose NIC, contact details, identity documents, bank details, evidence or compensation amounts. Staff API responses also omit raw NIC values; claimant matching happens server-side. Newly registered demo claimants do not collect NICs and therefore cannot sign into the claimant portal.

## Included workflows

- Project register with SLRAMS, road, district, area, project route and lot progress.
- A role-owned statutory sequence from initiation and tracing through Section 44, including Section 38A on the expedited route.
- Sections 2–44 are represented in sequence. Sections lacking source-PDF mapping are explicitly marked "procedure mapping required" and do not silently claim statutory behavior.
- Section 4 route approval updates the project route; route changes are blocked after the corresponding Section 38A or normal-route possession / vesting branch has begun.
- A navigable LAM 001–028 workbench with role-gated, persistent project, tracing, notice, claim, inquiry, valuation, award, appeal, deposit, payment, possession, vesting, divesting, resettlement, retention, document, notification, report and audit records.
- Server-side role checks, one-current-stage gating, required completion notes, separate Line Ministry and Lands Division approvals for Section 2, applicable DS-consent checks, SLRAMS demo validation, a configurable minimum inquiry-notice gate, valuation-before-award, award/claimant/positive-amount checks before vouchers and payments, and appeal-finality-before-vesting.
- Normal-route possession requires payment or a court deposit; expedited possession requires completed Section 38A authority and can calculate clearly labeled demo interest.
- Schematic lot map, lot status/risk cards that advance with saved workflow records, a data-derived risk profile and lot-register coverage summary, claimant register, preferred language, nominee and evidence checklist.
- Optional PDF, PNG, JPEG and UTF-8 text evidence attachments (5 MiB maximum) stored under the local `.data\documents` directory. Uploads are signature/type checked, kept outside the public web root, recorded in the audit trail and downloadable only by the assigned document roles.
- Objections, inquiry/hearing, valuation, awards, appeals, legal matters, vouchers, compensation, possession, vesting, resettlement, retention and audit screens backed by saved local records.
- Clearly labeled local simulations for SLRAMS, Survey, Government Printer, Valuation, ministries, Registrar General, AP Finance, Fixed Assets and project management; no external calls are made.
- Multilingual document/evidence records, deadline reminders, management/road/lot CSV reports, responsive layout and local search/filter controls.

All seed records, names, references, amounts, dates and NICs are fictional. Uploaded documents must also be fictional and non-sensitive: the local files are not encrypted, malware-scanned, backed up or suitable for real claimant evidence. The map is schematic and not cadastral data. The 14-day inquiry notice interval is an editable demo policy, not a statutory period.

## Tests

Run the API/login/workflow and Lands Division account-administration integration checks from PowerShell:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\run.ps1
```

The test starts an isolated server on port 5081 with a temporary data directory. It checks password rejection and failed-login lockout, password changes and session revocation, logout, claimant-scoped authentication and privacy, role-based work areas, dual authority and DS consent, simulated SLRAMS validation, inquiry notice timing, award and payment gates, persistence, simulated integrations, late claims, expedited interest, normal-route payment/deposit prerequisites, appeal finality, vesting, divesting and the normal-route Section 38 branch.

## Production integration boundary

The staff role picker and in-memory cookie sessions are not production authentication. Claimant NIC matching is a local demo-only verification step, not a production identity assurance method. The local JSON store is not a transactional or multi-user database. For operational use, replace demo sign-in with the organization's SSO/OIDC integration, establish an approved claimant identity-verification flow, enforce least-privilege assignments in an identity-aware backend, use a supported transactional datastore, protect evidence and personal data, and provide tamper-evident audit retention, backups, monitoring and approved legal retention policies. Validate statutory rules, stage definitions, forms, notices, deadlines and integration contracts against the controlling documents and agency counsel before use. No identity, payment, document-storage, mapping or government integration is connected.
