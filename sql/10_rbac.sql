--------------------------------------------------------------------------------
-- 10_rbac.sql
-- Role-Based Access Control layer, shared by Forms, APEX, and the PL/SQL API.
--------------------------------------------------------------------------------

BEGIN
   FOR t IN (SELECT table_name FROM user_tables WHERE table_name IN
             ('APP_PERMISSIONS','APP_USERS','APP_ROLES'))
   LOOP
      EXECUTE IMMEDIATE 'DROP TABLE '||t.table_name||' CASCADE CONSTRAINTS PURGE';
   END LOOP;
END;
/

CREATE TABLE app_roles (
    role_id     NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    role_name   VARCHAR2(30) UNIQUE NOT NULL
);

CREATE TABLE app_users (
    user_id     NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    username    VARCHAR2(60) UNIQUE NOT NULL,
    role_id     NUMBER NOT NULL REFERENCES app_roles(role_id),
    active_flag CHAR(1) DEFAULT 'Y' NOT NULL CHECK (active_flag IN ('Y','N'))
);

CREATE TABLE app_permissions (
    permission_id   NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    role_id         NUMBER NOT NULL REFERENCES app_roles(role_id),
    action_name     VARCHAR2(60) NOT NULL,
    CONSTRAINT uq_role_action UNIQUE (role_id, action_name)
);

--------------------------------------------------------------------------------
-- Reference data: 4 roles, permission matrix
--------------------------------------------------------------------------------
INSERT INTO app_roles (role_name) VALUES ('ADMIN');
INSERT INTO app_roles (role_name) VALUES ('APPROVER');
INSERT INTO app_roles (role_name) VALUES ('CLERK');
INSERT INTO app_roles (role_name) VALUES ('VIEWER');
COMMIT;

INSERT INTO app_permissions (role_id, action_name)
SELECT role_id, action_name
FROM app_roles
CROSS JOIN (
    SELECT 'PLACE_ORDER' AS action_name FROM dual UNION ALL
    SELECT 'APPROVE_ORDER' FROM dual UNION ALL
    SELECT 'VIEW_AUDIT' FROM dual UNION ALL
    SELECT 'RUN_TUNING_REPORT' FROM dual
)
WHERE role_name = 'ADMIN';

INSERT INTO app_permissions (role_id, action_name)
SELECT role_id, 'APPROVE_ORDER' FROM app_roles WHERE role_name = 'APPROVER';
INSERT INTO app_permissions (role_id, action_name)
SELECT role_id, 'VIEW_AUDIT' FROM app_roles WHERE role_name = 'APPROVER';

INSERT INTO app_permissions (role_id, action_name)
SELECT role_id, 'PLACE_ORDER' FROM app_roles WHERE role_name = 'CLERK';

-- VIEWER gets no write permissions — read-only dashboards/reports only.
COMMIT;

-- Sample users (map to DB USER where you want Forms/APEX SSO-style lookup)
INSERT INTO app_users (username, role_id) SELECT 'HASSAN_ADMIN',   role_id FROM app_roles WHERE role_name = 'ADMIN';
INSERT INTO app_users (username, role_id) SELECT 'AYESHA_APPROVER',role_id FROM app_roles WHERE role_name = 'APPROVER';
INSERT INTO app_users (username, role_id) SELECT 'BILAL_CLERK',    role_id FROM app_roles WHERE role_name = 'CLERK';
INSERT INTO app_users (username, role_id) SELECT 'SARA_VIEWER',    role_id FROM app_roles WHERE role_name = 'VIEWER';
COMMIT;

--------------------------------------------------------------------------------
-- pkg_rbac
--------------------------------------------------------------------------------
CREATE OR REPLACE PACKAGE pkg_rbac AS
    e_access_denied EXCEPTION;
    PRAGMA EXCEPTION_INIT(e_access_denied, -20010);

    FUNCTION has_permission(p_username IN VARCHAR2, p_action IN VARCHAR2) RETURN BOOLEAN;

    -- Raises -20010 if the user lacks the permission; used at the top of
    -- sensitive procedures (place_order, approve_order, audit viewing).
    PROCEDURE require_permission(p_username IN VARCHAR2, p_action IN VARCHAR2);
END pkg_rbac;
/

CREATE OR REPLACE PACKAGE BODY pkg_rbac AS
    FUNCTION has_permission(p_username IN VARCHAR2, p_action IN VARCHAR2) RETURN BOOLEAN IS
        v_count NUMBER;
    BEGIN
        SELECT COUNT(*) INTO v_count
        FROM   app_users u
        JOIN   app_permissions p ON p.role_id = u.role_id
        WHERE  u.username = UPPER(p_username)
        AND    u.active_flag = 'Y'
        AND    p.action_name = UPPER(p_action);

        RETURN v_count > 0;
    END has_permission;

    PROCEDURE require_permission(p_username IN VARCHAR2, p_action IN VARCHAR2) IS
    BEGIN
        IF NOT has_permission(p_username, p_action) THEN
            RAISE_APPLICATION_ERROR(-20010,
                'Access denied: user ' || p_username || ' lacks permission ' || p_action);
        END IF;
    END require_permission;
END pkg_rbac;
/
