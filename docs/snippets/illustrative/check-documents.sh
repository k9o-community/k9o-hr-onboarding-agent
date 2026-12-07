#!/bin/sh
set -eu

GATEWAY_URL="<gateway-url>"
PROJECT_SLUG="<project-slug>"
: "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/hr-onboarding-agent/api"
RECORD_ID="<record-id>"

curl -sS -X POST "$BASE/stages/documents/collected" \
  -H "authorization: Bearer $OPERATOR_TOKEN" \
  -H "content-type: application/json" \
  -d "{\"record_id\":\"$RECORD_ID\",\"required_docs\":[\"i9\",\"w4\"],\"signed_docs\":[\"w4\",\"i9\"]}"
