# Cloud HTTP API: Device, Slicer Config & Notifications

This page covers the cloud HTTP endpoints related to the user's account
preferences (notably the numeric `uid` used to derive the cloud MQTT
username), slicer resource/profile catalogs, bound-device management, and
device status/notification polling. Login, token refresh, messages, and task
history are covered in [`auth-and-account.md`](./auth-and-account.md).

All endpoints below are relative to `https://api.bambulab.com` and require an
`Authorization: Bearer {ACCESS_TOKEN}` header, per the Basics section of the
sibling page. Success/error envelopes (`message`/`code`/`error`) follow the
same convention documented there.

## Account preference (cloud MQTT username source)

### GET /v1/design-user-service/my/preference

Fetches the authenticated user's account preferences/profile. This endpoint also serves as a mirror of `https://makerworld.com/api/v1/design-user-service/my/preference` (same data, different host).

> **Cross-reference — cloud MQTT username:** the `uid` field returned here is the same numeric ID used to build the cloud MQTT username. Since access tokens no longer embed the user ID directly, this endpoint is the current way to obtain it: the cloud MQTT username is the literal string `u_{USER_ID}`, i.e. `uid` prefixed with `u_`. This exact `u_{USER_ID}` username template is documented from the client side in the cloud-broker section of [`../local-mqtt/connection.md`](../local-mqtt/connection.md) — this endpoint is where that user ID value actually comes from when a client only has a login token and needs to derive its cloud MQTT credentials.

**Response body**

| Field | Type | Meaning | Example |
|---|---|---|---|
| `uid` | integer | Numeric Bambu account user ID. Prefixed with `u_` to form the cloud MQTT username (see cross-reference above). | `0000000000` |
| `name` | string | Account display name. | `"name"` |
| `handle` | string | Account handle/username slug. | `"handle"` |
| `avatar` | string (URL) | Avatar image URL. | `"url"` |
| `bio` | string | Account bio text. | `""` |
| `links` | array of string | List of external profile links. | `["url1", "url2"]` |
| `backgroundUrl` | string (URL) | Profile background image URL. | `"url"` |
| *(other fields)* | mostly integer (0 or 1) | Various additional account settings/flags not individually documented by the source. The OpenAPI spec likewise only describes this response generically as "uid, name, handle, avatar, settings" without enumerating further fields. | — |

No request parameters.

## Slicer resource & profile catalog

### GET /v1/iot-service/api/slicer/resource

Returns downloadable resources for Bambu Studio / slicer clients — software releases and plugins (e.g. the networking/camera plugin).

**Query parameters**

| Parameter | Type | Required | Meaning | Example |
|---|---|---|---|---|
| *(resource type key)* | string | Optional | The query key itself is the resource type identifier, and its value is the version to check against — e.g. a request with the literal query string `slicer/plugins/cloud=01.01.00.00` checks for that plugin at that version. The OpenAPI spec corroborates this shape, separately listing `slicer/info/bbl` and `slicer/settings/bbl` as example query-parameter names (each paired with a version-string value like `01.00.00.04`), rather than a fixed parameter literally named `type`. | `slicer/plugins/cloud=01.01.00.00` |

Known resource type keys: `slicer/plugins/cloud` (networking/camera plugin), plus `slicer/info/bbl` and `slicer/settings/bbl` per the OpenAPI spec (purpose of the latter two not documented in the prose source).

**Response body**

| Field | Type | Meaning | Example |
|---|---|---|---|
| `message` | string | Envelope status, `"success"` on success. | `"success"` |
| `code` | integer \| null | Envelope error code. | `null` |
| `error` | string \| null | Envelope error name. | `null` |
| `software` | object \| null | Latest slicer software release info. | — |
| `software.type` | string \| null | Software type identifier. | `null` |
| `software.version` | string | Software version string. | `"01.03.00.25"` |
| `software.description` | string | Changelog text (release notes), often multi-line with `\n`. | `"[Improvements]\n1. ..."` |
| `software.url` | string (URL) | Download URL for the installer. | `"https://upgrade-file.bambulab.com/studio/software/01.03.00.25/Bambu_Studio_win-v01.03.00.25.exe"` |
| `software.force_update` | boolean | Whether this update is mandatory. | `false` |
| `guide` | object \| null | Guide content, if any (not detailed further by source). | `null` |
| `resources` | array of object | List of downloadable plugin/resource entries. | — |
| `resources[].type` | string | Resource type key (matches the query parameter naming above). | `"slicer/plugins/cloud"` |
| `resources[].version` | string | Resource version. | `"01.01.00.11"` |
| `resources[].description` | string | Resource description/changelog. | `""` |
| `resources[].url` | string (URL) | Download URL. | `"https://upgrade-file.bambulab.com/studio/plugins/01.01.00.11/win_01.01.00.11.zip"` |
| `resources[].force_update` | boolean | Whether this resource update is mandatory. | `false` |

