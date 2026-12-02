#!/usr/bin/env bash
set -Eeuo pipefail

: "${USH_ARTIFACT_SMOKE_DATABASE_URL:?USH_ARTIFACT_SMOKE_DATABASE_URL is required}"
: "${USH_ARTIFACT_SMOKE_API_TOKEN:?USH_ARTIFACT_SMOKE_API_TOKEN is required}"

image="${USH_ARTIFACT_SMOKE_IMAGE:-universal-service-hub:test}"
silo_image="${USH_ARTIFACT_SMOKE_SILO_IMAGE:-docker.io/pgsty/silo:RELEASE.2026-11-09T00-00-00Z}"
silo_name="ush-artifact-silo-smoke"
api_name="ush-artifact-api-smoke"
agent_worker_name="ush-agent-recovery-first"
agent_restart_worker_name="ush-agent-recovery-restart"
silo_endpoint="http://127.0.0.1:19000"
base_url="http://127.0.0.1:18001"
bucket="ush-artifacts"
access_key="ush-artifact-ci"
secret_key="ush-artifact-ci-secret-2026-11-18"
prefix="ush-artifacts-v1"
suffix="${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}-$$"
project_id="artifact-smoke-${suffix}"
other_project_id="artifact-smoke-other-${suffix}"
job_key="artifact-smoke-${suffix}"
tmp="$(mktemp -d)"
api_started=0
silo_started=0
agent_worker_started=0
agent_restart_worker_started=0
phase="initialization"

redact_docker_logs() {
  local container="$1"
  docker logs --tail 200 "$container" 2>&1 |
    USH_ARTIFACT_SMOKE_DATABASE_URL="$USH_ARTIFACT_SMOKE_DATABASE_URL" \
    USH_ARTIFACT_SMOKE_API_TOKEN="$USH_ARTIFACT_SMOKE_API_TOKEN" \
    USH_ARTIFACT_ACCESS_KEY_ID="$access_key" \
    USH_ARTIFACT_SECRET_ACCESS_KEY="$secret_key" \
    python3 -c '
import os, sys
text = sys.stdin.read()
secrets = [
    os.environ.get("USH_ARTIFACT_SMOKE_DATABASE_URL", ""),
    os.environ.get("USH_ARTIFACT_SMOKE_API_TOKEN", ""),
    os.environ.get("USH_ARTIFACT_ACCESS_KEY_ID", ""),
    os.environ.get("USH_ARTIFACT_SECRET_ACCESS_KEY", ""),
]
for secret in sorted((value for value in secrets if value), key=len, reverse=True):
    text = text.replace(secret, "[REDACTED]")
sys.stdout.write(text[-30000:])
'
}

cleanup() {
  status=$?
  if [[ "$status" -ne 0 ]]; then
    echo "Artifact storage smoke failed during phase: $phase" >&2
    echo "Sanitized service logs follow." >&2
    if [[ "$api_started" == "1" ]]; then
      echo "Artifact API container state:" >&2
      docker inspect --format 'status={{.State.Status}} exit={{.State.ExitCode}}' "$api_name" >&2 || true
      echo "Artifact API startup logs (redacted):" >&2
      redact_docker_logs "$api_name" >&2 || true
    fi
    if [[ "$silo_started" == "1" ]]; then
      echo "S3-compatible test store logs (redacted):" >&2
      redact_docker_logs "$silo_name" >&2 || true
    fi
  fi
  if [[ "$agent_worker_started" == "1" ]]; then
    echo "First agent worker logs (redacted):" >&2
    redact_docker_logs "$agent_worker_name" >&2 || true
  fi
  if [[ "$agent_restart_worker_started" == "1" ]]; then
    echo "Restarted agent worker logs (redacted):" >&2
    redact_docker_logs "$agent_restart_worker_name" >&2 || true
  fi
  docker rm -f "$agent_worker_name" "$agent_restart_worker_name" "$api_name" "$silo_name" >/dev/null 2>&1 || true
  rm -rf "$tmp"
  exit "$status"
}
trap cleanup EXIT

