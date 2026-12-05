# PUUMS – Pakistan Unified Utility Management System (CS355, Group 2)

Strictly 3NF, cycle-free **Microsoft SQL Server (T-SQL / SSMS)** schema (21 tables) + complete 18-screen **PyQt5 + `pyodbc`** desktop application (Windows Authentication, matching Lab 10).

## 1. Setup on Windows (5 min)

```bat
pip install -r requirements.txt
```
1. Open `app/config.py` and set `DB_SERVER` to your SSMS server name (e.g. `localhost\SQLEXPRESS` or `localhost`; `USE_WINDOWS_AUTH = True` uses Windows Authentication by default).
2. Build the database (drops and recreates `puums`, then loads demo data):
   ```bat
   py setup_db.py
   ```
3. Run the app:
   ```bat
   py main.py
   ```
Re-run `py setup_db.py` right before the demo to start from clean data.

Alternative: open and execute `sql/01_schema.sql` → `sql/05_seed.sql` in **SSMS** in order (all scripts use standard `GO` batches).

## 2. Demo logins (password `pass123` unless noted)

| Role | Username | Opens |
|---|---|---|
| Citizen | `42101-1234567-1` (Maria Khan) | Customer Portal |
| Citizen | `42101-3456789-3` (Sana Raza, partly paid) | Customer Portal |
| Employee – K-Electric meter reader | `fatima.noor@puums.pk` | Employee Portal |
| Employee – SSGC meter reader | `usman.tariq@puums.pk` | Employee Portal |
| Employee – KWSC dispatcher/water readings | `ahmad.khan@puums.pk` | Employee Portal |
| Super-Admin | `admin@puums.pk` / `admin123` | Admin Portal |

No role dropdown: the portal is chosen from `Users.role`.

## 3. Implementation progress: 18 of 18 screens (100%)

| # | Screen | Status | Main SQL |
|---|---|---|---|
| 1 | Login | Done | Unified `Users` + `EmployeeProfile` lookup with PBKDF2-SHA256 verification |
| 2 | Citizen Registration | Done | `sp_RegisterCitizen` (`Users` + `Premise`, one transaction) |
| 3 | Citizen Dashboard & Bills | Done | `vw_PremiseAddress`, `vw_CitizenActiveBills` |
| 4 | **Consolidated Bill Payment (transaction screen)** | Done | `sp_ProcessPayment` (OCC, `Payment` + `PaymentAllocation` / `PaymentAttemptLog`) |
| 5 | On-Demand Water Tanker Booking | Done | `TankerRequest` + `TankerRate` (auto-rolls delivered charges onto premise bill) |
| 6 | Employee Operations Queue | Done | `vw_EmployeeTaskQueue` |
| 7 | Meter Reading Entry | Done | `INSERT MeterReading` + `trg_validate_meter_reading` + `vw_MeterReadingUsage` |
| 8 | Request & Dispatch Update | Done | `sp_AssignTanker` (`FOR UPDATE`), `trg_tanker_status_sync`, `trg_complaint_status_log` |
| 9 | Operational Analytics | Done | `vw_CollectionEfficiency`, `vw_OutstandingDebt`, `vw_RegionalConsumption` |
| 10 | **Tariff Management (setup 1)** | Done | CRUD `Tariff`/`TariffSlab` in a transaction, `UNIQUE(providerId, consumerCategory, effectiveDate)` + `trg_validate_tariff_slab_overlap` |
| 11 | **Provider & Region Setup (setup 2)** | Done | CRUD `Provider`, `City` + `Region` (3NF) |
| 12 | **Fleet & Staff Configuration (setup 3)** | Done | CRUD `Tanker` + `sp_ProvisionEmployee` (`Users` + `EmployeeProfile`) |
| 13 | My Utility Connections | Done | CRUD `ServiceConnection`, `Premise` |
| 14 | Detailed Bill Breakdown | Done | `vw_BillLineItems` |
| 15 | Helpdesk & Complaints | Done | `Complaint` → `ServiceConnection` + `ComplaintStatusLog` |
| 16 | Transaction Ledger & Receipts | Done | `vw_PaymentLedger` (`Payment` UNION `PaymentAttemptLog`) |
| 17 | Tanker Rate Configuration | Done | Versioned CRUD on `TankerRate` per provider + capacity |
| 18 | Monthly Billing Cycle | Done | `sp_GenerateMonthlyBills` → `sp_CalculateCascadingTariff` |

