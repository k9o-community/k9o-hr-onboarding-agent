#!/bin/sh
set -eu

GATEWAY_URL="<gateway-url>"
PROJECT_SLUG="<project-slug>"
: "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/hr-onboarding-agent/api"
RECORD_ID="<record-id>"

# action: approved, edited or rejected.
curl -sS -X POST "$BASE/stages/manager-handoff/review" \
  -H "authorization: Bearer $OPERATOR_TOKEN" \
  -H "content-type: application/json" \
  -d "{\"record_id\":\"$RECORD_ID\",\"action\":\"approved\"}"
