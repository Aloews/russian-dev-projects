# Universal Service Hub

A provider-neutral control plane for the user's applications. It is designed to discover, register, evaluate and route workloads across interchangeable infrastructure and AI providers.

## Current status

**Rust control plane implemented; production activation remains incomplete.** The production container uses an Axum/Tokio/SQLx Rust binary. It includes PostgreSQL-backed project/token management, provider registry/selection, health probes, audit, AI chat routing and read-only verification adapters for hosting, database, storage, PostgreSQL and Redis services. Provider credentials resolve through Infisical references. Private database/Redis hosts are rejected unless exact DNS names are explicitly allowlisted with `USH_ALLOWED_PRIVATE_HOSTS`. The legacy FastAPI implementation remains a compatibility/reference target. The provider checks are not live connections until credentials are added and verified. Deployment/resource mutation, object upload/download, queue orchestration, budgets/quotas, production rollout and live Infisical/provider smoke tests remain outstanding.

## Security-first product roadmap

Security is the primary product requirement. The complete milestone map, threat model, data classification, controls and release gates are documented in docs/SECURITY_FIRST_ROADMAP.md, with current verified state in docs/MAP.md and control requirements in docs/SECURITY.md. Tracking: https://github.com/Aloews/russian-dev-projects/issues/40.

The Hub is not production-ready or security-certified. Customer-facing identity, MFA/passkeys, full tenant RLS, encrypted OAuth vault, managed KMS key lifecycle, security operations and independent verification remain gated roadmap work.

## Provider integration matrix

See [`docs/PROVIDER_API_MATRIX.md`](docs/PROVIDER_API_MATRIX.md) for the requested hosting, backend, database, object-storage and queue provider matrix, current verification coverage and remaining resource-management work.

## Run locally

The production container runs the Rust Axum/SQLx runtime. PostgreSQL is required. With Docker Compose v2 installed:

~~~bash
cd universal-service-hub
bash scripts/dev-up.sh
~~~

This creates local-only credentials in .env.local, starts PostgreSQL 17 and the Hub, applies SQLx migrations, and checks database readiness plus authenticated API access. The API is available at http://localhost:8000. See docs/OPERATIONS.md for shutdown, direct Rust development and deployment configuration.

The Python/FastAPI files remain a compatibility/reference implementation; they are not the production container entrypoint. The R0 candidate adds a browser Development Center at GET / for project-scoped task intake and task-ledger read-back. The token is held in page memory only and is not saved in browser storage. The page does not execute tasks: the isolated worker, durable artifact/result persistence and restart-recovery path remain outstanding.

## API

Public:
- `GET /healthz`
- `GET /readyz`

Administrative endpoints require `Authorization: Bearer $USH_API_TOKEN`. This root token must be at least 32 characters. Project runtime endpoints accept project tokens issued by the root administrator or, within their own project, an owner token. Production startup fails if the root token is missing or the database URL is not PostgreSQL. Set `USH_ENVIRONMENT=production`; startup then requires PostgreSQL and a complete Infisical machine identity configuration. Environment-variable secret fallback is development-only.

Provider management:
- `GET /v1/providers` — list providers
- `GET /v1/providers/{provider_id}/models` — discover current model IDs from the provider API
- `POST /v1/integrations/{provider_id}/verify` — verify read-only account/API access for Northflank, Railway, Cloudflare, Netlify, Render, DigitalOcean, Fly.io, Supabase Management API and Storage, Neon, Cloudflare R2, Backblaze B2, generic S3-compatible storage, PostgreSQL and Redis
- `GET /v1/audit?limit=50` — list recent audit events (maximum 100)
- `POST /v1/projects` — register a project and its allowed capabilities/providers
- `GET /v1/projects` — list registered projects
- `PUT /v1/projects/{project_id}` — update project capabilities/provider allowlist
- `DELETE /v1/projects/{project_id}` — remove a project and revoke its tokens
- `POST /v1/projects/{project_id}/tokens` — issue a project token (shown once)
- `GET /v1/projects/{project_id}/tokens` — list token metadata (root administrator or project owner for its own project)
- `DELETE /v1/projects/{project_id}/tokens/{token_id}` — revoke a token (root administrator or project owner for its own project)
- `PUT /v1/providers/{provider_id}` — create or replace provider configuration
- `DELETE /v1/providers/{provider_id}` — remove a provider
- `POST /v1/providers/health-check` — probe one provider or up to 50 providers by default (maximum 100 per call; probes run sequentially with per-provider timeouts)
- `POST /v1/providers/select` — choose the highest-priority eligible provider for a capability (admin or any project role; viewer is read-only)

