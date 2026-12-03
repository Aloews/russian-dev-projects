# Universal Service Hub

A provider-neutral control plane for the user's applications. It is designed to discover, register, evaluate and route workloads across interchangeable infrastructure and AI providers.

## Current status

**Rust control plane implemented; production activation remains incomplete.** The production container uses an Axum/Tokio/SQLx Rust binary. It includes PostgreSQL-backed project/token management, provider registry/selection, health probes, audit, AI chat routing and read-only verification adapters for hosting, database, storage, PostgreSQL and Redis services. Provider credentials resolve through Infisical references. Private database/Redis hosts are rejected unless exact DNS names are explicitly allowlisted with `USH_ALLOWED_PRIVATE_HOSTS`. The legacy FastAPI implementation remains a compatibility/reference target. The provider checks are not live connections until credentials are added and verified. Deployment/resource mutation, object upload/download, general-purpose provider queues, cross-service budgets/quotas, production rollout and live Infisical/provider smoke tests remain outstanding.

## Security-first product roadmap

Security is the primary product requirement. The complete milestone map, threat model, data classification, controls and release gates are documented in docs/SECURITY_FIRST_ROADMAP.md, with current verified state in docs/MAP.md and control requirements in docs/SECURITY.md. Tracking: https://github.com/Aloews/russian-dev-projects/issues/40.

The Hub is not production-ready or security-certified. R0 adds PostgreSQL RLS to its task/worker data domain, but this does not establish tenant isolation across every Hub table and integration. Customer-facing identity, MFA/passkeys, encrypted OAuth vault, managed KMS key lifecycle, security operations and independent security review remain gated roadmap work.

## Provider integration matrix

See [`docs/PROVIDER_API_MATRIX.md`](docs/PROVIDER_API_MATRIX.md) for the requested hosting, backend, database, object-storage and queue provider matrix, current verification coverage and remaining resource-management work.

## Run locally

The production container runs the Rust Axum/SQLx runtime. PostgreSQL is required. With Docker Compose v2 installed:

~~~bash
cd universal-service-hub
bash scripts/dev-up.sh
~~~

This creates local-only credentials in .env.local, starts PostgreSQL 17 and the Hub, applies SQLx migrations, and checks database readiness plus authenticated API access. The API is available at http://localhost:8000. See docs/OPERATIONS.md for shutdown, direct Rust development and deployment configuration.

The Python/FastAPI files remain a compatibility/reference implementation; they are not the production container entrypoint. The R0 candidate adds a browser Development Center at GET / for project-scoped task intake, plan generation, explicit budget approval and task-ledger read-back. The project-owner token is held in page memory only and is not saved in browser storage. The page itself does not execute tasks: after approval, a separate local worker claims the task using a PostgreSQL lease and persists a bounded text artifact. The worker does not receive the root API token and does not execute shell commands or modify a project repository.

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
 
## R0 Development Center and local worker

The R0 implementation provides a bounded project-task lifecycle in the Rust runtime:

- Project-owner-only task creation, list/read, idempotency and structured planning. Root/admin tokens are deliberately denied task endpoints.
- Planning uses only the explicitly configured local Ollama-compatible endpoint and model ID. There is no paid-provider fallback.
- Tasks and ordered plan steps are persisted in PostgreSQL. Owners must explicitly approve a positive USD ceiling before a worker can claim a task.
- The worker uses expiring, fenced PostgreSQL leases, heartbeats, bounded retries and recovery after an expired lease. Output is restricted to validated text artifacts with bounded paths, content types and sizes.
- A task worker cannot run shell commands, modify repositories or worktrees, run project builds/tests, or deploy. Those are later milestones, not R0 capabilities.

### Enable local task planning

Task planning and execution are local-only. The Compose file contains an optional Ollama sidecar; it is not started automatically and it disables Ollama cloud features. Model weights are pulled only when explicitly requested:

    docker compose --env-file .env.local -f compose.yml --profile local-model up -d ollama
    docker compose --env-file .env.local -f compose.yml --profile local-model exec ollama ollama pull <model-id>

Set `USH_LOCAL_MODEL_URL=http://ollama:11434` and `USH_LOCAL_MODEL_NAME` to the exact installed model ID in `.env.local`; restart both the Hub and worker. The sidecar image is pinned to Ollama 0.40.19 and its host port is bound only to 127.0.0.1. No cloud model fallback is configured.

### Worker isolation and scope

The worker connects with a separate PostgreSQL LOGIN role that inherits the non-login `ush_worker` privilege group. Each LOGIN role is immutably bound to one project through `ush_worker_project_bindings`; RLS policies derive scope from PostgreSQL `session_user`, not a request parameter or mutable session variable. The worker cannot read artifact contents, access provider or audit tables, delete records, or execute application-schema functions. The trusted API reads persisted artifact bytes and verifies the SHA-256 digest before returning them.

The Compose development example provisions one worker identity for the project configured by `USH_WORKER_PROJECT_ID` (default: `local-dev`). It does not yet orchestrate a worker fleet for every project automatically. A separate project-specific LOGIN and worker deployment are required for each additional project. `scripts/provision-worker-role.sql` creates the shared non-login privilege group; `scripts/provision-worker-tenant-role.sql` provisions the project-specific LOGIN and binding. `scripts/dev-up.sh` stores generated local credentials in `.env.local` with mode 0600.

### Verification and release gates

The R0 CI path includes PostgreSQL isolation abuse cases with distinct LOGIN principals, forged cross-project writes, binding revocation and a permissive-policy negative control. It also runs a real local Ollama/Qwen model smoke: the model plans a task, the owner explicitly approves its budget, the isolated worker produces an artifact, the API reads the exact bytes back from PostgreSQL, and SHA-256 is checked in an authenticated Chromium journey. These tests run on ephemeral GitHub infrastructure; they are not proof of a production deployment or of inference on the owner's desktop.

**Release status:** implementation and CI/runtime acceptance are evidenced in [docs/MAP.md](docs/MAP.md). Independent human security review of the final PR diff is not recorded, so PR #118 must remain a draft. No production migration, deployment, secret rotation, paid resource provisioning or live user-data change has been performed. Customer-facing OIDC/passkeys/MFA, managed KMS and OAuth vault, full cross-service tenant isolation, backup restore drills and independent security assessment remain gated. R1 repository worktrees, arbitrary tool/shell execution, project builds/tests and deployment remain out of scope.
