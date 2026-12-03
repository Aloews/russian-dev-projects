ALTER TABLE ush_tasks
    ADD COLUMN attempt_count INTEGER NOT NULL DEFAULT 0
        CHECK (attempt_count >= 0),
    ADD COLUMN lease_owner VARCHAR(120),
    ADD COLUMN lease_token UUID,
    ADD COLUMN lease_expires_at TIMESTAMPTZ,
    ADD COLUMN next_attempt_at TIMESTAMPTZ,
    ADD COLUMN actual_cost_micros BIGINT NOT NULL DEFAULT 0
        CHECK (actual_cost_micros >= 0),
    ADD COLUMN completed_at TIMESTAMPTZ,
    ADD COLUMN execution_summary TEXT,
    ADD CONSTRAINT ck_ush_tasks_actual_cost_within_budget
        CHECK (
            budget_cap_micros IS NULL
            OR actual_cost_micros <= budget_cap_micros
        ),
    ADD CONSTRAINT ck_ush_tasks_succeeded_has_execution_summary
        CHECK (status <> 'succeeded' OR (execution_summary IS NOT NULL AND completed_at IS NOT NULL)),
    ADD CONSTRAINT ck_ush_tasks_lease_state
        CHECK (
            (
                status = 'running'
                AND lease_owner IS NOT NULL
                AND lease_token IS NOT NULL
                AND lease_expires_at IS NOT NULL
            )
            OR
            (
                status <> 'running'
                AND lease_owner IS NULL
                AND lease_token IS NULL
                AND lease_expires_at IS NULL
            )
        );

ALTER TABLE ush_task_steps
    ADD COLUMN result_summary TEXT;

CREATE TABLE ush_task_attempts (
    id UUID PRIMARY KEY,
    task_id UUID NOT NULL REFERENCES ush_tasks(id) ON DELETE CASCADE,
    attempt_no INTEGER NOT NULL CHECK (attempt_no > 0),
    worker_id VARCHAR(120) NOT NULL,
    lease_token UUID NOT NULL UNIQUE,
    status VARCHAR(20) NOT NULL
        CHECK (status IN ('running','succeeded','failed','abandoned')),
    error_code VARCHAR(80),
    artifact_count INTEGER NOT NULL DEFAULT 0 CHECK (artifact_count >= 0),
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    completed_at TIMESTAMPTZ,
    CONSTRAINT uq_ush_task_attempt_number UNIQUE (task_id, attempt_no),
    CONSTRAINT uq_ush_task_attempt_id_task UNIQUE (id, task_id),
    CONSTRAINT ck_ush_task_attempt_completion
        CHECK (
            (status = 'running' AND completed_at IS NULL)
            OR
            (status <> 'running' AND completed_at IS NOT NULL)
        )
);

CREATE INDEX ix_ush_task_attempts_task_started
    ON ush_task_attempts(task_id, started_at DESC);

CREATE INDEX ix_ush_task_attempts_status_started
    ON ush_task_attempts(status, started_at);

CREATE TABLE ush_task_artifacts (
    id UUID PRIMARY KEY,
    task_id UUID NOT NULL REFERENCES ush_tasks(id) ON DELETE CASCADE,
    attempt_id UUID NOT NULL,
    artifact_path VARCHAR(200) NOT NULL,
    content_type VARCHAR(80) NOT NULL,
    content TEXT NOT NULL,
    sha256 VARCHAR(64) NOT NULL,
    size_bytes BIGINT NOT NULL
        CHECK (size_bytes > 0 AND size_bytes <= 65536)
        CHECK (size_bytes = octet_length(content)),
    CONSTRAINT ck_ush_task_artifact_content_type
        CHECK (content_type IN (
            'text/plain','text/markdown','application/json',
            'text/x-rust','text/html','text/css','application/javascript'
        )),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_ush_task_artifact_attempt_path
        UNIQUE (attempt_id, artifact_path),
    CONSTRAINT fk_ush_task_artifact_attempt_same_task
        FOREIGN KEY (attempt_id, task_id)
        REFERENCES ush_task_attempts(id, task_id) ON DELETE CASCADE
);

CREATE INDEX ix_ush_task_artifacts_task_created
    ON ush_task_artifacts(task_id, created_at DESC);

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'ush_worker') THEN
        EXECUTE 'GRANT USAGE ON SCHEMA public TO ush_worker';
        EXECUTE 'GRANT SELECT ON ush_tasks, ush_task_steps, ush_task_attempts TO ush_worker';
        EXECUTE '
            GRANT UPDATE (
                status, attempt_count, lease_owner, lease_token, lease_expires_at,
                next_attempt_at, actual_cost_micros, completed_at, execution_summary, updated_at
            ) ON ush_tasks TO ush_worker
        ';
        EXECUTE '
            GRANT UPDATE (status, result_summary, updated_at)
            ON ush_task_steps TO ush_worker
        ';
        EXECUTE 'GRANT INSERT ON ush_task_attempts, ush_task_artifacts TO ush_worker';
        EXECUTE '
            GRANT UPDATE (status, error_code, artifact_count, completed_at)
            ON ush_task_attempts TO ush_worker
        ';
    END IF;
END
$$;
