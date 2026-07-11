# MakerWorld / Design Services API

MakerWorld is Bambu Lab's model-sharing platform, built out of a cluster of separate microservices
(design management, comments, search, recommendations, support, etc.) fronted by the same cloud API
host used for printer/account calls. All endpoints below require a Bearer JWT (the same access token
used for the rest of the cloud API — see [`auth-and-account.md`](auth-and-account.md) for how that
token is obtained and refreshed) and were recovered by reverse-engineering the Bambu Handy app (a
Flutter app), not from any official documentation — so field names/behavior may drift between app
releases. A long tail of additional MakerWorld-backend paths that were only recovered as bare path
stubs (no known request/response shape) is cataloged separately in
[`undocumented-endpoints.md`](undocumented-endpoints.md).

| Aspect | Value |
|---|---|
| Base URL | `https://api.bambulab.com/v1` |
| Alternate base URL | `https://makerworld.com/api/v1` (Cloudflare-protected) |
| Auth | `Authorization: Bearer {TOKEN}` on every request |
| Microservice count | 12 distinct backend services, routed by URL path prefix |

## Design Service (`/design-service/`)

Handles 3D model ("design") management: design metadata, print instances/profiles, favorites, and
file downloads.

### GET /v1/design-service/design/{designId}

Fetches full details for one design — title, creator, print instances, tags, images.

**Request parameters**

| Parameter | Type | Required | Description |
|---|---|---|---|
| `designId` | path | yes | Numeric design ID |
| `trafficSource` | query | no | Analytics source tag: `browse`, `recommend`, `search` |
| `visitHistory` | query | no | `true` to log this as a page visit |

**Response fields**

| Field | Description |
|---|---|
| `id` | Design ID |
| `title` | Design title |
| `designCreator` | Object: `{ name, uid, avatar }` — creator display name, user ID, avatar URL |
| `instances[]` | Array of print instances (profile variants) for this design |
| `instances[].id` | Instance ID — required for downloading the 3MF |
| `instances[].isDefault` | Boolean — whether this is the default instance |
| `instances[].title` | Instance display name |
| `instances[].plates[]` | Plate configurations for this instance |
| `tags[]` | Category tags |
| `likeCount` | Total likes |
| `downloadCount` | Total downloads |
| `commentCount` | Total comments |
| `images[]` | Gallery image URLs |

**Example**

```bash
curl -s "https://api.bambulab.com/v1/design-service/design/2416782?trafficSource=browse&visitHistory=true" \
  -H "Authorization: Bearer $TOKEN"
```

### GET /v1/design-service/design/{designId}/remixed

Lists designs that are remixes of the given design ID.

### POST /v1/design-service/design/{designId}/like

Toggles like/unlike on a design. No request body.

### GET /v1/design-service/instance/{instanceId}/f3mf

Downloads the 3MF file backing a design instance.

**Request parameters**

| Parameter | Type | Description |
|---|---|---|
| `instanceId` | path | Instance ID, obtained from the design details response |
| `type` | query | `preview` (metadata only) or `download` (full 3MF binary) |

**Workflow:** fetch design details to get the default instance ID, then call this endpoint with
`type=download` to receive the 3MF binary itself.

**Example**

```bash
# Preview (metadata only)
curl -s "https://api.bambulab.com/v1/design-service/instance/2650240/f3mf?type=preview" \
  -H "Authorization: Bearer $TOKEN"

# Download (full 3MF file)
curl -sOJ "https://api.bambulab.com/v1/design-service/instance/2650240/f3mf?type=download" \
  -H "Authorization: Bearer $TOKEN"
```

### GET /v1/design-service/favorites/designs/{userId}

Lists a given user's favorited designs.

| Parameter | Type | Description |
|---|---|---|
| `userId` | path | Numeric user ID |
| `offset` | query | Pagination offset |
| `limit` | query | Page size (default 20) |

### GET /v1/design-service/my/design/favoriteslist

Checks whether specific designs are in the current (authenticated) user's favorites list.

| Parameter | Type | Description |
|---|---|---|
| `designId` | query | Design ID to check |

### GET /v1/design-service/my/design/like

Lists designs the current user has liked. Accepts `offset` and `limit` query parameters
(same pagination convention as other list endpoints — see Common Patterns below).

### GET /v1/design-service/my/favorites/listlite

Lightweight variant of the favorites list — returns only the IDs of all favorited designs (no full
design objects), presumably for fast client-side "is this favorited" checks.

