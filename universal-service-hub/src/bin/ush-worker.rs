#[path = "../agent_runtime.rs"]
#[allow(dead_code)]
mod agent_runtime;
#[path = "../artifact_store.rs"]
#[allow(dead_code)]
mod artifact_store;
#[path = "../checkpoint.rs"]
#[allow(dead_code)]
mod checkpoint;
#[path = "../execution_queue.rs"]
#[allow(dead_code)]
mod execution_queue;

use std::{collections::{BTreeMap, BTreeSet}, env, str::FromStr, time::Duration};

use agent_runtime::{
    run_agent_loop_slice, ActionEnvelope, ActionKind, AgentModel, AgentRole, AgentRunResult,
    AgentTask, AgentTurnRequest, Budget, Capability, ModelResponse, PolicyContext, RiskClass,
    RuntimeError, ToolDefinition, ToolExecutor, ToolInputContract, ToolObservation, ToolRegistry,
    ValueKind, CONTRACT_VERSION, MAX_TOOL_OUTPUT_BYTES,
};
use anyhow::{Context, bail};
use chrono::{Duration as ChronoDuration, Utc};
use checkpoint::{
    restore_tool_observations, tool_receipts::{ToolReceiptIdentity, ToolReceiptReservation, ToolReceiptStore},
    AgentCheckpoint, AgentState, BudgetSnapshot, CheckpointStore, ObservationArtifactRef,
    CHECKPOINT_SCHEMA_VERSION,
};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use sqlx::{postgres::{PgConnectOptions, PgPoolOptions, PgSslMode}, Row};
use tokio::{task::JoinSet, time::sleep, signal, sync::watch};
use tracing::{error, info, warn};
use uuid::Uuid;

const WORKER_VERSION: &str = "0.1.0";

#[derive(Clone)]
struct ArtifactClient {
    base_url: url::Url,
    http: reqwest::Client,
}

struct ArtifactDownloadRequest<'a> {
    project_id: &'a str,
    job_id: Uuid,
    artifact_id: Uuid,
    worker_id: &'a str,
    lease_token: Uuid,
    expected_sha256: &'a str,
    expected_content_type: &'a str,
    expected_size: usize,
}

impl ArtifactClient {
    fn from_env() -> anyhow::Result<Option<Self>> {
        let Ok(raw) = env::var("USH_WORKER_API_BASE_URL") else { return Ok(None); };
        let base_url = url::Url::parse(raw.trim()).context("USH_WORKER_API_BASE_URL must be an absolute URL")?;
        let host = base_url.host_str().unwrap_or_default();
        let local_http = base_url.scheme() == "http"
            && matches!(host, "localhost" | "127.0.0.1" | "::1");
        if (base_url.scheme() != "https" && !local_http)
            || base_url.host_str().is_none()
            || !base_url.username().is_empty()
            || base_url.password().is_some()
            || base_url.query().is_some()
            || base_url.fragment().is_some()
        {
            bail!("USH_WORKER_API_BASE_URL must be HTTPS (HTTP is allowed only for loopback development)");
        }
        let http = reqwest::Client::builder()
            .timeout(Duration::from_secs(15))
            .redirect(reqwest::redirect::Policy::none())
            .build()
            .context("worker artifact HTTP client initialization failed")?;
        Ok(Some(Self { base_url, http }))
    }

    async fn upload(
        &self,
        project_id: &str,
        job_id: Uuid,
        worker_id: &str,
        lease_token: Uuid,
        bytes: Vec<u8>,
    ) -> anyhow::Result<Uuid> {
        let mut url = self.base_url.clone();
        {
            let mut segments = url.path_segments_mut()
                .map_err(|_| anyhow::anyhow!("worker API URL cannot accept path segments"))?;
            segments.pop_if_empty()
                .push("v1").push("worker").push("projects").push(project_id)
                .push("jobs").push(&job_id.to_string()).push("artifacts");
        }
        let response = self.http.post(url)
            .header("x-ush-worker-id", worker_id)
            .header("x-ush-lease-token", lease_token.to_string())
            .header("content-type", "application/json")
            .header("x-artifact-type", "worker_result")
            .header("x-artifact-idempotency-key", format!("{job_id}-result-v1"))
            .body(bytes)
            .send().await.context("worker artifact upload request failed")?;
        if !response.status().is_success() {
            bail!("worker artifact upload rejected with HTTP {}", response.status());
        }
        let payload: serde_json::Value = response.json().await
            .context("worker artifact upload returned invalid JSON")?;
        let artifact_id = payload.get("artifact_id").and_then(serde_json::Value::as_str)
            .ok_or_else(|| anyhow::anyhow!("worker artifact response omitted artifact_id"))?;
        Uuid::parse_str(artifact_id).context("worker artifact response contained invalid artifact_id")
    }
    async fn upload_tool_observation(
        &self,
        identity: &ToolReceiptIdentity,
        worker_id: &str,
        lease_token: Uuid,
        bytes: &[u8],
    ) -> anyhow::Result<(Uuid, String, usize)> {
        if bytes.is_empty() || bytes.len() > MAX_TOOL_OUTPUT_BYTES {
            bail!("agent observation artifact exceeds the tool output bound");
        }
        let mut url = self.base_url.clone();
        {
            let mut segments = url.path_segments_mut()
                .map_err(|_| anyhow::anyhow!("worker API URL cannot accept path segments"))?;
            segments.pop_if_empty()
                .push("v1").push("worker").push("projects").push(&identity.project_id)
                .push("jobs").push(&identity.job_id.to_string()).push("artifacts");
        }
        let response = self.http.post(url)
            .header("x-ush-worker-id", worker_id)
            .header("x-ush-lease-token", lease_token.to_string())
            .header("content-type", "application/json")
            .header("x-artifact-type", "agent_tool_output")
            .header("x-artifact-idempotency-key", &identity.idempotency_key)
            .body(bytes.to_vec())
            .send().await.context("agent observation artifact upload request failed")?;
        if !response.status().is_success() {
            bail!("agent observation artifact upload rejected with HTTP {}", response.status());
        }
        let payload: Value = response.json().await
            .context("agent observation artifact upload returned invalid JSON")?;
        let artifact_id = payload.get("artifact_id").and_then(Value::as_str)
            .ok_or_else(|| anyhow::anyhow!("agent observation artifact response omitted artifact_id"))?;
        let artifact_id = Uuid::parse_str(artifact_id)
            .context("agent observation artifact response contained an invalid ID")?;
        let sha256 = payload.get("sha256").and_then(Value::as_str)
            .ok_or_else(|| anyhow::anyhow!("agent observation artifact response omitted SHA-256"))?
            .to_owned();
        let size_bytes = payload.get("size_bytes").and_then(Value::as_u64)
            .and_then(|value| usize::try_from(value).ok())
            .ok_or_else(|| anyhow::anyhow!("agent observation artifact response omitted size"))?;
        let content_type = payload.get("content_type").and_then(Value::as_str).unwrap_or_default();
        let actual_sha = hex::encode(Sha256::digest(bytes));
        if sha256 != actual_sha || size_bytes != bytes.len() || content_type != "application/json" {
            bail!("agent observation artifact response failed content integrity validation");
        }
        Ok((artifact_id, sha256, size_bytes))
    }

