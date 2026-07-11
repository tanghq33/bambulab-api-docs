# Cloud HTTP API: Authentication & Account Endpoints

This page covers the base connection details for Bambu Lab's cloud REST API
(`api.bambulab.com`), the login flow, and the account-scoped endpoints that
don't relate to device/slicer configuration: messages, print-task history,
support tickets, and token refresh. Device binding, slicer settings, and the
`design-user-service` preference endpoint (which is where the cloud MQTT
username comes from) are covered separately in
[`device-and-slicer-config.md`](./device-and-slicer-config.md).

The cloud HTTP API described on this page (and its sibling pages under
`docs/unified/cloud-http/`) is only documented in the vendored `OpenBambuAPI`
reference — the `ha-bambulab` and `bambulabs_api` reference repos are both
LAN-only MQTT/FTP clients and do not touch this surface at all.

## Basics

### Base URL

All endpoints on this page and its sibling pages are relative to:

```
https://api.bambulab.com
```

The OpenAPI spec (`api/openapi.yaml`) additionally lists a second, functionally
identical server that mirrors the same paths behind Cloudflare:

```
https://makerworld.com/api/v1
```

### Authentication

Every request except the login endpoint and the (now largely dead) token
refresh endpoint must carry an `Authorization` header:

| Header | Value | Notes |
|---|---|---|
| `Authorization` | `Bearer {ACCESS_TOKEN}` | `ACCESS_TOKEN` is the `accessToken` obtained from the login endpoint below. |

### Request/response conventions

- Request bodies must be empty for `GET` requests; for other methods they must be valid JSON.
- Many endpoints — especially everything under `/v1/iot-service/...` — wrap their JSON body in a common envelope:

| Field | Type | Meaning | Example |
|---|---|---|---|
| `message` | string | `"success"` on success; an error message string otherwise. May be absent. | `"success"` |
| `code` | integer \| null | Error code. `null` on success, an integer on failure. | `null` |
| `error` | string \| null | Error name/type. `null` on success. | `null` |

  On success, additional endpoint-specific keys are merged into this same top-level object alongside `message`/`code`/`error`.

## Login

### POST /v1/user-service/user/login

Exchanges account credentials for an access/refresh token pair. The OpenAPI
spec marks this endpoint as not requiring bearer auth (`security: []`), consistent with it being the entry point for obtaining a token.

Two mutually exclusive login modes are supported by the same request body — password-based or verification-code-based. Only one of `password`/`code` should be sent per request, never both.

**Request body**

| Field | Type | Meaning | Example |
|---|---|---|---|
| `account` | string | Account identifier, an email address. | `"user@example.com"` |
| `password` | string | Account password. Used for the password-login mode; omit when using `code`. | `"hunter2"` |
| `code` | string | A verification code (e.g. emailed one-time code). Used for the verification-code login mode; omit when using `password`. | `"123456"` |

**Response body**

| Field | Type | Meaning | Example |
|---|---|---|---|
| `accessToken` | string | Bearer token used for the `Authorization` header on all other endpoints. | `"[REMOVED]"` |
| `refreshToken` | string | In all currently observed cases this is identical to `accessToken`, with the same validity window — it is not a separate longer-lived credential in practice. | `"[REMOVED]"` |
| `loginType` | string | Empty string when `accessToken`/`refreshToken` are directly usable; the literal value `"verifyCode"` signals that the account instead needs a verification-code login (see below) before a usable token is issued. | `""` or `"verifyCode"` |
| `expiresIn` | integer | Token validity window in seconds. Observed value is `7776000` (90 days, i.e. roughly 3 months). | `7776000` |
| *(other fields)* | — | The response carries additional account-related fields not considered relevant to API integration; not enumerated here. | — |

If `loginType` comes back as `"verifyCode"`, the client is expected to re-submit the login request using the `code` field (a verification code, e.g. sent via email) instead of `password` to actually obtain a usable `accessToken`.

## Account & task endpoints

### GET /v1/user-service/my/messages

