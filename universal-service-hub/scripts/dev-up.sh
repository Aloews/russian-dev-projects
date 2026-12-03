#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

command -v docker >/dev/null 2>&1 || { echo "Docker is required." >&2; exit 1; }
docker compose version >/dev/null 2>&1 || { echo "Docker Compose v2 is required." >&2; exit 1; }
command -v openssl >/dev/null 2>&1 || { echo "OpenSSL is required to generate local credentials." >&2; exit 1; }
command -v curl >/dev/null 2>&1 || { echo "curl is required for the startup check." >&2; exit 1; }

if [[ -L .env.local ]]; then
  echo "Refusing to read a symlinked .env.local file." >&2
  exit 1
fi
if [[ ! -f .env.local ]]; then
  (umask 077; : > .env.local)
fi
chmod 600 .env.local
USH_API_TOKEN="$(sed -n 's/^USH_API_TOKEN=//p' .env.local | tail -n 1)"
USH_DB_PASSWORD="$(sed -n 's/^USH_DB_PASSWORD=//p' .env.local | tail -n 1)"
USH_WORKER_DB_PASSWORD="$(sed -n 's/^USH_WORKER_DB_PASSWORD=//p' .env.local | tail -n 1)"
USH_WORKER_ROLE="$(sed -n 's/^USH_WORKER_ROLE=//p' .env.local | tail -n 1)"
USH_WORKER_PROJECT_ID="$(sed -n 's/^USH_WORKER_PROJECT_ID=//p' .env.local | tail -n 1)"
if [[ -z "$USH_API_TOKEN" || -z "$USH_DB_PASSWORD" ]]; then
  umask 077
  api_token="$(openssl rand -hex 32)"
  db_password="$(openssl rand -hex 32)"
  worker_db_password="${USH_WORKER_DB_PASSWORD:-$(openssl rand -hex 32)}"
  worker_role="${USH_WORKER_ROLE:-ush_worker_local}"
  worker_project_id="${USH_WORKER_PROJECT_ID:-local-dev}"
  rate_limit="$(sed -n 's/^USH_RATE_LIMIT_PER_MINUTE=//p' .env.local | tail -n 1)"
  port_from_file="$(sed -n 's/^PORT=//p' .env.local | tail -n 1)"
  cat > .env.local <<EOF
USH_API_TOKEN=$api_token
USH_DB_PASSWORD=$db_password
USH_WORKER_DB_PASSWORD=$worker_db_password
USH_WORKER_ROLE=$worker_role
USH_WORKER_PROJECT_ID=$worker_project_id
USH_RATE_LIMIT_PER_MINUTE=${rate_limit:-120}
PORT=${port_from_file:-8000}
EOF
elif [[ -z "$USH_WORKER_DB_PASSWORD" ]]; then
  umask 077
  USH_WORKER_DB_PASSWORD="$(openssl rand -hex 32)"
  printf '\nUSH_WORKER_DB_PASSWORD=%s\n' "$USH_WORKER_DB_PASSWORD" >> .env.local
fi
chmod 600 .env.local

USH_API_TOKEN="$(sed -n 's/^USH_API_TOKEN=//p' .env.local | tail -n 1)"
USH_DB_PASSWORD="$(sed -n 's/^USH_DB_PASSWORD=//p' .env.local | tail -n 1)"
USH_WORKER_DB_PASSWORD="$(sed -n 's/^USH_WORKER_DB_PASSWORD=//p' .env.local | tail -n 1)"
USH_WORKER_ROLE="$(sed -n 's/^USH_WORKER_ROLE=//p' .env.local | tail -n 1)"
USH_WORKER_PROJECT_ID="$(sed -n 's/^USH_WORKER_PROJECT_ID=//p' .env.local | tail -n 1)"
if [[ -z "$USH_WORKER_ROLE" ]]; then
  USH_WORKER_ROLE="ush_worker_local"
  printf 'USH_WORKER_ROLE=%s\n' "$USH_WORKER_ROLE" >> .env.local
