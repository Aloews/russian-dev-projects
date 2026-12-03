-- Tenant-scoped worker identities.
--
-- A worker database login is permanently bound to one project. RLS uses
-- session_user (the authenticated PostgreSQL login), not a mutable GUC or a
-- request-supplied project_id. The control-plane API remains the table owner
-- and is trusted; the worker login is not an owner and cannot alter bindings.
CREATE TABLE IF NOT EXISTS ush_worker_project_bindings (
    role_name NAME PRIMARY KEY,
    project_id VARCHAR(80) NOT NULL
        REFERENCES projects(id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_ush_worker_project_binding UNIQUE (role_name, project_id)
);

REVOKE ALL ON TABLE ush_worker_project_bindings FROM PUBLIC;

-- Convert the former shared worker login into a non-login privilege group.
-- Any inherited admin role or object ownership would defeat this boundary.
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'ush_worker') THEN
        EXECUTE 'CREATE ROLE ush_worker NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS';
    ELSE
        EXECUTE 'ALTER ROLE ush_worker NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_auth_members membership
        JOIN pg_roles member_role ON member_role.oid = membership.member
        WHERE member_role.rolname = 'ush_worker'
    ) THEN
        RAISE EXCEPTION 'ush_worker inherits another PostgreSQL role; refusing tenant RLS rollout';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_shdepend dependency
        JOIN pg_roles owned_role ON owned_role.oid = dependency.refobjid
        WHERE dependency.refclassid = 'pg_authid'::regclass
          AND dependency.deptype = 'o'
          AND owned_role.rolname = 'ush_worker'
    ) THEN
        RAISE EXCEPTION 'ush_worker owns database objects; refusing tenant RLS rollout';
    END IF;
END
$$;

ALTER TABLE ush_worker_project_bindings ENABLE ROW LEVEL SECURITY;

-- A permissive access policy grants the worker group the operation; the
-- restrictive policy below remains in force even if another permissive policy
-- is added in a later migration.
CREATE POLICY ush_worker_binding_select_access
    ON ush_worker_project_bindings
    AS PERMISSIVE
    FOR SELECT
    TO ush_worker
    USING (true);

CREATE POLICY ush_worker_binding_select_self
    ON ush_worker_project_bindings
    AS RESTRICTIVE
    FOR SELECT
    TO ush_worker
    USING (role_name = session_user::name);

GRANT SELECT ON TABLE ush_worker_project_bindings TO ush_worker;

ALTER TABLE ush_tasks ENABLE ROW LEVEL SECURITY;
ALTER TABLE ush_task_steps ENABLE ROW LEVEL SECURITY;
ALTER TABLE ush_task_attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE ush_task_artifacts ENABLE ROW LEVEL SECURITY;

-- A completed worker login can see and mutate only tasks bound to its
-- immutable session_user identity. No project_id parameter or GUC is trusted.
CREATE POLICY ush_tasks_worker_access
    ON ush_tasks
    AS PERMISSIVE
    FOR ALL
    TO ush_worker
    USING (true)
    WITH CHECK (true);

CREATE POLICY ush_tasks_worker_project_scope
    ON ush_tasks
    AS RESTRICTIVE
    FOR ALL
    TO ush_worker
    USING (
        EXISTS (
            SELECT 1
            FROM ush_worker_project_bindings binding
            WHERE binding.role_name = session_user::name
              AND binding.project_id = ush_tasks.project_id
        )
    )
    WITH CHECK (
        EXISTS (
            SELECT 1
            FROM ush_worker_project_bindings binding
            WHERE binding.role_name = session_user::name
              AND binding.project_id = ush_tasks.project_id
        )
    );

-- Child records have no project_id column. Their task_id must resolve to a
-- task visible to the same worker identity under the parent table's RLS.
CREATE POLICY ush_task_steps_worker_access
    ON ush_task_steps
    AS PERMISSIVE
    FOR ALL
    TO ush_worker
    USING (true)
    WITH CHECK (true);

CREATE POLICY ush_task_steps_worker_project_scope
    ON ush_task_steps
    AS RESTRICTIVE
    FOR ALL
    TO ush_worker
    USING (
        EXISTS (
            SELECT 1
            FROM ush_tasks parent_task
            WHERE parent_task.id = ush_task_steps.task_id
        )
    )
    WITH CHECK (
        EXISTS (
            SELECT 1
            FROM ush_tasks parent_task
            WHERE parent_task.id = ush_task_steps.task_id
        )
    );

CREATE POLICY ush_task_attempts_worker_access
    ON ush_task_attempts
    AS PERMISSIVE
    FOR ALL
    TO ush_worker
    USING (true)
    WITH CHECK (true);

CREATE POLICY ush_task_attempts_worker_project_scope
    ON ush_task_attempts
    AS RESTRICTIVE
    FOR ALL
    TO ush_worker
    USING (
        EXISTS (
            SELECT 1
            FROM ush_tasks parent_task
            WHERE parent_task.id = ush_task_attempts.task_id
        )
    )
    WITH CHECK (
        EXISTS (
            SELECT 1
            FROM ush_tasks parent_task
            WHERE parent_task.id = ush_task_attempts.task_id
        )
    );

CREATE POLICY ush_task_artifacts_worker_access
    ON ush_task_artifacts
    AS PERMISSIVE
    FOR ALL
    TO ush_worker
    USING (true)
    WITH CHECK (true);

CREATE POLICY ush_task_artifacts_worker_project_scope
    ON ush_task_artifacts
    AS RESTRICTIVE
    FOR ALL
    TO ush_worker
    USING (
        EXISTS (
            SELECT 1
            FROM ush_tasks parent_task
            WHERE parent_task.id = ush_task_artifacts.task_id
        )
    )
    WITH CHECK (
        EXISTS (
            SELECT 1
            FROM ush_tasks parent_task
            WHERE parent_task.id = ush_task_artifacts.task_id
        )
    );