### GET /v1/iot-service/api/slicer/setting?version={SLICER_VERSION}

Lists available slicer profiles (print/printer/filament settings) compatible with a given slicer version, without their full parameter bodies — use `GET /v1/iot-service/api/slicer/setting/{SETTING_ID}` (below) to fetch the full body of one profile.

**Query parameters**

| Parameter | Type | Required | Meaning | Example |
|---|---|---|---|---|
| `version` | string | Yes (per prose source) | Slicer version to fetch compatible profiles for. | `"01.03.00.13"` |
| `public` | boolean | Optional | Present only in the OpenAPI spec, not mentioned in the prose source; presumably filters to public vs. private (user-owned) profiles. Since the example response below shows both a `public` and a `private` array returned together regardless, this parameter's exact effect is unconfirmed. | — |

**Response body**

| Field | Type | Meaning | Example |
|---|---|---|---|
| `message` / `code` / `error` | — | Standard envelope fields. | — |
| `print` | object | Print-profile catalog. | — |
| `print.public` | array of object | Public (Bambu-provided) print profiles. | — |
| `print.private` | array of object | User's own private print profiles. | `[]` |
| `printer` | object | Printer-profile catalog, same `public`/`private` shape as `print`. | — |
| `filament` | object | Filament-profile catalog, same `public`/`private` shape as `print`. | — |
| *(profile entry)* `.setting_id` | string | Unique ID of the profile — pass to `/slicer/setting/{SETTING_ID}` to fetch the full profile. | `"GP001"`, `"GM001"`, `"GFSB98"` |
| *(profile entry)* `.version` | string | Slicer version the profile targets. | `"01.03.00.13"` |
| *(profile entry)* `.name` | string | Human-readable profile name. | `"0.08mm Extra Fine @BBL X1C"` |
| *(profile entry)* `.nickname` | string \| null | User-assigned nickname, if any. | `null` |
| *(profile entry)* `.filament_id` | string \| null | Associated filament ID (only meaningful/populated on filament profiles). | `null`, `"GFB98"` |

### GET /v1/iot-service/api/slicer/setting/{SETTING_ID}

Fetches the complete parameter body of one slicer profile (print, printer, or filament) by its `setting_id`.

| Path parameter | Type | Meaning |
|---|---|---|
| `SETTING_ID` (OpenAPI: `settingId`) | string | The profile's `setting_id`, as returned by the list endpoint above. |

**Response body**