phase="start S3-compatible test store"
echo "Artifact smoke phase: $phase"
docker run -d --rm --name "$silo_name" \
  -p 127.0.0.1:19000:9000 \
  -e MINIO_ROOT_USER="$access_key" \
  -e MINIO_ROOT_PASSWORD="$secret_key" \
  -e MINIO_KMS_SECRET_KEY="ush-smoke-key:$(head -c 32 /dev/zero | tr '\0' 'a' | base64 -w0)" \
  "$silo_image" server /data >/dev/null
silo_started=1

phase="wait for S3-compatible test store readiness"
echo "Artifact smoke phase: $phase"
ready=0
for _ in $(seq 1 60); do
  if curl -fsS --max-time 2 "$silo_endpoint/minio/health/ready" >/dev/null; then
    ready=1
    break
  fi
  sleep 1
done
if [[ "$ready" != "1" ]]; then
  echo "S3-compatible test store did not become ready." >&2
  exit 1
fi

phase="prepare S3-compatible bucket"
echo "Artifact smoke phase: $phase"
docker exec "$silo_name" mcli alias set local http://127.0.0.1:9000 "$access_key" "$secret_key" >/dev/null
docker exec "$silo_name" mcli mb "local/$bucket" >/dev/null

phase="start artifact API container"
echo "Artifact smoke phase: $phase"
api_started=1
docker run -d --name "$api_name" --network host \
  -e USH_DATABASE_URL="$USH_ARTIFACT_SMOKE_DATABASE_URL" \
  -e USH_API_TOKEN="$USH_ARTIFACT_SMOKE_API_TOKEN" \
  -e USH_RATE_LIMIT_PER_MINUTE=200 \
  -e USH_ENVIRONMENT=development \
  -e USH_SECRET_BACKEND=env \
  -e USH_ARTIFACT_BUCKET="$bucket" \
  -e USH_ARTIFACT_REGION=us-east-1 \
  -e USH_ARTIFACT_ENDPOINT="$silo_endpoint" \
  -e USH_ARTIFACT_ACCESS_KEY_ID="$access_key" \
  -e USH_ARTIFACT_SECRET_ACCESS_KEY="$secret_key" \
  -e USH_ARTIFACT_PREFIX="$prefix" \
  -e USH_ARTIFACT_MAX_BYTES=20971520 \
  -e HOST=127.0.0.1 \
  -e PORT=18001 \
  "$image" >/dev/null
api_started=1

phase="wait for artifact API readiness"
echo "Artifact smoke phase: $phase"
ready=0
for _ in $(seq 1 60); do
  if curl -fsS --max-time 2 "$base_url/readyz" >/dev/null; then
    ready=1
    break
  fi
  sleep 1
done
if [[ "$ready" != "1" ]]; then
  echo "Artifact API did not become ready; container is preserved for startup diagnostics." >&2
  exit 1
fi

phase="create tenant and token fixtures"
echo "Artifact smoke phase: $phase"
admin_headers=(-H "Authorization: Bearer $USH_ARTIFACT_SMOKE_API_TOKEN" -H "Content-Type: application/json")
project_body="$(jq -n --arg id "$project_id" '{id:$id,name:"Artifact integration smoke",allowed_capabilities:["ai.chat"],allowed_provider_ids:[]}')"
other_project_body="$(jq -n --arg id "$other_project_id" '{id:$id,name:"Artifact tenant isolation smoke",allowed_capabilities:["ai.chat"],allowed_provider_ids:[]}')"
curl -fsS -X POST "$base_url/v1/projects" "${admin_headers[@]}" -d "$project_body" >/dev/null
curl -fsS -X POST "$base_url/v1/projects" "${admin_headers[@]}" -d "$other_project_body" >/dev/null

