--------------------------------------------------------------------------------
-- 06_audit.sql
-- Compliance-grade audit trail: generic change log + SCD Type 2 order status
-- history. Both write via PRAGMA AUTONOMOUS_TRANSACTION so the audit record
-- survives even if the calling transaction later rolls back.
--------------------------------------------------------------------------------

BEGIN
   FOR t IN (SELECT table_name FROM user_tables WHERE table_name IN
             ('AUDIT_LOG','ORDER_STATUS_HISTORY'))
   LOOP
      EXECUTE IMMEDIATE 'DROP TABLE '||t.table_name||' CASCADE CONSTRAINTS PURGE';
   END LOOP;
END;
/

CREATE TABLE audit_log (
    audit_id        NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    table_name      VARCHAR2(30)  NOT NULL,
    record_pk       VARCHAR2(100) NOT NULL,
    action_type     VARCHAR2(10)  NOT NULL CHECK (action_type IN ('INSERT','UPDATE','DELETE')),
    column_name     VARCHAR2(30),
    old_value       VARCHAR2(4000),
    new_value       VARCHAR2(4000),
    changed_by      VARCHAR2(60)  DEFAULT USER,
    changed_on      TIMESTAMP     DEFAULT SYSTIMESTAMP,
    session_info    VARCHAR2(200) DEFAULT (SYS_CONTEXT('USERENV','OS_USER') || ' @ ' || SYS_CONTEXT('USERENV','HOST'))
);

CREATE INDEX idx_audit_table_pk ON audit_log(table_name, record_pk);

CREATE TABLE audit_log_archive AS SELECT * FROM audit_log WHERE 1=0;

-- order_id deliberately has NO foreign key to orders(order_id). This trigger
-- fires as an AUTONOMOUS_TRANSACTION from within orders' own row trigger,
-- while the parent transaction's insert/update on that same orders row is
-- still uncommitted. An enforced FK here would make the autonomous
-- sub-transaction block on the FK-validation lock while the parent
-- transaction blocks waiting for the trigger to finish -- a guaranteed
-- self-deadlock (ORA-00060). audit_log has the same reasoning for not
-- carrying FKs to arbitrary tables.
CREATE TABLE order_status_history (
    history_id      NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    order_id        NUMBER NOT NULL,
    status          VARCHAR2(20) NOT NULL,
    valid_from      TIMESTAMP DEFAULT SYSTIMESTAMP NOT NULL,
    valid_to        TIMESTAMP,
    changed_by      VARCHAR2(60) DEFAULT USER
);

CREATE INDEX idx_osh_order ON order_status_history(order_id, valid_from);

--------------------------------------------------------------------------------
-- pkg_audit — reusable generic logger, designed so every trigger in the
-- schema can call one procedure instead of duplicating INSERT logic.
--------------------------------------------------------------------------------
CREATE OR REPLACE PACKAGE pkg_audit AS
    PROCEDURE log_change(
        p_table   IN VARCHAR2,
        p_pk      IN VARCHAR2,
        p_action  IN VARCHAR2,
        p_column  IN VARCHAR2 DEFAULT NULL,
        p_old     IN VARCHAR2 DEFAULT NULL,
        p_new     IN VARCHAR2 DEFAULT NULL
    );
END pkg_audit;
/

CREATE OR REPLACE PACKAGE BODY pkg_audit AS
    PROCEDURE log_change(
        p_table   IN VARCHAR2,
        p_pk      IN VARCHAR2,
        p_action  IN VARCHAR2,
        p_column  IN VARCHAR2 DEFAULT NULL,
        p_old     IN VARCHAR2 DEFAULT NULL,
        p_new     IN VARCHAR2 DEFAULT NULL
    ) IS
        PRAGMA AUTONOMOUS_TRANSACTION;
    BEGIN
        INSERT INTO audit_log (table_name, record_pk, action_type, column_name, old_value, new_value)
        VALUES (p_table, p_pk, p_action, p_column, p_old, p_new);
        COMMIT;
    END log_change;
END pkg_audit;
/

--------------------------------------------------------------------------------
-- trg_audit_order_status
-- AFTER UPDATE OF status ON orders: writes to both audit_log (generic) and
-- order_status_history (SCD Type 2 — closes the previous open row, opens a
-- new one). Uses pkg_audit so the pattern is reusable elsewhere.
--------------------------------------------------------------------------------
CREATE OR REPLACE TRIGGER trg_audit_order_status
AFTER UPDATE OF status ON orders
FOR EACH ROW
DECLARE
    PRAGMA AUTONOMOUS_TRANSACTION;
BEGIN
    pkg_audit.log_change('ORDERS', TO_CHAR(:NEW.order_id), 'UPDATE', 'STATUS', :OLD.status, :NEW.status);

    UPDATE order_status_history
    SET    valid_to = SYSTIMESTAMP
    WHERE  order_id = :NEW.order_id
    AND    valid_to IS NULL;

    INSERT INTO order_status_history (order_id, status, changed_by)
    VALUES (:NEW.order_id, :NEW.status, USER);

    COMMIT;
END trg_audit_order_status;
/

--------------------------------------------------------------------------------
-- Seed the first history row whenever a new order is placed (INSERT case,
-- since the UPDATE trigger above only fires on status changes).
--------------------------------------------------------------------------------
CREATE OR REPLACE TRIGGER trg_audit_order_insert
AFTER INSERT ON orders
FOR EACH ROW
DECLARE
    PRAGMA AUTONOMOUS_TRANSACTION;
BEGIN
    pkg_audit.log_change('ORDERS', TO_CHAR(:NEW.order_id), 'INSERT', 'STATUS', NULL, :NEW.status);

    INSERT INTO order_status_history (order_id, status, changed_by)
    VALUES (:NEW.order_id, :NEW.status, USER);

    COMMIT;
END trg_audit_order_insert;
/

--------------------------------------------------------------------------------
-- Demo: change an order's status twice, then show the full timeline.
--------------------------------------------------------------------------------
-- DECLARE
--     v_order_id orders.order_id%TYPE;
-- BEGIN
--     pkg_inventory.place_order(1, 1, 10, v_order_id);
--     pkg_inventory.approve_order(v_order_id);
-- END;
-- /
-- SELECT * FROM order_status_history WHERE order_id = :x ORDER BY valid_from;
-- SELECT * FROM audit_log WHERE table_name = 'ORDERS' ORDER BY changed_on;