| Field | Type | Meaning | Example |
|---|---|---|---|
| `message` / `code` / `error` | — | Standard envelope fields. | — |
| `public` | boolean | Whether this is a public (Bambu-provided) profile. | `true` |
| `version` | string | Slicer version the profile targets. | `"01.00.03.08"` |
| `type` | string | Profile category. Observed value `"print"` (also expected: `"printer"`, `"filament"`). | `"print"` |
| `name` | string | Human-readable profile name. | `"0.12mm Fine @BBL X1C"` |
| `nickname` | string \| null | User-assigned nickname. | `null` |
| `base_id` | string \| null | ID of the profile this one inherits/derives from, if any. | `null` |
| `setting` | object | The full slicer key/value parameter set for this profile — every key is a slicer setting name, and effectively all values are serialized as strings (including numeric ones). | — |
| `setting.from` | string | Origin marker. Observed value `"system"`. | `"system"` |
| `setting.name` | string | Profile name (duplicated inside `setting`). | `"0.12mm Fine @BBL X1C"` |
| `setting.type` | string | Profile category (duplicated inside `setting`). Observed value `"process"` for a print profile. | `"process"` |
| `setting.version` | string | Slicer version (duplicated inside `setting`). | `"01.00.03.08"` |
| `setting.inherits` | string | Name of the base profile this one inherits from. | `"fdm_process_bbl_0.12"` |
| `setting.model_id` | array of string | Printer model IDs this profile is compatible with. | `["BL-P001", "BL-P002"]` |
| `setting.<slicer-parameter>` | string | Every other key in `setting` is one Bambu Studio slicer parameter (print/printer/filament setting), serialized as a string. The source's example includes (non-exhaustively) `wipe_tower_no_sparse_layers`, `support_base_pattern_spacing`, `support_interface_top_layers`, `compatible_printers_condition`, `support_interface_loop_pattern`, `support_interface_bottom_layers`, `internal_solid_infill_line_width`. Full enumeration of possible slicer parameters is out of scope for this source (it is effectively the entire Bambu Studio settings schema). | `"support_interface_top_layers": "2"` |
| `filament_id` | string \| null | Associated filament ID (only meaningful on filament-type profiles). | `null` |

## Device binding, info & firmware

### GET /v1/iot-service/api/user/bind

Lists every printer "bound" (registered) to the authenticated account.

**Response body**

| Field | Type | Meaning | Example |
|---|---|---|---|
| `message` / `code` / `error` | — | Standard envelope fields. | — |
| `devices` | array of object | List of bound printers. | — |
| `devices[].dev_id` | string | Device ID (used as the `dev_id`/`serial` identifier elsewhere in the cloud and MQTT APIs). | — |
| `devices[].name` | string | User-assigned device name. | `"3DP-00M-000"` |
| `devices[].online` | boolean | Whether the device is currently online (on the cloud broker). | `true` |
| `devices[].print_status` | string | Current print status code. | `"SUCCESS"` |
| `devices[].dev_model_name` | string | Internal model code. | `"BL-P001"` |
| `devices[].dev_product_name` | string | Human-readable product name. | `"X1 Carbon"` |
| `devices[].dev_access_code` | string | The device's LAN access code. Observed with a trailing newline character in the raw value. | — |

### PATCH /v1/iot-service/api/user/device/info

Updates device info/metadata for a bound device — the prose source notes this is likely used only to rename a device, though the request body isn't fully enumerated by either source.

**Request body**

| Field | Type | Required | Meaning | Example |
|---|---|---|---|---|
| `dev_id` | string | Yes | Target device's ID. | `"{DEVICE_ID}"` |
| *(other fields)* | — | — | Unspecified by both sources; presumably includes the new device name. The OpenAPI spec's schema for this request lists only `dev_id` explicitly. | — |

**Response body**

| Field | Type | Meaning | Example |
|---|---|---|---|
| `message` / `code` / `error` | — | Standard envelope fields; `message: "success"` on success. | `"success"` |

### GET /v1/iot-service/api/user/device/version?dev_id={DEVICE_ID}

Queries firmware version and available update info for one device.

**Query parameters**

| Parameter | Type | Required | Meaning | Example |
|---|---|---|---|---|
| `dev_id` | string | Yes | Device ID to query. | `"00M00A280102436"` |

**Response body**

| Field | Type | Meaning | Example |
|---|---|---|---|
| `message` / `code` / `error` | — | Standard envelope fields. | — |
| `devices` | array of object | Firmware info, one entry per queried device. | — |
| `devices[].dev_id` | string | Device ID. | `"00M00A280102436"` |
| `devices[].version` | string | Currently installed firmware version. | `"01.01.01.00"` |
| `devices[].firmware` | array of object | Available firmware release(s). | — |
| `devices[].firmware[].version` | string | Firmware release version. | `"01.01.01.00"` |
| `devices[].firmware[].force_update` | boolean | Whether this update is mandatory. | `false` |
| `devices[].firmware[].url` | string (URL) | Download URL for the signed firmware update package (`.json.sig`). | `"https://upgrade-file.bambulab.com/device/BL-P001/01.01.01.00/product/ota-v01.01.01.00-20221012091123.json.sig"` |
| `devices[].firmware[].description` | string | Firmware changelog (Markdown-formatted, multi-line). | `"## version ota01.01.01.00：\n### 【Improvements】\n..."` |
| `devices[].ams` | array | AMS unit firmware info, same shape as `firmware` presumably, but observed empty in the sample. | `[]` |

