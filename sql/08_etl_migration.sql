--------------------------------------------------------------------------------
-- 08_etl_migration.sql
-- Defensive ETL: load a messy denormalized legacy table into the normalized
-- schema. Bad rows are quarantined into migration_errors, not fatal to the
-- batch -- the "keep going, log failures" pattern real migrations need.
--------------------------------------------------------------------------------

BEGIN
   FOR t IN (SELECT table_name FROM user_tables WHERE table_name IN
             ('MIGRATION_ERRORS','LEGACY_STOCK_FLAT'))
   LOOP
      EXECUTE IMMEDIATE 'DROP TABLE '||t.table_name||' CASCADE CONSTRAINTS PURGE';
   END LOOP;
END;
/

CREATE TABLE legacy_stock_flat (
    row_id          NUMBER,
    sku_code        VARCHAR2(40),
    item_desc       VARCHAR2(200),
    supplier_name   VARCHAR2(120),
    warehouse_name  VARCHAR2(120),
    qty             VARCHAR2(20),
    price           VARCHAR2(20)
);

CREATE TABLE migration_errors (
    error_id        NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    row_id          NUMBER,
    error_message   VARCHAR2(4000),
    raw_data        VARCHAR2(4000),
    logged_on       TIMESTAMP DEFAULT SYSTIMESTAMP
);

--------------------------------------------------------------------------------
-- Seed 30 legacy rows, several deliberately dirty
--------------------------------------------------------------------------------
INSERT INTO legacy_stock_flat VALUES (1,  'SKU-9001', 'Wireless Mouse',        'Al-Noor Electronics',   'Karachi Central', '120', '1500');
INSERT INTO legacy_stock_flat VALUES (2,  'SKU-9002', 'Mechanical Keyboard',   'Al-Noor Electronics',   'Karachi Central', '45',  '6500');
INSERT INTO legacy_stock_flat VALUES (3,  'SKU-9003', 'HDMI Cable 2m',         'Al-Noor Electronics',   'Lahore North',    '200', '450');
INSERT INTO legacy_stock_flat VALUES (4,  'SKU-9004', 'Laptop Stand',          'Metro Office Supplies', 'Islamabad Hub',   '75',  '2200');
INSERT INTO legacy_stock_flat VALUES (5,  'SKU-9005', 'Whiteboard Marker Set', 'Metro Office Supplies', 'Islamabad Hub',   '300', '350');
INSERT INTO legacy_stock_flat VALUES (6,  'SKU-9006', 'Safety Gloves (pair)',  'Falcon Hardware Co.',   'Lahore North',    '500', '250');
INSERT INTO legacy_stock_flat VALUES (7,  'SKU-9007', 'Angle Grinder',         'Falcon Hardware Co.',   'Lahore North',    '15',  '9800');
INSERT INTO legacy_stock_flat VALUES (8,  'SKU-9008', 'Stapler Heavy Duty',    'Metro Office Supplies', 'Karachi Central', '60',  '900');
INSERT INTO legacy_stock_flat VALUES (9,  'SKU-9009', 'Extension Cord 5m',     'Al-Noor Electronics',   'Islamabad Hub',   '90',  '1100');
INSERT INTO legacy_stock_flat VALUES (10, 'SKU-9010', 'Toolbox 16-inch',       'Falcon Hardware Co.',   'Karachi Central', '40',  '3200');
-- dirty: blank qty
INSERT INTO legacy_stock_flat VALUES (11, 'SKU-9011', 'LED Desk Lamp',         'Al-Noor Electronics',   'Karachi Central', NULL,  '1800');
-- dirty: non-numeric price
INSERT INTO legacy_stock_flat VALUES (12, 'SKU-9012', 'Bubble Wrap Roll',      'Metro Office Supplies', 'Lahore North',    '80',  'N/A');
-- dirty: unknown supplier (not in suppliers table)
INSERT INTO legacy_stock_flat VALUES (13, 'SKU-9013', 'Industrial Fan',        'Unknown Traders Ltd',   'Islamabad Hub',   '25',  '15000');
-- dirty: negative qty (garbage entry)
INSERT INTO legacy_stock_flat VALUES (14, 'SKU-9014', 'Zip Ties (pack)',       'Falcon Hardware Co.',   'Karachi Central', '-10', '150');
-- dirty: unknown warehouse
INSERT INTO legacy_stock_flat VALUES (15, 'SKU-9015', 'Filing Cabinet',        'Metro Office Supplies', 'Peshawar Branch', '20',  '7000');
-- dirty: non-numeric qty
INSERT INTO legacy_stock_flat VALUES (16, 'SKU-9016', 'Router Wifi6',          'Al-Noor Electronics',   'Karachi Central', 'many','8500');
-- dirty: null sku
INSERT INTO legacy_stock_flat VALUES (17, NULL,       'Mystery Item',          'Al-Noor Electronics',   'Karachi Central', '10',  '500');
INSERT INTO legacy_stock_flat VALUES (18, 'SKU-9018', 'Printer Ink Cartridge', 'Metro Office Supplies', 'Islamabad Hub',   '150', '2100');
INSERT INTO legacy_stock_flat VALUES (19, 'SKU-9019', 'Cable Organizer',       'Al-Noor Electronics',   'Lahore North',    '220', '300');
INSERT INTO legacy_stock_flat VALUES (20, 'SKU-9020', 'Impact Wrench',         'Falcon Hardware Co.',   'Lahore North',    '12',  '18500');
COMMIT;