Backend: all triggers, stored procedures, and 10 SQL views are implemented with zero `PlaceholderTab`s remaining.

The **"SQL executed by this screen"** panel at the bottom of every portal prints each query the app runs, with real parameter values – use it to answer "show the query behind this screen".

## 4. Suggested 20-minute demo order

1. **ERD (3 min)** – show the ERD/relation schema; point out weak entities `TariffSlab` and `BillLineItem` (composite PKs), and that totals/balances/units are derived in views (3NF).
2. **Login + Register (2 min)** – register a new citizen, then log in with the CNIC.
3. **Citizen – Maria (5 min)**
   - Dashboard → *View Bill* on Sep Electricity: Rs. 2,655 = 100×10 + 50×15 + 200 fixed + 300 FPA + 405 GST.
   - Consolidated Payment: tick Electricity + Gas →
     a) tick *Simulate network drop* → ROLLBACK, nothing changes;
     b) tick *Simulate another session…* → OCC ROLLBACK;
     c) pay normally → COMMIT, *View Receipt*.
   - Ledger shows the successful payment and the two failed (rolled-back) attempts.
4. **Employee – Usman (3 min)** – search `SG-7788-2210`; try a reading below the previous one (trigger rejects it); enter **3335** for Oct 2026 (saves; previous is auto-filled). Optionally log in as Ahmad and enter `KW-55-0912` = **965** for Oct.
5. **Admin (5 min)**
   - Monthly Billing Cycle: Oct 2026, All → generated/skipped log (connections with no reading are skipped). If you entered Maria's water reading, her Oct KWSC bill includes the Rs. 2,500 tanker delivery from 2 Oct.
   - Tariff Management: show the K-Electric revision effective 1 Oct (history preserved); try ADD on an existing date → trigger blocks it.
   - Provider & Region: try deleting K-Electric → foreign key blocks it.
   - Analytics: KPIs, heatmap, outstanding debt.
6. **SQL (2 min)** – open `sql/06_demo_queries.sql` in Workbench; Section B shows every trigger/constraint rejecting bad data.

## 5. ERD & Relational Schema Diagrams (21 Tables · Strictly 3NF · Zero Circular FKs)

> GitHub renders both Mermaid diagrams natively with built-in pan & zoom (white background in Light Mode). See [Usage_Documentation.md](Usage_Documentation.md) for the step-by-step viva walkthrough.

### Entity-Relationship Diagram (Conceptual)
```mermaid
erDiagram
    City ||--o{ Region : contains
    Users ||--o| EmployeeProfile : "is staff"
    Provider ||--o{ EmployeeProfile : employs
    Region ||--o{ EmployeeProfile : "assigned to"

    Users ||--o{ Premise : owns
    Region ||--o{ Premise : locates
    Premise ||--o{ ServiceConnection : has
    Provider ||--o{ ServiceConnection : supplies

    Provider ||--o{ Tariff : defines
    Tariff ||--o{ TariffSlab : "has slabs"

    ServiceConnection ||--o{ MeterReading : records
    EmployeeProfile ||--o{ MeterReading : "read by"

    ServiceConnection ||--o{ Bill : billed
    Bill ||--o{ BillLineItem : "breaks into"
    Payment ||--o{ PaymentAllocation : allocates
    Bill ||--o{ PaymentAllocation : "settled by"
    Users ||--o{ PaymentAttemptLog : "failed attempts"

    Provider ||--o{ BillingRun : "run for"
    Users ||--o{ BillingRun : "triggered by"

    Provider ||--o{ TankerRate : "prices tankers"
    EmployeeProfile ||--o{ Tanker : drives
    Premise ||--o{ TankerRequest : "delivered to"
    TankerRate ||--o{ TankerRequest : "priced at"
    Tanker ||--o{ TankerRequest : fulfills

    ServiceConnection ||--o{ Complaint : "reported on"
    EmployeeProfile ||--o{ Complaint : "assigned to"
    Complaint ||--o{ ComplaintStatusLog : audits
```