    #[allow(dead_code)]
    async fn download(&self, request: ArtifactDownloadRequest<'_>) -> anyhow::Result<Vec<u8>> {
        let ArtifactDownloadRequest {
            project_id,
            job_id,
            artifact_id,
            worker_id,
            lease_token,
            expected_sha256,
            expected_content_type,
            expected_size,
        } = request;
        const MAX_DOWNLOAD_BYTES: usize = 2 * 1024 * 1024;
        if expected_size == 0 || expected_size > MAX_DOWNLOAD_BYTES {
            bail!("worker artifact download exceeds the size bound");
        }
        if expected_sha256.len() != 64
            || !expected_sha256.bytes().all(|byte| byte.is_ascii_hexdigit() && !byte.is_ascii_uppercase())
        {
            bail!("worker artifact expected SHA-256 is invalid");
        }
        if !artifact_store::valid_content_type(expected_content_type) {
            bail!("worker artifact expected content type is invalid");
        }
        let mut url = self.base_url.clone();
        {
            let mut segments = url.path_segments_mut()
                .map_err(|_| anyhow::anyhow!("worker API URL cannot accept path segments"))?;
            segments.pop_if_empty()
                .push("v1").push("worker").push("projects").push(project_id)
                .push("jobs").push(&job_id.to_string()).push("artifacts").push(&artifact_id.to_string());
        }
        let response = self.http.get(url)
            .header("x-ush-worker-id", worker_id)
            .header("x-ush-lease-token", lease_token.to_string())
            .send().await.context("worker artifact download request failed")?;
        if !response.status().is_success() {
            bail!("worker artifact download rejected with HTTP {}", response.status());
        }
        if response.content_length().is_some_and(|size| size != expected_size as u64 || size > MAX_DOWNLOAD_BYTES as u64) {
            bail!("worker artifact download content length mismatch");
        }
        let response_sha = response.headers().get("x-artifact-sha256")
            .and_then(|value| value.to_str().ok())
            .ok_or_else(|| anyhow::anyhow!("worker artifact download omitted SHA-256 header"))?;
        if response_sha != expected_sha256 {
            bail!("worker artifact download SHA-256 header mismatch");
        }
        let content_type = response.headers().get("content-type")
            .and_then(|value| value.to_str().ok())
            .ok_or_else(|| anyhow::anyhow!("worker artifact download omitted content type"))?;
        if !artifact_store::valid_content_type(content_type) || content_type != expected_content_type {
            bail!("worker artifact download content type mismatch");
        }
        let bytes = response.bytes().await.context("worker artifact download body failed")?;
        if bytes.len() != expected_size || bytes.len() > MAX_DOWNLOAD_BYTES {
            bail!("worker artifact download body size mismatch");
        }
        let actual_sha = hex::encode(Sha256::digest(&bytes));
        if actual_sha != expected_sha256 {
            bail!("worker artifact download content SHA-256 mismatch");
        }
        Ok(bytes.to_vec())
    }

}


const SYSTEM_NOOP_TOOL: &str = "system.noop";
const SYSTEM_NOOP_INVOKE_TOKENS: u32 = 8;
const SYSTEM_NOOP_FINISH_TOKENS: u32 = 5;

#[derive(Clone)]
struct AgentNoopModel;

impl AgentModel for AgentNoopModel {
    fn next_action(&mut self, request: &AgentTurnRequest<'_>) -> Result<ModelResponse, RuntimeError> {
        let action = if request.observations.is_empty() {
            system_noop_invoke_action(request.task)
        } else {
            system_noop_finish_action(request.task, request.observations)
                .map_err(|_| RuntimeError::ModelFailure)?
        };
        let tokens_used = if request.observations.is_empty() {
            SYSTEM_NOOP_INVOKE_TOKENS
        } else {
            SYSTEM_NOOP_FINISH_TOKENS
        };
        Ok(ModelResponse { action, tokens_used })
    }
}

struct AgentNoopExecutor;

