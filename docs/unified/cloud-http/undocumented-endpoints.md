# Cloud HTTP API: Undocumented Endpoints (Bambu Handy APK Reverse Engineering)

This page catalogs endpoints on `api.bambulab.com` that were found by dumping string
constants out of the Bambu Handy Android app's Dart runtime memory, rather than by capturing live
traffic. Because the extraction method only recovers path fragments (and, per the original
reverse-engineering, *infers* HTTP methods from path naming conventions like `GET` for reads and
`POST` for mutations), **no request or response bodies are known for almost all of these** — the
tables below are honestly limited to method + path + a short description of the presumed purpose.
Where a separate live-traffic-capture OpenAPI spec documents the exact same path, its query
parameters, request/response shape, or example payload are folded in and called out explicitly —
that's the only source of "detail" beyond a bare endpoint name for most rows here.

A handful of endpoints show a **conflict** between the two underlying sources (different HTTP
method or different apparent purpose for the same path). These are flagged inline rather than
silently resolved, since neither source is a formal spec from Bambu Lab itself.

None of these endpoints are printer-hardware/MQTT related — they belong to the MakerWorld / Bambu
Handy account and community backend, exposed on the same `api.bambulab.com` (and, per the OpenAPI
spec, mirrored on `makerworld.com/api/v1`) host as the printer-control endpoints documented in
[`auth-and-account.md`](auth-and-account.md), [`device-and-slicer-config.md`](device-and-slicer-config.md),
and [`project-and-tasks.md`](project-and-tasks.md). The MakerWorld-specific endpoints that already
have real field-level documentation (rather than a bare path stub) live in
[`makerworld-api.md`](makerworld-api.md) — this page is the long tail of stubs that never got that
treatment.

## User Service

| Method | Path | Description |
|---|---|---|
| GET | `/v1/user-service/general/config` | General app configuration. Path/purpose only — no further detail in either source. |
| GET | `/v1/user-service/latest/app` | App-update check. OpenAPI confirms GET and the same path but its response schema is untyped ("latest version info"), adding no fields. |
| GET | `/v1/user-service/latest/app2` | A second, apparently newer, app-update check. Path/purpose only. |
| GET | `/v1/user-service/my/firmwarebeta` | Whether the account is enrolled in the beta-firmware program. Path/purpose only. |
| POST | `/v1/user-service/my/identity/verify` | Identity verification (method inferred). Path/purpose only. |
| POST | `/v1/user-service/my/logout` | Ends the current session (method inferred). Path/purpose only. |
| GET | `/v1/user-service/my/message/{id}` | Fetch one message by ID. Path/purpose only — not the same path as OpenAPI's `/user-service/my/messages` (plural, filtered by `type`; see [`auth-and-account.md`](auth-and-account.md)), so no cross-check applies. |
| GET | `/v1/user-service/my/message/count` | Unread message count. OpenAPI confirms GET and this exact path, describing the response only as "counts by category" with no field names. |
| GET | `/v1/user-service/my/message/device/taskstatus` | Notification status for device/print-task events (e.g. for badge counts). OpenAPI confirms GET and this exact path with the same "badge count" framing, no field names. |
| GET | `/v1/user-service/my/message/latest` | Most recent message. OpenAPI confirms GET and this exact path, no field names given. |
| POST | `/v1/user-service/my/message/read` | Marks messages as read. OpenAPI confirms POST and this exact path; response is bodiless (bare 200). |
| GET | `/v1/user-service/my/model/profile` | User's printer/model profile. OpenAPI confirms GET and this exact path and adds two optional query params: `profileId` (string) and `modelId` (string) — otherwise still an untyped response. |
| GET | `/v1/user-service/my/password/verifiedstatus` | Whether the account's password has been (re-)verified recently. Path/purpose only. |
| POST | `/v1/user-service/my/password/verify` | Verifies the current password (method inferred). Path/purpose only. |
| GET | `/v1/user-service/my/profile` | User profile. Path/purpose only — distinct from `design-user-service`'s MakerWorld profile endpoint (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/user-service/my/rating` | User's rating (e.g. app-store style prompt state). Path/purpose only. |
| GET | `/v1/user-service/my/rating/popup` | Whether to show a rating-prompt popup. Path/purpose only. |
| GET | `/v1/user-service/my/task/{id}` | Fetch one print task by ID. OpenAPI confirms GET and the same `/user-service/my/task/{taskId}` path, response described only as "task details," no field names. |
| GET | `/v1/user-service/my/task/printedplates` | Printed-plate history for a task. OpenAPI confirms GET and this exact path, and adds a required query parameter `instanceId` (integer) — otherwise still an untyped response. |
| GET | `/v1/user-service/my/tfa` | Two-factor-auth settings for the account. Path/purpose only. |
| GET | `/v1/user-service/my/tfa/name` | Display name of a registered TFA device. Path/purpose only. |
| GET | `/v1/user-service/my/tfas` | List of all registered TFA devices. Path/purpose only. |
| GET | `/v1/user-service/my/totp/secret` | TOTP secret for setting up an authenticator app. Path/purpose only. |
| POST | `/v1/user-service/my/upload` | Generic file upload (method inferred). Path/purpose only. |
| POST | `/v1/user-service/user/consent` | Records user consent (e.g. GDPR/ToS) (method inferred). Path/purpose only. |
| POST | `/v1/user-service/user/devicetoken` | Registers a push-notification device token. OpenAPI confirms POST and this exact path; response is bodiless (bare 200, "token registered"). |
| POST | `/v1/user-service/user/resetpassword` | Initiates a password reset (method inferred). Path/purpose only. |
| POST | `/v1/user-service/user/sendsmscode` | Sends an SMS verification code (method inferred). Path/purpose only. |
| POST | `/v1/user-service/user/signup` | Account registration (method inferred). Path/purpose only. |
| POST | `/v1/user-service/user/signuporlogin` | Combined signup-or-login flow (method inferred). Path/purpose only. |
| POST | `/v1/user-service/user/tfa/login` | Completes login with a two-factor code (method inferred). Path/purpose only. |

