# Cloud HTTP API: Profiles, Projects, Tasks & TTCode

Covers five `api.bambulab.com` REST endpoints under the `iot-service` microservice that deal with
sliced-print "profiles" (a saved slicer configuration + plate/filament plan attached to a model),
"projects" (the container a profile belongs to), print "tasks", and the TTCode endpoint used to
mint short-lived camera-viewing credentials. All examples below are taken from live captures in the
source repo with account-specific identifiers redacted as `[REMOVED]`.

## Profile Detail — `GET /v1/iot-service/api/user/profile/{PROFILE_ID}`

Returns one saved slicer profile: its lifecycle metadata, the model/nozzle it targets, the config
files backing it, and a plate-by-plate breakdown of filament usage. The OpenAPI spec
(`api/openapi.yaml`) lists this same path as `/iot-service/api/user/profile/{userId}` and confirms it
takes a required path parameter and an optional `model_id` query parameter, but otherwise leaves the
response as an untyped object — all field-level detail below comes from the captured JSON in
`cloud-http.md`.

### Query parameters

| Parameter | Location | Description |
|---|---|---|
| `PROFILE_ID` | path | ID of the profile to fetch. |
| `model_id` | query | ID of the model the profile is scoped to. |

### Top-level response fields

| Field | Type | Description |
|---|---|---|
| `message` | string | `"success"` on success. |
| `code` | number \| null | Error code, `null` on success. |
| `error` | string \| null | Error message, `null` on success. |
| `profile_id` | string | Echoes the requested profile ID. |
| `model_id` | string | Echoes the requested model ID. |
| `status` | string | Lifecycle status, e.g. `"ACTIVE"`. |
| `name` | string | User-facing profile name (`"Untitled"` in the capture). |
| `content` | null | Observed `null` in this capture; purpose not shown by this sample. |
| `create_time` | string | Creation timestamp, `"YYYY-MM-DD HH:MM:SS"`. |
| `update_time` | string | Last-update timestamp, same format. |
| `context` | object | See below. |
| `filename` | string | Original uploaded filename. |
| `url` | string | Download URL for the sliced file, hosted on `model-file.bambulab.com`. |
| `md5` | string | MD5 checksum of the file at `url`. |
| `keystore_xml` | null | Observed `null`; unclear what populates this. |

### `context` object

| Field | Type | Description |
|---|---|---|
| `compatibility` | object | See below. |
| `pictures` | null | Observed `null` in this capture. |
| `configs` | array of object | See below. |
| `plates` | array of object | See below. |
| `materials` | array of object | See below. |
| `auxiliary_pictures` | array | Observed empty in this capture. |
| `auxiliary_bom` | array | Observed empty in this capture. |
| `auxiliary_guide` | array | Observed empty in this capture. |
| `auxiliary_other` | array | Observed empty in this capture. |

#### `context.compatibility`

| Field | Type | Description |
|---|---|---|
| `dev_model_name` | string | Internal model code, e.g. `"BL-P001"`. |
| `dev_product_name` | string | Marketing name, e.g. `"X1 Carbon"`. |
| `nozzle_diameter` | number | Nozzle diameter in mm, e.g. `0.4`. |

#### `context.configs[]`

Each entry points at one of the slicer's `.config` metadata files for this profile.

| Field | Type | Description |
|---|---|---|
| `name` | string | Filename, e.g. `project_settings.config`, `model_settings.config`, `slice_info.config`. |
| `dir` | string | Directory within the archive, observed as `"Metadata"`. |
| `url` | string | Download URL on `model-file.bambulab.com`. |

#### `context.plates[]`

One entry per sliced plate.

| Field | Type | Description |
|---|---|---|
| `index` | number | 1-based plate index. |
| `thumbnail` | object | `{name, dir, url}` — plate preview image, e.g. `plate_1.png`. |
| `prediction` | number | Estimated print time in seconds. |
| `weight` | number | Estimated filament weight in grams. |
| `gcode` | object | `{name, dir, url}` — observed all-`null` in this capture (no G-code attached). |
| `filaments` | array of object | See below. |

