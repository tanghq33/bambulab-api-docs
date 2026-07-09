# Camera / Image Fields in MQTT State

This page documents the *data fields* related to cameras and images that `pybambu` (the Python library used by the `ha-bambulab` Home Assistant integration) extracts from the printer's local MQTT `push_status` payload, plus the in-memory image buffers it fills from other transports (FTP / Bambu cloud). It does **not** cover the camera streaming protocol itself (RTSP negotiation, the binary JPEG-over-MQTT/TCP image stream, etc.) — that belongs in a separate protocol-level document.

Four model classes are involved:

- `Camera` — parses the `ipcam` block of the MQTT `push_status`/`push_all` payload.
- `ChamberImage` — an in-memory buffer holding the latest still frame decoded from the printer's binary image stream (P1-series printers that lack RTSP).
- `CoverImage` — an in-memory buffer holding a print job's cover/thumbnail image, populated from the Bambu cloud API or from FTP.
- `PickImage` — an in-memory buffer holding an "object pick" image (used for AI/first-layer object detection features), populated via FTP.

None of `ChamberImage`, `CoverImage`, or `PickImage` parse JSON out of the MQTT payload directly — they are simple byte-buffer holders that other parts of the client (FTP downloader, cloud API client, or the binary MQTT image-stream handler) push raw JPEG bytes into via `set_image()`. They are documented here because they are still part of the overall device/image state model (`Device.chamber_image`, `Device.cover_image`, `Device.pick_image`).

## `Camera`

Parses the `ipcam` object from the MQTT state payload.

Example wire payload (from the source comment):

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

| Field | Type | JSON key(s) read | Meaning | Example |
|---|---|---|---|---|
| `recording` | `str` | `ipcam.ipcam_record` | Whether ipcam-based local recording (to SD card) is enabled. Observed values are `"enable"` / `"disable"`. | `"enable"` |
| `resolution` | `str` | `ipcam.resolution` | Video/still resolution reported by the camera subsystem. | `"1080p"` |
| `rtsp_url` | `str` (or `None`) | `ipcam.rtsp_url` | RTSP stream URL for printers with an onboard RTSP camera (X1/X1E/H2/P2S/X2D). The literal string `"disable"` means the printer has RTSP disabled/unavailable rather than an unreachable URL; the field is initialized to `None`. | `"rtsps://192.168.1.64/streaming/live/1"` |
| `timelapse` | `str` | `ipcam.timelapse` | Whether timelapse capture is enabled. Observed values are `"enable"` / `"disable"`. | `"disable"` |
| `_fired_camera_disabled_event` | `bool` (internal, not from wire) | — | Internal one-shot latch so the `event_printer_live_view_disabled` callback fires only once per session when `rtsp_url == "disable"`. Not part of the printer's reported state. | `false` |

Fields *seen in the payload comment but not currently parsed/stored* by `Camera`: `ipcam_dev`, `mode_bits`, `tutk_server`. These are read off the wire elsewhere or ignored entirely by this model; they are noted here for completeness since they appear in the same `ipcam` object.

Behavior notes:
- All four parsed fields use `data.get("ipcam", {}).get(key, self.<field>)` — i.e. if `ipcam` or the specific key is absent from a given MQTT message, the previously-known value is preserved rather than being reset/cleared. This is standard for the incremental/delta nature of Bambu's `push_status` messages.
- If the client has camera support enabled (`self._client._enable_camera`) and `rtsp_url` reports as `"disable"`, the client fires the `event_printer_live_view_disabled` callback exactly once.
- Which camera capability a given printer model exposes (RTSP stream vs. binary still-image stream) is a `Features` capability flag (`CAMERA_RTSP` / `CAMERA_IMAGE`), not something derivable purely from these fields — see `docs/ha-bambulab/printer-models/capability-matrix.md`.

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

In-memory buffer for an "object pick" image — per the docstring "Returns the object pick image from the FTP" — used by first-layer/spaghetti-detection style AI features that let the user visually confirm/pick a failed printed object.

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