project_token_response="$(curl -fsS -X POST "$base_url/v1/projects/$project_id/tokens" "${admin_headers[@]}" -d '{"name":"artifact-smoke-operator","role":"operator"}')"
project_token="$(jq -er '.token' <<<"$project_token_response")"
viewer_token_response="$(curl -fsS -X POST "$base_url/v1/projects/$project_id/tokens" "${admin_headers[@]}" -d '{"name":"artifact-smoke-viewer","role":"viewer"}')"
viewer_token="$(jq -er '.token' <<<"$viewer_token_response")"
other_token_response="$(curl -fsS -X POST "$base_url/v1/projects/$other_project_id/tokens" "${admin_headers[@]}" -d '{"name":"artifact-smoke-other-operator","role":"operator"}')"
other_token="$(jq -er '.token' <<<"$other_token_response")"

phase="create job and upload project artifact"
echo "Artifact smoke phase: $phase"
job_response="$(curl -fsS -X POST "$base_url/v1/projects/$project_id/jobs" \
  -H "Authorization: Bearer $project_token" -H "Content-Type: application/json" \
  -d "$(jq -n --arg key "$job_key" '{idempotency_key:$key,job_type:"system_noop",agent_role:"integrator"}')")"
job_id="$(jq -er '.job_id' <<<"$job_response")"

payload="USH artifact API integration payload; exact bytes must round-trip."
printf '%s' "$payload" > "$tmp/payload"
expected_sha="$(sha256sum "$tmp/payload" | awk '{print $1}')"
upload_response="$(curl -fsS -X POST "$base_url/v1/projects/$project_id/jobs/$job_id/artifacts" \
  -H "Authorization: Bearer $project_token" \
  -H "Content-Type: application/octet-stream" \
  -H "X-Artifact-Type: test-result" \
  --data-binary "@$tmp/payload")"
artifact_id="$(jq -er '.artifact_id' <<<"$upload_response")"
actual_sha="$(jq -er '.sha256' <<<"$upload_response")"
actual_size="$(jq -er '.size_bytes' <<<"$upload_response")"
test "$actual_sha" = "$expected_sha"
test "$actual_size" = "$(wc -c < "$tmp/payload" | tr -d ' ')"
test "$(jq -er '.content_type' <<<"$upload_response")" = "application/octet-stream"

phase="download project artifact and verify headers"
echo "Artifact smoke phase: $phase"
download_status="$(curl -sS -o "$tmp/download" -D "$tmp/headers" -w '%{http_code}' \
  -H "Authorization: Bearer $project_token" \
  "$base_url/v1/projects/$project_id/artifacts/$artifact_id")"
test "$download_status" = "200"
cmp -s "$tmp/payload" "$tmp/download"
grep -qi "^x-artifact-sha256: $expected_sha" "$tmp/headers"
grep -qi '^content-disposition: attachment' "$tmp/headers"
grep -qi '^x-content-type-options: nosniff' "$tmp/headers"
grep -qi '^cache-control: private, no-store' "$tmp/headers"
grep -qi '^content-type: application/octet-stream' "$tmp/headers"

phase="claim worker and upload worker artifact"
echo "Artifact smoke phase: $phase"
worker_id="artifact-smoke-worker-${suffix}"
worker_claim_response="$(curl -fsS -X POST "$base_url/v1/projects/$project_id/workers/claim" \
  -H "Authorization: Bearer $project_token" -H "Content-Type: application/json" \
  -d "$(jq -n --arg id "$worker_id" '{worker_id:$id,lease_seconds:300}')")"
worker_claimed_job_id="$(jq -er '.job.id' <<<"$worker_claim_response")"
worker_lease_token="$(jq -er '.job.lease_token' <<<"$worker_claim_response")"
test "$worker_claimed_job_id" = "$job_id"

worker_payload="USH worker artifact read-back; bytes and lease must be verified."
printf '%s' "$worker_payload" > "$tmp/worker-payload"
worker_expected_sha="$(sha256sum "$tmp/worker-payload" | awk '{print $1}')"
worker_upload_response="$(curl -fsS -X POST "$base_url/v1/worker/projects/$project_id/jobs/$job_id/artifacts" \
  -H "X-USH-Worker-ID: $worker_id" -H "X-USH-Lease-Token: $worker_lease_token" \
  -H "Content-Type: application/octet-stream" -H "X-Artifact-Type: worker_result" \
  -H "X-Artifact-Idempotency-Key: worker-download-${suffix}" \
  --data-binary "@$tmp/worker-payload")"
