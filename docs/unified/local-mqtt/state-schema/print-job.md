# Print Job State Schema

This page documents the `PrintJob` dataclass and its closely related dataclasses (`StageAction`, `PrintFun`, `SlicerSettings`) from the `ha-bambulab` integration's `pybambu` client, plus the `upload` object — a report-level file-upload-progress block that OpenBambuAPI's independent field enumeration surfaces but which pybambu's dataclass breakdown does not model at all. `PrintJob` is the single largest dataclass in the state schema (~1,200 lines) and is the authoritative model for "what is the printer doing with a print right now" — progress percentage, gcode state, current/total layer, timing estimates, which file is printing, filament/AMS usage for the active job, skipped objects, and the local caching/FTP-download machinery that fetches the `.3mf`/gcode/cover-image/timelapse files associated with a job.

`PrintJob` is populated from the MQTT `print` object of `pushall`/`push_status` payloads (topic `device/<serial>/report`), plus — when Bambu Cloud credentials and/or LAN FTP access are available — supplemental data pulled out-of-band from the Bambu Cloud task-history API and from the `.3mf` archive itself via FTP. Several fields are therefore **not** populated directly from the live MQTT stream; this is called out per-field below.

An instance of `PrintJob` lives at `Device.print_job` (see `references/ha-bambulab/custom_components/bambu_lab/pybambu/models.py` line ~89, `self.print_job = PrintJob(client=client)`).

## Table of contents

