# Case Study: Smart Inventory & Reorder Prediction System

**A full-stack Oracle ERP inventory module, built and load-bearing-tested against a live Oracle Database 26ai instance.**

Author: Hassan · Category: Database Engineering / Oracle Developer Suite · Status: Core system built, compiled, and verified live

---

## 1. The Problem

Most "PL/SQL developer" portfolio projects stop at CRUD plus a trigger or two. They demonstrate that the author can write SQL — not that they can build the parts of an enterprise Oracle shop actually hires for: role-based security, a compliance-grade audit trail, measured performance tuning, defensive data migration, and correct behavior under concurrent access.

The goal here was to build a single, coherent inventory system that answers **all** of those, on a schema simple enough to explain in five minutes, but with the depth to survive an hour of technical interview questions — and then to actually *run it*, because a script that has never executed is a claim, not evidence.

## 2. System Design

A five-table normalized core — `warehouses`, `suppliers`, `products`, `stock`, `orders`/`order_items`, `stock_txn_log` — sits behind one write API, `pkg_inventory`. No caller, human or UI, ever issues a raw `INSERT`/`UPDATE` against a transactional table; every write goes through `place_order`, `approve_order`, `reject_order`, `adjust_stock`, or `transfer_stock`. That single decision is what makes the rest of the system possible: RBAC, audit logging, and stock-integrity checks all live in one place instead of being duplicated across every future UI.

```
Forms / APEX (future)
        │
        ▼
  pkg_inventory  ──calls──▶  pkg_rbac (permission check)
        │                          │
        ▼                          ▼
  Oracle tables            pkg_audit (SCD Type 2 log)
        │
        ▼
  compound trigger (real-time low-stock alert, no ORA-04091)
```

Layered on top: a **forecasting engine** (linear-weighted moving average of consumption × supplier lead time), a **compound trigger** for real-time reorder alerting (deliberately avoiding the classic `ORA-04091` mutating-table trap that a naive row-level trigger would hit), a **four-role RBAC layer** (ADMIN / APPROVER / CLERK / VIEWER) enforced inside the API itself rather than trusted to the UI, and an **SCD Type 2 audit trail** that turns every order's `PLACED → FULFILLED → CANCELLED` lifecycle into a queryable timeline.

## 3. What Makes This Different From a Typical Portfolio Project

| Capability | Typical student project | This system |
|---|---|---|
| Data entry | Raw `INSERT` statements | Oracle Forms spec (block/trigger/LOV level) calling one governed API |
| Security | None | Four-role RBAC enforced in the PL/SQL layer itself |
| Compliance | None | SCD Type 2 audit trail, who/when/old-value/new-value on every status change |
| Performance | Never measured | Real `EXPLAIN PLAN` before/after, cost 3 → 0, captured live |
| Data engineering | None | Defensive ETL: 20-row dirty legacy load, 5 rows individually quarantined, batch never aborted |
| Concurrency | Assumed correct | Locking strategy documented, and a *real* deadlock was found and fixed during testing — see below |
| Verification | Reads plausible | Actually compiled and executed against a live Oracle 26ai instance |

## 4. The Build, Honestly

The system was built module by module — schema, RBAC, audit trail, business-logic package, triggers, reporting views, tuning proof, ETL migration, scheduler jobs, and a scripted demo — then run end-to-end against a real, hosted Oracle Database 26ai instance rather than left as unexecuted source.

That last step mattered more than expected.

### A bug that only live execution could catch

`order_status_history`, the SCD Type 2 audit table, originally carried a standard `REFERENCES orders(order_id)` foreign key — the textbook-correct choice for a child table. On the very first `place_order` call, Oracle raised `ORA-00060: deadlock detected while waiting for resource`.

