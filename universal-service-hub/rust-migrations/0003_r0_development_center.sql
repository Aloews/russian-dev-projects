CREATE TABLE IF NOT EXISTS ush_tasks (
    id VARCHAR(36) PRIMARY KEY,
    project_id VARCHAR(80) NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
    created_by VARCHAR(200) NOT NULL,
    title VARCHAR(120) NOT NULL,
    prompt TEXT NOT NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'planning'
        CHECK (status IN ('planning','planned','approved','queued','running','succeeded','blocked','failed','cancelled')),
    plan JSONB,
    local_model VARCHAR(160),
    failure_code VARCHAR(80),
    max_steps INTEGER NOT NULL DEFAULT 5 CHECK (max_steps BETWEEN 1 AND 8),
    attempt_count INTEGER NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
    max_attempts INTEGER NOT NULL DEFAULT 3 CHECK (max_attempts BETWEEN 1 AND 3),
    actual_billable_usd DOUBLE PRECISION NOT NULL DEFAULT 0 CHECK (actual_billable_usd = 0),
    lease_owner VARCHAR(80),
    lease_token VARCHAR(36),
    lease_expires_at TIMESTAMPTZ,
    started_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (id, project_id),
    CHECK (
        (status = 'running' AND lease_owner IS NOT NULL AND lease_token IS NOT NULL AND lease_expires_at IS NOT NULL)
        OR (status <> 'running' AND lease_owner IS NULL AND lease_token IS NULL AND lease_expires_at IS NULL)
    ),
    CHECK (
        (status IN ('planned','approved','queued','running','succeeded') AND plan IS NOT NULL)
        OR status NOT IN ('planned','approved','queued','running','succeeded')
    ),
    CHECK (attempt_count <= max_attempts)
);

CREATE INDEX IF NOT EXISTS ix_ush_tasks_project_created
    ON ush_tasks(project_id, created_at DESC);
CREATE INDEX IF NOT EXISTS ix_ush_tasks_worker_queue
    ON ush_tasks(status, lease_expires_at, created_at)
    WHERE status IN ('queued','running');

CREATE TABLE IF NOT EXISTS ush_task_approvals (
    id VARCHAR(36) PRIMARY KEY,
    task_id VARCHAR(36) NOT NULL,
    project_id VARCHAR(80) NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
    actor VARCHAR(200) NOT NULL,
    decision VARCHAR(12) NOT NULL CHECK (decision IN ('approved','denied')),
    approved_budget_usd DOUBLE PRECISION NOT NULL DEFAULT 0 CHECK (approved_budget_usd BETWEEN 0 AND 100000),
    execution_mode VARCHAR(32) NOT NULL CHECK (execution_mode = 'local_non_billable'),
    max_billable_usd DOUBLE PRECISION NOT NULL DEFAULT 0 CHECK (max_billable_usd = 0),
    note VARCHAR(500),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK ((decision='approved' AND approved_budget_usd>0) OR (decision='denied' AND approved_budget_usd=0)),
    FOREIGN KEY (task_id, project_id) REFERENCES ush_tasks(id, project_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS ix_ush_task_approvals_latest
    ON ush_task_approvals(task_id, created_at DESC, id DESC);

CREATE TABLE IF NOT EXISTS ush_task_attempts (
    id VARCHAR(36) PRIMARY KEY,
    task_id VARCHAR(36) NOT NULL,
    project_id VARCHAR(80) NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
    attempt_number INTEGER NOT NULL CHECK (attempt_number BETWEEN 1 AND 3),
    worker_id VARCHAR(80) NOT NULL,
    lease_token VARCHAR(36) NOT NULL UNIQUE,
    status VARCHAR(16) NOT NULL CHECK (status IN ('running','succeeded','failed','interrupted')),
    error_code VARCHAR(80),
    output_sha256 VARCHAR(64),
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    finished_at TIMESTAMPTZ,
    UNIQUE(task_id, attempt_number),
    FOREIGN KEY (task_id, project_id) REFERENCES ush_tasks(id, project_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS ix_ush_task_attempts_project
    ON ush_task_attempts(project_id, task_id, attempt_number);

CREATE TABLE IF NOT EXISTS ush_task_events (
    id VARCHAR(36) PRIMARY KEY,
    task_id VARCHAR(36) NOT NULL,
    project_id VARCHAR(80) NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
    event_type VARCHAR(80) NOT NULL,
    actor VARCHAR(200) NOT NULL,
    details JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    FOREIGN KEY (task_id, project_id) REFERENCES ush_tasks(id, project_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS ix_ush_task_events_timeline
    ON ush_task_events(project_id, task_id, created_at, id);

CREATE TABLE IF NOT EXISTS ush_task_artifacts (
    id VARCHAR(36) PRIMARY KEY,
    task_id VARCHAR(36) NOT NULL,
    project_id VARCHAR(80) NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
    kind VARCHAR(32) NOT NULL CHECK (kind = 'result'),
    mime_type VARCHAR(80) NOT NULL CHECK (mime_type = 'text/markdown'),
    content TEXT NOT NULL CHECK (length(content) <= 32000),
    sha256 VARCHAR(64) NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
    metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    FOREIGN KEY (task_id, project_id) REFERENCES ush_tasks(id, project_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS ix_ush_task_artifacts_project
    ON ush_task_artifacts(project_id, task_id, created_at);
