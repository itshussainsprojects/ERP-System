--------------------------------------------------------------------------------
-- 00_run_all.sql
-- Master build script. File NUMBERS are module IDs (matching context.md's
-- module numbering), NOT execution order — pkg_inventory calls pkg_rbac, so
-- RBAC must exist before the inventory package body compiles. Run this
-- script top-to-bottom in SQL*Plus / SQL Developer against a fresh schema.
--------------------------------------------------------------------------------

SET SERVEROUTPUT ON SIZE UNLIMITED
SET DEFINE OFF

PROMPT ==> 01 schema
@01_schema.sql

PROMPT ==> 10 RBAC (tables + pkg_rbac) -- must exist before pkg_inventory compiles
@10_rbac.sql

PROMPT ==> 06 audit trail (audit_log, order_status_history, pkg_audit, triggers)
PROMPT     -- must exist before pkg_inventory compiles (transfer_stock calls pkg_audit)
@06_audit.sql

PROMPT ==> 02 pkg_inventory (calls pkg_rbac.require_permission, pkg_audit.log_change)
@02_package_inventory.sql

PROMPT ==> 03 triggers (compound low-stock alert + cancel restock)
@03_triggers.sql

PROMPT ==> 04 reporting views
@04_views_reports.sql

PROMPT ==> 07 tuning proof (seed + before/after EXPLAIN PLAN + index)
@07_tuning.sql

PROMPT ==> 08 ETL migration module
@08_etl_migration.sql

PROMPT ==> 11 DBMS_SCHEDULER jobs
@11_scheduler.sql

PROMPT ==> 05 seed reference/demo data + scripted walkthrough
@05_seed_data_and_demo.sql

PROMPT ==> 12 dynamic reorder point / safety stock (needs demo data to be meaningful)
@12_safety_stock.sql

PROMPT ==> Build complete. See 09_concurrency_demo/ for the two-session
PROMPT     locking/deadlock demo -- run those manually in two separate
PROMPT     sessions, they are not part of the automated build.