- [Print Status & Progress](#print-status--progress)
- [Print Stage (`StageAction`)](#print-stage-stageaction)
- [Timing](#timing)
- [File / Task Info](#file--task-info)
- [Print Weight, Length & AMS Mapping During Print](#print-weight-length--ams-mapping-during-print)
- [Skipped & Printable Objects](#skipped--printable-objects)
- [Model File Download & Local Cache (FTP)](#model-file-download--local-cache-ftp)
- [`upload` — file upload progress (report-level object)](#upload--file-upload-progress-report-level-object)
- [Speed Profile (related, but not a `PrintJob` field)](#speed-profile-related-but-not-a-printjob-field)
- [Lifecycle Callbacks Fired by `print_update`](#lifecycle-callbacks-fired-by-print_update)
- [`PrintFun` — encryption/dev-mode flag bitmask](#printfun--encryptiondev-mode-flag-bitmask)
- [`SlicerSettings` / `FilamentInfo` — cloud custom filament presets](#slicersettings--filamentinfo--cloud-custom-filament-presets)
- [Source](#source)

---

## Print Status & Progress

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `gcode_state` | `str` | `print.gcode_state` | The print job's high-level state machine value, as reported by the printer firmware. Stored upper-case exactly as received. Validated against `GCODE_STATE_OPTIONS` (case-insensitively); an unrecognized value is coerced to `"unknown"` and logged as an error. Defaults to `"unknown"` before the first payload. | `"RUNNING"`, `"IDLE"`, `"FINISH"`, `"FAILED"` |
| `print_percentage` | `int` | `print.mc_percent` | Overall print completion percentage, 0–100. | `100` (finished job in `MOCK-X1CMULTIAMS.json`) |
| `print_error` | `int` | `print.print_error` | Raw decimal error code for the current print. `0` means no error. The magic value `50348044` (hex `0300400C`) is a special sentinel the firmware sends for ~2 seconds when the *user* cancels a print (before it resets back to `0`); `PrintJob.print_update` detects this transient value to distinguish "user canceled" from "print failed" and fires `event_print_canceled` instead of `event_print_failed`. Human-readable decoding of arbitrary error codes (formatted as `XXXX_XXXX` and looked up in the HMS/print-error text database) is *not* done on this field directly — that happens in the separate `PrintError` dataclass (`Device.print_error`, out of scope of this page), which reads the same `print.print_error` key independently. | `0`, `50348044` |
| `_print_type` (property `print_type`) | `str` | `print.print_type` | Where the print job originated. Validated against `PRINT_TYPE_OPTIONS`; unrecognized values are coerced to `"unknown"`. The private field can be `""` before any payload arrives; the `print_type` property returns `"unknown"` in that case instead of the empty string. | `"cloud"`, `"local"`, `"idle"`, `"system"` |
| `file_type_icon` | `str` | *(derived)* | A Home-Assistant `mdi:` icon name, derived from `_print_type`: `"mdi:cloud-outline"` when `_print_type == "cloud"`, otherwise `"mdi:file"`. | `"mdi:file"` |
| `current_layer` | `int` | `print.layer_num` | The layer currently being printed (1-based once printing starts; `0` when idle). | `480` |
| `total_layers` | `int` | `print.total_layer_num` | Total layer count for the loaded plate. | `480` |

### `GCODE_STATE_OPTIONS` (`const.py`)

The full enumerated set `gcode_state` is validated against (compared case-insensitively; stored value keeps the printer's original casing):

| Value | Meaning |
|---|---|
| `IDLE` | No print active; printer is idle. |
| `INIT` | Printer/print subsystem initializing (e.g. shortly after boot). |
| `PREPARE` | Print has been requested and the printer is receiving/preparing the gcode file (this is when `gcode_file_prepare_percent` climbs from 0→100). |
| `SLICING` | Printer-side slicing is in progress (cloud "print with slicing on printer" style jobs). |
| `RUNNING` | Actively printing. |
| `PAUSE` | Print is paused (user-initiated or an automatic pause condition — see `StageAction`/`CURRENT_STAGE_IDS` for *why*). |
| `FINISH` | Print completed successfully. |
| `FAILED` | Print ended in failure (or was canceled — see the `print_error` sentinel note above for how the integration tells these apart). |
| `OFFLINE` | Printer/print subsystem reporting offline. |
| `unknown` | Fallback used by the integration itself when an unrecognized raw value is received (never sent by the printer). |

`sensor.py`/`button.py`/`select.py` in the integration treat `RUNNING` and `PAUSE` as "is printing" and `IDLE`/`FAILED`/`FINISH` as the "idle" family for edge-detecting print start/stop (see `previously_idle`/`currently_idle` logic in `print_update`, lines 1055–1056).

### `PRINT_TYPE_OPTIONS` (`const.py`)

| Value | Meaning |
|---|---|
| `cloud` | Job was sent to the printer via Bambu Cloud (app/MakerWorld/cloud slice-and-print). |
| `local` | Job was sent directly over LAN (LAN-mode print, no cloud involvement). |
| `idle` | No job in progress. |
| `system` | Printer-internal/system job (e.g. calibration routines) rather than a user print. |
| `unknown` | Integration fallback for an unrecognized value. |

---

## Print Stage (`StageAction`)

`StageAction` is a **separate top-level dataclass** (`Device.stage`), not a field embedded inside `PrintJob` itself, but it is the sub-stage/state detail that accompanies `gcode_state` (e.g. distinguishing *why* the job is `PAUSE`d, or what phase of `PREPARE`/`RUNNING` is active) and is documented here because it's read from the same `print` MQTT object and is conceptually part of "what is this print doing right now."

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `_id` | `int` | `print.stg_cur` (primary/legacy flat form) or `print.stage._id` (newer nested form, not observed in any captured test payload — code supports both, with `stg_cur` taking precedence since it's read second) | Numeric stage/sub-stage ID. Defaults to `255` (= "unknown"/idle sentinel). A special-case: if `print_type == "idle"` and the raw ID is `0`, the code corrects it to `255`, because the firmware incorrectly reports `stg_cur == 0` instead of `255` on boot. | `14` (`H2D.json`, mid-print — resolves to `"cleaning_nozzle_tip"`) |
| `_print_type` | `str` | `print.print_type` | Same `print_type` value as `PrintJob._print_type` (re-read independently here since `StageAction` is its own dataclass with its own `print_update`), used only for the boot-time `stg_cur == 0` correction described above. | `"cloud"` |
| `description` | `str` | *(derived)* | Human-readable stage name, looked up via `get_current_stage(id)` → `CURRENT_STAGE_IDS.get(id, "unknown")` in `const.py`. Recomputed every `print_update` call from `_id`. | `"cleaning_nozzle_tip"` |

The full `CURRENT_STAGE_IDS` lookup table (~85 entries covering printing, calibration, and every documented pause reason) is **not** reproduced here — see [`../print-stages.md`](../print-stages.md) for the complete stage-ID table. Note there is also a raw `print.stg` array (an ordered list/queue of upcoming or historical stage IDs, e.g. `[13, 4, 8, 14, 49, 1, 3, 39]` in `H2D.json`) present in the MQTT payload; it is **not** currently parsed into any dataclass field by this version of the integration.

Also unparsed by this codebase version despite appearing in the raw payload (per in-source example comments at `models.py` lines 997 and 2177): `print.mc_print_stage` and `print.mc_print_sub_stage`. These are dead/unused fields as of this pinned version — flagged here so they aren't mistaken for something this integration exposes. (For completeness, OpenBambuAPI's independent enumeration describes both as coarse/fine print-stage codes analogous to `stg_cur`/`stg` — see `../../OpenBambuAPI` sourcing below — but neither this integration nor bambulabs_api's getter inventory parses them into a consumer-facing field, so they remain undocumented beyond "present on the wire.")

`bambulabs_api`'s equivalent surface (see `docs/bambulabs_api/local-mqtt/state-getters.md`) exposes the same `stg_cur` field via `get_current_state()`, resolved against its own `PrintStatus` enum — a considerably larger membership (36 named values, IDs 0–35, plus `255`→`IDLE` and unmapped→`UNKNOWN`) than `CURRENT_STAGE_IDS`/`../print-stages.md` documents on its own; cross-reference that enum's full table there if a stage ID isn't found in `CURRENT_STAGE_IDS`. bambulabs_api's `GcodeState` enum (mapping the same wire values as this page's `GCODE_STATE_OPTIONS`) is a simple 7-member `str, Enum` (`IDLE`, `PREPARE`, `RUNNING`, `PAUSE`, `FINISH`, `FAILED`, `UNKNOWN`) with an identical fallback-to-`UNKNOWN` `_missing_` handler, confirming both clients treat unrecognized `gcode_state` values the same way.

---

## Timing

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `remaining_time` | `int` | `print.mc_remaining_time` | Estimated minutes remaining in the print. Directly copied from the payload. | `115` (minutes) |
| `end_time` | `datetime` (UTC, minute-rounded) | *(derived)* | Estimated completion timestamp. Recomputed as `now(UTC) + remaining_time minutes` (rounded down to the minute) **only when `remaining_time` changes value** between updates — not recalculated every single MQTT tick, to avoid the ETA jittering by a minute back and forth. Also independently overwritten from Bambu Cloud task history (`endTime`) when cloud task data is fetched (see [File / Task Info](#file--task-info)) — note: due to what looks like a copy/paste bug in `_download_task_data_from_cloud` (`models.py` line 1943), the cloud `endTime` value is actually assigned to `self.start_time` a second time instead of `self.end_time`, so in practice the cloud-sourced `end_time` never gets set from `endTime`. | `None` before a print starts |
| `start_time` | `datetime` (UTC, minute-rounded) | *(derived, not a direct MQTT field)* | Print start timestamp. Generated locally as `now(UTC)` (via the same `get_end_time(0)` helper) the moment `gcode_state` transitions from an idle-family state (`IDLE`/`FAILED`/`FINISH`) to a non-idle state — there is no `start_time`-equivalent key in the live MQTT payload. May be overwritten by the Bambu Cloud task's `startTime` field when cloud task history is fetched. Reset to `None` when a new print starts (so a stale end time from the previous job isn't shown). | e.g. `2024-03-30T11:54:00+00:00` |

**Side effect:** when the job transitions from a non-idle state back to idle (print ends, in any of the FINISH/FAILED/IDLE-after-cancel senses), `PrintJob.print_update` computes the elapsed duration as `now(UTC) - start_time` and adds it (rounded to 2 decimal places, i.e. ~30s precision) to `Device.info.usage_hours` — this is how the integration's cumulative "usage hours" sensor is derived; it does **not** come from a printer-reported field.

---

## File / Task Info

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `gcode_file` | `str` | `print.gcode_file` | The gcode file path/name as reported live by the printer over MQTT. Format varies a lot by printer model and print origin (LAN vs cloud) — see the filename table below. | `"/data/Metadata/plate_1.gcode"` (H2D, cloud print) |
| `_subtask_name` (property `subtask_name`) | `str` | `print.subtask_name` | The human-friendly print/task name, usually the project name chosen at slice time. The `subtask_name` property returns `None` (instead of `""`) when unset, which is more idiomatic for consumers than an empty string. | `"Number 10 House Numbers_plate_1"` |
| `gcode_file_downloaded` | `str` | *(derived — not from MQTT)* | Local filename of the `.gcode` file extracted from the downloaded `.3mf` archive (see [FTP section](#model-file-download--local-cache-ftp)), or the literal string `"ERROR"` if extraction failed. Empty until a model file has been fetched. | `"36mm.gcode"` |
| `print_bed_type` | `str` | *(derived — not from MQTT)* | Build-plate type string for the active plate. Populated either from `Metadata/plate_<n>.json`'s `bed_type` key inside the downloaded `.3mf` (FTP path), or from the Bambu Cloud task's `bedType` field (cloud path). No enum is validated against; whatever string the source provides is stored verbatim. Defaults to `"unknown"`. | `"textured_plate"` |

### Filename conventions observed across printer/print-origin combinations (from in-source notes, `models.py` lines ~1155–1196)

The `gcode_file`/`subtask_name` MQTT values and the actual cached filename on disk differ per platform and print origin — the integration tries several filename candidates (raw `subtask_name` + `.3mf`, `+ .gcode.3mf`, then the same for `gcode_file`) when attempting an FTP download:

| Printer | Print origin | `gcode_file` (MQTT) | `subtask_name` (MQTT) | Actual cached file |
|---|---|---|---|---|
| X1 | LAN, Orca Slicer 3mf print | `/data/Metadata/plate_1.gcode` | `Clamshell Parts Box` | `/Clamshell Parts Box.gcode.3mf` |
| P1 | LAN, Bambu Studio 3mf print | `36mm.gcode.3mf` | `36mm` | `/36mm.gcode.3mf` |
| X1C | Cloud, unsaved workspace | `data/metadata/plate_1.gcode` (RAM disk, not FTP-accessible) | *(project filename)* | `/cache/<FILENAME>.3mf` |
| P1 | Cloud, unsaved workspace | `Cube + Cube....3mf` | `Cube + Cube...` | `/cache/Cube + Cube....3mf` |
| X1 | Cloud, MakerWorld print | `/data/metadata/plate_3.gcode` | `Lovers Valentine Day Shadowbox` | `/cache/Lovers Valentine Day Shadowbox.3mf` |
| P1 | Cloud, MakerWorld print | `Lovers Valentine Day Shadowbox.3mf` | `Lovers Valentine Day Shadowbox` | `/cache/Lovers Valentine Day Shadowbox.3mf` |

`Metadata/` paths are on the printer's RAM disk and are **not** reachable over FTP — the integration detects this (`'Metadata' in file_path`) and skips straight to searching `/cache/` and `/` instead.

### Fields present in the raw `print` MQTT object but *not* parsed by `PrintJob` (this version)

Observed in captured test payloads but not read anywhere in `models.py`: `project_id`, `profile_id`, `task_id`, `subtask_id`, `queue_number`, `queue_total`, `queue_est`, `queue_sts`. These appear to be cloud/queueing-related identifiers the integration doesn't currently surface. OpenBambuAPI's independent field enumeration confirms `task_id`/`subtask_id`/`profile_id`/`project_id`/`queue_number` are indeed sent on the wire (as strings, empty when idle) but adds no further decoding for them either — they remain opaque cloud-side identifiers as far as any of the three vendored clients are concerned.

---

## Print Weight, Length & AMS Mapping During Print

These fields describe filament consumption for the *current* job and how slicer filament slots map onto physical AMS trays. None of them come from the live MQTT `print` object except `ams_mapping` — the rest are populated out-of-band from the downloaded `.3mf` archive (FTP path) or from Bambu Cloud task history (cloud path), whichever is available.

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `ams_mapping` | `list[int]` | `print.ams_mapping` | Maps each 0-indexed slicer filament slot to a physical AMS tray index (`0`–`15` across up to 4 AMS units of 4 trays each; special/out-of-range values such as `254`/`255` indicate "no AMS"/external-spool or an unmapped slot). Only sent by the firmware once, at print start, and only over the live MQTT stream (not part of a `pushall`/full-state resend) — so the integration must have been connected when the print began to capture it. Defaults to `[]`. | `[0]` (single filament mapped to AMS tray 1) |
| `print_weight` | `float` | *(derived — not from MQTT)* | Total filament weight (grams) used by the job. From the `.3mf`'s `Metadata/slice_info.config` `weight` attribute (FTP path) or the cloud task's `weight` field (cloud path, pre-divided appropriately). | `34.62` |
| `print_length` | `int` (annotated; actually assigned a `float` sum) | *(derived — not from MQTT)* | Total filament length (meters) used, summed across all `<filament>` entries in `slice_info.config` (FTP path), or `cloudTask.length / 100` (cloud path — cloud reports length in different units, hence the `/100`). | `1161` |
| `_ams_print_weights` / `_ams_print_lengths` | `list[float]` (size 136, one slot reserved per possible AMS tray across many AMS units — comment marks this as a `# TODO: Convert to a dict`) | *(derived — not from MQTT)* | Per-AMS-tray breakdown of weight/length used for this job, indexed by physical tray (`ams_index = (ams_unit * 4) + tray`). Populated by walking the `.3mf`'s `<filament>` elements and using `ams_mapping[filament_index]` to resolve each slicer filament to a physical tray (FTP path), or from the cloud task's `amsDetailMapping` array (cloud path). | — |
| `get_print_weights` (property) | `dict[str, float]` | *(derived)* | Human-labeled view of `_ams_print_weights`, e.g. `{"AMS 1 Tray 2": 17.32}`. If either configured external spool is active (`Device.external_spool[0\|1].active`), returns a single `"External Spool"`/`"External Spool 2"` entry using `print_weight` instead. **Note:** only iterates indices `0`–`15` (first AMS unit set) even though the backing array has 136 slots — trays beyond index 15 are not exposed through this property. | `{"AMS 1 Tray 1": 20.91}` |
| `get_print_lengths` (property) | `dict[str, float]` | *(derived)* | Same shape/caveats as `get_print_weights`, for length instead of weight. | `{"AMS 1 Tray 1": 5.45}` |

---

## Skipped & Printable Objects

Bambu/Orca slicers support "skip objects" (canceling individual objects on a multi-object plate mid-print without aborting the whole job, using per-object build-plate outlines detected from a "pick image").

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `_skipped_objects` (property `get_skipped_objects`) | `list` | `print.s_obj` | List of object `identify_id`s the user has chosen to skip (sent by the printer once skipped, and settable by the integration via the `skip_objects` MQTT command, `SKIP_OBJECTS_TEMPLATE`). Empty list when nothing has been skipped. | `[]` |
| `_printable_objects` (property `get_printable_objects`) | `dict[str, str]` | *(derived — not from MQTT)* | Map of `identify_id → object name` for every non-hidden object on the plate that is also visually present in the pick image (see below). Built from `Metadata/slice_info.config`'s `<object>` elements inside the downloaded `.3mf`, filtered against object IDs detected in the plate's `Metadata/pick_<n>.png` "pick image". | `{"123": "ModelObjectOne.stl"}` |

`bambulabs_api`'s equivalent getter, `get_skipped_objects()`, reads the identical `print.s_obj` key with an identical `list[int]`/empty-default shape (confirmed against its own test fixture, `s_obj: [1, 2, 3]` → `get_skipped_objects() == [1, 2, 3]`) — no independent discrepancy here, just corroboration that both clients agree on this field's shape.

### How `identify_id`s are derived from the pick image (`_identify_objects_in_pick_image`)

The `.3mf` archive contains a `pick_<plate>.png` image where each printable object is flat-shaded a unique solid RGB color. The integration scans every pixel, and for each new non-transparent color encountered it reconstructs the object's `identify_id` as an integer built from the color channels: `identify_id = int(f"0x{B:02X}{G:02X}{R:02X}", 16)` (blue-green-red byte order). The resulting set of IDs is intersected with the `<object>` entries from `slice_info.config` to produce `_printable_objects`, filtering out objects that were hidden/deleted at slice time (which still appear in the raw config but not in the pick image).

`_clear_pick_data()` resets the printer's pick image (`Device.pick_image`) and `_printable_objects` to empty/`None` whenever a fresh print starts, before any new download completes.

---

## Model File Download & Local Cache (FTP)

This block of fields tracks the (optional, FTP-based) background download of the actual `.3mf`/gcode/cover/timelapse files associated with a print, used to populate cover images, pick-image object data, and local print-history caching. None of it is required for basic state tracking — a deployment without FTP access (`Device` configured without `ftp_enabled`) will simply never populate these.

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `_gcode_file_prepare_percent` | `int` | `print.gcode_file_prepare_percent` (string in the payload, cast to `int`) | Percentage (0–100) of the gcode file's transfer *to the printer itself*, reported during the `PREPARE` `gcode_state`. This is the printer receiving the file from the app/cloud/LAN sender — a completely different transfer from the integration's own FTP pull described below (and from the `upload` object's own transfer progress, documented next — three distinct "transfer percentage" concepts on this one payload). Initialized to `-1` (unknown) and reset to `0` whenever a new print starts. Some P1 firmware only ever reaches `99%` and never `100%`; the integration treats `>= 99%` as "download to printer complete" for triggering its own FTP fetch. | `"100"` → `100` |
| `_loaded_model_data` | `bool` | *(internal state, not from MQTT)* | Whether the integration has successfully downloaded/parsed the `.3mf` for the *current* print yet. Reset to `False` (`_clear_model_data()`) at the start of every new print; set `True` once `_update_task_data()` has run (regardless of whether the download itself succeeded). | `True` |
| `model_download_percentage` (property over `_ftp_download_percentage`) | `int` | *(internal state, not from MQTT)* | 0–100 progress of the integration's own FTP download of the model file (distinct from `_gcode_file_prepare_percent` above). Defaults to `100` (idle/no active download); reset to `0` when a download begins and driven up via the FTP `retrbinary` progress callback. | `100` |
| `_ftpThread` | `threading.Thread \| None` | *(internal, not from MQTT)* | Background thread object actively running the FTP model-file download, or `None` if no download thread is currently active. | — |
| `_ftpRunAgain` | `bool` | *(internal, not from MQTT)* | Set `True` if a new download request comes in while the FTP thread is already running, so the thread loops and re-runs its worker once instead of a second thread being spawned. | `False` |

### Download triggers (`print_update` control flow)

`_update_task_data()` (which triggers both the Bambu Cloud task-history fetch and, if `ftp_enabled`, the printer FTP fetch) is called in several situations:
- On the very first non-`unknown` `gcode_state` payload after connecting (initial state sync).
- Immediately when `gcode_state` transitions out of the idle family (`IDLE`/`FAILED`/`FINISH`) into an active state — i.e. a new print has started — *unless* FTP is enabled, in which case the cloud fetch happens immediately but the FTP fetch is deferred.
- When `SUPPORTS_EARLY_FTP_DOWNLOAD` is a supported feature and `gcode_file_prepare_percent` first reaches ≥99% while still in `PREPARE` (early download once the printer itself finished receiving the file).
- As a fallback, if the model hasn't been downloaded yet and `gcode_state` reaches `RUNNING` directly from an idle state or from `PREPARE` (covers LAN-mode prints pushed before the print started, and printer quirks where the prepare-percentage never visibly reached 100%).

The FTP model download itself (`_async_download_task_data_from_printer_worker`) retries up to 12 times, 5 seconds apart, for printers that don't support early download (the X1 family exhibits a window where the downloaded file doesn't exist yet or is still mid-write for several seconds into `RUNNING`).

A completed timelapse video (plus its thumbnail) is also opportunistically downloaded via FTP (`_download_timelapse`) on print start, print cancel, print fail, and print finish — this is not tracked by a `PrintJob` field, just triggered as a side effect; downloaded files are pruned to a configurable retention count (`_client._timelapse_cache_count`) after each download, and print history `.3mf`/gcode/image files are similarly pruned to `_client._print_cache_count`.

This FTP-based timelapse download is a completely separate transport/mechanism from the `upload`
object documented next — `_download_timelapse` pulls a *finished* timelapse file down to the local
client over FTP, whereas `upload` reports the printer's own progress *pushing* a timelapse or log
file up to Bambu Cloud object storage.

---

## `upload` — file upload progress (report-level object)

Unlike everything else on this page, `upload` is not modeled by any pybambu `PrintJob` field —
pybambu does not parse this object at all. It is documented here (rather than skipped) because it
is print-job-adjacent state: timelapse-video and log uploads to Bambu Cloud are triggered by the
same print lifecycle events (`_download_timelapse` above fires on print start/cancel/fail/finish),
and the printer reports its own upload-to-cloud progress through this sibling-of-`print` object in
the same report envelope.

| Field | Wire type | Example | Meaning |
|---|---|---|---|
| `sequence_id` | string (integer as text) | `"0903"` | Correlation ID for this upload subsystem's own messaging. |
| `status` | string (enum) | `"idle"` | Current upload state, e.g. idle vs actively uploading. |
| `progress` | integer (percent) | `0` | Upload progress percentage. |
| `message` | string | `"Good"` | Human-readable status message; `"Good"` appears to be a default/healthy-state placeholder rather than an error string. |
| `oss_url` | string | `""` | Destination URL (object storage) the upload targets, once one is in progress. |
| `file_size` | integer (bytes) | `0` | Total size of the file being uploaded. |
| `finish_size` | integer (bytes) | `0` | Bytes uploaded so far. |
| `speed` | integer | `0` | Current upload transfer speed. |
| `task_id` | string | `""` | Identifier of the upload task, if any. |
| `time_remaining` | integer | `0` | Estimated time remaining for the upload to complete. |
| `trouble_id` | string | `""` | Identifier referencing a specific upload failure/trouble case, if any. |

---

## Speed Profile (related, but not a `PrintJob` field)

The task calls out "speed profile" as something to document alongside `PrintJob`. It is **not** actually a `PrintJob` field — it's a sibling dataclass, `Speed` (`Device.speed`, `models.py` lines 3164–3195), populated from the *same* MQTT `print` object:

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `_id` | `int` | `print.spd_lvl` | Numeric speed profile ID (`1`=silent, `2`=standard, `3`=sport, `4`=ludicrous per `SPEED_PROFILE` in `const.py`). Defaults to `2` (standard). | `2` |
| `name` | `str` | *(derived)* | Human-readable name via `get_speed_name(id)`. | `"standard"` |
| `modifier` | `int` | `print.spd_mag` | Speed percentage modifier/magnitude applied on top of the base profile. | `100` |

It's mentioned here for completeness since it's read from the same payload object as everything else on this page and is commonly surfaced alongside print progress in UIs, but it lives entirely outside the `PrintJob` class. `bambulabs_api`'s `get_print_speed()` reads the same `print.spd_mag` key directly (default `100`), corroborating this field's shape; it does not expose an equivalent to `spd_lvl`/the named-profile lookup.

**Calibration:** `PrintJob` itself holds no calibration-specific fields. Calibration *flags* (`bed_leveling`, `flow_cali`, `vibration_cali`, `layer_inspect`) are outbound parameters sent when *starting* a print (`PRINT_PROJECT_FILE_TEMPLATE` in `commands.py`), not inbound state tracked by `PrintJob`. Calibration-related *state* (e.g. `ams_calibrate_remaining`, motor-noise-calibration support) lives on the separate `HomeFlag` dataclass (`Device.home_flag`), documented in [device-and-system.md](./device-and-system.md).

---

## Lifecycle Callbacks Fired by `print_update`

For completeness, `PrintJob.print_update` fires the following named callbacks (via `self._client.callback(...)`) on state transitions, which downstream Home Assistant entities (buttons, event sensors) subscribe to:

| Callback | Fired when |
|---|---|
| `event_print_started` | `gcode_state` transitions from the idle family (`IDLE`/`FAILED`/`FINISH`) to a non-idle state. |
| `event_print_canceled` | `print_error` briefly equals the `50348044` cancellation sentinel. |
| `event_print_failed` | `gcode_state` transitions to `FAILED` from a known prior state, and it wasn't a user cancellation. |
| `event_print_finished` | `gcode_state` transitions to `FINISH` from a known prior state. |
| `event_printer_data_update` | Fired after a `.3mf` model file is successfully parsed (cover image, pick image, weights/lengths updated), and periodically during FTP download progress. |

---

## `PrintFun` — encryption/dev-mode flag bitmask

`PrintFun` (`Device.print_fun`, not embedded in `PrintJob`) decodes the `print.fun` bitmask field, which — among other things — signals whether the printer requires MQTT command payloads to be cryptographically signed.

| Field | Type | JSON key | Meaning | Example |
|---|---|---|---|---|
| `_value` | `str` | `print.fun` | Raw hex string as received. | `"41AFFF9CFF"` |
| `_int_value` | `int` | *(derived)* | `_value` parsed as a base-16 integer (`0` if empty). | — |
| `_encryption_enabled` (property `mqtt_signature_required`) | `bool` | *(derived)* | `True` when bit `0x20000000` (`Print_Fun_Values.MQTT_SIGNATURE_REQUIRED`) is set in `_int_value`. Firmware "developer mode" toggles this bit — e.g. `fun: "3EC1AFFF9CFF"` = signature not required (dev mode disabled) vs `fun: "3EC18FFF9CFF"` = signature required (dev mode enabled), per in-source example. | `False` |
| `_fired_encryption_enabled_event` | `bool` | *(internal, not from MQTT)* | Guards against re-firing the `event_printer_mqtt_encryption_enabled` callback on every subsequent payload once encryption has been detected as enabled once. | — |

---

## `SlicerSettings` / `FilamentInfo` — cloud custom filament presets

`SlicerSettings` (`Device.slicer_settings`, not embedded in `PrintJob`) is **not** populated from the live MQTT stream at all — it's fetched on demand from the Bambu Cloud "slicer settings" API (`bambu_cloud.get_slicer_settings()`), and holds the user's custom/private filament presets defined in Bambu Studio/Orca Slicer's cloud-synced profile library, keyed by filament ID.

| Field | Type | Meaning | Example |
|---|---|---|---|
| `custom_filaments` (property `filaments`) | `dict[str, FilamentInfo]` | Map of `filament_id → FilamentInfo` for every custom/private filament profile in the user's cloud slicer settings that has a non-empty `filament_id`. Populated by `_load_custom_filaments()`, called from `update()`. Requires a valid Bambu Cloud auth token; if the token is missing, `update()` fires `event_printer_bambu_authentication_failed` and leaves the dict empty. | — |

`FilamentInfo` (helper dataclass, `models.py` lines 3588–3595) fields, each instance built from one cloud filament preset entry:

| Field | Type | Source (cloud API field) | Meaning | Example |
|---|---|---|---|---|
| `name` | `str` | `name`, with any trailing `" @<printer/nozzle>"` suffix stripped | Filament display name. | `"ELEGOO PLA Black"` (from `"ELEGOO PLA Black @Bambu Lab X1 Carbon 0.6 nozzle"`) |
| `filament_vendor` | `str` | `filament_vendor` | Vendor name. | `"ELEGOO"` |
| `filament_type` | `str` | `filament_type` | Material family. | `"PLA"` |
| `filament_density` | `float` | *(always `0` — not populated from the cloud API by this code)* | Reserved field; hard-coded to `0` in `_load_custom_filaments`. | `0` |
| `nozzle_temperature` | `int` | *(always `0` — see range fields below instead)* | Reserved field; hard-coded to `0`. | `0` |
| `nozzle_temperature_range_low` | `int` | `nozzle_temperature[0]` | Minimum recommended nozzle temperature (°C). | `190` |
| `nozzle_temperature_range_high` | `int` | `nozzle_temperature[1]` | Maximum recommended nozzle temperature (°C). | `240` |

---

## Source

- `docs/ha-bambulab/local-mqtt/state-schema/print-job.md` — base structure and field tables for `PrintJob`, `StageAction`, `Speed`, `PrintFun`, `SlicerSettings`/`FilamentInfo`.
- `docs/OpenBambuAPI/local-mqtt/state-schema/push-status.md` — the `upload` object (not modeled by pybambu at all), and corroboration of `task_id`/`subtask_id`/`profile_id`/`project_id`/`queue_number` as unparsed-but-present wire fields.
- `docs/bambulabs_api/local-mqtt/state-getters.md` — corroborating getter details folded in above: `get_current_state()`/`PrintStatus` enum (36 members) as a supplementary stage-ID reference, `GcodeState` enum parity check, `get_skipped_objects()` parity check, `get_print_speed()` parity check for `spd_mag`.
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/models.py`
  - `PrintJob` — lines 880–2078 (dataclass field declarations 884–909, `__init__` 910–937, properties 939–987, `print_update` 989–1153, FTP/model-download/cache implementation 1155–2078, including `_attempt_ftp_download*` 1204–1360, `_find_latest_file` 1362–1443, cache pruning 1445–1519, `_download_timelapse`/`_async_download_timelapse` 1520–1595, `_update_task_data`/`_download_task_data_from_printer`/`_clear_model_data`/`_clear_pick_data` 1597–1627, `_async_download_task_data_from_printer*` 1629–1833, `_download_task_data_from_cloud` 1877–1944, `_identify_objects_in_pick_image` 1946–1972, FTP check/upload helpers 1974–2078).
  - `StageAction` — lines 3196–3224.
  - `Speed` — lines 3163–3195 (cross-referenced, not a `PrintJob` field).
  - `PrintError` — lines 3310–3355 (cross-referenced for `print_error` code decoding, not a `PrintJob` field).
  - `PrintFun` — lines 3555–3585.
  - `FilamentInfo` — lines 3587–3595.
  - `SlicerSettings` — lines 3616–3659.
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/const.py`
  - `GCODE_STATE_OPTIONS` — lines 173–184.
  - `PRINT_TYPE_OPTIONS` — lines 205–211.
  - `SPEED_PROFILE` — lines 192–197.
  - `CURRENT_STAGE_IDS` / `CURRENT_STAGE_OPTIONS` — lines 85–171 (full table documented separately in `../print-stages.md`).
  - `Print_Fun_Values` (`IntEnum`) — lines 282–285.
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/utils.py`
  - `get_speed_name` — line 121.
  - `get_current_stage` — line 126.
  - `get_end_time` / `round_minute` — lines 376–386.
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/commands.py`
  - `PRINT_PROJECT_FILE_TEMPLATE` (outbound print-start command, shows `ams_mapping`/calibration-flag shape) — lines 56–74.
  - `SKIP_OBJECTS_TEMPLATE` — lines 76–81.
- `references/ha-bambulab/custom_components/bambu_lab/device.py` — instantiation site of `Device.print_job`, `Device.stage`, `Device.speed`, `Device.print_fun`, `Device.slicer_settings`, `Device.print_error` and their `print_update` wiring (`models.py` lines ~75–141 `Device.__init__`/`print_update` show the full set of sibling dataclasses fed from the same `print` payload).
- Home Assistant platform files cross-checked for `gcode_state` usage semantics: `sensor.py` (line 140), `button.py` (lines 119, 136, 153), `select.py` (line 54), `definitions.py` (line 454).
- `references/OpenBambuAPI/mqtt.md` lines 137-394 (`upload` object and top-level scalar field enumeration).
- `references/bambulabs_api/bambulabs_api/mqtt_client.py` (`get_current_state`, `get_printer_state`, `get_skipped_objects`, `get_print_speed`) and `references/bambulabs_api/bambulabs_api/states_info.py` (`PrintStatus`, `GcodeState` enums) — cross-referenced for the supplementary getter-method notes above.

**Test JSON files used to cross-check example values** (all under `references/ha-bambulab/custom_components/bambu_lab/pybambu/tests/`):
- `P1P.json` (`push_all.*`) — `gcode_state: "FAILED"`, `stg_cur: 0`, idle-adjacent example.
- `H2D.json` (`push_all.*`) — `gcode_state: "RUNNING"`, `stg_cur: 14`, `stg: [13,4,8,14,49,1,3,39]`, `fun`, cloud print-origin example, also has an unrelated top-level `job.stage[]`/`job.cur_stage` structure (not consumed by `PrintJob`/`StageAction`, noted but out of scope).
- `MOCK-X1CMULTIAMS.json` (`pushall.print.*`) — `gcode_state: "FINISH"`, `mc_percent: 100`, `stg_cur: -1`, multi-AMS example.
- `MOCK-A1.json` (`pushall.print.*`) — `gcode_state: "IDLE"`, all-zero/empty baseline example.

See also [`overview.md`](./overview.md) for the full `Device` composition map, [`device-and-system.md`](./device-and-system.md) for `Device`/`Info`/`Upgrade`/`HomeFlag`/`ExtruderTool`/`Extruder` plus the `online` object, [`temperature-fans-lights.md`](./temperature-fans-lights.md), [`ams.md`](./ams.md), [`camera-images.md`](./camera-images.md), and [`hms-and-errors.md`](./hms-and-errors.md).