AI:
- `POST /v1/ai/chat` — route a chat request to a configured AI provider (admin or project owner/operator token)

Project tokens have `owner`, `operator` or `viewer` roles. The Rust runtime enforces project capability/provider allowlists and role boundaries: owner/operator tokens can invoke AI; all project roles can perform read-only provider selection. Project owners can list, issue and revoke operator/viewer tokens only within their own project; only the root administrator can issue owner tokens or change/delete project policy. Tokens are generated once, stored as SHA-256 hashes and revocable.

## Secret manager

Infisical Universal Auth is supported for provider credentials. Configure:

- `USH_SECRET_BACKEND=infisical`
- `INFISICAL_URL` (optional; defaults to `https://app.infisical.com`)
- `INFISICAL_CLIENT_ID`
- `INFISICAL_CLIENT_SECRET`
- `INFISICAL_PROJECT_ID`
- `INFISICAL_ENVIRONMENT`
- `USH_INFISICAL_SECRET_PATH_PREFIX` (optional; defaults to `/projects`)

Store each project-scoped provider key in Infisical under `/projects/{project_id}/providers` with the same name as the provider's `api_key_env` reference (for example `OPENAI_API_KEY`). Root-administrator integrations and shared infrastructure accounts use `/projects/shared/providers`; the integration verification endpoint resolves its credential reference from this shared path. The Hub exchanges the machine identity credentials for a short-lived token, caches it until shortly before expiry, and retrieves the key only when dispatching a request. Secret values are not written to the provider table, audit events or logs. In development only, when Infisical is not configured and `USH_SECRET_BACKEND` is not set to `infisical`, provider credentials can be read from environment variables.

## AI provider configuration

The provider record stores a secret reference name, never the key value. In production, the preferred source is Infisical; environment-variable lookup is retained only for development or temporary compatibility.

Example for a standard Anthropic Messages API endpoint:

```json
{
  "name": "Anthropic",
  "capabilities": ["ai.chat"],
  "priority": 100,
  "enabled": true,
  "adapter_type": "anthropic",
  "model": "provider-model-id",
  "base_url": "https://api.anthropic.com",
  "api_key_env": "ANTHROPIC_API_KEY",
  "timeout_seconds": 30,
  "supports_idempotency": false
}
```

Send this object to `PUT /v1/providers/anthropic`. In production, store `ANTHROPIC_API_KEY` in Infisical at the project's `/providers` path; environment variables are development-only. For Starimg, use this adapter only after its current account documentation confirms the Anthropic Messages endpoint and use the model identifier returned by that provider. The API response reveals only whether the referenced credential is configured; it never returns the environment-variable name or secret.

Supported adapter types:
- Infrastructure verification adapters: `northflank`, `railway`, `cloudflare`, `netlify`, `render`, `digitalocean`, `flyio`, `supabase`, `supabase_storage`, `neon`, `cloudflare_r2`, `backblaze_b2`, `s3_compatible`, `postgresql`, `redis` (read-only checks only; PostgreSQL requires verified TLS; public Redis requires TLS)
- `openai_compatible` — OpenAI-compatible `/chat/completions` endpoints
- `anthropic` — Anthropic Messages API
- `gemini` — Gemini `generateContent` API

All configured API base URLs must use HTTPS. Query strings, URL userinfo and embedded credentials are rejected.

Example chat request:

```json
{
  "messages": [
    {"role": "system", "content": "Answer precisely."},
    {"role": "user", "content": "Explain the task."}
  ],
  "temperature": 0.2,
  "max_tokens": 1200
}
```

