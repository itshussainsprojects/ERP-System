--------------------------------------------------------------------------------
-- 03_triggers.sql
-- Real-time alerting + status-driven side effects.
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- trg_stock_low_alert (COMPOUND TRIGGER)
-- Fires after any qty_on_hand change on STOCK. A row-level AFTER UPDATE
-- trigger that tried to SELECT/INSERT against STOCK or a table joined back
-- to STOCK would hit ORA-04091 (mutating table). The compound trigger defers
-- the actual alert-raising logic to AFTER STATEMENT, collecting candidate
-- rows in a package-level collection during the row-level section instead.
--------------------------------------------------------------------------------
CREATE OR REPLACE TRIGGER trg_stock_low_alert
FOR UPDATE OF qty_on_hand ON stock
COMPOUND TRIGGER

    TYPE t_candidate IS RECORD (product_id NUMBER, warehouse_id NUMBER, qty_on_hand NUMBER);
    TYPE t_candidates IS TABLE OF t_candidate INDEX BY PLS_INTEGER;
    g_candidates t_candidates;

    AFTER EACH ROW IS
    BEGIN
        IF :NEW.qty_on_hand <= :OLD.qty_on_hand THEN
            g_candidates(g_candidates.COUNT + 1) :=
                t_candidate(:NEW.product_id, :NEW.warehouse_id, :NEW.qty_on_hand);
        END IF;
    END AFTER EACH ROW;

    AFTER STATEMENT IS
    BEGIN
        FOR i IN 1 .. g_candidates.COUNT LOOP
            DECLARE
                v_reorder_level products.reorder_level%TYPE;
            BEGIN
                SELECT reorder_level INTO v_reorder_level
                FROM   products
                WHERE  product_id = g_candidates(i).product_id;

                IF g_candidates(i).qty_on_hand <= v_reorder_level THEN
                    MERGE INTO reorder_alerts a
                    USING (SELECT g_candidates(i).product_id AS product_id,
                                  g_candidates(i).warehouse_id AS warehouse_id
                           FROM dual) d
                    ON (a.product_id = d.product_id AND a.warehouse_id = d.warehouse_id AND a.status = 'OPEN')
                    WHEN NOT MATCHED THEN
                        INSERT (product_id, warehouse_id)
                        VALUES (g_candidates(i).product_id, g_candidates(i).warehouse_id);
                ELSE
                    UPDATE reorder_alerts
                    SET    status = 'RESOLVED', resolved_on = SYSTIMESTAMP
                    WHERE  product_id = g_candidates(i).product_id
                    AND    warehouse_id = g_candidates(i).warehouse_id
                    AND    status = 'OPEN';
                END IF;
            EXCEPTION
                WHEN NO_DATA_FOUND THEN NULL;
            END;
        END LOOP;
        g_candidates.DELETE;
    END AFTER STATEMENT;

END trg_stock_low_alert;
/

--------------------------------------------------------------------------------
-- trg_order_cancel_restock
-- When a PLACED order is rejected/cancelled AFTER stock had already been
-- deducted speculatively elsewhere, this restores it. In this schema
-- approve_order() is what deducts, so cancellation of a PLACED order has
-- nothing to restock yet — this trigger exists for the FULFILLED->CANCELLED
-- reversal path (e.g. a receiving error found after approval).
--------------------------------------------------------------------------------
CREATE OR REPLACE TRIGGER trg_order_cancel_restock
AFTER UPDATE OF status ON orders
FOR EACH ROW
WHEN (NEW.status = 'CANCELLED' AND OLD.status = 'FULFILLED')
DECLARE
    PRAGMA AUTONOMOUS_TRANSACTION;
BEGIN
    FOR line IN (SELECT product_id, qty_ordered FROM order_items WHERE order_id = :NEW.order_id) LOOP
        pkg_inventory.adjust_stock(line.product_id, :NEW.warehouse_id, 'ISSUE', line.qty_ordered, :NEW.order_id);
    END LOOP;
    COMMIT;
END trg_order_cancel_restock;
/
