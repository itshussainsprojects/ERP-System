--------------------------------------------------------------------------------
-- 12_safety_stock.sql
-- Statistically-grounded reorder point: replaces the flat, manually-set
-- reorder_level with a computed one based on demand variability and a
-- target service level, the same approach real supply chain systems use
-- (Reorder Point = demand during lead time + safety stock).
--
-- Why this exists: forecast_reorder_qty (02_package_inventory.sql) answers
-- "how much should we order" using a weighted average of past demand. It
-- does not answer "at what stock level should we trigger that order in the
-- first place" in a way that accounts for how unpredictable that demand
-- actually is. A product with steady, predictable demand and a product with
-- wildly swinging demand should not share the same reorder trigger just
-- because their averages happen to match -- the second one needs a bigger
-- safety cushion or it will stock out during a demand spike. reorder_level
-- as originally modeled is a static number someone typed in once; it never
-- adjusts to how the product actually behaves.
--------------------------------------------------------------------------------

BEGIN
   FOR t IN (SELECT table_name FROM user_tables WHERE table_name = 'APP_SERVICE_LEVEL_Z')
   LOOP
      EXECUTE IMMEDIATE 'DROP TABLE '||t.table_name||' CASCADE CONSTRAINTS PURGE';
   END LOOP;
END;
/

--------------------------------------------------------------------------------
-- Standard normal Z-scores for common service levels. Oracle has no built-in
-- inverse normal CDF, and a hand-rolled polynomial approximation is exactly
-- the kind of "looks right, quietly wrong" code this project argues against
-- elsewhere -- so this is a small, honest lookup table of textbook values
-- instead. Add rows if you need a service level not listed here.
--------------------------------------------------------------------------------
CREATE TABLE app_service_level_z (
    service_level   NUMBER(5,4) PRIMARY KEY,
    z_score         NUMBER(5,4) NOT NULL
);

INSERT INTO app_service_level_z VALUES (0.5000, 0.0000);
INSERT INTO app_service_level_z VALUES (0.8000, 0.8416);
INSERT INTO app_service_level_z VALUES (0.8500, 1.0364);
INSERT INTO app_service_level_z VALUES (0.9000, 1.2816);
INSERT INTO app_service_level_z VALUES (0.9500, 1.6449);
INSERT INTO app_service_level_z VALUES (0.9750, 1.9600);
INSERT INTO app_service_level_z VALUES (0.9800, 2.0537);
INSERT INTO app_service_level_z VALUES (0.9900, 2.3263);
INSERT INTO app_service_level_z VALUES (0.9950, 2.5758);
INSERT INTO app_service_level_z VALUES (0.9990, 3.0902);
COMMIT;

--------------------------------------------------------------------------------
-- pkg_inventory.reorder_point
--
-- Reorder point = (average daily demand x lead time)
--                + Z x (std dev of daily demand) x sqrt(lead time)
--
-- The first term is "how much we'll sell before the next delivery arrives."
-- The second term is the safety cushion: how far demand realistically swings
-- around that average, scaled by how badly we want to avoid a stockout
-- (the Z-score) and by how much lead time there is for that swing to happen
-- (the square root of lead time, standard for combining independent daily
-- variances). A steady product gets a small cushion. An erratic one gets a
-- bigger one automatically, without anyone having to notice and adjust it.
--------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION reorder_point(
    p_product_id    IN products.product_id%TYPE,
    p_warehouse_id  IN warehouses.warehouse_id%TYPE,
    p_service_level IN NUMBER DEFAULT 0.95,
    p_lookback_days IN NUMBER DEFAULT 30
) RETURN NUMBER IS
    v_avg_daily     NUMBER;
    v_stddev_daily  NUMBER;
    v_lead_time     suppliers.lead_time_days%TYPE;
    v_z             NUMBER;
BEGIN
    SELECT AVG(daily_qty), STDDEV(daily_qty)
    INTO   v_avg_daily, v_stddev_daily
    FROM (
        SELECT TRUNC(txn_time) AS d, SUM(ABS(qty)) AS daily_qty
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

    BEGIN
        SELECT z_score INTO v_z
        FROM   app_service_level_z
        WHERE  service_level = p_service_level;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            -- fall back to the nearest listed service level rather than fail outright
            SELECT z_score INTO v_z
            FROM (
                SELECT z_score
                FROM   app_service_level_z
                ORDER BY ABS(service_level - p_service_level)
            )
            WHERE ROWNUM = 1;
    END;

    RETURN ROUND(
        NVL(v_avg_daily, 0) * v_lead_time
        + v_z * NVL(v_stddev_daily, 0) * SQRT(v_lead_time)
    );
EXCEPTION
    WHEN NO_DATA_FOUND THEN RETURN 0;
END reorder_point;
/

--------------------------------------------------------------------------------
-- vw_dynamic_reorder_recommendations
--
-- Compares the static reorder_level someone typed into the products table
-- against what the demand data actually supports at a 95% service level.
-- A big gap either way is worth a look: set too low, and the product will
-- stock out before the next delivery lands (lost sales, same failure mode
-- that emptied Target Canada's shelves while its warehouses stayed full).
-- Set too high, and it ties up working capital in stock that isn't needed.
--------------------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_dynamic_reorder_recommendations AS
SELECT p.product_id,
       p.sku_code,
       p.product_name,
       w.warehouse_id,
       w.warehouse_name,
       s.qty_on_hand,
       p.reorder_level                                        AS static_reorder_level,
       reorder_point(p.product_id, w.warehouse_id, 0.95, 30)   AS dynamic_reorder_point_95,
       reorder_point(p.product_id, w.warehouse_id, 0.95, 30) - p.reorder_level AS gap
FROM   stock s
JOIN   products p   ON p.product_id = s.product_id
JOIN   warehouses w ON w.warehouse_id = s.warehouse_id
WHERE  p.active_flag = 'Y';

--------------------------------------------------------------------------------
-- Demo query: sort by the biggest gaps first, since those are the products
-- most at risk of a Target-Canada-style empty shelf (or, on the other side,
-- the ones quietly tying up the most unnecessary cash).
--------------------------------------------------------------------------------
-- SELECT * FROM vw_dynamic_reorder_recommendations ORDER BY ABS(gap) DESC;