## Failover and billing safety

The Hub does not blindly retry paid generation requests. Cross-provider failover is attempted only when the caller supplies an `idempotency_key`, the attempted provider is explicitly configured to support idempotency, and the failure is a rate-limit rejection or a connection failure before request transmission. Ambiguous 5xx/read-timeout failures are not retried because the upstream may already have processed and billed the request. Gemini is not marked idempotent by this adapter.

## Operating principles

- Provider adapters isolate vendor-specific APIs from application logic.
- Selection is based on declared capability, enabled state, health and explicit priority.
- Health probes and AI adapters do not follow redirects, require HTTPS, reject local/private IP destinations, and perform DNS checks before outbound requests.
- Provider mutations and AI usage metadata are recorded without storing prompts, responses or credential values.
- No credentials are returned by API responses or logs.
- A provider is not a verified fallback until its integration and failure modes have been exercised.
- The root service token is administrator-only. Runtime projects use scoped tokens with `owner`, `operator` or `viewer` roles; provider configuration, audit reads and project/token administration remain root-only.
- Database failover is not automatic; this Hub does not replicate or move project data between providers.

## Roadmap

1. Foundation: registry, health checks, selection API, tests. (Completed)
2. Control API authentication. (Completed)
3. Durable PostgreSQL provider registry and migrations. (Completed)
4. AI provider adapters and normalized chat routing. (This increment)
5. Project tenancy, scoped tokens, roles and audit event table/read API. (Completed)
6. Managed secret-store integration and read-only infrastructure account verification. (Implemented; live credential checks pending.)
7. Provider resource-management adapters for compute, deployments, databases, storage lifecycle, queues and observability.
8. Policy engine: per-project budgets, quotas, cost/latency/region constraints, circuit breakers and fallback chains.
9. GitHub-driven project onboarding, isolated build/test workers and independent QA gates.
10. Deployment controllers, staged rollout, synthetic monitoring, rollback and operator dashboard.

See [ARCHITECTURE.md](./docs/ARCHITECTURE.md), [SECURITY.md](./docs/SECURITY.md), [OPERATIONS.md](./docs/OPERATIONS.md), and [INTEGRATION_PLAN.md](./docs/INTEGRATION_PLAN.md).


## Coding the Universal Service Hub

The Hub has a dedicated Codex CLI + Claude Code CLI workflow through Starimg. Codex is the primary writer using the OpenAI Responses API; Claude Code independently reviews and repairs the resulting diff using the Anthropic Messages API. The workflow discovers exact model IDs, verifies tool calling on both protocols, runs the agents sequentially, restricts changes to this Hub subtree and opens an isolated PR. GitHub CI validates the exact PR head. No automatic merge or production deployment is permitted. See [CODING_AGENTS.md](./docs/CODING_AGENTS.md).

## Product Factory for other projects

The separate Autonomous Product Factory workflow orchestrates work in target product repositories. Its current provider/model route is distinct from the Hub self-development workflow; do not infer that Starimg Codex/Claude configuration has migrated the target-product pipeline. See [PRODUCT_FACTORY.md](./docs/PRODUCT_FACTORY.md) for its current execution and safety contract.


## API request limits

The Rust runtime enforces a PostgreSQL-backed fixed-window rate limit per authenticated bearer token. Default: 120 requests per minute. Configure `USH_RATE_LIMIT_PER_MINUTE` between 1 and 10000. Exceeded limits return HTTP 429 and `Retry-After: 60`. This does not replace unauthenticated IP-level throttling at the edge.

Rate-limit fingerprint rows idle for 24 hours are pruned at startup and hourly. This keeps the limiter's metadata table from retaining inactive token fingerprints indefinitely.
 
## R0 Development Center candidate

The candidate introduces project-scoped task creation and idempotent request handling, local Ollama-compatible structured planning, PostgreSQL persistence for plan steps, read-after-write endpoints and explicit positive USD budget approval. It has no paid-provider fallback. See RUST_RUNTIME.md for the routes and local-model configuration.

