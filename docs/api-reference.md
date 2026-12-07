# HR Onboarding Agent: API reference

This page is for operators and integrators. It lists every function, route, table, setting and error the extension exposes. The extension has no schedules and writes no events of its own, so those sections are absent.

All routes are under `<gateway-url>/@<project-slug>/extensions/hr-onboarding-agent/api` and need an operator token (`Authorization: Bearer <operator-token>`). Placeholders are defined in the [README](README.md#8-placeholders). Errors come back as `{ "ok": false, "error": string, "code": string }`.

A failure also carries `message` (the same text as `error`) and `context` (the other fields of the failure).

## Contents

1. [Functions](#1-functions)
2. [Routes](#2-routes)
3. [Tables and collections](#3-tables-and-collections)
4. [Settings](#4-settings)
5. [Errors](#5-errors)

## 1. Functions

### `bff`

The one function that serves every route in section 2. It runs as a sandboxed function on the `bun` runtime, builds its gateway client from the token of each request, and keeps no state between requests.

| | |
|---|---|
| Called by | The gateway, when an operator calls a route in section 2 |
| Needs | The role of the route called |
| Idempotent | Per route, see section 2 |
| Limits | None set by the extension |

## 2. Routes

Types in the tables are wire types. `ISO 8601 timestamp` is a UTC string such as `2026-01-01T00:00:00Z`. Every route that changes a case proposes a new full snapshot and never applies it: an admin approves it in the platform approval queue. A case reads as its latest approved snapshot, the one with the highest stage, then the newest. Two proposals made before either is approved both start from the same approved snapshot. The enums used below:

| Name | Values |
|---|---|
| `Stage` | `offer_accepted`, `form_submitted`, `identity_verified`, `background_check_passed`, `documents_collected`, `accounts_provisioned`, `first_week_scheduled`, `complete` |
| `EventType` | `paperless.form_submitted`, `gate.identity_verified`, `background_check.passed`, `documents.uploaded`, `accounts.provisioned`, `schedule.first_week_set` |
| `WelcomeReview` | `approved`, `revised`, `rejected` |

On `accounts.provisioned` the stage is proposed only when the quorum is met: every label of the install setting `expected_tools` (section 4) is in `payload.provisioned_tools`. The agent has no built-in set of labels, an admin sets `expected_tools`, and the request body never supplies it: a payload field that names an expected set is ignored. When `expected_tools` is empty, or the setting cannot be read, the quorum is not met, the answer carries `quorum.configured` false, and the anomaly `provisioning_quorum_not_configured` is proposed. When a label is missing the anomaly `provisioning_quorum_not_met` is proposed. In both cases the stage stays.

Each event names the stage it moves a case to: `paperless.form_submitted` to `form_submitted`, `gate.identity_verified` to `identity_verified`, `background_check.passed` to `background_check_passed`, `documents.uploaded` to `documents_collected`, `accounts.provisioned` to `accounts_provisioned`, `schedule.first_week_set` to `first_week_scheduled`.

### `POST /events`

Takes an event and proposes the next snapshot of the case.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_EDITOR, in the project of the URL |
| Idempotent | no: every call proposes a snapshot |
| Limits | Reads up to 1000 approved snapshots of the case |

When the event names the stage after the case's approved stage, a snapshot at that stage is proposed. Otherwise (out of order, repeated or skipping a stage) a snapshot recording the anomaly `out_of_order:<event_type>` is proposed and the stage stays. A `gate.identity_verified` event that names the next stage but carries a face-match confidence below the higher of the install setting `face_match_confidence_threshold_percent` (default 85 percent, section 4) and the event's own `face_match_threshold` proposes the anomaly `face_match_below_threshold` and the stage stays. When the setting cannot be read, an event that carries a face-match confidence is a `503` and nothing is proposed. A case with no approved snapshot is treated as being at `offer_accepted`; only `paperless.form_submitted` can open one.

**Input** (JSON body)

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `event_type` | string | yes | | One of `EventType`. |
| `record_id` | string | yes | | 1 to 128 characters. |
| `payload` | object | no | none | See the next rows. |
| `payload.start_date` | string | no | none | `YYYY-MM-DD`. Stored as the start date when the event advances the case. |
| `payload.face_match_confidence` | number | no | none | 0 to 1. Give it with `face_match_threshold`. Used on `gate.identity_verified`. |
| `payload.face_match_threshold` | number | no | none | 0 to 1. Give it with `face_match_confidence`. It can raise the bar for this event above the install setting `face_match_confidence_threshold_percent` and never lower it. |
| `payload.jurisdiction` | string | no for other events; required in effect on `paperless.form_submitted` | none | 1 to 32 characters, on `paperless.form_submitted`. A case opens only for a jurisdiction on the install setting `enabled_jurisdictions` (default `US-CA`, section 4): a jurisdiction that is not on it, or an event that names none, is a 412 `HR_ONBOARDING_AGENT_JURISDICTION_NOT_CONFIGURED` and nothing is proposed. When the setting cannot be read the event is a `503`. The value is not stored. |
| `payload.failed_tools` | array of string | no | none | Up to 10 names of 1 to 64 characters. A non-empty list on `accounts.provisioned` answers 207. |
| `payload.provisioned_tools` | array of string | no | none | The tool labels your caller reports as provisioned. Up to 100 distinct labels, each 1 to 32 characters of lowercase letters, digits and hyphens. Any other label is a 400. |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `record_id` | string | |
| `current_stage` | string | The stage of the approved snapshot, or `offer_accepted` for a new case. |
| `stage_advanced` | boolean | Always `false`: the stage moves when the proposal is approved. |
| `proposed_stage` | string | `Stage`. Present only when the event proposes an advance. |
| `quorum` | object | Only on `accounts.provisioned`. `configured` is false when the `expected_tools` setting is empty or cannot be read; `met` is true only when every label of `expected_tools` is in `provisioned_tools`; `missing` lists the labels of `expected_tools` that are not; `message` says the quorum set is not configured when it is not. |
| `pending_change_id` | string | The change an admin approves in the platform approval queue. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | A body field fails its rule (see section 5) | Fix the field the message names. |
| `HR_ONBOARDING_AGENT_RECORD_NOT_FOUND` | 404 | The event is not `paperless.form_submitted` and the case has no approved snapshot | Approve the first proposal, or check the id. |
| `HR_ONBOARDING_AGENT_JURISDICTION_NOT_CONFIGURED` | 412 | `paperless.form_submitted` names a jurisdiction that is not on `enabled_jurisdictions`, or names none. Nothing was proposed | Add the jurisdiction to the install setting, or send an event that names one on the list. |
| `HR_ONBOARDING_AGENT_PROVISIONING_TOOL_PARTIAL_FAILURE` | 207 | `accounts.provisioned` with a non-empty `failed_tools`. Nothing was proposed | Fix the tool, send the event without `failed_tools`. |
| `HR_ONBOARDING_AGENT_READ_FAILED` | 502 | The case could not be read | Send again. |
| `HR_ONBOARDING_AGENT_WRITE_FAILED` | 502 | The proposal was not queued, or the gateway answered anything but `pending` | Check Approvals, then send again. |

**Example**: `snippets/illustrative/send-an-event.sh`, `snippets/illustrative/send-an-event.sh`

### `GET /pipeline`

Lists cases, one entry each, from their latest approved snapshots, newest first.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_VIEWER, in the project of the URL |
| Idempotent | yes (read only) |
| Limits | Reads up to 1000 approved snapshots per call |

**Input** (query)

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `limit` | integer | no | 50 | 1 to 500. |
| `stage` | string | no | all | One of `Stage`. Keeps cases whose latest snapshot is at that stage. |
| `cursor` | string | no | first page | The `next_cursor` of a previous page. Opaque, up to 512 characters. |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `items` | array of object | Each item has the fields of the case reply below. |
| `next_cursor` | string | Present when another page exists. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `limit must be an integer from 1 to 500`; `stage must be one of <the Stage values>`; `cursor is not valid` | Fix the parameter. |
| `HR_ONBOARDING_AGENT_READ_FAILED` | 502 | `The pipeline could not be read.` | Send again. |

**Example**: `snippets/illustrative/list-cases.sh`, `snippets/illustrative/list-cases.sh`

### `GET /pipeline/<record-id>`

Returns one case from its latest approved snapshot.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_VIEWER, in the project of the URL |
| Idempotent | yes (read only) |
| Limits | `record-id` 1 to 128 characters; reads up to 1000 snapshots |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `record_id` | string | |
| `current_stage` | string | `Stage`. |
| `start_date` | string | `YYYY-MM-DD`. Present only when set. |
| `created_at` | ISO 8601 timestamp | The time of the case's earliest approved snapshot. |
| `updated_at` | ISO 8601 timestamp | The time of the latest snapshot. |
| `anomalies` | array of string | Codes: `out_of_order:<event_type>`, `face_match_below_threshold`, `provisioning_quorum_not_met`, `provisioning_quorum_not_configured`, `background_check_flagged`, `background_check_failed_auto_decline`, `welcome_rejected`. Up to 50. |
| `welcome_review` | string | `WelcomeReview`. Present only when set. |
| `welcome_draft` | object | `subject` (string) and `body` (string). Present only when set. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `record_id must be a string of 1 to 128 characters` | Send an id of 1 to 128 characters. |
| `HR_ONBOARDING_AGENT_RECORD_NOT_FOUND` | 404 | `No approved record has this id. Its first snapshot may still be waiting for its checker.` | Check the id; approve the pending change. |
| `HR_ONBOARDING_AGENT_READ_FAILED` | 502 | `The record could not be read.` | Send again. |

**Example**: `snippets/illustrative/read-a-case.sh`, `snippets/illustrative/read-a-case.sh`

### `GET /stages/<stage>/transitions`

Returns the stage that follows a stage, in the order of `Stage`. Reads no data.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_VIEWER, in the project of the URL |
| Idempotent | yes |
| Limits | None |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `from` | string | The stage from the path. |
| `next_stages` | array of string | One `Stage`, or an empty array from `complete`. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `stage must be one of <the Stage values>` | Send a stage from the list. |

**Example**: `snippets/illustrative/next-stage.sh`, `snippets/illustrative/next-stage.sh`

### `POST /stages/background-check/result`

Records a background-check result for a case at `identity_verified` and proposes its disposition.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_EDITOR, in the project of the URL |
| Idempotent | no: every call proposes a snapshot |
| Limits | Reads up to 1000 approved snapshots of the case |

`clean` proposes a snapshot at `background_check_passed`. `flag` proposes the anomaly `background_check_flagged`. `fail` proposes the anomaly `background_check_failed_auto_decline`. In both of the last two the stage stays, and the route declines nobody and sends no alert.

**Input** (JSON body)

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `record_id` | string | yes | | 1 to 128 characters. |
| `result` | string | yes | | `clean`, `flag` or `fail`. |
| `vendor_reachable` | boolean | yes | | `false` answers 503 and proposes nothing. |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `record_id` | string | |
| `action` | string | `advance` for `clean`, `mc_gate` for `flag`, `auto_decline` for `fail`. |
| `pending_change_id` | string | The change an admin approves in the platform approval queue. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | A body field fails its rule (see section 5) | Fix the field the message names. |
| `HR_ONBOARDING_AGENT_BACKGROUND_CHECK_VENDOR_UNREACHABLE` | 503 | `vendor_reachable` is `false` | Send the result when you have one. |
| `HR_ONBOARDING_AGENT_RECORD_NOT_FOUND` | 404 | The case has no approved snapshot | Check the id; approve the pending change. |
| `HR_ONBOARDING_AGENT_PIPELINE_NON_MONOTONIC_ADVANCE_ATTEMPTED` | 422 | The approved stage is not `identity_verified` | Approve the earlier proposals first. |
| `HR_ONBOARDING_AGENT_READ_FAILED` | 502 | The case could not be read | Send again. |
| `HR_ONBOARDING_AGENT_WRITE_FAILED` | 502 | The proposal was not queued | Check Approvals, then send again. |

**Example**: `snippets/illustrative/record-a-background-check.sh`, `snippets/illustrative/record-a-background-check.sh`

### `POST /stages/documents/collected`

Checks that every required document is signed and, when it is, proposes the move to `documents_collected`.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_EDITOR, in the project of the URL |
| Idempotent | no when it proposes; yes when the answer is `blocked` |
| Limits | 100 ids per list; reads up to 1000 approved snapshots of the case |

**Input** (JSON body)

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `record_id` | string | yes | | 1 to 128 characters. |
| `required_docs` | array of string | yes | | 1 to 100 ids of 1 to 128 characters. |
| `signed_docs` | array of string | yes | | Up to 100 ids of 1 to 128 characters. |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `record_id` | string | |
| `decision` | string | `advance` when every required id is in `signed_docs`, otherwise `blocked`. |
| `pending_change_id` | string | Present when `decision` is `advance`. Nothing is proposed for `blocked`. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | A body field fails its rule (see section 5) | Fix the field the message names. |
| `HR_ONBOARDING_AGENT_RECORD_NOT_FOUND` | 404 | The case has no approved snapshot | Check the id; approve the pending change. |
| `HR_ONBOARDING_AGENT_PIPELINE_NON_MONOTONIC_ADVANCE_ATTEMPTED` | 422 | The decision is `advance` and the approved stage is not `background_check_passed` | Approve the earlier proposals first. |
| `HR_ONBOARDING_AGENT_READ_FAILED` | 502 | The case could not be read | Send again. |
| `HR_ONBOARDING_AGENT_WRITE_FAILED` | 502 | The proposal was not queued | Check Approvals, then send again. |

**Example**: `snippets/illustrative/check-documents.sh`, `snippets/illustrative/check-documents.sh`

### `POST /stages/sla-check`

Evaluates an SLA deadline from four values you send. It reads and stores nothing, and the `record_id` is echoed, not looked up.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_VIEWER, in the project of the URL |
| Idempotent | yes |
| Limits | `sla_days` 1 to 3650 |

**Input** (JSON body)

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `record_id` | string | yes | | 1 to 128 characters. |
| `case_opened_at` | ISO 8601 timestamp | yes | | A date-time with a zone designator (`Z` or an offset). |
| `sla_days` | integer | yes | | 1 to 3650. |
| `now_iso` | ISO 8601 timestamp | yes | | A date-time with a zone designator. |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `record_id` | string | |
| `within_sla` | boolean | Always `true`; a breach is a 504. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | A body field fails its rule (see section 5) | Fix the field the message names. |
| `HR_ONBOARDING_AGENT_SLA_BREACH` | 504 | More than `sla_days` days passed between `case_opened_at` and `now_iso` | Act on it. The route sends no alert. |

**Example**: `snippets/illustrative/check-sla.sh`, `snippets/illustrative/check-sla.sh`

### `POST /stages/manager-handoff/review`

Records a manager's review of the welcome draft and proposes the outcome.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_EDITOR, in the project of the URL |
| Idempotent | no: every call proposes a snapshot |
| Limits | Reads up to 1000 approved snapshots of the case |

The case must be approved at `accounts_provisioned` and hold a welcome draft. `approved` proposes the stage `first_week_scheduled` with `welcome_review` `approved`. `edited` proposes `welcome_review` `revised`. `rejected` proposes `welcome_review` `rejected` and the anomaly `welcome_rejected`. The last two leave the stage.

**Input** (JSON body)

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `record_id` | string | yes | | 1 to 128 characters. |
| `action` | string | yes | | `approved`, `edited` or `rejected`. |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `record_id` | string | |
| `decision` | string | `advance` for `approved`, `revise` for `edited`, `mc_reopen` for `rejected`. |
| `pending_change_id` | string | The change an admin approves in the platform approval queue. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | A body field fails its rule (see section 5) | Fix the field the message names. |
| `HR_ONBOARDING_AGENT_RECORD_NOT_FOUND` | 404 | The case has no approved snapshot | Check the id; approve the pending change. |
| `HR_ONBOARDING_AGENT_STAGE_PRECONDITION_FAILED` | 412 | `A review needs a record at accounts_provisioned that has a welcome draft.` | Draft the message and approve the draft first. |
| `HR_ONBOARDING_AGENT_READ_FAILED` | 502 | The case could not be read | Send again. |
| `HR_ONBOARDING_AGENT_WRITE_FAILED` | 502 | The proposal was not queued | Check Approvals, then send again. |

**Example**: `snippets/illustrative/review-a-welcome-draft.sh`, `snippets/illustrative/review-a-welcome-draft.sh`

### `POST /messages/welcome/draft`

Drafts a welcome email with the model the install setting `default_inference_model` names (`phi-3-mini` unless an admin changes it) for a case at `accounts_provisioned` and proposes it. The model is given the case's start date, or a note that it is unknown, and an instruction to greet `{{firstName}}`. It is given no name and no email. A new draft proposes `welcome_review` null, so an earlier review no longer applies.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_EDITOR, in the project of the URL |
| Idempotent | no: every call runs the model and proposes a snapshot |
| Limits | Subject cut to 120 characters, body to 4000; the model call is limited to 1024 tokens |

**Input** (JSON body)

| Field | Type | Required | Default | Notes |
|---|---|---|---|---|
| `record_id` | string | yes | | 1 to 128 characters. The body takes no model. |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `record_id` | string | |
| `status` | string | Always `pending_maker_checker`. |
| `narrative` | string | The subject, a blank line and the body. A model answer that is not JSON gives the subject `Welcome aboard` and the raw answer as the body. |
| `pending_change_id` | string | The change an admin approves in the platform approval queue. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `body must be an object`; `record_id must be a string of 1 to 128 characters` | Fix the field. |
| `HR_ONBOARDING_AGENT_RECORD_NOT_FOUND` | 404 | The case has no approved snapshot | Check the id; approve the pending change. |
| `HR_ONBOARDING_AGENT_STAGE_PRECONDITION_FAILED` | 400 | `A welcome message is drafted for a record at accounts_provisioned.` | Bring the case to `accounts_provisioned`. |
| `HR_ONBOARDING_AGENT_INFERENCE_FAILED` | 502 | `The model call failed.` Nothing was proposed | Send again. |
| `HR_ONBOARDING_AGENT_SETTINGS_UNAVAILABLE` | 503 | The install settings could not be read, or one is not valid; nothing was sent to the model | Send again; if it repeats, correct the setting. |
| `HR_ONBOARDING_AGENT_SETTING_REFUSES_DRAFT` | 409 | The default model is not on the allowed models list; nothing was sent to the model | Change `default_inference_model` or `inference_models_allowlist`. |
| `HR_ONBOARDING_AGENT_READ_FAILED` | 502 | The case could not be read | Send again. |
| `HR_ONBOARDING_AGENT_WRITE_FAILED` | 502 | The proposal was not queued | Check Approvals, then send again. |

**Example**: `snippets/illustrative/draft-a-welcome-message.sh`, `snippets/illustrative/draft-a-welcome-message.sh`

### `DELETE /pipeline/<record-id>/records`

Removes every approved snapshot of one case. A proposal still waiting for approval is not a snapshot and is not removed.

| | |
|---|---|
| Called by | operator |
| Needs | PROJECT_ADMIN, in the project of the URL |
| Idempotent | yes: a repeat call removes what is left and answers `deleted: 0` when nothing is |
| Limits | Up to 5000 snapshots per call, in pages of 100 |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `record_id` | string | |
| `deleted` | integer | Snapshots removed by this call. |

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `record_id must be a string of 1 to 128 characters` | Send an id of 1 to 128 characters. |
| `HR_ONBOARDING_AGENT_ERASE_QUEUED` | 409 | An approval policy queued a deletion; it was not applied and no `deleted` count is returned | Approve the queued change or lift the policy, then call again. |
| `HR_ONBOARDING_AGENT_ERASE_FAILED` | 502 | The removal stopped, or more than 5000 snapshots matched | Call again to continue. |

**Example**: `snippets/illustrative/erase-a-case.sh`, `snippets/illustrative/erase-a-case.sh`

### `POST /schedules/sla-check`

The daily deadline check. The platform's scheduler calls it once a day (UTC) for the `sla-check` schedule with an empty body. It takes no operator token and no role; any other caller is refused with 403 before anything is read, and a request body is ignored.

It is off by default. The install setting `scheduled_sla_check_enabled` (boolean, default off, an admin changes it with a fresh step-up) is read first on every run. While it is off the route does nothing and answers `{ "skipped": "disabled" }`. While the setting cannot be read it answers `{ "skipped": "settings_unavailable" }`. An unreadable setting never counts as on. The install setting `onboarding_sla_days` (integer, 1 to 365, default 30) is read in the same config call, only while the check is on: a missing value is 30, and a value that is present but not a whole number from 1 to 365 answers `{ "skipped": "settings_unavailable" }` with nothing read and nothing proposed.

When it is on, a run reads the cases collection (permission `documents read` on `hr_onboarding_records`, the grant the read routes already use), groups the snapshots into cases, and for each case that has not reached `complete`, was first approved more than `onboarding_sla_days` days (30 when not set) ago and is not already flagged at its current stage, proposes a new snapshot adding the anomaly code `sla_breached:<stage>`. Pages can be stale, so before proposing for a case the run re-reads that case by its id and builds the proposal from its current latest snapshot (the highest stage, then the newest update), never from the page copy. It skips a case that is now complete, no longer past the deadline or already flagged at its current stage, and a failed re-read ends the run with `stopped` `reread_failed`. That proposal is the alert: it waits for an admin in the platform approval queue like every other change. The route sends no message, calls no model and calls no outside host, and it never writes a case directly.

| | |
|---|---|
| Called by | the platform's scheduler |
| Needs | nothing from an operator |
| Idempotent | yes once a flag is approved: a case already flagged at its stage is skipped |
| Limits | Pages of 200 snapshots, at most 5 pages, at most 50 proposals, at most 100 re-reads and a 20 second budget per run |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `skipped` | string | `disabled` or `settings_unavailable`. Present alone: nothing was read or proposed. |
| `ran` | boolean | `true` when the check ran. |
| `records_read` | integer | Snapshots read, including those returned by the per-case re-reads. |
| `proposals_made` | integer | Proposals queued. |
| `alerts_raised` | integer | Flags raised; each flag is one proposal. |
| `audit` | string | `emitted` when the platform accepted the audit event, `failed` when it did not. The audit route is not served yet, so this is `failed` today. Also present on the `skipped` answers. |
| `stopped` | string or null | `page_cap`, `proposal_cap`, `reread_cap`, `reread_failed` or `time_budget` when a limit ended the run, otherwise null. The next run continues with the cases that are still unflagged. |

A proposal that is still waiting for its approver is not visible to the next run, so a case can be proposed again until the first proposal is approved.

The run emits one audit event when the platform accepts it, `extensions.hr_onboarding_agent.sla_check_run`, with the schedule name, the outcome (`skipped`, `ran` or `failed`), a reason when there is one and the counts above. It holds no case id and no case content. The audit route is not served yet, so the response carries `audit: "failed"` and no event is written. A failed emit never undoes the run.

**Errors**

| Code | Status | When | What to do |
|---|---|---|---|
| `HR_ONBOARDING_AGENT_CALLER_NOT_ALLOWED` | 403 | The caller is not the `sla-check` schedule | Nothing: only the scheduler calls this route. |
| `COLLECTION_MISSING` | 409 | The cases collection does not exist in the project | Create it in the Console (Data > Collections). |
| `HR_ONBOARDING_AGENT_READ_FAILED` | 502 | A page could not be read | The next scheduled run tries again. |
| `HR_ONBOARDING_AGENT_WRITE_FAILED` | 502 | A proposal was not queued | The next scheduled run tries again. |

### `POST /erasure`

The erasure hook. The platform calls it when it erases a subject, before the subject's key is destroyed. An operator token is not accepted and the route takes no role. It removes every approved snapshot whose `record_id` equals the subject id it is given, and answers with counts.

`hr_onboarding_records` is filed under `record_id`, your own id for a case, so the platform has no column in it to match to a user. A case filed under any other id is not matched; erase it with `DELETE /pipeline/<record-id>/records`.

| | |
|---|---|
| Called by | the platform's erasure process |
| Needs | nothing from an operator |
| Idempotent | yes: the same `deliveryId` can be sent again |
| Limits | Up to 5000 snapshots per call, in pages of 100 |

**Input**

| Field | Type | Required | Notes |
|---|---|---|---|
| `deliveryId` | string | yes | 1 to 128 characters. |
| `erasureId` | string | yes | 1 to 128 characters. |
| `subjectId` | string | yes | 1 to 128 characters. An opaque id, never an email or a name. |
| `matches` | array | no | Each `{ kind, name, count }`: the stores the platform matches itself and how many rows it found. |

**Output** (200)

| Field | Type | Notes |
|---|---|---|
| `status` | string | `done`, or `retry` when a deletion is queued for approval. |
| `outcome.deleted` | integer | Snapshots deleted. |
| `outcome.not_found` | integer | Present, as 1, only when no snapshot matched the subject id. |
| `retry_after` | integer | With `retry` only: seconds until the platform calls again. |

**Errors**: `K9O_VALIDATION_ERROR` (400) for a malformed call; `HR_ONBOARDING_AGENT_ERASE_FAILED` (502) when the removal stopped, so the platform counts a failed attempt and calls again.

## 3. Tables and collections

### `hr_onboarding_records`

The collection the routes write (by approved proposal), read and erase from. It is declared as personal data of kind `external`: the platform erases it through `POST /erasure`. Every proposal is a new document holding a full snapshot of the case. No index is declared by the extension.

| Field | Type | Nullable | Default | Meaning |
|---|---|---|---|---|
| `record_id` | string | no | | The caller's id for the case. |
| `stage` | string | no | `offer_accepted` | `Stage`. |
| `start_date` | string | yes | the previous snapshot's, else null | `YYYY-MM-DD`. |
| `anomalies` | array of string | no | the previous snapshot's, else empty | Codes listed under `GET /pipeline/<record-id>`. The last 50 are kept. |
| `welcome_draft` | object | yes | the previous snapshot's, else null | `subject` and `body`. |
| `welcome_review` | string | yes | the previous snapshot's, else null | `WelcomeReview`. |
| `updated_at` | ISO 8601 timestamp | no | | The time of the proposal. |

| | |
|---|---|
| Who can write | The extension, by a proposal that an admin approves in the platform approval queue; its erase route deletes. |
| Who can read | The routes, for approved snapshots only. |
| Retention | None. A snapshot stays until the erase route removes it. |
| Largest read | 1000 snapshots per read. |

### SQL tables

The extension creates no SQL table. Earlier versions created `pipeline_states`, `tool_acks` and `identity_documents`, which no route read or wrote; migration `003_drop_unreachable_stores` drops them.

## 4. Settings

The extension declares eight install settings and no feature flag. The agent reads them with its own token, on the request that needs them, and never writes them. A value that is not of its declared shape, or a read that fails, is never replaced by a default: the route that needs it answers `503` (`HR_ONBOARDING_AGENT_SETTINGS_UNAVAILABLE`) or, for the daily check, does nothing.

| Name | Type | Default | Range | Takes effect for running work | Who can change it |
|---|---|---|---|---|---|
| `expected_tools` | list of string | empty | At most 100 distinct labels, each matching `^[a-z][a-z0-9-]{0,31}$` | The next `accounts.provisioned` event reads the new value | A project admin, in the extension's install settings |
| `scheduled_sla_check_enabled` | boolean | off | `true` or `false` | The next daily check reads the new value | A project admin, in the extension's install settings, with a fresh step-up |
| `onboarding_sla_days` | integer | 30 | 1 to 365; a value outside that range or not a whole number stops the daily check | The next daily check reads the new value (read only while the check is on) | A project admin, in the extension's install settings, with a fresh step-up |
| `enabled_jurisdictions` | list of string | `US-CA` | At most 100 distinct codes, each matching `^[A-Z]{2}(-[A-Z0-9]{1,3})?$`; an empty list refuses every `paperless.form_submitted` event | The next `paperless.form_submitted` event reads the new value | A project admin, in the extension's install settings, with a fresh step-up |
| `face_match_confidence_threshold_percent` | integer | 85 | 50 to 100 | The next `gate.identity_verified` event that reports a face match reads the new value | A project admin, in the extension's install settings, with a fresh step-up |
| `inference_models_allowlist` | list of string | `phi-3-mini` | A subset of `phi-3-mini`, `mistral-7b` | The next welcome draft reads the new value | A project admin, in the extension's install settings, with a fresh step-up |
| `default_inference_model` | string | `phi-3-mini` | `phi-3-mini` or `mistral-7b`; it must be on the allowed list | The next welcome draft reads the new value | A project admin, in the extension's install settings, with a fresh step-up |
| `audit_inference_execution_enabled` | boolean | off | `true` or `false` | The next welcome draft reads the new value | A project admin, in the extension's install settings, with a fresh step-up |

The model is never taken from a request: the welcome draft uses `default_inference_model`. With `audit_inference_execution_enabled` on, a welcome draft tries to emit one audit event (`extensions.hr_onboarding_agent.inference_executed`: the model, `ok` or `failed`, the token count; no case content). The platform stores no extension audit event yet, so none is written today; a refused emit does not change the draft and the answer then carries `"audit": "failed"`.

## 5. Errors

Every error body is `{ "ok": false, "error": string, "code": string }`. A retry can succeed for the `502` codes. A `400`, `404`, `412` or `422` repeats until the request or the approval state changes.

| Code | Status | Reasons (the `error` text) | Retry can succeed |
|---|---|---|---|
| `K9O_VALIDATION_ERROR` | 400 | `body must be an object`; `event_type must be one of <the EventType values>`; `record_id must be a string of 1 to 128 characters`; `payload must be an object`; `payload.start_date must be a date, YYYY-MM-DD`; `payload.face_match_confidence must be a number from 0 to 1 when face_match_threshold is given`; `payload.face_match_threshold must be a number from 0 to 1 when face_match_confidence is given`; `payload.failed_tools must be an array of at most 10 tool names of 1 to 64 characters`; `result must be one of clean, flag, fail`; `vendor_reachable must be a boolean`; `signed_docs must be an array of at most 100 document ids of 1 to 128 characters`; `required_docs must be an array of at most 100 document ids of 1 to 128 characters`; `required_docs must hold at least one document id`; `case_opened_at must be an ISO 8601 date-time with a zone offset`; `sla_days must be an integer from 1 to 3650`; `now_iso must be an ISO 8601 date-time with a zone offset`; `action must be one of approved, edited, rejected`; `limit must be an integer from 1 to 500`; `stage must be one of <the Stage values>`; `cursor is not valid` | No, fix the request |
| `HR_ONBOARDING_AGENT_RECORD_NOT_FOUND` | 404 | `No approved record has this id. Its first snapshot may still be waiting for its checker.` | After approval |
| `HR_ONBOARDING_AGENT_STAGE_PRECONDITION_FAILED` | 400 | `A welcome message is drafted for a record at accounts_provisioned.` (welcome draft) | After the case reaches the stage |
| `HR_ONBOARDING_AGENT_STAGE_PRECONDITION_FAILED` | 412 | `A review needs a record at accounts_provisioned that has a welcome draft.` (manager review) | After the draft is approved |
| `HR_ONBOARDING_AGENT_JURISDICTION_NOT_CONFIGURED` | 412 | `The jurisdiction is not declared for this install.` (`paperless.form_submitted` names a jurisdiction not on `enabled_jurisdictions`) or `The event names no jurisdiction, so no case was opened.` (it names none) | After the jurisdiction is added to the setting, or the event names one on the list |
| `HR_ONBOARDING_AGENT_PIPELINE_NON_MONOTONIC_ADVANCE_ATTEMPTED` | 422 | `The record's stage does not allow this step.` (background-check result, document gate) | After the case reaches the stage the route needs |
| `HR_ONBOARDING_AGENT_PROVISIONING_TOOL_PARTIAL_FAILURE` | 207 | `One or more tools failed to provision; the pipeline is paused.` | After the event is sent without `failed_tools` |
| `HR_ONBOARDING_AGENT_BACKGROUND_CHECK_VENDOR_UNREACHABLE` | 503 | `The background-check vendor is unreachable; the case stays where it is.` | After the result is sent with `vendor_reachable` `true` |
| `HR_ONBOARDING_AGENT_SLA_BREACH` | 504 | `The case has exceeded its SLA deadline.` | No: the deadline has passed |
| `HR_ONBOARDING_AGENT_INFERENCE_FAILED` | 502 | `The model call failed.` | Yes |
| `HR_ONBOARDING_AGENT_SETTINGS_UNAVAILABLE` | 503 | `The install settings could not be read, or one of them is not valid, so nothing was proposed.` (`paperless.form_submitted` event, event with a face match, welcome draft) | Yes, once the settings can be read and are valid |
| `HR_ONBOARDING_AGENT_SETTING_REFUSES_DRAFT` | 409 | `The default inference model is not in the allowed models (install settings default_inference_model and inference_models_allowlist), so nothing was sent to the model.` | After the settings are changed |
| `HR_ONBOARDING_AGENT_WRITE_FAILED` | 502 | `The change could not be proposed.` | Yes |
| `HR_ONBOARDING_AGENT_READ_FAILED` | 502 | `The record could not be read.` (event, case, welcome); `The pipeline could not be read.` (list) | Yes |
| `HR_ONBOARDING_AGENT_ERASE_FAILED` | 502 | `The records could not be removed; call again to continue.` | Yes |
| `HR_ONBOARDING_AGENT_ERASE_QUEUED` | 409 | `A record deletion was queued for approval and has not been applied; the erasure is NOT complete. Approve the queued change or lift the approval policy, then call again: it is safe to run again.` | After approval or after lifting the policy |
| `COLLECTION_MISSING` | 409 | `The collection "<name>" does not exist in this project. An operator creates it in the Console (Data > Collections) before this route can be used.` The body also carries `collection` with the name. Any route that reads, proposes or deletes can answer it | After an operator creates the collection |