## Notifications & printer status

### GET /v1/iot-service/api/user/notification?action={ACTION}&ticket={TICKET_ID}

Fetches details for an async notification (e.g. once an upload/mesh-import job completes). The OpenAPI spec marks both query parameters as required, matching the prose source's description that `action` must be one of two specific values.

**Query parameters**

| Parameter | Type | Required | Meaning | Example |
|---|---|---|---|---|
| `action` | string (enum) | Yes | Must be either `upload` or `import_mesh`. | `"upload"` |
| `ticket` | string | Yes | The ticket/job ID to check the notification for. | `"{TICKET_ID}"` |

Neither source documents the response body's fields — only that a notification detail object is returned.

### GET /v1/iot-service/api/user/print

Returns the current live status of every printer bound to the account. The optional `force` parameter is always set to `true` by the official slicer client, per the source, though its exact effect (e.g. bypassing a cache) isn't detailed.

**Query parameters**

| Parameter | Type | Required | Meaning | Example |
|---|---|---|---|---|
| `force` | boolean | Optional | Always sent as `true` by the Bambu Studio slicer. | `true` |

**Response body**

| Field | Type | Meaning | Example |
|---|---|---|---|
| `message` / `code` / `error` | — | Standard envelope fields. | — |
| `devices` | array of object | One entry per bound device. | — |
| `devices[].dev_id` | string | Device ID. | — |
| `devices[].dev_name` | string | Device name. | `"3DP-00M-000"` |
| `devices[].dev_model_name` | string | Internal model code. | `"BL-P001"` |
| `devices[].dev_product_name` | string | Human-readable product name. | `"X1 Carbon"` |
| `devices[].dev_online` | boolean | Whether the device is online. | `true` |
| `devices[].dev_access_code` | string | LAN access code (observed with trailing newline). | — |
| `devices[].task_id` | integer \| null | Current/last print task ID, `null` if none. | `null` |
| `devices[].task_name` | string \| null | Current/last print task name. | `null` |
| `devices[].task_status` | string \| null | Current task status. | `null` |
| `devices[].model_id` | string \| null | Associated model ID. | `null` |
| `devices[].project_id` | string \| null | Associated project ID. | `null` |
| `devices[].profile_id` | string \| null | Associated slicer profile ID. | `null` |
| `devices[].start_time` | string \| null | Print start time. | `null` |
| `devices[].prediction` | integer \| null | Predicted total print time/seconds remaining. | `null` |
| `devices[].progress` | integer \| null | Print progress. | `null` |
| `devices[].thumbnail` | string \| null | Thumbnail image URL for the current print. | `null` |

All fields besides the device-identity ones (`dev_id`, `dev_name`, `dev_model_name`, `dev_product_name`, `dev_online`, `dev_access_code`) are `null` in the sample response, i.e. the device was idle/not printing at capture time.

## Source

- `docs/OpenBambuAPI/cloud-http/device-and-slicer-config.md` (full file).
- `references/OpenBambuAPI/cloud-http.md`, lines 1-461 (specifically lines 163-184 for the preference endpoint, 186-347 for slicer resource/setting endpoints, 349-461 for device bind/info/version/notification/print endpoints).
- `references/OpenBambuAPI/api/openapi.yaml`, cross-checked paths: `/design-user-service/my/preference` (lines 464-474), `/iot-service/api/slicer/resource` (lines 154-171), `/iot-service/api/slicer/setting` (lines 136-153), `/iot-service/api/slicer/setting/{settingId}` (lines 1085-1101), `/iot-service/api/user/bind` (lines 49-63), `/iot-service/api/user/device/info` (lines 980-1001), `/iot-service/api/user/device/version` (lines 1002-1017), `/iot-service/api/user/notification` (lines 1018-1036), `/iot-service/api/user/print` (lines 1037-1054).
- Cross-referenced within this repo: [`../local-mqtt/connection.md`](../local-mqtt/connection.md) (cloud MQTT username `u_{USER_ID}` template, cloud-broker section).
