CREATE TABLE IF NOT EXISTS ush_tasks (
    id UUID PRIMARY KEY,
    project_id VARCHAR(80) NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
    title VARCHAR(160) NOT NULL,
    description TEXT NOT NULL,
    acceptance_criteria JSONB NOT NULL
        CHECK (jsonb_typeof(acceptance_criteria) = 'array'),
    status VARCHAR(24) NOT NULL DEFAULT 'draft'
        CHECK (status IN (
            'draft','planning','planned','approved','queued',
            'running','succeeded','failed','cancelled'
        )),
    idempotency_key VARCHAR(128) NOT NULL,
    payload_hash VARCHAR(64) NOT NULL,
    plan_summary TEXT,
    planner_model VARCHAR(160),
    planned_at TIMESTAMPTZ,
    budget_cap_micros BIGINT,
    budget_currency VARCHAR(3),
    budget_approved_at TIMESTAMPTZ,
    budget_approved_by VARCHAR(200),
    created_by VARCHAR(200) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_ush_tasks_project_idempotency
        UNIQUE (project_id, idempotency_key),
    CONSTRAINT ck_ush_tasks_budget_positive
        CHECK (budget_cap_micros IS NULL OR budget_cap_micros > 0),
    CONSTRAINT ck_ush_tasks_budget_approval_complete
        CHECK (
            (
                budget_approved_at IS NULL
                AND budget_cap_micros IS NULL
                AND budget_currency IS NULL
                AND budget_approved_by IS NULL
            )
            OR
            (
                budget_approved_at IS NOT NULL
                AND budget_cap_micros > 0
                AND budget_currency = 'USD'
                AND budget_approved_by IS NOT NULL
            )
        ),
    CONSTRAINT ck_ush_tasks_approved_has_budget
        CHECK (status <> 'approved' OR budget_approved_at IS NOT NULL),
    CONSTRAINT ck_ush_tasks_plan_state
        CHECK (
            (
                status IN ('draft','planning')
                AND plan_summary IS NULL
                AND planner_model IS NULL
            )
            OR
            (
                status NOT IN ('draft','planning')
                AND plan_summary IS NOT NULL
                AND planner_model IS NOT NULL
            )
        )
);

CREATE INDEX IF NOT EXISTS ix_ush_tasks_project_created
    ON ush_tasks(project_id, created_at DESC);

CREATE INDEX IF NOT EXISTS ix_ush_tasks_status_updated
    ON ush_tasks(status, updated_at);

CREATE TABLE IF NOT EXISTS ush_task_steps (
    id UUID PRIMARY KEY,
    task_id UUID NOT NULL REFERENCES ush_tasks(id) ON DELETE CASCADE,
    step_key VARCHAR(64) NOT NULL,
    ordinal INTEGER NOT NULL CHECK (ordinal > 0),
    title VARCHAR(160) NOT NULL,
    objective TEXT NOT NULL,
    depends_on JSONB NOT NULL DEFAULT '[]'::jsonb
        CHECK (jsonb_typeof(depends_on) = 'array'),
    acceptance_criteria JSONB NOT NULL
        CHECK (jsonb_typeof(acceptance_criteria) = 'array'),
    status VARCHAR(20) NOT NULL DEFAULT 'planned'
        CHECK (status IN (
            'planned','queued','running','succeeded',
            'failed','blocked','cancelled'
        )),
    max_cost_micros BIGINT NOT NULL DEFAULT 0
        CHECK (max_cost_micros = 0),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_ush_task_steps_key UNIQUE (task_id, step_key),
    CONSTRAINT uq_ush_task_steps_ordinal UNIQUE (task_id, ordinal)
);

CREATE INDEX IF NOT EXISTS ix_ush_task_steps_task_status
    ON ush_task_steps(task_id, status, ordinal);
