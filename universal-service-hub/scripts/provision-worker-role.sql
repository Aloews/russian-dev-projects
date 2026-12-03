SELECT format(
    'CREATE ROLE ush_worker LOGIN PASSWORD %L NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION CONNECTION LIMIT 5',
    :'worker_password'
)
WHERE NOT EXISTS (
    SELECT 1 FROM pg_roles WHERE rolname = 'ush_worker'
)
\gexec

SELECT format(
    'ALTER ROLE ush_worker LOGIN PASSWORD %L CONNECTION LIMIT 5',
    :'worker_password'
)
\gexec
