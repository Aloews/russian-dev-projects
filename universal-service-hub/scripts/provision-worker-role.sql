-- Shared privilege group only. Worker containers authenticate through a
-- distinct LOGIN role created by provision-worker-tenant-role.sql after the
-- RLS migration has created ush_worker_project_bindings.
SELECT format(
    'CREATE ROLE ush_worker NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS'
)
WHERE NOT EXISTS (
    SELECT 1 FROM pg_roles WHERE rolname = 'ush_worker'
)
\gexec

ALTER ROLE ush_worker
    NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