### Relational Schema Diagram (All 21 Tables, Columns & Keys)
```mermaid
erDiagram
    City {
        INT cityId PK
        VARCHAR cityName UK
        VARCHAR province UK
    }
    Region {
        INT regionId PK
        VARCHAR regionName UK
        INT cityId FK
    }
    Provider {
        INT providerId PK
        VARCHAR providerName UK
        VARCHAR utilityType
        VARCHAR contactPhone
        VARCHAR department
    }
    Users {
        INT userId PK
        CHAR cnic UK
        VARCHAR firstName
        VARCHAR lastName
        VARCHAR phone
        VARCHAR email UK
        VARCHAR passwordHash
        VARCHAR role
        DATETIME2 createdAt
        DATETIME2 lastLogin
    }
    EmployeeProfile {
        INT userId PK,FK
        VARCHAR jobTitle
        INT providerId FK
        INT regionId FK
    }
    Premise {
        INT premiseId PK
        VARCHAR houseNo
        VARCHAR street
        VARCHAR area
        VARCHAR premiseType
        INT ownerUserId FK
        INT regionId FK
    }
    ServiceConnection {
        INT connectionId PK
        VARCHAR consumerNo UK
        VARCHAR meterNo UK
        DATE connectionDate
        VARCHAR status
        INT premiseId FK
        INT providerId FK
    }
    Tariff {
        INT tariffId PK
        VARCHAR consumerCategory
        DECIMAL fixedCharges
        DECIMAL fpaRate
        DECIMAL gstPercent
        DATE effectiveDate
        INT providerId FK
    }
    TariffSlab {
        INT tariffId PK,FK
        INT slabNumber PK
        INT minUnits
        INT maxUnits
        DECIMAL ratePerUnit
    }
    MeterReading {
        INT readingId PK
        DATE readingMonth
        DATE readingDate
        DECIMAL currentReading
        INT connectionId FK
        INT recordedByUserId FK
    }
    Bill {
        INT billId PK
        DATE billingMonth
        DATE issueDate
        DATE dueDate
        INT occVersion
        INT connectionId FK
    }
    BillLineItem {
        INT billId PK,FK
        INT itemNo PK
        VARCHAR chargeType
        VARCHAR chargeDescription
        DECIMAL units
        DECIMAL unitRate
    }
    Payment {
        INT paymentId PK
        DATETIME2 paymentDate
        VARCHAR paymentMethod
    }
    PaymentAllocation {
        INT allocationId PK
        INT paymentId FK
        INT billId FK
        DECIMAL allocatedAmount
        DATETIME2 allocationDate
    }
    PaymentAttemptLog {
        INT attemptId PK
        INT userId FK
        DECIMAL attemptedAmount
        VARCHAR paymentMethod
        VARCHAR errorReason
        DATETIME2 attemptedAt
    }
    BillingRun {
        INT runId PK
        DATE billingMonth
        INT providerId FK
        INT billsGenerated
        INT billsSkipped
        INT billsFailed
        INT runByUserId FK
        DATETIME2 runAt
    }
    TankerRate {
        INT tankerRateId PK
        INT providerId FK
        INT capacityLiters
        DECIMAL baseFlatRate
        DECIMAL urgencySurcharge
        DATE effectiveDate
    }
    Tanker {
        VARCHAR vehicleNo PK
        INT capacityLiters
        VARCHAR status
        DATE lastMaintenanceDate
        INT driverUserId FK
    }
    TankerRequest {
        INT requestId PK
        DATE deliveryDate
        VARCHAR urgency
        VARCHAR status
        BIT isBilled
        INT premiseId FK
        INT tankerRateId FK
        VARCHAR vehicleNo FK
    }
    Complaint {
        INT ticketId PK
        VARCHAR category
        DATETIME2 filingDate
        NVARCHAR description
        VARCHAR status
        NVARCHAR resolutionNotes
        INT connectionId FK
        INT assignedEmployeeId FK
    }
    ComplaintStatusLog {
        INT logId PK
        INT ticketId FK
        VARCHAR oldStatus
        VARCHAR newStatus
        DATETIME2 changedAt
    }

    City ||--o{ Region : contains
    Users ||--o| EmployeeProfile : "is staff"
    Provider ||--o{ EmployeeProfile : employs
    Region ||--o{ EmployeeProfile : "assigned to"
    Users ||--o{ Premise : owns
    Region ||--o{ Premise : locates
    Premise ||--o{ ServiceConnection : has
    Provider ||--o{ ServiceConnection : supplies
    Provider ||--o{ Tariff : defines
    Tariff ||--o{ TariffSlab : "has slabs"
    ServiceConnection ||--o{ MeterReading : records
    EmployeeProfile ||--o{ MeterReading : "read by"
    ServiceConnection ||--o{ Bill : billed
    Bill ||--o{ BillLineItem : "breaks into"
    Payment ||--o{ PaymentAllocation : allocates
    Bill ||--o{ PaymentAllocation : "settled by"
    Users ||--o{ PaymentAttemptLog : "failed attempts"
    Provider ||--o{ BillingRun : "run for"
    Users ||--o{ BillingRun : "triggered by"
    Provider ||--o{ TankerRate : "prices tankers"
    EmployeeProfile ||--o{ Tanker : drives
    Premise ||--o{ TankerRequest : "delivered to"
    TankerRate ||--o{ TankerRequest : "priced at"
    Tanker ||--o{ TankerRequest : fulfills
    ServiceConnection ||--o{ Complaint : "reported on"
    EmployeeProfile ||--o{ Complaint : "assigned to"
    Complaint ||--o{ ComplaintStatusLog : audits
```

