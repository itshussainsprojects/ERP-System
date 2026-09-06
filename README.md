<div align="center">

# 🏭 Smart Inventory &amp; Reorder Prediction System

### An end-to-end Oracle ERP inventory module — PL/SQL business logic, a self-adjusting reorder forecast engine, RBAC, a compliance-grade audit trail, documented performance tuning, ETL, and concurrency handling.

<br />

[![Oracle](https://img.shields.io/badge/Oracle-19c%20%2F%2021c%20%2F%2026ai-F80000?style=for-the-badge&logo=oracle&logoColor=white)](https://www.oracle.com/database/)
[![PL/SQL](https://img.shields.io/badge/PL%2FSQL-Packages%20%7C%20Triggers%20%7C%20Jobs-3776AB?style=for-the-badge&logo=oracle&logoColor=white)](https://docs.oracle.com/en/database/oracle/oracle-database/21/lnpls/index.html)
[![APEX](https://img.shields.io/badge/Oracle%20APEX-26.1%20(spec)-FF6600?style=for-the-badge&logo=oracle&logoColor=white)](https://apex.oracle.com/)
[![Forms &amp; Reports](https://img.shields.io/badge/Forms%20%26%20Reports-14.1.2%20(spec)-8A2BE2?style=for-the-badge&logo=oracle&logoColor=white)](https://www.oracle.com/application-development/forms/)

[![Status](https://img.shields.io/badge/core%20system-built%20%26%20live--tested-success?style=flat-square)](#-what-actually-runs-vs-what-is-a-spec)
[![Tests](https://img.shields.io/badge/run-against%20Oracle%2026ai-blue?style=flat-square)](screenshots/evidence/live_run_transcript.md)
[![License](https://img.shields.io/badge/license-MIT-black?style=flat-square)](LICENSE)
[![Made with](https://img.shields.io/badge/made%20with-SQL*Plus%20%2B%20FreeSQL-red?style=flat-square)](#-setting-it-up)

<br />

**[Quick Start](#-setting-it-up) · [Architecture](#-architecture) · [Diagrams](docs/diagrams.md) · [Case Study](CASE_STUDY.md) · [Live Run Transcript](screenshots/evidence/live_run_transcript.md)**

</div>

---

## 📖 Table of contents

- [What this is](#-what-this-is)
- [Why it's different from a typical PL/SQL project](#-why-its-different-from-a-typical-plsql-project)
- [Screenshots](#-screenshots)
- [Architecture](#-architecture)
  - [The one rule](#the-one-rule-every-write-goes-through-pkg_inventory)
  - [Schema (ER diagram)](#schema)
  - [Order lifecycle (sequence diagram)](#placing-and-approving-an-order)
- [Module map](#-module-map)
- [Setting it up](#-setting-it-up)
- [What actually runs vs. what is a spec](#-what-actually-runs-vs-what-is-a-spec)
- [Engineering highlights](#-engineering-highlights)
  - [A bug that only showed up when I ran it](#a-bug-that-only-showed-up-when-i-ran-it)
  - [Tuning proof](#tuning-proof)
  - [ETL migration results](#etl-migration-results)
  - [Statistically-grounded reorder points](#statistically-grounded-reorder-points)
  - [The concurrency demo](#the-concurrency-demo-and-what-actually-happened)
- [Repo layout](#-repo-layout)
- [Résumé bullet points this project backs up](#-résumé-bullet-points-this-project-backs-up)
- [What's left](#-whats-left)
- [Related docs](#-related-docs)

---

## 🎯 What this is

An Oracle-based inventory and purchase-order system built in PL/SQL. It:

- **Tracks stock** across multiple warehouses with a row-locked write path that can't oversell.
- **Predicts when to reorder** using a linear-weighted moving average of past consumption × supplier lead time, plus a statistically-grounded safety-stock calculation (Z-score × σ of daily demand × √lead-time).
- **Enforces role-based permissions** on every write — four roles (admin, approver, clerk, viewer), checked inside the PL/SQL API, not trusted to whatever UI calls it.
- **Keeps a full audit history** — an SCD Type 2 timeline of every order's status changes (`PLACED → FULFILLED → CANCELLED`), plus a generic `audit_log` of column-level changes, both written via autonomous transactions so they survive a rollback.
- **Comes with proof** — real `DBMS_XPLAN` before/after numbers, an ETL run that quarantines dirty rows instead of crashing, and a console transcript from the live build.

> 📚 This is the full enterprise build. The original, smaller PL/SQL-only version lives at
> **[`smart-inventory-plsql`](https://github.com/itshussainsprojects/smart-inventory-plsql)** — this repo is that project re-engineered with RBAC, audit, tuning evidence, ETL, scheduler jobs, and Forms/Reports/APEX specs on top.

---

## 🧩 Why it's different from a typical PL/SQL project

Most student/portfolio PL/SQL projects stop at CRUD plus a trigger or two. This one covers what an Oracle shop actually hires for:

| Area | Typical project | This one |
|---|---|---|
| **Data entry** | Raw `INSERT` statements | One governed API (`pkg_inventory`) — nothing bypasses it. Oracle Forms spec on top. |
| **Security** | None | Four-role RBAC enforced in the PL/SQL layer |
| **Compliance** | None | Full audit trail: who changed what, when, old value → new value (SCD Type 2) |
| **Performance** | Never measured | Real `EXPLAIN PLAN` before/after — cost 3 → 0, captured live |
| **Data engineering** | None | Defensive ETL: 15/20 legacy rows migrated, 5 dirty rows quarantined, batch never aborts |
| **Concurrency** | Assumed | `FOR UPDATE` row locking + `ORA-00060` deadlock detection with retry logic |
| **Forecasting** | Fixed number | Weighted moving average + safety-stock formula with a real service-level target |
| **Automation** | Manual runs | `DBMS_SCHEDULER` nightly reorder scan + weekly audit archive |

The design is deliberately modeled on the **Target Canada 2013 supply-chain failure** (ungoverned bulk data load, no audit trail, static reorder points) — see [`CASE_STUDY.md`](CASE_STUDY.md) for the full write-up.

---

## 📸 Screenshots

Captured from the live Oracle **FreeSQL (26ai)** session used to build and test the system.

<table>
<tr>
<td width="50%" valign="top">
<b>Reorder alerts view</b><br/>
<sub>Suggested reorder quantities from the forecast engine</sub><br/><br/>
<img src="screenshots/01_reorder_alerts.png" alt="Open reorder alerts" />
</td>
<td width="50%" valign="top">
<b>ETL migration errors</b><br/>
<sub>Five dirty legacy rows caught and quarantined instead of crashing the batch</sub><br/><br/>
<img src="screenshots/02_etl_migration_errors.png" alt="ETL migration errors" />
</td>
</tr>
<tr>
<td width="50%" valign="top">
<b>Query plan — before the index</b><br/>
<sub><code>TABLE ACCESS FULL</code> on <code>stock_txn_log</code></sub><br/><br/>
<img src="screenshots/03_tuning_before_fullscan.png" alt="Tuning before" />
</td>
<td width="50%" valign="top">
<b>Query plan — after the index</b><br/>
<sub><code>INDEX RANGE SCAN</code> instead of a full scan</sub><br/><br/>
<img src="screenshots/04_tuning_after_indexscan.png" alt="Tuning after" />
</td>
</tr>
</table>

📄 Full raw console output: **[screenshots/evidence/live_run_transcript.md](screenshots/evidence/live_run_transcript.md)**

---

## 🏗 Architecture

### The one rule: every write goes through `pkg_inventory`

Nothing writes to `orders`, `order_items`, or `stock` directly. Every write goes through `pkg_inventory`, so a permission check, a stock check, and an audit-log entry happen automatically no matter what called it — a script, Forms, or APEX.

```
        caller  (script  /  Oracle Forms  /  Oracle APEX)
                              │
                              ▼
                       ┌─────────────┐        ┌───────────┐
                       │ pkg_inventory│──────▶│  pkg_rbac  │  "is this user allowed?"
                       └──────┬──────┘        └───────────┘
                              │
                              ▼
                       ┌─────────────┐        ┌───────────┐
                       │ Oracle tables│──────▶│  pkg_audit │  "who changed what, when"
                       └──────┬──────┘        └───────────┘
                              │
                              ▼
              compound trigger checks stock levels
              and raises / resolves reorder alerts
```

On top of that: a forecasting function over the last 30 days of consumption (recent days weighted more heavily) × supplier lead time, four RBAC roles, and an audit table that keeps a full timeline of every order's status changes rather than just the current state.

### Schema

```mermaid
erDiagram
    WAREHOUSES ||--o{ STOCK : holds
    WAREHOUSES ||--o{ ORDERS : "ordered for"
    WAREHOUSES ||--o{ STOCK_TXN_LOG : "movement at"
    WAREHOUSES ||--o{ REORDER_ALERTS : "raised at"
    SUPPLIERS  ||--o{ PRODUCTS : supplies
    PRODUCTS   ||--o{ STOCK : "tracked as"
    PRODUCTS   ||--o{ ORDER_ITEMS : "ordered as"
    PRODUCTS   ||--o{ STOCK_TXN_LOG : "moved as"
    PRODUCTS   ||--o{ REORDER_ALERTS : "flagged as"
    ORDERS     ||--o{ ORDER_ITEMS : contains
    ORDERS     ||--o{ STOCK_TXN_LOG : "receipts logged to"
    ORDERS     ||--o{ ORDER_STATUS_HISTORY : "status tracked in"
    APP_ROLES  ||--o{ APP_USERS : "assigned to"
    APP_ROLES  ||--o{ APP_PERMISSIONS : grants

    WAREHOUSES {
        number warehouse_id PK
        varchar2 warehouse_name
        char active_flag
    }
    SUPPLIERS {
        number supplier_id PK
        varchar2 supplier_name
        number lead_time_days
    }
    PRODUCTS {
        number product_id PK
        varchar2 sku_code
        number supplier_id FK
        number reorder_level
        number reorder_qty
    }
    STOCK {
        number product_id PK_FK
        number warehouse_id PK_FK
        number qty_on_hand
    }
    ORDERS {
        number order_id PK
        number warehouse_id FK
        varchar2 status
        varchar2 placed_by
        varchar2 approved_by
    }
    ORDER_ITEMS {
        number order_item_id PK
        number order_id FK
        number product_id FK
        number qty_ordered
    }
    STOCK_TXN_LOG {
        number txn_id PK
        number product_id FK
        number warehouse_id FK
        varchar2 txn_type
        number qty
    }
    REORDER_ALERTS {
        number alert_id PK
        number product_id FK
        number warehouse_id FK
        varchar2 status
    }
    ORDER_STATUS_HISTORY {
        number history_id PK
        number order_id "no FK — see note"
        varchar2 status
        timestamp valid_from
        timestamp valid_to
    }
    APP_ROLES { number role_id PK
        varchar2 role_name }
    APP_USERS { number user_id PK
        varchar2 username
        number role_id FK }
    APP_PERMISSIONS { number permission_id PK
        number role_id FK
        varchar2 action_name }
```

> `ORDER_STATUS_HISTORY.order_id` deliberately has **no** foreign key. It had one originally, and it caused a real deadlock — see [A bug that only showed up when I ran it](#a-bug-that-only-showed-up-when-i-ran-it).

### Placing and approving an order

```mermaid
sequenceDiagram
    participant Caller as Caller (script / Forms / APEX)
    participant Inv as pkg_inventory
    participant RBAC as pkg_rbac
    participant DB as Oracle tables
    participant Trig as triggers
    participant Audit as pkg_audit

    Caller->>Inv: place_order(warehouse, product, qty, username)
    Inv->>RBAC: require_permission(username, 'PLACE_ORDER')
    RBAC-->>Inv: ok (or raises ORA-20010)
    Inv->>DB: insert into orders (status = PLACED)
    DB->>Trig: trg_audit_order_insert fires
    Trig->>Audit: log_change('ORDERS', ..., 'INSERT')
    Trig->>DB: insert into order_status_history (PLACED)
    Inv->>DB: insert into order_items
    Inv-->>Caller: order_id

    Caller->>Inv: approve_order(order_id, username)
    Inv->>RBAC: require_permission(username, 'APPROVE_ORDER')
    RBAC-->>Inv: ok (or raises ORA-20010)
    Inv->>DB: adjust_stock (RECEIPT) for each line
    DB->>Trig: trg_stock_low_alert (compound trigger)
    Trig->>DB: insert / resolve reorder_alerts as needed
    Inv->>DB: update orders set status = FULFILLED
    DB->>Trig: trg_audit_order_status fires
    Trig->>Audit: log_change('ORDERS', ..., 'UPDATE')
    Trig->>DB: close old order_status_history row, open new one
```

Both diagrams also live in **[docs/diagrams.md](docs/diagrams.md)** and render directly on GitHub.

---

## 🗂 Module map

| Module | File(s) | What it does | Status |
|:--:|---|---|:--:|
| **Core schema** | `sql/01_schema.sql` | Warehouses, suppliers, products, stock, orders, order_items, stock_txn_log, reorder_alerts | ✅ live |
| **RBAC** | `sql/10_rbac.sql` | `app_roles` / `app_users` / `app_permissions` + `pkg_rbac.require_permission` | ✅ live |
| **Audit trail** | `sql/06_audit.sql` | `audit_log`, `order_status_history` (SCD Type 2), `pkg_audit`, autonomous-txn triggers | ✅ live |
| **Business logic** | `sql/02_package_inventory.sql` | `pkg_inventory` — place / approve / reject order, adjust stock, forecast, scan, warehouse transfer | ✅ live |
| **Triggers** | `sql/03_triggers.sql` | Compound low-stock alert trigger (avoids `ORA-04091`) + cancel/restock trigger | ✅ live |
| **Reporting views** | `sql/04_views_reports.sql` | Dashboard views: stock health, open alerts, monthly consumption, top movers | ✅ live |
| **Performance tuning** | `sql/07_tuning.sql` | Seeds volume, shows plan before/after a composite index | ✅ live |
| **ETL migration** | `sql/08_etl_migration.sql` | Loads a deliberately messy legacy table, quarantines bad rows into `migration_errors` | ✅ live |
| **Scheduler** | `sql/11_scheduler.sql` | Nightly reorder scan + weekly audit archive jobs | ⚠️ written¹ |
| **Safety stock** | `sql/12_safety_stock.sql` | Statistically-grounded reorder point (Z-score × σ × √lead-time) + `vw_dynamic_reorder_recommendations` | ✅ live |
| **Concurrency demo** | `sql/09_concurrency_demo/` | Two-session row-lock + deadlock scripts (run manually in two windows) | ⚠️ written² |
| **Oracle Forms** | `forms/FRM_PO_ENTRY_spec.md`, `forms/FRM_PO_APPROVAL_spec.md` | Block-by-block, trigger-by-trigger, LOV-by-LOV spec | 📋 spec |
| **Oracle Reports** | `reports/RPT_PO_PRINT_spec.md`, `reports/RPT_LOW_STOCK_SUMMARY_spec.md` | Data model + layout spec for PO print + reorder summary | 📋 spec |
| **Oracle APEX** | `apex/app_export.md` | Page-by-page dashboard plan on the same schema | 📋 spec |

¹ Hosting tier lacks the `CREATE JOB` privilege (`ORA-27486`); works on a normal XE install.
² Hosted web IDE doesn't hold a session across UI actions, so the block couldn't be captured there — see [below](#the-concurrency-demo-and-what-actually-happened).

---

## 🚀 Setting it up

Run **[`sql/00_run_all.sql`](sql/00_run_all.sql)** against a fresh Oracle schema (19c/21c XE, or a hosted instance like Oracle Live SQL / FreeSQL). It runs the individual scripts in the right order.

```sql
-- in SQL*Plus or SQL Developer, connected to a fresh schema
@sql/00_run_all.sql
```

> ⚠️ **Order matters, and it is not the file numbers.** File numbers are *module IDs* (matching `context.md`). `pkg_inventory` calls `pkg_rbac` and `pkg_audit`, so RBAC and the audit package must exist *before* it compiles. `00_run_all.sql` already handles this:

| # | Script | What it does |
|:--:|---|---|
| 1 | `01_schema.sql` | Core tables |
| 2 | `10_rbac.sql` | Roles / users / permissions + `pkg_rbac` |
| 3 | `06_audit.sql` | `audit_log`, `order_status_history`, `pkg_audit`, audit triggers |
| 4 | `02_package_inventory.sql` | `pkg_inventory` |
| 5 | `03_triggers.sql` | Compound low-stock trigger + cancel/restock trigger |
| 6 | `04_views_reports.sql` | Reporting views |
| 7 | `07_tuning.sql` | Volume seed + `EXPLAIN PLAN` before/after + index |
| 8 | `08_etl_migration.sql` | Messy legacy load with row quarantine |
| 9 | `11_scheduler.sql` | Nightly + weekly jobs |
| 10 | `05_seed_data_and_demo.sql` | Reference data + a scripted walkthrough of the whole system |
| 11 | `12_safety_stock.sql` | Dynamic reorder point (needs the demo data to be meaningful) |

The two-session locking demo in [`sql/09_concurrency_demo/`](sql/09_concurrency_demo/) is **not** part of that script — it needs two SQL sessions open side by side. Run `session_a.sql` and `session_b.sql` manually in two separate windows.

---

## ✅ What actually runs vs. what is a spec

| Piece | Status |
|---|---|
| Core schema, `pkg_inventory`, triggers, views, demo | **Built & tested** against a live Oracle 26ai instance |
| Audit trail (order status history, SCD Type 2) | **Built & tested** |
| RBAC | **Built & tested**, wired into place / approve / reject order |
| Index tuning | **Built & tested**, real before/after numbers below |
| ETL migration | **Built & tested** — 15 of 20 rows migrated, 5 quarantined |
| Safety-stock / dynamic reorder point | **Built & tested** — found a real 55-unit gap in the demo data |
| Locking / deadlock demo | Written, logic verified by review; couldn't get a real block screenshot in the hosted environment |
| Scheduler jobs | Written; hosting tier lacks `CREATE JOB` (`ORA-27486`) — works on a normal XE install |
| Oracle Forms | **Spec only** — no Forms Builder available |
| Oracle Reports | **Spec only** — no Reports Builder available |
| Oracle APEX dashboard | **Spec only** — no APEX workspace set up |

Forms, Reports, and APEX are written as detailed, fully-implementable specs (exact blocks, triggers, LOVs, data models, page layouts) because none of those tools were available in this environment. Everything else on this list has actually been run.

---

## 🔬 Engineering highlights

### A bug that only showed up when I ran it

`order_status_history.order_id` originally had a normal foreign key to `orders(order_id)`. The first time I placed an order, it threw `ORA-00060: deadlock detected`.

Here's why. The audit trigger fires after an insert into `orders`, and it runs as an **autonomous transaction** — its own separate transaction inside the same session. That transaction tries to insert into `order_status_history`, which has to check the foreign key against the `orders` row that was just inserted. But that row belongs to the *outer* transaction, which hasn't committed yet (it's still running — it's the one that triggered this whole chain). So the autonomous transaction waits on the outer one, and the outer one waits on the trigger to finish. Neither side can move.

**The fix:** drop the foreign key. `order_status_history` is an append-only log, so it doesn't need a hard constraint, and here enforcing one was actively harmful. `audit_log` already worked this way for the same reason. One `ALTER TABLE ... DROP CONSTRAINT` later, order placement went through cleanly.

I'm including this because it's a good example of something a code review would never catch. It only shows up when you actually run the thing.

### Tuning proof

```text
Before  (no composite index):
   TABLE ACCESS FULL on STOCK_TXN_LOG                              cost = 3

After   (idx_stock_txn_lookup on product_id, warehouse_id, txn_type, txn_time):
   TABLE ACCESS BY INDEX ROWID BATCHED + INDEX RANGE SCAN          cost = 0
```

> *"Reduced a full table scan to an index range scan by adding a composite index on `(product_id, warehouse_id, txn_type, txn_time)`, verified with `DBMS_XPLAN` before and after on a live Oracle instance."*

### ETL migration results

`pkg_migration.migrate_legacy_stock` ran against a 20-row legacy table seeded with deliberately bad data. Result: **15 rows migrated cleanly, 5 caught and logged** into `migration_errors` — a null SKU, two bad numeric fields, and a negative quantity. None of them stopped the batch.

### Statistically-grounded reorder points

The original forecast function answers *"how much should we order."* It never answered *"at what stock level should that order trigger,"* accounting for how unpredictable a given product's demand is. `reorder_level` was a flat number someone typed in once — two products with the same average demand but very different volatility ended up sharing the same trigger point.

`sql/12_safety_stock.sql` adds the standard formula: average daily demand × lead time, plus a safety-stock term (Z-score for the target service level × standard deviation of daily demand × √lead-time). Oracle has no built-in inverse normal function, so rather than ship a polynomial approximation that's quietly wrong, the Z-scores for common service levels are a small seeded lookup table.

Run live against the demo data, it immediately found a real gap: one product's static reorder level was **10**, while the demand data supported a reorder point of **65** at a 95% service level — a 55-unit gap that would have meant reordering far too late. `vw_dynamic_reorder_recommendations` surfaces this comparison for every product/warehouse pair, sorted by gap size.

### The concurrency demo, and what actually happened

I tried to reproduce the row-locking scenario live using two browser tabs against the same hosted schema. One tab ran `SELECT ... FOR UPDATE` without committing; the other ran the same statement and should have blocked. It didn't — it returned immediately.

This particular hosted SQL editor doesn't keep a transaction open between UI actions the way a real client does — each statement runs on its own pooled connection. That's a limitation of the tool, not the locking logic. The same `FOR UPDATE` / autonomous-transaction interaction is exactly what caused the real deadlock above. To see the actual blocked session and the `ORA-00060` retry firing, run `session_a.sql` and `session_b.sql` from two SQL Developer / SQL\*Plus windows against a real Oracle instance.

---

## 📁 Repo layout

```
ERP-System/
├── README.md                       ← you are here
├── context.md                      ← full PRD / module-by-module build plan
├── CASE_STUDY.md                   ← design decisions + the Target Canada failure this models
├── sql/
│   ├── 00_run_all.sql              ← master build script (correct order)
│   ├── 01_schema.sql
│   ├── 02_package_inventory.sql
│   ├── 03_triggers.sql
│   ├── 04_views_reports.sql
│   ├── 05_seed_data_and_demo.sql
│   ├── 06_audit.sql
│   ├── 07_tuning.sql
│   ├── 08_etl_migration.sql
│   ├── 09_concurrency_demo/
│   │   ├── session_a.sql
│   │   └── session_b.sql
│   ├── 10_rbac.sql
│   ├── 11_scheduler.sql
│   └── 12_safety_stock.sql
├── forms/
│   ├── FRM_PO_ENTRY_spec.md
│   └── FRM_PO_APPROVAL_spec.md
├── reports/
│   ├── RPT_PO_PRINT_spec.md
│   └── RPT_LOW_STOCK_SUMMARY_spec.md
├── apex/
│   └── app_export.md
├── docs/
│   └── diagrams.md                 ← ER + sequence diagrams (render on GitHub)
└── screenshots/
    ├── 01_reorder_alerts.png
    ├── 02_etl_migration_errors.png
    ├── 03_tuning_before_fullscan.png
    ├── 04_tuning_after_indexscan.png
    └── evidence/
        └── live_run_transcript.md  ← raw console output from the live build/test run
```

---

## 💼 Résumé bullet points this project backs up

- Built an end-to-end Oracle ERP inventory module: PL/SQL business logic, forecasting, RBAC, audit trail, plus Oracle Forms / Reports / APEX specs on one shared schema.
- Designed a self-adjusting reorder forecast engine using a linear-weighted moving average of consumption history combined with supplier lead time.
- Added a statistically-grounded safety-stock / reorder-point calculation (service-level Z-score × σ of daily demand × √lead-time).
- Implemented real-time low-stock alerting via **compound triggers**, avoiding the classic `ORA-04091` mutating-table error.
- Added a full **RBAC** layer (roles, permissions, function security) enforced consistently in the PL/SQL API.
- Built a compliance-grade **audit trail** (SCD Type 2) tracking every order status change with who / when / old value / new value.
- Measured and improved query performance: reduced cost **3 → 0** via a composite index, verified with `DBMS_XPLAN` before/after.
- Wrote a defensive **ETL migration** script loading a dirty legacy flat table into the normalized schema — bad rows quarantined into `migration_errors`, batch never aborts.
- Diagnosed and fixed a real **`ORA-00060` self-deadlock** caused by a foreign key interacting with an autonomous-transaction audit trigger.
- Automated nightly forecasting and weekly audit archiving via **`DBMS_SCHEDULER`**.

---

## 📌 What's left

- [ ] Real screenshots of the blocked session and the deadlock from a two-window SQL\*Plus / SQL Developer run.
- [ ] Run `11_scheduler.sql` on an instance where `CREATE JOB` is granted, and screenshot the job list.
- [ ] If a Forms / Reports / APEX environment becomes available, build against the existing specs and update the status table.
- [ ] Keep [`context.md`](context.md)'s checklist in sync as each of these lands.

---

## 📚 Related docs

| Document | What's in it |
|---|---|
| **[context.md](context.md)** | Original project spec and the module-by-module build checklist |
| **[CASE_STUDY.md](CASE_STUDY.md)** | Design decisions and the real bugs found while testing, framed around the Target Canada failure |
| **[docs/diagrams.md](docs/diagrams.md)** | ER diagram of the schema and a sequence diagram of the order flow |
| **[screenshots/evidence/live_run_transcript.md](screenshots/evidence/live_run_transcript.md)** | Raw console output from the live build/test run |
| **[smart-inventory-plsql](https://github.com/itshussainsprojects/smart-inventory-plsql)** | The original, smaller PL/SQL-only version this repo re-engineers |

---

<div align="center">
<sub>Built by <b>Hassan</b> · Oracle Database engineering / Developer Suite · PL/SQL</sub>
</div>
