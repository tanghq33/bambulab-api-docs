# Cloud HTTP API: Undocumented Endpoints

This page catalogs endpoints on `api.bambulab.com` that are known only as bare path fragments,
rather than from a captured live request/response. HTTP methods for many rows are inferred from
path-naming conventions (`GET` for reads, `POST` for mutations) rather than confirmed from a live
capture, so **no request or response bodies are known for almost all of these** — the tables below
are intentionally limited to method + path + a short description of the presumed purpose. Where an
OpenAPI schema documents the exact same path, its query parameters, request/response shape, or
example payload are folded in below — that's the only source of detail beyond a bare endpoint name
for most rows here.

A handful of endpoints have conflicting evidence for their HTTP method or apparent purpose (e.g. a
naming convention suggesting one verb, and an observed schema suggesting another). These are noted
inline with a plain caveat rather than silently resolved, since no formal specification exists for
them.

None of these endpoints are printer-hardware/MQTT related — they belong to the MakerWorld / Bambu
Handy account and community backend, exposed on the same `api.bambulab.com` (mirrored on
`makerworld.com/api/v1`) host as the printer-control endpoints documented in
[`auth-and-account.md`](auth-and-account.md), [`device-and-slicer-config.md`](device-and-slicer-config.md),
and [`project-and-tasks.md`](project-and-tasks.md). The MakerWorld-specific endpoints that already
have real field-level documentation (rather than a bare path stub) live in
[`makerworld-api.md`](makerworld-api.md) — this page is the long tail of stubs that never got that
treatment.

## User Service

| Method | Path | Description |
|---|---|---|
| GET | `/v1/user-service/general/config` | General app configuration. Path/purpose only. |
| GET | `/v1/user-service/latest/app` | App-update check. Response schema is untyped ("latest version info"). |
| GET | `/v1/user-service/latest/app2` | A second, apparently newer, app-update check. Path/purpose only. |
| GET | `/v1/user-service/my/firmwarebeta` | Whether the account is enrolled in the beta-firmware program. Path/purpose only. |
| POST | `/v1/user-service/my/identity/verify` | Identity verification. Path/purpose only. |
| POST | `/v1/user-service/my/logout` | Ends the current session. Path/purpose only. |
| GET | `/v1/user-service/my/message/{id}` | Fetch one message by ID. Not the same path as the plural `/user-service/my/messages` (filtered by `type`; see [`auth-and-account.md`](auth-and-account.md)). |
| GET | `/v1/user-service/my/message/count` | Unread message count, broken down by category. |
| GET | `/v1/user-service/my/message/device/taskstatus` | Notification status for device/print-task events (e.g. for badge counts). |
| GET | `/v1/user-service/my/message/latest` | Most recent message. |
| POST | `/v1/user-service/my/message/read` | Marks messages as read. Response is bodiless (bare 200). |
| GET | `/v1/user-service/my/model/profile` | User's printer/model profile. Optional query params: `profileId` (string), `modelId` (string). |
| GET | `/v1/user-service/my/password/verifiedstatus` | Whether the account's password has been (re-)verified recently. Path/purpose only. |
| POST | `/v1/user-service/my/password/verify` | Verifies the current password. Path/purpose only. |
| GET | `/v1/user-service/my/profile` | User profile — distinct from `design-user-service`'s MakerWorld profile endpoint (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/user-service/my/rating` | User's rating (e.g. app-store style prompt state). Path/purpose only. |
| GET | `/v1/user-service/my/rating/popup` | Whether to show a rating-prompt popup. Path/purpose only. |
| GET | `/v1/user-service/my/task/{id}` | Fetch one print task by ID. Response described only as "task details." |
| GET | `/v1/user-service/my/task/printedplates` | Printed-plate history for a task. Required query parameter `instanceId` (integer). |
| GET | `/v1/user-service/my/tfa` | Two-factor-auth settings for the account. Path/purpose only. |
| GET | `/v1/user-service/my/tfa/name` | Display name of a registered TFA device. Path/purpose only. |
| GET | `/v1/user-service/my/tfas` | List of all registered TFA devices. Path/purpose only. |
| GET | `/v1/user-service/my/totp/secret` | TOTP secret for setting up an authenticator app. Path/purpose only. |
| POST | `/v1/user-service/my/upload` | Generic file upload. Path/purpose only. |
| POST | `/v1/user-service/user/consent` | Records user consent (e.g. GDPR/ToS). Path/purpose only. |
| POST | `/v1/user-service/user/devicetoken` | Registers a push-notification device token. Response is bodiless (bare 200, "token registered"). |
| POST | `/v1/user-service/user/resetpassword` | Initiates a password reset. Path/purpose only. |
| POST | `/v1/user-service/user/sendsmscode` | Sends an SMS verification code. Path/purpose only. |
| POST | `/v1/user-service/user/signup` | Account registration. Path/purpose only. |
| POST | `/v1/user-service/user/signuporlogin` | Combined signup-or-login flow. Path/purpose only. |
| POST | `/v1/user-service/user/tfa/login` | Completes login with a two-factor code. Path/purpose only. |

