--------------------------------------------------------------------------------
-- session_b.sql -- run in SQL*Plus/SQL Developer worksheet #2
-- Pair with session_a.sql. Follow the STEP letters in order across both files.
--------------------------------------------------------------------------------

-- STEP B1: run this WHILE session A is holding its STEP A1 lock (uncommitted).
-- This will BLOCK/hang -- that's the point. Screenshot the hanging prompt.
SELECT qty_on_hand FROM stock WHERE product_id = 1 AND warehouse_id = 1 FOR UPDATE;

-- After session A runs STEP A2 (COMMIT), this statement above completes
-- immediately. Then release this session's lock too:
COMMIT;

--------------------------------------------------------------------------------
-- Scenario B: deadlock setup (run after session A has done STEP A3)
--------------------------------------------------------------------------------

-- STEP B3a: lock product 1 @ warehouse 2 first (opposite order from A)
SELECT qty_on_hand FROM stock WHERE product_id = 1 AND warehouse_id = 2 FOR UPDATE;

-- STEP B3b: now try to lock warehouse 1, which session A is holding.
-- Run this AFTER session A has run STEP A3. This session will wait.
-- When session A then runs STEP A4 (tries to lock warehouse 2, which THIS
-- session holds), Oracle detects the lock cycle and one session gets
-- ORA-00060: deadlock detected while waiting for resource.
SELECT qty_on_hand FROM stock WHERE product_id = 1 AND warehouse_id = 1 FOR UPDATE;

-- Whichever session receives ORA-00060 here: that's the screenshot.
ROLLBACK;
