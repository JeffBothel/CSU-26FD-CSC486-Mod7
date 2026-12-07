#!/usr/bin/env bash
set -euo pipefail

: "${FOUNDRY_PROJECT_ENDPOINT:?FOUNDRY_PROJECT_ENDPOINT must be set}"

for attempt in {1..61}; do
  if result=$(az rest \
    --method get \
    --url "${FOUNDRY_PROJECT_ENDPOINT%/}/agents?api-version=v1" \
    --resource "https://ai.azure.com" \
    --only-show-errors \
    --output none 2>&1); then
    printf 'Foundry project permissions are ready.\n'
    exit 0
  fi

  if [[ "$result" == *"ForbiddenByFirewall"* || "$result" == *"PublicNetworkAccessDisabled"* ]] ||
    [[ "$result" != *"Forbidden"* && "$result" != *"403"* ]]; then
    printf '%s\n' "$result" >&2
    exit 1
  fi

  if (( attempt == 61 )); then
    printf 'Timed out after 10 minutes waiting for Foundry project permissions.\n%s\n' "$result" >&2
    exit 1
  fi

  printf 'Waiting for Foundry RBAC propagation (attempt %s/61).\n' "$attempt"
  sleep 10
done
