--------------------------------------------------------------------------------
-- 11_scheduler.sql
-- DBMS_SCHEDULER automation: nightly reorder scan, weekly audit archive.
--------------------------------------------------------------------------------

BEGIN
    BEGIN
        DBMS_SCHEDULER.DROP_JOB('JOB_NIGHTLY_REORDER_SCAN', force => TRUE);
    EXCEPTION WHEN OTHERS THEN NULL;
    END;

    DBMS_SCHEDULER.CREATE_JOB (
        job_name        => 'JOB_NIGHTLY_REORDER_SCAN',
        job_type        => 'STORED_PROCEDURE',
        job_action      => 'PKG_INVENTORY.RUN_REORDER_SCAN',
        start_date      => SYSTIMESTAMP,
        repeat_interval => 'FREQ=DAILY; BYHOUR=2; BYMINUTE=0',
        enabled         => TRUE,
        comments        => 'Nightly batch reorder scan across all products/warehouses'
    );
END;
/

--------------------------------------------------------------------------------
-- pkg_audit.archive_old_logs -- moves audit_log rows older than 90 days into
-- audit_log_archive (created in 06_audit.sql). Weekly job.
--------------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE archive_old_audit_logs AS
BEGIN
    INSERT INTO audit_log_archive
    SELECT * FROM audit_log WHERE changed_on < SYSTIMESTAMP - 90;

    DELETE FROM audit_log WHERE changed_on < SYSTIMESTAMP - 90;

    COMMIT;
END archive_old_audit_logs;
/

BEGIN
    BEGIN
        DBMS_SCHEDULER.DROP_JOB('JOB_WEEKLY_AUDIT_ARCHIVE', force => TRUE);
    EXCEPTION WHEN OTHERS THEN NULL;
    END;

    DBMS_SCHEDULER.CREATE_JOB (
        job_name        => 'JOB_WEEKLY_AUDIT_ARCHIVE',
        job_type        => 'STORED_PROCEDURE',
        job_action      => 'ARCHIVE_OLD_AUDIT_LOGS',
        start_date      => SYSTIMESTAMP,
        repeat_interval => 'FREQ=WEEKLY; BYDAY=SUN; BYHOUR=3; BYMINUTE=0',
        enabled         => TRUE,
        comments        => 'Weekly archive of audit_log rows older than 90 days'
    );
END;
/

--------------------------------------------------------------------------------
-- Verification
--------------------------------------------------------------------------------
SELECT job_name, enabled, state, next_run_date, repeat_interval
FROM   user_scheduler_jobs
WHERE  job_name IN ('JOB_NIGHTLY_REORDER_SCAN','JOB_WEEKLY_AUDIT_ARCHIVE');

-- To force an immediate manual run for demo/screenshot purposes:
-- EXEC DBMS_SCHEDULER.RUN_JOB('JOB_NIGHTLY_REORDER_SCAN');
-- SELECT log_date, job_name, status FROM user_scheduler_job_run_details
-- WHERE job_name IN ('JOB_NIGHTLY_REORDER_SCAN','JOB_WEEKLY_AUDIT_ARCHIVE')
-- ORDER BY log_date DESC;
