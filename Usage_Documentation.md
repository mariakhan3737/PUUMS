# PUUMS — Usage & Viva Walkthrough Documentation

Step-by-step guide to running **PUUMS** (Pakistan Unified Utility Management System) on any Windows laptop with SQL Server (SSMS) and demonstrating every screen, live cross-screen update, trigger, stored procedure, and ACID transaction during the viva.

---

## 1. Setup on Any Windows Laptop (Zero-Config)

1. Ensure **SQL Server** (Express, Developer, or LocalDB) is running.
2. Install Python packages and build the fresh database:
   ```bat
   py -m pip install -r requirements.txt
   py setup_db.py
   py main.py
   ```
   - `app/db.py` auto-detects `localhost\SQLEXPRESS` → `localhost` → `(localdb)\MSSQLLocalDB` and auto-picks `ODBC Driver 17` / `18` / `SQL Server` with **Windows Authentication**.
   - **SSMS:** Connect to `localhost\SQLEXPRESS` (Windows Authentication + **Trust Server Certificate** ✓) to inspect the `puums` database or run `sql/06_demo_queries.sql`.
   - Always re-run `py setup_db.py` right before the viva to start from clean seed data.

---

## 2. Demo Accounts

| Role | Login (`CNIC` or `Email`) | Password | Portal Opened |
|---|---|---|---|
| **Citizen** (Maria Khan — 3 utilities) | `42101-1234567-1` | `pass123` | Customer Portal |
| **Citizen** (Sana Raza — partial payment) | `42101-3456789-3` | `pass123` | Customer Portal |
| **Employee** (Fatima Noor — K-Electric, Karachi East) | `fatima.noor@puums.pk` | `pass123` | Employee Portal |
| **Employee** (Usman Tariq — SSGC, Karachi East) | `usman.tariq@puums.pk` | `pass123` | Employee Portal |
| **Employee** (Ahmad Khan — KWSC Water, Karachi East) | `ahmad.khan@puums.pk` | `pass123` | Employee Portal |
| **Super-Admin** | `admin@puums.pk` | `admin123` | Admin Portal |

> Every portal has **"SQL executed by this screen"** at the bottom so the instructor can see the exact parameterized T-SQL behind every click (with PBKDF2 password hashes automatically redacted as `[REDACTED_HASH]`).

---

## 3. End-to-End Viva Walkthrough (Proving Live Progression)

Follow these 7 steps in order — each step produces live database changes visible in the next screen/portal.

### Step 1 — Registration & RBAC Login (Screens 1 & 2)
1. Click **Don't have an account? Register**.
2. Fill in a new citizen (e.g., CNIC `42101-7777777-7`, password `pass123`, any address/region) → click **Create Account**.
   - **What happens:** `EXEC sp_RegisterCitizen` atomically creates the `Users` row (role hardcoded to `'Citizen'`, salted PBKDF2-SHA256 hash) and primary `Premise` row.
3. Log in with `42101-7777777-7` / `pass123` → opens Customer Portal automatically with **no role dropdown** (role comes from `Users.role`).
4. Click **Log out**.

---

### Step 2 — Citizen Dashboard, Breakdown & Connections (Screens 3, 13, 14)
1. Log in as **Maria Khan** (`42101-1234567-1` / `pass123`).
2. **Dashboard & Bills (Screen 3):**
   - Shows her premise (`vw_PremiseAddress`) and bills (`vw_CitizenActiveBills`). Unpaid bills past due date are flagged **Overdue** in red (`vw_BillBalance`).
   - Double-click her **Sep 2026 Electricity** bill → opens **Detailed Bill Breakdown (Screen 14)** (`vw_BillLineItems`) showing cascading slabs (`100×10 + 50×15`), Fixed charges, FPA, and GST.
3. **My Utility Connections (Screen 13):**
   - Click **Add Connection** → try adding a second **K-Electric** connection on her existing premise → SQL Server rejects it via `UNIQUE(premiseId, providerId)` (`uq_premise_provider`).
   - Try **Deactivate** on a connection → switch back to **Dashboard & Bills** → its bills disappear immediately (active-only view), then **Reactivate** it.

