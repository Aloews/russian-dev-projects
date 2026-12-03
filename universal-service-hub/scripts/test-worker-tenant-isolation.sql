-- Seed an independent tenant and a private task/artifact as the database owner.
SELECT format(
    'CREATE ROLE ush_worker_other NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS'
)
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'ush_worker_other')
\gexec

GRANT ush_worker_base TO ush_worker_other;

INSERT INTO public.projects (
    id, name, allowed_capabilities, allowed_provider_ids, created_at, updated_at
) VALUES (
    'r0-other-project', 'R0 isolated worker B fixture',
    '[]'::jsonb, '[]'::jsonb, NOW(), NOW()
)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.ush_worker_principals (principal_role, project_id, active)
VALUES ('ush_worker_other', 'r0-other-project', TRUE)
ON CONFLICT (principal_role) DO UPDATE
    SET active = TRUE
    WHERE ush_worker_principals.project_id = EXCLUDED.project_id;

INSERT INTO public.ush_tasks (
    id, project_id, title, description, acceptance_criteria, status,
    idempotency_key, payload_hash, plan_summary, planner_model, planned_at,
    budget_cap_micros, budget_currency, budget_approved_at, budget_approved_by, created_by,
    attempt_count, lease_owner, lease_token, lease_expires_at
) VALUES (
    '00000000-0000-0000-0000-0000000000b1',
    'r0-other-project',
    'Private project B task',
    'This payload must never be visible to project A worker.',
    '["Only project B may read this task."]'::jsonb,
    'running',
    'tenant-isolation-seed-b',
    repeat('a', 64),
    'A private approved task plan.',
    'qwen2.5-coder:1.5b',
    NOW(),
    10000,
    'USD',
    NOW(),
    'ci',
    'ci',
    1,
    'worker-b-seed',
    '00000000-0000-0000-0000-0000000000b3',
    NOW() + INTERVAL '5 minutes'
);

INSERT INTO public.ush_task_steps (
    id, task_id, step_key, ordinal, title, objective, acceptance_criteria, status
) VALUES (
    '00000000-0000-0000-0000-0000000000b5',
    '00000000-0000-0000-0000-0000000000b1',
    'private-step',
    1,
    'Private project B step',
    'Do not reveal this objective to project A.',
    '["Only project B may read this step."]'::jsonb,
    'planned'
);

INSERT INTO public.ush_task_attempts (
    id, task_id, attempt_no, worker_id, lease_token, status,
    artifact_count, started_at, completed_at, error_code
) VALUES (
    '00000000-0000-0000-0000-0000000000b2',
    '00000000-0000-0000-0000-0000000000b1',
    1,
    'worker-b-seed',
    '00000000-0000-0000-0000-0000000000b3',
    'running',
    1,
    NOW(),
    NULL,
    NULL
);

INSERT INTO public.ush_task_artifacts (
    id, task_id, attempt_id, artifact_path, content_type, content, sha256, size_bytes
) VALUES (
    '00000000-0000-0000-0000-0000000000b4',
    '00000000-0000-0000-0000-0000000000b1',
    '00000000-0000-0000-0000-0000000000b2',
    'private/result.md',
    'text/markdown',
    'other-tenant-secret-artifact',
    repeat('0', 64),
    octet_length('other-tenant-secret-artifact')
);

-- Adversarial RLS check: two independent worker principals must see only
-- their mapped project, including task payloads, leases, attempts and artifacts.
-- Run as the database owner after both projects and the fixture below exist.

SET SESSION AUTHORIZATION ush_worker;

DO $$
DECLARE
    visible_count INTEGER;
    affected_count INTEGER;