impl ToolExecutor for AgentNoopExecutor {
    fn execute(&mut self, _tool: &ToolDefinition, arguments: &Value) -> Result<Value, RuntimeError> {
        let project_id = arguments.get("project_id").and_then(Value::as_str)
            .ok_or(RuntimeError::ToolFailure)?;
        let job_id = arguments.get("job_id").and_then(Value::as_str)
            .ok_or(RuntimeError::ToolFailure)?;
        let task_id = arguments.get("task_id").and_then(Value::as_str)
            .ok_or(RuntimeError::ToolFailure)?;
        Ok(json!({
            "executor": SYSTEM_NOOP_TOOL,
            "project_id": project_id,
            "job_id": job_id,
            "task_id": task_id,
            "result": "non_billable_tool_executed"
        }))
    }
}

fn system_noop_tool_definition() -> ToolDefinition {
    ToolDefinition {
        tool_id: SYSTEM_NOOP_TOOL.to_owned(),
        version: 1,
        capability: Capability::ProjectRead,
        risk: RiskClass::ReadOnly,
        input: ToolInputContract {
            required: BTreeMap::from([
                ("project_id".to_owned(), ValueKind::String),
                ("job_id".to_owned(), ValueKind::String),
                ("task_id".to_owned(), ValueKind::String),
            ]),
            optional: BTreeMap::new(),
        },
        timeout_ms: 1000,
        max_output_bytes: 4096,
        idempotent: true,
    }
}

fn system_noop_invoke_action(task: &AgentTask) -> ActionEnvelope {
    ActionEnvelope {
        schema_version: CONTRACT_VERSION,
        action_id: deterministic_action_id(task, "invoke"),
        kind: ActionKind::InvokeTool,
        tool_id: Some(SYSTEM_NOOP_TOOL.to_owned()),
        tool_version: Some(1),
        arguments: json!({
            "project_id": task.project_id,
            "job_id": task.job_id.to_string(),
            "task_id": task.task_id.to_string()
        }),
        reason_code: Some("non_billable_system_tool".to_owned()),
    }
}

fn system_noop_finish_action(
    task: &AgentTask,
    observations: &[ToolObservation],
) -> anyhow::Result<ActionEnvelope> {
    Ok(ActionEnvelope {
        schema_version: CONTRACT_VERSION,
        action_id: deterministic_action_id(task, "finish"),
        kind: ActionKind::Finish,
        tool_id: None,
        tool_version: None,
        arguments: agent_noop_final_output(observations)?,
        reason_code: Some("persisted_observation_verified".to_owned()),
    })
}

fn deterministic_action_id(task: &AgentTask, step: &str) -> Uuid {
    let material = format!(
        "ush-agent-noop-v1|{}|{}|{}|{step}",
        task.project_id, task.job_id, task.task_id
    );
    let digest = Sha256::digest(material.as_bytes());
    let mut bytes = [0_u8; 16];
    bytes.copy_from_slice(&digest[..16]);
    bytes[6] = (bytes[6] & 0x0f) | 0x50;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    Uuid::from_bytes(bytes)
}

fn agent_noop_task(job: &execution_queue::Job) -> anyhow::Result<AgentTask> {
    let task_id = job.task_id.ok_or_else(|| anyhow::anyhow!("agent_noop requires a project task"))?;
    let task = AgentTask {
        schema_version: CONTRACT_VERSION,
        task_id,
        tenant_id: job.project_id.clone(),
        project_id: job.project_id.clone(),
        job_id: job.id,
        agent_role: AgentRole::Coordinator,
        objective_ref: format!("project-task:{task_id}"),
        input_artifact_ids: Vec::new(),
        allowed_tool_ids: vec![SYSTEM_NOOP_TOOL.to_owned()],
        model_policy_id: "non_billable.system_noop.v1".to_owned(),
        turn_budget: 2,
        tool_call_budget: 1,
        token_budget: 1000,
        deadline: job.created_at + ChronoDuration::days(1),
        idempotency_key: format!("agent-noop-{}", job.id),
        acceptance_criteria: vec![
            "persist one verified tool observation and resume from a checkpoint".to_owned()
        ],
    };
    task.validate(Utc::now()).map_err(|error| anyhow::anyhow!("invalid agent_noop task: {error:?}"))?;
    Ok(task)
}

fn agent_noop_budget(task: &AgentTask) -> Budget {
    Budget {
        turns_remaining: task.turn_budget,
        tool_calls_remaining: task.tool_call_budget,
        tokens_remaining: task.token_budget,
        deadline: task.deadline,
    }
}

fn agent_noop_budget_after_tool(task: &AgentTask) -> Budget {
    Budget {
        turns_remaining: task.turn_budget.saturating_sub(1),
        tool_calls_remaining: task.tool_call_budget.saturating_sub(1),
        tokens_remaining: task.token_budget.saturating_sub(SYSTEM_NOOP_INVOKE_TOKENS),
        deadline: task.deadline,
    }
}

fn run_agent_noop_slice(
    task: &AgentTask,
    worker_id: &str,
    observations: &[ToolObservation],
    budget: &mut Budget,
    stop_after_tool_calls: Option<u16>,
) -> anyhow::Result<AgentRunResult> {
    let mut registry = ToolRegistry::default();
    registry.register(system_noop_tool_definition())
        .map_err(|error| anyhow::anyhow!("agent_noop tool registration failed: {error:?}"))?;
    let allowed_tool_ids = BTreeSet::from([SYSTEM_NOOP_TOOL.to_owned()]);
    let granted_capabilities = BTreeSet::from([Capability::ProjectRead]);
    let policy = PolicyContext {
        tenant_id: &task.tenant_id,
        project_id: &task.project_id,
        task_id: task.task_id,
        actor_id: worker_id,
        allowed_tool_ids: &allowed_tool_ids,
        granted_capabilities: &granted_capabilities,
    };
    let mut model = AgentNoopModel;
    let mut executor = AgentNoopExecutor;
    run_agent_loop_slice(
        task, &mut model, &mut executor, &registry, &policy, None,
        budget, observations, stop_after_tool_calls, Utc::now(),
    ).map_err(|error| anyhow::anyhow!("agent_noop runtime rejected the action: {error:?}"))
}