## IoT Service

| Method | Path | Description |
|---|---|---|
| GET | `/v1/iot-service/api/slicer2d/settings/bbl_material/{id}` | 2D-slicer material settings by ID. Path/purpose only — note the `slicer2d` segment is distinct from the `slicer` (3D) settings/resource endpoints documented in [`device-and-slicer-config.md`](device-and-slicer-config.md). |
| GET | `/v1/iot-service/api/user/applications/{id}` | Per-application data by ID, scoped to the user. Path/purpose only. OpenAPI documents a *different*, longer path (`/iot-service/api/user/applications/{appToken}/cert`, an X.509-certificate exchange for the post-January-2025 firmware auth flow) — it is not clear whether that is the same endpoint with an omitted `/cert` suffix or a genuinely separate one, so no detail is carried over here. |
| GET | `/v1/iot-service2/api/user/device/file_download` | Device file download. Note the host path uses `iot-service2`, not `iot-service` — apparently a separate service deployment/version. Path/purpose only. |

## Design Service

| Method | Path | Description |
|---|---|---|
| GET | `/v1/design-service/contest/list` | List of MakerWorld design contests. OpenAPI confirms GET and this exact path, describing it as active-and-past contests, no further fields. |
| GET | `/v1/design-service/design/{id}` | Full design details by ID. Documented with full field-level detail in [`makerworld-api.md`](makerworld-api.md) as `GET /v1/design-service/design/{designId}`. |
| GET | `/v1/design-service/design/awarded` | Designs that have won an award/contest. Path/purpose only. |
| GET | `/v1/design-service/design/category` | Design category list. Path/purpose only. |
| GET | `/v1/design-service/design/ids` | Batch lookup of designs by a list of IDs. Path/purpose only. |
| POST | `/v1/design-service/draft/sliceerror` | **Conflicting sources.** The APK's method inference calls this POST, "report a slice error for a draft." OpenAPI documents the same exact path as GET, "get drafts with slice errors" (i.e. reading a list, not submitting one — this is the GET form documented in [`makerworld-api.md`](makerworld-api.md)). Both could be right if the path is overloaded by verb (GET to list, POST to report), but neither source confirms that — documented here as-is from both angles rather than picking one. |
| GET | `/v1/design-service/favorites-collections/tab` | Tabs for the favorites-collections UI. Path/purpose only. |
| GET | `/v1/design-service/favorites-pinned` | Pinned favorites. Path/purpose only. |
| GET | `/v1/design-service/favorites/{id}` | Get one favorites collection by ID. Path/purpose only. |
| GET | `/v1/design-service/favorites/designs/{id}` | Designs within a favorites collection (or a user's favorited designs). OpenAPI documents the closely-matching path `/design-service/favorites/designs/{userId}` as GET with optional `offset`/`limit` query params (see [`makerworld-api.md`](makerworld-api.md)) — the `{id}` segment naming differs (generic `id` vs `userId`) but the path shape otherwise lines up, so this is likely the same endpoint. |
| GET | `/v1/design-service/favorites/v2/list/{id}` | Favorites list, v2, by ID. Path/purpose only. |
| POST | `/v1/design-service/hiddendesigns/like` | Like a "hidden" design (method inferred). Path/purpose only. |
| GET | `/v1/design-service/instance/{id}` | Get a design instance by ID. Path/purpose only — distinct from `/design-service/instance/{instanceId}/f3mf`, which downloads the 3MF file for an instance rather than instance metadata (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/design-service/my/design/favoriteslist` | **Possible conflict.** The APK's naming calls this "my favorited designs list." OpenAPI documents the same exact path as GET but describes it as "check if design is favorited," taking an optional `designId` query param and returning a favorited/not status rather than a list (this is the interpretation documented in [`makerworld-api.md`](makerworld-api.md)). These may be two use-modes of one endpoint (omit `designId` → list, pass it → status check) but that is not confirmed by either source. |
| GET | `/v1/design-service/my/design/follow` | Designs from creators the user follows. Path/purpose only. |
| GET | `/v1/design-service/my/design/history` | Design view history. Path/purpose only. |
| GET | `/v1/design-service/my/design/like` | Designs the user has liked. OpenAPI confirms GET and this exact path, adding optional `offset`/`limit` query params, consistent with the "liked designs" description (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/design-service/my/favorites` | User's favorites collections. Path/purpose only. |
| GET | `/v1/design-service/my/favorites/{id}` | Get one specific favorites collection. Path/purpose only. |
| GET | `/v1/design-service/my/favorites/crowdfunding/designs` | Favorited crowdfunding designs. Path/purpose only. |
| GET | `/v1/design-service/my/favorites/like/invalid` | Liked favorites that are no longer valid (e.g. deleted designs). Path/purpose only. |
| GET | `/v1/design-service/my/favorites/listlite` | Lightweight favorites list. OpenAPI confirms GET and this exact path, describing the response as "array of design IDs only" — confirming the "lite" framing means IDs without full design objects (see [`makerworld-api.md`](makerworld-api.md)). |
| POST | `/v1/design-service/my/favorites/v2/like` | Like a favorites entry, v2 (method inferred). Path/purpose only. |
| GET | `/v1/design-service/my/instance/{id}` | Get one of the user's own design instances by ID. Path/purpose only. |
| GET | `/v1/design-service/my/instance/published` | User's published design instances. Path/purpose only. |
| GET | `/v1/design-service/my/instance2d/published` | User's published 2D design instances. Path/purpose only. |
| GET | `/v1/design-service/my/preset/published` | User's published presets. Path/purpose only. |
| GET | `/v1/design-service/my/publisheddesigns` | User's published designs. Path/purpose only. |
| POST | `/v1/design-service/my/quick-boost-design` | Quick-boost a design (method inferred). Path/purpose only — distinct from `point-service`'s `boostdesign`/`quickboostdesign` endpoints below, which appear to be the points-economy side of boosting. |
| GET | `/v1/design-service/published/{id}` | Get a published design by ID. Path/purpose only. |
| GET | `/v1/design-service/publisheddesigns/{params}` | Listing of published designs, with an opaque `{params}` path segment (likely encoding filters/pagination). Path/purpose only. |

## Design User Service

| Method | Path | Description |
|---|---|---|
| GET | `/v1/design-user-service/countries` | Country list (e.g. for a profile/address form). Path/purpose only. |
| GET | `/v1/design-user-service/device/names` | Mapping of device IDs/models to display names. Path/purpose only. |
| GET | `/v1/design-user-service/filament/config` | Filament configuration data. Path/purpose only. |
| DELETE | `/v1/design-user-service/my/blacklist/{id}` | Remove an entry from the user's blacklist. Path/purpose only. |
| GET | `/v1/design-user-service/my/blacklist` | Get the user's blacklist. Path/purpose only. |
| DELETE | `/v1/design-user-service/my/blocklist/{id}` | Remove an entry from the user's blocklist. Path/purpose only. |
| GET | `/v1/design-user-service/my/blocklist` | Get the user's blocklist. Path/purpose only — note both `blacklist` and `blocklist` paths exist side by side in the source; not clearly explained as distinct concepts vs. a naming inconsistency. |
| GET | `/v1/design-user-service/my/filament/v2` | User's saved filaments, v2. Path/purpose only. |
| POST | `/v1/design-user-service/my/filament/v2/ams/sync` | Sync filaments with an AMS unit (method inferred). Path/purpose only. |
| POST | `/v1/design-user-service/my/filament/v2/batch` | Batch filament operations (method inferred). Path/purpose only. |
| POST | `/v1/design-user-service/my/follow/{id}` | Follow or unfollow a user (method inferred, toggle semantics unconfirmed). Path/purpose only. |
| GET | `/v1/design-user-service/my/follow/mutual` | Users who mutually follow each other with the current user. OpenAPI confirms GET and this exact path, describing the response only as "mutual follow list," no field names (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/design-user-service/my/im/token` | Token for the instant-messaging service. Path/purpose only. |
| POST | `/v1/design-user-service/my/makerworld/init` | Initializes a MakerWorld profile for the account (method inferred). Path/purpose only. |
| GET | `/v1/design-user-service/my/permission` | User's permission flags. OpenAPI confirms GET and this exact path, adding a required query param `permType` with enum values `0` (general) and `6` (upload) — the only endpoint in this section where OpenAPI supplies enum semantics beyond a bare path (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/design-user-service/my/printingexperience` | Data about the user's printing experience/history (e.g. for onboarding). Path/purpose only. |
| GET | `/v1/design-user-service/my/process-files` | Files related to an in-progress process (e.g. slicing/upload pipeline). Path/purpose only. |
| GET | `/v1/design-user-service/my/profile` | MakerWorld user profile. OpenAPI confirms GET and this exact path, adding an optional `immediacy` boolean query param described as forcing a non-cached response (see [`makerworld-api.md`](makerworld-api.md)). |
| POST | `/v1/design-user-service/my/upload` | Generic file upload for MakerWorld (method inferred). Path/purpose only. |
| GET | `/v1/design-user-service/user/{id}` | Get another user's profile by ID. Path/purpose only. |
| GET | `/v1/design-user-service/user/profile/{id}` | Get another user's profile details (fuller than `user/{id}`?). Path/purpose only — relationship between this and `user/{id}` is not explained by either source. |
| POST | `/v1/design-user-service/user/upload/picsearch` | Upload an image for reverse image search (method inferred). Path/purpose only. |

## Design Recommend Service

| Method | Path | Description |
|---|---|---|
| GET | `/v1/design-recommend-service/my/for-you` | Personalized design recommendations. Full field-level detail (including `acceptTypes` content-type codes) documented in [`makerworld-api.md`](makerworld-api.md) as `GET /v1/design-recommend-service/my/for-you`. |

## Community Service

| Method | Path | Description |
|---|---|---|
| GET | `/v1/community-service/exclusive-designs` | Designs exclusive to the community program. Path/purpose only. |
| GET | `/v1/community-service/my/post` | User's own community posts. Path/purpose only. |
| GET | `/v1/community-service/my/post/comment` | Comments on the user's own posts. Path/purpose only. |
| GET | `/v1/community-service/my/post/following` | Posts from followed users. Path/purpose only. |
| GET | `/v1/community-service/my/post/like` | Posts the user has liked. Path/purpose only. |
| POST | `/v1/community-service/post` | Create a community post (method inferred). Path/purpose only. |
| GET | `/v1/community-service/post/{id}` | Get a post by ID. Path/purpose only. |
| GET | `/v1/community-service/post/for-you` | Personalized "for you" post feed. Path/purpose only. |
| GET | `/v1/community-service/post/search` | Search posts. Path/purpose only. |
| GET | `/v1/community-service/tag/{id}` | Get a tag by ID. Path/purpose only. |
| GET | `/v1/community-service/tag/hot` | Currently trending tags. Path/purpose only. |
| GET | `/v1/community-service/tag/suggest` | Suggested tags (e.g. while composing a post). Path/purpose only. |
| GET | `/v1/community-service/user/{id}` | Community-specific user profile. Path/purpose only. |
| POST | `/v1/community-service/vote/cast/{id}` | Cast a vote on an item (method inferred). Path/purpose only. |
| GET | `/v1/community-service/who-to-follow` | Suggested users to follow. Path/purpose only. |

No `community-service` paths appear in the OpenAPI cross-check spec (it has no `community-service`
tag at all), so none of the above rows have any OpenAPI cross-check.

## Comment Service

| Method | Path | Description |
|---|---|---|
| POST | `/v1/comment-service/comment` | Create a comment (method inferred). Path/purpose only. |
| GET | `/v1/comment-service/comment/{id}` | Get (or, per the source's own note, possibly delete) a comment by ID — the source lists this as serving both GET and delete semantics on one path entry, which is unusual and not resolved by either source. Path/purpose only. |
| POST | `/v1/comment-service/commentandrating` | **Conflicting sources.** The APK's method inference calls this POST, "submit comment and rating combined." OpenAPI documents the identical path as GET, "get comments and ratings for a design" — this GET form (with `designId`, `offset`/`limit`, `type`, `sort` query params) is the one documented in [`makerworld-api.md`](makerworld-api.md). Likely the same path serves GET (fetch) and POST (submit) — plausible, but not confirmed by either source, so both are recorded here rather than merged. |
| POST | `/v1/comment-service/community/comment` | Create a community comment (method inferred). Path/purpose only. |
| GET | `/v1/comment-service/community/comment/{id}` | Get a community comment by ID. Path/purpose only. |
| POST | `/v1/comment-service/community/commentreply` | Reply to a community comment (method inferred). Path/purpose only. |
| GET | `/v1/comment-service/community/commentreply/{id}` | Get a community comment reply by ID. Path/purpose only. |
| GET | `/v1/comment-service/community/rootcomment/{id}` | Get the root comment of a community thread. Path/purpose only. |
| GET | `/v1/comment-service/community/{id}` | Get comments on a community item. Path/purpose only. |
| POST | `/v1/comment-service/message` | Send a direct message (method inferred). Path/purpose only. |
| GET | `/v1/comment-service/message/{id}` | Get a direct message by ID. Path/purpose only. |
| GET | `/v1/comment-service/messagesession/list` | DM inbox / list of message sessions. OpenAPI confirms GET and this exact path, adding query params `userSelect` (default `all`), `typeSelect` (default `all`), `projectScope` (integer, `0`=general, `2`=MakerWorld), and `offset`/`limit` (see [`makerworld-api.md`](makerworld-api.md)). |
| POST | `/v1/comment-service/messagesession/read` | Mark a message session as read (method inferred). Path/purpose only. |
| GET | `/v1/comment-service/pinned/comment` | Pinned comments (e.g. on a design). Path/purpose only. |
| GET | `/v1/comment-service/rating/{id}` | Get a rating by ID. Path/purpose only. |
| POST | `/v1/comment-service/rating/customize` | Submit a customized rating (method inferred). Path/purpose only. |
| GET | `/v1/comment-service/rating/inst/{id}` | Rating for a design instance. OpenAPI confirms GET and this exact path (`{instanceId}`), describing the response only as "rating data," no field names (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/comment-service/rating/my` | Ratings the user has given. Path/purpose only. |
| GET | `/v1/comment-service/rating/reply/{id}` | A reply to a rating, by ID. Path/purpose only. |
| GET | `/v1/comment-service/rating/reply/reply/{id}` | A reply to a rating reply, by ID (doubly-nested threading). Path/purpose only. |
| GET | `/v1/comment-service/ratingreply/{id}` | Rating reply, via an alternate (no-slash) path form. Path/purpose only. |

## IM Service

| Method | Path | Description |
|---|---|---|
| POST | `/v1/im-service/msg` | Send an instant message (method inferred). Path/purpose only. |

No `im-service` paths appear in the OpenAPI cross-check spec, so no OpenAPI cross-check applies to
this endpoint.

## Search Service

| Method | Path | Description |
|---|---|---|
| GET | `/v1/search-service/cfg2` | Search configuration, v2. OpenAPI confirms GET and this exact path, describing the response as including category definitions, filter options, and sort parameters for the search feature. |
| GET | `/v1/search-service/design/{id}` | Search for/look up a design by ID. Path/purpose only — distinct from `/search-service/design/{designId}/relate` (related-designs lookup, documented in [`makerworld-api.md`](makerworld-api.md)), which is a different endpoint under the same prefix. |
| GET | `/v1/search-service/homepage/nav` | Navigation config for the MakerWorld homepage. OpenAPI confirms GET and this exact path, describing the response as "navigation categories and sections" (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/search-service/recommand/youlike` | Recommended-for-you designs. OpenAPI confirms GET and this exact path — and notes the path itself contains a typo (`recommand`, not `recommend`), which is a genuine wire-format fact worth preserving verbatim since it affects how you'd actually call the endpoint (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/search-service/search/user` | Search for users. Path/purpose only. |
| GET | `/v1/search-service/searchlist` | General search results listing. Path/purpose only. |
| GET | `/v1/search-service/select/all` | "Select all" across search results (bulk-select UI action, or an aggregate "everything" search — unclear). Path/purpose only. |
| GET | `/v1/search-service/select/design/nav` | Browse designs by category/navigation key. OpenAPI confirms GET and this exact path, adding a required `navKey` query param (observed example values `Trending`, `category_400` for Toys, `category_800` for Home) plus `offset`/`limit` (default 20) (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/search-service/select/design2` | Browse designs, v2. OpenAPI confirms GET and this exact path, describing it as an updated version of `select/design/nav` with the same `navKey`/`offset`/`limit` (default 20) query params. |
| GET | `/v1/search-service/select/favorites` | Search within favorites. Path/purpose only. |
| GET | `/v1/search-service/select/user/top` | Top users (e.g. leaderboard). Path/purpose only. |
| GET | `/v1/search-service/suggest` | Search suggestions/autocomplete. Path/purpose only. |
| GET | `/v1/search-service/suggest2` | Search suggestions/autocomplete, v2. Path/purpose only. |

## Hub Service

| Method | Path | Description |
|---|---|---|
| GET | `/v1/hub-service/academy/client/course/categories/tree/app` | Category tree for an in-app "academy"/learning-course feature. Path/purpose only. |

No `hub-service` paths appear in the OpenAPI cross-check spec, so no OpenAPI cross-check applies to
this endpoint.

## Task Service

| Method | Path | Description |
|---|---|---|
| GET | `/v1/task-service/task/{id}` | Get a task by ID. Path/purpose only. |
| GET | `/v1/task-service/user/taskv2` | User's v2-format tasks. Path/purpose only — OpenAPI documents a similarly-named but distinct path, `/task-service/user/taskv2/multi` (note the extra `/multi` segment), as GET with a `taskNames` query param (comma-separated onboarding task identifiers, e.g. `app_newbie_task_v2,app_newbie_task_v3`) returning per-task completion status (see [`makerworld-api.md`](makerworld-api.md)). Since the path doesn't match exactly, this is noted as a related-but-distinct endpoint rather than folded into the row above. |
| GET | `/v1/task-service/user/taskv2/displayPopup/{id}` | Whether to show a popup for a given v2 task. Path/purpose only. |
| GET | `/v1/task-service/usertask/display/beginnerGuide/{id}` | Whether/how to display a beginner's-guide task. Path/purpose only. |

## Operation Service

| Method | Path | Description |
|---|---|---|
| GET | `/v1/operation-service/apphomepage` | App homepage content. OpenAPI confirms GET and this exact path, describing the response as banners, featured content, and section ordering (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/operation-service/bbl/activity` | Bambu Lab promotional activities/events. Path/purpose only. |
| GET | `/v1/operation-service/configuration` | App-wide configuration. OpenAPI confirms GET and this exact path, describing the response as feature flags, URLs, and global settings (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/operation-service/contest/{id}` | Contest details by ID. OpenAPI confirms GET and this exact path (`{contestId}`), describing the response as rules, schedule, entry requirements, and prize information. |
| GET | `/v1/operation-service/contest/awardlist` | List of contest awards/winners. Path/purpose only. |
| GET | `/v1/operation-service/contest/preview` | Contest preview (e.g. before entry period ends). Path/purpose only. |
| GET | `/v1/operation-service/favorites-collections/cfg` | Configuration for the favorites-collections feature. Path/purpose only. |
| GET | `/v1/operation-service/official/guide/{id}` | An official guide document by ID. Path/purpose only. |
| GET | `/v1/operation-service/official/guides` | List of official guides. Path/purpose only. |
| GET | `/v1/operation-service/popularcreators` | Popular/featured creators. Path/purpose only. |
| GET | `/v1/operation-service/support/list` | List of support resources. Path/purpose only. |
| POST | `/v1/operation-service/userContestDesign` | **Conflicting sources.** The APK's method inference calls this POST, "submit a design to a contest." OpenAPI documents the identical path as GET, "get designs submitted by the current user to contests" (i.e. reading the user's own entries, not submitting). Both are recorded here since neither source is authoritative on the method. |

## Point Service

| Method | Path | Description |
|---|---|---|
| POST | `/v1/point-service/boost/boostdesign` | **Conflicting sources.** The APK's method inference calls this POST, "boost a design" (i.e. spend points to promote it). OpenAPI documents the identical path as GET, "get design boost status," with a required `designId` query param — this GET form is the one documented in [`makerworld-api.md`](makerworld-api.md). Plausibly the same path is overloaded (POST to spend/boost, GET to check status) but that is not confirmed by either source. |
| GET | `/v1/point-service/boost/boostingright` | Whether the user currently has the right/ability to boost a design. Path/purpose only. |
| POST | `/v1/point-service/boost/quickboostdesign` | Quick-boost a design (method inferred). Path/purpose only. |
| GET | `/v1/point-service/giftcard/selfBuiltStatus` | Status of a "self-built" gift card feature. Path/purpose only. |
| GET | `/v1/point-service/point-bill/my` | User's points transaction history. Path/purpose only. |
| GET | `/v1/point-service/product/listTaskOptionsV2` | Task options available for earning points, v2. Path/purpose only. |
| GET | `/v1/point-service/product/pointShops` | Points-redeemable shop listings. Path/purpose only. |
| GET | `/v1/point-service/product/products` | General product listings (points economy). Path/purpose only. |
| POST | `/v1/point-service/redeem` | Redeem points for a product (method inferred). Path/purpose only. |
| GET | `/v1/point-service/redeem/detail` | Details of a redemption. Path/purpose only. |
| GET | `/v1/point-service/redeem/history` | History of past redemptions. Path/purpose only. |
| POST | `/v1/point-service/redeem/task/multi` | Redeem multiple tasks at once (method inferred). Path/purpose only. |
| POST | `/v1/point-service/redeemPointByTask` | Redeem points by completing a specific task (method inferred). Path/purpose only. |
| POST | `/v1/point-service/redeemProductByTask` | Redeem a product by completing a specific task (method inferred). Path/purpose only. |
| GET | `/v1/point-service/summary` | Points balance summary. Path/purpose only. |

## Report Service

| Method | Path | Description |
|---|---|---|
| POST | `/v1/report-service/community/report` | Report a piece of community content (method inferred). Path/purpose only. |
| GET | `/v1/report-service/my/appeal` | The user's own appeal (singular). Path/purpose only. |
| GET | `/v1/report-service/my/appealed` | Reports the user has appealed. Path/purpose only. |
| GET | `/v1/report-service/my/claim` | The user's own IP-infringement claim(s). Path/purpose only. |
| GET | `/v1/report-service/my/defense` | The user's own defense response(s) to a claim/report. Path/purpose only. |
| POST | `/v1/report-service/my/ip-infringement-report` | Submit an IP-infringement report (method inferred). Path/purpose only. |
| GET | `/v1/report-service/my/report` | The user's own report (singular). Path/purpose only. |
| GET | `/v1/report-service/my/reports` | List of the user's own reports. Path/purpose only. |
| GET | `/v1/report-service/report/classification` | Category options for filing a report. OpenAPI confirms GET and this exact path, adding an optional `source` query param (observed example `"message"`), and describes the response as moderation-classification options (see [`makerworld-api.md`](makerworld-api.md)). |

## Aftersale Service

| Method | Path | Description |
|---|---|---|
| GET | `/v1/aftersale-service/makerworld/classification` | Ticket-category options specific to MakerWorld support. Path/purpose only. |
| POST | `/v1/aftersale-service/makerworld/create` | Create a MakerWorld support ticket (method inferred). Path/purpose only. |
| GET | `/v1/aftersale-service/makerworld/list` | List of the user's MakerWorld support tickets. Path/purpose only. |
| GET | `/v1/aftersale-service/makerworld/rateurl/{id}` | URL for rating a MakerWorld support interaction. Path/purpose only. |
| GET | `/v1/aftersale-service/makerworld/replylanguage` | Preferred reply language for MakerWorld support. Path/purpose only. |
| GET | `/v1/aftersale-service/makerworld/totalunreadcount` | Unread MakerWorld support ticket count. OpenAPI confirms GET and this exact path, response described only as "unread count," no field names (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/aftersale-service/makerworld/trouble/{id}` | A specific MakerWorld support ticket by ID. Path/purpose only. |
| GET | `/v1/aftersale-service/robot/ai/key/list` | List of keys/tokens for an AI support-bot feature. Path/purpose only. |
| GET | `/v1/aftersale-service/trouble/check/snvalid` | Validates a printer serial number (e.g. before filing a support ticket). Path/purpose only. |
| POST | `/v1/aftersale-service/trouble/classification/ai` | AI-assisted classification of a support issue (method inferred). Path/purpose only. |
| GET | `/v1/aftersale-service/trouble/classificationv2` | Support-issue classification options, v2. Path/purpose only. |
| POST | `/v1/aftersale-service/trouble/create` | Create a general (non-MakerWorld) support ticket (method inferred). Path/purpose only. |
| DELETE | `/v1/aftersale-service/trouble/draft/delete` | Delete a draft support ticket (method inferred). Path/purpose only. |
| POST | `/v1/aftersale-service/trouble/draft/save` | Save a draft support ticket (method inferred). Path/purpose only. |
| GET | `/v1/aftersale-service/trouble/hmscode` | Look up support info by HMS error code. Path/purpose only — likely the account-support-facing counterpart to the HMS error-code databases documented for other reference repos in this project. |
| GET | `/v1/aftersale-service/trouble/list` | List of the user's general support tickets. Path/purpose only. |
| GET | `/v1/aftersale-service/trouble/material` | Material-related troubleshooting info. Path/purpose only. |
| GET | `/v1/aftersale-service/trouble/model` | Model-related troubleshooting info. Path/purpose only. |
| GET | `/v1/aftersale-service/trouble/rateurl/{id}` | URL for rating a general support interaction. Path/purpose only. |
| GET | `/v1/aftersale-service/trouble/recentlycommoninfo` | Recently-common troubleshooting info (e.g. trending issues). Path/purpose only. |
| GET | `/v1/aftersale-service/trouble/region` | Region selection for support purposes. Path/purpose only. |
| GET | `/v1/aftersale-service/trouble/totalunreadcount` | Unread general support ticket count. OpenAPI confirms GET and this exact path, response described only as "unread count," no field names (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/aftersale-service/trouble/trouble/{id}` | A specific general support ticket by ID (note the doubled `trouble/trouble` path segment). Path/purpose only. |

## Source

- `docs/OpenBambuAPI/cloud-http/undocumented-endpoints.md` (full file, 308 lines) — reorganized into
  this location as part of the `docs/unified/` merge; cross-references to sibling MakerWorld
  endpoint detail updated to point at [`makerworld-api.md`](makerworld-api.md), and a reference to
  the pre-split `cloud-http.md`'s slicer settings updated to point at
  [`device-and-slicer-config.md`](device-and-slicer-config.md).
- `references/OpenBambuAPI/cloud-http.md` lines 461–1035, specifically the "Undocumented Endpoints
  (Discovered via Bambu Handy APK Reverse Engineering)" section, lines 722–1032 (methodology note at
  lines 722–724, then one table per microservice: User Service 728–762, IoT Service 766–772, Design
  Service 776–810, Design User Service 814–839, Design Recommend Service 843–847, Community Service
  851–869, Comment Service 873–897, IM Service 901–905, Search Service 909–925, Hub Service 929–933,
  Task Service 937–944, Operation Service 948–963, Point Service 967–985, Report Service 989–1001,
  Aftersale Service 1005–1031).
- `references/OpenBambuAPI/api/openapi.yaml` — cross-checked every path in the file (lines 49–1103)
  against the table above; paths that matched exactly or near-exactly are cited inline in their row
  (`/user-service/*`, `/design-service/*`, `/design-user-service/*`,
  `/design-recommend-service/my/for-you`, `/comment-service/*`, `/search-service/*`,
  `/operation-service/*`, `/point-service/boost/boostdesign`, `/report-service/report/classification`,
  `/aftersale-service/*totalunreadcount`, `/task-service/user/taskv2/multi`). No matching paths exist
  in the spec for `community-service`, `im-service`, or `hub-service`, which are called out
  explicitly above.