#### `context.plates[].filaments[]`

| Field | Type | Description |
|---|---|---|
| `id` | string | Filament/AMS slot ID as a string, e.g. `"1"`. |
| `type` | string | Filament type, e.g. `"PLA"`. |
| `color` | string | Hex color, e.g. `"#00AE42"`. |
| `used_m` | string | Filament length used, in meters, as a string. |
| `used_g` | string | Filament weight used, in grams, as a string. |

#### `context.materials[]`

A flat summary of materials used across all plates.

| Field | Type | Description |
|---|---|---|
| `color` | string | Hex color **without** a leading `#`, e.g. `"00AE42"` (note: differs from the `#`-prefixed form under `plates[].filaments[].color`). |
| `material` | string | Material type, e.g. `"PLA"`. |

## Project List — `GET /v1/iot-service/api/user/project`

Lists every project owned by the authenticated user. The OpenAPI spec documents the same path and
example shape and adds no fields beyond what's shown here.

### Response

| Field | Type | Description |
|---|---|---|
| `message` | string | `"success"` on success. |
| `code` | number \| null | Error code. |
| `error` | string \| null | Error message. |
| `projects` | array of object | See below. |

#### `projects[]`

| Field | Type | Description |
|---|---|---|
| `project_id` | string | Project ID. |
| `user_id` | string | Owning user ID. |
| `model_id` | string | Associated model ID. |
| `status` | string | Lifecycle status, e.g. `"ACTIVE"`. |
| `name` | string | Project name. |
| `content` | string | Observed literally as the **string** `"null"` (not JSON `null`) in this list endpoint — a quirk worth noting, since the single-project detail endpoint below returns real `null` for the same field. |
| `create_time` | string | Creation timestamp. |
| `update_time` | string | Last-update timestamp. |

## Project Detail — `GET /v1/iot-service/api/user/project/{PROJECT_ID}`

Returns one project plus every profile attached to it (nested, same shape as the standalone profile
endpoint above) and upload/download bookkeeping fields. The OpenAPI spec confirms this path
(`/iot-service/api/user/project/{projectId}`) and describes the response only as "full project
details including profiles, plates, materials, and upload URLs" without further field types — the
table below is sourced entirely from the captured JSON.

### Response

