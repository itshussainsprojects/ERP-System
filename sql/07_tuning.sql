--------------------------------------------------------------------------------
-- 07_tuning.sql
-- Performance tuning proof: seed stock_txn_log with synthetic volume, capture
-- EXPLAIN PLAN before the composite index (full table scan), add the index,
-- capture EXPLAIN PLAN after (index range scan). Run each numbered section
-- separately and screenshot the DBMS_XPLAN output for the README.
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- STEP 1: seed ~25,000 synthetic transaction rows so the scan is realistic
--------------------------------------------------------------------------------
BEGIN
    INSERT INTO stock_txn_log (product_id, warehouse_id, txn_type, qty, txn_time)
    SELECT MOD(LEVEL, 5) + 1                                   AS product_id,
           MOD(LEVEL, 3) + 1                                   AS warehouse_id,
           CASE WHEN MOD(LEVEL, 4) = 0 THEN 'RECEIPT' ELSE 'ISSUE' END,
           TRUNC(DBMS_RANDOM.VALUE(1, 15)),
           SYSTIMESTAMP - DBMS_RANDOM.VALUE(0, 365)
    FROM   dual
    CONNECT BY LEVEL <= 25000;
    COMMIT;
END;
/

--------------------------------------------------------------------------------
-- STEP 2: BEFORE -- no composite index yet. Expect TABLE ACCESS FULL.
--------------------------------------------------------------------------------
EXPLAIN PLAN FOR
SELECT * FROM stock_txn_log
WHERE  product_id = 1 AND warehouse_id = 1 AND txn_type = 'ISSUE'
AND    txn_time >= SYSDATE - 30;

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY);

-- Optional: real logical-reads evidence
SET AUTOTRACE TRACEONLY STATISTICS
SELECT * FROM stock_txn_log
WHERE  product_id = 1 AND warehouse_id = 1 AND txn_type = 'ISSUE'
AND    txn_time >= SYSDATE - 30;
SET AUTOTRACE OFF

--------------------------------------------------------------------------------
-- STEP 3: add the composite index matching the forecast query's WHERE clause
--------------------------------------------------------------------------------
CREATE INDEX idx_stock_txn_lookup
ON stock_txn_log (product_id, warehouse_id, txn_type, txn_time);

--------------------------------------------------------------------------------
-- STEP 4: AFTER -- expect INDEX RANGE SCAN on idx_stock_txn_lookup, much lower cost
--------------------------------------------------------------------------------
EXPLAIN PLAN FOR
SELECT * FROM stock_txn_log
WHERE  product_id = 1 AND warehouse_id = 1 AND txn_type = 'ISSUE'
AND    txn_time >= SYSDATE - 30;

SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY);

SET AUTOTRACE TRACEONLY STATISTICS
SELECT * FROM stock_txn_log
WHERE  product_id = 1 AND warehouse_id = 1 AND txn_type = 'ISSUE'
AND    txn_time >= SYSDATE - 30;
SET AUTOTRACE OFF

--------------------------------------------------------------------------------
-- Record your actual before/after numbers here after running on your
-- instance, then paste the sentence into the README:
--
--   "Reduced query cost from <BEFORE_COST> to <AFTER_COST> (and logical
--    reads from <BEFORE_GETS> to <AFTER_GETS>) by adding a composite index
--    on (product_id, warehouse_id, txn_type, txn_time), verified via
--    DBMS_XPLAN and AUTOTRACE before/after."
--------------------------------------------------------------------------------
