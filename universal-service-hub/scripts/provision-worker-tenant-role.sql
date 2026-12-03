-- Create or refresh one non-privileged worker LOGIN bound to exactly one
-- project. Run as the trusted database owner after migrations 0001..0005.
-- PSQL variables: worker_role, worker_password, worker_project_id.
\set ON_ERROR_STOP on

-- Names are deliberately restricted so deployments cannot provision arbitrary
-- PostgreSQL roles through this helper.
SELECT (:'worker_role' ~ '^ush_worker_[a-z0-9_]{1,48}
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

SELECT EXISTS (
    SELECT 1
    FROM ush_worker_project_bindings
    WHERE role_name = :'worker_role'::name
      AND project_id = :'worker_project_id'
) AS mapping_matches \gset
\if :mapping_matches
\else
  \echo 'worker_role is already bound to another project'
  \quit 3
\endif

-- Assert the role can connect but cannot bypass RLS or administer the cluster.
SELECT EXISTS (
    SELECT 1
    FROM pg_roles
    WHERE rolname = :'worker_role'
      AND rolcanlogin
      AND NOT rolsuper
      AND NOT rolcreatedb
      AND NOT rolcreaterole
      AND NOT rolreplication
      AND NOT rolbypassrls
) AS role_is_bounded \gset
\if :role_is_bounded
\else
  \echo 'worker_role has unsafe PostgreSQL privileges'
  \quit 3
\endif
) AS role_name_valid \gset
\if :role_name_valid
\else
  \echo 'worker_role must match ush_worker_<lowercase identifier>'
  \quit 3
\endif

SELECT (length(:'worker_password') >= 32) AS password_valid \gset
\if :password_valid
\else
  \echo 'worker_password must contain at least 32 characters'
  \quit 3
\endif

SELECT EXISTS (SELECT 1 FROM projects WHERE id = :'worker_project_id') AS project_exists \gset
\if :project_exists
\else
  \echo 'worker_project_id must identify an existing project'
  \quit 3
\endif

SELECT NOT EXISTS (
    SELECT 1
    FROM pg_auth_members membership
    JOIN pg_roles granted_role ON granted_role.oid = membership.roleid
    JOIN pg_roles member_role ON member_role.oid = membership.member
    WHERE member_role.rolname = :'worker_role'
      AND granted_role.rolname <> 'ush_worker'
) AS memberships_safe \gset
\if :memberships_safe
\else
  \echo 'worker_role already belongs to an unexpected PostgreSQL role'
  \quit 3
\endif

SELECT NOT EXISTS (
    SELECT 1
    FROM ush_worker_project_bindings
    WHERE role_name = :'worker_role'::name
      AND project_id <> :'worker_project_id'
) AS mapping_available \gset
\if :mapping_available
\else
  \echo 'worker_role is already bound to another project; refusing credential rotation'
  \quit 3
\endif

SELECT NOT EXISTS (
    SELECT 1
    FROM pg_shdepend dependency
    JOIN pg_roles owned_role ON owned_role.oid = dependency.refobjid
    WHERE dependency.refclassid = 'pg_authid'::regclass
      AND dependency.deptype = 'o'
      AND owned_role.rolname = :'worker_role'
) AS no_owned_objects \gset
\if :no_owned_objects
\else
  \echo 'worker_role owns database objects; refusing to provision it as a bounded worker'
  \quit 3
\endif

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
