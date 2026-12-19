# LAIS.RDA — Land Acquisition Information System

A self-contained, local demonstration of an end-to-end land-acquisition workspace. It uses a PowerShell HTTP API, a JSON file store, and a dependency-free browser interface; no accounts, paid services, external APIs, or secrets are required.

> **Requirements source:** The referenced 36-page requirements PDF was not present in the repository or this session's Library. This implementation follows the workflow and role requirements in the request, using the supplied statutory section labels as workflow checkpoints. It is a demonstrator, not a legal interpretation or production system.

## Run locally

On Windows with Windows PowerShell 5.1 or PowerShell 7:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\server.ps1
```

Open [http://127.0.0.1:5080](http://127.0.0.1:5080). The first run copies `data\demo-data.json` to `.data\acquisitions.json`; subsequent workflow updates persist in that local file. Delete that specific `.data\acquisitions.json` file to reset the demo to its seed data.

The server binds to loopback only. Keep it local; it is not intended to be exposed to a network.

## Demo access

The login screen lets you select an organizational role without a password. Available staff roles are Acquisition Officer, Lands Division, Highway / Project, Survey, Valuation, Line Ministry, Land Ministry, Legal, and Accounts. The Public / Claimant role opens the public status-lookup view.

The public lookup accepts only fictional seed NICs, for example `000000000V`. Its response contains a claim reference, lot reference, status, preferred language and update date—not claimant name, NIC, contact details, identity documents, bank details or compensation amounts. Staff app-data responses omit raw NIC values; lookup matching happens server-side.

## Included workflows

- Project register with SLRAMS, road, district, area, project route and lot progress.
- A role-owned statutory sequence from initiation and tracing through Section 44, including Section 38A on the expedited route.
- Sections 2–44 are represented in sequence. Sections lacking source-PDF mapping are explicitly marked "procedure mapping required" and do not silently claim statutory behavior.
- Server-side role checks, one-current-stage gating, required completion notes and an appended demo audit entry.
- Schematic lot map, lot status/risk cards, claimant register, preferred language, nominee and evidence checklist.
- Objections, inquiry/hearing, valuation, awards, appeals, legal matters, vouchers, compensation, possession, vesting, resettlement, retention and audit screens.
- Responsive layout, local search/filter controls, demo CSV lot export and a privacy-limited public claimant lookup.

All seed records, names, references, amounts, dates and NICs are fictional. The map is schematic and not cadastral data.

## Tests

Run the API/login/workflow integration checks from PowerShell:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\run.ps1
```

The test starts an isolated server on port 5081 with a temporary data directory, checks login protection and public lookup privacy, verifies role-denied and authorized stage actions, checks the normal route skips Section 38A, then confirms a workflow transition and audit event.

## Production integration boundary

The demo's role picker and in-memory cookie sessions are not authentication. Its local JSON store is not a transactional or multi-user database. For operational use, replace the demo sign-in with the organization's SSO/OIDC integration, enforce least-privilege assignments in an identity-aware backend, use a supported transactional datastore, protect uploaded evidence and personal data, and provide tamper-evident audit retention, backups, monitoring and approved legal retention policies. Validate statutory rules, stage definitions, forms, notices and deadlines against the controlling documents and agency counsel before use. No identity, payment, document-storage or mapping service is connected.
