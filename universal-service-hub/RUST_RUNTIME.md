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

- Durable asynchronous job queue and isolated worker fleet.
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

The API accepts only HTTP loopback or the explicitly named local Ollama sidecar/host bridge on port 11434. There is no cloud-provider fallback. Missing configuration, unreachable inference or malformed model output fails closed and leaves the task as a draft. The model may only create zero-cost plan steps; this slice does not execute work or invoke any provider.

A CI-only deterministic HTTP fixture verifies the adapter contract, API authorization, PostgreSQL persistence/read-back and idempotency. It is not a real LLM. Real local-model inference, isolated worker execution, artifact/result recovery after restart and full browser E2E remain separate acceptance gates. This candidate is not the complete R0 release.

 
### Optional local Ollama sidecar

The Compose file includes an Ollama service behind the local-model profile. It is not started by default, cloud features are disabled with OLLAMA_NO_CLOUD=1, and no model is downloaded automatically. Start it alongside the Hub with:

    docker compose --env-file .env.local -f compose.yml --profile local-model up -d ollama

Then download the selected model into the local Ollama volume:

    docker compose --env-file .env.local -f compose.yml --profile local-model exec ollama ollama pull <model-id>

Set USH_LOCAL_MODEL_URL=http://ollama:11434 and USH_LOCAL_MODEL_NAME to that exact installed model ID in .env.local, then restart the Hub container. The Ollama host port is published only on 127.0.0.1. The Hub reaches the model over the private Compose network; the sidecar is configured with OLLAMA_NO_CLOUD=1 and the Hub does not call a remote/cloud Ollama endpoint. Downloading model weights remains an explicit user action and requires outbound access.