fn agent_noop_final_output(observations: &[ToolObservation]) -> anyhow::Result<Value> {
    if observations.len() != 1 || observations[0].tool_id != SYSTEM_NOOP_TOOL {
        bail!("agent_noop expected exactly one registered tool observation");
    }
    Ok(json!({
        "status": "completed",
        "result": observations[0].output.clone()
    }))
}

fn agent_observation_ref(
    identity: &ToolReceiptIdentity,
    artifact_id: Uuid,
    sha256: String,
    size_bytes: usize,
) -> anyhow::Result<ObservationArtifactRef> {
    let size_bytes = u32::try_from(size_bytes)
        .context("agent observation artifact size cannot be represented in checkpoint")?;
    let reference = ObservationArtifactRef {
        action_id: identity.action_id,
        tool_id: identity.tool_id.clone(),
        tool_version: identity.tool_version,
        action_sha256: identity.action_sha256.clone(),
        idempotency_key: identity.idempotency_key.clone(),
        artifact_id,
        sha256,
        size_bytes,
        content_type: "application/json".to_owned(),
    };
    reference.validate(&identity.project_id, identity.job_id, identity.task_id)
        .map_err(|error| anyhow::anyhow!("invalid agent observation artifact reference: {error:?}"))?;
    Ok(reference)
}

fn agent_noop_checkpoint(
    task: &AgentTask,
    budget: &Budget,
    reference: &ObservationArtifactRef,
    sequence: i64,
    completed: bool,
    last_action_digest: String,
) -> AgentCheckpoint {
    let mut completed_steps = vec!["system.noop.executed".to_owned()];
    if completed {
        completed_steps.push("system.noop.completed".to_owned());
    }
    AgentCheckpoint {
        schema_version: CHECKPOINT_SCHEMA_VERSION,
        project_id: task.project_id.clone(),
        job_id: task.job_id,
        task_id: task.task_id,
        sequence,
        state: if completed { AgentState::Completed } else { AgentState::Checkpointing },
        phase: if completed { "completed" } else { "tool.persisted" }.to_owned(),
        budget: BudgetSnapshot::from(budget),
        completed_steps,
        artifact_ids: vec![reference.artifact_id],
        observation_refs: vec![reference.clone()],
        last_action_digest: Some(last_action_digest),
        saved_at: Utc::now(),
    }
}

#[derive(Debug, Clone)]
struct AgentObservationArtifact {
    artifact_id: Uuid,
    sha256: String,
    size_bytes: usize,
}

async fn agent_observation_artifact_by_id(
    pool: &sqlx::PgPool,
    identity: &ToolReceiptIdentity,
    artifact_id: Uuid,
    sha256: &str,
) -> anyhow::Result<AgentObservationArtifact> {
    let row = sqlx::query(
        "SELECT id,content_sha256,size_bytes FROM execution_artifacts \
         WHERE project_id=$1 AND job_id=$2 AND task_id=$3 AND id=$4 AND content_sha256=$5 \
           AND artifact_type='agent_tool_output' AND content_type='application/json' \
           AND size_bytes BETWEEN 1 AND $6"
    )
        .bind(&identity.project_id)
        .bind(identity.job_id)
        .bind(identity.task_id)
        .bind(artifact_id)
        .bind(sha256)
        .bind(MAX_TOOL_OUTPUT_BYTES as i64)
        .fetch_optional(pool).await
        .context("agent observation artifact metadata lookup failed")?
        .ok_or_else(|| anyhow::anyhow!("completed tool receipt has no matching registered observation artifact"))?;
    let size_bytes: i64 = row.try_get("size_bytes")?;
    let size_bytes = usize::try_from(size_bytes)
        .context("agent observation artifact size is invalid")?;
    Ok(AgentObservationArtifact {
        artifact_id: row.try_get("id")?,
        sha256: row.try_get("content_sha256")?,
        size_bytes,
    })
}

async fn agent_observation_artifact_by_key(
    pool: &sqlx::PgPool,
    identity: &ToolReceiptIdentity,
) -> anyhow::Result<Option<AgentObservationArtifact>> {
    let row = sqlx::query(
        "SELECT id,content_sha256,size_bytes FROM execution_artifacts \
         WHERE project_id=$1 AND job_id=$2 AND task_id=$3 AND idempotency_key=$4 \
           AND artifact_type='agent_tool_output' AND content_type='application/json' \
           AND size_bytes BETWEEN 1 AND $5"
    )
        .bind(&identity.project_id)
        .bind(identity.job_id)
        .bind(identity.task_id)
        .bind(&identity.idempotency_key)
        .bind(MAX_TOOL_OUTPUT_BYTES as i64)
        .fetch_optional(pool).await
        .context("agent observation idempotency lookup failed")?;
    let Some(row) = row else { return Ok(None); };
    let size_bytes: i64 = row.try_get("size_bytes")?;
    let size_bytes = usize::try_from(size_bytes)
        .context("agent observation artifact size is invalid")?;
    Ok(Some(AgentObservationArtifact {
        artifact_id: row.try_get("id")?,
        sha256: row.try_get("content_sha256")?,
        size_bytes,
    }))
}

