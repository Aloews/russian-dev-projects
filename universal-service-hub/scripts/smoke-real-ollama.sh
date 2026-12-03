#!/usr/bin/env bash
set -euo pipefail

: "\${USH_API_TOKEN:?USH_API_TOKEN is required}"
: "\${USH_WORKER_DB_PASSWORD:?USH_WORKER_DB_PASSWORD is required}"

model="\${USH_REAL_MODEL_NAME:-qwen2.5-coder:1.5b}"
ollama_container="ush-real-ollama"
api_container="ush-r0-real-api"
worker_container="ush-r0-real-worker"
api_port="\${USH_REAL_MODEL_API_PORT:-18002}"
base_url="http://127.0.0.1:\${api_port}"

cleanup() {
  docker rm -f "$worker_container" "$api_container" "$ollama_container" >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo "::add-mask::$USH_API_TOKEN"
echo "::add-mask::$USH_WORKER_DB_PASSWORD"

docker run -d --rm --name "$ollama_container" --network host \
  -e OLLAMA_HOST=127.0.0.1:11434 \
  -e OLLAMA_NO_CLOUD=1 \
  ollama/ollama:0.40.19 >/dev/null

ollama_ready=0
for attempt in $(seq 1 60); do
  if curl -fsS http://127.0.0.1:11434/api/version >/dev/null; then
    ollama_ready=1
    break
  fi
  sleep 2
done
if [ "$ollama_ready" -ne 1 ]; then
  docker logs "$ollama_container"
  echo "Ollama did not become ready"
  exit 1
fi

echo "Pulling real local model: $model"
docker exec "$ollama_container" ollama pull "$model"

docker run -d --rm --name "$api_container" --network host \
  -e USH_API_TOKEN="$USH_API_TOKEN" \
  -e USH_DATABASE_URL="postgres://ush:ush-test-password@127.0.0.1:5432/ush_test" \
  -e USH_RATE_LIMIT_PER_MINUTE=1000 \
  -e USH_LOCAL_MODEL_URL="http://127.0.0.1:11434" \
  -e USH_LOCAL_MODEL_NAME="$model" \
  -e PORT="$api_port" \
  universal-service-hub:test >/dev/null

api_ready=0
for attempt in $(seq 1 30); do
  if curl -fsS "$base_url/readyz" >/dev/null; then
    api_ready=1
    break
  fi
  sleep 2
done
if [ "$api_ready" -ne 1 ]; then
  docker logs "$api_container"
  exit 1
fi

curl_admin() {
  curl "$@" \
    -H "Authorization: Bearer $USH_API_TOKEN" \
    -H "Content-Type: application/json"
}

project_id="r0-real-model-project"
curl_admin -fsS -X POST "$base_url/v1/projects" \
  -d "{\"id\":\"$project_id\",\"name\":\"R0 real model smoke\",\"allowed_capabilities\":[\"ai.chat\"],\"allowed_provider_ids\":[]}" >/dev/null

owner=$(curl_admin -fsS -X POST "$base_url/v1/projects/$project_id/tokens" \
  -d '{"name":"real-model-owner","role":"owner"}')
owner_token=$(printf '%s' "$owner" | jq -r '.token')
echo "::add-mask::$owner_token"

curl_owner() {
  curl "$@" \
    -H "Authorization: Bearer $owner_token" \
    -H "Content-Type: application/json"
}

task_body='{"title":"Generate a bounded Axum README","description":"Write a concise, accurate Markdown README for a minimal Rust Axum service. Describe a GET /healthz route, local development, cargo test, and how to verify the endpoint. Store the artifact at artifacts/README.md. Do not claim to have edited files, run commands, or deployed anything.","acceptance_criteria":["A Markdown artifact describes the GET /healthz Axum service and local verification steps.","The plan has a bounded, dependency-ordered set of steps and the worker returns a result for each step.","The completed artifact can be read from PostgreSQL with a matching SHA-256 digest."],"idempotency_key":"r0-real-qwen-0001"}'
task=$(curl_owner -fsS -X POST "$base_url/v1/projects/$project_id/tasks" -d "$task_body")
task_id=$(printf '%s' "$task" | jq -r '.id')
test "$(printf '%s' "$task" | jq -r '.status')" = "draft"

plan_http=$(curl_owner -sS -o /tmp/ush-real-plan.json -w "%{http_code}" \
  -X POST "$base_url/v1/projects/$project_id/tasks/$task_id/plan" -d '{}')
if [ "$plan_http" != "200" ]; then
  cat /tmp/ush-real-plan.json
  docker logs "$ollama_container"
  exit 1
fi
jq -e '.status == "planned" and .plan.model == "'"$model"'" and (.plan.steps | length >= 1)' \
  /tmp/ush-real-plan.json >/dev/null

curl_owner -fsS -X POST \
  "$base_url/v1/projects/$project_id/tasks/$task_id/budget-approval" \
  -d '{"approved":true,"max_spend_micros":1000000,"currency":"USD"}' \
  | jq -e '.status == "approved" and .budget.currency == "USD" and .budget.max_spend_micros == 1000000' >/dev/null

docker run -d --rm --name "$worker_container" --network host \
  -e USH_WORKER_DATABASE_URL="postgres://ush_worker:$USH_WORKER_DB_PASSWORD@127.0.0.1:5432/ush_test" \
  -e USH_LOCAL_MODEL_URL="http://127.0.0.1:11434" \
  -e USH_LOCAL_MODEL_NAME="$model" \
  -e USH_WORKER_LEASE_SECONDS=180 \
  -e USH_RUNTIME_ROLE=worker \
  universal-service-hub:test >/dev/null

succeeded=0
for attempt in $(seq 1 90); do
  task_state=$(curl_owner -fsS "$base_url/v1/projects/$project_id/tasks/$task_id")
  task_status=$(printf '%s' "$task_state" | jq -r '.status')
  if [ "$task_status" = "succeeded" ]; then
    succeeded=1
    break
  fi
  if [ "$task_status" = "failed" ]; then
    printf '%s\n' "$task_state"
    docker logs "$worker_container"
    docker logs "$ollama_container"
    exit 1
  fi
  sleep 2
done

if [ "$succeeded" -ne 1 ]; then
  printf '%s\n' "$task_state"
  docker logs "$worker_container"
  docker logs "$ollama_container"
  echo "Real local-model worker did not complete within the smoke window"
  exit 1
fi

printf '%s' "$task_state" \
  | jq -e '.status == "succeeded"
      and .actual_cost_micros == 0
      and .attempt_count >= 1
      and .execution_summary != null
      and (.artifacts | length >= 1)' >/dev/null

artifact_id=$(printf '%s' "$task_state" | jq -r '.artifacts[0].id')
artifact=$(curl_owner -fsS \
  "$base_url/v1/projects/$project_id/tasks/$task_id/artifacts/$artifact_id")
printf '%s' "$artifact" | jq -e '.path == "artifacts/README.md" and .content_type == "text/markdown" and (.content | length > 100 and contains("healthz"))' >/dev/null

printf '%s' "$artifact" | jq -r '.content' > /tmp/ush-real-artifact.md
artifact_sha=$(printf '%s' "$artifact" | jq -r '.sha256')
actual_sha=$(sha256sum /tmp/ush-real-artifact.md | cut -d' ' -f1)
test "$artifact_sha" = "$actual_sha"

after_reload=$(curl_owner -fsS "$base_url/v1/projects/$project_id/tasks/$task_id")
printf '%s' "$after_reload" \
  | jq -e '.status == "succeeded" and (.artifacts | length >= 1)' >/dev/null

echo "Real local Ollama model $model generated a plan, completed an approved task, and persisted a readable SHA-256-verified PostgreSQL artifact."
