\if :{?worker_password}
\else
\echo 'worker_password psql variable is required'
\quit
\endif
\if :{?worker_role}
\else
\set worker_role ush_worker
\endif

SELECT format(
    'CREATE ROLE ush_worker_base NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS'
)
WHERE NOT EXISTS (
    SELECT 1 FROM pg_roles WHERE rolname = 'ush_worker_base'
)
\gexec

SELECT format(
    'CREATE ROLE %I LOGIN PASSWORD %L NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS CONNECTION LIMIT 5',
    :'worker_role',
    :'worker_password'
)
WHERE NOT EXISTS (
    SELECT 1 FROM pg_roles WHERE rolname = :'worker_role'
)
\gexec

SELECT format(
    'ALTER ROLE %I WITH LOGIN PASSWORD %L NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS INHERIT CONNECTION LIMIT 5',
    :'worker_role',
    :'worker_password'
)
\gexec

SELECT format('GRANT ush_worker_base TO %I', :'worker_role')
\gexec
