-- RLS is not a complete isolation boundary if a worker can execute an
-- untrusted SECURITY DEFINER routine in the application schema. Revoke the
-- default PUBLIC execution grant for existing and future functions created
-- by the role applying this migration. The worker has no reason to execute
-- SQL routines: its contract is a bounded set of direct, column-scoped statements.

-- Temporary tables can shadow unqualified application relations in a worker
-- session. The worker has no SQL-templating feature and does not need TEMP.
DO $$
BEGIN
    EXECUTE format(
        'REVOKE TEMPORARY ON DATABASE %I FROM PUBLIC, ush_worker',
        current_database()
    );
END
$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC, ush_worker;

-- Remove the global default grant for the migration owner. A schema-local
-- REVOKE cannot cancel a privilege inherited from PostgreSQL's global default
-- function ACL. Omitting FOR ROLE binds this to the current migration owner.
ALTER DEFAULT PRIVILEGES
    REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC, ush_worker;
