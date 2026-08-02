--------------------------------------------------------------------------------
-- 02_package_inventory.sql
-- pkg_inventory: the ONE PL/SQL API every UI layer (Forms, APEX) writes through.
-- No UI ever issues a raw INSERT/UPDATE against orders/stock — this is the
-- enterprise pattern worth calling out explicitly in an interview.
--------------------------------------------------------------------------------

CREATE OR REPLACE PACKAGE pkg_inventory AS

    e_insufficient_stock EXCEPTION;
    PRAGMA EXCEPTION_INIT(e_insufficient_stock, -20001);

    -- Places a single-line PO. Returns the new order_id via OUT param.
    -- p_username is RBAC-checked against action PLACE_ORDER (pkg_rbac).
    PROCEDURE place_order(
        p_warehouse_id  IN  orders.warehouse_id%TYPE,
        p_product_id    IN  order_items.product_id%TYPE,
        p_qty           IN  order_items.qty_ordered%TYPE,
        p_order_id      OUT orders.order_id%TYPE,
        p_username      IN  VARCHAR2 DEFAULT USER
    );

    -- Approves a PLACED order: deducts stock (RECEIPT into the ordering
    -- warehouse... conceptually this models "PO received"), sets FULFILLED.
    -- RBAC-checked against action APPROVE_ORDER.
    PROCEDURE approve_order(
        p_order_id      IN orders.order_id%TYPE,
        p_approved_by   IN VARCHAR2 DEFAULT USER
    );

    -- Cancels a PLACED order. trg_order_cancel_restock reacts to this.
    -- RBAC-checked against action APPROVE_ORDER (reject is part of approval workflow).
    PROCEDURE reject_order(
        p_order_id      IN orders.order_id%TYPE,
        p_rejected_by   IN VARCHAR2 DEFAULT USER
    );

    -- Direct stock movement (issue/receipt/adjust), used by demo seed data
    -- and by day-to-day warehouse activity outside the PO flow.
    PROCEDURE adjust_stock(
        p_product_id    IN stock.product_id%TYPE,
        p_warehouse_id  IN stock.warehouse_id%TYPE,
        p_txn_type      IN stock_txn_log.txn_type%TYPE,
        p_qty           IN NUMBER,
        p_ref_order_id  IN orders.order_id%TYPE DEFAULT NULL
    );

    -- Weighted moving average forecast of daily consumption, projected
    -- against the supplier's lead time, for one product/warehouse.
    FUNCTION forecast_reorder_qty(
        p_product_id    IN products.product_id%TYPE,
        p_warehouse_id  IN warehouses.warehouse_id%TYPE,
        p_lookback_days IN NUMBER DEFAULT 30
    ) RETURN NUMBER;

    -- Batch job (called nightly by DBMS_SCHEDULER): scans every
    -- product/warehouse combo, raises alerts is handled by the trigger layer
    -- on stock changes, but this proactively re-checks based on forecast too.
    PROCEDURE run_reorder_scan;

    -- Moves stock between two warehouses for the same product. Locks both
    -- warehouse rows in product_id order to avoid the classic opposite-order
    -- deadlock; if a deadlock still occurs (ORA-00060, e.g. a concurrent
    -- transfer runs the opposite direction), it is caught, logged, and
    -- retried once after a short pause. See 09_concurrency_demo/ for a live
    -- two-session reproduction of this scenario.
    PROCEDURE transfer_stock(
        p_product_id      IN products.product_id%TYPE,
        p_from_warehouse  IN warehouses.warehouse_id%TYPE,
        p_to_warehouse    IN warehouses.warehouse_id%TYPE,
        p_qty             IN NUMBER
    );

END pkg_inventory;
/