--------------------------------------------------------------------------------
-- pkg_migration
--------------------------------------------------------------------------------
CREATE OR REPLACE PACKAGE pkg_migration AS
    PROCEDURE migrate_legacy_stock;
END pkg_migration;
/

CREATE OR REPLACE PACKAGE BODY pkg_migration AS

    PROCEDURE log_error(p_row_id NUMBER, p_message VARCHAR2, p_raw VARCHAR2) IS
        PRAGMA AUTONOMOUS_TRANSACTION;
    BEGIN
        INSERT INTO migration_errors (row_id, error_message, raw_data)
        VALUES (p_row_id, p_message, p_raw);
        COMMIT;
    END log_error;

    PROCEDURE migrate_legacy_stock IS
        v_supplier_id  suppliers.supplier_id%TYPE;
        v_warehouse_id warehouses.warehouse_id%TYPE;
        v_product_id   products.product_id%TYPE;
        v_qty          NUMBER;
        v_price        NUMBER;
        v_migrated     PLS_INTEGER := 0;
        v_failed       PLS_INTEGER := 0;
    BEGIN
        FOR r IN (SELECT * FROM legacy_stock_flat ORDER BY row_id) LOOP
            BEGIN
                IF r.sku_code IS NULL THEN
                    RAISE_APPLICATION_ERROR(-20020, 'SKU code is null');
                END IF;

                v_qty   := TO_NUMBER(r.qty);
                v_price := TO_NUMBER(r.price);

                IF v_qty < 0 THEN
                    RAISE_APPLICATION_ERROR(-20021, 'Negative quantity: '||r.qty);
                END IF;

                BEGIN
                    SELECT supplier_id INTO v_supplier_id
                    FROM   suppliers WHERE supplier_name = r.supplier_name;
                EXCEPTION
                    WHEN NO_DATA_FOUND THEN
                        INSERT INTO suppliers (supplier_name, lead_time_days)
                        VALUES (r.supplier_name, 7)
                        RETURNING supplier_id INTO v_supplier_id;
                END;

                BEGIN
                    SELECT warehouse_id INTO v_warehouse_id
                    FROM   warehouses WHERE warehouse_name = r.warehouse_name;
                EXCEPTION
                    WHEN NO_DATA_FOUND THEN
                        INSERT INTO warehouses (warehouse_name)
                        VALUES (r.warehouse_name)
                        RETURNING warehouse_id INTO v_warehouse_id;
                END;

                BEGIN
                    SELECT product_id INTO v_product_id
                    FROM   products WHERE sku_code = r.sku_code;
                EXCEPTION
                    WHEN NO_DATA_FOUND THEN
                        INSERT INTO products (sku_code, product_name, supplier_id, unit_price, reorder_level, reorder_qty)
                        VALUES (r.sku_code, r.item_desc, v_supplier_id, v_price, GREATEST(TRUNC(v_qty*0.2),1), GREATEST(TRUNC(v_qty*0.5),1))
                        RETURNING product_id INTO v_product_id;
                END;

                MERGE INTO stock s
                USING (SELECT v_product_id AS product_id, v_warehouse_id AS warehouse_id FROM dual) d
                ON (s.product_id = d.product_id AND s.warehouse_id = d.warehouse_id)
                WHEN MATCHED THEN UPDATE SET qty_on_hand = qty_on_hand + v_qty
                WHEN NOT MATCHED THEN INSERT (product_id, warehouse_id, qty_on_hand) VALUES (v_product_id, v_warehouse_id, v_qty);

                v_migrated := v_migrated + 1;
            EXCEPTION
                WHEN OTHERS THEN
                    v_failed := v_failed + 1;
                    log_error(r.row_id, SQLERRM,
                        'sku='||r.sku_code||' qty='||r.qty||' price='||r.price||
                        ' supplier='||r.supplier_name||' warehouse='||r.warehouse_name);
            END;
        END LOOP;

        COMMIT;
        DBMS_OUTPUT.PUT_LINE(v_migrated || ' rows migrated, ' || v_failed || ' rows failed, see migration_errors');
    END migrate_legacy_stock;

END pkg_migration;
/

--------------------------------------------------------------------------------
-- Run the migration and verify
--------------------------------------------------------------------------------
SET SERVEROUTPUT ON
BEGIN
    pkg_migration.migrate_legacy_stock;
END;
/

SELECT * FROM migration_errors ORDER BY row_id;

--------------------------------------------------------------------------------
-- Bonus (documented, optional to run): the same load via Oracle's native DML
-- error logging clause, LOG ERRORS INTO ... REJECT LIMIT UNLIMITED, on a bulk
-- INSERT ... SELECT. Requires DBMS_ERRLOG.CREATE_ERROR_LOG('PRODUCTS') first.
--
-- EXEC DBMS_ERRLOG.CREATE_ERROR_LOG('PRODUCTS');
-- INSERT INTO products (sku_code, product_name, supplier_id, unit_price, reorder_level, reorder_qty)
-- SELECT sku_code, item_desc, 1, TO_NUMBER(price), 10, 50
-- FROM legacy_stock_flat
-- LOG ERRORS INTO err$_products REJECT LIMIT UNLIMITED;
-- SELECT * FROM err$_products;
--------------------------------------------------------------------------------