Returns the authenticated user's message feed (comments, likes, follows, print-related notifications, etc). The response shape resembles a raw Elasticsearch search response (a `hits` array of documents) rather than a purpose-built REST resource.

**Query parameters**

| Parameter | Type | Required | Meaning | Example |
|---|---|---|---|---|
| `type` | integer | The OpenAPI spec marks this required, with enum values `1`-`5` meaning `1`=system, `2`=comments, `3`=likes, `4`=follows, `5`=prints. The prose source describes it only as optional — see disagreement note below. | `5` |
| `after` | string | Optional | Pagination cursor/offset marker. | — |
| `limit` | integer | Optional | Maximum number of hits to return. | `20` |

> **Disagreement between sources:** `cloud-http.md` describes `type`, `after`, and `limit` all as optional, and does not name a pagination parameter other than `after`. `openapi.yaml`, for this same path, marks `type` as **required** and documents the pagination parameter as **`offset`** (default `0`) rather than `after` — while its enum for `type` (system/comments/likes/follows/prints) is a useful enrichment not present in the prose doc at all. Since `openapi.yaml` documents `after` correctly as the pagination parameter name for the sibling `/my/tasks` endpoint (matching the prose doc there), the `offset` vs `after` naming split specifically on `/my/messages` looks like a spec authoring inconsistency rather than a confirmed real API detail — treat the exact pagination parameter name for this endpoint as unconfirmed.

**Response body**

| Field | Type | Meaning | Example |
|---|---|---|---|
| `hits` | array of object | List of message entries. | — |
| `hits[].id` | integer | Message ID. | `0` |
| `hits[].type` | integer | Message type/category code (see `type` query param enum above). | `6` |
| `hits[].design` | object \| null | Associated design object, if the message relates to a MakerWorld design. | `null` |
| `hits[].comment` | object \| null | Associated comment object, if the message is a comment notification. | `null` |
| `hits[].taskMessage` | object \| null | Associated print-task summary, if the message relates to a print task. | — |
| `hits[].taskMessage.id` | integer | Task ID. | `1` |
| `hits[].taskMessage.title` | string | Task/print title. | `"Untitled"` |
| `hits[].taskMessage.cover` | string (URL) | Cover/thumbnail image URL, hosted on Bambu's Aliyun OSS bucket. | `"https://bbl-us-public.oss-us-west-1.aliyuncs.com/..."` |
| `hits[].taskMessage.status` | integer | Task status code. | `2` |
| `hits[].taskMessage.deviceId` | string | Device ID the task ran on. | — |
| `hits[].from` | object | The user/entity that generated this message (e.g. who commented/liked/followed). | — |
| `hits[].from.uid` | integer | User ID of the sender. | `2` |
| `hits[].from.name` | string | Display name of the sender. | `"Doridian"` |
| `hits[].from.avatar` | string (URL) | Sender's avatar image URL. | — |
| `hits[].from.fanCount` | integer | Sender's follower count. | `0` |
| `hits[].from.followCount` | integer | Sender's following count. | `0` |
| `hits[].from.likeCount` | integer | Sender's like count. | `0` |
| `hits[].from.isFollowed` | boolean | Whether the authenticated user follows the sender. | `false` |
| `hits[].createTime` | string (ISO 8601 datetime) | When the message was created. | `"2022-11-22T02:54:12Z"` |

### GET /v1/user-service/my/tasks

Returns the authenticated user's print-task history. Like `/my/messages`, the response resembles a bare Elasticsearch-style search result.

**Query parameters**

| Parameter | Type | Required | Meaning | Example |
|---|---|---|---|---|
| `deviceId` | string | Optional | Filter to tasks run on a specific device. | — |
| `after` | string | Optional | Pagination cursor. | — |
| `limit` | integer | Optional | Maximum number of hits to return. | — |

**Response body**

