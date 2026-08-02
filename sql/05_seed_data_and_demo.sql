--------------------------------------------------------------------------------
-- 05_seed_data_and_demo.sql
-- Baseline reference + transactional data, then a scripted demo walk-through
-- that exercises place_order / approve_order / low-stock alert firing /
-- forecast_reorder_qty in one runnable script (good for the interview demo
-- and for producing the SQL*Plus screenshots referenced in the README).
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- Reference data
--------------------------------------------------------------------------------
INSERT INTO warehouses (warehouse_name, location) VALUES ('Karachi Central', 'Karachi, PK');
INSERT INTO warehouses (warehouse_name, location) VALUES ('Lahore North',    'Lahore, PK');
INSERT INTO warehouses (warehouse_name, location) VALUES ('Islamabad Hub',   'Islamabad, PK');

INSERT INTO suppliers (supplier_name, contact_email, lead_time_days) VALUES ('Al-Noor Electronics', 'sales@alnoor.example', 5);
INSERT INTO suppliers (supplier_name, contact_email, lead_time_days) VALUES ('Falcon Hardware Co.', 'orders@falconhw.example', 10);
INSERT INTO suppliers (supplier_name, contact_email, lead_time_days) VALUES ('Metro Office Supplies', 'contact@metrosupplies.example', 3);

INSERT INTO products (sku_code, product_name, supplier_id, unit_price, reorder_level, reorder_qty)
VALUES ('SKU-1001', 'USB-C Cable 1m',          1, 350.00,  50, 200);
INSERT INTO products (sku_code, product_name, supplier_id, unit_price, reorder_level, reorder_qty)
VALUES ('SKU-1002', '65W Charger',             1, 2500.00, 20, 100);
INSERT INTO products (sku_code, product_name, supplier_id, unit_price, reorder_level, reorder_qty)
VALUES ('SKU-2001', 'M6 Hex Bolt (box of 100)',2, 800.00,  30, 150);
INSERT INTO products (sku_code, product_name, supplier_id, unit_price, reorder_level, reorder_qty)
VALUES ('SKU-2002', 'Cordless Drill',          2, 12500.00,10, 40);
INSERT INTO products (sku_code, product_name, supplier_id, unit_price, reorder_level, reorder_qty)
VALUES ('SKU-3001', 'A4 Paper Ream',           3, 650.00,  100,500);
COMMIT;

--------------------------------------------------------------------------------
-- Opening stock (RECEIPT transactions via the API, not raw INSERT)
--------------------------------------------------------------------------------
BEGIN
    FOR w IN 1..3 LOOP
        FOR p IN 1..5 LOOP
            pkg_inventory.adjust_stock(p, w, 'RECEIPT', 300 - (p*20) - (w*10));
        END LOOP;
    END LOOP;
    COMMIT;
END;
/

--------------------------------------------------------------------------------
-- Simulate 45 days of consumption history so forecast_reorder_qty has data
--------------------------------------------------------------------------------
DECLARE
    v_qty NUMBER;
BEGIN
    FOR d IN REVERSE 0..44 LOOP
        FOR p IN 1..5 LOOP
            v_qty := TRUNC(DBMS_RANDOM.VALUE(1, 8)) + p; -- mild upward skew per product
            INSERT INTO stock_txn_log (product_id, warehouse_id, txn_type, qty, txn_time)
            VALUES (p, 1, 'ISSUE', v_qty, SYSTIMESTAMP - d);

            -- keep the STOCK table consistent with the ledger for warehouse 1
            UPDATE stock
            SET    qty_on_hand = GREATEST(qty_on_hand - v_qty, 0), last_updated = SYSTIMESTAMP
            WHERE  product_id = p AND warehouse_id = 1;
        END LOOP;
    END LOOP;
    COMMIT;
END;
/

--------------------------------------------------------------------------------
-- DEMO: place an order, watch it get rejected for bad qty, then succeed
--------------------------------------------------------------------------------
DECLARE
    v_order_id orders.order_id%TYPE;
BEGIN
    pkg_inventory.place_order(1, 2, 25, v_order_id, 'BILAL_CLERK');
    DBMS_OUTPUT.PUT_LINE('Placed order #' || v_order_id || ' for 25x SKU-1002 at warehouse 1.');
    pkg_inventory.approve_order(v_order_id, 'AYESHA_APPROVER');
    DBMS_OUTPUT.PUT_LINE('Approved order #' || v_order_id || ' -> stock replenished.');
END;
/

--------------------------------------------------------------------------------
-- DEMO: drive a product below reorder_level to fire the compound trigger
--------------------------------------------------------------------------------
BEGIN
    pkg_inventory.adjust_stock(4, 2, 'ISSUE', 999999999); -- will fail: exceeds stock
EXCEPTION
    WHEN OTHERS THEN
        DBMS_OUTPUT.PUT_LINE('Expected failure (insufficient stock): ' || SQLERRM);
END;
/

BEGIN
    pkg_inventory.adjust_stock(4, 2, 'ISSUE', 5); -- pushes SKU-2002 @ warehouse 2 under reorder_level
    COMMIT;
    DBMS_OUTPUT.PUT_LINE('Issued 5x Cordless Drill @ Lahore North -> check reorder_alerts.');
END;
/

--------------------------------------------------------------------------------
-- DEMO: run the nightly batch scan and show the forecast number
--------------------------------------------------------------------------------
BEGIN
    pkg_inventory.run_reorder_scan;
    DBMS_OUTPUT.PUT_LINE('Forecast reorder qty for SKU-1001 @ Karachi Central: ' ||
        pkg_inventory.forecast_reorder_qty(1, 1, 30));
END;
/

--------------------------------------------------------------------------------
-- Verification queries (screenshot these)
--------------------------------------------------------------------------------
SELECT * FROM vw_stock_health ORDER BY stock_status, sku_code;
SELECT * FROM vw_open_reorder_alerts;
SELECT * FROM vw_order_summary ORDER BY order_id;