worker_artifact_id="$(jq -er '.artifact_id' <<<"$worker_upload_response")"
worker_actual_sha="$(jq -er '.sha256' <<<"$worker_upload_response")"
worker_actual_size="$(jq -er '.size_bytes' <<<"$worker_upload_response")"
test "$worker_actual_sha" = "$worker_expected_sha"
test "$worker_actual_size" = "$(wc -c < "$tmp/worker-payload" | tr -d ' ')"

phase="download worker artifact and verify lease headers"
echo "Artifact smoke phase: $phase"
worker_download_status="$(curl -sS -o "$tmp/worker-download" -D "$tmp/worker-headers" -w '%{http_code}' \
  -H "X-USH-Worker-ID: $worker_id" -H "X-USH-Lease-Token: $worker_lease_token" \
  "$base_url/v1/worker/projects/$project_id/jobs/$job_id/artifacts/$worker_artifact_id")"
echo "Worker artifact download HTTP status: $worker_download_status"
test "$worker_download_status" = "200"
cmp -s "$tmp/worker-payload" "$tmp/worker-download"
grep -qi "^x-artifact-sha256: $worker_expected_sha" "$tmp/worker-headers"
grep -qi '^content-disposition: attachment' "$tmp/worker-headers"
grep -qi '^x-content-type-options: nosniff' "$tmp/worker-headers"
grep -qi '^cache-control: private, no-store' "$tmp/worker-headers"
grep -qi '^content-type: application/octet-stream' "$tmp/worker-headers"

phase="authorization and tenant isolation assertions"
echo "Artifact smoke phase: $phase"
worker_unauthorized_status="$(curl -sS -o "$tmp/worker-unauthorized" -w '%{http_code}' \
  "$base_url/v1/worker/projects/$project_id/jobs/$job_id/artifacts/$worker_artifact_id")"
test "$worker_unauthorized_status" = "401"
worker_wrong_lease_status="$(curl -sS -o "$tmp/worker-wrong-lease" -w '%{http_code}' \
  -H "X-USH-Worker-ID: $worker_id" -H "X-USH-Lease-Token: 00000000-0000-4000-8000-000000000000" \
  "$base_url/v1/worker/projects/$project_id/jobs/$job_id/artifacts/$worker_artifact_id")"
test "$worker_wrong_lease_status" = "404"
worker_cross_project_status="$(curl -sS -o "$tmp/worker-cross-project" -w '%{http_code}' \
  -H "X-USH-Worker-ID: $worker_id" -H "X-USH-Lease-Token: $worker_lease_token" \
  "$base_url/v1/worker/projects/$other_project_id/jobs/$job_id/artifacts/$worker_artifact_id")"
test "$worker_cross_project_status" = "404"

unauthorized_status="$(curl -sS -o "$tmp/unauthorized" -w '%{http_code}' "$base_url/v1/projects/$project_id/artifacts/$artifact_id")"
test "$unauthorized_status" = "401"
viewer_status="$(curl -sS -o "$tmp/viewer" -w '%{http_code}' \
  -H "Authorization: Bearer $viewer_token" "$base_url/v1/projects/$project_id/artifacts/$artifact_id")"
test "$viewer_status" = "403"
cross_project_status="$(curl -sS -o "$tmp/cross-project" -w '%{http_code}' \
  -H "Authorization: Bearer $other_token" "$base_url/v1/projects/$project_id/artifacts/$artifact_id")"
test "$cross_project_status" = "403"

phase="invalid metadata and content-type assertions"
echo "Artifact smoke phase: $phase"
invalid_type_status="$(curl -sS -o "$tmp/invalid-type" -w '%{http_code}' -X POST \
  "$base_url/v1/projects/$project_id/jobs/$job_id/artifacts" \
  -H "Authorization: Bearer $project_token" -H "Content-Type: application/octet-stream" \
  -H "X-Artifact-Type: ../invalid" --data-binary "@$tmp/payload")"
