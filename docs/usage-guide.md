# HR Onboarding Agent: usage guide

This guide is for integrators and operators. Each task starts from an installed extension and ends in a result you can see. The placeholders (`<gateway-url>`, `<project-slug>`, `<record-id>`, `<pending-change-id>`) are defined in the [README](README.md#8-placeholders). The snippets read an operator token from the `K9O_OPERATOR_TOKEN` environment variable, the shell snippets from `OPERATOR_TOKEN`.

Operators reach this extension only through the extension forwarder, signed in with a Console or CLI session. A personal access token is refused.

## Create the collections

An operator creates the documents collection the agent uses before the first call. The extension does not create it.

| Collection | Used for |
|---|---|
| `hr_onboarding_records` | Every case snapshot: proposed (propose grant), read back (read grant) and erased (delete grant). |

In the Console, open Data > Collections and create `hr_onboarding_records`. Until it exists, every route that reads or proposes a snapshot answers `409` `COLLECTION_MISSING` with the collection name in `collection`. The error clears as soon as the collection is created.

## Contents

1. [Open a case and read it back](#1-open-a-case-and-read-it-back)
2. [Move a case through the stages](#2-move-a-case-through-the-stages)
3. [Draft and review the welcome message](#3-draft-and-review-the-welcome-message)
4. [Check an SLA deadline](#4-check-an-sla-deadline)
5. [List cases](#5-list-cases)
6. [Erase a case](#6-erase-a-case)

Two concepts used in every task. First, a change is a proposal. The extension never stores a snapshot itself. It asks the gateway to queue a full new snapshot of the case, answers with a `pending_change_id`, and the snapshot exists for reads only after an admin approves it in the platform approval queue. Second, your caller reports what happened. The extension does not verify an identity, call a background-check vendor, check a document or create an account; your workflow does that and sends the outcome to a route.

## 1. Open a case and read it back

**Goal.** Open an onboarding case for a new hire and read it once it is approved.

**Before you start.** The extension is installed. You have an operator token with PROJECT_EDITOR or higher, and an admin who can approve in the platform approval queue. Choose a `<record-id>`: the new hire's platform user id works.

**Steps.**

1. Call [`POST /events`](api-reference.md#post-events) with `event_type` `paperless.form_submitted` and your `record_id`. Name a `payload.jurisdiction` that is on the install setting `enabled_jurisdictions` (`US-CA` by default); an event that names none, or one not on the list, is refused with a `412` and opens nothing. The optional `payload.start_date` (`YYYY-MM-DD`) is stored as the start date. This is the only event that opens a case.
2. Copy `pending_change_id` from the response. `current_stage` is `offer_accepted` and `stage_advanced` is `false`: the stage moves when the proposal is approved.
3. An admin opens the platform approval queue in the Console, finds the change with your `<pending-change-id>` and approves it.
4. Call [`GET /pipeline/<record-id>`](api-reference.md#get-pipelinerecord-id). Before approval it answers 404.

**Check.** The read answers 200 with `current_stage` `form_submitted`. `created_at` is the time of the case's earliest approved snapshot.

**When it goes wrong.**

- `404` `HR_ONBOARDING_AGENT_RECORD_NOT_FOUND` before approval, or with a wrong id. The message is the same in both cases.
- `400` `K9O_VALIDATION_ERROR` with `payload.start_date must be a date, YYYY-MM-DD`, or with `event_type must be one of ...`: fix the field the message names.
- `502` `HR_ONBOARDING_AGENT_WRITE_FAILED`: the proposal was not queued. Check Approvals before you send again.

**Next.** [Move the case through the stages](#2-move-a-case-through-the-stages).

## 2. Move a case through the stages

**Goal.** Advance a case from `form_submitted` to `accounts_provisioned`.

**Before you start.** Task 1 done. For each step below, an admin approves the proposal before you send the next one, because each step checks the approved stage. To see the stage that follows a stage, run `snippets/illustrative/next-stage.sh` (curl twin: `snippets/illustrative/next-stage.sh`). It answers `from` and `next_stages`.

`snippets/illustrative/next-stage.sh`

Illustrative: shows the shape of the call. Replace the placeholders for your project.
```sh
#!/bin/sh
set -eu

GATEWAY_URL="<gateway-url>"
PROJECT_SLUG="<project-slug>"
: "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/hr-onboarding-agent/api"

curl -sS "$BASE/stages/identity_verified/transitions" -H "authorization: Bearer $OPERATOR_TOKEN"
```

**Steps.**

1. Identity verified. Send `gate.identity_verified` with `snippets/illustrative/send-an-event.sh`. Your workflow ran the verification. If it also ran a face match, add `payload.face_match_confidence` and `payload.face_match_threshold` (both 0 to 1). A confidence below the higher of your threshold and the install setting `face_match_confidence_threshold_percent` (85 percent unless an admin changes it) advances nothing: the answer has no `proposed_stage` and the proposal records the anomaly `face_match_below_threshold`.

   `snippets/illustrative/send-an-event.sh`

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
2. Background check. Send the vendor's result with `snippets/illustrative/record-a-background-check.sh` (curl twin: `snippets/illustrative/record-a-background-check.sh`): `result` is `clean`, `flag` or `fail`, and `vendor_reachable` says whether you got an answer. The case must be at `identity_verified`. `clean` proposes `background_check_passed`; `flag` and `fail` propose an anomaly and leave the stage. The route declines nobody.

   `snippets/illustrative/record-a-background-check.sh`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```sh
   #!/bin/sh
   set -eu

   GATEWAY_URL="<gateway-url>"
   PROJECT_SLUG="<project-slug>"
   : "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

   BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/hr-onboarding-agent/api"
   RECORD_ID="<record-id>"

   curl -sS -X POST "$BASE/stages/background-check/result" \
     -H "authorization: Bearer $OPERATOR_TOKEN" \
     -H "content-type: application/json" \
     -d "{\"record_id\":\"$RECORD_ID\",\"result\":\"clean\",\"vendor_reachable\":true}"
   ```

`action` is `advance` for `clean`, `mc_gate` for `flag` and `auto_decline` for `fail`. Your workflow, and the person who approves, act on it.

3. Documents. Send the ids of the documents you require and the ids that are signed with `snippets/illustrative/check-documents.sh` (curl twin: `snippets/illustrative/check-documents.sh`). The case must be at `background_check_passed`. When one is missing the answer's `decision` is `blocked` and nothing is proposed. When all are signed, `decision` is `advance` and a proposal for `documents_collected` is queued.

   `snippets/illustrative/check-documents.sh`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```sh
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
   ```

4. Accounts. Send `accounts.provisioned` with `snippets/illustrative/send-an-event.sh` once your workflow has created the accounts. The labels the stage waits for are the install setting `expected_tools`, which a project admin sets in the extension's settings before this step (for example `tool-a` and `tool-b`; each label is 1 to 32 characters of lowercase letters, digits and hyphens, starting with a letter, and a set holds up to 100). Name the labels that confirmed in `payload.provisioned_tools`. The request never supplies the expected set. List any tool that failed in `payload.failed_tools`; a non-empty list answers `207` and proposes nothing.

Send the event again with no `failed_tools` once the tools are fixed. When every label of `expected_tools` is provisioned, the answer names `accounts_provisioned` as `proposed_stage`. When a label is missing, `quorum.missing` names it and an anomaly is proposed instead. While `expected_tools` is empty, or cannot be read, the answer says the quorum set is not configured and the stage is not proposed.

**Check.** After each approval, `snippets/illustrative/read-a-case.sh` shows the new `current_stage`. Every anomaly code that was proposed and approved is in `anomalies`.

`snippets/illustrative/read-a-case.sh`

Illustrative: shows the shape of the call. Replace the placeholders for your project.
```sh
#!/bin/sh
set -eu

GATEWAY_URL="<gateway-url>"
PROJECT_SLUG="<project-slug>"
: "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/hr-onboarding-agent/api"
RECORD_ID="<record-id>"

curl -sS "$BASE/pipeline/$RECORD_ID" -H "authorization: Bearer $OPERATOR_TOKEN"
```

**When it goes wrong.**

- An event arrives before its stage: the answer is 200, there is no `proposed_stage`, and an `out_of_order:<event_type>` anomaly is proposed. Send events in stage order, after the earlier proposal is approved.
- `422` `HR_ONBOARDING_AGENT_PIPELINE_NON_MONOTONIC_ADVANCE_ATTEMPTED` from the background-check or document route: the approved stage is not the one the route needs.
- `503` `HR_ONBOARDING_AGENT_BACKGROUND_CHECK_VENDOR_UNREACHABLE`: you sent `vendor_reachable: false`. Nothing was proposed. Send the result when you have it.

**Next.** [Draft the welcome message](#3-draft-and-review-the-welcome-message).

## 3. Draft and review the welcome message

**Goal.** Get a welcome email drafted and record the manager's decision on it.

**Before you start.** The case is approved at `accounts_provisioned`. An operator token with PROJECT_EDITOR or higher.

**Steps.**

1. Run `snippets/illustrative/draft-a-welcome-message.sh` (curl twin: `snippets/illustrative/draft-a-welcome-message.sh`). The model is the one the install setting `default_inference_model` names (`phi-3-mini` unless an admin changes it). It sees only the start date and an instruction to greet `{{firstName}}`. It does not see a name or an email.

   `snippets/illustrative/draft-a-welcome-message.sh`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```sh
   #!/bin/sh
   set -eu

   GATEWAY_URL="<gateway-url>"
   PROJECT_SLUG="<project-slug>"
   : "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

   BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/hr-onboarding-agent/api"
   RECORD_ID="<record-id>"

   curl -sS -X POST "$BASE/messages/welcome/draft" \
     -H "authorization: Bearer $OPERATOR_TOKEN" \
     -H "content-type: application/json" \
     -d "{\"record_id\":\"$RECORD_ID\"}"
   ```
2. An admin approves the draft in the platform approval queue. Read the case: it now holds `welcome_draft`, with `subject` and `body`. Replace `{{firstName}}` in your own sender; the extension sends nothing.
3. Record the manager's decision with `snippets/illustrative/review-a-welcome-draft.sh` (curl twin: `snippets/illustrative/review-a-welcome-draft.sh`). `action` is `approved`, `edited` or `rejected`:

   `snippets/illustrative/review-a-welcome-draft.sh`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```sh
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
   ```

| `action` | `decision` returned | What is proposed |
|---|---|---|
| `approved` | `advance` | The case moves to `first_week_scheduled`, with `welcome_review` `approved`. |
| `edited` | `revise` | `welcome_review` `revised`; the stage stays. |
| `rejected` | `mc_reopen` | `welcome_review` `rejected` and the anomaly `welcome_rejected`; the stage stays. |

4. An admin approves the review proposal in the platform approval queue.

**Check.** `snippets/illustrative/read-a-case.sh` shows `current_stage` `first_week_scheduled` and `welcome_review` `approved`.

`snippets/illustrative/read-a-case.sh`

Illustrative: shows the shape of the call. Replace the placeholders for your project.
```sh
#!/bin/sh
set -eu

GATEWAY_URL="<gateway-url>"
PROJECT_SLUG="<project-slug>"
: "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/hr-onboarding-agent/api"
RECORD_ID="<record-id>"

curl -sS "$BASE/pipeline/$RECORD_ID" -H "authorization: Bearer $OPERATOR_TOKEN"
```

To change what the draft says, send another draft request. The only input you control is the case's start date, which you set with the event in task 1. A new draft clears the earlier review, so it needs a new review.

**When it goes wrong.**

- `400` `HR_ONBOARDING_AGENT_STAGE_PRECONDITION_FAILED` from the draft route: the approved case is not at `accounts_provisioned`.
- `412` `HR_ONBOARDING_AGENT_STAGE_PRECONDITION_FAILED` from the review route: the case has no approved welcome draft, or is not at `accounts_provisioned`. Approve the draft first.
- A draft whose subject is `Welcome aboard` and whose body is unformatted text: the model's answer could not be read as JSON. Do not approve it; draft again.
- `502` `HR_ONBOARDING_AGENT_INFERENCE_FAILED`: the model call failed and nothing was proposed. Draft again.

**Next.** [Check an SLA deadline](#4-check-an-sla-deadline).

## 4. Check an SLA deadline

**Goal.** Find out whether a case has been open longer than your deadline.

**Before you start.** An operator token with PROJECT_VIEWER or higher. The route does not look the case up: you send the four values.

**Steps.**

1. Run `snippets/illustrative/check-sla.sh` (curl twin: `snippets/illustrative/check-sla.sh`) with `case_opened_at` and `now_iso` as ISO 8601 date-times with a zone offset, and `sla_days` from 1 to 3650. Run it from your own scheduler; the extension has none.

   `snippets/illustrative/check-sla.sh`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```sh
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
   ```
2. Within the deadline the answer is `200` with `within_sla` `true`.
3. Past the deadline the answer is `504` `HR_ONBOARDING_AGENT_SLA_BREACH`.

**Check.** The answer changes from `200` to `504` when `now_iso` is more than `sla_days` days after `case_opened_at`.

**When it goes wrong.**

- `400` `K9O_VALIDATION_ERROR` with `case_opened_at must be an ISO 8601 date-time with a zone offset` or `sla_days must be an integer from 1 to 3650`: fix that field. A date without a time, such as `2026-01-10`, is refused.
- You expect an alert: the route sends none. Your scheduler acts on the `504`.

**Next.** [List cases](#5-list-cases).

## 5. List cases

**Goal.** See every case that has an approved snapshot.

**Before you start.** An operator token with PROJECT_VIEWER or higher.

**Steps.**

1. Run `snippets/illustrative/list-cases.sh` (curl twin: `snippets/illustrative/list-cases.sh`). It reads 50 cases at a time, newest first, and follows `next_cursor` until it is absent. Set `limit` (1 to 500) or `stage` to change what a page holds.

   `snippets/illustrative/list-cases.sh`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```sh
   #!/bin/sh
   set -eu

   GATEWAY_URL="<gateway-url>"
   PROJECT_SLUG="<project-slug>"
   : "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

   BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/hr-onboarding-agent/api"

   # Optional query: limit (1 to 500, default 50), stage, cursor (the next_cursor of the previous page).
   curl -sS "$BASE/pipeline?limit=50" -H "authorization: Bearer $OPERATOR_TOKEN"
   ```
2. Pass `next_cursor` back as `cursor`. Treat it as opaque: use a value a previous call returned.

**Check.** Each case appears once, in the shape of the case read. A case with only a pending first proposal is not listed.

**When it goes wrong.**

- `400` `K9O_VALIDATION_ERROR` with `limit must be an integer from 1 to 500`, `stage must be one of ...` or `cursor is not valid`: fix that parameter.
- The list is shorter than expected: one call reads 1000 approved snapshots, and a case has one per approved change. Erase cases you no longer need.

**Next.** [Erase a case](#6-erase-a-case).

## 6. Erase a case

**Goal.** Remove every approved snapshot of one case.

**Before you start.** An operator token with PROJECT_ADMIN. A proposal still waiting for approval is not a snapshot and is not removed; it lands if it is approved later, so decide it in Approvals first.

**Steps.**

1. Run `snippets/illustrative/erase-a-case.sh` (curl twin: `snippets/illustrative/erase-a-case.sh`) with `<record-id>`.

   `snippets/illustrative/erase-a-case.sh`

   Illustrative: shows the shape of the call. Replace the placeholders for your project.
   ```sh
   #!/bin/sh
   set -eu

   GATEWAY_URL="<gateway-url>"
   PROJECT_SLUG="<project-slug>"
   : "${OPERATOR_TOKEN:?Set OPERATOR_TOKEN to an operator token for the project.}"

   BASE="$GATEWAY_URL/@$PROJECT_SLUG/extensions/hr-onboarding-agent/api"
   RECORD_ID="<record-id>"

   # 200 with the count removed, 409 when a deletion was queued for approval (the erasure is not complete), 502 to run again.
   curl -sS -X DELETE "$BASE/pipeline/$RECORD_ID/records" -H "authorization: Bearer $OPERATOR_TOKEN"
   ```
2. Read the count. It is the number of snapshots, one per approved change: `deleted`.

**Erasing a subject.** When the platform erases a subject it calls `POST /erasure`, which no operator calls. The route deletes the snapshots whose `record_id` equals the subject id and answers `outcome.deleted` and, when nothing matched, `outcome.not_found`. When `not_found` is 1, no case was filed under that id: erase the subject's cases with the route above, using the id you filed them under. When a deletion is queued for approval, the answer is `retry` and the platform calls again.

**Check.** `GET /pipeline/<record-id>` answers `404` `HR_ONBOARDING_AGENT_RECORD_NOT_FOUND`. Running the erase again answers 200 with `"deleted": 0`.

**When it goes wrong.**

- `409` `HR_ONBOARDING_AGENT_ERASE_QUEUED`: a project approval policy queued a deletion. Nothing was removed by that call and the erasure is not complete; there is no `deleted` count.
Approve the queued change, or lift the policy, then run the snippet again. Snapshots removed before the queued one stay removed.

- `502` `HR_ONBOARDING_AGENT_ERASE_FAILED`: the removal stopped part-way. Run the snippet again to continue.

**Next.** [Open a case](#1-open-a-case-and-read-it-back) for the next new hire, or return to the [API reference](api-reference.md).
