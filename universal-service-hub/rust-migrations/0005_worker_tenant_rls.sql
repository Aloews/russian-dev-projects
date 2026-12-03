-- Tenant-scoped worker identity and row-level access.
--
-- Every worker database login is bound to exactly one project through
-- ush_worker_principals. RLS derives the project from session_user; a worker
-- cannot select a caller-supplied project id or change its own binding.
--
-- The API/migration owner remains the table owner and can manage all tenants.
-- Worker logins are members of a non-login role and never own these tables.

-- ush_worker_base is created outside the SQLx transaction by
-- scripts/provision-worker-role.sql before the API starts.
ALTER ROLE ush_worker_base
    NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;

DO $guard$
BEGIN
    IF EXISTS (
        SELECT 1 FROM pg_auth_members
        WHERE member = 'ush_worker_base'::regrole
    ) THEN
        RAISE EXCEPTION 'ush_worker_base must not inherit any other PostgreSQL role';
    END IF;
    IF EXISTS (SELECT 1 FROM pg_class WHERE relowner = 'ush_worker_base'::regrole)
       OR EXISTS (SELECT 1 FROM pg_namespace WHERE nspowner = 'ush_worker_base'::regrole)
       OR EXISTS (SELECT 1 FROM pg_proc WHERE proowner = 'ush_worker_base'::regrole)
       OR EXISTS (SELECT 1 FROM pg_database WHERE datdba = 'ush_worker_base'::regrole) THEN
        RAISE EXCEPTION 'ush_worker_base must not own database objects';
    END IF;
    IF EXISTS (
        SELECT 1 FROM pg_roles
        WHERE oid = 'ush_worker_base'::regrole
          AND (rolcanlogin OR rolsuper OR rolcreatedb OR rolcreaterole
               OR rolreplication OR rolbypassrls)
    ) THEN
        RAISE EXCEPTION 'ush_worker_base must remain a non-login least-privilege role';
    END IF;
END
$guard$;

GRANT USAGE ON SCHEMA public TO ush_worker_base;

CREATE TABLE IF NOT EXISTS ush_worker_principals (
    principal_role NAME PRIMARY KEY,
    project_id VARCHAR(80) NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE ush_worker_principals ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS ush_worker_principal_self ON ush_worker_principals;
CREATE POLICY ush_worker_principal_self
    ON ush_worker_principals
    FOR SELECT
    TO ush_worker_base
    USING (principal_role = SESSION_USER AND active);

GRANT SELECT ON ush_worker_principals TO ush_worker_base;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'ush_worker') THEN
        EXECUTE 'ALTER ROLE ush_worker NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS INHERIT';
        EXECUTE 'GRANT ush_worker_base TO ush_worker';
    END IF;
END
$$;

-- Remove the direct grants from the legacy shared login. Its effective
-- privileges now come only from the non-login role and remain RLS-filtered.
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'ush_worker') THEN
        EXECUTE 'REVOKE ALL ON ush_tasks, ush_task_steps, ush_task_attempts, ush_task_artifacts FROM ush_worker';
        EXECUTE 'REVOKE ALL ON ush_worker_principals FROM ush_worker';
    END IF;
END
$$;

GRANT SELECT ON ush_tasks, ush_task_steps, ush_task_attempts, ush_task_artifacts
    TO ush_worker_base;
GRANT INSERT ON ush_task_attempts, ush_task_artifacts TO ush_worker_base;
GRANT UPDATE (
    status, attempt_count, lease_owner, lease_token, lease_expires_at,
    next_attempt_at, actual_cost_micros, completed_at, execution_summary, updated_at
) ON ush_tasks TO ush_worker_base;
GRANT UPDATE (status, result_summary, updated_at)
    ON ush_task_steps TO ush_worker_base;
GRANT UPDATE (status, error_code, artifact_count, completed_at)
    ON ush_task_attempts TO ush_worker_base;

ALTER TABLE ush_tasks ENABLE ROW LEVEL SECURITY;
ALTER TABLE ush_task_steps ENABLE ROW LEVEL SECURITY;
ALTER TABLE ush_task_attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE ush_task_artifacts ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS ush_worker_tasks_tenant ON ush_tasks;
CREATE POLICY ush_worker_tasks_tenant
    ON ush_tasks
    FOR ALL
    TO ush_worker_base
    USING (
        EXISTS (
            SELECT 1
            FROM ush_worker_principals principal
            WHERE principal.principal_role = SESSION_USER
              AND principal.project_id = ush_tasks.project_id
              AND principal.active
        )
    )
    WITH CHECK (
        EXISTS (
            SELECT 1
            FROM ush_worker_principals principal
            WHERE principal.principal_role = SESSION_USER
              AND principal.project_id = ush_tasks.project_id
              AND principal.active
        )
    );

DROP POLICY IF EXISTS ush_worker_steps_tenant ON ush_task_steps;
CREATE POLICY ush_worker_steps_tenant
    ON ush_task_steps
    FOR ALL
    TO ush_worker_base
    USING (
        EXISTS (
            SELECT 1 FROM ush_tasks task
            WHERE task.id = ush_task_steps.task_id
        )
    )
    WITH CHECK (
        EXISTS (
            SELECT 1 FROM ush_tasks task
            WHERE task.id = ush_task_steps.task_id
        )
    );

DROP POLICY IF EXISTS ush_worker_attempts_tenant ON ush_task_attempts;
CREATE POLICY ush_worker_attempts_tenant
    ON ush_task_attempts
    FOR ALL
    TO ush_worker_base
    USING (
        EXISTS (
            SELECT 1 FROM ush_tasks task
            WHERE task.id = ush_task_attempts.task_id
        )
    )
    WITH CHECK (
        EXISTS (
            SELECT 1 FROM ush_tasks task
            WHERE task.id = ush_task_attempts.task_id
        )
    );

DROP POLICY IF EXISTS ush_worker_artifacts_tenant ON ush_task_artifacts;
CREATE POLICY ush_worker_artifacts_tenant
    ON ush_task_artifacts
    FOR ALL
    TO ush_worker_base
    USING (
        EXISTS (
            SELECT 1 FROM ush_tasks task
            WHERE task.id = ush_task_artifacts.task_id
        )
    )
    WITH CHECK (
        EXISTS (
            SELECT 1 FROM ush_tasks task
            WHERE task.id = ush_task_artifacts.task_id
        )
    );

COMMENT ON TABLE ush_worker_principals IS
    'Maps each worker database login (session_user) to exactly one project; row visibility is self-only under RLS.';
