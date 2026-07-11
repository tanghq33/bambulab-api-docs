# Camera / Image Fields in MQTT State

This page documents the *data fields* related to cameras and vision/AI features extracted from the
printer's `push_status` payload, plus the in-memory image buffers a client fills from other
transports (FTP / cloud). It does **not** cover the camera streaming protocol itself (RTSP
negotiation, the binary JPEG-over-MQTT/TCP image stream, etc.) — that belongs in a separate
protocol-level document.

Two wire-level concepts are covered, kept in clearly separate sections since they serve different
purposes despite both being "camera-adjacent":

- **`ipcam`** — the camera's own device configuration (recording/timelapse toggles, resolution,
  RTSP URL). This is the "is there a camera, and how is it configured to record" state.
- **`xcam`** — the printer's AI/vision-assisted monitoring *feature flags* (first-layer inspection,
  spaghetti detection, etc.). This is "which AI safety/monitoring features are turned on," a
  logically distinct concept from `ipcam`'s raw stream/recording config, even though both ride on
  the camera hardware.

Four objects are also involved on the client-side image-buffer side:

- **Camera** — parses the `ipcam` block of the MQTT `push_status`/`push_all` payload.
- **ChamberImage** — an in-memory buffer holding the latest still frame decoded from the printer's binary image stream (P1-series printers that lack RTSP).
- **CoverImage** — an in-memory buffer holding a print job's cover/thumbnail image, populated from a cloud API or from FTP.
- **PickImage** — an in-memory buffer holding an "object pick" image (used for AI/first-layer object detection features), populated via FTP.

None of `ChamberImage`, `CoverImage`, or `PickImage` parse JSON out of the MQTT payload directly —
they are simple byte-buffer holders that other parts of a client (FTP downloader, cloud API client,
or the binary MQTT image-stream handler) push raw JPEG bytes into. They are documented here because
they are still part of the overall device/image state model.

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

| Field | Wire type | JSON key(s) | Meaning | Example |
|---|---|---|---|---|
| `recording` | string | `ipcam.ipcam_record` | Whether ipcam-based local recording (to SD card) is enabled. Observed values are `"enable"` / `"disable"`. | `"enable"` |
| `resolution` | string | `ipcam.resolution` | Video/still resolution reported by the camera subsystem. | `"1080p"` |
| `rtsp_url` | string (or null) | `ipcam.rtsp_url` | RTSP stream URL for printers with an onboard RTSP camera (X1/X1E/H2/P2S/X2D). The literal string `"disable"` means the printer has RTSP disabled/unavailable rather than an unreachable URL. | `"rtsps://192.168.1.64/streaming/live/1"` |
| `timelapse` | string | `ipcam.timelapse` | Whether timelapse capture is enabled. Observed values are `"enable"` / `"disable"`. | `"disable"` |

Fields *present on the wire but not typically parsed/stored* by a camera-state model:
`ipcam_dev` (string numeric flag — whether an IP camera device is present/enabled), `mode_bits`
(observed as an integer, e.g. `2`, not further decoded), `tutk_server` (an `"enable"`/`"disable"`
toggle for the cloud P2P relay service, also not typically parsed).

Behavior notes:
- All four parsed fields follow "keep previous value if the key or the `ipcam` object is absent from a given message" semantics — standard for the incremental/delta nature of `push_status` messages.
- If `rtsp_url` reports as `"disable"`, live-view should be treated as unavailable on that connection.
- Which camera capability a given printer model exposes (RTSP stream vs. binary still-image stream) is a per-model capability flag, not something derivable purely from these fields — see the printer capability matrix documentation.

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

These are configuration toggles (settable via corresponding `print.xcam_control_set` commands,
documented on the command-reference side of this project, not this state-schema page), not live
detection *events* — an actual detected fault surfaces instead as an HMS notification with module
code `xcam` (`0x0C`); see [`hms-and-errors.md`](hms-and-errors.md).

## `ChamberImage`

In-memory buffer for the latest still JPEG frame captured from the printer's chamber camera on
models that use a binary image stream over the local connection rather than RTSP (P1-series).

| Field / method | Type | Source | Meaning |
|---|---|---|---|
| Image bytes | binary | Pushed in by the binary image-stream handler | Raw JPEG bytes of the most recent chamber snapshot. Not sourced from a JSON field. |
| Last-updated timestamp | datetime or null | Set whenever new image bytes arrive | Local wall-clock timestamp of when the last frame was received. Not a value sent by the printer. |

Setting new image bytes should update the timestamp and notify any listeners of the new frame.
Reading the image should return a copy of the current buffered bytes.

## `CoverImage`

In-memory buffer for a print job's cover/thumbnail image — populated either from a cloud API (for
cloud-bound accounts) or by FTP-downloading the thumbnail embedded in the 3MF/gcode project file on
the printer's local storage.

| Field / method | Type | Source | Meaning |
|---|---|---|---|
| Image bytes | binary | Pushed in when a cover image is fetched; empty buffer initially | Raw image bytes of the current print job's cover/thumbnail. |
| Last-updated timestamp | datetime or null | Set whenever new image bytes arrive | Local timestamp of last update. |

Notify listeners immediately at construction (with an empty buffer), before any real image has been
set, as well as on every subsequent update.

## `PickImage`

In-memory buffer for an "object pick" image — used by first-layer/spaghetti-detection style AI
features (see `xcam.first_layer_inspector` / `xcam.spaghetti_detector` above) that let the user
visually confirm/pick a failed printed object.

| Field / method | Type | Source | Meaning |
|---|---|---|---|
| Image bytes | binary | Pushed in via FTP fetch; empty buffer initially | Raw image bytes for the object-pick UI. |
| Last-updated timestamp | datetime | Set at construction time, then updated on every fetch | Local timestamp of last update. |

Like `CoverImage`, notify listeners immediately at construction, before any real image data has
arrived.

## Related capability flags

Whether a printer exposes RTSP streaming vs. a binary chamber-image stream (and therefore whether
`ChamberImage` is ever populated) is governed by per-model camera capability flags. See the printer
capability matrix documentation for the full per-model breakdown.