async fn process_agent_noop(
    pool: &sqlx::PgPool,
    lease: &execution_queue::Lease,
    worker_id: &str,
    artifact_client: &ArtifactClient,
) -> anyhow::Result<Value> {
    let crash_after_checkpoint = env::var("USH_WORKER_TEST_CRASH_AFTER_AGENT_CHECKPOINT")
        .ok().as_deref() == Some("1");
    if crash_after_checkpoint
        && env::var("USH_ENVIRONMENT").unwrap_or_else(|_| "development".to_owned()) == "production"
    {
        bail!("test crash injection is forbidden in production");
    }
    let task = agent_noop_task(&lease.job)?;
    let invoke_action = system_noop_invoke_action(&task);
    let invoke_digest = invoke_action.digest()
        .map_err(|error| anyhow::anyhow!("agent_noop action digest failed: {error:?}"))?;
    let identity = ToolReceiptIdentity::new(
        task.project_id.clone(),
        task.job_id,
        task.task_id,
        invoke_action.action_id,
        SYSTEM_NOOP_TOOL.to_owned(),
        1,
        invoke_digest.clone(),
    ).map_err(|error| anyhow::anyhow!("agent_noop receipt identity rejected: {error:?}"))?;

    let checkpoint_store = CheckpointStore::new(pool.clone());
    let receipt_store = ToolReceiptStore::new(pool.clone());
    let existing_checkpoint = checkpoint_store.load(
        &task.project_id, task.job_id, lease.lease_token, task.task_id,
    ).await.map_err(|error| anyhow::anyhow!("agent checkpoint restore failed: {error:?}"))?;
    let checkpoint_was_new = existing_checkpoint.is_none();
    let reservation = receipt_store.reserve(&identity, lease.lease_token).await
        .map_err(|error| anyhow::anyhow!("agent tool receipt reservation failed: {error:?}"))?;

    let (reference, budget_after_tool) = match reservation {
        ToolReceiptReservation::Reserved => {
            if !checkpoint_was_new {
                bail!("agent checkpoint exists without a completed tool receipt; refusing replay");
            }
            let mut budget = agent_noop_budget(&task);
            let result = run_agent_noop_slice(&task, worker_id, &[], &mut budget, Some(1))?;
            let observations = match result {
                AgentRunResult::Yielded { observations, turns_used, tool_calls_used } => {
                    if turns_used != 1 || tool_calls_used != 1 || observations.len() != 1 {
                        bail!("agent_noop tool slice returned an unexpected yield state");
                    }
                    observations
                }
                _ => bail!("agent_noop expected a yielded observation after the registered tool"),
            };
            let bytes = serde_json::to_vec(&observations[0].output)
                .context("agent observation serialization failed")?;
            if bytes.len() > MAX_TOOL_OUTPUT_BYTES {
                let _ = receipt_store.mark_uncertain(&identity, lease.lease_token).await;
                bail!("agent observation serialization exceeded the output bound");
            }
            let (artifact_id, sha256, size_bytes) = match artifact_client.upload_tool_observation(
                &identity, worker_id, lease.lease_token, &bytes,
            ).await {
                Ok(value) => value,
                Err(error) => {
                    let _ = receipt_store.mark_uncertain(&identity, lease.lease_token).await;
                    return Err(error);
                }
            };
            if let Err(error) = receipt_store.complete(
                &identity, lease.lease_token, artifact_id, &sha256,
            ).await {
                let _ = receipt_store.mark_uncertain(&identity, lease.lease_token).await;
                return Err(anyhow::anyhow!("agent tool receipt completion failed: {error:?}"));
            }
            (
                agent_observation_ref(&identity, artifact_id, sha256, size_bytes)?,
                budget,
            )
        }
        ToolReceiptReservation::Completed { artifact_id, sha256 } => {
            let artifact = agent_observation_artifact_by_id(
                pool, &identity, artifact_id, &sha256,
            ).await?;
            (
                agent_observation_ref(&identity, artifact.artifact_id, artifact.sha256, artifact.size_bytes)?,
                agent_noop_budget_after_tool(&task),
            )
        }
        ToolReceiptReservation::Uncertain => {
            let Some(artifact) = agent_observation_artifact_by_key(pool, &identity).await? else {
                bail!("agent tool outcome is uncertain and no persisted observation exists; refusing replay");
            };
            receipt_store.complete(
                &identity, lease.lease_token, artifact.artifact_id, &artifact.sha256,
            ).await.map_err(|error| anyhow::anyhow!("persisted uncertain tool observation could not be reconciled: {error:?}"))?;
            (
                agent_observation_ref(&identity, artifact.artifact_id, artifact.sha256, artifact.size_bytes)?,
                agent_noop_budget_after_tool(&task),
            )
        }
    };

    let checkpoint = match existing_checkpoint {
        Some(checkpoint) => {
            if checkpoint.sequence != 1 && checkpoint.sequence != 2 {
                bail!("agent checkpoint sequence is unsupported for the non-billable worker");
            }
            if checkpoint.observation_refs.len() != 1
                || checkpoint.observation_refs[0] != reference
                || checkpoint.artifact_ids.len() != 1
                || checkpoint.artifact_ids[0] != reference.artifact_id
                || (checkpoint.sequence == 1
                    && checkpoint.last_action_digest.as_deref() != Some(invoke_digest.as_str()))
            {
                bail!("agent checkpoint does not match the completed tool receipt");
            }
            checkpoint
        }
        None => {
            let checkpoint = agent_noop_checkpoint(
                &task, &budget_after_tool, &reference, 1, false, invoke_digest.clone(),
            );
            checkpoint_store.save(checkpoint, 0, lease.lease_token).await
                .map_err(|error| anyhow::anyhow!("agent checkpoint save failed: {error:?}"))?
        }
    };

    if crash_after_checkpoint && checkpoint.sequence == 1 && checkpoint_was_new {
        info!(job_id = %task.job_id, "test crash injection after durable agent checkpoint");
        std::process::exit(86);
    }

    let bytes = artifact_client.download(ArtifactDownloadRequest {
        project_id: &task.project_id,
        job_id: task.job_id,
        artifact_id: reference.artifact_id,
        worker_id,
        lease_token: lease.lease_token,
        expected_sha256: &reference.sha256,
        expected_content_type: &reference.content_type,
        expected_size: reference.size_bytes as usize,
    }).await.context("restoring agent observation artifact failed")?;
    let artifacts = BTreeMap::from([(reference.artifact_id, bytes)]);
    let observations = restore_tool_observations(
        &checkpoint, &task.project_id, task.job_id, task.task_id, &artifacts,
    ).map_err(|error| anyhow::anyhow!("agent observation integrity validation failed: {error:?}"))?;

    match checkpoint.sequence {
        1 => {
            if checkpoint.phase != "tool.persisted" || checkpoint.state != AgentState::Checkpointing {
                bail!("agent checkpoint phase is invalid for resume");
            }
            let mut budget: Budget = (&checkpoint.budget).into();
            let result = run_agent_noop_slice(
                &task, worker_id, &observations, &mut budget, None,
            )?;
            let output = match result {
                AgentRunResult::Completed { output, turns_used, tool_calls_used } => {
                    if turns_used != 1 || tool_calls_used != 0 {
                        bail!("agent_noop resumed with unexpected model/tool accounting");
                    }
                    output
                }
                _ => bail!("agent_noop did not finish after restoring its persisted observation"),
            };
            let finish_digest = system_noop_finish_action(&task, &observations)?
                .digest().map_err(|error| anyhow::anyhow!("agent completion digest failed: {error:?}"))?;
            let completed = agent_noop_checkpoint(
                &task, &budget, &reference, 2, true, finish_digest,
            );
            checkpoint_store.save(completed, 1, lease.lease_token).await
                .map_err(|error| anyhow::anyhow!("completed agent checkpoint save failed: {error:?}"))?;
            Ok(output)
        }
        2 => {
            if checkpoint.phase != "completed" || checkpoint.state != AgentState::Completed {
                bail!("completed agent checkpoint has an invalid terminal state");
            }
            agent_noop_final_output(&observations)
        }
        _ => bail!("agent checkpoint sequence is unsupported"),
    }
}

