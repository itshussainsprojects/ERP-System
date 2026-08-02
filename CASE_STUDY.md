# Case study: Smart Inventory & Reorder Prediction System

An Oracle ERP inventory module built in PL/SQL, then actually run and tested against a live Oracle Database 26ai instance rather than left as source code nobody had executed.

Author: Hassan. Area: Database engineering / Oracle Developer Suite.

## Why build this

Most PL/SQL portfolio projects stop at CRUD plus a trigger or two. That's fine for showing you can write SQL, but it doesn't show the things an Oracle shop actually hires for: role-based security, an audit trail that would survive a compliance review, performance work backed by numbers instead of guesses, a migration script that doesn't fall over on the first bad row, and code that behaves correctly when two people touch the same data at once.

The goal was one coherent system that covers all of that, simple enough to explain in five minutes but with enough depth to survive an hour of interview questions, and then to actually run it. Code that's never executed is a claim, not evidence.

## How it's put together

Five core tables (warehouses, suppliers, products, stock, orders/order_items, stock_txn_log) sit behind a single write package, `pkg_inventory`. Nothing writes to a transactional table directly. Every write goes through `place_order`, `approve_order`, `reject_order`, `adjust_stock`, or `transfer_stock`. That one decision is what makes everything else work: RBAC, audit logging, and stock checks all live in one place instead of being copy-pasted into every future screen that touches the data.

```
Forms / APEX (future)
        |
        v
  pkg_inventory  --calls-->  pkg_rbac (permission check)
        |                         |
        v                         v
  Oracle tables            pkg_audit (SCD Type 2 log)
        |
        v
  compound trigger (real-time low-stock alert, avoids ORA-04091)
```

On top of that sits a forecasting function (a weighted moving average of recent consumption times the supplier's lead time), a compound trigger for reorder alerts that's written specifically to avoid the mutating-table error a naive row trigger would hit, four RBAC roles enforced inside the API rather than trusted to whatever UI calls it, and an audit table that keeps a full timeline of every order's status changes instead of just the latest state.

## How this differs from a typical student project

| Area | Typical project | This one |
|---|---|---|
| Data entry | Raw `INSERT` statements | Oracle Forms spec calling one governed API |
| Security | None | Four-role RBAC enforced in the PL/SQL layer |
| Compliance | None | Full audit trail: who changed what, when, old value, new value |
| Performance | Never measured | Real `EXPLAIN PLAN` before and after, cost 3 to 0, captured live |
| Data engineering | None | Loads a 20-row dirty legacy table, quarantines 5 bad rows individually |
| Concurrency | Assumed to work | Locking strategy documented, and a real deadlock turned up during testing (below) |
| Verification | Reads plausible | Actually compiled and ran against a live Oracle instance |

## The build, honestly

I built this module by module: schema, RBAC, audit trail, the business logic package, triggers, reporting views, a tuning proof, an ETL migration, scheduler jobs, and a demo script. Then I ran the whole thing end to end against a real, hosted Oracle instance instead of leaving it as source nobody had executed.

That last part turned out to matter more than I expected.

### A bug that only showed up at runtime

`order_status_history`, the audit table, originally had a normal `REFERENCES orders(order_id)` foreign key. That's the textbook-correct choice for a child table. On the very first `place_order` call, Oracle threw `ORA-00060: deadlock detected while waiting for resource`.

Here's what was happening. The audit trigger fires `AFTER INSERT ON orders` and runs as an autonomous transaction, so its insert into `order_status_history` opens a second, independent transaction inside the same session. That second transaction has to check its foreign key against the `orders` row the first transaction just inserted, and that row is still locked because the first transaction hasn't committed yet (it's still running, in fact it's the one waiting on this very trigger to finish). So the autonomous transaction sits there waiting on the parent, and the parent sits there waiting on the trigger. Neither one can move. A deadlock the system caused entirely on its own, and one a code review would never catch, only running it would.

The fix was to drop the foreign key. `order_status_history` is append-only, so it doesn't actually need a hard constraint, and enforcing one here was actively dangerous. The generic `audit_log` table already worked this way for the same reason. One `ALTER TABLE ... DROP CONSTRAINT` later, order placement went through cleanly.

That's the best argument in this whole project for running code instead of just reading it. The fix and the reasoning behind it are documented in `sql/06_audit.sql`, so the "why" survives even after the bug itself is long gone.

### What else turned up while testing

- A subquery used directly as a procedure argument, which isn't valid PL/SQL. Caught and fixed on the first compile.
- `DBMS_LOCK.SLEEP`, used in the deadlock-retry logic, isn't granted on the free hosting tier. Swapped for `DBMS_SESSION.SLEEP`, which needs no extra grant and does the same thing.
- `DBMS_SCHEDULER.CREATE_JOB` is blocked on the same free tier (`ORA-27486: insufficient privileges`). That's a hosting limitation, not a bug in the job definitions, which will run fine on a normal Oracle XE install.
- A live two-session locking test couldn't be reproduced in the browser-hosted SQL editor I was using, because it doesn't hold a transaction open across separate UI actions the way a real client does. I wrote that up as a limitation rather than pretend it worked. See the README for the full explanation and what a real two-window SQL*Plus session would show instead.

The raw console output from all of this is in [`screenshots/evidence/live_run_transcript.md`](screenshots/evidence/live_run_transcript.md): every `CREATE`, every `PL/SQL procedure successfully completed`, the before/after tuning plan, the ETL run, the SCD timeline query, copied verbatim.

## Results

Tuning: a composite index on `stock_txn_log(product_id, warehouse_id, txn_type, txn_time)` took the forecast engine's main lookup from a full table scan (cost 3) to an index range scan (cost 0). Measured, not estimated.

ETL: 15 of 20 deliberately messy legacy rows migrated cleanly. The other 5, a null SKU, a non-numeric quantity, a non-numeric price, and a negative quantity, were each caught and logged into `migration_errors` without stopping the batch.

Audit: every order status change can be reconstructed from `order_status_history`, timestamped to the microsecond, with the user who made the change recorded.

Security: `place_order`, `approve_order`, and `reject_order` each fail with `ORA-20010` if the calling user's role doesn't have the right permission. Checked with both an authorized and an unauthorized call.

## What's spec'd but not built, and why

Oracle Forms (the PO entry and approval screens), Oracle Reports (PO print and low-stock summary), and an Oracle APEX dashboard are written as complete, implementable specs: exact block/trigger/LOV structure for Forms, data model and layout for Reports, a page-by-page plan for APEX. They live in [`forms/`](forms/), [`reports/`](reports/), and [`apex/`](apex/).

They aren't built because that needs either a Fusion Middleware install or an APEX workspace, and neither was available while building this. The specs are written so anyone with access to those tools, including a later version of this project, can build them directly against the same `pkg_inventory`/`pkg_rbac` API the rest of the system already uses. That's the whole point: one governed write path underneath, however many front ends end up sitting on top of it.

## What I took away from this

The real lesson here isn't any particular PL/SQL trick. It's that an audit trail, a foreign key, and an autonomous transaction can combine into a deadlock that only exists once the code is actually running, and the only way to find that is to run it against a real database. Everything in this repo that's marked as working has been executed, with the output to prove it. Everything that hasn't been run is labeled as a spec, not a result.