| Field | Type | Meaning | Example |
|---|---|---|---|
| `total` | integer | Total number of tasks matching the query. | `5` |
| `hits` | array of object | List of task entries. | — |
| `hits[].id` | integer | Task ID. | `0` |
| `hits[].designId` | integer | Associated MakerWorld design ID. | `0` |
| `hits[].modelId` | string | Associated model ID. | — |
| `hits[].title` | string | Print/task title. | `"Untitled"` |
| `hits[].cover` | string (URL) | Cover/thumbnail image URL. | — |
| `hits[].status` | integer | Task status code. | `2` |
| `hits[].feedbackStatus` | integer | Feedback/rating status code. | `0` |
| `hits[].startTime` | string (ISO 8601 datetime) | Print start time. | `"2022-11-22T01:58:10Z"` |
| `hits[].endTime` | string (ISO 8601 datetime) | Print end time. If within about a minute of `startTime`, the task is likely still actively printing (end time not yet finalized). | `"2022-11-22T02:54:12Z"` |
| `hits[].weight` | number | Filament weight used, in grams. | `12.6` |
| `hits[].costTime` | integer | Print duration in seconds. | `3348` |
| `hits[].profileId` | integer | Associated slicer profile ID. | `0` |
| `hits[].plateIndex` | integer | Build plate index used. | `1` |
| `hits[].deviceId` | string | Device the task ran on. | — |
| `hits[].amsDetailMapping` | array | AMS slot/filament mapping used for the print. | `[]` |
| `hits[].mode` | string | Task source mode. Observed value `"cloud_file"`. | `"cloud_file"` |

### POST /v1/user-service/my/task

Creates a task record. The request body is a task object shaped like one entry from the `/my/tasks` response above (`title`, `deviceId`, `plateIndex`, etc.); the source doesn't specify which subset of fields is required versus server-assigned (e.g. `id`, `status`, timestamps are presumably populated by the server).

### GET /v1/user-service/my/ticket/{TICKET_ID}

Looks up a single support ticket by ID. Neither source provides field-level detail for the response body — the OpenAPI spec models it only as an untyped object, and the prose source has no example payload (its author notes they had no live ticket to test against).

| Path parameter | Type | Meaning |
|---|---|---|
| `TICKET_ID` (OpenAPI: `ticketId`) | string | The support ticket's identifier. |

## Token refresh

### POST /v1/user-service/user/refreshtoken

Intended to exchange a `refreshToken` for a fresh `accessToken`/`refreshToken` pair with renewed expiry. Both sources agree this endpoint is effectively defunct: it now always returns HTTP 401, and since `refreshToken` is already identical to `accessToken` with the same lifetime (see the login endpoint above), there is no working refresh path — a full re-login is the only way to obtain a new token once the old one expires.

**Request body**

| Field | Type | Meaning | Example |
|---|---|---|---|
| `refreshToken` | string | The refresh token to exchange (in practice, same value as the access token). | `"{REFRESH_TOKEN}"` |

**Response body** (as historically documented, before the endpoint became 401-only)

| Field | Type | Meaning | Example |
|---|---|---|---|
| `accessToken` | string | New bearer access token. | `"[REMOVED]"` |
| `refreshToken` | string | New refresh token. | `"[REMOVED]"` |
| `expiresIn` | integer | New access-token validity window, in seconds. | `29501294` |
| `refreshExpiresIn` | integer | New refresh-token validity window, in seconds. | `29501294` |

## Source

- `docs/OpenBambuAPI/cloud-http/auth-and-account.md` (full file).
- `references/OpenBambuAPI/cloud-http.md`, lines 1-461 (specifically lines 1-56 for Basics/auth/login/conventions, 139-161 for refresh token, 59-137 for messages/tasks/ticket).
- `references/OpenBambuAPI/api/openapi.yaml`, cross-checked paths: `/user-service/user/login` (lines 879-910), `/user-service/user/refreshtoken` (lines 911-933), `/user-service/my/messages` (lines 172-195), `/user-service/my/task/{taskId}` and `/user-service/my/tasks` (lines 934-957), `/user-service/my/task` (lines 958-964), `/user-service/my/ticket/{ticketId}` (lines 965-979).