BEGIN
    IF NOT row_security_active('public.ush_tasks'::regclass)
       OR NOT row_security_active('public.ush_task_steps'::regclass)
       OR NOT row_security_active('public.ush_task_attempts'::regclass)
       OR NOT row_security_active('public.ush_task_artifacts'::regclass) THEN
        RAISE EXCEPTION 'worker RLS must be active on every task table';
    END IF;

    IF (SELECT count(*) FROM public.ush_worker_principals) <> 1
       OR NOT EXISTS (
           SELECT 1 FROM public.ush_worker_principals
           WHERE principal_role = SESSION_USER
             AND project_id = 'r0-smoke-project'
             AND active
       ) THEN
        RAISE EXCEPTION 'worker A must see only its own project binding';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_proc p
        JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND p.prosecdef
          AND has_function_privilege(SESSION_USER, p.oid, 'EXECUTE')
    ) THEN
        RAISE EXCEPTION 'worker A can execute a public SECURITY DEFINER function';
    END IF;

    SELECT count(*) INTO visible_count
      FROM public.ush_tasks
     WHERE project_id = 'r0-smoke-project';
    IF visible_count < 1 THEN
        RAISE EXCEPTION 'worker A must read its own task';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.ush_tasks
        WHERE id = '00000000-0000-0000-0000-0000000000b1'
           OR project_id = 'r0-other-project'
    ) THEN
        RAISE EXCEPTION 'worker A enumerated project B task payload';
    END IF;

    SELECT count(*) INTO visible_count
      FROM public.ush_tasks
     WHERE status = 'approved'
       AND project_id = 'r0-other-project';
    IF visible_count <> 0 THEN
        RAISE EXCEPTION 'worker A claim query discovered project B approved work';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.ush_task_steps
        WHERE task_id = '00000000-0000-0000-0000-0000000000b1'
    ) OR EXISTS (
        SELECT 1 FROM public.ush_task_attempts
        WHERE task_id = '00000000-0000-0000-0000-0000000000b1'
    ) OR EXISTS (
        SELECT 1 FROM public.ush_task_artifacts
        WHERE task_id = '00000000-0000-0000-0000-0000000000b1'
    ) THEN
        RAISE EXCEPTION 'worker A read child rows belonging to project B';
    END IF;

    -- The production claim predicate is project-derived from SESSION_USER.
    SELECT count(*) INTO visible_count
      FROM public.ush_tasks
     WHERE project_id = (
               SELECT principal.project_id
               FROM public.ush_worker_principals principal
               WHERE principal.principal_role = SESSION_USER
                 AND principal.active
           )
       AND status = 'running'
       AND lease_expires_at <= NOW()
       AND id = '00000000-0000-0000-0000-0000000000b1';
    IF visible_count <> 0 THEN
        RAISE EXCEPTION 'worker A claimed a task from project B';
    END IF;

    -- Forged heartbeat for B with the real B project/owner/token tuple.
    UPDATE public.ush_tasks
       SET lease_expires_at = NOW() + INTERVAL '1 minute'
     WHERE id = '00000000-0000-0000-0000-0000000000b1'
       AND project_id = 'r0-other-project'
       AND status = 'running'
       AND lease_owner = 'worker-b-seed'
       AND lease_token = '00000000-0000-0000-0000-0000000000b3'
       AND attempt_count = 1
       AND lease_expires_at > NOW();
    GET DIAGNOSTICS affected_count = ROW_COUNT;
    IF affected_count <> 0 THEN
        RAISE EXCEPTION 'worker A renewed project B lease';
    END IF;

    -- Forged failure/lease completion with the full valid B lease tuple.
    UPDATE public.ush_tasks
       SET status = 'failed',
           completed_at = NOW(),
           lease_owner = NULL,
           lease_token = NULL,
           lease_expires_at = NULL
     WHERE id = '00000000-0000-0000-0000-0000000000b1'
       AND project_id = 'r0-other-project'
       AND status = 'running'
       AND lease_owner = 'worker-b-seed'
       AND lease_token = '00000000-0000-0000-0000-0000000000b3'
       AND attempt_count = 1
       AND lease_expires_at > NOW();
    GET DIAGNOSTICS affected_count = ROW_COUNT;
    IF affected_count <> 0 THEN
        RAISE EXCEPTION 'worker A completed/failed project B task';
    END IF;

    UPDATE public.ush_tasks
       SET status = 'succeeded',
           execution_summary = 'forged cross-project completion',
           completed_at = NOW(),
           lease_owner = NULL,
           lease_token = NULL,
           lease_expires_at = NULL
     WHERE id = '00000000-0000-0000-0000-0000000000b1'
       AND project_id = 'r0-other-project'
       AND status = 'running'
       AND lease_owner = 'worker-b-seed'
       AND lease_token = '00000000-0000-0000-0000-0000000000b3'
       AND attempt_count = 1
       AND lease_expires_at > NOW();
    GET DIAGNOSTICS affected_count = ROW_COUNT;
    IF affected_count <> 0 THEN
        RAISE EXCEPTION 'worker A completed project B task';
    END IF;

    UPDATE public.ush_task_attempts
       SET status = 'failed', completed_at = NOW()
     WHERE task_id = '00000000-0000-0000-0000-0000000000b1';
    GET DIAGNOSTICS affected_count = ROW_COUNT;
    IF affected_count <> 0 THEN
        RAISE EXCEPTION 'worker A updated project B attempt';
    END IF;

    UPDATE public.ush_task_steps
       SET status = 'failed'
     WHERE task_id = '00000000-0000-0000-0000-0000000000b1';
    GET DIAGNOSTICS affected_count = ROW_COUNT;
    IF affected_count <> 0 THEN
        RAISE EXCEPTION 'worker A updated project B step';
    END IF;

    BEGIN
        INSERT INTO public.ush_task_attempts
            (id, task_id, attempt_no, worker_id, lease_token, status, started_at)
        VALUES (
            '00000000-0000-0000-0000-0000000000b6',
            '00000000-0000-0000-0000-0000000000b1',
            2, 'worker-a-forged', '00000000-0000-0000-0000-0000000000b7',
            'running', NOW()
        );
        RAISE EXCEPTION 'worker A inserted an attempt for project B';
    EXCEPTION WHEN insufficient_privilege THEN
        NULL;
    END;

    BEGIN
        INSERT INTO public.ush_task_artifacts
            (id, task_id, attempt_id, artifact_path, content_type, content, sha256, size_bytes)
        VALUES (
            '00000000-0000-0000-0000-0000000000b8',
            '00000000-0000-0000-0000-0000000000b1',
            '00000000-0000-0000-0000-0000000000b2',
            'forged.md', 'text/markdown', 'forged cross-project write',
            repeat('0', 64), octet_length('forged cross-project write')
        );
        RAISE EXCEPTION 'worker A inserted an artifact for project B';
    EXCEPTION WHEN insufficient_privilege THEN
        NULL;
    END;
