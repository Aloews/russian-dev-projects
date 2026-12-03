# Universal Service Hub — Rust runtime

The production control-plane container is Rust (Axum + Tokio + SQLx + PostgreSQL). The legacy FastAPI code remains temporarily for compatibility and reference tests; it is not the production container entrypoint.

## Runtime

- Rust stable, edition 2024
- Axum HTTP API, Tokio async runtime
- SQLx PostgreSQL with embedded idempotent SQL migrations
- Reqwest + rustls for outbound provider calls
- Structured tracing and bounded request bodies
- Root administrator and scoped project bearer tokens

## Required environment

- `USH_DATABASE_URL`: PostgreSQL URL
- `USH_API_TOKEN`: root administrator token (minimum 32 characters)
- `USH_ENVIRONMENT`: `development` or `production`
- `USH_SECRET_BACKEND`: `env` in development; production requires `infisical`
- `PORT`: optional, defaults to 8000
- `RUST_LOG`: optional tracing filter

When Infisical is enabled:
- `INFISICAL_CLIENT_ID`
- `INFISICAL_CLIENT_SECRET`
- `INFISICAL_PROJECT_ID`
- `INFISICAL_ENVIRONMENT`
- `INFISICAL_URL` (optional; defaults to Infisical Cloud)
- `USH_INFISICAL_SECRET_PATH_PREFIX` (optional; defaults to `/projects`)

## Implemented Rust routes

- `GET /healthz`, `GET /readyz`
- `POST/GET /v1/projects`; `PUT/DELETE /v1/projects/{project_id}`
- `POST/GET /v1/projects/{project_id}/tokens`; `DELETE /v1/projects/{project_id}/tokens/{token_id}`
- `GET /v1/providers`; `PUT/DELETE /v1/providers/{provider_id}`
- `GET /v1/providers/{provider_id}/models`
- `POST /v1/providers/health-check`; `POST /v1/providers/select`
- `POST /v1/ai/chat`
- `GET /v1/audit`

Provider adapters currently support OpenAI-compatible chat, Anthropic Messages and Gemini generateContent. Model discovery uses their corresponding model-list endpoints. Starimg/OpenRouter should be configured through the compatible adapter only after their current account protocol and model IDs have been verified.

## Security boundaries

- Project tokens are generated randomly, stored only as SHA-256 hashes and shown once.
- Project owner/operator roles can invoke AI; viewer tokens can only perform read-only provider selection.
- Project capability and provider allowlists are checked server-side.
- Provider keys are resolved from Infisical per project path; development-only environment-variable fallback is available.
- Outbound provider URLs require HTTPS and reject local/private DNS results. This is defense in depth, not a substitute for a hosting-platform egress firewall against DNS rebinding.
- Audit events exclude prompts, generated responses and secret values.

## Not yet production-complete

- Multi-worker scheduling, queue fairness, lease heartbeats and production worker autoscaling. R0 uses a PostgreSQL poller with fenced leases and bounded retries.
- Budget/quota accounting, distributed rate limiting and circuit breakers.
- Non-AI service adapters (GitHub, Railway, Vercel, Supabase, Cloudflare, object storage and media APIs).
- Tool calling, streaming, multimodal input/output and provider-specific structured-output parity.
- Full live contract tests for every provider, Infisical credentials and production deployment.
- Network egress firewall, backup/restore rehearsal, staged rollout and rollback.

Production cutover remains blocked until the exact release SHA passes CI, migration compatibility is tested against the target database, provider live smoke tests pass, budgets are configured, and rollback is rehearsed.
 
## R0 task planning candidate

The current R0 candidate adds a browser Development Center at GET / and these authenticated project-owner/admin routes:

- POST /v1/projects/{project_id}/tasks — create a task with bounded title, description, acceptance criteria and an idempotency key.
- GET /v1/projects/{project_id}/tasks and GET /v1/projects/{project_id}/tasks/{task_id} — read the project-scoped task ledger and plan from PostgreSQL.
- POST /v1/projects/{project_id}/tasks/{task_id}/plan — call only a configured local Ollama-compatible endpoint and validate a dependency-ordered JSON plan before atomically storing plan summary and normalized steps.
- POST /v1/projects/{project_id}/tasks/{task_id}/budget-approval — persist an explicit positive USD ceiling; repeated identical approval is idempotent.

Optional local inference settings:

- USH_LOCAL_MODEL_URL=http://ollama:11434
- USH_LOCAL_MODEL_NAME=<installed-local-model-id>

The API accepts only HTTP loopback or the local Ollama Compose sidecar host `ollama` on port 11434. Host bridge aliases and arbitrary network hosts are rejected; the worker has no public egress. There is no cloud-provider fallback. Missing configuration, unreachable inference or malformed model output fails closed and leaves the task as a draft. The model may only create zero-cost plan steps; this slice does not execute work or invoke any provider.

