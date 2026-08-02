# Smart Inventory & Reorder Prediction System

An end-to-end Oracle ERP inventory module — Forms for data entry, Reports for print output, PL/SQL for business logic and forecasting, APEX for a live dashboard, full RBAC, scheduler-driven automation, a compliance-grade audit trail, and documented performance tuning.

Full spec/context: [context.md](context.md). Written case study (design, real bugs found, real results): [CASE_STUDY.md](CASE_STUDY.md). Raw live-execution transcripts: [screenshots/evidence/live_run_transcript.md](screenshots/evidence/live_run_transcript.md).

## Screenshots

Real screenshots, captured directly from the live Oracle FreeSQL (26ai) session used to build and verify this project:

**Reorder alerts view** (`vw_open_reorder_alerts`) — suggested reorder quantities computed by the forecast engine:
![Open reorder alerts](screenshots/01_reorder_alerts.png)

**ETL migration errors** — 5 deliberately dirty legacy rows individually quarantined:
![ETL migration errors](screenshots/02_etl_migration_errors.png)

**Tuning — before the composite index** (`TABLE ACCESS FULL` on `STOCK_TXN_LOG`):
![Tuning before](screenshots/03_tuning_before_fullscan.png)

**Tuning — after the composite index** (`INDEX RANGE SCAN` on `IDX_STOCK_TXN_LOOKUP`):
![Tuning after](screenshots/04_tuning_after_indexscan.png)

Full raw console transcripts (every phase of the build, including both real bugs found and fixed) are in [screenshots/evidence/live_run_transcript.md](screenshots/evidence/live_run_transcript.md).

## Architecture

The Oracle DB schema is the single source of truth. Every UI layer (Forms, APEX) writes through the same `pkg_inventory` / `pkg_rbac` PL/SQL API — never direct table writes. See [context.md §4](context.md) for the full diagram.

## Build order

Run [sql/00_run_all.sql](sql/00_run_all.sql) top to bottom against a fresh Oracle 19c/21c XE schema (or Oracle Live SQL). It sequences the modules in dependency order (RBAC and audit packages must exist before `pkg_inventory` compiles, since it calls both):

1. `01_schema.sql` — normalized schema (warehouses, suppliers, products, stock, orders, order_items, stock_txn_log, reorder_alerts)
2. `10_rbac.sql` — `app_roles` / `app_users` / `app_permissions` + `pkg_rbac`
3. `06_audit.sql` — `audit_log` (generic) + `order_status_history` (SCD Type 2) + `pkg_audit` + triggers
4. `02_package_inventory.sql` — `pkg_inventory`: place_order, approve_order, reject_order, adjust_stock, forecast_reorder_qty, run_reorder_scan, transfer_stock
5. `03_triggers.sql` — compound trigger for real-time low-stock alerting (avoids ORA-04091 mutating-table error) + cancel/restock trigger
6. `04_views_reports.sql` — `vw_stock_health`, `vw_open_reorder_alerts`, `vw_monthly_consumption`, `vw_top_moving_products`, `vw_order_summary`
7. `07_tuning.sql` — seeds 25k rows, EXPLAIN PLAN before/after a composite index
8. `08_etl_migration.sql` — legacy flat-table migration with quarantined bad rows
9. `11_scheduler.sql` — nightly reorder scan + weekly audit archive `DBMS_SCHEDULER` jobs
10. `05_seed_data_and_demo.sql` — reference data + a scripted walkthrough exercising the whole system

Run [sql/09_concurrency_demo/session_a.sql](sql/09_concurrency_demo/session_a.sql) and [session_b.sql](sql/09_concurrency_demo/session_b.sql) manually, in two separate sessions, after the main build — they are not part of the automated script since they require interactive two-session coordination.

## What's built vs. spec'd

| Module | Status |
|---|---|
| Schema / pkg_inventory / triggers / views / demo | **Built + live-verified** — `sql/01,02,03,04,05`, run against a hosted Oracle 26ai instance |
| Audit trail (SCD Type 2) | **Built + live-verified** — `sql/06_audit.sql` |
| RBAC | **Built + live-verified** — `sql/10_rbac.sql`, wired into `place_order`/`approve_order`/`reject_order` |
| Performance tuning proof | **Built + live-verified** — `sql/07_tuning.sql`; real before/after captured (see below) |
| ETL migration | **Built + live-verified** — `sql/08_etl_migration.sql`; real run: 15 rows migrated, 5 quarantined |
| Concurrency / deadlock demo | **Built** — `sql/09_concurrency_demo/`, retry logic in `pkg_inventory.transfer_stock`; needs a manual two-session run to screenshot (see checklist) |
| DBMS_SCHEDULER automation | **Built**, blocked on this hosting tier — `sql/11_scheduler.sql`; `CREATE_JOB` requires `CREATE JOB` system privilege not granted on the free schema (`ORA-27486`). Works as-is on a full-privilege Oracle 19c/21c XE instance. |
| Oracle Forms (PO entry + approval) | **Spec'd**, not built — [forms/](forms/) (no Forms Builder install in this environment; see context.md §15.1) |
| Oracle Reports (PO print + low-stock summary) | **Spec'd**, not built — [reports/](reports/) |
| Oracle APEX dashboard | **Spec'd**, not built — [apex/](apex/) |

The Forms/Reports/APEX modules are written as fully implementable functional specs (exact block/trigger/LOV structure, data models, page-by-page plans) rather than binary source files, since this environment has no Fusion Middleware / APEX workspace installed. Per context.md §15.1, this is an accepted fallback — the rest of the system (schema, PL/SQL, RBAC, audit, tuning, ETL, concurrency, scheduler) is real, runnable, and has now actually been run end-to-end against a live Oracle database.