A green CI fixture test is contract evidence only; it is not proof that a real Qwen model is installed or running. The R0 browser journey is incomplete until real local inference, an isolated bounded worker, durable artifact/result persistence, worker restart recovery and browser E2E all pass on the exact candidate SHA.

 
## Enable local task planning

Task planning is optional and local-only. The Compose file contains an Ollama sidecar behind the local-model profile; it is not started automatically, it disables Ollama cloud features with OLLAMA_NO_CLOUD=1, and it does not download model weights automatically.

    docker compose --env-file .env.local -f compose.yml --profile local-model up -d ollama
    docker compose --env-file .env.local -f compose.yml --profile local-model exec ollama ollama pull <model-id>

Set USH_LOCAL_MODEL_URL=http://ollama:11434 and USH_LOCAL_MODEL_NAME to the exact installed model ID in .env.local, then restart the Hub container. The Ollama host port is bound only to 127.0.0.1. No cloud model fallback is configured.

## R0 local worker and persisted artifacts

After creating a task, generate its plan and explicitly approve a positive USD ceiling. The separate `worker` Compose service then claims approved tasks using PostgreSQL leases. It makes local-only model calls and persists bounded text artifacts plus SHA-256 metadata. The Development Center displays attempts and offers artifact read-back.

To enable inference, start the optional local Ollama sidecar and install a model explicitly:

    docker compose --env-file .env.local -f compose.yml --profile local-model up -d ollama
    docker compose --env-file .env.local -f compose.yml --profile local-model exec ollama ollama pull <model-id>

Set `USH_LOCAL_MODEL_URL=http://ollama:11434` and `USH_LOCAL_MODEL_NAME` to that exact installed model ID in `.env.local`; restart the Hub and worker. Cloud features are disabled on the Ollama sidecar. The Compose image is pinned to Ollama 0.40.19 rather than the mutable `latest` tag. The worker joins only the internal Compose network shared with PostgreSQL and Ollama; it has no public egress, no root API token, a read-only filesystem and dropped Linux capabilities. The worker remains idle when no local model is configured.

The R0 worker does not execute shell commands or modify a project repository. It generates textual deliverables (including source-code drafts) with bounded output size and path checks; result records are persisted to PostgreSQL with SHA-256. Expired leases are abandoned and may be reclaimed by another worker; retries are bounded to three attempts. While a local model request runs, worker heartbeats renew the lease; stale failure updates and artifact commits are fenced by the unexpired lease token. The worker uses a separate `ush_worker` database login, not the API database owner and not the root API token. `scripts/dev-up.sh` creates a random `USH_WORKER_DB_PASSWORD` in `.env.local` (mode 0600); Compose provisions the role from `scripts/provision-worker-role.sql`. Its grants are limited to SELECT on task records/steps/attempts, narrowly scoped UPDATE columns on task/step/attempt state, and INSERT on attempts/artifacts; it has no DELETE or provider/audit table access.

The queue worker is currently a trusted global control-plane component and can read task payloads from every project. PostgreSQL RLS and tenant-specific worker row policies are not yet implemented. Therefore this role-level restriction is not full tenant isolation, and production use remains blocked until RLS, row-level adversarial tests and independent review are complete. Repository worktree application and execution of build/test commands remain a separate sandbox phase.

Task submission in the Development Center disables the submit button while the request is active and keeps an idempotency key in page memory across uncertain network retries. A confirmed task is reused for plan retries; the explicit “Start a new task” action clears that confirmed submission so intentionally identical tasks can still be created. A dependency-free Node regression test covers double clicks, retry after a network interruption, reusing a confirmed task, explicit duplicate creation, and artifact read-back rendering.

The CI workflow adds a separate real local-model smoke using pinned Ollama 0.40.19 and Qwen 2.5 Coder 1.5B. It pulls model weights explicitly in the ephemeral GitHub runner, verifies the real structured-plan response and the worker-generated Markdown artifact in PostgreSQL, and checks its SHA-256. This is not a user-desktop inference test and remains unverified until that exact workflow step passes.
