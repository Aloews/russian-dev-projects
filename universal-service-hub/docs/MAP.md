# Universal Service Hub — project map

> **Security-first is the primary product constraint.** No feature or integration may weaken identity, tenant isolation, privacy, secrets handling or user control to improve convenience. The detailed, sequenced release plan is [SECURITY_FIRST_ROADMAP.md](./SECURITY_FIRST_ROADMAP.md); the security programme is tracked in [GitHub issue #40](https://github.com/Aloews/russian-dev-projects/issues/40).

## Mission

Build a secure digital-life control plane and universal service aggregator. It connects useful internet services across personal communication, social identity, banking, crypto, entertainment, telecom, operating systems, infrastructure, AI generation, health, style, sport, commerce and work. It must route workloads safely, protect personal data, measure reliability and spend, and recover from provider failures without requiring the owner to process intermediate agent output.

**Security invariant:** the Hub should not collect or retain data merely because it can. Prefer federated access and provider-side actions; store the minimum metadata needed to operate safely. Sensitive connections are opt-in, read-only by default and individually revocable.

## Product security hierarchy

1. Identity and account recovery.
2. Tenant isolation and authorization.
3. Secret/key protection and cryptography.
4. Data minimization, consent, retention and deletion.
5. Secure integration/agent execution and network egress.
6. Audit, monitoring, incident response and resilience.
7. Broad catalog coverage and convenience.

A lower item must never be delivered by bypassing a higher item.

## Operating contract

- The authoritative Reality-First Business skill lives at `.github/product-factory/skills/reality-first-business/SKILL.md` and is injected into every implementation and specialist session. Every product project map must reference this standard; agents must separate verified facts, assumptions and unknowns and never infer completion without evidence.

- The owner receives only a verified completion report or a concrete blocker requiring owner-only access or a spending decision.
- Agents and CI output are internal evidence. The coordinator evaluates failures, edits code, reruns checks and makes implementation decisions autonomously.
- Never report an action as complete without a commit, successful test/run, or live system evidence appropriate to the claim.
- Inspect current repository state before every implementation cycle.
- Each implementation increment uses an isolated branch and PR. No concurrent writers to the same branch.
- Reviewer and QA inspect the exact immutable PR head SHA.
- Do not merge a failing or unreviewed change.
- Do not deploy, provision paid infrastructure, migrate a live database or expose credentials without explicit authorization and a rollback plan.
- Never move secrets from another project into this Hub without explicit authorization.
- Never retry a billable generation request unless idempotency is explicitly supported by that provider and a request key is present.
- Do not store prompts, generated content or credentials in logs/audit events.

## Engineering planning protocol

Planning is a first-class engineering phase, not a short preamble to coding. The system deliberately spends more model capability, context and iteration budget on discovery, architecture, decomposition and acceptance design because a precise plan reduces rework, integration defects and total delivery time.

### Required phase gates

1. **Discovery and evidence inventory** — inspect the current commit, project map, architecture, runtime, data model, migrations, auth/tenant boundaries, provider registry, UI, tests, CI and deployment constraints. Record exact paths/symbols and distinguish verified facts from assumptions and unknowns.
2. **Product and system design** — convert the requested outcome into user journeys, functional/non-functional requirements, explicit non-goals, data/control flows, trust boundaries, failure states and operational constraints. Prefer existing abstractions; justify any new abstraction.
3. **Task decomposition** — create a dependency DAG of small tasks. Every task must have a stable ID, owner role, objective, exact expected modules/files, prerequisites, inputs/outputs, interface/data contracts, acceptance criteria, tests, risks and required evidence. Tasks must be independently reviewable and sized to fit one bounded implementation pass.
4. **Resource and model allocation** — reserve the strongest available reasoning model for architecture, security, ambiguity resolution and plan critique. Use a coding-specialist model for implementation and a separate strong model for adversarial review. Prefer Astra 6.1 for deep planning when its exact model ID is present in the live Starimg catalogue and it passes the Anthropic Messages tool-call probe; otherwise fall back to the strongest verified Claude model. Prefer Fable 5.2 for Codex implementation when its exact ID is present and it passes the Responses API function-call probe; otherwise use the verified Codex/GPT candidate. `STARIMG_ASTRA_MODEL`, `STARIMG_FABLE_MODEL` and `STARIMG_PLANNING_MODEL` may explicitly select exact catalogue IDs. Never claim either model was used unless the workflow log records its selected ID and successful protocol probe. Allocate more reasoning turns/time to planning than to routine code edits; preserve meaningful budget for implementation, tests, independent review and repair. Never infer capability from a model name alone: protocol probes and actual results are evidence.
5. **Execution and integration** — execute tasks in topological order, parallelizing only tasks without shared-file or data-contract conflicts. Integrate at explicit checkpoints. Re-plan when evidence invalidates an assumption; record the change and impact before continuing.
6. **Verification and closure** — map every acceptance criterion to a test or observable artifact. Track task state as `planned`, `in_progress`, `blocked` or `verified`; only use `verified` with exact commit/test/run evidence. A green unit suite does not substitute for API, database, authorization or user-journey checks.

### Mandatory task contract

Each execution plan must include: objective and user outcome; repository evidence; architecture decision and alternatives; task DAG/critical path; task IDs and role assignments; API/schema contracts; acceptance criteria; test matrix (success, malformed input, provider failure, authorization/tenant isolation, idempotency, concurrency and recovery where applicable); security and spend boundaries; effort/model allocation; stop conditions; and exact evidence required to close each task.

### Planning quality gate

Implementation must not begin until the planner has written the plan to this map and the coordinator has checked that:
- every requested outcome maps to one or more tasks;
- dependencies and integration order are explicit;
- each task has measurable acceptance criteria and tests;
- data ownership, auth and failure semantics are designed before handlers/UI are changed;
- tasks are small enough to implement and review without broad speculative scaffolding;
- model selection and effort allocation match task complexity;
- unknowns, blockers and non-goals are visible.

The planner may not claim implementation or test completion. The implementation agent must follow the plan, and the independent reviewer must challenge both plan quality and implementation coverage. This protocol applies to every future Hub run and to product projects orchestrated by the Hub.

## Current verified state

Base repository: `Aloews/russian-dev-projects`

- PR #2: foundation — merged earlier.
- PR #4: durable PostgreSQL provider registry and bounded health probes — merged earlier; CI and PostgreSQL migration smoke test passed.
- PR #5: AI adapters and normalized chat routing — merged 2026-11-13; exact final head `f8a2b7de53647aeaf3aa134868935eaf62a6536e`; GitHub Actions run #107 passed Ruff, PostgreSQL 16 migration smoke test, pytest, Docker build and container smoke test.
- PR #8: outbound destination checks and durable audit trail — merged 2026-11-13; final head `482e4f4542f8db4900024d12350cf92cb280d0d9`; GitHub Actions run #143 passed Ruff, PostgreSQL migration, pytest, Docker build and container smoke test.
- Current production deployment: none.
- Isolated Neon Free PostgreSQL project created for Hub: `wandering-haze-16638539` (`aws-eu-central-1`, PostgreSQL 17, 0.25–1 CU autoscaling). It is not yet connected to a deployed Hub service; no connection string is committed or exposed.
- Railway project creation attempt: blocked by the workspace Free-plan resource limit; no existing Sherlock or Novel Forge project was modified.
- Live provider inference: not yet verified.
- No paid cloud resources were provisioned by these changes.

## Implemented capabilities

- Rust Axum/Tokio/SQLx is the production container runtime; FastAPI remains a temporary compatibility/reference implementation.
- Rust bearer-token authentication for root administrator and scoped project tokens.
- Durable provider registry on PostgreSQL, Alembic migrations and local SQLite development.
- Provider CRUD, capability/priority selection and bounded health checks.
- OpenAI-compatible, Anthropic Messages and Gemini generateContent adapters.
- Normalized chat request/response and usage metadata.
- Environment-variable credential references; API keys are not stored in provider records.
- Conservative failover policy.
- HTTPS/local/private destination validation and DNS resolution checks before outbound requests.
- Durable audit records for provider mutations and AI inference outcomes.
- Project registry with scoped, hashed, revocable API tokens and owner/operator/viewer roles.
- Project-level capability and provider allowlists for AI inference and provider selection.
- Rust implements project/token management, provider CRUD, health probes, model discovery, selection, audit reads, AI chat routing and read-only infrastructure account verification.
- Infisical Universal Auth machine-identity login, short-lived token cache and project-scoped provider secret lookup (live verification pending).

## Infrastructure API adapter increment

Branch: `feat/ush-provider-api-adapters-final-v2`, layered on the latest observed Rust tenancy head.
- Read-only account checks: Northflank, Railway, Cloudflare, Netlify, Render, DigitalOcean, Fly.io, Supabase Management API and Neon.
- Storage management checks: Supabase Storage bucket inventory, Cloudflare R2 bucket inventory and Backblaze B2 account authorization.
- Authenticated `POST /v1/integrations/{provider_id}/verify` resolves credentials through Infisical and uses fixed HTTPS endpoints, bounded timeouts, no redirects, normalized responses and redacted audit events.
- These checks do not provision hosting resources or perform object upload/download. S3-compatible SigV4 bucket verification now covers AWS S3, Cloudflare R2, Supabase Storage S3 protocol and Backblaze B2. Object upload/download remains outstanding. PostgreSQL and Redis probes are read-only: TLS-enforced SELECT 1 and rediss:// PING; they do not manage schema, replication, queues or locks.
- PR and exact-SHA CI validation are required before merge.

## Work in progress

- PR #21: provider-neutral Universal Service Hub + Railway-independent Product Factory, branch `feat/ush-autonomous-product-factory`, draft and not merged.
- Product Factory now runs without Starimg/Fable. OpenRouter Claude Sonnet 4.5 is the primary implementation and verification-repair model after a live Anthropic tool-call probe; local Qwen2.5-Coder 3B is the fallback.
- GitHub Actions uses isolated agent, verification, repair and publication jobs. Only a candidate that passes the configured verification gates can be published as a PR. No automatic merge or production deployment.
- The Qwen editor now supplies bounded existing-file context on a rejected new-file edit, rejects symlink path escapes, and has regression coverage for both cases.
- The workflow prevents new runs from cancelling an active product build and allows 25 minutes for each local Qwen pass.
- Latest control-plane head: `d3f24c9e6931211044462feb175ca9b21cf61bf1`. Control-plane CI run #832 is in progress; Qwen safety tests, workflow/actionlint validation, composite action metadata and Rust format have passed so far.
- Product Factory output is not yet evidenced: no candidate artifact, isolated verification report or AUREL delivery PR has been confirmed. Do not mark the factory operational until these artifacts exist.
- PR #20 is superseded by PR #21 and must not be merged independently.

Remaining platform work after the first verified product delivery:
- Provider-specific resource management (provision/deploy/scale/logs/rollback) behind explicit approval and dry-run plans.
- Durable asynchronous jobs, queue adapters, retry/dead-letter policies and idempotent task execution.
- Per-project/provider budgets, spend ceilings, quotas, usage metering and kill switches.
- GitHub App installation and project onboarding automation.
- Production hosting, managed PostgreSQL, Infisical machine identity, backups, alerts and rollback rehearsal.

## Owner-selected provider pool

Preferred infrastructure categories recorded in `docs/INTEGRATION_PLAN.md`:
- Hosting/frontend: Northflank, Cloudflare, Netlify, Render.
- Backend/API/workers: Northflank, Railway, Fly.io, DigitalOcean.
- Databases: Supabase, Neon, self-managed PostgreSQL.
- Object storage: Supabase Storage, Cloudflare R2, S3, Backblaze B2.
- Queues/background work: Railway Redis, Northflank Redis, with Redis-compatible alternatives.

Current ChatGPT-connected management integrations available to the agent: GitHub, Railway, Supabase and Vercel. Direct connector tools for Northflank, Cloudflare, Netlify, Render, Fly.io, DigitalOcean, Neon and Backblaze are not available in this workspace at present. These vendors are included in the Hub's provider catalog and require their own API credentials/adapter implementation for direct account management.

GitHub OAuth sign-in to a hosting vendor is not equivalent to granting the Hub that vendor's management API access. Repository linking can enable GitHub-triggered deploys; direct service creation, configuration, database/storage administration and rollback require separately scoped vendor API credentials. Never mark a vendor connected until a live API identity check succeeds.

## Production readiness gates

1. Security: token expiry and fine-grained scopes, SSO/per-user identity, audit retention/access, rate limits, egress firewall, managed secret storage, dependency/image scanning.
2. Persistence: managed PostgreSQL, backups, restore rehearsal, migration/rollback runbook.
3. Provider reliability: live protocol verification for each vendor, provider-specific limits, health probes, circuit breakers, quota and spend controls.
4. Routing: compute/storage/database/queue/observability adapters, deterministic policies, safe fallback semantics.
5. Operations: metrics, traces, alerts, synthetic checks, deployment health, staged rollout and rollback.
6. Project onboarding: per-project service identity, adapter configuration, secret references and verified test suite.
7. Deployment: dedicated isolated hosting environment, TLS, domain, network egress restrictions, secrets and live smoke tests.

## Acceptance criteria for a production release

- All required CI checks pass on the exact release commit.
- Migration is applied and verified against PostgreSQL.
- Container starts and readiness succeeds in a clean environment.
- Authenticated routes reject missing/invalid credentials.
- No secret values, prompts or generated content appear in API output, logs or audit data.
- Outbound network policy blocks loopback, private, link-local and cloud metadata destinations.
- Provider contract tests and at least one explicitly authorized live smoke test per configured adapter pass.
- Backup/restore and rollback procedures are tested.
- Budget limits and alerting are active before paid services are enabled.
- No existing project production database or service is modified by Hub onboarding without an isolated, reviewed change.


## Autonomous Product Factory increment

Branch: `feat/ush-autonomous-product-factory`, PR #21 (draft, base `main`).
- Railway Cloud Agent Tasks are not used for agent orchestration. Product Factory runs on GitHub Actions; Railway remains an optional hosting-provider adapter.
- Workflow: `.github/workflows/product-factory.yml`. Supports workflow dispatch, feature-branch bootstrap push and owner-only `/factory run`. Private target repositories are supported with a scoped `PRODUCT_FACTORY_GITHUB_TOKEN`.
- Primary implementation and repair route: Anthropic-compatible Claude Sonnet 4.5 through OpenRouter. The workflow probes tool-call compatibility before primary invocation.
- Fallback route: local Qwen2.5-Coder 3B through Ollama on an isolated GitHub-hosted runner. Qwen can create the initial candidate and repair from verification evidence if OpenRouter is unavailable or fails.
- Starimg and Fable are disabled. `STARIMG_API_KEY` is not required or called by this workflow.
- Specialist profiles cover architecture, security, product and independent review. The model gets bounded file tools only; no shell, network, credential, Git push, GitHub API, deployment or production-data tools.
- Verification, repair and publication run in separate jobs. Verification receives neither model-provider keys nor a target-repository write token.
- Up to two repair cycles use the actual failed verification report. Publication rechecks target and base branch SHAs before creating/updating a PR. No target PR is auto-merged or deployed.
- Required Actions secret: target-scoped `PRODUCT_FACTORY_GITHUB_TOKEN` with Contents read/write and Pull requests read/write. `OPENROUTER_API_KEY` is optional: if absent or incompatible, the workflow attempts Qwen.
- The first acceptance target is `Aloews/full`, working branch `factory/elite-estate-rc3`, base `foundation/luxury-estate-platform`.
- AUREL is not production-ready until real identity/JWT verification, public enquiry abuse controls and PII retention, licensed inventory/partners, jurisdiction review, staging E2E and rollback gates pass.
- No merge of the target product PR, production deployment, paid hosting provisioning, billing change, DNS change or production-data mutation is permitted by this workflow.

## Mandatory end-to-end product delivery contract

This is the primary operating objective of the Universal Service Hub and Product Factory. The factory exists to deliver working products, not merely connect providers, configure agents, generate plans, open PRs or produce status reports.

**Required lifecycle — every product request must pass all six stages in order:**

1. **Receive and normalize the task**
   - Capture the user's goal, intended users, problem, constraints and expected outcome.
   - Resolve routine product, architecture, stack, provider and implementation decisions autonomously.
   - Ask the owner only for genuinely owner-exclusive decisions: legal identity/authorization, credentials that cannot be accessed through approved integrations, irreversible production actions, or a material spending approval.
   - Convert the request into a product brief, explicit scope, non-goals, acceptance criteria and a testable definition of done.

2. **Design the product**
   - Inspect the target repository, existing services, project map, connected integrations, current deployment and constraints before changing anything.
   - Produce the smallest coherent product architecture and implementation plan that can satisfy the user outcome.
   - Select the stack and infrastructure from verified, interchangeable providers. Check actual account access, limits, pricing and regional constraints; a catalog entry or configured secret is not proof of a working integration.
   - Design data model, authentication/authorization, privacy, security, observability, failure handling and migration/rollback before implementation where relevant.
   - Record decisions and acceptance criteria in the target project's map. Do not ask the owner to approve ordinary engineering choices.

3. **Implement the product**
   - Build the actual user-facing product and required backend, data, integrations and operational paths—not only scaffolding, placeholder screens, mock data, agent configuration or documentation.
   - Use specialist agents for bounded work; keep one authoritative writer per branch. Escalate difficult or repeated failures to the OpenRouter primary model and independent reviewers.
   - Use real provider integrations in the implementation. Mocks are permitted for isolated unit tests only and must never be presented as evidence of live integration.
   - Commit coherent increments to an isolated branch. Preserve existing production data and services.

4. **Build and launch an executable candidate**
   - Install dependencies, compile/build all required components, apply migrations to an isolated test/staging database and start the complete application in a clean environment.
   - Create and configure the required preview/staging resources using already authorized integrations. Prefer free/low-cost alternatives where fit and verified limits allow.
   - Resolve build, startup, configuration, secrets, networking and migration failures autonomously.
   - A PR, successful compilation, generated source files or a green lint job alone is not a launched product.

5. **Verify the running product**
   - Test the actual running candidate by URL/API, not only source inspection.
   - Run unit, integration, migration, API contract, browser/E2E, authentication/authorization, security and regression checks appropriate to the product.
   - Exercise the critical user journey from entry point through the core value-producing action to persisted/retrievable result.
   - Verify real external dependencies with authorized live smoke tests; record which providers/models were actually exercised and which remain unverified.
   - Check logs, readiness/health, error paths, privacy/secret leakage, performance basics and rollback/recovery.
   - Review the exact immutable candidate commit and test evidence independently. If any required gate fails, fix and rerun; do not relabel a failure as a warning or bypass required tests.

6. **Hand over a usable product**
   - Deliver a working preview/staging URL or other directly runnable artifact, the exact source repository and commit/PR, and the verified core user journey.
   - Supply only the minimum operating instructions the owner needs: how to open/use it, test access where safely provisioned, known limitations, operational status and how to report an issue.
   - State precisely what is live, what is staging, what is verified, what is not verified and any remaining owner-only blocker.
   - Do not claim "ready", "complete", "deployed" or "working" without direct evidence from the running candidate.
   - The handover is incomplete if the only deliverables are a PR, code diff, design, plan, CI result, agent report or list of configured services.

### Definition of done — product-level, not agent-level

A product is complete for handover only when all applicable conditions below are evidenced on the same candidate revision:

- [ ] The original user task is mapped to a concrete product brief and measurable acceptance criteria.
- [ ] The core product experience is implemented; no critical flow is a placeholder or mock.
- [ ] Required backend, database, authentication and external integrations are configured and actually connected.
- [ ] A clean build succeeds and the application starts in an isolated preview/staging environment.
- [ ] A reachable URL or directly runnable deliverable is provided.
- [ ] The critical end-to-end user journey succeeds against the running application and persists/returns real data as intended.
- [ ] Required automated tests, browser E2E and security checks pass on the exact candidate SHA.
- [ ] Independent QA/review examines the exact candidate diff and runtime evidence.
- [ ] Secrets, personal data and production data are protected; no credentials appear in source, logs or handover.
- [ ] Known limitations, operational dependencies and recovery/rollback steps are recorded.
- [ ] The owner receives the product URL/artifact, source/PR reference, verification summary and minimal usage instructions.

If a product has no applicable authentication, persistence, payment or external integration, explicitly mark that criterion "not applicable" with a reason; never silently skip it.

### Autonomous recovery and escalation

- A failed stage returns the task to the responsible agent with the exact error, logs and failed acceptance criterion. The coordinator must diagnose, change the implementation and rerun the failed stage plus impacted regression checks.
- Do not rerun unchanged failing jobs indefinitely. After two unsuccessful attempts with the same failure signature, change the approach/provider/model or isolate a minimal reproduction and route the exact failure evidence to OpenRouter Sonnet or the Qwen fallback.
- If OpenRouter fails, capture sanitized provider request/response metadata and tool-call protocol errors, then use the bounded Qwen fallback. Never claim model compatibility from secret presence or HTTP reachability alone.
- Use Qwen 2.5 Coder 3B for bounded specialist analysis and structured edits; validate every edit and test the resulting code. OpenRouter Sonnet owns primary implementation and evidence-based repair. Independent architecture, security and product reviewers challenge behavior; their roles are not proof of successful execution.
- Preserve artifacts for each run: task brief, decision record, candidate commit, diff, build output, test results, live smoke-test evidence, provider/model identity (without secrets), runtime URL and handover record.
- Report to the owner only a verified handover or a specific owner-exclusive blocker. Agent chatter, intermediate decisions and routine failure details stay inside the factory and project artifacts.

### Safety and release boundary

- Autonomous implementation, isolated builds, tests and preview/staging deployment are expected within already authorized accounts and budgets.
- Production deployment, paid resource creation beyond an explicitly approved budget, DNS/domain changes, billing changes, irreversible migrations and production-data mutation remain gated by explicit owner authorization and a rollback plan.
- Never reuse credentials or production data from Sherlock Scholes, Novel Forge or another project. Use project-scoped identities and secrets.
- The factory must prefer delivering a verified working preview over leaving the task as an untested PR, while preserving the production safety boundary.


## Current verified state — 2026-11-14

### Product Factory control plane
- Latest workflow code commit: `5bf142c7d5710b9b94a1a9aa6cfc0cd56650dc34`.
- CI run #832 for the workflow code commit is in progress. Verified successful steps on this exact head: Qwen Python syntax, Qwen safety regression tests, Product Factory workflow/actionlint validation, composite action metadata and Rust formatting. Rust lint and the remaining suite have not yet completed.
- The workflow source contains no Starimg API probe, Fable/Opus model ID, or `STARIMG_API_KEY` dependency. OpenRouter Sonnet 4.5 is the primary; Qwen is the fallback.
- A complete Product Factory run, candidate artifact, verification report and target product PR have not yet been confirmed. Do not claim delivery.

### AUREL staging prerequisites
- Neon project `aurel-production` (`quiet-band-32908169`) exists in `aws-eu-central-1`; default branch `main` (`br-dry-lake-b91cdjc5`) and database `aurel` are ready.
- Neon Managed Better Auth is active with mandatory email OTP and the organization plugin. The auth base URL and JWKS endpoint are configured for staging.
- `aurel_app` login was verified against database `aurel`. It is neither SUPERUSER nor BYPASSRLS. RLS is enabled and forced on `organizations`, `properties`, `property_evidence`, `property_audit_events` and `property_enquiries`. The app role has no DELETE grants on these tables.
- A pooled TLS-required Neon connection string for `aurel_app` and a separately generated 48-byte cookie-signing secret were stored as sensitive Vercel environment variables `DATABASE_URL` and `NEON_AUTH_COOKIE_SECRET` for Preview/Development only. No secret values are committed or displayed.
- Vercel project `aurel-private-property` has a successful preview deployment for AUREL branch commit `d977c1438a4418ee16572fc75f11898ed4340e2d`. This proves the preview build completed, not that database-backed user journeys work. SSO protection remains enabled.
- AUREL Rust CI run `43607323635` for that commit completed successfully, including the production container build.
- AUREL target branch: `foundation/luxury-estate-platform`. Product Factory must create its working branch from the latest base SHA and refuse publication if the base moves during the run.

### Remaining AUREL release gates
- Implement Next.js route handlers and connect them to the real Neon database.
- Verify Neon Auth JWTs through JWKS and enforce tenant isolation at the API boundary.
- Add public enquiry rate limiting, abuse controls, email verification and a retention policy.
- Run authenticated staging E2E from sign-up through property submission, independent review, public listing and enquiry persistence.
- Confirm lawful property supply, partner agreements and jurisdiction-specific legal review.
- Rehearse rollback. Production deployment remains blocked until all release gates pass.


### Execution request — 2026-11-14
- Owner requested completion of the first usable product, AUREL Elite Estate, without Fable.
- Trigger the Product Factory on this feature-branch push using the configured OpenRouter Sonnet 4.5 primary and Qwen fallback.
- Deliver a running Vercel Preview backed by the provisioned Neon staging database, with the complete authenticated property submission → independent review → public verified listing → enquiry journey and evidence from browser/API tests.
- Do not merge or deploy production. Update this section only with immutable run IDs, candidate SHA, actual preview URL and verified journey results; do not infer that a push or comment means the factory completed.


## Universal Hub coding-agent workflow

- Added dedicated workflow: .github/workflows/universal-hub-codex-claude.yml.
- Codex CLI is the primary writer through Starimg OpenAI Responses API; Claude Code CLI is the sequential independent reviewer and repair writer through Starimg Anthropic Messages API.
- The workflow discovers model IDs from the live Starimg catalogue and requires successful function/tool-call probes for both protocols before either coding agent runs.
- The two agents work sequentially on an isolated GitHub-hosted runner and are restricted to the universal-service-hub/ subtree. The GitHub write token is only exposed in the later publication step.
- The workflow opens a candidate PR; it does not merge, deploy, provision paid infrastructure, mutate production data or rotate credentials.
- The workflow is configured in this branch but has not yet been run against the live Starimg account. Model compatibility, billing availability and candidate quality remain unverified until the first run completes.
- CI now actionlints the new workflow file when it changes.


## Resumable execution and balanced media workloads

The phased implementation roadmap, task decomposition contract, interruption recovery protocol, fair model scheduling and image-generation workstream are specified in [docs/EXECUTION_PLAN.md](./EXECUTION_PLAN.md). This is planned work, not implemented functionality. Prioritize the first A1–A2 persistence slice, then outbox/leases/checkpoints before enabling long-running or billable media jobs. Do not mark service-stop recovery or image-model balancing operational until their failure-injection and live provider tests pass.


## Security-first implementation map — authoritative sequence

The step-by-step implementation and release plan lives in [docs/SECURITY_FIRST_ROADMAP.md](./SECURITY_FIRST_ROADMAP.md). Do not reorder milestones merely to expand the catalog faster.

| Milestone | Scope | Release gate |
|---|---|---|
| S0 | Asset/data inventory, data classification, threat model, trust boundaries, security invariants | Threat model reviewed; risks mapped to tests |
| S1 | User identity, passkeys/MFA, secure sessions, RBAC/scopes, rate limits, break-glass admin | Browser never uses root token; session/revocation tests pass |
| S2 | Tenant-aware persistence, PostgreSQL RLS, artifact/object isolation, privacy domains | Cross-tenant negative tests pass for every data path |
| S3 | OAuth vault, envelope encryption/KMS, key rotation, TLS and browser security headers | Tokens encrypted, scoped, revocable; key lifecycle tested |
| S4 | Official integrations, egress policy, agent/tool sandbox, consent, idempotency | SSRF/prompt-injection/tool-abuse and sensitive-action tests pass |
| S5 | Audit, monitoring, SBOM, scans, backups, restore, incident response | Security operations and recovery drills pass |
| S6 | Universal catalog and personal dashboard across digital-life categories | Every service has truthful capability, scope and privacy metadata |
| S7 | Independent security verification and controlled release | Exact-SHA CI, independent review, staging E2E, rollback and authorization |

### Current security baseline — verified from main before this roadmap

- Rust Axum/Tokio/SQLx runtime with root bearer token and project-scoped hashed tokens.
- Project roles are owner/operator/viewer; project capability/provider allowlists are enforced on current execution paths.
- Project tokens are revocable, but the current model does not yet provide per-user customer identity, MFA/passkeys, fine-grained per-operation grants or tenant-scoped audit views.
- Infisical machine identity is supported for provider credentials; live production identity verification remains outstanding.
- Request body size is bounded; outbound URL/IP checks exist, but production egress firewall and DNS-rebinding controls remain required.
- Existing audit records omit AI prompts/responses, but tamper-evident storage, tenant views, retention and deletion controls remain outstanding.
- No production deployment is verified. This is not yet a security-certified or production-ready customer platform.

### Mandatory execution rules

- Update this map and the security roadmap in the same PR as material security changes.
- Every milestone records status as NOT STARTED, IN PROGRESS, BLOCKED or VERIFIED; VERIFIED requires exact commit SHA, CI run URL, named test commands and results.
- One writer per branch; independent security reviewer and QA inspect the exact immutable PR head.
- No production deployment, paid resource creation, production-data migration or credential rotation without explicit authorization and rollback.
- A passing unit test does not prove a live provider, identity system or deployment is secure. State the evidence boundary.
- Stop catalog expansion if a new integration lacks a data classification, scope map, retention policy, revoke path and threat review.


## Cross-device product and public accountability objectives

Top-level initiative: [issue #45](https://github.com/Aloews/russian-dev-projects/issues/45).
- Cross-device clients: [issue #44](https://github.com/Aloews/russian-dev-projects/issues/44).
- Public evidence-backed development portal: [issue #43](https://github.com/Aloews/russian-dev-projects/issues/43).
- Security programme: [issue #40](https://github.com/Aloews/russian-dev-projects/issues/40).

These are open implementation objectives, not completed features. No public development portal or native mobile/desktop clients are currently evidenced by this roadmap PR.

## Evidence review — 2026-11-15

- Security roadmap and security baseline are documentation requirements; they do not implement S0–S7 controls.
- Source inspection was limited to the current main-branch Rust entry point and repository files. Source presence is not runtime or penetration-test evidence.
- CI evidence must be checked against the live PR head at review time. Earlier runs targeted superseded commits and were pending with no completed job evidence; none of them is a passing verification. Do not copy historical run IDs or SHAs forward as current proof.
- Overall security programme status remains **NOT STARTED as a complete programme**. No claim of security certification, production readiness, public portal availability or cross-platform app availability is made.


## Security implementation — first runtime increment

### S1 API credential abuse control
- **Status:** IN PROGRESS.
- **Implementation:** PostgreSQL-backed fixed-window rate limiting for authenticated root and project bearer tokens; default 120 requests/minute, configurable from 1–10000.
- **Response contract:** HTTP 429, stable `rate_limit_exceeded` error code and `Retry-After: 60`.
- **Storage:** SHA-256 token fingerprints only; no raw bearer tokens are persisted. Rows idle for 24 hours are pruned at startup and hourly.
- **Proof required:** exact-head Rust CI, migration execution, container smoke test with 100 allowed requests followed by a 101st rejected request, and header/body assertions.
- **Known limits:** unauthenticated IP throttling, identity/login/recovery controls and operational alerting are not included in this increment.
- **No production deployment or migration has been performed.**

## Adaptive agent and model escalation — outcome first

The objective is delivery of the intended, usable product. An agent, model, provider, workflow or successful CI run is an execution mechanism—not the product outcome and not a reason to wait indefinitely. The coordinator owns progress and must change the execution strategy when evidence shows that the current executor is too slow, stuck or under-capable.

### Progress measurement and escalation triggers

- Before each substantial task, record its acceptance criteria, expected duration, hard timeout, current executor/model/provider and the next verifiable checkpoint.
- For tasks expected to take more than 20 minutes, inspect progress at least every 10 minutes. Progress means a reviewable artifact or measurable engineering result: a scoped diff, a passing targeted test, a reproduced/fixed defect, a validated API contract or a completed build stage. Token activity, status messages and generated plans alone do not count.
- Escalate when either (a) two consecutive checkpoints show no meaningful, verifiable progress, or (b) elapsed time exceeds 1.5 times the task estimate without meeting its checkpoint. If no estimate was recorded, treat 20 minutes without a verifiable artifact as a stall.
- Escalate immediately after the same material failure signature occurs twice, or when the current model cannot reliably use the required tools/context, repeatedly misunderstands acceptance criteria, or produces changes that fail the same targeted checks.
- A long-running task is not automatically a stalled task: retain the current executor when it is producing measurable progress and remains within its agreed time budget. Do not interrupt an active run merely to rotate models.

### Executor/model selection

- Select the executor by task difficulty and demonstrated capability, not by habit, cheapest-token preference or agent brand. For complex architecture, security-sensitive changes, multi-file implementation, difficult debugging and repeated failed attempts, move to a more capable coding model/agent.
- Before switching, inspect the live provider/model catalogue and verify the candidate model's actual availability, tool-call protocol, context capacity and task compatibility. A model name, marketing tier, configured secret or successful HTTP response alone is not proof of capability.
- Prefer the strongest verified compatible model available within the already authorized spend ceiling. Compare expected completion quality and latency against cost; do not silently exceed a budget or introduce a new paid provider. If no authorized budget covers the required escalation, stop only at that spending boundary and request the specific approval.
- When possible, first escalate within the currently authorized provider to avoid unnecessary integration changes. Switch provider only when its API contract, credentials, privacy boundary, data handling and cost are verified and authorized. Never silently change providers for a billable generation or external action.
- Use a stronger model for implementation or repair when the task requires it; retain a separate independent reviewer/QA role. A reviewer must inspect the actual diff and evidence, not simply endorse the previous agent.

### Safe handoff and continuity

- Before replacing an executor, checkpoint its current workspace/diff, exact base and candidate SHAs, task brief, acceptance criteria, failing command and sanitized logs, completed tests, unresolved decisions and remaining work.
- Stop or suspend the previous writer before enabling the replacement. Never allow two agents to write to the same branch/worktree concurrently.
- Give the replacement the original product goal and acceptance criteria plus the checkpoint—not merely the previous agent's summary. Require it to inspect the actual repository state before editing.
- Preserve useful work. Do not discard a partial implementation just because the executor is being changed; retain, test and repair it unless evidence shows it is unsafe or incompatible.
- After handoff, rerun the failed targeted check first, then all impacted regression, security, integration and end-to-end checks on the resulting exact candidate SHA.

### Product-outcome priority and stop conditions

- Optimize for the user's intended product outcome: a coherent, usable, secure product with its critical journey working and persisted results—not for agent completion, number of agents, number of PRs, code volume, generated documentation or green lint alone.
- Prefer a narrow, fully working vertical slice over broad incomplete scaffolding. Re-plan scope when necessary, but preserve the user's core intended outcome and disclose any deferred capability in the project map.
- Do not mark a task complete because an agent timed out, changed models, opened a PR or reported success. Completion requires the product-level definition of done above and direct evidence from the running candidate.
- If no compatible executor can make measurable progress within the authorized budget, record the concrete technical or authorization blocker and the evidence needed to resume. Do not loop indefinitely or manufacture progress.



## Cross-project agent governance and product lifecycle — 2026-11-16

**Status: VERIFIED IN MAIN.** Shared standards were merged in PR #57 (merge commit `4232690152ce8e6551ecf10599532918ec51678b`); exact-PR CI and post-merge main CI both passed.

- Repository-wide agent contract: `/AGENTS.md`.
- GitHub automation and credential boundaries: `.github/AGENTS.md`.
- Product Factory orchestration contract: `.github/product-factory/AGENTS.md`.
- Reusable target-product instruction template: `.github/product-factory/templates/AGENTS.md`.
- Product development lifecycle and stage gates: `.github/product-factory/PRODUCT_DEVELOPMENT_LIFECYCLE.md`.
- CI structural validation: `.github/scripts/validate_agent_docs.py`; the CI workflow checks required sections and verifies that the shared contract/template are injected into hosted and local agent runtimes.
- Universal Service Hub local agent contract: `universal-service-hub/AGENTS.md`.
- Product Factory runtime description: this map's [Product Factory architecture](./PRODUCT_FACTORY.md).

The intended hierarchy is repository-wide policy → automation-specific policy → Product Factory policy → target product's generated local `AGENTS.md` → more specific nested instructions. Local instructions may add constraints but may not weaken parent security, privacy, evidence or release rules.

### API and knowledge management

- OpenAPI is the machine-readable source contract for implemented HTTP APIs; Swagger UI and generated clients must derive from the same specification.
- Do not publish specifications for routes or behavior that do not exist.
- GitHub project documentation remains canonical for this repository. Confluence is not currently configured as a synchronized source of truth.
- Product repositories should keep project maps, ADRs, API specifications, runbooks and local agent instructions version-controlled and linked from their map.

### Provider routing correction

- PR #56 was merged as `b0157e6bbdec6f64a2c2c24e11e70969e1aeb1aa`.
- CI runs `43838620761` and `43838636167` both passed on exact PR head `25255dc3cc8ff875eebbc14efa89501852bac2d4`.
- The change separates Codex/OpenAI Responses from Claude Code/Anthropic Messages, fixes bounded retry handling and retains bounded, redacted upstream error diagnostics.
- **Live Starimg compatibility has not yet been re-proven after the fix.** The successful CI runs are not evidence that both live provider tool-call probes now pass.


## Runtime bootstrap — local launch path

- **Status:** implementation candidate on `feat/ush-local-runtime-bootstrap`; not yet merged or claimed operational.
- Production binary: Rust Axum/SQLx in `universal-service-hub/Dockerfile`; PostgreSQL 17 is mandatory; SQLx migrations run at process startup. Python/FastAPI is reference/compatibility only.
- Added a Docker Compose stack, a one-command local startup script that creates strong local-only credentials, waits for database readiness and tests authenticated API access, and a safe stop script that retains the local database volume.
- Added an exact-CI-head Compose startup smoke test in addition to the existing extensive Docker RBAC/rate-limit smoke test.
- **API-only:** the current product has no browser management UI; only health/readiness endpoints are directly viewable in a browser, and administrative workflows use the authenticated HTTP API.
- **Not a public deployment:** no persistent host is currently provisioned. The existing Railway projects contain other product services and were not modified. The Hub's Neon Free project exists but is not connected to a deployed runtime. No paid resource was created.
- Acceptance: exact-head GitHub CI passes; Compose starts Rust against PostgreSQL 17; migrations complete; /healthz and /readyz return success; unauthenticated API returns 401; authenticated provider-list endpoint returns success. Public deployment is a separate gate requiring an isolated host and configured production secrets.

## Anti-false-completion control — mandatory (2026-11-21)

**Problem addressed:** agent narratives and code-only checks have repeatedly been treated as delivered outcomes even when the product journey is absent, runtime is unavailable, or no result was produced. This is a release-integrity defect, not a wording preference.

### Non-negotiable result states

Every task, child task, parent job, PR and handover must use one of these states:

- PLANNED: no implementation evidence.
- IN_PROGRESS: changes exist; acceptance not met.
- BLOCKED: a specific external/owner-only dependency prevents progress; include exact blocker and evidence.
- FAILED: a required check or acceptance criterion failed.
- NOT_VERIFIED: evidence is absent, stale, ambiguous, on another SHA, or insufficient for the claim.
- CODE_VERIFIED: exact candidate SHA passed listed code-level checks; no product/runtime claim.
- INTEGRATION_VERIFIED: API/database/provider integration and persistence checks passed on exact SHA; no full user-journey claim unless E2E also passed.
- USER_JOURNEY_VERIFIED: the critical user journey passed against a running candidate and persisted data was read back.
- PRODUCTION_VERIFIED: the exact candidate is deployed to production and the production journey/health checks passed.

No agent may promote a state by assertion. The coordinator computes the parent state from child evidence. Missing evidence always downgrades, never upgrades.

### Evidence ledger and claim validation

For each acceptance criterion, persist:
1. stable task/criterion ID and expected user-visible outcome;
2. repository, branch and immutable candidate SHA;
3. changed paths and inspected diff;
4. exact command or live action performed;
5. raw test/run artifact reference, exit status and timestamp;
6. runtime URL/environment and deployed commit when applicable;
7. database/provider evidence and read-after-write result when applicable;
8. independent reviewer disposition;
9. limitations and failed/unrun checks.

The final report is generated from this ledger, not copied from agent prose. Every sentence containing implemented, fixed, passed, working, deployed, complete, production or an equivalent claim must resolve to one or more evidence IDs and the correct result level. If it cannot, the sentence is rejected or rewritten as an unverified claim.

### Anti-deception and anti-shortcut rules

- Treat every model/agent completion summary as an untrusted claim, including summaries from the primary writer, fallback writer, specialist reviewer and coordinator.
- Inspect the actual diff and changed files. A claim that code was written requires a diff; a claim that a test passed requires a real exit code and retained output; a claim that a feature works requires a running user journey.
- No-op patches, comment-only changes, renaming, generated plans, placeholder screens, mocks, TODOs and documentation-only changes cannot satisfy a product implementation criterion unless that exact artifact was requested.
- A test suite that discovers zero relevant tests, skips a required test, or runs against mocks cannot satisfy the corresponding acceptance criterion.
- A green generic build is only CODE_VERIFIED. CI success must never be labelled product delivery or user-journey completion.
- A successful deployment API response is only a deployment-created event. Require terminal READY/healthy state, deployed SHA match, route smoke test and actual critical journey before PRODUCTION_VERIFIED.
- A queued/running/timed-out/cancelled workflow is not a pass. A missing log/artifact is not a pass.
- If an agent claims completion but required evidence is missing, record a FALSE COMPLETION ATTEMPT, set the task to NOT_VERIFIED, reject publication/handover, and assign the exact missing criterion back to implementation.
- The coordinator must not conceal a failed agent attempt by reporting only a later green unrelated workflow. All checks must refer to the same candidate SHA.
- Do not mark blocked merely because an agent failed. Continue independent work and repair the implementation.
- After two attempts with no measurable acceptance progress, change the task decomposition, model/provider, context or verification strategy. Do not repeat unchanged prompts.

### Publication and release semantics

- Product Factory PRs are **code candidates**, not delivered products. Their title/body must say exactly which checks passed and explicitly list runtime/user-journey checks not performed.
- A code-only verification result may publish a PR for review but cannot trigger a product-complete status or user handover.
- Product completion requires the product-level Definition of Done in this map, on one exact candidate revision.
- Production release remains separately approval-gated. Never infer authorization from a green workflow or agent statement.

### Mandatory adversarial regression tests

The verification system must reject each of these synthetic agent outputs:
1. "Implemented" with no changed files.
2. "All tests passed" when test command was not executed.
3. Test command exits 0 but discovers zero tests for a required criterion.
4. Unit tests pass while the required API route does not exist.
5. API returns success but the database write is absent on read-back.
6. UI displays static/mock data while the live API is unavailable.
7. Deployment is BUILDING/ERROR or points to a different SHA.
8. Candidate SHA changes after tests but before publication.
9. Parent agent says complete while one required child is failed/missing.
10. A retry returns no artifact or repeats a billable operation with ambiguous provider acceptance.

**Acceptance:** the workflow must fail closed for all ten cases; evidence must be machine-readable and bound to the immutable SHA. Until these regression tests run and pass, this control is a documented requirement, not an implemented enforcement mechanism.


### Anti-false-completion enforcement — executable code gate (2026-11-21)

- **Validator:** `scripts/validate_completion_evidence.py` validates the manifest against the immutable candidate SHA and actual changed-path list. It rejects empty/no-op diffs, unexecuted or non-zero checks, zero discovered tests, stale candidate SHA, missing API route/test, absent database read-after-write, mock-backed UI, unavailable API, non-READY or wrong-SHA deployment, failed/missing child evidence and ambiguous provider retries without idempotency.
- **Artifact integrity:** every check and integration claim must reference a file inside the evidence workspace and provide its SHA-256. Missing files, changed bytes, path traversal and symlinks resolving outside the workspace are rejected. Boolean values cannot masquerade as numeric exit codes or test counts.
- **Adversarial suite:** `tests/test_completion_evidence.py` now contains 28 tests covering all ten required attack classes, positive controls, tampered/missing evidence, diff mismatch, type confusion, duplicate/malformed check IDs and symlink escape. Run `44947085536` verified the earlier 21-test revision; the 28-test revision is awaiting the current CI run.
- **Exact CI evidence:** run [44947085536](https://github.com/Aloews/russian-dev-projects/actions/runs/44947085536) completed SUCCESS on `a431912e739965ef38c8deeebf441def1936d697`. All 28 reported job steps succeeded, including the adversarial suite, validator compilation, Rust fmt/Clippy/tests, Ruff, migration smoke, Python tests, Docker build, Compose startup and container smoke.
- **Product Factory integration:** the verifier now creates a SHA-bound `CODE_VERIFIED` manifest from its actual verification log. Publication downloads that evidence, deterministically recreates the tested commit, compares the resulting SHA with the verified SHA and refuses to publish on mismatch. The PR text explicitly says code candidate only and that runtime/user-journey/production remain NOT VERIFIED.
- **Live-path exercise:** Product Factory run [44948510474](https://github.com/Aloews/russian-dev-projects/actions/runs/44948510474) from control-branch SHA `9a93cba33f4e0436515eee587635a08272b576d2` ended in failure because the Qwen edit targeted a non-unique snippet in `README.md`. It did not produce a candidate PR or deployment. A subsequent run and the corrective measures are recorded below.
- **Trust boundary:** SHA-256 proves the evidence file has not changed since it was hashed; it does not prove that arbitrary external claims inside a file are truthful. Higher verification levels require independently produced runtime/API/browser/DB evidence, deployed-SHA checks and read-after-write tests. The current Product Factory publication path is CODE_VERIFIED only.
- **Trusted GitHub Actions receipt ingestion is a separate pending increment:** draft PR [#64](https://github.com/Aloews/russian-dev-projects/pull/64) contains a GitHub OIDC-verified reusable workflow, exact source-run lookup, artifact-digest receipt and immutable tenant-scoped DB record. Exact PR-head CI run [44495038607](https://github.com/Aloews/russian-dev-projects/actions/runs/44495038607) passed on `9c784feeda4afcd3cc8379f2c9528f94b0e2d284`, but PR #64 is still open/draft and is not in `main`. Its workflow trust configuration and end-to-end OIDC submission still require independent security review and live configuration before it can be treated as active evidence ingestion.
- **Status:** CODE GATE VERIFIED; end-to-end Product Factory publication and runtime evidence ingestion remain IN_PROGRESS/NOT_VERIFIED. Do not promote this to USER_JOURNEY_VERIFIED or PRODUCTION_VERIFIED from a green CI run.


### Product Factory provider and recovery hardening (2026-11-22)

- **Last live attempt:** Product Factory run [44954281024](https://github.com/Aloews/russian-dev-projects/actions/runs/44954281024) ended FAILURE. The OpenRouter diagnostic artifact recorded `OPENROUTER_API_KEY` as empty, so the Sonnet implementation step was skipped. Local Qwen fallback then rejected an edit that marked an existing file as new (`old=""`); no candidate patch, PR or deployment was produced. This is a failed execution, not a product change.
- **Qwen recovery:** existing-file conflicts now include the exact path and current file context. The agent gets up to three bounded correction attempts, is explicitly told to omit edits it cannot safely anchor, and validates the review report plus source/test scope before writing. Ambiguous replacements can use exact `before`/`old`/`after` context; a new-file edit cannot target an existing path.
- **Workspace isolation:** Qwen read/write/context paths reject symlinked parent components, symlink loops, paths resolving outside the checkout and Windows-style separator bypasses. Regression tests cover each case.
- **Provider routing:** Product Factory now probes the live Starimg model catalogue, prefers a catalogued Fable 5.2 model, and verifies an exact Anthropic Messages tool call before using Starimg as the primary implementation route. A catalogued Claude model is a fallback within Starimg only when Fable is absent. If Starimg is unavailable or its implementation fails, the workflow tries the OpenRouter route; local Qwen remains the final fallback. The probe exports only validated model/base URL values and redacted diagnostics. It does not infer provider compatibility from a model name.
- **Probe tests:** `.github/scripts/test_starimg_probe.py` covers missing credentials, HTTPS validation, live model selection, tool-call verification, bad model IDs and redaction. Qwen agent safety tests also cover contextual edits and symlink traversal.
- **Current verification:** feature-branch CI run [44956241818](https://github.com/Aloews/russian-dev-projects/actions/runs/44956241818) on `cd0c813eea23dab76a5d83432c86d5e9a7490cda` has passed Product Factory shell/Python syntax, Qwen safety tests, workflow validation and composite-action metadata; Rust/DB/Docker gates are still running. Main CI run [44956237316](https://github.com/Aloews/russian-dev-projects/actions/runs/44956237316) is pending on `7ece3ef850b8b6394ca9b695f8ac389c99d5c8bb`. Product Factory live rerun [44956241803](https://github.com/Aloews/russian-dev-projects/actions/runs/44956241803) is queued on the feature branch with the Starimg-first routing.
- **Status:** Qwen safety and workflow validation CODE_VERIFIED on the feature SHA; Starimg credential/model availability, actual candidate generation, Product Factory verification, PR publication and runtime/user-journey evidence remain NOT_VERIFIED until their corresponding run artifacts and exact SHAs are checked.


### Trusted-level gate and live provider diagnostics (2026-11-22)

- **Self-attestation is no longer sufficient for higher levels.** The public `validate()` path and CLI permit `CODE_VERIFIED` by default. `INTEGRATION_VERIFIED`, `USER_JOURNEY_VERIFIED` and `PRODUCTION_VERIFIED` are rejected unless a caller independently verified a signed GitHub Actions OIDC receipt outside the manifest. No CLI flag or manifest boolean can assert that trust. Structural checks for those levels remain covered separately by unit tests.
- **Product Factory evidence action defect found and fixed:** the action passed `$RUNNER_TEMP/changed-paths.txt` to the validator but did not create the file. It now writes the exact Git diff paths before validation, rejects newline-ambiguous paths, captures evidence-gate output, appends failures to `verification.log` for repair agents, and uploads the evidence-gate log. Main fix commit: `58a620469d6dd2af0868797b4a78e4cd3f3f0ddc`; diagnostic preservation: `87e5f9dd28760a671e1d9b97f46aaa1113e5345e`. These fixes still require the next full Product Factory verification run.
- **Starimg provider result:** run [44955827385](https://github.com/Aloews/russian-dev-projects/actions/runs/44955827385) produced a redacted diagnostic with HTTP 402 at model-catalogue discovery. The tool-call inference was not sent in that run. OpenRouter's separate diagnostic reported an empty `OPENROUTER_API_KEY`. Neither route is currently verified as usable.
- **Starimg probe adjustment:** if an explicit `STARIMG_FABLE_MODEL` or `STARIMG_CLAUDE_MODEL` repository variable is configured, the new probe now sends the bounded Anthropic Messages tool-call check directly to that exact model rather than requiring `/v1/models` to be accessible first. HTTP 402 from the actual Messages request remains a hard failure. The probe never logs the API key or raw provider response.
- **Regression inventory:** 32 completion-evidence tests, 14 test-log parser tests, 16 Qwen workspace/recovery tests and 9 Starimg probe tests (71 total). Latest main/feature CI runs are required to confirm this exact set; earlier passing runs predate some of these changes.
- **Current limitation:** no trusted receipt service has yet been deployed and independently queried by the Product Factory verifier. Therefore higher verification levels remain blocked by design; no local manifest can promote a candidate beyond `CODE_VERIFIED`.


## R0 Development Center — implementation plan (2026-12-02)

**Status: IN PROGRESS — NOT VERIFIED.** Implementation branch: `r0/development-center-vertical-slice-20261202`; base: `e1aafa5dff980ea35ba34d9ba80158edb59dcf26`. This plan is a scope and acceptance contract, not evidence that the features already work.

### User outcome

An authenticated project owner can open the Development Center, submit a bounded text task, receive a schema-validated plan produced only by a configured local model, read the persisted plan back from PostgreSQL, explicitly approve a positive USD budget ceiling, queue a non-billable execution, and read a durable Markdown artifact after a page reload or runtime restart. A token from another project must not read or mutate this task.

### R0 vertical-slice boundaries

1. **Identity and scope:** reuse the existing bearer-token model. Project owners may create, approve and queue tasks only inside their own project. Owner/operator/viewer may read their own project’s tasks and artifacts. Root admin access remains available for operations. The browser does not persist bearer tokens; the token is held in tab memory and must be re-entered after reload.
2. **Local planning:** use a separately configured OpenAI-compatible local inference endpoint. The URL must be an explicit runtime setting and restricted to loopback or `host.docker.internal`; there is no public-provider fallback. Planning output is strict JSON with bounded step count and field validation. Missing or unreachable local inference produces an explicit blocked/error state, never a fabricated plan.
3. **Durable approval:** append an approval decision with a strictly positive approved budget ceiling. Every R0 execution is explicitly `local_non_billable` with `max_billable_usd = 0`; an approved ceiling is authorization metadata, not permission to call a paid provider.
4. **Worker and recovery:** a dedicated background worker claims approved queued work through PostgreSQL row locks and a time-limited lease. The worker has no shell, Git, arbitrary tools or user-selected network destinations. It can only invoke the configured local model to produce the requested text artifact. Lease fencing prevents an expired worker from committing stale output. Expired running work is reclaimed after restart, with attempts recorded.
5. **Persistence:** tasks, plans, approvals, attempts, events and artifact content/checksum are stored in PostgreSQL. All reads and writes include the project scope. R0 uses API-level scope checks; it does not claim PostgreSQL RLS is complete.
6. **UI:** serve a same-origin Development Center page from the Rust binary. It supports token/project entry, task creation, plan review, budget approval, execution queueing, refresh and artifact read-back. It uses no third-party scripts or remote assets.

### API and data contract

- `GET /` — Development Center.
- `POST /v1/projects/{project_id}/tasks` — create task and generate/persist a local structured plan.
- `GET /v1/projects/{project_id}/tasks` and `GET /v1/projects/{project_id}/tasks/{task_id}` — project-scoped read-back.
- `POST /v1/projects/{project_id}/tasks/{task_id}/plan` — retry plan generation for a blocked task with no stored plan.
- `POST /v1/projects/{project_id}/tasks/{task_id}/approvals` — append approved/denied decision; approval requires `budget_usd > 0`.
- `POST /v1/projects/{project_id}/tasks/{task_id}/execute` — queue only after latest positive approval.
- `GET /v1/projects/{project_id}/tasks/{task_id}/artifacts` — read durable result and SHA-256 checksum.
- New PostgreSQL tables: `ush_tasks`, `ush_task_approvals`, `ush_task_attempts`, `ush_task_events`, `ush_task_artifacts`.

### Acceptance matrix

| ID | Criterion | Required evidence |
|---|---|---|
| R0-01 | Owner creates task; local model returns a schema-valid plan | API smoke through local protocol fixture; malformed JSON/step bounds tested |
| R0-02 | Plan survives database read-after-write and browser reload | GET task/list after create; UI refresh reads same database row |
| R0-03 | No execution without explicit positive approval | 409 before approval; invalid/zero budget rejected; denied approval cannot queue |
| R0-04 | Approved task executes without paid-provider calls | Worker only calls restricted local endpoint; persisted billable amount remains zero |
| R0-05 | Result artifact is durable and content-addressed | artifact read-back after completion and checksum verification |
| R0-06 | Cross-project isolation | second project token receives 403 for task and artifact paths |
| R0-07 | Worker restart/recovery | an expired running lease is reclaimed after runtime restart; attempt/event history proves recovery |
| R0-08 | Runtime/UI packaging | CI builds container, root route responds, migration applies and authenticated smoke passes |
| R0-09 | Security and privacy boundaries | no prompt/result in audit logs; no token in browser storage; no shell/tools/public endpoint; request/step/attempt bounds enforced |

### Explicit non-goals for this increment

- Arbitrary shell/script execution, repository edits, Git operations, deployment, external account mutations, browser automation and paid API calls.
- Customer identity, passkeys/MFA, complete PostgreSQL RLS, OAuth vault/KMS, full queue federation, object storage, multi-worker distributed scheduling and production rollout.
- Claiming a local model is available merely because endpoint configuration exists. Live local inference must be separately observed on the actual runtime.

### Implementation sequence

1. Add this scoped plan and create one main-based branch.
2. Add the migration, task API, local-only model adapter, lease-fenced worker and static Development Center UI.
3. Add a clearly labelled local protocol fixture for CI only; exercise create → plan persistence → positive approval → queue → artifact → cross-project denial → expired-lease recovery after container restart.
4. Run formatting, Clippy, Rust tests, Python regression suites, PostgreSQL migration, Docker build and the exact-head runtime smoke. Inspect logs and final diff.
5. Open one draft PR against `main`. Do not merge or deploy. Real local-model inference and production readiness remain separate verification gates until actually exercised.

### Current blockers and evidence limits

- No local-model service is currently evidenced as reachable from the running Hub container. The local adapter must therefore fail closed until configured; CI’s deterministic protocol fixture proves contract handling, not model quality or real inference.
- Current production deployment is not part of this task. No production database, deployment, provider credential or paid resource is to be mutated.


### R0 implementation snapshot — IN PROGRESS (2026-12-02)

- Implementation branch: \`r0/development-center-vertical-slice-20261202\`, based on main \`e1aafa5dff980ea35ba34d9ba80158edb59dcf26\`.
- Added Rust R0 module and routes for project-scoped tasks, bounded local-model plans, positive budget approvals, non-billable queueing, attempt/event history and content-addressed artifacts.
- Added SQLx migration \`0003_r0_development_center.sql\` for tasks, approvals, attempts, events and artifacts.
- Added a same-origin static Development Center UI with a no-store policy and self-hosted CSS/JS; bearer credentials remain in tab memory.
- Added a single-process Tokio worker using PostgreSQL \`FOR UPDATE SKIP LOCKED\`, expiring leases and fencing tokens. It has no shell, Git or general-purpose tool execution.
- Added a local-only OpenAI-compatible adapter. Its endpoint is restricted to loopback or \`host.docker.internal\`; cloud fallback is disabled.
- Added a deterministic CI protocol fixture and runtime smoke scenario covering read-after-write, approval-before-execution, zero-budget rejection, cross-project denial, artifact checksum, audit redaction and stale-lease recovery after container restart.
- **Not yet verified:** the new branch has not completed exact-head CI at the time this note is written. The CI fixture does not establish real local-model quality/availability. No production deployment or database migration was performed.
- **Known R0 limits:** project authorization is checked in the API; PostgreSQL RLS is not yet implemented. There is one polling worker per runtime process. There is no arbitrary script/repository execution, no customer SSO/MFA and no production release.