CREATE OR REPLACE PACKAGE BODY pkg_inventory AS

    ----------------------------------------------------------------------------
    PROCEDURE place_order(
        p_warehouse_id  IN  orders.warehouse_id%TYPE,
        p_product_id    IN  order_items.product_id%TYPE,
        p_qty           IN  order_items.qty_ordered%TYPE,
        p_order_id      OUT orders.order_id%TYPE,
        p_username      IN  VARCHAR2 DEFAULT USER
    ) IS
        v_unit_price products.unit_price%TYPE;
    BEGIN
        pkg_rbac.require_permission(p_username, 'PLACE_ORDER');

        IF p_qty IS NULL OR p_qty <= 0 THEN
            RAISE_APPLICATION_ERROR(-20002, 'Quantity must be greater than zero.');
        END IF;

        SELECT unit_price INTO v_unit_price
        FROM   products
        WHERE  product_id = p_product_id
        AND    active_flag = 'Y';

        INSERT INTO orders (warehouse_id, status, placed_by)
        VALUES (p_warehouse_id, 'PLACED', USER)
        RETURNING order_id INTO p_order_id;

        INSERT INTO order_items (order_id, product_id, qty_ordered, unit_price)
        VALUES (p_order_id, p_product_id, p_qty, v_unit_price);

        COMMIT;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RAISE_APPLICATION_ERROR(-20003, 'Product not found or inactive.');
    END place_order;

    ----------------------------------------------------------------------------
    PROCEDURE approve_order(
        p_order_id      IN orders.order_id%TYPE,
        p_approved_by   IN VARCHAR2 DEFAULT USER
    ) IS
        v_status orders.status%TYPE;
    BEGIN
        pkg_rbac.require_permission(p_approved_by, 'APPROVE_ORDER');

        SELECT status INTO v_status FROM orders WHERE order_id = p_order_id FOR UPDATE;

        IF v_status <> 'PLACED' THEN
            RAISE_APPLICATION_ERROR(-20004, 'Only PLACED orders can be approved.');
        END IF;

        FOR line IN (SELECT product_id, warehouse_id, qty_ordered
                     FROM   order_items oi
                     JOIN   orders o ON o.order_id = oi.order_id
                     WHERE  oi.order_id = p_order_id
                     FOR UPDATE OF oi.qty_ordered)
        LOOP
            adjust_stock(line.product_id, line.warehouse_id, 'RECEIPT', line.qty_ordered, p_order_id);
        END LOOP;

        UPDATE orders
        SET    status = 'FULFILLED', approved_by = p_approved_by
        WHERE  order_id = p_order_id;

        COMMIT;
    END approve_order;

    ----------------------------------------------------------------------------
    PROCEDURE reject_order(
        p_order_id      IN orders.order_id%TYPE,
        p_rejected_by   IN VARCHAR2 DEFAULT USER
    ) IS
        v_status orders.status%TYPE;
    BEGIN
        pkg_rbac.require_permission(p_rejected_by, 'APPROVE_ORDER');

        SELECT status INTO v_status FROM orders WHERE order_id = p_order_id FOR UPDATE;

        IF v_status <> 'PLACED' THEN
            RAISE_APPLICATION_ERROR(-20005, 'Only PLACED orders can be rejected.');
        END IF;

        UPDATE orders
        SET    status = 'CANCELLED', approved_by = p_rejected_by
        WHERE  order_id = p_order_id;

        COMMIT;
    END reject_order;

    ----------------------------------------------------------------------------
    PROCEDURE adjust_stock(
        p_product_id    IN stock.product_id%TYPE,
        p_warehouse_id  IN stock.warehouse_id%TYPE,
        p_txn_type      IN stock_txn_log.txn_type%TYPE,
        p_qty           IN NUMBER,
        p_ref_order_id  IN orders.order_id%TYPE DEFAULT NULL
    ) IS
        v_signed_qty NUMBER;
        v_current    NUMBER;
    BEGIN
        v_signed_qty := CASE p_txn_type WHEN 'ISSUE' THEN -ABS(p_qty) ELSE ABS(p_qty) END;

        MERGE INTO stock s
        USING (SELECT p_product_id AS product_id, p_warehouse_id AS warehouse_id FROM dual) d
        ON (s.product_id = d.product_id AND s.warehouse_id = d.warehouse_id)
        WHEN MATCHED THEN
            UPDATE SET qty_on_hand = qty_on_hand + v_signed_qty, last_updated = SYSTIMESTAMP
        WHEN NOT MATCHED THEN
            INSERT (product_id, warehouse_id, qty_on_hand)
            VALUES (p_product_id, p_warehouse_id, GREATEST(v_signed_qty, 0));

        SELECT qty_on_hand INTO v_current
        FROM   stock
        WHERE  product_id = p_product_id AND warehouse_id = p_warehouse_id;

        IF v_current < 0 THEN
            RAISE_APPLICATION_ERROR(-20001, 'Insufficient stock for product '||p_product_id);
        END IF;

        INSERT INTO stock_txn_log (product_id, warehouse_id, txn_type, qty, ref_order_id)
        VALUES (p_product_id, p_warehouse_id, p_txn_type, p_qty, p_ref_order_id);
    END adjust_stock;

    ----------------------------------------------------------------------------
    FUNCTION forecast_reorder_qty(
        p_product_id    IN products.product_id%TYPE,
        p_warehouse_id  IN warehouses.warehouse_id%TYPE,
        p_lookback_days IN NUMBER DEFAULT 30
    ) RETURN NUMBER IS
        v_weighted_daily_avg NUMBER := 0;
        v_lead_time          suppliers.lead_time_days%TYPE;
    BEGIN
        -- Linear-weighted moving average: more recent days count more.
        -- weight = (lookback_days - age_in_days), age 0 = today.
        SELECT NVL(SUM(daily_qty * weight) / NULLIF(SUM(weight), 0), 0)
        INTO   v_weighted_daily_avg
        FROM (
            SELECT TRUNC(txn_time) AS d,
                   SUM(ABS(qty))   AS daily_qty,
                   (p_lookback_days - (SYSDATE - TRUNC(txn_time))) AS weight
            FROM   stock_txn_log
            WHERE  product_id   = p_product_id
            AND    warehouse_id = p_warehouse_id
            AND    txn_type     = 'ISSUE'
            AND    txn_time     >= SYSDATE - p_lookback_days
            GROUP BY TRUNC(txn_time)
        );

        SELECT s.lead_time_days INTO v_lead_time
        FROM   products p JOIN suppliers s ON s.supplier_id = p.supplier_id
        WHERE  p.product_id = p_product_id;

        RETURN ROUND(v_weighted_daily_avg * v_lead_time);
    EXCEPTION
        WHEN NO_DATA_FOUND THEN RETURN 0;
    END forecast_reorder_qty;

    ----------------------------------------------------------------------------
    PROCEDURE run_reorder_scan IS
    BEGIN
        FOR r IN (
            SELECT p.product_id, s.warehouse_id, s.qty_on_hand, p.reorder_level
            FROM   stock s JOIN products p ON p.product_id = s.product_id
            WHERE  p.active_flag = 'Y'
        ) LOOP
            IF r.qty_on_hand <= r.reorder_level THEN
                -- Avoid duplicate open alerts for the same product/warehouse.
                MERGE INTO reorder_alerts a
                USING (SELECT r.product_id AS product_id, r.warehouse_id AS warehouse_id FROM dual) d
                ON (a.product_id = d.product_id AND a.warehouse_id = d.warehouse_id AND a.status = 'OPEN')
                WHEN NOT MATCHED THEN
                    INSERT (product_id, warehouse_id) VALUES (r.product_id, r.warehouse_id);
            END IF;
        END LOOP;
        COMMIT;
    END run_reorder_scan;

    ----------------------------------------------------------------------------
    PROCEDURE transfer_stock(
        p_product_id      IN products.product_id%TYPE,
        p_from_warehouse  IN warehouses.warehouse_id%TYPE,
        p_to_warehouse    IN warehouses.warehouse_id%TYPE,
        p_qty             IN NUMBER
    ) IS
        e_deadlock   EXCEPTION;
        PRAGMA EXCEPTION_INIT(e_deadlock, -60);
        v_first_wh   warehouses.warehouse_id%TYPE;
        v_second_wh  warehouses.warehouse_id%TYPE;
        v_dummy      NUMBER;
        v_attempts   PLS_INTEGER := 0;
    BEGIN
        -- Always lock the lower warehouse_id first, regardless of transfer
        -- direction. This consistent lock ordering is what PREVENTS deadlocks
        -- in normal operation. See 09_concurrency_demo/ for two sessions that
        -- deliberately violate this ordering to force a real ORA-00060.
        v_first_wh  := LEAST(p_from_warehouse, p_to_warehouse);
        v_second_wh := GREATEST(p_from_warehouse, p_to_warehouse);

        LOOP
            v_attempts := v_attempts + 1;
            BEGIN
                SELECT qty_on_hand INTO v_dummy FROM stock
                WHERE  product_id = p_product_id AND warehouse_id = v_first_wh FOR UPDATE;

                SELECT qty_on_hand INTO v_dummy FROM stock
                WHERE  product_id = p_product_id AND warehouse_id = v_second_wh FOR UPDATE;

                adjust_stock(p_product_id, p_from_warehouse, 'ISSUE', p_qty);
                adjust_stock(p_product_id, p_to_warehouse, 'RECEIPT', p_qty);
                COMMIT;
                EXIT;
            EXCEPTION
                WHEN e_deadlock THEN
                    ROLLBACK;
                    pkg_audit.log_change('STOCK',
                        p_product_id||'/'||p_from_warehouse||'->'||p_to_warehouse,
                        'UPDATE', 'DEADLOCK', NULL, SQLERRM);
                    IF v_attempts >= 2 THEN
                        RAISE_APPLICATION_ERROR(-20030,
                            'Transfer failed after retry due to repeated deadlock (ORA-00060).');
                    END IF;
                    DBMS_SESSION.SLEEP(1);
            END;
        END LOOP;
    END transfer_stock;

END pkg_inventory;
/