### GET /v1/design-service/draft/sliceerror

Lists the current user's draft designs that encountered a slicing error.

---

## Design User Service (`/design-user-service/`)

User-profile-oriented endpoints for MakerWorld. This service also owns the existing
`/design-user-service/my/preference` endpoint documented in
[`device-and-slicer-config.md`](device-and-slicer-config.md) (used, among other things, to resolve
the account's numeric user ID for the MQTT username — see
[`../local-mqtt/connection.md`](../local-mqtt/connection.md)).

### GET /v1/design-user-service/my/profile

Fetches the current user's MakerWorld profile — a distinct object from `/my/preference`.

| Parameter | Type | Description |
|---|---|---|
| `immediacy` | query | `true` requests a non-cached (fresh) response |

### GET /v1/design-user-service/my/follow/mutual

Lists mutual follows — accounts that follow the current user and are followed back by them.

### GET /v1/design-user-service/my/permission

Checks the current user's permissions.

| Parameter | Type | Description |
|---|---|---|
| `permType` | query | `0` = general permissions, `6` = upload permission |

---

## Design Recommend Service (`/design-recommend-service/`)

### GET /v1/design-recommend-service/my/for-you

Returns the personalized "For You" recommendation feed.

| Parameter | Type | Description |
|---|---|---|
| `limit` | query | Number of results (default 20) |
| `offset` | query | Pagination offset |
| `seed` | query | Randomization seed; `0` requests fresh results |
| `acceptTypes` | query | Comma-separated list of content type IDs to include (see table below) |

**Content type IDs**

| ID | Type |
|---|---|
| `0` | 3D Model |
| `2` | Remix |
| `3` | Article |
| `5` | Collection |
| `6` | Tutorial |

**Example**

```bash
curl -s "https://api.bambulab.com/v1/design-recommend-service/my/for-you?limit=20&offset=0&seed=0&acceptTypes=0,2,5,6,3" \
  -H "Authorization: Bearer $TOKEN"
```

---

## Comment Service (`/comment-service/`)

Handles comments, ratings, and direct messaging attached to designs.

### GET /v1/comment-service/commentandrating

Fetches comments and ratings for a design.

| Parameter | Type | Description |
|---|---|---|
| `designId` | query | Design ID |
| `offset` | query | Pagination offset |
| `limit` | query | Page size (default 20) |
| `type` | query | `0` = all comment types |
| `sort` | query | `0` = newest first |

**Example**

```bash
curl -s "https://api.bambulab.com/v1/comment-service/commentandrating?designId=2416782&offset=0&limit=20&type=0&sort=0" \
  -H "Authorization: Bearer $TOKEN"
```

### GET /v1/comment-service/comment/{commentId}/detail

Fetches full details for a single comment.

### GET /v1/comment-service/comment/{commentId}/reply

Fetches replies to a comment.

| Parameter | Type | Description |
|---|---|---|
| `commentId` | path | Parent comment ID |
| `limit` | query | Max replies to return (default 10) |
| `after` | query | Reply ID cursor, for forward pagination |
| `msgCommentReplyId` | query | Loads the reply thread context around one specific reply |

### POST /v1/comment-service/comment/{commentId}/like

Toggles like on a comment.

### POST /v1/comment-service/comment/{commentId}/reply

Posts a reply to a comment.

### GET /v1/comment-service/rating/inst/{instanceId}

Fetches rating data scoped to one specific design instance.

### GET /v1/comment-service/messagesession/list

Lists direct-message sessions (the DM inbox).

| Parameter | Type | Description |
|---|---|---|
| `userSelect` | query | `all` or a specific filter |
| `typeSelect` | query | `all` or a specific filter |
| `projectScope` | query | `0` = general scope, `2` = MakerWorld scope |
| `offset` | query | Pagination offset |
| `limit` | query | Page size |

---

## Search Service (`/search-service/`)

Design discovery: navigation/category browsing, trending content, and related-design lookups.

### GET /v1/search-service/homepage/nav

Fetches the homepage navigation structure (categories and featured sections).

### GET /v1/search-service/recommand/youlike

Fetches "recommended for you" designs. Note the path itself contains a typo in the upstream
API — `recommand`, not `recommend` — reproduced here since it's the literal wire path.

### GET /v1/search-service/select/design/nav

Browses designs within a navigation category.

| Parameter | Type | Description |
|---|---|---|
| `navKey` | query | Category key (see table below) |
| `offset` | query | Pagination offset |
| `limit` | query | Page size (default 20) |

