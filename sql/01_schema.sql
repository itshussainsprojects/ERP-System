--------------------------------------------------------------------------------
-- 01_schema.sql
-- Smart Inventory & Reorder Prediction System
-- Phase 0: Core normalized schema
--------------------------------------------------------------------------------

-- Clean slate (safe re-run during development)
BEGIN
   FOR t IN (SELECT table_name FROM user_tables WHERE table_name IN (
        'REORDER_ALERTS','STOCK_TXN_LOG','ORDER_ITEMS','ORDERS','STOCK',
        'PRODUCTS','SUPPLIERS','WAREHOUSES'))
   LOOP
      EXECUTE IMMEDIATE 'DROP TABLE '||t.table_name||' CASCADE CONSTRAINTS PURGE';
   END LOOP;
END;
/

--------------------------------------------------------------------------------
-- WAREHOUSES
--------------------------------------------------------------------------------
CREATE TABLE warehouses (
    warehouse_id    NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    warehouse_name  VARCHAR2(120) NOT NULL,
    location        VARCHAR2(200),
    active_flag     CHAR(1) DEFAULT 'Y' NOT NULL CHECK (active_flag IN ('Y','N'))
);

--------------------------------------------------------------------------------
-- SUPPLIERS
--------------------------------------------------------------------------------
CREATE TABLE suppliers (
    supplier_id     NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    supplier_name   VARCHAR2(120) NOT NULL,
    contact_email   VARCHAR2(120),
    lead_time_days  NUMBER(4) DEFAULT 7 NOT NULL CHECK (lead_time_days > 0),
    active_flag     CHAR(1) DEFAULT 'Y' NOT NULL CHECK (active_flag IN ('Y','N'))
);

--------------------------------------------------------------------------------
-- PRODUCTS
--------------------------------------------------------------------------------
CREATE TABLE products (
    product_id      NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    sku_code        VARCHAR2(40) UNIQUE NOT NULL,
    product_name    VARCHAR2(200) NOT NULL,
    supplier_id     NUMBER NOT NULL REFERENCES suppliers(supplier_id),
    unit_price      NUMBER(12,2) NOT NULL CHECK (unit_price >= 0),
    reorder_level   NUMBER(10)   NOT NULL CHECK (reorder_level >= 0),
    reorder_qty     NUMBER(10)   NOT NULL CHECK (reorder_qty > 0),
    active_flag     CHAR(1) DEFAULT 'Y' NOT NULL CHECK (active_flag IN ('Y','N'))
);

--------------------------------------------------------------------------------
-- STOCK (current on-hand qty per product/warehouse)
--------------------------------------------------------------------------------
CREATE TABLE stock (
    product_id      NUMBER NOT NULL REFERENCES products(product_id),
    warehouse_id    NUMBER NOT NULL REFERENCES warehouses(warehouse_id),
    qty_on_hand     NUMBER(12) DEFAULT 0 NOT NULL CHECK (qty_on_hand >= 0),
    last_updated    TIMESTAMP DEFAULT SYSTIMESTAMP,
    CONSTRAINT pk_stock PRIMARY KEY (product_id, warehouse_id)
);

--------------------------------------------------------------------------------
-- ORDERS (purchase orders, master)
--------------------------------------------------------------------------------
CREATE TABLE orders (
    order_id        NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    warehouse_id    NUMBER NOT NULL REFERENCES warehouses(warehouse_id),
    order_date      DATE DEFAULT SYSDATE NOT NULL,
    status          VARCHAR2(20) DEFAULT 'PLACED' NOT NULL
                    CHECK (status IN ('PLACED','FULFILLED','CANCELLED')),
    placed_by       VARCHAR2(60) DEFAULT USER,
    approved_by     VARCHAR2(60)
);

--------------------------------------------------------------------------------
-- ORDER_ITEMS (purchase order lines, detail)
--------------------------------------------------------------------------------
CREATE TABLE order_items (
    order_item_id   NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id        NUMBER NOT NULL REFERENCES orders(order_id),
    product_id      NUMBER NOT NULL REFERENCES products(product_id),
    qty_ordered     NUMBER(10) NOT NULL CHECK (qty_ordered > 0),
    unit_price      NUMBER(12,2) NOT NULL CHECK (unit_price >= 0)
);

--------------------------------------------------------------------------------
-- STOCK_TXN_LOG (immutable movement ledger — drives forecasting & tuning demo)
--------------------------------------------------------------------------------
CREATE TABLE stock_txn_log (
    txn_id          NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    product_id      NUMBER NOT NULL REFERENCES products(product_id),
    warehouse_id    NUMBER NOT NULL REFERENCES warehouses(warehouse_id),
    txn_type        VARCHAR2(10) NOT NULL CHECK (txn_type IN ('RECEIPT','ISSUE','ADJUST')),
    qty             NUMBER(12) NOT NULL,
    txn_time        TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL,
    ref_order_id    NUMBER REFERENCES orders(order_id)
);

--------------------------------------------------------------------------------
-- REORDER_ALERTS (raised by compound trigger when qty_on_hand <= reorder_level)
--------------------------------------------------------------------------------
CREATE TABLE reorder_alerts (
    alert_id        NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    product_id      NUMBER NOT NULL REFERENCES products(product_id),
    warehouse_id    NUMBER NOT NULL REFERENCES warehouses(warehouse_id),
    raised_on       TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL,
    status          VARCHAR2(10) DEFAULT 'OPEN' NOT NULL CHECK (status IN ('OPEN','RESOLVED')),
    resolved_on     TIMESTAMP
);

--------------------------------------------------------------------------------
-- Helpful indexes (baseline; tuning module adds the composite one deliberately
-- later so the before/after EXPLAIN PLAN story in 07_tuning.sql stays real)
--------------------------------------------------------------------------------
CREATE INDEX idx_order_items_order   ON order_items(order_id);
CREATE INDEX idx_order_items_product ON order_items(product_id);
CREATE INDEX idx_orders_status       ON orders(status);
CREATE INDEX idx_alerts_status       ON reorder_alerts(status);

COMMIT;
