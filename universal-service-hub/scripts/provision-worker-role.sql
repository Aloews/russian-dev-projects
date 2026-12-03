-- Shared privilege group only. Worker containers authenticate through a
-- distinct LOGIN role created by provision-worker-tenant-role.sql after the
-- RLS migration has created ush_worker_project_bindings.
DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM pg_auth_members membership
        JOIN pg_roles member_role ON member_role.oid = membership.member
        WHERE member_role.rolname = 'ush_worker'
    ) THEN
        RAISE EXCEPTION 'ush_worker must not inherit any other PostgreSQL role';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_shdepend dependency
        JOIN pg_roles owned_role ON owned_role.oid = dependency.refobjid
        WHERE dependency.refclassid = 'pg_authid'::regclass
          AND dependency.deptype = 'o'
          AND owned_role.rolname = 'ush_worker'
    ) THEN
        RAISE EXCEPTION 'ush_worker owns database objects; refusing to reuse it as a worker group';
    END IF;
END
$$;

SELECT format(
    'CREATE ROLE ush_worker NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS'
)
WHERE NOT EXISTS (
    SELECT 1 FROM pg_roles WHERE rolname = 'ush_worker'
)
\gexec

ALTER ROLE ush_worker
    NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
