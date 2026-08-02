# Smart Inventory & Reorder Prediction System

An Oracle-based inventory and purchase order system built in PL/SQL. It tracks stock across multiple warehouses, predicts when to reorder using a weighted moving average of past consumption, enforces role-based permissions on every write, and keeps a full audit history of every order's lifecycle.

Related documents:

| Document | What's in it |
|---|---|
| [context.md](context.md) | Original project spec and the module-by-module build checklist |
| [CASE_STUDY.md](CASE_STUDY.md) | Write-up of the design decisions and the real bugs found while testing |
| [docs/diagrams.md](docs/diagrams.md) | ER diagram of the schema and a sequence diagram of the order flow (renders on GitHub) |
| [screenshots/evidence/live_run_transcript.md](screenshots/evidence/live_run_transcript.md) | Raw console output from the live build/test run |

## Screenshots

These were captured from the live Oracle FreeSQL (26ai) session used to build and test the system.

**Reorder alerts view**, suggested reorder quantities from the forecast engine:

![Open reorder alerts](screenshots/01_reorder_alerts.png)

**ETL migration errors**, five dirty legacy rows caught and quarantined instead of crashing the batch:

![ETL migration errors](screenshots/02_etl_migration_errors.png)

**Query plan before the index**, a full table scan on `stock_txn_log`:

![Tuning before](screenshots/03_tuning_before_fullscan.png)

**Query plan after the index**, an index range scan instead:

![Tuning after](screenshots/04_tuning_after_indexscan.png)

## How it's built

There's one rule the whole system follows: nothing writes to `orders`, `order_items`, or `stock` directly. Every write goes through `pkg_inventory`, so a permission check, a stock check, and an audit log entry happen automatically no matter what called it: a script, Forms, or APEX.

```
   caller (script / Forms / APEX)
              |
              v
        pkg_inventory  --->  pkg_rbac   (is this user allowed to do this?)
              |
              v
        Oracle tables  --->  pkg_audit  (who changed what, and when)
              |
              v
   compound trigger checks stock levels and raises reorder alerts
```

On top of that: a forecasting function that looks at the last 30 days of consumption (weighting recent days more heavily) and multiplies by the supplier's lead time, four RBAC roles (admin, approver, clerk, viewer), and an audit table that keeps a full timeline of every order's status changes rather than just the current state.

## Setting it up

Run [sql/00_run_all.sql](sql/00_run_all.sql) against a fresh Oracle schema (19c/21c XE, or a hosted instance like Oracle Live SQL / FreeSQL). It runs the individual scripts in the right order. RBAC and the audit package have to exist before `pkg_inventory` compiles, since it calls both of them.

| Order | Script | What it does |
|---|---|---|
| 1 | `01_schema.sql` | Core tables: warehouses, suppliers, products, stock, orders, order_items, stock_txn_log, reorder_alerts |
| 2 | `10_rbac.sql` | Roles/users/permissions tables and `pkg_rbac` |
| 3 | `06_audit.sql` | `audit_log`, `order_status_history`, `pkg_audit`, and the audit triggers |
| 4 | `02_package_inventory.sql` | `pkg_inventory`: place/approve/reject order, adjust stock, forecast, scheduled scan, warehouse transfer |
| 5 | `03_triggers.sql` | Compound trigger for low-stock alerts, plus the cancel/restock trigger |
| 6 | `04_views_reports.sql` | Reporting views used by the dashboard and reports |
| 7 | `07_tuning.sql` | Seeds transaction volume, then shows the query plan before and after adding an index |
| 8 | `08_etl_migration.sql` | Loads a deliberately messy legacy table, quarantining bad rows |
| 9 | `11_scheduler.sql` | Nightly reorder scan and weekly audit archive jobs |
| 10 | `05_seed_data_and_demo.sql` | Reference data plus a walkthrough that exercises the whole system |

The two-session locking demo in [sql/09_concurrency_demo/](sql/09_concurrency_demo/) isn't part of that script. It needs two SQL sessions open side by side, so run `session_a.sql` and `session_b.sql` manually in two separate windows.

## What's actually working vs. what's just a spec

| Piece | Status |
|---|---|
| Core schema, `pkg_inventory`, triggers, views, demo | Built and tested against a live Oracle 26ai instance |
| Audit trail (order status history) | Built and tested |
| RBAC | Built and tested, wired into place/approve/reject order |
| Index tuning | Built and tested, real before/after numbers below |
| ETL migration | Built and tested, 15 of 20 rows migrated, 5 quarantined |
| Locking/deadlock demo | Written, logic is correct, but I couldn't get a real block/deadlock screenshot in this hosted environment (details below) |
| Scheduler jobs | Written, but this hosting tier doesn't have the `CREATE JOB` privilege, so job creation fails with `ORA-27486`. Would work on a normal XE install. |
| Oracle Forms | Spec only, no Forms Builder available to build against |
| Oracle Reports | Spec only, no Reports Builder available |
| Oracle APEX dashboard | Spec only, no APEX workspace set up |