test "$invalid_type_status" = "422"
invalid_content_status="$(curl -sS -o "$tmp/invalid-content" -w '%{http_code}' -X POST \
  "$base_url/v1/projects/$project_id/jobs/$job_id/artifacts" \
  -H "Authorization: Bearer $project_token" -H "Content-Type: application/" \
  -H "X-Artifact-Type: test-result" --data-binary "@$tmp/payload")"
test "$invalid_content_status" = "415"
task_mismatch_status="$(curl -sS -o "$tmp/task-mismatch" -w '%{http_code}' -X POST \
  "$base_url/v1/projects/$project_id/jobs/$job_id/artifacts" \
  -H "Authorization: Bearer $project_token" -H "Content-Type: application/octet-stream" \
  -H "X-Artifact-Type: test-result" -H "X-Task-ID: 00000000-0000-4000-8000-000000000001" \
  --data-binary "@$tmp/payload")"
test "$task_mismatch_status" = "409"

phase="upload-size-bound assertion"
echo "Artifact smoke phase: $phase"
head -c 2097153 /dev/zero > "$tmp/oversize"
oversize_status="$(curl -sS -o "$tmp/oversize-response" -w '%{http_code}' -X POST \
  "$base_url/v1/projects/$project_id/jobs/$job_id/artifacts" \
  -H "Authorization: Bearer $project_token" -H "Content-Type: application/octet-stream" \
  -H "X-Artifact-Type: test-result" --data-binary "@$tmp/oversize")"
test "$oversize_status" = "413"

phase="project artifact integrity mismatch assertion"
echo "Artifact smoke phase: $phase"
object_key="$prefix/$project_id/jobs/$job_id/$artifact_id"
printf 'corrupted artifact bytes' > "$tmp/corrupt"
docker cp "$tmp/corrupt" "$silo_name:/tmp/corrupt" >/dev/null
docker exec "$silo_name" mcli cp /tmp/corrupt "local/$bucket/$object_key" >/dev/null
integrity_status="$(curl -sS -o "$tmp/integrity" -w '%{http_code}' \
  -H "Authorization: Bearer $project_token" \
  "$base_url/v1/projects/$project_id/artifacts/$artifact_id")"
test "$integrity_status" = "500"
test "$(jq -er '.error' "$tmp/integrity")" = "artifact_integrity_check_failed"

phase="worker artifact integrity mismatch assertion"
echo "Artifact smoke phase: $phase"
worker_object_key="$prefix/$project_id/jobs/$job_id/$worker_artifact_id"
printf 'corrupted worker artifact bytes' > "$tmp/corrupt-worker"
docker cp "$tmp/corrupt-worker" "$silo_name:/tmp/corrupt-worker" >/dev/null
docker exec "$silo_name" mcli cp /tmp/corrupt-worker "local/$bucket/$worker_object_key" >/dev/null
worker_integrity_status="$(curl -sS -o "$tmp/worker-integrity" -w '%{http_code}' \
  -H "X-USH-Worker-ID: $worker_id" -H "X-USH-Lease-Token: $worker_lease_token" \
  "$base_url/v1/worker/projects/$project_id/jobs/$job_id/artifacts/$worker_artifact_id")"
test "$worker_integrity_status" = "500"
test "$(jq -er '.error' "$tmp/worker-integrity")" = "artifact_integrity_check_failed"


phase="prepare a project task for live agent recovery"
echo "Artifact smoke phase: $phase"
command -v psql >/dev/null 2>&1 || { echo "psql is required for the PostgreSQL worker-recovery smoke." >&2; exit 1; }
agent_plan_id="$(python3 -c 'import uuid; print(uuid.uuid4())')"
agent_task_id="$(python3 -c 'import uuid; print(uuid.uuid4())')"
agent_job_key="agent-recovery-smoke-\${suffix}"
psql "$USH_ARTIFACT_SMOKE_DATABASE_URL" -X -v ON_ERROR_STOP=1 -c \
  "INSERT INTO project_plans (id,project_id,version,state,created_by) VALUES ('$agent_plan_id','$project_id',1,'active','agent-recovery-smoke');" >/dev/null
