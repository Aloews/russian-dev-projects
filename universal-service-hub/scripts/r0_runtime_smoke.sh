#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_TOKEN="ush-ci-token-with-at-least-32-characters"
DATABASE_URL="postgres://ush:ush-test-password@127.0.0.1:5432/ush_test"
CONTAINER="ush-r0-smoke"
FIXTURE_LOG="/tmp/ush-r0-fixture.log"
API="http://127.0.0.1:18001"
FIXTURE_PID=""
RUN_ID="$GITHUB_RUN_ID"

cleanup() {
  result=$?
  if [ "$result" -ne 0 ]; then
    echo "R0 runtime smoke failed; Hub logs follow:" >&2
    docker logs "$CONTAINER" >&2 2>/dev/null || true
    echo "Local protocol fixture log:" >&2
    cat "$FIXTURE_LOG" >&2 2>/dev/null || true
  fi
  docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
  if [ -n "$FIXTURE_PID" ]; then kill "$FIXTURE_PID" >/dev/null 2>&1 || true; fi
  exit "$result"
}
trap cleanup EXIT

docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
python3 tests/local_model_fixture.py >"$FIXTURE_LOG" 2>&1 &
FIXTURE_PID=$!
sleep 1

start_hub() {
  docker run -d --name "$CONTAINER" --network host \
    -e USH_API_TOKEN="$ROOT_TOKEN" \
    -e USH_DATABASE_URL="$DATABASE_URL" \
    -e USH_ENVIRONMENT=development \
    -e USH_SECRET_BACKEND=env \
    -e USH_RATE_LIMIT_PER_MINUTE=1000 \
    -e USH_LOCAL_MODEL_BASE_URL=http://127.0.0.1:18081/v1 \
    -e USH_LOCAL_MODEL_NAME=r0-ci-fixture \
    -e PORT=18001 \
    universal-service-hub:test >/dev/null
}

wait_ready() {
  ready=0
  for attempt in $(seq 1 45); do
    if curl -fsS "$API/readyz" >/dev/null 2>&1; then
      ready=1
      break
    fi
    sleep 1
  done
  if [ "$ready" -ne 1 ]; then
    echo "Hub did not become ready" >&2
    return 1
  fi
}

http_status() {
  curl -sS -o /tmp/ush-r0-response -w "%{http_code}" "$@"
}

start_hub
wait_ready

curl -fsS -D /tmp/ush-r0-root-headers -o /tmp/ush-r0-root.html "$API/"
grep -q "Development Center" /tmp/ush-r0-root.html
grep -qi "content-security-policy:.*script-src 'self'" /tmp/ush-r0-root-headers
curl -fsS -o /tmp/ush-r0-styles.css "$API/assets/styles.css"
grep -q "control-panel" /tmp/ush-r0-styles.css
curl -fsS -o /tmp/ush-r0-app.js "$API/assets/app.js"
if grep -Eq 'localStorage|sessionStorage' /tmp/ush-r0-app.js; then
  echo "Browser UI must not persist bearer credentials" >&2
  exit 1
fi

PROJECT_ONE="r0-primary-$RUN_ID"
PROJECT_TWO="r0-secondary-$RUN_ID"
PROMPT="Private R0 smoke marker for audit redaction."

curl -fsS -X POST "$API/v1/projects" \
  -H "Authorization: Bearer $ROOT_TOKEN" -H "Content-Type: application/json" \
  -d "{\"id\":\"$PROJECT_ONE\",\"name\":\"R0 primary\",\"allowed_capabilities\":[\"ai.chat\"],\"allowed_provider_ids\":[]}" >/dev/null
curl -fsS -X POST "$API/v1/projects" \
  -H "Authorization: Bearer $ROOT_TOKEN" -H "Content-Type: application/json" \
  -d "{\"id\":\"$PROJECT_TWO\",\"name\":\"R0 secondary\",\"allowed_capabilities\":[\"ai.chat\"],\"allowed_provider_ids\":[]}" >/dev/null

OWNER_ONE_RESPONSE=$(curl -fsS -X POST "$API/v1/projects/$PROJECT_ONE/tokens" \
  -H "Authorization: Bearer $ROOT_TOKEN" -H "Content-Type: application/json" \
  -d '{"name":"r0-smoke-owner","role":"owner"}')
OWNER_ONE=$(printf '%s' "$OWNER_ONE_RESPONSE" | jq -r '.token')
OWNER_TWO_RESPONSE=$(curl -fsS -X POST "$API/v1/projects/$PROJECT_TWO/tokens" \
  -H "Authorization: Bearer $ROOT_TOKEN" -H "Content-Type: application/json" \
  -d '{"name":"r0-smoke-owner","role":"owner"}')
