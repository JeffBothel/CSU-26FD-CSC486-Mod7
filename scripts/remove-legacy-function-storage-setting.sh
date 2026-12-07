#!/usr/bin/env bash
set -euo pipefail

: "${FUNCTION_APP_NAME:?FUNCTION_APP_NAME must be set}"
: "${RESOURCE_GROUP:?RESOURCE_GROUP must be set}"
: "${SUBSCRIPTION_ID:?SUBSCRIPTION_ID must be set}"
: "${STORAGE_ACCOUNT:?STORAGE_ACCOUNT must be set}"

account_name="$(az functionapp config appsettings list \
  --subscription "$SUBSCRIPTION_ID" \
  --resource-group "$RESOURCE_GROUP" \
  --name "$FUNCTION_APP_NAME" \
  --query "[?name=='AzureWebJobsStorage__accountName'].value | [0]" \
  --output tsv \
  --only-show-errors)"
if [[ "$account_name" != "$STORAGE_ACCOUNT" ]]; then
  printf 'The identity-based host storage setting is missing or targets a different account.\n' >&2
  exit 1
fi

setting_count() {
  az functionapp config appsettings list \
    --subscription "$SUBSCRIPTION_ID" \
    --resource-group "$RESOURCE_GROUP" \
    --name "$FUNCTION_APP_NAME" \
    --query "length([?name=='AzureWebJobsStorage'])" \
    --output tsv \
    --only-show-errors
}

count="$(setting_count)"
if [[ "$count" == "1" ]]; then
  az functionapp config appsettings delete \
    --subscription "$SUBSCRIPTION_ID" \
    --resource-group "$RESOURCE_GROUP" \
    --name "$FUNCTION_APP_NAME" \
    --setting-names AzureWebJobsStorage \
    --output none \
    --only-show-errors
  count="$(setting_count)"
fi

if [[ "$count" != "0" ]]; then
  printf 'Failed to remove the legacy AzureWebJobsStorage setting.\n' >&2
  exit 1
fi
printf 'Function host storage is configured for managed identity.\n'
