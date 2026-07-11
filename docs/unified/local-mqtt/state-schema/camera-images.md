# Camera / Image Fields in MQTT State

This page documents the *data fields* related to cameras and vision/AI features that a local MQTT
client extracts from the printer's `push_status` payload, plus the in-memory image buffers one
reference client (`pybambu`) fills from other transports (FTP / Bambu cloud). It does **not** cover
the camera streaming protocol itself (RTSP negotiation, the binary JPEG-over-MQTT/TCP image
stream, etc.) — that belongs in a separate protocol-level document.

Two wire-level concepts are covered, kept in clearly separate sections since they serve different
purposes despite both being "camera-adjacent":

- **`ipcam`** — the camera's own device configuration (recording/timelapse toggles, resolution,
  RTSP URL). This is the "is there a camera, and how is it configured to record" state.
- **`xcam`** — the printer's AI/vision-assisted monitoring *feature flags* (first-layer inspection,
  spaghetti detection, etc.). This is "which AI safety/monitoring features are turned on," a
  logically distinct concept from `ipcam`'s raw stream/recording config, even though both ride on
  the camera hardware.

Four model classes are also involved on the client-side image-buffer side:

- `Camera` — parses the `ipcam` block of the MQTT `push_status`/`push_all` payload.
- `ChamberImage` — an in-memory buffer holding the latest still frame decoded from the printer's binary image stream (P1-series printers that lack RTSP).
- `CoverImage` — an in-memory buffer holding a print job's cover/thumbnail image, populated from the Bambu cloud API or from FTP.
- `PickImage` — an in-memory buffer holding an "object pick" image (used for AI/first-layer object detection features), populated via FTP.

None of `ChamberImage`, `CoverImage`, or `PickImage` parse JSON out of the MQTT payload directly — they are simple byte-buffer holders that other parts of the client (FTP downloader, cloud API client, or the binary MQTT image-stream handler) push raw JPEG bytes into via `set_image()`. They are documented here because they are still part of the overall device/image state model (`Device.chamber_image`, `Device.cover_image`, `Device.pick_image`).

See [`overview.md`](overview.md) for how `ipcam`/`xcam` fit into the overall `push_status` payload,
[`device-and-system.md`](device-and-system.md) for other top-level device/system fields, and
[`hms-and-errors.md`](hms-and-errors.md) for how `xcam`-module HMS faults (module code `0x0C`) are
reported when a vision feature detects a problem.

## `ipcam` — camera device configuration

Parses the `ipcam` object from the MQTT state payload.

Example wire payload:

```json
{
  "ipcam": {
    "ipcam_dev": "1",
    "ipcam_record": "enable",
    "mode_bits": 2,
    "resolution": "1080p",
    "rtsp_url": "rtsps://192.168.1.64/streaming/live/1",
    "timelapse": "disable",
    "tutk_server": "disable"
  }
}
```

| Field | Wire type | JSON key(s) read | Meaning | Example |
|---|---|---|---|---|
| `recording` | `str` | `ipcam.ipcam_record` | Whether ipcam-based local recording (to SD card) is enabled. Observed values are `"enable"` / `"disable"`. | `"enable"` |
| `resolution` | `str` | `ipcam.resolution` | Video/still resolution reported by the camera subsystem. | `"1080p"` |
| `rtsp_url` | `str` (or `None`) | `ipcam.rtsp_url` | RTSP stream URL for printers with an onboard RTSP camera (X1/X1E/H2/P2S/X2D). The literal string `"disable"` means the printer has RTSP disabled/unavailable rather than an unreachable URL; the field is initialized to `None`. | `"rtsps://192.168.1.64/streaming/live/1"` |
| `timelapse` | `str` | `ipcam.timelapse` | Whether timelapse capture is enabled. Observed values are `"enable"` / `"disable"`. | `"disable"` |
| `_fired_camera_disabled_event` | `bool` (internal, not from wire) | — | Internal one-shot latch so a `event_printer_live_view_disabled` callback fires only once per session when `rtsp_url == "disable"`. Not part of the printer's reported state. | `false` |

