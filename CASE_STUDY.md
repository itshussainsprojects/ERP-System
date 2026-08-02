# Case study: Smart Inventory & Reorder Prediction System

An Oracle ERP inventory module built in PL/SQL, then actually run and tested against a live Oracle Database 26ai instance rather than left as source code nobody had executed.

Author: Hassan. Area: Database engineering / Oracle Developer Suite.

## Why build this

Most PL/SQL portfolio projects stop at CRUD plus a trigger or two. That's fine for showing you can write SQL, but it doesn't show the things an Oracle shop actually hires for: role-based security, an audit trail that would survive a compliance review, performance work backed by numbers instead of guesses, a migration script that doesn't fall over on the first bad row, and code that behaves correctly when two people touch the same data at once.

The goal was one coherent system that covers all of that, simple enough to explain in five minutes but with enough depth to survive an hour of interview questions, and then to actually run it. Code that's never executed is a claim, not evidence.

## The real-world failure this is modeled on

Target's 2013 expansion into Canada is a well-documented case of exactly this kind of system failing in production. Target rushed its SAP-based supply chain implementation into a two-year window instead of the recommended three to five, and pushed merchandisers to enter data for roughly 75,000 products on a schedule nobody could realistically keep clean. By the time stores opened, up to 70% of the product data feeding the system was inaccurate: wrong dimensions, wrong prices, inconsistent location codes. The result was the specific failure mode this project's data model is built to prevent: warehouses full of stock, and store shelves empty, because the system had no reliable way to tell what was actually there or trigger a reorder in time. Target closed all 133 Canadian stores and filed for bankruptcy protection in 2015.

Two root causes come up over and over in the postmortems, and both map directly to modules in this system:

- **No governance over what got written to the data.** Anyone could enter anything, under deadline pressure, with no validation and no record of who changed what. This system's answer is the single write path through `pkg_inventory` (nothing bypasses it), RBAC on every write, and an audit trail that records who changed a record and when, not just what it currently says.
- **A rushed, ungoverned bulk load of the initial product data**, which is exactly the scenario `pkg_migration` (Module 5) is built for: load the legacy data, validate every row, and quarantine the bad ones into `migration_errors` instead of trusting a big bulk import to be clean. Fifteen minutes of the ETL demo in this project (five dirty rows out of twenty, all caught) is a small-scale rehearsal of the exact problem that, unchecked and at real scale, helped end Target's presence in Canada.

There's a third piece the postmortems mention less often but that matters just as much: even with clean data, a reorder trigger that's just a number someone typed in once, with no link to how that product's demand actually behaves, will eventually be wrong in one direction or the other. That's what the dynamic reorder point module (below) is for.

Sources: [Panorama Consulting, "6 Lessons Learned From The Target Canada Supply Chain Failure"](https://www.panorama-consulting.com/target-canada-supply-chain-failure/), [Henrico Dolfing, "Case Study 7: The $2.5 Billion Cross-Border Expansion Mistake by Target"](https://www.henricodolfing.ch/en/case-study-7-the-2-5-billion-cross-border-expansion-mistake-by-target/)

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

## Statistically-grounded reorder points

The original forecast function answers "how much should we order." It never answered "at what stock level should that order actually trigger," in a way that accounts for how unpredictable a given product's demand really is. `reorder_level` was a flat number someone typed in once, and two products with the same average demand but very different volatility ended up sharing the same trigger point, which is wrong for at least one of them.

`sql/12_safety_stock.sql` adds a proper reorder point calculation: average daily demand times lead time, plus a safety stock term (a Z-score for the target service level, times the standard deviation of daily demand, times the square root of the lead time). That's the standard formula used in real inventory systems, not something invented for this project. Oracle has no built-in inverse normal distribution function, so rather than write a polynomial approximation that looks right and is quietly wrong (exactly the kind of code this project argues against elsewhere), the Z-scores for common service levels are a small seeded lookup table.

Run live against the demo data, it immediately found a real gap: one product's static reorder level was 10, while the actual demand data supported a reorder point of 65 at a 95% service level, a 55-unit gap that would have meant reordering far too late. `vw_dynamic_reorder_recommendations` surfaces exactly this comparison for every product/warehouse pair, sorted by the size of the gap. Full output in [`screenshots/evidence/live_run_transcript.md`](screenshots/evidence/live_run_transcript.md#15-dynamic-reorder-point-safety-stock-module-real-run).

## How this differs from a typical student project

| Area | Typical project | This one |
|---|---|---|
| Data entry | Raw `INSERT` statements | Oracle Forms spec calling one governed API |
| Security | None | Four-role RBAC enforced in the PL/SQL layer |
| Compliance | None | Full audit trail: who changed what, when, old value, new value |
| Performance | Never measured | Real `EXPLAIN PLAN` before and after, cost 3 to 0, captured live |
| Data engineering | None | Loads a 20-row dirty legacy table, quarantines 5 bad rows individually |
| Forecasting | Static, manually-set reorder threshold | Reorder point computed from demand and its variability, at a chosen service level |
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