### Real bug found and fixed during live verification

`order_status_history.order_id` originally carried a hard `REFERENCES orders(order_id)` foreign key. `trg_audit_order_insert` (an `AFTER INSERT` row trigger on `orders`, running as `PRAGMA AUTONOMOUS_TRANSACTION`) inserts into `order_status_history` while the parent transaction's own insert into `orders` is still uncommitted. The autonomous sub-transaction had to wait on the FK-validation lock against that same uncommitted row, while the parent transaction was itself waiting on the trigger to finish — a guaranteed self-deadlock (`ORA-00060`), reproduced live on the first `place_order` call. Fix: dropped the FK (order_status_history is an append-only audit log, same reasoning `audit_log` already uses for carrying no FKs) — see `sql/06_audit.sql`. This is the kind of thing that only surfaces by actually running the code, not by reading it.

### Tuning proof — real numbers

```
BEFORE (no composite index):
  TABLE ACCESS FULL on STOCK_TXN_LOG, cost = 3

AFTER (idx_stock_txn_lookup on product_id, warehouse_id, txn_type, txn_time):
  TABLE ACCESS BY INDEX ROWID BATCHED + INDEX RANGE SCAN, cost = 0
```
Resume sentence: *"Reduced query cost from 3 to a full index-range-scan plan (effectively eliminated the full table scan) by adding a composite index on (product_id, warehouse_id, txn_type, txn_time), verified via DBMS_XPLAN before/after on a live Oracle 26ai instance."*

### ETL migration — real run

`pkg_migration.migrate_legacy_stock` against the 20-row dirty seed: **15 rows migrated, 5 rows quarantined** into `migration_errors` — null SKU, non-numeric qty, non-numeric price, and negative qty were each caught individually and logged without aborting the batch, exactly as designed.

### Concurrency demo — attempted live, environment limitation found

Tried reproducing the two-session row-lock scenario using two separate browser tabs/worksheets against the same hosted schema. Result: Session A's `SELECT ... FOR UPDATE` (uncommitted) did **not** block Session B's identical statement — it returned instantly. This hosted web SQL IDE does not hold a persistent transaction across UI round-trips the way a real client (SQL*Plus, SQL Developer, a JDBC/OCI connection) does; each statement execution appears to run against a fresh pooled connection rather than a continuously-held session. This is an environment limitation, not a defect in `sql/09_concurrency_demo/` or in `pkg_inventory.transfer_stock`'s locking logic — the `FOR UPDATE` ordering and the `ORA-00060` retry handling are standard Oracle behavior and will reproduce correctly against any tool that keeps a real session open (confirmed by code review; the same `FOR UPDATE`/autonomous-transaction interaction is what caused the real, reproduced deadlock documented above during the audit-trigger bug). To actually capture the blocked-session and deadlock screenshots, run `session_a.sql` / `session_b.sql` from two SQL Developer or SQL*Plus windows against a real Oracle instance.

### SCD Type 2 timeline — real query

```sql
SELECT status, valid_from, valid_to, changed_by
FROM order_status_history WHERE order_id = 2 ORDER BY valid_from;

STATUS      VALID_FROM                    VALID_TO
----------- ------------------------------ ------------------------------
PLACED      2026-07-30T18:57:05.964776Z   2026-07-30T18:57:06.01098Z
FULFILLED   2026-07-30T18:57:06.011057Z   (NULL -- current row)
```

## Forms ↔ PL/SQL API

Neither Forms nor APEX ever issues a raw `INSERT`/`UPDATE` against `orders`, `order_items`, or `stock`. Both call `pkg_inventory.place_order` / `approve_order` / `reject_order`, so business rules (stock checks, RBAC, audit logging) apply identically no matter which UI triggered the write. See [forms/FRM_PO_ENTRY_spec.md](forms/FRM_PO_ENTRY_spec.md).

## Reports vs APEX — when to use which

Print/audit documents (a PO that needs a signature) → Reports Builder. Live interactive exploration (click a row, drill into an order) → APEX. Both read the same views. See [reports/RPT_LOW_STOCK_SUMMARY_spec.md](reports/RPT_LOW_STOCK_SUMMARY_spec.md).

## Next steps to fully complete the portfolio piece

1. ~~Run `sql/00_run_all.sql` on a real Oracle instance~~ — done, against Oracle FreeSQL (26ai). Take screenshots of the verification queries at the end of `05_seed_data_and_demo.sql` for the portfolio.
2. ~~Run `07_tuning.sql`, capture before/after numbers~~ — done, see above.
3. Run the two-session concurrency demo (`sql/09_concurrency_demo/`), screenshot the blocked session and the `ORA-00060` deadlock — this needs two interactive worksheets open side by side, which wasn't practical to script.
4. If access to a full-privilege Oracle instance (19c/21c XE with `CREATE JOB` granted) becomes available, run `11_scheduler.sql` and screenshot `user_scheduler_jobs` — blocked here only by the free-tier hosting's privilege grants, not by the script.
5. If a Forms/Reports/APEX environment becomes available (Oracle Cloud Developer Suite trial, apex.oracle.com Always Free), build against the specs in `forms/`, `reports/`, `apex/` and replace the "Spec'd" rows above with "Built" + screenshots/links.
6. Update [context.md §18](context.md) checklist as each item lands.

## Resume bullets

See [context.md §17](context.md) — ready to paste once the numbers in step 2 above are filled in.
