#!/bin/sh
set -eu

GATEWAY_URL="<gateway-url>"
PROJECT_SLUG="<project-slug>"
: "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/hr-onboarding-agent/api"
RECORD_ID="<record-id>"

curl -sS -X POST "$BASE/events" \
  -H "authorization: Bearer $OPERATOR_TOKEN" \
  -H "content-type: application/json" \
  -d "{\"event_type\":\"paperless.form_submitted\",\"record_id\":\"$RECORD_ID\",\"payload\":{\"jurisdiction\":\"US-CA\",\"start_date\":\"2027-01-11\"}}"
