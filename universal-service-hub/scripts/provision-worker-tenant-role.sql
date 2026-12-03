-- Create or refresh one non-privileged worker LOGIN bound to exactly one
-- project. Run as the trusted database owner after migrations 0001..0005.
-- PSQL variables: worker_role, worker_password, worker_project_id.
\set ON_ERROR_STOP on

-- Names are deliberately restricted so deployments cannot provision arbitrary
-- PostgreSQL roles through this helper.
SELECT CASE
    WHEN :'worker_role' ~ '^ush_worker_[a-z0-9_]{1,48}$' THEN 1
    ELSE 1 / 0
END;
SELECT CASE
    WHEN length(:'worker_password') >= 32 THEN 1
    ELSE 1 / 0
END;
SELECT CASE
    WHEN EXISTS (SELECT 1 FROM projects WHERE id = :'worker_project_id') THEN 1
    ELSE 1 / 0
END;
SELECT CASE
    WHEN NOT EXISTS (
        SELECT 1
        FROM pg_auth_members membership
        JOIN pg_roles granted_role ON granted_role.oid = membership.roleid
        JOIN pg_roles member_role ON member_role.oid = membership.member
        WHERE member_role.rolname = :'worker_role'
          AND granted_role.rolname <> 'ush_worker'
    ) THEN 1
    ELSE 1 / 0
END;

SELECT format(
    'CREATE ROLE %I LOGIN INHERIT PASSWORD %L NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS CONNECTION LIMIT 5',
    :'worker_role',
    :'worker_password'
)
WHERE NOT EXISTS (
    SELECT 1 FROM pg_roles WHERE rolname = :'worker_role'
)
\gexec

SELECT format(
    'ALTER ROLE %I LOGIN INHERIT PASSWORD %L NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS CONNECTION LIMIT 5',
    :'worker_role',
    :'worker_password'
)
\gexec

SELECT format('GRANT ush_worker TO %I', :'worker_role')
\gexec

-- Never silently rebind an existing login to a different tenant.
INSERT INTO ush_worker_project_bindings(role_name, project_id)
VALUES (:'worker_role'::name, :'worker_project_id')
ON CONFLICT (role_name) DO NOTHING;

SELECT CASE
    WHEN EXISTS (
        SELECT 1
        FROM ush_worker_project_bindings
        WHERE role_name = :'worker_role'::name
          AND project_id = :'worker_project_id'
    ) THEN 1
    ELSE 1 / 0
END;

-- Assert the role can connect but cannot bypass RLS or administer the cluster.
SELECT CASE
    WHEN EXISTS (
        SELECT 1
        FROM pg_roles
        WHERE rolname = :'worker_role'
          AND rolcanlogin
          AND NOT rolsuper
          AND NOT rolcreatedb
          AND NOT rolcreaterole
          AND NOT rolreplication
          AND NOT rolbypassrls
    ) THEN 1
    ELSE 1 / 0
END;