---

### Step 3 — ACID Consolidated Payment, OCC & Ledger (Screens 4 & 16)
1. Open **Consolidated Payment (Screen 4)** and tick both unpaid **Sep 2026** bills (Electricity + Gas).
2. **Rollback Demo A (Network Drop):** Tick **Simulate network drop before COMMIT** → click **Process Payment**.
   - **Result:** Red `ROLLBACK` message. Balances do **not** change. Switch to **Transaction Ledger (Screen 16)** → the failed attempt is logged as `FAIL-00001` from `PaymentAttemptLog`.
3. **Rollback Demo B (Optimistic Concurrency Control):** Tick **Simulate another session editing a bill (stale OCC version)** → click **Process Payment**.
   - **Result:** `ROLLBACK: OCC check failed: a selected bill changed since it was loaded`. Logged as `FAIL-00002`.
4. **Real Commit:** Leave both failure boxes unchecked → click **Process Payment**.
   - **Result:** Green `COMMIT: TXN-0000X successful`. Click **View Receipt** to show `PaymentAllocation` split across both bills.
   - Switch to **Dashboard & Bills** and **Transaction Ledger** — both are already updated automatically (`PortalWindow.refresh_all()`).

---

### Step 4 — Tanker Booking & Helpdesk Complaint (Screens 5 & 15)
1. **Tanker Booking (Screen 5):** Pick Maria's premise, select `2,000 L · KWSC`, toggle **Urgent** (watch estimated cost update live from Rs. 2,500 → Rs. 3,000), click **Book Tanker**.
2. **Helpdesk Complaints (Screen 15):** Pick Maria's **KWSC (Piped Water)** connection, category **Leakage**, enter a description → click **Submit Complaint**.
   - Double-click an existing resolved complaint (e.g., Ticket #1) or click **View Audit History** to show `ComplaintStatusLog` populated by `trg_complaint_status_log`.
3. Click **Log out**.

---

### Step 5 — Employee Queue, Meter Reading & Dispatch (Screens 6, 7, 8)
1. Log in as **Ahmad Khan** (`ahmad.khan@puums.pk` / `pass123` — KWSC Water, Karachi East).
2. **Task Queue (Screen 6):** Both Maria's new **Water Tanker** request and her new **Leakage** complaint appear immediately in his scoped queue (`vw_EmployeeTaskQueue`), with live KPI counts.
3. **Meter Reading (Screen 7):**
   - Pick `KW-55-0912 / WM-33021 · Maria Khan` from the dropdown (no memorizing meter numbers).
   - **Trigger demo:** Enter `100` (below previous reading `940`) for **Oct 2026** → click **Save Reading** → `trg_validate_meter_reading` rejects it.
   - Enter **`965`** for **Oct 2026** → click **Save Reading** → saves cleanly; history table derives `Previous = 940` and `Units = 25` via `LAG()` (`vw_MeterReadingUsage`).
4. **Request & Dispatch Update (Screen 8):**
   - Select Maria's pending `2,000 L` tanker request → choose an available `2,000 L` truck (`TK-210`) → click **Dispatch Tanker** (`EXEC sp_AssignTanker` with `UPDLOCK, ROWLOCK`; `trg_tanker_status_sync` sets truck to `Busy`).
   - Select the dispatched request → click **Mark Delivered** (`trg_tanker_status_sync` frees the truck back to `Available`).
   - Select Maria's complaint → set status **Resolved**, enter resolution notes → click **Update Complaint** → click **Audit History** to show the newly logged row in `ComplaintStatusLog`.
   - Switch back to **Task Queue** — resolved/delivered items are gone and KPIs updated.
5. Click **Log out**.

---

### Step 6 — Admin Setup, Monthly Billing Cycle & Analytics (Screens 9, 10, 11, 12, 17, 18)
1. Log in as **Super-Admin** (`admin@puums.pk` / `admin123`).
2. **Tariff Management (Screen 10):** Show K-Electric's **1 Oct 2026** tariff revision (historical rates preserved). Optionally try adding overlapping slabs (e.g., `0–100` and `50–150`) → rejected by `trg_validate_tariff_slab_overlap`, or duplicate effective date → rejected by `uq_tariff_version`.
3. **Provider & Region Setup (Screen 11):** Try deleting **K-Electric** → blocked by FK integrity. Show `City` and `Province` dropdowns backed by normalized `City → Region`.
4. **Fleet & Staff Configuration (Screen 12):** Show the tanker fleet (`TK-210` is back to `Available`) and staff list; optionally provision a new employee via `sp_ProvisionEmployee`.
5. **Tanker Rate Configuration (Screen 17):** Show versioned KWSC pricing tiers (`1,000 L`, `2,000 L`, `5,000 L`).
6. **Monthly Billing Cycle (Screen 18):**
   - Select **Oct 2026**, Provider **All** → click **Execute Billing Procedure**.
   - **What happens:** `EXEC sp_GenerateMonthlyBills` generates bills for every connection that has an Oct 2026 reading (including Maria's KWSC water meter `965`!), skips connections with no reading yet, **rolls Maria's delivered Oct water tanker charges onto her KWSC bill as a `Water tanker charges` line item**, marks `TankerRequest.isBilled = 1`, and writes a row to `BillingRun`.
7. **Analytics (Screen 9):** Switch to **Oct 2026** — Amount Billed, Regional Consumption Heatmap, and Outstanding Debt all reflect the newly generated bills immediately.
8. Click **Log out**.

---

### Step 7 — Final Cross-Portal Verification & Profile Edit
1. Log back in as **Maria Khan** (`42101-1234567-1` / `pass123`).
2. **Dashboard & Bills:** Her brand-new **Oct 2026 Piped Water** bill is now visible — double-click it to show the `Water tanker charges` line item rolled in automatically.
3. **Helpdesk Complaints:** Her leakage complaint now shows **Resolved** with Ahmad's notes + full **Audit History**.
4. **Profile (top bar):** Click **Profile** to update phone/email or set a new password (hashed with PBKDF2-SHA256 before hitting SQL Server).

---

## 4. Viva Q&A Cheatsheet (Design Justifications)

- **Why doesn't saving a meter reading automatically create a bill?**
  Field readers record readings across the month (and typos may be corrected); month-end billing (`sp_GenerateMonthlyBills`) is a separate Admin batch so all tariffs, FPA/GST, and water tanker deliveries for that month are consolidated accurately and audited in `BillingRun`.
- **Why are there zero circular relationships in the 21-table ERD?**
  `Complaint` links only to `ServiceConnection` (not `Premise` + `Users` + `Provider`), `Tanker` stores `capacityLiters` directly instead of an FK to `TankerRate`, `Payment` drops `cnic`, and `TankerRequest` uses `isBilled` instead of an FK back to `Bill`. Diamonds where two paths represent *different people* (e.g., `TankerRequest` → citizen vs. driver) are valid DAGs, not cycles.
- **Why one `Users` table + `EmployeeProfile` instead of separate `UserAccount`, `Citizen`, `Employee` tables?**
  Eliminates duplicated `email`, `phone`, `name`, `username`, and `role` columns across tables; `EmployeeProfile` is a thin 1:0..1 subtype holding only staff-specific attributes (`jobTitle`, `providerId`, `regionId`).
- **Why is `PaymentAttemptLog` separate from `Payment`?**
  Keeps `Payment` strictly for real settled financial transactions (whose `amountPaid` is derived from `SUM(PaymentAllocation.allocatedAmount)`), while rolled-back/failed attempts are still recorded and shown in `vw_PaymentLedger`.
- **Where are bill totals, balances, statuses, and units consumed stored?**
  Nowhere in base tables — all derived dynamically in `vw_BillBalance` and `vw_MeterReadingUsage` (`LAG()`) so base tables remain strictly in **3NF** with zero update anomalies.
