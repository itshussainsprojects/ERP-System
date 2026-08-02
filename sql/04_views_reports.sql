--------------------------------------------------------------------------------
-- 04_views_reports.sql
-- Reporting views feeding APEX dashboards, Reports Builder, and management queries.
--------------------------------------------------------------------------------

CREATE OR REPLACE VIEW vw_stock_health AS
SELECT p.product_id,
       p.sku_code,
       p.product_name,
       w.warehouse_id,
       w.warehouse_name,
       s.qty_on_hand,
       p.reorder_level,
       CASE
           WHEN s.qty_on_hand = 0                    THEN 'OUT OF STOCK'
           WHEN s.qty_on_hand <= p.reorder_level      THEN 'LOW STOCK'
           ELSE 'HEALTHY'
       END AS stock_status,
       s.last_updated
FROM   stock s
JOIN   products p   ON p.product_id = s.product_id
JOIN   warehouses w ON w.warehouse_id = s.warehouse_id
WHERE  p.active_flag = 'Y';

CREATE OR REPLACE VIEW vw_open_reorder_alerts AS
SELECT a.alert_id,
       a.product_id,
       p.sku_code,
       p.product_name,
       a.warehouse_id,
       w.warehouse_name,
       a.raised_on,
       s.qty_on_hand,
       p.reorder_level,
       pkg_inventory.forecast_reorder_qty(a.product_id, a.warehouse_id) AS suggested_reorder_qty
FROM   reorder_alerts a
JOIN   products p   ON p.product_id = a.product_id
JOIN   warehouses w ON w.warehouse_id = a.warehouse_id
JOIN   stock s       ON s.product_id = a.product_id AND s.warehouse_id = a.warehouse_id
WHERE  a.status = 'OPEN';

CREATE OR REPLACE VIEW vw_monthly_consumption AS
SELECT product_id,
       warehouse_id,
       TRUNC(txn_time, 'MM') AS month_start,
       SUM(ABS(qty))         AS qty_issued
FROM   stock_txn_log
WHERE  txn_type = 'ISSUE'
GROUP BY product_id, warehouse_id, TRUNC(txn_time, 'MM');

CREATE OR REPLACE VIEW vw_top_moving_products AS
SELECT p.product_id,
       p.sku_code,
       p.product_name,
       SUM(ABS(l.qty)) AS total_issued_last_90d
FROM   stock_txn_log l
JOIN   products p ON p.product_id = l.product_id
WHERE  l.txn_type = 'ISSUE'
AND    l.txn_time >= SYSDATE - 90
GROUP BY p.product_id, p.sku_code, p.product_name
ORDER BY total_issued_last_90d DESC;

CREATE OR REPLACE VIEW vw_order_summary AS
SELECT o.order_id,
       o.warehouse_id,
       w.warehouse_name,
       o.order_date,
       o.status,
       o.placed_by,
       o.approved_by,
       SUM(oi.qty_ordered * oi.unit_price) AS order_total
FROM   orders o
JOIN   warehouses w ON w.warehouse_id = o.warehouse_id
JOIN   order_items oi ON oi.order_id = o.order_id
GROUP BY o.order_id, o.warehouse_id, w.warehouse_name, o.order_date, o.status, o.placed_by, o.approved_by;