**Known `navKey` values**

| navKey | Category |
|---|---|
| `Trending` | Trending designs |
| `category_400` | Toys & Games |
| `category_800` | Home & Living |

**Example**

```bash
curl -s "https://api.bambulab.com/v1/search-service/select/design/nav?navKey=Trending&offset=0&limit=20" \
  -H "Authorization: Bearer $TOKEN"
```

### GET /v1/search-service/design/{designId}/relate

Fetches designs related to a given design.

| Parameter | Type | Description |
|---|---|---|
| `designId` | path | Design ID |
| `offset` | query | Pagination offset |
| `limit` | query | Page size |
| `scene` | query | Relation scene selector; `1` = similar designs |

---

## Operation Service (`/operation-service/`)

App-level dynamic configuration and content, not design-specific.

### GET /v1/operation-service/apphomepage

Fetches the app's homepage configuration — banners, featured content, section ordering.

### GET /v1/operation-service/configuration

Fetches app-wide configuration: feature flags, URLs, and other global settings for the client.

---

## Aftersale Service (`/aftersale-service/`)

### GET /v1/aftersale-service/trouble/totalunreadcount

Returns the count of unread support "trouble ticket" items.

### GET /v1/aftersale-service/makerworld/totalunreadcount

Returns the count of unread MakerWorld-specific support items.

---

## Point Service (`/point-service/`)

### GET /v1/point-service/boost/boostdesign

Fetches the boost status of a design (a points-based promotion/visibility system).

| Parameter | Type | Description |
|---|---|---|
| `designId` | query | Design ID |

---

## Report Service (`/report-service/`)

### GET /v1/report-service/report/classification

Fetches the available report/moderation classification options for a given content source.

| Parameter | Type | Description |
|---|---|---|
| `source` | query | Report source, e.g. `message`, `design` |

---

## Task Service (`/task-service/`)

### GET /v1/task-service/user/taskv2/multi

Fetches status for multiple onboarding/achievement tasks in one call.

| Parameter | Type | Description |
|---|---|---|
| `taskNames` | query | Comma-separated task name list, e.g. `app_newbie_task_v2`, `app_newbie_task_v3` |

---

## Analysis Service (`/analysis-st/`)

### GET /v1/analysis-st/tag/

Fetches user analytics/tracking tags.

| Parameter | Type | Description |
|---|---|---|
| `UID` | query | User analytics UUID |

---

## Additional User Service Endpoints (`/user-service/`)

These extend the existing `/user-service/` endpoints already documented in
[`auth-and-account.md`](auth-and-account.md) (see `GET /v1/user-service/my/messages`), adding
MakerWorld-relevant messaging and task-notification surface.

### GET /v1/user-service/my/message/count

Returns the unread message count across all message categories.

### GET /v1/user-service/my/message/latest

Returns the single most recent message.

### POST /v1/user-service/my/message/read

Marks messages as read.

### GET /v1/user-service/my/message/device/taskstatus

Returns device task notification status, used to drive UI badge counts.

### POST /v1/user-service/my/message/device/tasks/read

Marks device task notifications as read.

### GET /v1/user-service/my/messages (extended)

The pre-existing `/my/messages` endpoint (documented in
[`auth-and-account.md`](auth-and-account.md)) accepts a `type` query parameter with these values:

| `type` | Category |
|---|---|
| `1` | System notifications |
| `2` | Comment notifications |
| `3` | Like notifications |
| `4` | Follow notifications |
| `5` | Print task notifications |

### GET /v1/user-service/my/task/{taskId}

Fetches a specific print task by ID. This is distinct from
`/iot-service/api/user/task/{taskId}` (the printer-facing task lookup documented in
[`project-and-tasks.md`](project-and-tasks.md)) — this one is the MakerWorld/user-service view of
the task.

### GET /v1/user-service/my/task/printedplates

Fetches printed-plate info for a design instance.

| Parameter | Type | Description |
|---|---|---|
| `instanceId` | query | Design instance ID |

### GET /v1/user-service/my/model/profile

Fetches a model/printer profile linked to the user account.

| Parameter | Type | Description |
|---|---|---|
| `profileId` | query | Profile ID |
| `modelId` | query | Printer model ID, e.g. `US932767835d32ea` |

### POST /v1/user-service/user/devicetoken

Registers a device push-notification token (FCM for Android, APNs for iOS).