| Field | Type | Description |
|---|---|---|
| `message` | string | `"success"` on success. |
| `code` | number \| null | Error code. |
| `error` | string \| null | Error message. |
| `project_id` | string | Project ID. |
| `user_id` | string | Owning user ID. |
| `model_id` | string | Associated model ID. |
| `status` | string | Lifecycle status. |
| `name` | string | Project name. |
| `content` | null | Observed JSON `null` here (contrast with the project-list endpoint's string `"null"`, see above). |
| `create_time` | string | Creation timestamp. |
| `update_time` | string | Last-update timestamp. |
| `profiles` | array of object | Same shape as the top-level fields of the profile-detail endpoint above (`profile_id`, `model_id`, `status`, `name`, `content`, `create_time`, `update_time`, `context`), nested one level. In this capture `content` inside each profile is the **string** `"{}"`, a third distinct representation of "empty content" across these endpoints. |
| `download_url` | null | Observed `null`; presumably populated once/if the project has an exportable archive. |
| `download_md5` | null | Observed `null`, paired with `download_url`. |
| `keystore_xml` | null | Observed `null`. |
| `upload_url` | null | Observed `null`; presumably used for an in-progress upload flow. |
| `upload_ticket` | null | Observed `null`, paired with `upload_url`. |

## Task Detail — `GET /v1/iot-service/api/user/task/{TASK_ID}`

Meant to return details about a single print/slice task. The source author notes that in their own
testing this call consistently returned `403` even against their own tasks, so the only captured
response is the error shape (no successful payload is available to document). The OpenAPI spec lists
the same path (`/iot-service/api/user/task/{taskId}`) with just a `taskId` path parameter and an
untyped "print task details" response — it does not resolve what a successful body looks like either.
Because no working response has ever been captured, the field list below should be read as "the
shape of the error response," not a confirmed success schema — a real `200` may have a different or
larger set of fields.

### Response (observed — a 403 error)

| Field | Type | Description |
|---|---|---|
| `message` | string | `"permission denied"` in the observed capture. |
| `code` | number | `8` in the observed capture (gRPC-style `PERMISSION_DENIED` code). |
| `error` | string | `"Resource forbidden"` in the observed capture. |
| `parent` | null | Observed `null`. |
| `model_id` | null | Observed `null`. |
| `project_id` | null | Observed `null`. |
| `profile_id` | null | Observed `null`. |
| `status` | null | Observed `null`. |
| `name` | null | Observed `null`. |
| `content` | null | Observed `null`. |
| `context` | null | Observed `null`. |
| `create_time` | null | Observed `null`. |
| `update_time` | null | Observed `null`. |
| `sub_task` | null | Observed `null`. |
| `subtask` | null | Observed `null` — note both `sub_task` and `subtask` appear as separate keys in the same payload; likely a versioning artifact rather than a typo, since both are present. |
| `est` | null | Observed `null`; presumably an estimated print time/duration field when populated. |
| `url` | null | Observed `null`; presumably a download URL for task output when populated. |
| `md5` | null | Observed `null`; presumably an MD5 checksum for `url` when populated. |

## Camera Credential Exchange — `POST /v1/iot-service/api/user/ttcode`

Exchanges a device ID for a short-lived credential set used to authenticate to the printer's webcam
stream. This is the cloud-side leg of the camera/video access flow; the video-streaming protocol
itself (what `ttcode`/`passwd`/`authkey` are actually used for on the wire — the TUTK/Kalay P2P
session) is documented in the cloud-relay section of
[`../camera-and-video/cloud-relay-video.md`](../camera-and-video/cloud-relay-video.md), not here.

The OpenAPI spec adds one useful detail the prose capture doesn't spell out: it labels this endpoint
as generating a **TUTK** (ThroughTek P2P/UDT) connection code, i.e. `ttcode` is a ThroughTek
peer-to-peer session token rather than a Bambu-proprietary format, and describes the credentials as
being for "camera/LAN access" generally, not just video.

### Request

| Field | Type | Description |
|---|---|---|
| `dev_id` | string | Device (printer) ID to request camera credentials for. |

### Response

| Field | Type | Description |
|---|---|---|
| `message` | string | `"success"` on success. |
| `code` | number \| null | Error code. |
| `error` | string \| null | Error message. |
| `ttcode` | string | ThroughTek (TUTK) P2P connection code for the device. |
| `passwd` | string | Companion password/secret for the P2P session. |
| `authkey` | string | Additional auth key for the P2P session. |

## Source

- `docs/OpenBambuAPI/cloud-http/project-and-tasks.md` (full file).
- `references/OpenBambuAPI/cloud-http.md` lines 461–1035 (specifically the `GET /v1/iot-service/api/user/profile/{PROFILE_ID}`, `GET /v1/iot-service/api/user/project`, `GET /v1/iot-service/api/user/project/{PROJECT_ID}`, `GET /v1/iot-service/api/user/task/{TASK_ID}`, and `POST /v1/iot-service/api/user/ttcode` sections, lines 461–718).
- `references/OpenBambuAPI/api/openapi.yaml` — cross-checked paths `/iot-service/api/user/profile/{userId}` (line 76), `/iot-service/api/user/project` (line 1055), `/iot-service/api/user/project/{projectId}` (line 1069), `/iot-service/api/user/task/{taskId}` (line 96), and `/iot-service/api/user/ttcode` (line 64).
- Cross-referenced within this repo: [`../camera-and-video/cloud-relay-video.md`](../camera-and-video/cloud-relay-video.md) (TUTK/Kalay P2P session using `ttcode`/`passwd`/`authkey`).