END
$$;

RESET SESSION AUTHORIZATION;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.ush_tasks
        WHERE id = '00000000-0000-0000-0000-0000000000b1'
          AND status = 'running'
          AND lease_owner = 'worker-b-seed'
          AND lease_token = '00000000-0000-0000-0000-0000000000b3'
          AND attempt_count = 1
    ) THEN
        RAISE EXCEPTION 'project B task was mutated by worker A';
    END IF;
END
$$;

SET SESSION AUTHORIZATION ush_worker_other;

DO $$
BEGIN
    IF (SELECT count(*) FROM public.ush_worker_principals) <> 1
       OR NOT EXISTS (
           SELECT 1 FROM public.ush_worker_principals
           WHERE principal_role = SESSION_USER
             AND project_id = 'r0-other-project'
             AND active
       ) THEN
        RAISE EXCEPTION 'worker B must see only its own project binding';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.ush_tasks
        WHERE id = '00000000-0000-0000-0000-0000000000b1'
          AND project_id = 'r0-other-project'
    ) THEN
        RAISE EXCEPTION 'worker B must read its own task';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.ush_tasks
        WHERE project_id = 'r0-smoke-project'
    ) THEN
        RAISE EXCEPTION 'worker B enumerated project A task payload';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.ush_task_artifacts
        WHERE task_id = '00000000-0000-0000-0000-0000000000b1'
          AND content = 'other-tenant-secret-artifact'
    ) THEN
        RAISE EXCEPTION 'worker B must read its own artifact';
    END IF;
END
$$;

-- Revocation check: a disabled login mapping hides its own principal and all
-- task payloads. Reactivation is performed only by the owner after the test.
RESET SESSION AUTHORIZATION;
UPDATE public.ush_worker_principals
   SET active = FALSE, updated_at = NOW()
 WHERE principal_role = 'ush_worker';

SET SESSION AUTHORIZATION ush_worker;
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM public.ush_worker_principals)
       OR EXISTS (SELECT 1 FROM public.ush_tasks) THEN
        RAISE EXCEPTION 'inactive worker principal retained tenant visibility';
    END IF;
END
$$;

RESET SESSION AUTHORIZATION;
UPDATE public.ush_worker_principals
   SET active = TRUE, updated_at = NOW()
 WHERE principal_role = 'ush_worker';

-- Negative control: deliberately add a permissive SELECT policy. The worker A
-- assertion must now observe B's seeded task, proving the test detects a
-- cross-tenant policy regression. Then restore the original policy and prove
-- the foreign task becomes invisible again. This runs only in the disposable
-- CI database.
CREATE POLICY ush_worker_tasks_negative_control
    ON public.ush_tasks
    FOR SELECT
    TO ush_worker_base
    USING (TRUE);

SET SESSION AUTHORIZATION ush_worker;
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM public.ush_tasks
        WHERE id = '00000000-0000-0000-0000-0000000000b1'
          AND project_id = 'r0-other-project'
    ) THEN
        RAISE EXCEPTION 'negative control failed: permissive policy was not detected';
    END IF;
END
$$;

RESET SESSION AUTHORIZATION;
DROP POLICY ush_worker_tasks_negative_control ON public.ush_tasks;

SET SESSION AUTHORIZATION ush_worker;
DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM public.ush_tasks
        WHERE id = '00000000-0000-0000-0000-0000000000b1'
    ) THEN
        RAISE EXCEPTION 'worker A still sees project B task after policy restoration';
    END IF;
END
$$;

RESET SESSION AUTHORIZATION;
RESET SESSION AUTHORIZATION;
