# FRM_PO_APPROVAL — Approval Workflow Screen (Oracle Forms 14.1.2.0.0)

## Block — `ORDERS_APPROVAL` (multi-record tabular)
Query: `SELECT * FROM vw_order_summary WHERE status = 'PLACED'`

Columns displayed: `order_id`, `warehouse_name`, `order_date`, `placed_by`, `order_total`.

## RBAC gating (WHEN-NEW-FORM-INSTANCE)
```
IF NOT pkg_rbac_wrapper_has_permission(:GLOBAL.APP_USERNAME, 'APPROVE_ORDER') THEN
    SET_ITEM_PROPERTY('BTN_APPROVE', ENABLED, PROPERTY_FALSE);
    SET_ITEM_PROPERTY('BTN_REJECT',  ENABLED, PROPERTY_FALSE);
END IF;
```
(`pkg_rbac.has_permission` returns BOOLEAN, which Forms PL/SQL can't call directly — a one-line wrapper function returning `VARCHAR2('Y'/'N')` or a Forms-side `pkg_rbac.has_permission` overload returning `PLS_INTEGER` is the standard workaround; documented here for the build step.)

Only users with role `APPROVER` or `ADMIN` see the buttons enabled — this is the RBAC section 11 tie-in for Forms.

## Buttons

**`BTN_APPROVE`** — `WHEN-BUTTON-PRESSED`
```
BEGIN
    pkg_inventory.approve_order(:ORDERS_APPROVAL.ORDER_ID, :GLOBAL.APP_USERNAME);
    MESSAGE('Order #' || :ORDERS_APPROVAL.ORDER_ID || ' approved.');
    EXECUTE_QUERY;
EXCEPTION
    WHEN OTHERS THEN
        MESSAGE('Approval failed: ' || SQLERRM, ACKNOWLEDGE);
        RAISE FORM_TRIGGER_FAILURE;
END;
```

**`BTN_REJECT`** — `WHEN-BUTTON-PRESSED`
```
BEGIN
    pkg_inventory.reject_order(:ORDERS_APPROVAL.ORDER_ID, :GLOBAL.APP_USERNAME);
    MESSAGE('Order #' || :ORDERS_APPROVAL.ORDER_ID || ' rejected.');
    EXECUTE_QUERY;
EXCEPTION
    WHEN OTHERS THEN
        MESSAGE('Rejection failed: ' || SQLERRM, ACKNOWLEDGE);
        RAISE FORM_TRIGGER_FAILURE;
END;
```

**`BTN_VIEW_HISTORY`** — opens `FRM_ORDER_HISTORY` (a simple query-only canvas) showing:
```
SELECT status, valid_from, valid_to, changed_by
FROM order_status_history
WHERE order_id = :ORDERS_APPROVAL.ORDER_ID
ORDER BY valid_from;
```
This is the same SCD Type 2 timeline described in Module 3, surfaced inside Forms.

## Audit tie-in
Every Approve/Reject already writes to `audit_log` and `order_status_history` automatically via `trg_audit_order_status` (see [06_audit.sql](../sql/06_audit.sql)) — the form does not need to write audit rows itself, it inherits this for free because it goes through `pkg_inventory`, not raw DML. This is the key architectural point to make in an interview: **push audit/compliance logic into the database layer once, and every UI (Forms, APEX, a future mobile app) gets it automatically.**

## Deliverable checklist status
- [x] Functional spec (this file)
- [ ] `.fmb` source — requires Forms Builder install
- [ ] Screenshot: approval screen, Approve/Reject buttons, one row approved