fn parse_job_types(raw: &str) -> anyhow::Result<Vec<String>> {
    let mut types = raw.split(',').map(str::trim).filter(|v| !v.is_empty())
        .map(str::to_owned).collect::<Vec<_>>();
    types.sort();
    types.dedup();
    if types.is_empty() || types.iter().any(|value| value != "system_noop" && value != "agent_noop") {
        bail!("USH_WORKER_JOB_TYPES permits only system_noop and agent_noop");
    }
    Ok(types)
}

fn bounded_usize(name: &str, default: usize, min: usize, max: usize) -> anyhow::Result<usize> {
    let value = env::var(name).ok().map(|raw| raw.parse::<usize>()).transpose()?.unwrap_or(default);
    if !(min..=max).contains(&value) {
        bail!("{name} must be between {min} and {max}");
    }
    Ok(value)
}

async fn shutdown_signal() -> anyhow::Result<()> {
    #[cfg(unix)]
    {
        let mut terminate = signal::unix::signal(signal::unix::SignalKind::terminate())?;
        tokio::select! {
            result = signal::ctrl_c() => result?,
            _ = terminate.recv() => {}
        }
    }
    #[cfg(not(unix))]
    signal::ctrl_c().await?;
    Ok(())
}

#[allow(clippy::too_many_arguments)]
async fn worker_loop(
    pool: sqlx::PgPool,
    worker_id: String,
    job_types: Vec<String>,
    poll_interval: Duration,
    lease_seconds: i64,
    test_pause: Duration,
    mut shutdown: watch::Receiver<bool>,
    artifact_client: Option<ArtifactClient>,
) {
    loop {
        if *shutdown.borrow() { break; }

        match execution_queue::recover_expired_leases(&pool, &job_types).await {
            Ok(recovered) if recovered > 0 => info!(worker_id, recovered, "expired execution leases recovered"),
            Ok(_) => {}
            Err(error) => {
                error!(worker_id, error = ?error, "lease recovery failed");
                tokio::select! {
                    _ = shutdown.changed() => break,
                    _ = sleep(poll_interval) => continue,
                }
            }
        }

        match execution_queue::claim_for_types(&pool, &worker_id, lease_seconds, &job_types).await {
            Ok(Some(lease)) => {
                let job_id = lease.job.id;
                if !test_pause.is_zero() {
                    sleep(test_pause).await;
                }
                match lease.job.job_type.as_str() {
                    "system_noop" => {
                        let result = json!({
                            "executor": "system_noop",
                            "worker_version": WORKER_VERSION
                        });
                        let mut completion = result.clone();
                        if let Some(client) = &artifact_client {
                            let artifact_bytes = match serde_json::to_vec(&result) {
                                Ok(bytes) => bytes,
                                Err(error) => {
                                    let _ = execution_queue::fail(&pool, job_id, lease.lease_token, "artifact_serialize_failed", false).await;
                                    error!(worker_id, job_id = %job_id, error = ?error, "worker result serialization failed");
                                    continue;
                                }
                            };
                            match client.upload(&lease.job.project_id, job_id, &worker_id, lease.lease_token, artifact_bytes).await {
                                Ok(artifact_id) => completion["artifact_id"] = json!(artifact_id),
                                Err(error) => {
                                    warn!(worker_id, job_id = %job_id, error = ?error, "artifact upload failed; job will retry");
                                    let _ = execution_queue::fail(&pool, job_id, lease.lease_token, "artifact_upload_failed", true).await;
                                    continue;
                                }
                            }
                        }
                        match execution_queue::complete(&pool, job_id, lease.lease_token, &completion).await {
                            Ok(()) => info!(worker_id, job_id = %job_id, "non-billable worker job completed"),
                            Err(error) => warn!(worker_id, job_id = %job_id, error = ?error, "job completion rejected; lease recovery will reconcile"),
                        }
                    }
                    "agent_noop" => {
                        let Some(client) = artifact_client.as_ref() else {
                            let _ = execution_queue::fail(&pool, job_id, lease.lease_token, "artifact_storage_unconfigured", false).await;
                            error!(worker_id, job_id = %job_id, "agent_noop requires the authenticated artifact API client");
                            continue;
                        };
                        match process_agent_noop(&pool, &lease, &worker_id, client).await {
                            Ok(output) => {
                                let completion = json!({
                                    "executor": "agent_noop",
                                    "output": output,
                                    "checkpoint_version": 2
                                });
                                match execution_queue::complete(&pool, job_id, lease.lease_token, &completion).await {
                                    Ok(()) => info!(worker_id, job_id = %job_id, "non-billable agent job completed from a durable observation checkpoint"),
                                    Err(error) => warn!(worker_id, job_id = %job_id, error = ?error, "agent job completion rejected; lease recovery will reconcile"),
                                }
                            }
                            Err(error) => {
                                let _ = execution_queue::fail(&pool, job_id, lease.lease_token, "agent_noop_failed", true).await;
                                warn!(worker_id, job_id = %job_id, error = ?error, "non-billable agent job failed safely");
                            }
                        }
                    }
                    _ => {
                        // The SQL claim filter must make this branch unreachable.
                        let _ = execution_queue::fail(&pool, job_id, lease.lease_token, "unsupported_job_type", false).await;
                        error!(worker_id, job_id = %job_id, "worker claimed a job outside its capability allowlist");
                    }
                }
            }
            Ok(None) => {
                tokio::select! {
                    _ = shutdown.changed() => break,
                    _ = sleep(poll_interval) => {}
                }
            }
            Err(error) => {
                error!(worker_id, error = ?error, "job claim failed");
                tokio::select! {
                    _ = shutdown.changed() => break,
                    _ = sleep(poll_interval) => {}
                }
            }
        }
    }
    info!(worker_id, "worker stopped gracefully");
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    let _ = dotenvy::dotenv();
    let _ = rustls::crypto::ring::default_provider().install_default();
    tracing_subscriber::fmt()
        .with_env_filter(tracing_subscriber::EnvFilter::try_from_default_env().unwrap_or_else(|_| "info".into()))
        .init();

    let database_url = env::var("USH_WORKER_DATABASE_URL")
        .context("USH_WORKER_DATABASE_URL must be a dedicated, least-privilege worker database role")?;
    if !database_url.starts_with("postgres://") && !database_url.starts_with("postgresql://") {
        bail!("USH_WORKER_DATABASE_URL must use PostgreSQL");
    }

    let concurrency = bounded_usize("USH_WORKER_CONCURRENCY", 2, 1, 32)?;
    let poll_ms = bounded_usize("USH_WORKER_POLL_MS", 1000, 100, 30_000)?;
    let lease_seconds = bounded_usize("USH_WORKER_LEASE_SECONDS", 60, 10, 300)? as i64;
    let test_pause_ms = bounded_usize("USH_WORKER_TEST_PAUSE_AFTER_CLAIM_MS", 0, 0, 120_000)?;
    let job_types = parse_job_types(&env::var("USH_WORKER_JOB_TYPES").unwrap_or_else(|_| "system_noop".into()))?;
    let artifact_client = ArtifactClient::from_env()?;
    let worker_prefix = env::var("USH_WORKER_ID").unwrap_or_else(|_| "ush-worker".into());
    if worker_prefix.is_empty() || worker_prefix.len() > 100
        || !worker_prefix.chars().all(|c| c.is_ascii_alphanumeric() || "._-".contains(c)) {
        bail!("USH_WORKER_ID must be a bounded identifier");
    }

    let production = env::var("USH_ENVIRONMENT").unwrap_or_else(|_| "development".into()) == "production";
    if production && test_pause_ms > 0 {
        bail!("USH_WORKER_TEST_PAUSE_AFTER_CLAIM_MS is forbidden in production");
    }
    let mut connect_options = PgConnectOptions::from_str(&database_url)
        .context("invalid worker database URL")?;
    connect_options = connect_options.ssl_mode(if production { PgSslMode::VerifyFull } else { PgSslMode::Prefer });
    let pool = PgPoolOptions::new()
        .max_connections((concurrency + 2) as u32)
        .acquire_timeout(Duration::from_secs(10))
        .connect_with(connect_options).await
        .context("worker database connection failed")?;

    let (shutdown_tx, shutdown_rx) = watch::channel(false);
    let mut workers = JoinSet::new();
    let poll_interval = Duration::from_millis(poll_ms as u64);
    for index in 0..concurrency {
        let pool = pool.clone();
        let worker_id = format!("{worker_prefix}-{}-{index}", Uuid::new_v4());
        let job_types = job_types.clone();
        let shutdown = shutdown_rx.clone();
        workers.spawn(worker_loop(pool, worker_id, job_types, poll_interval, lease_seconds, Duration::from_millis(test_pause_ms as u64), shutdown, artifact_client.clone()));
    }

    info!(concurrency, poll_ms, lease_seconds, job_types = ?job_types, artifact_upload_enabled = artifact_client.is_some(), "USH worker supervisor started; provider execution is disabled");
    shutdown_signal().await.context("failed to listen for shutdown signal")?;
    let _ = shutdown_tx.send(true);
    while workers.join_next().await.is_some() {}
    pool.close().await;
    info!("USH worker supervisor shutdown complete");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn worker_artifact_download_checks_lease_and_hash() {
        use wiremock::matchers::{header, method, path};
        use wiremock::{Mock, MockServer, ResponseTemplate};

        let server = MockServer::start().await;
        let project_id = "project-a";
        let job_id = Uuid::from_u128(1);
        let artifact_id = Uuid::from_u128(2);
        let worker_id = "worker-a";
        let lease_token = Uuid::from_u128(3);
        let payload = b"verified observation bytes".to_vec();
        let expected_sha = hex::encode(Sha256::digest(&payload));
        let expected_path = format!(
            "/v1/worker/projects/{project_id}/jobs/{job_id}/artifacts/{artifact_id}"
        );
        Mock::given(method("GET"))
            .and(path(&expected_path))
            .and(header("x-ush-worker-id", worker_id))
            .and(header("x-ush-lease-token", lease_token.to_string()))
            .respond_with(
                ResponseTemplate::new(200)
                    .insert_header("content-type", "application/octet-stream")
                    .insert_header("x-artifact-sha256", expected_sha.clone())
                    .set_body_bytes(payload.clone()),
            )
            .mount(&server)
            .await;
        let client = ArtifactClient {
            base_url: url::Url::parse(&server.uri()).unwrap(),
            http: reqwest::Client::builder()
                .timeout(Duration::from_secs(5))
                .redirect(reqwest::redirect::Policy::none())
                .build()
                .unwrap(),
        };
        let bytes = client.download(ArtifactDownloadRequest {
            project_id,
            job_id,
            artifact_id,
            worker_id,
            lease_token,
            expected_sha256: &expected_sha,
            expected_content_type: "application/octet-stream",
            expected_size: payload.len(),
        }).await.unwrap();
        assert_eq!(bytes, payload);
    }

    #[tokio::test]
    async fn worker_artifact_download_rejects_expected_hash_mismatch() {
        use wiremock::matchers::{header, method, path};
        use wiremock::{Mock, MockServer, ResponseTemplate};

        let server = MockServer::start().await;
        let project_id = "project-a";
        let job_id = Uuid::from_u128(4);
        let artifact_id = Uuid::from_u128(5);
        let worker_id = "worker-a";
        let lease_token = Uuid::from_u128(6);
        let payload = b"verified observation bytes".to_vec();
        let actual_sha = hex::encode(Sha256::digest(&payload));
        let wrong_sha = "0".repeat(64);
        let expected_path = format!(
            "/v1/worker/projects/{project_id}/jobs/{job_id}/artifacts/{artifact_id}"
        );
        Mock::given(method("GET"))
            .and(path(&expected_path))
            .and(header("x-ush-worker-id", worker_id))
            .and(header("x-ush-lease-token", lease_token.to_string()))
            .respond_with(
                ResponseTemplate::new(200)
                    .insert_header("content-type", "application/octet-stream")
                    .insert_header("x-artifact-sha256", actual_sha)
                    .set_body_bytes(payload.clone()),
            )
            .mount(&server)
            .await;
        let client = ArtifactClient {
            base_url: url::Url::parse(&server.uri()).unwrap(),
            http: reqwest::Client::builder()
                .timeout(Duration::from_secs(5))
                .redirect(reqwest::redirect::Policy::none())
                .build()
                .unwrap(),
        };
        let result = client.download(ArtifactDownloadRequest {
            project_id,
            job_id,
            artifact_id,
            worker_id,
            lease_token,
            expected_sha256: &wrong_sha,
            expected_content_type: "application/octet-stream",
            expected_size: payload.len(),
        }).await;
        assert!(result.is_err());
    }

    #[tokio::test]
    async fn worker_artifact_download_rejects_content_type_mismatch() {
        use wiremock::matchers::{header, method, path};
        use wiremock::{Mock, MockServer, ResponseTemplate};

        let server = MockServer::start().await;
        let project_id = "project-a";
        let job_id = Uuid::from_u128(7);
        let artifact_id = Uuid::from_u128(8);
        let worker_id = "worker-a";
        let lease_token = Uuid::from_u128(9);
        let payload = b"verified observation bytes".to_vec();
        let expected_sha = hex::encode(Sha256::digest(&payload));
        let expected_path = format!(
            "/v1/worker/projects/{project_id}/jobs/{job_id}/artifacts/{artifact_id}"
        );
        Mock::given(method("GET"))
            .and(path(&expected_path))
            .and(header("x-ush-worker-id", worker_id))
            .and(header("x-ush-lease-token", lease_token.to_string()))
            .respond_with(
                ResponseTemplate::new(200)
                    .insert_header("content-type", "text/plain")
                    .insert_header("x-artifact-sha256", expected_sha.clone())
                    .set_body_bytes(payload.clone()),
            )
            .mount(&server)
            .await;
        let client = ArtifactClient {
            base_url: url::Url::parse(&server.uri()).unwrap(),
            http: reqwest::Client::builder()
                .timeout(Duration::from_secs(5))
                .redirect(reqwest::redirect::Policy::none())
                .build()
                .unwrap(),
        };
        let result = client.download(ArtifactDownloadRequest {
            project_id,
            job_id,
            artifact_id,
            worker_id,
            lease_token,
            expected_sha256: &expected_sha,
            expected_content_type: "application/octet-stream",
            expected_size: payload.len(),
        }).await;
        assert!(result.is_err());
    }

    #[test]
    fn worker_capability_allowlist_is_nonempty_and_non_billable() {
        assert_eq!(parse_job_types("system_noop").unwrap(), vec!["system_noop"]);
        assert_eq!(parse_job_types(" system_noop,system_noop ").unwrap(), vec!["system_noop"]);
        assert!(parse_job_types("").is_err());
        assert!(parse_job_types("agent.develop").is_err());
        assert!(parse_job_types("system_noop,agent.architect").is_err());
    }
}