### GET /v1/user-service/latest/app

Checks for app updates; returns the latest available app version info.

---

## Common Patterns

### Pagination

All list endpoints share one pagination convention: `offset` + `limit` query parameters.

```
?offset=0&limit=20    # First page
?offset=20&limit=20   # Second page
```

### Resource ID formats

| Resource | Format | Example |
|---|---|---|
| User ID | Numeric, 10 digits | `3469901296` |
| Design ID | Numeric, 7 digits | `2416782` |
| Instance ID | Numeric, 7 digits | `2650240` |
| Comment ID | Numeric, 7 digits | `4177733` |
| Task ID | Numeric, 9 digits | `788462557` |
| Profile ID | Numeric, 9 digits | `635995371` |
| Printer serial | `{region}{hex}` | `USf86740b8413939` |
| Analytics UID | UUID v1 | `65c31ea0-cd74-11ed-b18f-39cf197fa3d4` |

### Event/telemetry service

Client analytics events are sent to a separate domain from the main API host:

| Endpoint | Purpose |
|---|---|
| `POST https://event.bblmw.com/app2/home` | Home screen events |
| `POST https://event.bblmw.com/app2/makerworld` | MakerWorld browsing events |

### IP geolocation

On startup, the app queries a third-party IP geolocation service to drive regional content serving:

```
GET http://ip-api.com/json/?fields=status,message,continent,continentCode,...
```

---

## Complete Print-from-MakerWorld Workflow

The end-to-end sequence of calls a client makes to go from browsing MakerWorld to printing a
downloaded model on a physical printer:

1. **Browse** — `GET /search-service/select/design/nav?navKey=Trending` to list trending designs.
2. **View design** — `GET /design-service/design/{designId}` to fetch full design details, including
   the default print instance ID.
3. **Check favorite status** — `GET /design-service/my/design/favoriteslist?designId={id}` to see if
   the design is already favorited.
4. **Get ratings** — `GET /comment-service/commentandrating?designId={id}` to fetch comments/ratings
   for display.
5. **Download** — `GET /design-service/instance/{instanceId}/f3mf?type=download` to retrieve the 3MF
   file binary.
6. **Upload to printer** — transfer the 3MF file to the printer's SD card over FTP (port 990, FTPS).
7. **Print** — issue an MQTT print command on the `device/{serial}/request` topic (see
   [`../local-mqtt/connection.md`](../local-mqtt/connection.md) and
   [`../local-mqtt/commands-print-and-upgrade.md`](../local-mqtt/commands-print-and-upgrade.md)
   for the command envelope and print-command shape).

## Discovery Method

These endpoints were reverse-engineered from the Bambu Handy Flutter app, using a combination of:

- Static analysis of the decompiled APK (via `jadx`) to extract URL patterns.
- Live traffic capture of the app's Flutter Dio HTTP client via `adb logcat -s flutter:*`.
- Heap dump scanning to extract JWT tokens for authenticated replay.
- Automated API discovery tooling ([apkre](https://github.com/schwarztim/bambu-mcp)).

Because none of this is sourced from official documentation, field names, parameter sets, and
service boundaries may change without notice between Bambu Handy app releases.

## Source

- `docs/OpenBambuAPI/cloud-http/makerworld-api.md` (full file, 527 lines) — reorganized into this
  location as part of the `docs/unified/` merge; cross-references updated to point at
  [`auth-and-account.md`](auth-and-account.md), [`device-and-slicer-config.md`](device-and-slicer-config.md),
  [`project-and-tasks.md`](project-and-tasks.md), and [`undocumented-endpoints.md`](undocumented-endpoints.md)
  instead of the pre-split `cloud-http.md`; the local-MQTT cross-references were re-pointed at
  `docs/unified/local-mqtt/`. The service count in the summary table was corrected from the source's "8" to "12" to
  match the number of distinct service prefixes actually documented on the page (design-service,
  design-user-service, design-recommend-service, comment-service, search-service, operation-service,
  aftersale-service, point-service, report-service, task-service, analysis-st, and the additional
  user-service endpoints).
- `references/OpenBambuAPI/cloud-makerworld.md` lines 1-480 (full file: Design Service, Design User
  Service, Design Recommend Service, Comment Service, Search Service, Operation Service, Aftersale
  Service, Point Service, Report Service, Task Service, Analysis Service, Additional User Service
  Endpoints, Common Patterns, Complete Print-from-MakerWorld Workflow, Discovery Method)