A CI-only deterministic HTTP fixture verifies the adapter contract, API authorization, PostgreSQL persistence/read-back and idempotency. It is not a real LLM. Real local-model inference, isolated worker execution, artifact/result recovery after restart and full browser E2E remain separate acceptance gates. This candidate is not the complete R0 release.

 
### Optional local Ollama sidecar

The Compose file includes Ollama 0.40.19 behind the local-model profile. It is not started by default, cloud features are disabled with OLLAMA_NO_CLOUD=1, and no model is downloaded automatically. Start it alongside the Hub with:

    docker compose --env-file .env.local -f compose.yml --profile local-model up -d ollama

Then download the selected model into the local Ollama volume:

    docker compose --env-file .env.local -f compose.yml --profile local-model exec ollama ollama pull <model-id>

Set USH_LOCAL_MODEL_URL=http://ollama:11434 and USH_LOCAL_MODEL_NAME to that exact installed model ID in .env.local, then restart the Hub container. The Ollama host port is published only on 127.0.0.1. The Hub reaches the model over the private Compose network; the sidecar is configured with OLLAMA_NO_CLOUD=1 and the Hub does not call a remote/cloud Ollama endpoint. Downloading model weights remains an explicit user action and requires outbound access.

## R0 bounded local worker and artifacts

The binary supports `USH_RUNTIME_ROLE=api` (default) and `USH_RUNTIME_ROLE=worker`. Docker Compose runs one worker container alongside the API. The worker shares PostgreSQL and the optional local Ollama sidecar; it exposes no HTTP port.

Only tasks in `approved` state with an explicit positive USD ceiling are claimable. Each claim creates a durable attempt record and a random lease token. A worker can commit only while its task lease token and attempt number remain current. Expired attempts are marked `abandoned`; the next worker can reclaim the task. A maximum of three attempts prevents infinite retries. The default lease is 180 seconds; `USH_WORKER_LEASE_SECONDS` accepts 5–600 seconds. During model execution the worker renews the lease every third of the lease duration using the current project, task, worker identity, attempt number and fencing token. Renewal and failure transitions are rejected after lease expiry, preventing stale workers from committing or resetting tasks they no longer own.

The worker makes a local-only Ollama-compatible call over an internal Docker network, validates that every planned step has exactly one result, and accepts at most eight text artifacts (65,536 bytes each; 262,144 bytes total). Artifact paths must be relative and cannot contain traversal, drive prefixes or backslashes. Accepted files are stored in PostgreSQL with content type, size and SHA-256. The task API returns attempt/artifact metadata; the artifact endpoint returns the stored text. The Development Center reads those records after refresh.

This is deliberately not a shell runner: the worker has no command execution, filesystem write, arbitrary tool, external-network or paid-provider capability. It generates textual deliverables (including source-code drafts) from the approved task and plan; it does not apply those files to a repository or claim that tests/deployments have run. Actual worktree edits, build/test execution and independent QA remain the next isolated-executor phase. The worker records actual cost as zero because this path uses only the configured local model.

### Tenant-isolation boundary

`scripts/dev-up.sh` generates `USH_WORKER_DB_PASSWORD` into `.env.local` with mode 0600. The optional `worker-role-init` Compose service uses the database owner credential to create `ush_worker`; the API applies migration 0004 and grants only the task-subsystem privileges. The worker role is least-privilege at the table/column level, but the queue is currently global: it can SELECT task payloads for all projects so a single dispatcher can claim work. There are not yet PostgreSQL RLS policies or tenant-aware worker identities/leases. Do not treat this role split as full tenant isolation and do not enable this worker path in production until row-level policies, cross-tenant adversarial tests and independent security review are complete.

The browser client keeps task idempotency keys in page memory across uncertain network retries and reuses a confirmed task for plan retries. It does not persist API tokens or idempotency keys in browser storage. A separate Node regression test verifies double-click suppression, network retry behavior, reuse of a confirmed task, deliberate creation of an identical new task, and rendering an artifact after it is retrieved from the API.

The CI workflow now also contains a separate real-model smoke on an ephemeral GitHub runner: it starts the pinned Ollama image with cloud features disabled, explicitly pulls `qwen2.5-coder:1.5b`, requests a structured task plan, approves a positive budget, starts the restricted worker, verifies a Markdown artifact is persisted and re-reads it with a matching SHA-256 digest. This is local inference relative to the CI runner, not the user's desktop. A passing result is required before claiming that this model/adapter path works; the deterministic HTTP fixture remains a separate contract and recovery test.
