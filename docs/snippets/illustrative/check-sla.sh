#!/bin/sh
set -eu

GATEWAY_URL="<gateway-url>"
PROJECT_SLUG="<project-slug>"
: "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/hr-onboarding-agent/api"

# 200 within the SLA, 504 when more than sla_days have passed between case_opened_at and now_iso.
curl -sS -X POST "$BASE/stages/sla-check" \
  -H "authorization: Bearer $OPERATOR_TOKEN" \
  -H "content-type: application/json" \
  -d "{\"record_id\":\"<record-id>\",\"case_opened_at\":\"2026-01-01T00:00:00Z\",\"sla_days\":14,\"now_iso\":\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}"