OWNER_TWO=$(printf '%s' "$OWNER_TWO_RESPONSE" | jq -r '.token')
VIEWER_RESPONSE=$(curl -fsS -X POST "$API/v1/projects/$PROJECT_ONE/tokens" \
  -H "Authorization: Bearer $ROOT_TOKEN" -H "Content-Type: application/json" \
  -d '{"name":"r0-smoke-viewer","role":"viewer"}')
VIEWER=$(printf '%s' "$VIEWER_RESPONSE" | jq -r '.token')
echo "::add-mask::$OWNER_ONE"
echo "::add-mask::$OWNER_TWO"
echo "::add-mask::$VIEWER"

TASK_BODY=$(jq -n --arg title "R0 persistence and execution smoke" --arg prompt "$PROMPT" \
  '{title:$title,prompt:$prompt,max_steps:3}')
TASK_ID=""
CREATE_RESPONSE=$(curl -fsS -X POST "$API/v1/projects/$PROJECT_ONE/tasks" \
  -H "Authorization: Bearer $OWNER_ONE" -H "Content-Type: application/json" \
  -d "$TASK_BODY")
TASK_ID=$(printf '%s' "$CREATE_RESPONSE" | jq -r '.task.id')
test "$(printf '%s' "$CREATE_RESPONSE" | jq -r '.task.status')" = "planned"
test "$(printf '%s' "$CREATE_RESPONSE" | jq -r '.task.plan.steps | length')" -eq 3

# Read-after-write is a separate HTTP request, not the creation response.
READBACK=$(curl -fsS "$API/v1/projects/$PROJECT_ONE/tasks/$TASK_ID" \
  -H "Authorization: Bearer $OWNER_ONE")
test "$(printf '%s' "$READBACK" | jq -r '.task.status')" = "planned"
test "$(printf '%s' "$READBACK" | jq -r '.task.plan.steps[0].id')" = "analyze"

# No approval and zero budget both prevent execution.
test "$(http_status -X POST "$API/v1/projects/$PROJECT_ONE/tasks/$TASK_ID/execute" \
  -H "Authorization: Bearer $OWNER_ONE")" = "409"
test "$(http_status -X POST "$API/v1/projects/$PROJECT_ONE/tasks/$TASK_ID/approvals" \
  -H "Authorization: Bearer $OWNER_ONE" -H "Content-Type: application/json" \
  -d '{"decision":"approved","budget_usd":0,"note":"must reject"}')" = "422"
curl -fsS -X POST "$API/v1/projects/$PROJECT_ONE/tasks/$TASK_ID/approvals" \
  -H "Authorization: Bearer $OWNER_ONE" -H "Content-Type: application/json" \
  -d '{"decision":"denied","budget_usd":0,"note":"explicit denial smoke"}' >/dev/null
test "$(http_status -X POST "$API/v1/projects/$PROJECT_ONE/tasks/$TASK_ID/execute" \
  -H "Authorization: Bearer $OWNER_ONE")" = "409"

# A different tenant cannot read or approve the task; a viewer can read but cannot create or approve.
test "$(http_status "$API/v1/projects/$PROJECT_ONE/tasks/$TASK_ID" \
  -H "Authorization: Bearer $OWNER_TWO")" = "403"
test "$(http_status -X POST "$API/v1/projects/$PROJECT_ONE/tasks/$TASK_ID/approvals" \
  -H "Authorization: Bearer $OWNER_TWO" -H "Content-Type: application/json" \
  -d '{"decision":"approved","budget_usd":3.00}')" = "403"
test "$(http_status -X POST "$API/v1/projects/$PROJECT_ONE/tasks" \
  -H "Authorization: Bearer $VIEWER" -H "Content-Type: application/json" \
  -d "$TASK_BODY")" = "403"
test "$(http_status "$API/v1/projects/$PROJECT_ONE/tasks" \
  -H "Authorization: Bearer $VIEWER")" = "200"

curl -fsS -X POST "$API/v1/projects/$PROJECT_ONE/tasks/$TASK_ID/approvals" \
  -H "Authorization: Bearer $OWNER_ONE" -H "Content-Type: application/json" \
  -d '{"decision":"approved","budget_usd":1.25,"note":"R0 smoke approval"}' >/dev/null
curl -fsS -X POST "$API/v1/projects/$PROJECT_ONE/tasks/$TASK_ID/execute" \
  -H "Authorization: Bearer $OWNER_ONE" >/dev/null

task_status=""
for attempt in $(seq 1 60); do
  task_status=$(curl -fsS "$API/v1/projects/$PROJECT_ONE/tasks/$TASK_ID" \
    -H "Authorization: Bearer $OWNER_ONE" | jq -r '.task.status')
  case "$task_status" in
    succeeded|failed|blocked) break ;;
  esac
  sleep 1
done
test "$task_status" = "succeeded"

ARTIFACTS=$(curl -fsS "$API/v1/projects/$PROJECT_ONE/tasks/$TASK_ID/artifacts" \
  -H "Authorization: Bearer $OWNER_ONE")