fi
if [[ -z "$USH_WORKER_PROJECT_ID" ]]; then
  USH_WORKER_PROJECT_ID="local-dev"
  printf 'USH_WORKER_PROJECT_ID=%s\n' "$USH_WORKER_PROJECT_ID" >> .env.local
fi
PORT="${PORT:-$(sed -n 's/^PORT=//p' .env.local | tail -n 1)}"
PORT="${PORT:-8000}"
if [[ ! "$PORT" =~ ^[0-9]{1,5}$ ]]; then
  echo "PORT must be an integer from 1 to 65535." >&2
  exit 1
fi
PORT="$((10#$PORT))"
if (( PORT < 1 || PORT > 65535 )); then
  echo "PORT must be an integer from 1 to 65535." >&2
  exit 1
fi
export PORT
if [[ ! "$USH_API_TOKEN" =~ ^[A-Za-z0-9_-]{32,}$ || ! "$USH_DB_PASSWORD" =~ ^[A-Za-z0-9_-]{32,}$ || ! "$USH_WORKER_DB_PASSWORD" =~ ^[A-Za-z0-9_-]{32,}$ ]]; then
  echo "Local .env.local must contain safe API, database and worker database credentials of at least 32 characters." >&2
  echo "Remove the local .env.local and rerun this script to generate new values." >&2
  exit 1
fi
if [[ ! "$USH_WORKER_ROLE" =~ ^ush_worker_[a-z0-9_]{1,48}$ ]]; then
  echo "USH_WORKER_ROLE must match ush_worker_<lowercase identifier> and fit PostgreSQL's role-name limit." >&2
  exit 1
fi
if [[ ! "$USH_WORKER_PROJECT_ID" =~ ^[A-Za-z0-9._-]{1,80}$ ]]; then
  echo "USH_WORKER_PROJECT_ID must be a valid project identifier (1-80 safe characters)." >&2
  exit 1
fi
export USH_API_TOKEN USH_DB_PASSWORD USH_WORKER_DB_PASSWORD USH_WORKER_ROLE USH_WORKER_PROJECT_ID

compose_up() {
  local -a command=(docker compose --env-file .env.local -f compose.yml up -d)
  if [[ "${USH_SKIP_BUILD:-0}" != "1" ]]; then
    command=(docker compose --env-file .env.local -f compose.yml up --build -d)
  fi

  local status=0
  if "${command[@]}"; then
    return 0
  else
    status=$?
    echo "Universal Service Hub Compose startup failed; collecting container diagnostics." >&2
    docker compose --env-file .env.local -f compose.yml ps -a >&2 || true
    docker compose --env-file .env.local -f compose.yml logs --no-color --tail=250 postgres worker-role-init hub worker-tenant-init worker >&2 || true
    return "$status"
  fi
}

compose_up

base_url="http://127.0.0.1:${PORT:-8000}"
ready=0
for ((attempt = 1; attempt <= 60; attempt++)); do
  if curl -fsS "$base_url/readyz" >/dev/null; then
    ready=1
    break
  fi
  sleep 2
done

if [[ "$ready" -ne 1 ]]; then
  docker compose --env-file .env.local -f compose.yml logs --no-color hub postgres
  echo "Universal Service Hub did not become ready." >&2
  exit 1
fi

unauthorized_status="$(curl -sS -o /dev/null -w '%{http_code}' "$base_url/v1/providers")"
[[ "$unauthorized_status" == "401" ]] || {
  echo "Expected unauthenticated API request to return 401; received $unauthorized_status." >&2
  exit 1
}

curl -fsS -H "Authorization: Bearer $USH_API_TOKEN" "$base_url/v1/providers" >/dev/null

echo "Universal Service Hub is running at $base_url"
echo "Health: $base_url/healthz"
echo "Readiness: $base_url/readyz"
echo "Root API token is stored only in $ROOT/.env.local (mode 0600); it was not printed."