Fields *present on the wire but not currently parsed/stored* by the `Camera` model class:
`ipcam_dev` (string numeric flag — whether an IP camera device is present/enabled), `mode_bits`
(observed as an integer, e.g. `2`, not further decoded by this client), `tutk_server` (an
`"enable"`/`"disable"` toggle for Bambu's TUTK P2P relay service, also not parsed by this client).
These are noted here for completeness since they appear in the same `ipcam` object; `ipcam_dev` and
`resolution`/`ipcam_record`/`timelapse` are independently confirmed as part of the canonical
`push_status.ipcam` schema (see the Source section).

Behavior notes:
- All four parsed fields use `data.get("ipcam", {}).get(key, self.<field>)` — i.e. if `ipcam` or the specific key is absent from a given MQTT message, the previously-known value is preserved rather than being reset/cleared. This is standard for the incremental/delta nature of Bambu's `push_status` messages.
- If the client has camera support enabled (`self._client._enable_camera`) and `rtsp_url` reports as `"disable"`, the client fires the `event_printer_live_view_disabled` callback exactly once.
- Which camera capability a given printer model exposes (RTSP stream vs. binary still-image stream) is a `Features` capability flag (`CAMERA_RTSP` / `CAMERA_IMAGE`), not something derivable purely from these fields — see `docs/ha-bambulab/printer-models/capability-matrix.md`.

## AI Camera Feature Flags (`xcam`)

`xcam` is a **sibling top-level object** of `ipcam` in the `print` payload (not nested inside it) —
distinct from the per-tray `xcam_info` opaque blob documented on [`ams.md`](ams.md). It reports the
configuration of the printer's camera-assisted monitoring and safety features ("xcam" = the
vision/AI subsystem, as opposed to `ipcam`'s raw video stream/recording config above). A related
top-level scalar, `xcam_status` (string, numeric code as text, e.g. `"0"`), reports an overall
status code for the xcam subsystem as a whole — see [`overview.md`](overview.md) for that field
alongside the rest of the top-level scalars.

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| `allow_skip_parts` | boolean | `false` | Whether the printer is permitted to skip failed individual objects/parts in a multi-part plate rather than aborting the whole print. |
| `buildplate_marker_detector` | boolean | `false` | Whether detection of the build plate's alignment/reference marker is enabled. |
| `first_layer_inspector` | boolean | `true` | Whether AI first-layer inspection (checking first-layer adhesion/quality) is enabled. |
| `halt_print_sensitivity` | string (enum) | `"medium"` | Sensitivity level for the print-halting safety checks (e.g. low/medium/high). |
| `print_halt` | boolean | `true` | Whether the printer is permitted to automatically halt a print in response to a detected vision-based fault. |
| `printing_monitor` | boolean | `true` | Whether general AI print monitoring is enabled. |
| `spaghetti_detector` | boolean | `true` | Whether detection of "spaghetti" failures (print detachment resulting in tangled extrusion) is enabled. |

These are configuration toggles (largely settable via corresponding `print.xcam_control_set`
commands, documented on the command-reference side of this project, not this state-schema page),
not live detection *events* — an actual detected fault surfaces instead as an HMS notification with
module code `xcam` (`0x0C`); see [`hms-and-errors.md`](hms-and-errors.md).

## `ChamberImage`

In-memory buffer for the latest still JPEG frame captured from the printer's chamber camera on models that use a binary image stream over the local connection rather than RTSP (P1-series, per the class docstring "Returns the latest jpeg data from the P1P camera").

| Field / method | Type | Source | Meaning | Example |
|---|---|---|---|---|
| `_bytes` | `bytearray` | Set via `set_image(bytes)` | Raw JPEG bytes of the most recent chamber snapshot. Not sourced from a JSON field — pushed in by the binary image-stream handler. | `bytearray(b'\xff\xd8\xff...')` |
| `_image_last_updated` | `datetime` or `None` | Set via `set_image(bytes)` | Local wall-clock timestamp (`datetime.now()`) of when the last frame was received. Not a value sent by the printer. | `2026-07-09T12:34:56` |
| `set_image(bytes)` | method | — | Stores new frame bytes, updates timestamp, fires `event_printer_chamber_image_update`. | — |
| `get_image()` | method → `bytearray` | — | Returns a **copy** of the current buffered image bytes. | — |
| `get_last_update_time()` | method → `datetime` | — | Returns the last-updated timestamp. | — |

## `CoverImage`

In-memory buffer for a print job's cover/thumbnail image, per the class docstring "Returns the cover image from the Bambu API or FTP" — i.e. this can be populated either from the Bambu cloud API (for cloud-bound accounts) or by FTP-downloading the thumbnail embedded in the 3MF/gcode project file on the printer's local storage.

| Field / method | Type | Source | Meaning | Example |
|---|---|---|---|---|
| `_bytes` | `bytearray` | Set via `set_image(bytes)`; initialized to empty `bytearray()` | Raw image bytes of the current print job's cover/thumbnail. | `bytearray(b'\xff\xd8\xff...')` |
| `_image_last_updated` | `datetime` or `None` | Set via `set_image(bytes)` | Local timestamp of last update. | `2026-07-09T12:34:56` |
| `set_image(bytes)` | method | — | Stores new bytes, updates timestamp, fires `event_printer_cover_image_update`. | — |
| `get_image()` | method → `bytearray` | — | Returns the buffer directly (not a copy, unlike `ChamberImage.get_image()`). | — |
| `get_last_update_time()` | method → `datetime` | — | Returns the last-updated timestamp. | — |

Note: unlike `ChamberImage`/`PickImage`, `CoverImage.__init__` also fires `event_printer_cover_image_update` immediately on construction (with an empty buffer), before any real image has been set.

## `PickImage`

In-memory buffer for an "object pick" image — per the docstring "Returns the object pick image from the FTP" — used by first-layer/spaghetti-detection style AI features (see `xcam.first_layer_inspector` / `xcam.spaghetti_detector` above) that let the user visually confirm/pick a failed printed object.

| Field / method | Type | Source | Meaning | Example |
|---|---|---|---|---|
| `_bytes` | `bytearray` | Set via `set_image(bytes)`; initialized to empty `bytearray()` | Raw image bytes for the object-pick UI. | `bytearray(b'\xff\xd8\xff...')` |
| `_image_last_updated` | `datetime` | Initialized to `datetime.now()` at construction (not `None`, unlike the other two classes), then updated via `set_image(bytes)` | Local timestamp of last update. | `2026-07-09T12:34:56` |
| `set_image(bytes)` | method | — | Stores new bytes, updates timestamp, fires `event_printer_pick_image_update`. | — |
| `get_image()` | method → `bytearray` | — | Returns the buffer directly. | — |
| `get_last_update_time()` | method → `datetime` | — | Returns the last-updated timestamp. | — |

Note: like `CoverImage`, `PickImage.__init__` also fires its update event immediately on construction, before any real image data has arrived.

## Related capability flags

Whether a printer exposes RTSP streaming vs. a binary chamber-image stream (and therefore whether `ChamberImage` is ever populated) is governed by the `Features.CAMERA_RTSP` / `Features.CAMERA_IMAGE` flags evaluated per model in `Device.supports_feature()`. See `docs/ha-bambulab/printer-models/capability-matrix.md` for the full per-model breakdown.

## Source

- `references/ha-bambulab/custom_components/bambu_lab/pybambu/models.py`
  - `Camera` class: lines 427–467
  - `ChamberImage` class: lines 3395–3414
  - `CoverImage` class: lines 3416–3436
  - `PickImage` class: lines 3438–3458
  - `Device.__init__` wiring (`self.camera`, `self.chamber_image`, `self.cover_image`, `self.pick_image`): lines 90, 97–99
  - `Device.supports_feature()` (`Features.CAMERA_RTSP` / `Features.CAMERA_IMAGE` branches): lines 172–177
- `references/OpenBambuAPI/mqtt.md` lines 137-394 (`print.push_status` full payload) — source for
  the `ipcam` field cross-check (`ipcam_dev`/`ipcam_record`/`resolution`/`timelapse`), the top-level
  `xcam_status` scalar, and the full `xcam` feature-flag object (`allow_skip_parts`,
  `buildplate_marker_detector`, `first_layer_inspector`, `halt_print_sensitivity`, `print_halt`,
  `printing_monitor`, `spaghetti_detector`).
