-- Workers must be able to read artifacts belonging to their own
-- project. Row-level visibility is still restricted by the existing
-- RESTRICTIVE policy on ush_task_artifacts, which resolves task_id through
-- the session_user-bound parent task policy.
--
-- Do not grant UPDATE or DELETE: artifact rows are immutable to workers.
GRANT SELECT ON TABLE ush_task_artifacts TO ush_worker;