psql "$USH_ARTIFACT_SMOKE_DATABASE_URL" -X -v ON_ERROR_STOP=1 -c \
  "INSERT INTO project_tasks (id,project_id,plan_id,task_key,title) VALUES ('$agent_task_id','$project_id','$agent_plan_id','agent-recovery-\${suffix}','Agent checkpoint recovery smoke');" >/dev/null

phase="enqueue a task-scoped agent job"
echo "Artifact smoke phase: $phase"
agent_job_response="$(curl -fsS -X POST "$base_url/v1/projects/$project_id/jobs" \
  -H "Authorization: Bearer $project_token" -H "Content-Type: application/json" \
  -d "$(jq -n --arg key "$agent_job_key" --arg task "$agent_task_id" '{idempotency_key:$key,job_type:"agent_noop",task_id:$task,agent_role:"coordinator",max_attempts:3}')")"
agent_job_id="$(jq -er '.job_id' <<<"$agent_job_response")"

phase="crash the worker after the first durable checkpoint"
echo "Artifact smoke phase: $phase"
docker run -d --name "$agent_worker_name" --network host \
  --entrypoint /app/ush-worker \
  -e USH_WORKER_DATABASE_URL="$USH_ARTIFACT_SMOKE_DATABASE_URL" \
  -e USH_WORKER_API_BASE_URL="$base_url" \
  -e USH_WORKER_JOB_TYPES=agent_noop \
  -e USH_WORKER_CONCURRENCY=1 \
  -e USH_WORKER_POLL_MS=100 \
  -e USH_WORKER_LEASE_SECONDS=10 \
  -e USH_WORKER_TEST_CRASH_AFTER_AGENT_CHECKPOINT=1 \
  -e USH_ENVIRONMENT=development \
  "$image" >/dev/null
agent_worker_started=1
worker_state="running"
for _ in $(seq 1 60); do
  worker_state="$(docker inspect --format '{{.State.Status}}' "$agent_worker_name" 2>/dev/null || echo missing)"
  if [[ "$worker_state" == "exited" ]]; then break; fi
  sleep 0.25
done
test "$worker_state" = "exited"
worker_exit="$(docker inspect --format '{{.State.ExitCode}}' "$agent_worker_name")"
test "$worker_exit" = "86"

phase="verify receipt and artifact survived the worker crash"
echo "Artifact smoke phase: $phase"
agent_checkpoint_version="$(psql "$USH_ARTIFACT_SMOKE_DATABASE_URL" -X -A -t -v ON_ERROR_STOP=1 -c "SELECT agent_checkpoint_version FROM execution_jobs WHERE project_id='$project_id' AND id='$agent_job_id';" | tr -d '[:space:]')"
agent_checkpoint_phase="$(psql "$USH_ARTIFACT_SMOKE_DATABASE_URL" -X -A -t -v ON_ERROR_STOP=1 -c "SELECT agent_checkpoint->>'phase' FROM execution_jobs WHERE project_id='$project_id' AND id='$agent_job_id';" | tr -d '[:space:]')"
agent_receipt_status="$(psql "$USH_ARTIFACT_SMOKE_DATABASE_URL" -X -A -t -v ON_ERROR_STOP=1 -c "SELECT status FROM execution_tool_receipts WHERE project_id='$project_id' AND job_id='$agent_job_id';" | tr -d '[:space:]')"
agent_artifact_count="$(psql "$USH_ARTIFACT_SMOKE_DATABASE_URL" -X -A -t -v ON_ERROR_STOP=1 -c "SELECT count(*) FROM execution_artifacts WHERE project_id='$project_id' AND job_id='$agent_job_id' AND artifact_type='agent_tool_output' AND content_type='application/json';" | tr -d '[:space:]')"
test "$agent_checkpoint_version" = "1"
test "$agent_checkpoint_phase" = "tool.persisted"
test "$agent_receipt_status" = "completed"
test "$agent_artifact_count" = "1"

