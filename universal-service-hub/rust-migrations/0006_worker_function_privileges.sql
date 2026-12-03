-- RLS is not a complete isolation boundary if a worker can execute an
-- untrusted SECURITY DEFINER routine in the application schema. Revoke the
-- default PUBLIC execution grant for existing and future functions created
-- by the migration/API owner (ush). The worker has no reason to execute SQL
-- routines: its contract is a bounded set of direct, column-scoped statements.

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC, ush_worker;

ALTER DEFAULT PRIVILEGES FOR ROLE ush IN SCHEMA public
    REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC, ush_worker;
