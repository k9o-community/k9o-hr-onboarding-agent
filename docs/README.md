# HR Onboarding Agent

HR Onboarding Agent keeps the state of a new hire's onboarding case on an eight-stage pipeline, from `offer_accepted` to `complete`. Your callers send it the events and results of onboarding (a form submitted, identity verified, a background-check result, documents signed, accounts provisioned), and it records each as a proposal that an admin approves in the platform approval queue. It can also draft a welcome message with a platform-hosted model. It calls no outside system and is for operators and developers who run onboarding on a Kilimanjaro project.

This page is for evaluators and integrators. The [usage guide](usage-guide.md) walks the daily tasks and the [API reference](api-reference.md) lists every route, setting and error.

## Contents

1. [Quick start](#1-quick-start)
2. [What it does and does not do](#2-what-it-does-and-does-not-do)
3. [Requirements](#3-requirements)
4. [Install and configure](#4-install-and-configure)
5. [Troubleshooting](#5-troubleshooting)
6. [What it stores and where it sends data](#6-what-it-stores-and-where-it-sends-data)
7. [Limits](#7-limits)
8. [Placeholders](#8-placeholders)
9. [Where to go next](#9-where-to-go-next)

## 1. Quick start

Check these before you call a route. The first call is [`POST /events`](api-reference.md#post-events). A case opens with `event_type` `paperless.form_submitted` and your `record_id` (1 to 128 characters), both required, and a `payload.jurisdiction` that is on the install setting `enabled_jurisdictions` (an event that names none is refused). The optional `payload.start_date` is a date, `YYYY-MM-DD`.

- The extension is installed and enabled in the project.
- You hold an operator token with PROJECT_EDITOR or higher in that project. Reads need PROJECT_VIEWER, and erasing needs PROJECT_ADMIN.
- An admin can approve changes in the platform approval queue. Every change answers with a `pending_change_id`, and a read answers 404 until an admin approves the first proposal.
- The collection `hr_onboarding_records`, which the extension proposes snapshots into and reads them from, exists in the project.
- You have filled the placeholders in section 8: `<gateway-url>`, `<project-slug>`, `<record-id>` and your operator token. The snippets in `snippets/illustrative/` read the token from `K9O_OPERATOR_TOKEN`, the shell snippets from `OPERATOR_TOKEN`.

After the first call, read the case with [`GET /pipeline/<record-id>`](api-reference.md#get-pipelinerecord-id) once an admin has approved it. The [usage guide](usage-guide.md) walks these steps.

Set `K9O_GATEWAY_URL`, `K9O_PROJECT_SLUG` and `K9O_OPERATOR_TOKEN` ([Placeholders](#8-placeholders)), then make the first call:

Illustrative: shows the shape of the call. Replace the placeholders for your project.

```sh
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
```

Next: the [usage guide](usage-guide.md) and the [snippets](snippets/).

## 2. What it does and does not do

It does:

- Keep one case per `record_id` (conventionally the new hire's platform user id) on the stages `offer_accepted`, `form_submitted`, `identity_verified`, `background_check_passed`, `documents_collected`, `accounts_provisioned`, `first_week_scheduled` and `complete`. A case only moves forward, one stage at a time.
- Take an event from your caller (`POST /events`) and propose the next snapshot of the case. An event that is not the next stage (out of order, repeated or skipping a stage) proposes an anomaly code instead; it is not an error.
- Record a background-check result (`clean`, `flag` or `fail`), check that every required document is signed, and record a manager's review of a welcome draft.
- Draft a welcome email with `phi-3-mini` for a case at `accounts_provisioned`. The model is not given a name or an email; the draft greets `{{firstName}}`.
- Evaluate an SLA deadline from four values you send (`POST /stages/sla-check`). It reads and stores nothing.
- Once a day, when an admin has turned it on, flag open cases that are past their deadline (`POST /schedules/sla-check`, called by the platform's scheduler). It is off by default (section 4).
- Queue every change as a proposal. Nothing is stored until an admin approves it in the platform approval queue.
- Read a case or a list of cases from the latest approved snapshots, and erase every approved snapshot of one case (`DELETE /pipeline/<record-id>/records`, PROJECT_ADMIN).
- Show a read-only page in the Console at `/extensions/hr-onboarding-agent/*`: the cases by stage (`GET /pipeline`, with a stage filter and Show more) and a lookup of one case by id (`GET /pipeline/<record-id>`, with its flags and welcome draft). The page makes only those two reads, as the signed-in operator, and links to Approvals and the Audit log. It changes nothing: every change stays a proposal that an admin decides in Approvals.

It does not:

- Collect the new hire's form, verify an identity (no document reading, no face match), call a background-check vendor, hold or check a document, or create an account in any tool. Your caller does that and reports the outcome in a request; the agent records the outcome, and for an identity step only the optional face-match confidence and threshold your caller reports, which decide whether the match goes to review.
- Receive a webhook or subscribe to an event. Every route is called by an operator token.
- Decline anyone. A failed background check returns the disposition `auto_decline` and records an anomaly; nothing else happens.
- Alert a manager or a compliance officer. A breached SLA is a `504` answer and nothing else.
- Track a tool of its own. On `accounts.provisioned` it compares the labels your caller reports in `payload.provisioned_tools` with the install setting `expected_tools`, which an admin sets; the request never supplies that set. A non-empty `failed_tools` list is a `207` answer. While `expected_tools` is empty the quorum is not configured and the stage is not proposed.
- Send the welcome message.
- Move a case to `complete`. No route proposes that stage.
- Store a name, work email, address, national id, banking detail, document number or document image.
- Take the model from the request. Every model call uses the install setting `default_inference_model` (`phi-3-mini` until an admin changes it).
- Write events of its own. Its one schedule is the daily deadline check, which does nothing until an admin turns it on.
- Keep an SQL table: the cases collection is its only store (section 6).

## 3. Requirements

| Need | Detail |
|---|---|
| Project | A Kilimanjaro project with the extension installed. |
| Operator token | An operator token for the project. `GET` routes and the SLA check need PROJECT_VIEWER, routes that propose or run the model PROJECT_EDITOR, the erase route PROJECT_ADMIN. The erasure hook and the daily deadline check are called by the platform and take no operator token. |
| Approver | An admin who can approve changes in the platform approval queue. |
| Model | `phi-3-mini`, which the platform hosts, for the welcome draft only. An admin can choose `mistral-7b`, the second compatible model, with the install settings `inference_models_allowlist` and `default_inference_model`; no request selects a model. |
| Vault, external account | None. The extension holds no credential and calls no external system. |
| To run the snippets | `curl`. |

## 4. Install and configure

Install the extension from the catalogue into the project. It declares eight install settings, set by a project admin in the extension's settings. Five of them guard a control, so a change needs a fresh step-up:

| Setting | Type | Default | Effect |
|---|---|---|---|
| `expected_tools` | list of labels, at most 100, each 1 to 32 characters of lowercase letters, digits and hyphens, starting with a letter | empty | The tool labels the `accounts_provisioned` stage waits for. The route reads it on each `accounts.provisioned` event. While it is empty, or when it cannot be read, the quorum is never met and the stage is not proposed. |
| `scheduled_sla_check_enabled` | on or off | off | Turns on the daily deadline check. A change needs a fresh step-up. While it is off, or when it cannot be read, the check does nothing. |
| `onboarding_sla_days` | whole number, 1 to 365 | 30 | Days an onboarding case may stay open before it is flagged. Read only while the daily check is on. A value outside 1 to 365, or not a whole number, stops the check until it is corrected. |
| `enabled_jurisdictions` | list of codes, at most 100, each two capital letters and optionally a hyphen and one to three capital letters or digits | `US-CA` | The jurisdictions a case may be opened for. A case opens only for a jurisdiction on the list: a `paperless.form_submitted` event that names another, or names none, is a `412` and opens nothing. An empty list refuses every such event. The route reads it on every such event. While the setting cannot be read, the event is a `503`. |
| `face_match_confidence_threshold_percent` | whole number, 50 to 100 | 85 | The lowest face-match confidence, in percent, that may advance a case. The route reads it on each `gate.identity_verified` event that reports a face match. A `face_match_threshold` in the event can raise the bar and never lower it. While the setting cannot be read, or is not a whole number from 50 to 100, that event is a `503`. |
| `inference_models_allowlist` | list of `phi-3-mini`, `mistral-7b` | `phi-3-mini` | The models the welcome draft may use. |
| `default_inference_model` | `phi-3-mini` or `mistral-7b` | `phi-3-mini` | The model the welcome draft uses. It must be on the allowed list, or the draft is a `409` and nothing is sent to the model. While either setting cannot be read, or is not valid, the draft is a `503`. |
| `audit_inference_execution_enabled` | on or off | off | When on, each welcome-draft model call tries to emit one audit event with the model, the outcome and the token count. The platform stores no extension audit event yet, so none is written today; a refused emit never changes the draft, and the answer then carries `audit: "failed"`. |

The model is never read from the request body. The settings are read on the request that needs them, so a change applies from the next request.

## 5. Troubleshooting

| You see | Cause | Fix |
|---|---|---|
| `404` `HR_ONBOARDING_AGENT_RECORD_NOT_FOUND` | No snapshot of the case is approved yet, or the id is wrong. Any event other than `paperless.form_submitted` needs an approved case | An admin approves `<pending-change-id>` in the platform approval queue, then send again. |
| `200` but the case did not move | The proposal waits for approval, or the event was out of order and an `out_of_order:<event_type>` anomaly was proposed | Approve the change. Send events in stage order. |
| `422` `HR_ONBOARDING_AGENT_PIPELINE_NON_MONOTONIC_ADVANCE_ATTEMPTED` | A background-check result or a document gate was sent for a case at the wrong approved stage | Approve the earlier proposals first. A result needs `identity_verified`; the document gate needs `background_check_passed`. |
| `207` `HR_ONBOARDING_AGENT_PROVISIONING_TOOL_PARTIAL_FAILURE` | `accounts.provisioned` came with a non-empty `failed_tools`. Nothing was proposed | Fix the tool, then send the event with no `failed_tools`. |
| `503` `HR_ONBOARDING_AGENT_BACKGROUND_CHECK_VENDOR_UNREACHABLE` | The result came with `vendor_reachable: false`. Nothing was proposed | Send the result when the vendor answers. |
| `504` `HR_ONBOARDING_AGENT_SLA_BREACH` | More than `sla_days` days passed between `case_opened_at` and `now_iso` | Act on it. The route alerts nobody. |
| `400` or `412` `HR_ONBOARDING_AGENT_STAGE_PRECONDITION_FAILED` | A welcome draft needs an approved case at `accounts_provisioned` (400); a review needs that stage and a draft (412) | Bring the case to `accounts_provisioned`, draft, approve the draft, then review. |
| `400` `K9O_VALIDATION_ERROR` | A field is missing or out of range. The message names the field | Fix the field named in `error`. |
| `502` `HR_ONBOARDING_AGENT_WRITE_FAILED`, `HR_ONBOARDING_AGENT_READ_FAILED` or `HR_ONBOARDING_AGENT_INFERENCE_FAILED` | A proposal, a read or the model call failed | Send again. Check Approvals first after a write failure. |
| `409` `HR_ONBOARDING_AGENT_ERASE_QUEUED` | An approval policy queued a deletion. The erasure is not complete | Approve the queued change or lift the policy, then call the erase route again. |

The full error list with reasons is in the [API reference](api-reference.md#5-errors).

## 6. What it stores and where it sends data

**Stored.** One collection, `hr_onboarding_records`, holds approved snapshots only. Every proposal is a new full snapshot of the case, so a case has one document per approved change. A case reads as its snapshot with the highest stage, then the newest. A snapshot holds:

| Field | Held |
|---|---|
| `record_id` | Your id for the case. |
| `stage` | One of the eight stages. |
| `start_date` | `YYYY-MM-DD`, or null. |
| `anomalies` | Short codes, no prose: `out_of_order:<event_type>`, `face_match_below_threshold`, `background_check_flagged`, `background_check_failed_auto_decline`, `welcome_rejected`. The last 50 are kept. |
| `welcome_draft` | `subject` and `body` the model wrote, or null. It carries no name or email. |
| `welcome_review` | `approved`, `revised`, `rejected` or null. |
| `updated_at` | ISO 8601 timestamp of the snapshot. |

No name, work email, address, national id, banking detail, document number or document image is stored. There is no retention period: a snapshot stays until you erase the case.

**Subject erasure.** Cases are filed under `record_id`, your own id for the case, which the platform cannot match to a user. When the platform erases a subject it calls the agent's erasure hook (`POST /erasure`). The hook deletes the snapshots whose `record_id` equals the subject id it receives and answers with counts: `deleted`, and `not_found` set to 1 when nothing matched, so an erasure never reads as covered when it matched nothing. Cases filed under another id are erased with `DELETE /pipeline/<record-id>/records`.

The extension keeps no SQL table: the cases collection is the only place it holds data. Earlier versions created three tables (`pipeline_states`, `tool_acks`, `identity_documents`) that no route ever read or wrote; migration `003_drop_unreachable_stores` drops them.

**Sent.** The extension calls no outside host. The welcome draft makes one model call through the gateway to the platform-hosted model the install setting `default_inference_model` names (`phi-3-mini` by default). The prompt holds the case's start date, or a note that it is unknown, and an instruction to greet `{{firstName}}`. No other route calls a model.

## 7. Limits

| Limit | Value |
|---|---|
| `record_id` | 1 to 128 characters |
| `payload.failed_tools` | Up to 10 names of 1 to 64 characters |
| `payload.provisioned_tools` | Up to 100 distinct labels, each 1 to 32 characters: lowercase letters, digits and hyphens |
| `expected_tools` setting | Up to 100 distinct labels, each 1 to 32 characters: lowercase letters, digits and hyphens, starting with a letter |
| Daily deadline check | Pages of 200 snapshots, at most 5 pages, at most 50 proposals and a 20 second budget per run; a case is flagged when it has been open more than `onboarding_sla_days` days (30 when not set) |
| `required_docs`, `signed_docs` | Up to 100 ids of 1 to 128 characters; `required_docs` holds at least 1 |
| `sla_days` | 1 to 3650 |
| Welcome draft | Subject 120 characters, body 4000 characters |
| Anomalies per snapshot | 50 |
| List page size | 1 to 500, default 50 |
| Snapshots read by one list or one case read | 1000 |
| Erase | Up to 5000 snapshots per call, deleted in pages of 100. Call again to continue |
| Rate limit | The extension sets none |

## 8. Placeholders

Placeholders used in this folder:

| Placeholder | Meaning |
|---|---|
| `<gateway-url>` | The base address of your Kilimanjaro gateway. |
| `<project-slug>` | The slug of your project. |
| `<operator-token>` | An operator token for the project, sent as `Authorization: Bearer <operator-token>`. The snippets read it from the `K9O_OPERATOR_TOKEN` environment variable and the shell snippets from `OPERATOR_TOKEN`. It is the access token from a Console sign-in or from CLI device login. A personal access token is refused. |
| `<record-id>` | Your id for one onboarding case, 1 to 128 characters. |
| `<pending-change-id>` | The `pending_change_id` a route returns; you find it in Approvals. |

All routes are under `<gateway-url>/@<project-slug>/extensions/hr-onboarding-agent/api`.

The snippets read these environment variables:

| Variable | Value |
|---|---|
| `K9O_GATEWAY_URL` | The value of `<gateway-url>`. |
| `K9O_PROJECT_SLUG` | The value of `<project-slug>`. |
| `K9O_OPERATOR_TOKEN` | An operator token for the project. |

## 9. Where to go next

- [Usage guide](usage-guide.md): open a case, move it through the stages, draft and review the welcome message, check an SLA, and erase a case, task by task.
- [API reference](api-reference.md): every route, table, setting and error.
