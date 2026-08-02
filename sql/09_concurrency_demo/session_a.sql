--------------------------------------------------------------------------------
-- session_a.sql -- run in SQL*Plus/SQL Developer worksheet #1
--
-- SCENARIO A: row locking prevents overselling
--   1. Run STEP A1 here. It locks the stock row for product 1 / warehouse 1
--      via FOR UPDATE and does NOT commit yet.
--   2. Switch to session_b.sql, run STEP B1 there. It will BLOCK (hang)
--      waiting for this session's lock -- screenshot that hang.
--   3. Come back here and run STEP A2 (COMMIT). Session B's statement
--      completes immediately -- screenshot that too.
--
-- SCENARIO B: deadlock (run AFTER scenario A, fresh transactions)
--   1. Run STEP A3 here (locks product 1 @ warehouse 1).
--   2. Switch to session_b.sql, run STEP B3 (locks product 1 @ warehouse 2,
--      then tries to lock warehouse 1 -- this is the opposite order from
--      A's next step, so it will wait on this session).
--   3. Run STEP A4 here: tries to lock warehouse 2 next -- opposite order to
--      what B is holding. Oracle detects the cycle and raises ORA-00060 on
--      one of the two sessions (usually whichever asked second).
--------------------------------------------------------------------------------

-- STEP A1: lock product 1 @ warehouse 1, hold it (do not commit yet)
SELECT qty_on_hand FROM stock WHERE product_id = 1 AND warehouse_id = 1 FOR UPDATE;

-- ... go run STEP B1 in session_b.sql now, observe it block ...

-- STEP A2: release the lock, session B unblocks immediately
COMMIT;

--------------------------------------------------------------------------------
-- Scenario B setup
--------------------------------------------------------------------------------

-- STEP A3: lock product 1 @ warehouse 1 first
SELECT qty_on_hand FROM stock WHERE product_id = 1 AND warehouse_id = 1 FOR UPDATE;

-- ... go run STEP B3 in session_b.sql now (it locks warehouse 2, then waits
--     on warehouse 1, which this session is holding) ...

-- STEP A4: now try to lock warehouse 2, which session B is holding.
-- This closes the cycle -- Oracle raises ORA-00060 on one session.
SELECT qty_on_hand FROM stock WHERE product_id = 1 AND warehouse_id = 2 FOR UPDATE;

-- If THIS session gets ORA-00060, that's the deadlock screenshot.
-- Either way, run ROLLBACK to release whatever locks remain.
ROLLBACK;

--------------------------------------------------------------------------------
-- Once you've screenshotted the raw deadlock, show the handled version:
-- pkg_inventory.transfer_stock() locks warehouses in a consistent
-- (LEAST, GREATEST) order specifically to avoid this, and if a deadlock
-- still occurs it retries once. Demonstrate the retry path:
--------------------------------------------------------------------------------
SET SERVEROUTPUT ON
BEGIN
    pkg_inventory.transfer_stock(p_product_id => 1, p_from_warehouse => 1, p_to_warehouse => 2, p_qty => 5);
    DBMS_OUTPUT.PUT_LINE('Transfer completed (retry logic available if ORA-00060 fires under real contention).');
END;
/