Forms, Reports, and APEX are written as detailed specs (exact blocks, triggers, LOVs for Forms; data model and layout for Reports; page-by-page plan for APEX) instead of actual builds, because none of those tools were available in this environment. Everything else on this list has actually been run.

## A bug that only showed up when I ran it

`order_status_history.order_id` originally had a normal foreign key to `orders(order_id)`. The first time I placed an order, it threw `ORA-00060: deadlock detected`.

Here's why. The audit trigger fires after an insert into `orders`, and it runs as an autonomous transaction, meaning it opens its own separate transaction inside the same session. That transaction tries to insert into `order_status_history`, which has to check the foreign key against the `orders` row that was just inserted. But that row belongs to the outer transaction, which hasn't committed yet, because it's still running (it's the one that triggered this whole chain). So the autonomous transaction is stuck waiting on the outer one, and the outer one is stuck waiting on the trigger to finish. Neither side can move.

The fix was to drop the foreign key. `order_status_history` is an append-only log, so it doesn't need a hard constraint, and in this case enforcing one was actively harmful. `audit_log` already worked this way for the same reason. One `ALTER TABLE ... DROP CONSTRAINT` later, order placement went through cleanly.

I'm including this because it's a good example of something a code review would never catch. It only shows up when you actually run the thing.

## Tuning proof

```
Before (no composite index):
  TABLE ACCESS FULL on STOCK_TXN_LOG, cost = 3

After (idx_stock_txn_lookup on product_id, warehouse_id, txn_type, txn_time):
  TABLE ACCESS BY INDEX ROWID BATCHED + INDEX RANGE SCAN, cost = 0
```

For a resume: "Reduced a full table scan to an index range scan by adding a composite index on `(product_id, warehouse_id, txn_type, txn_time)`, verified with `DBMS_XPLAN` before and after on a live Oracle instance."

## ETL migration results

`pkg_migration.migrate_legacy_stock` ran against a 20-row legacy table seeded with deliberately bad data. Result: 15 rows migrated cleanly, and 5 got caught and logged into `migration_errors`: a null SKU, two bad numeric fields, and a negative quantity. None of them stopped the batch.

## The concurrency demo, and what actually happened

I tried to reproduce the row-locking scenario live, using two browser tabs against the same hosted schema. One tab ran `SELECT ... FOR UPDATE` without committing, the other tab ran the exact same statement and should have blocked. It didn't. It returned immediately.

Turns out this particular hosted SQL editor doesn't keep a transaction open between UI actions the way a real client does. Each statement seems to run on its own pooled connection instead of a session that stays open. That's a limitation of the tool I was testing with, not a problem with the locking logic itself. The same kind of `FOR UPDATE`/autonomous-transaction interaction is exactly what caused the real deadlock described above. If you want to see the actual blocked session and the `ORA-00060` retry firing, run `session_a.sql` and `session_b.sql` from two SQL Developer or SQL*Plus windows against a real Oracle instance instead.

## Order status history, live

```sql
SELECT status, valid_from, valid_to, changed_by
FROM order_status_history WHERE order_id = 2 ORDER BY valid_from;

STATUS      VALID_FROM                    VALID_TO
----------- ------------------------------ ------------------------------
PLACED      2026-07-30T18:57:05.96Z        2026-07-30T18:57:06.01Z
FULFILLED   2026-07-30T18:57:06.01Z        (still open)
```

Every status change closes the previous row and opens a new one, so this table always has a full timeline, not just a current snapshot.

## Forms and APEX share the same write path

Neither one is allowed to write to `orders`, `order_items`, or `stock` directly. Both go through `pkg_inventory.place_order` / `approve_order` / `reject_order`, so stock checks, permission checks, and audit logging happen the same way no matter which one triggered the write. See [forms/FRM_PO_ENTRY_spec.md](forms/FRM_PO_ENTRY_spec.md) for how the Forms side is meant to work.

## Reports vs. APEX

Reports Builder is for documents that need to be printed or signed, like a purchase order. APEX is for live, clickable exploration of the data. Both would read from the same views, so there's no duplicated logic between them. Details in [reports/RPT_LOW_STOCK_SUMMARY_spec.md](reports/RPT_LOW_STOCK_SUMMARY_spec.md).

## What's left

- Get real screenshots of the blocked session and the deadlock from a proper two-window SQL*Plus/SQL Developer run.
- Run `11_scheduler.sql` on an instance where `CREATE JOB` is actually granted, and screenshot the job list.
- If a Forms/Reports/APEX environment becomes available, build against the existing specs and update the status table above.
- Keep [context.md](context.md)'s checklist in sync as each of these lands.