## IoT Service

| Method | Path | Description |
|---|---|---|
| GET | `/v1/iot-service/api/slicer2d/settings/bbl_material/{id}` | 2D-slicer material settings by ID. The `slicer2d` segment is distinct from the `slicer` (3D) settings/resource endpoints documented in [`device-and-slicer-config.md`](device-and-slicer-config.md). |
| GET | `/v1/iot-service/api/user/applications/{id}` | Per-application data by ID, scoped to the user. A related, longer path (`/iot-service/api/user/applications/{appToken}/cert`) performs an X.509-certificate exchange for the post-January-2025 firmware auth flow; it isn't confirmed whether that's the same endpoint with an omitted `/cert` suffix or a genuinely separate one. |
| GET | `/v1/iot-service2/api/user/device/file_download` | Device file download. Note the host path uses `iot-service2`, not `iot-service` — apparently a separate service deployment/version. Path/purpose only. |

## Design Service

| Method | Path | Description |
|---|---|---|
| GET | `/v1/design-service/contest/list` | List of active and past MakerWorld design contests. |
| GET | `/v1/design-service/design/{id}` | Full design details by ID. Documented with full field-level detail in [`makerworld-api.md`](makerworld-api.md) as `GET /v1/design-service/design/{designId}`. |
| GET | `/v1/design-service/design/awarded` | Designs that have won an award/contest. Path/purpose only. |
| GET | `/v1/design-service/design/category` | Design category list. Path/purpose only. |
| GET | `/v1/design-service/design/ids` | Batch lookup of designs by a list of IDs. Path/purpose only. |
| POST | `/v1/design-service/draft/sliceerror` | Reports a slice error for a draft. The same path also serves `GET`, to list drafts with slice errors (documented in [`makerworld-api.md`](makerworld-api.md)) — most likely the path is overloaded by verb (GET to list, POST to report). |
| GET | `/v1/design-service/favorites-collections/tab` | Tabs for the favorites-collections UI. Path/purpose only. |
| GET | `/v1/design-service/favorites-pinned` | Pinned favorites. Path/purpose only. |
| GET | `/v1/design-service/favorites/{id}` | Get one favorites collection by ID. Path/purpose only. |
| GET | `/v1/design-service/favorites/designs/{id}` | Designs within a favorites collection, or a user's favorited designs — closely related to `GET /v1/design-service/favorites/designs/{userId}` (see [`makerworld-api.md`](makerworld-api.md)), which supports optional `offset`/`limit` query params. |
| GET | `/v1/design-service/favorites/v2/list/{id}` | Favorites list, v2, by ID. Path/purpose only. |
| POST | `/v1/design-service/hiddendesigns/like` | Like a "hidden" design. Path/purpose only. |
| GET | `/v1/design-service/instance/{id}` | Get a design instance by ID — distinct from `/design-service/instance/{instanceId}/f3mf`, which downloads the 3MF file for an instance rather than instance metadata (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/design-service/my/design/favoriteslist` | Checks whether specific designs are in the current user's favorites list, via an optional `designId` query parameter (see [`makerworld-api.md`](makerworld-api.md)). Omitting `designId` may return the full favorites list instead of a single status check, though that dual behavior isn't fully confirmed. |
| GET | `/v1/design-service/my/design/follow` | Designs from creators the user follows. Path/purpose only. |
| GET | `/v1/design-service/my/design/history` | Design view history. Path/purpose only. |
| GET | `/v1/design-service/my/design/like` | Designs the user has liked, with optional `offset`/`limit` query params (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/design-service/my/favorites` | User's favorites collections. Path/purpose only. |
| GET | `/v1/design-service/my/favorites/{id}` | Get one specific favorites collection. Path/purpose only. |
| GET | `/v1/design-service/my/favorites/crowdfunding/designs` | Favorited crowdfunding designs. Path/purpose only. |
| GET | `/v1/design-service/my/favorites/like/invalid` | Liked favorites that are no longer valid (e.g. deleted designs). Path/purpose only. |
| GET | `/v1/design-service/my/favorites/listlite` | Lightweight favorites list — an array of design IDs only, without full design objects (see [`makerworld-api.md`](makerworld-api.md)). |
| POST | `/v1/design-service/my/favorites/v2/like` | Like a favorites entry, v2. Path/purpose only. |
| GET | `/v1/design-service/my/instance/{id}` | Get one of the user's own design instances by ID. Path/purpose only. |
| GET | `/v1/design-service/my/instance/published` | User's published design instances. Path/purpose only. |
| GET | `/v1/design-service/my/instance2d/published` | User's published 2D design instances. Path/purpose only. |
| GET | `/v1/design-service/my/preset/published` | User's published presets. Path/purpose only. |
| GET | `/v1/design-service/my/publisheddesigns` | User's published designs. Path/purpose only. |
| POST | `/v1/design-service/my/quick-boost-design` | Quick-boost a design — distinct from `point-service`'s `boostdesign`/`quickboostdesign` endpoints below, which appear to be the points-economy side of boosting. Path/purpose only. |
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
| GET | `/v1/design-user-service/my/blocklist` | Get the user's blocklist. Both `blacklist` and `blocklist` paths exist side by side; whether these are distinct concepts or a naming inconsistency is unclear. |
| GET | `/v1/design-user-service/my/filament/v2` | User's saved filaments, v2. Path/purpose only. |
| POST | `/v1/design-user-service/my/filament/v2/ams/sync` | Sync filaments with an AMS unit. Path/purpose only. |
| POST | `/v1/design-user-service/my/filament/v2/batch` | Batch filament operations. Path/purpose only. |
| POST | `/v1/design-user-service/my/follow/{id}` | Follow or unfollow a user (toggle semantics not fully confirmed). Path/purpose only. |
| GET | `/v1/design-user-service/my/follow/mutual` | Users who mutually follow each other with the current user (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/design-user-service/my/im/token` | Token for the instant-messaging service. Path/purpose only. |
| POST | `/v1/design-user-service/my/makerworld/init` | Initializes a MakerWorld profile for the account. Path/purpose only. |
| GET | `/v1/design-user-service/my/permission` | User's permission flags, via a required `permType` query parameter with enum values `0` (general) and `6` (upload) (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/design-user-service/my/printingexperience` | Data about the user's printing experience/history (e.g. for onboarding). Path/purpose only. |
| GET | `/v1/design-user-service/my/process-files` | Files related to an in-progress process (e.g. slicing/upload pipeline). Path/purpose only. |
| GET | `/v1/design-user-service/my/profile` | MakerWorld user profile, with an optional `immediacy` boolean query param that forces a non-cached response (see [`makerworld-api.md`](makerworld-api.md)). |
| POST | `/v1/design-user-service/my/upload` | Generic file upload for MakerWorld. Path/purpose only. |
| GET | `/v1/design-user-service/user/{id}` | Get another user's profile by ID. Path/purpose only. |
| GET | `/v1/design-user-service/user/profile/{id}` | Get another user's profile details (fuller than `user/{id}`); the exact relationship between the two isn't explained. |
| POST | `/v1/design-user-service/user/upload/picsearch` | Upload an image for reverse image search. Path/purpose only. |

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
| POST | `/v1/community-service/post` | Create a community post. Path/purpose only. |
| GET | `/v1/community-service/post/{id}` | Get a post by ID. Path/purpose only. |
| GET | `/v1/community-service/post/for-you` | Personalized "for you" post feed. Path/purpose only. |
| GET | `/v1/community-service/post/search` | Search posts. Path/purpose only. |
| GET | `/v1/community-service/tag/{id}` | Get a tag by ID. Path/purpose only. |
| GET | `/v1/community-service/tag/hot` | Currently trending tags. Path/purpose only. |
| GET | `/v1/community-service/tag/suggest` | Suggested tags (e.g. while composing a post). Path/purpose only. |
| GET | `/v1/community-service/user/{id}` | Community-specific user profile. Path/purpose only. |
| POST | `/v1/community-service/vote/cast/{id}` | Cast a vote on an item. Path/purpose only. |
| GET | `/v1/community-service/who-to-follow` | Suggested users to follow. Path/purpose only. |

This service has no accompanying OpenAPI schema, so none of the above rows have further detail
beyond a bare path stub.

## Comment Service

| Method | Path | Description |
|---|---|---|
| POST | `/v1/comment-service/comment` | Create a comment. Path/purpose only. |
| GET | `/v1/comment-service/comment/{id}` | Get a comment by ID. This path may also serve delete semantics on the same route, which is unusual and not fully resolved. |
| POST | `/v1/comment-service/commentandrating` | Submit a comment and rating combined. The same path also serves `GET`, to fetch comments and ratings for a design (with `designId`, `offset`/`limit`, `type`, `sort` query params — documented in [`makerworld-api.md`](makerworld-api.md)); most likely the path is overloaded by verb (GET to fetch, POST to submit). |
| POST | `/v1/comment-service/community/comment` | Create a community comment. Path/purpose only. |
| GET | `/v1/comment-service/community/comment/{id}` | Get a community comment by ID. Path/purpose only. |
| POST | `/v1/comment-service/community/commentreply` | Reply to a community comment. Path/purpose only. |
| GET | `/v1/comment-service/community/commentreply/{id}` | Get a community comment reply by ID. Path/purpose only. |
| GET | `/v1/comment-service/community/rootcomment/{id}` | Get the root comment of a community thread. Path/purpose only. |
| GET | `/v1/comment-service/community/{id}` | Get comments on a community item. Path/purpose only. |
| POST | `/v1/comment-service/message` | Send a direct message. Path/purpose only. |
| GET | `/v1/comment-service/message/{id}` | Get a direct message by ID. Path/purpose only. |
| GET | `/v1/comment-service/messagesession/list` | DM inbox / list of message sessions, with query params `userSelect` (default `all`), `typeSelect` (default `all`), `projectScope` (integer, `0`=general, `2`=MakerWorld), and `offset`/`limit` (see [`makerworld-api.md`](makerworld-api.md)). |
| POST | `/v1/comment-service/messagesession/read` | Mark a message session as read. Path/purpose only. |
| GET | `/v1/comment-service/pinned/comment` | Pinned comments (e.g. on a design). Path/purpose only. |
| GET | `/v1/comment-service/rating/{id}` | Get a rating by ID. Path/purpose only. |
| POST | `/v1/comment-service/rating/customize` | Submit a customized rating. Path/purpose only. |
| GET | `/v1/comment-service/rating/inst/{id}` | Rating for a design instance (`{instanceId}`) (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/comment-service/rating/my` | Ratings the user has given. Path/purpose only. |
| GET | `/v1/comment-service/rating/reply/{id}` | A reply to a rating, by ID. Path/purpose only. |
| GET | `/v1/comment-service/rating/reply/reply/{id}` | A reply to a rating reply, by ID (doubly-nested threading). Path/purpose only. |
| GET | `/v1/comment-service/ratingreply/{id}` | Rating reply, via an alternate (no-slash) path form. Path/purpose only. |

## IM Service

| Method | Path | Description |
|---|---|---|
| POST | `/v1/im-service/msg` | Send an instant message. Path/purpose only. |

This service has no accompanying OpenAPI schema, so no further detail applies to this endpoint.

## Search Service

| Method | Path | Description |
|---|---|---|
| GET | `/v1/search-service/cfg2` | Search configuration, v2 — includes category definitions, filter options, and sort parameters for the search feature. |
| GET | `/v1/search-service/design/{id}` | Search for/look up a design by ID — distinct from `/search-service/design/{designId}/relate` (related-designs lookup, documented in [`makerworld-api.md`](makerworld-api.md)), a different endpoint under the same prefix. |
| GET | `/v1/search-service/homepage/nav` | Navigation config for the MakerWorld homepage — categories and sections (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/search-service/recommand/youlike` | Recommended-for-you designs. The path itself contains a typo (`recommand`, not `recommend`), a genuine wire-format detail worth preserving verbatim since it affects how the endpoint is actually called (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/search-service/search/user` | Search for users. Path/purpose only. |
| GET | `/v1/search-service/searchlist` | General search results listing. Path/purpose only. |
| GET | `/v1/search-service/select/all` | "Select all" across search results (bulk-select UI action, or an aggregate "everything" search — unclear). Path/purpose only. |
| GET | `/v1/search-service/select/design/nav` | Browse designs by category/navigation key, with a required `navKey` query param (observed example values `Trending`, `category_400` for Toys, `category_800` for Home) plus `offset`/`limit` (default 20) (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/search-service/select/design2` | Browse designs, v2 — an updated version of `select/design/nav` with the same `navKey`/`offset`/`limit` (default 20) query params. |
| GET | `/v1/search-service/select/favorites` | Search within favorites. Path/purpose only. |
| GET | `/v1/search-service/select/user/top` | Top users (e.g. leaderboard). Path/purpose only. |
| GET | `/v1/search-service/suggest` | Search suggestions/autocomplete. Path/purpose only. |
| GET | `/v1/search-service/suggest2` | Search suggestions/autocomplete, v2. Path/purpose only. |

## Hub Service

| Method | Path | Description |
|---|---|---|
| GET | `/v1/hub-service/academy/client/course/categories/tree/app` | Category tree for an in-app "academy"/learning-course feature. Path/purpose only. |

This service has no accompanying OpenAPI schema, so no further detail applies to this endpoint.

## Task Service

| Method | Path | Description |
|---|---|---|
| GET | `/v1/task-service/task/{id}` | Get a task by ID. Path/purpose only. |
| GET | `/v1/task-service/user/taskv2` | User's v2-format tasks. A related but distinct path, `/task-service/user/taskv2/multi` (note the extra `/multi` segment), takes a `taskNames` query param (comma-separated onboarding task identifiers, e.g. `app_newbie_task_v2,app_newbie_task_v3`) and returns per-task completion status (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/task-service/user/taskv2/displayPopup/{id}` | Whether to show a popup for a given v2 task. Path/purpose only. |
| GET | `/v1/task-service/usertask/display/beginnerGuide/{id}` | Whether/how to display a beginner's-guide task. Path/purpose only. |

## Operation Service

| Method | Path | Description |
|---|---|---|
| GET | `/v1/operation-service/apphomepage` | App homepage content: banners, featured content, and section ordering (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/operation-service/bbl/activity` | Bambu Lab promotional activities/events. Path/purpose only. |
| GET | `/v1/operation-service/configuration` | App-wide configuration: feature flags, URLs, and global settings (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/operation-service/contest/{id}` | Contest details by ID (`{contestId}`): rules, schedule, entry requirements, and prize information. |
| GET | `/v1/operation-service/contest/awardlist` | List of contest awards/winners. Path/purpose only. |
| GET | `/v1/operation-service/contest/preview` | Contest preview (e.g. before entry period ends). Path/purpose only. |
| GET | `/v1/operation-service/favorites-collections/cfg` | Configuration for the favorites-collections feature. Path/purpose only. |
| GET | `/v1/operation-service/official/guide/{id}` | An official guide document by ID. Path/purpose only. |
| GET | `/v1/operation-service/official/guides` | List of official guides. Path/purpose only. |
| GET | `/v1/operation-service/popularcreators` | Popular/featured creators. Path/purpose only. |
| GET | `/v1/operation-service/support/list` | List of support resources. Path/purpose only. |
| POST | `/v1/operation-service/userContestDesign` | Submit a design to a contest. The same path also serves `GET`, to list designs the current user has submitted to contests; most likely the path is overloaded by verb (GET to read own entries, POST to submit). |

## Point Service

| Method | Path | Description |
|---|---|---|
| POST | `/v1/point-service/boost/boostdesign` | Spend points to boost (promote) a design. The same path also serves `GET`, to check a design's boost status via a required `designId` query param (this GET form is documented in [`makerworld-api.md`](makerworld-api.md)); most likely the path is overloaded by verb (POST to spend/boost, GET to check status). |
| GET | `/v1/point-service/boost/boostingright` | Whether the user currently has the right/ability to boost a design. Path/purpose only. |
| POST | `/v1/point-service/boost/quickboostdesign` | Quick-boost a design. Path/purpose only. |
| GET | `/v1/point-service/giftcard/selfBuiltStatus` | Status of a "self-built" gift card feature. Path/purpose only. |
| GET | `/v1/point-service/point-bill/my` | User's points transaction history. Path/purpose only. |
| GET | `/v1/point-service/product/listTaskOptionsV2` | Task options available for earning points, v2. Path/purpose only. |
| GET | `/v1/point-service/product/pointShops` | Points-redeemable shop listings. Path/purpose only. |
| GET | `/v1/point-service/product/products` | General product listings (points economy). Path/purpose only. |
| POST | `/v1/point-service/redeem` | Redeem points for a product. Path/purpose only. |
| GET | `/v1/point-service/redeem/detail` | Details of a redemption. Path/purpose only. |
| GET | `/v1/point-service/redeem/history` | History of past redemptions. Path/purpose only. |
| POST | `/v1/point-service/redeem/task/multi` | Redeem multiple tasks at once. Path/purpose only. |
| POST | `/v1/point-service/redeemPointByTask` | Redeem points by completing a specific task. Path/purpose only. |
| POST | `/v1/point-service/redeemProductByTask` | Redeem a product by completing a specific task. Path/purpose only. |
| GET | `/v1/point-service/summary` | Points balance summary. Path/purpose only. |

## Report Service

| Method | Path | Description |
|---|---|---|
| POST | `/v1/report-service/community/report` | Report a piece of community content. Path/purpose only. |
| GET | `/v1/report-service/my/appeal` | The user's own appeal (singular). Path/purpose only. |
| GET | `/v1/report-service/my/appealed` | Reports the user has appealed. Path/purpose only. |
| GET | `/v1/report-service/my/claim` | The user's own IP-infringement claim(s). Path/purpose only. |
| GET | `/v1/report-service/my/defense` | The user's own defense response(s) to a claim/report. Path/purpose only. |
| POST | `/v1/report-service/my/ip-infringement-report` | Submit an IP-infringement report. Path/purpose only. |
| GET | `/v1/report-service/my/report` | The user's own report (singular). Path/purpose only. |
| GET | `/v1/report-service/my/reports` | List of the user's own reports. Path/purpose only. |
| GET | `/v1/report-service/report/classification` | Category options for filing a report, via an optional `source` query param (observed example `"message"`) (see [`makerworld-api.md`](makerworld-api.md)). |

## Aftersale Service

| Method | Path | Description |
|---|---|---|
| GET | `/v1/aftersale-service/makerworld/classification` | Ticket-category options specific to MakerWorld support. Path/purpose only. |
| POST | `/v1/aftersale-service/makerworld/create` | Create a MakerWorld support ticket. Path/purpose only. |
| GET | `/v1/aftersale-service/makerworld/list` | List of the user's MakerWorld support tickets. Path/purpose only. |
| GET | `/v1/aftersale-service/makerworld/rateurl/{id}` | URL for rating a MakerWorld support interaction. Path/purpose only. |
| GET | `/v1/aftersale-service/makerworld/replylanguage` | Preferred reply language for MakerWorld support. Path/purpose only. |
| GET | `/v1/aftersale-service/makerworld/totalunreadcount` | Unread MakerWorld support ticket count (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/aftersale-service/makerworld/trouble/{id}` | A specific MakerWorld support ticket by ID. Path/purpose only. |
| GET | `/v1/aftersale-service/robot/ai/key/list` | List of keys/tokens for an AI support-bot feature. Path/purpose only. |
| GET | `/v1/aftersale-service/trouble/check/snvalid` | Validates a printer serial number (e.g. before filing a support ticket). Path/purpose only. |
| POST | `/v1/aftersale-service/trouble/classification/ai` | AI-assisted classification of a support issue. Path/purpose only. |
| GET | `/v1/aftersale-service/trouble/classificationv2` | Support-issue classification options, v2. Path/purpose only. |
| POST | `/v1/aftersale-service/trouble/create` | Create a general (non-MakerWorld) support ticket. Path/purpose only. |
| DELETE | `/v1/aftersale-service/trouble/draft/delete` | Delete a draft support ticket. Path/purpose only. |
| POST | `/v1/aftersale-service/trouble/draft/save` | Save a draft support ticket. Path/purpose only. |
| GET | `/v1/aftersale-service/trouble/hmscode` | Look up support info by HMS error code — likely the account-support-facing counterpart to the printer's HMS error-code database. Path/purpose only. |
| GET | `/v1/aftersale-service/trouble/list` | List of the user's general support tickets. Path/purpose only. |
| GET | `/v1/aftersale-service/trouble/material` | Material-related troubleshooting info. Path/purpose only. |
| GET | `/v1/aftersale-service/trouble/model` | Model-related troubleshooting info. Path/purpose only. |
| GET | `/v1/aftersale-service/trouble/rateurl/{id}` | URL for rating a general support interaction. Path/purpose only. |
| GET | `/v1/aftersale-service/trouble/recentlycommoninfo` | Recently-common troubleshooting info (e.g. trending issues). Path/purpose only. |
| GET | `/v1/aftersale-service/trouble/region` | Region selection for support purposes. Path/purpose only. |
| GET | `/v1/aftersale-service/trouble/totalunreadcount` | Unread general support ticket count (see [`makerworld-api.md`](makerworld-api.md)). |
| GET | `/v1/aftersale-service/trouble/trouble/{id}` | A specific general support ticket by ID (note the doubled `trouble/trouble` path segment). Path/purpose only. |