printf '%s' "$ARTIFACTS" | python3 -c '
import hashlib, json, sys
data=json.load(sys.stdin)
assert len(data["items"]) == 1
item=data["items"][0]
assert item["mime_type"] == "text/markdown"
assert item["content"].startswith("# R0 Smoke Artifact")
assert hashlib.sha256(item["content"].encode()).hexdigest() == item["sha256"]
assert item["metadata"]["billable_usd"] == 0
'
DONE=$(curl -fsS "$API/v1/projects/$PROJECT_ONE/tasks/$TASK_ID" \
  -H "Authorization: Bearer $OWNER_ONE")
test "$(printf '%s' "$DONE" | jq -r '.task.actual_billable_usd')" = "0"
test "$(printf '%s' "$DONE" | jq -r '.task.attempts | length')" -eq 1
test "$(http_status "$API/v1/projects/$PROJECT_ONE/tasks/$TASK_ID/artifacts" \
  -H "Authorization: Bearer $OWNER_TWO")" = "403"

AUDIT=$(curl -fsS "$API/v1/audit?limit=100" -H "Authorization: Bearer $ROOT_TOKEN")
if printf '%s' "$AUDIT" | grep -Fq "$PROMPT"; then
  echo "Task prompts must not be copied into audit events" >&2
  exit 1
fi

# Prepare an approved task with a persisted running lease, then restart the runtime.
RECOVERY_BODY=$(jq -n --arg title "R0 worker recovery smoke" --arg prompt "Recover a stale leased task." \
  '{title:$title,prompt:$prompt,max_steps:3}')
RECOVERY_CREATE=$(curl -fsS -X POST "$API/v1/projects/$PROJECT_ONE/tasks" \
  -H "Authorization: Bearer $OWNER_ONE" -H "Content-Type: application/json" \
  -d "$RECOVERY_BODY")
RECOVERY_ID=$(printf '%s' "$RECOVERY_CREATE" | jq -r '.task.id')
test "$(printf '%s' "$RECOVERY_CREATE" | jq -r '.task.status')" = "planned"
curl -fsS -X POST "$API/v1/projects/$PROJECT_ONE/tasks/$RECOVERY_ID/approvals" \
  -H "Authorization: Bearer $OWNER_ONE" -H "Content-Type: application/json" \
  -d '{"decision":"approved","budget_usd":2.00,"note":"recovery fixture approval"}' >/dev/null

docker stop --time 2 "$CONTAINER" >/dev/null
docker rm "$CONTAINER" >/dev/null
python3 - "$RECOVERY_ID" "$PROJECT_ONE" <<'PY'
import asyncio
import sys
import uuid
import asyncpg

task_id, project_id = sys.argv[1:3]
lease_token = "r0-dead-worker-lease"

async def run():
    connection = await asyncpg.connect(
        "postgresql://ush:ush-test-password@127.0.0.1:5432/ush_test"
    )
    try:
        status = await connection.fetchval(
            "SELECT status FROM ush_tasks WHERE id=$1 AND project_id=$2",
            task_id, project_id
        )
        assert status == "approved", status
        await connection.execute(
            """
            UPDATE ush_tasks
            SET status='running', attempt_count=1, lease_owner='crashed-worker',
                lease_token=$1, lease_expires_at=NOW()-INTERVAL '1 second',
                started_at=NOW(), updated_at=NOW()
            WHERE id=$2 AND project_id=$3 AND status='approved'
            """,
            lease_token, task_id, project_id
        )
        await connection.execute(
            """
            INSERT INTO ush_task_attempts
                (id,task_id,project_id,attempt_number,worker_id,lease_token,status,started_at)
            VALUES ($1,$2,$3,1,'crashed-worker',$4,'running',NOW()-INTERVAL '2 minutes')
            """,
            str(uuid.uuid4()), task_id, project_id, lease_token
        )
    finally:
        await connection.close()

asyncio.run(run())
PY

start_hub
wait_ready
recovery_status=""
for attempt in $(seq 1 60); do
  recovery_status=$(curl -fsS "$API/v1/projects/$PROJECT_ONE/tasks/$RECOVERY_ID" \
    -H "Authorization: Bearer $OWNER_ONE" | jq -r '.task.status')
  case "$recovery_status" in
    succeeded|failed|blocked) break ;;
  esac
  sleep 1
done
test "$recovery_status" = "succeeded"
RECOVERY_READ=$(curl -fsS "$API/v1/projects/$PROJECT_ONE/tasks/$RECOVERY_ID" \
  -H "Authorization: Bearer $OWNER_ONE")
printf '%s' "$RECOVERY_READ" | jq -e \
  '.task.attempt_count == 2 and
   .task.attempts[0].status == "interrupted" and
   .task.attempts[1].status == "succeeded" and
   .task.actual_billable_usd == 0' >/dev/null

echo "R0 runtime smoke passed: plan/read-back, approval, non-billable execution, durable artifact, tenant denial, audit redaction and stale-lease recovery."
