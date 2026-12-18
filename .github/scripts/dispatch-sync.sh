#!/usr/bin/env bash
# Sends a repository_dispatch to the monorepo so it syncs posts into the database.
# Inputs (environment): MONOREPO_DISPATCH_TOKEN, GITHUB_SHA, SYNC_ENVIRONMENT (optional).
# Usage: dispatch-sync.sh [--dry-run]
set -euo pipefail

DRY_RUN=false
if [ "${1:-}" = "--dry-run" ]; then
  DRY_RUN=true
elif [ -n "${1:-}" ]; then
  echo "error: unknown argument '$1'" >&2
  exit 2
fi

REPO="neo4j-graphacademy/monorepo"
URL="https://api.github.com/repos/${REPO}/dispatches"

environment="${SYNC_ENVIRONMENT:-}"
if [ -z "$environment" ]; then
  environment="development"
  echo "SYNC_ENVIRONMENT is unset or empty, defaulting to development"
fi
case "$environment" in
  development | production) ;;
  *)
    echo "error: SYNC_ENVIRONMENT must be 'development' or 'production'" >&2
    exit 1
    ;;
esac

sha="${GITHUB_SHA:-}"
if ! [[ "$sha" =~ ^[0-9a-f]{40}$ ]]; then
  echo "error: GITHUB_SHA must be a full 40-character lowercase hex commit sha" >&2
  exit 1
fi

payload=$(jq -cn --arg sha "$sha" --arg env "$environment" \
  '{event_type: "contributions-merged", client_payload: {sha: $sha, environment: $env}}')

if [ "$DRY_RUN" = true ]; then
  echo "environment: $environment"
  echo "url: $URL"
  echo "payload: $payload"
  exit 0
fi

if [ -z "${MONOREPO_DISPATCH_TOKEN:-}" ]; then
  echo "error: secret MONOREPO_DISPATCH_TOKEN is not set. Create a fine-grained token with contents:write on ${REPO} and add it as a repository secret." >&2
  exit 1
fi

body_file=$(mktemp)
trap 'rm -f "$body_file"' EXIT

# The Authorization header is passed on stdin so the token never appears in argv.
status=$(printf 'header = "Authorization: Bearer %s"\n' "$MONOREPO_DISPATCH_TOKEN" |
  curl --silent --show-error --config - \
    --request POST \
    --header "Accept: application/vnd.github+json" \
    --header "X-GitHub-Api-Version: 2022-11-28" \
    --data "$payload" \
    --output "$body_file" \
    --write-out '%{http_code}' \
    "$URL") || {
  echo "error: request to ${URL} failed" >&2
  exit 1
}

echo "HTTP status: $status"
if [ -s "$body_file" ]; then
  echo "Response body:"
  cat "$body_file"
  echo
fi

if [ "$status" != "204" ]; then
  echo "error: expected HTTP 204 from repository_dispatch, got ${status}" >&2
  exit 1
fi

echo "Dispatched contributions-merged for ${sha} (${environment})"