### Key 3NF & Cycle-Free Redesign Decisions

| Change | Why |
|---|---|
| Unified `Users` + thin `EmployeeProfile` (replaces `UserAccount`, `Citizen`, `Employee`) | Eliminates duplicated `email`/`phone`/`name`/`username`/`role` columns across identity tables |
| `City` → `Region` split | Removes transitive dependency `regionId → city → province` |
| `Premise` drops composite `address` (derived in `vw_PremiseAddress`) | Eliminates composite string duplication with `houseNo`/`street`/`area` |
| `Complaint` links only to `ServiceConnection` | Removes `Complaint ↔ Premise ↔ Citizen` circular triangle and `premiseId → cnic` transitive dependency |
| `Tanker` drops FK to `TankerRate`; `TankerRate` is versioned (`tankerRateId`) + linked to `Provider` | Removes `TankerRequest ↔ Tanker ↔ TankerRate` triangle, `capacityTier`/`capacityLiters` duplication, and hardcoded `LIMIT 1` water provider |
| `TankerRequest` links to `Premise` + `isBilled` flag (drops `cnic`, `deliveryAddress`, `cost`) | Derives address/region/cost cleanly, prevents double-billing, and bills the exact premise without creating a cycle back to `Bill` |
| `Bill` drops stored subtotals/status; `MeterReading` drops stored `previousReading`; `Payment` drops `cnic`/`amountPaid` | Pure 3NF — all totals, balances, statuses, and consumption deltas are computed in `vw_BillBalance`, `vw_MeterReadingUsage`, and `vw_PaymentLedger` |
| `PaymentAttemptLog` table | Separates rolled-back/failed payment attempts from settled `Payment` rows without re-introducing a `Payment → Users` cycle |
| `BillingRun.runByUserId` FK → `Users` | Replaces unnormalized free-text `runBy` string |
| Salted `PBKDF2-SHA256` hashing in `app/db.py` + SQL log redaction | Replaces unsalted MySQL `SHA2()` and prevents plaintext passwords from appearing in the GUI SQL log |

## 6. Files

```
app/config.py          SQL Server / pyodbc connection settings
setup_db.py            builds the database on SQL Server (splits on GO)
sql/01_schema.sql      21 tables (strictly 3NF, cycle-free)
sql/02_triggers.sql    triggers
sql/03_views.sql       views
sql/04_procedures.sql  stored procedures
sql/05_seed.sql        Karachi pilot data (Aug & Sep billed, Oct partly read)
sql/06_demo_queries.sql queries per screen + constraint/ACID demos
main.py                start here (loads Tahoma font + XP Luna theme)
app/ui/xp_style.py     Windows XP Luna QSS stylesheet
app/ui/ui_common.py    shared widgets and helpers
app/ui/login_window.py login + registration screens
app/portals/           Citizen / Employee / Admin portals
assets/fonts/          Tahoma font (XP system font)
docs/                  project documentation
```