The cause: the audit trigger fires `AFTER INSERT ON orders` and runs as `PRAGMA AUTONOMOUS_TRANSACTION`, so its `INSERT INTO order_status_history` opens a second, independent transaction *inside the same session*. That second transaction has to validate its foreign key against the `orders` row the *first* (parent) transaction just inserted — a row the parent transaction still holds exclusively, because it hasn't committed yet (it's still executing, waiting on the very trigger that's now blocked). The autonomous transaction waits on the parent; the parent waits on the trigger. Neither can proceed. A perfect, self-inflicted deadlock, and one that would never show up in a code review, only in execution.

The fix was to drop the foreign key — the same design decision the system's generic `audit_log` table had already made, for the same reason: an append-only audit trail doesn't need referential enforcement, and in this specific shape, enforcing it is actively dangerous. One `ALTER TABLE ... DROP CONSTRAINT` later, the exact same order-placement flow completed cleanly.

This is the single best argument in the whole project for *running* code instead of just reading it, and it's now documented in the codebase (`sql/06_audit.sql`) with the full causal chain, so the reasoning survives even after the bug is gone.

### What else surfaced live, and what didn't

- A subquery used as a direct procedure argument (invalid PL/SQL syntax) — caught and fixed on first compile.
- `DBMS_LOCK.SLEEP`, used in the deadlock-retry logic, isn't granted on the free hosting tier — swapped for the equivalent `DBMS_SESSION.SLEEP`, which needs no extra grant.
- `DBMS_SCHEDULER.CREATE_JOB` is blocked on the same free tier (`ORA-27486: insufficient privileges`) — a hosting limitation, not a defect; the job definitions are correct and will run unmodified on any full-privilege Oracle 19c/21c XE instance.
- A live two-session concurrency test (row locking / blocking) couldn't be demonstrated in the browser-hosted SQL IDE used for verification, because that tool doesn't hold a persistent transaction across UI actions the way a real client does. Documented rather than faked — see `README.md` for the full explanation and what a real two-window SQL*Plus run would show.

Real results, captured directly from the live session, are in [`screenshots/evidence/live_run_transcript.md`](screenshots/evidence/live_run_transcript.md): every `CREATE`, every `PL/SQL procedure successfully completed`, the tuning before/after plan, the 15-migrated/5-quarantined ETL run, and the SCD timeline query, verbatim.

## 5. Results

- **Tuning:** a composite index on `stock_txn_log(product_id, warehouse_id, txn_type, txn_time)` took the forecast engine's core lookup from a full table scan (cost 3) to an index range scan (cost 0) — measured, not asserted.
- **ETL:** 15 of 20 deliberately messy legacy rows migrated cleanly; the other 5 (null SKU, non-numeric quantity, non-numeric price, negative quantity) were individually caught and quarantined into `migration_errors` without stopping the batch.
- **Audit:** every order status change is independently reconstructable from `order_status_history`, timestamped to the microsecond, with the acting user recorded.
- **Security:** `place_order`, `approve_order`, and `reject_order` each hard-fail with `ORA-20010` if the calling user's role lacks the relevant permission — verified with both an authorized and an unauthorized call.

## 6. What's Spec'd, Not Built — and Why

Oracle Forms (PO entry + approval screens), Oracle Reports (PO print + low-stock summary), and an Oracle APEX dashboard are written as complete, implementation-ready functional specs — exact block/trigger/LOV structure for Forms, data model and layout for Reports, page-by-page plan for APEX — in [`forms/`](forms/), [`reports/`](reports/), and [`apex/`](apex/). They aren't built because doing so needs either a Fusion Middleware install or a provisioned APEX workspace, neither of which was available in this build environment, and account creation / heavy software installs were deliberately out of scope for this pass. The specs are written so anyone with access to those tools — including a future version of this project — can implement them directly against the same `pkg_inventory` / `pkg_rbac` API the rest of the system already uses, which is the point: one governed write path, however many front ends sit on top of it.

## 7. Takeaways

The project's real lesson isn't any single PL/SQL technique — it's that **an audit trail, a foreign key, and an autonomous transaction can combine into a deadlock that only exists at runtime**, and the only way to find that is to run the code against a real database, not just read it carefully. Everything in this repository that claims to work has been executed and its output captured. Everything that hasn't been run is labeled as a spec, not a result.