phase="expire the old lease and start a fresh worker"
echo "Artifact smoke phase: $phase"
psql "$USH_ARTIFACT_SMOKE_DATABASE_URL" -X -v ON_ERROR_STOP=1 -c \
  "UPDATE execution_jobs SET lease_expires_at=NOW()-INTERVAL '1 second' WHERE project_id='$project_id' AND id='$agent_job_id' AND status='leased';" >/dev/null
docker rm "$agent_worker_name" >/dev/null
agent_worker_started=0
docker run -d --name "$agent_restart_worker_name" --network host \
  --entrypoint /app/ush-worker \
  -e USH_WORKER_DATABASE_URL="$USH_ARTIFACT_SMOKE_DATABASE_URL" \
  -e USH_WORKER_API_BASE_URL="$base_url" \
  -e USH_WORKER_JOB_TYPES=agent_noop \
  -e USH_WORKER_CONCURRENCY=1 \
  -e USH_WORKER_POLL_MS=100 \
  -e USH_WORKER_LEASE_SECONDS=10 \
  -e USH_ENVIRONMENT=development \
  "$image" >/dev/null
agent_restart_worker_started=1

phase="assert restored execution completes exactly once"
echo "Artifact smoke phase: $phase"
agent_job_status="pending"
for _ in $(seq 1 120); do
  agent_job_status="$(psql "$USH_ARTIFACT_SMOKE_DATABASE_URL" -X -A -t -v ON_ERROR_STOP=1 -c "SELECT status FROM execution_jobs WHERE project_id='$project_id' AND id='$agent_job_id';" | tr -d '[:space:]')"
  if [[ "$agent_job_status" == "succeeded" ]]; then break; fi
  sleep 0.5
done
test "$agent_job_status" = "succeeded"
agent_checkpoint_version="$(psql "$USH_ARTIFACT_SMOKE_DATABASE_URL" -X -A -t -v ON_ERROR_STOP=1 -c "SELECT agent_checkpoint_version FROM execution_jobs WHERE project_id='$project_id' AND id='$agent_job_id';" | tr -d '[:space:]')"
agent_checkpoint_phase="$(psql "$USH_ARTIFACT_SMOKE_DATABASE_URL" -X -A -t -v ON_ERROR_STOP=1 -c "SELECT agent_checkpoint->>'phase' FROM execution_jobs WHERE project_id='$project_id' AND id='$agent_job_id';" | tr -d '[:space:]')"
agent_receipt_status="$(psql "$USH_ARTIFACT_SMOKE_DATABASE_URL" -X -A -t -v ON_ERROR_STOP=1 -c "SELECT status FROM execution_tool_receipts WHERE project_id='$project_id' AND job_id='$agent_job_id';" | tr -d '[:space:]')"
agent_artifact_count="$(psql "$USH_ARTIFACT_SMOKE_DATABASE_URL" -X -A -t -v ON_ERROR_STOP=1 -c "SELECT count(*) FROM execution_artifacts WHERE project_id='$project_id' AND job_id='$agent_job_id' AND artifact_type='agent_tool_output' AND content_type='application/json';" | tr -d '[:space:]')"
agent_attempt_count="$(psql "$USH_ARTIFACT_SMOKE_DATABASE_URL" -X -A -t -v ON_ERROR_STOP=1 -c "SELECT attempt_count FROM execution_jobs WHERE project_id='$project_id' AND id='$agent_job_id';" | tr -d '[:space:]')"
test "$agent_checkpoint_version" = "2"
test "$agent_checkpoint_phase" = "completed"
test "$agent_receipt_status" = "completed"
test "$agent_artifact_count" = "1"
test "$agent_attempt_count" = "2"
docker rm -f "$agent_restart_worker_name" >/dev/null
agent_restart_worker_started=0

echo "Live agent recovery smoke passed: worker crash after checkpoint v1, lease expiry/reassignment, exact artifact restore, checkpoint v2 CAS, one completed receipt/artifact, and successful job completion."

echo "S3-compatible artifact API smoke passed: project/worker upload-download SHA-256, lease/project isolation, private headers, validation, size bounds and integrity mismatch."
