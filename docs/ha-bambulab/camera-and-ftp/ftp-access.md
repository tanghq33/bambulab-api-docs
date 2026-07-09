# FTP-Based File Access (3MF Projects, Timelapses, Print History)

Alongside the local MQTT control channel and the chamber-image/RTSP video paths, `ha-bambulab`
opens a direct **FTPS** connection to the printer's onboard file server to download the sliced
`.3mf` project file for the current print (used to extract cover-image, weight/length, and
per-object metadata that MQTT telemetry doesn't carry), download timelapse videos after a print
finishes, and — in newer builds of the integration — upload files to the printer and verify
uploads/downloads by size. This document covers only the FTP transport and file-layout behavior;
the local MQTT/TLS credential model it shares with MQTT and the camera stream is documented in
`docs/ha-bambulab/local-mqtt/connection.md`.

## 1. Connection parameters

`BambuClient.ftp_connection()` is the single connection factory used by every FTP operation in the
integration:

```python
def ftp_connection(self) -> ImplicitFTP_TLS:
    ftp = ImplicitFTP_TLS(context=self.local_tls_context)
    ftp.connect(host=self._device.info.ip_address, port=990, timeout=15)
    ftp.login(user='bblp', passwd=self._access_code)
    ftp.prot_p()
    return ftp
```

| Parameter | Value |
|---|---|
| Port | **990** (implicit FTPS — TLS is established immediately on connect, before any FTP command is sent; this is distinct from explicit FTPS/`AUTH TLS` on port 21) |
| Host | `self._device.info.ip_address` — the printer's LAN IP, as learned from MQTT `get_version` telemetry (same IP used for MQTT port 8883 and the camera port 6000/322) |
| Connect timeout | 15 seconds |
| Username | literal `"bblp"` (hardcoded) — identical to the MQTT and chamber-image-stream username |
| Password | `self._access_code` — the printer's LAN access code, identical credential used for local MQTT auth and the chamber-image TLS handshake |
| TLS context | `self.local_tls_context` — the same trust store (or insecure fallback, if `disable_ssl_verify` is set) as local MQTT and the port-6000 camera stream; see `connection.md` §4 for cert details |
| Data channel protection | `ftp.prot_p()` — explicitly enables TLS protection on the FTP **data** connection (`PROT P`), not just the control connection, so directory listings and file transfers are also encrypted |

There is no separate "does FTP work" pre-check beyond `self._enable_ftp`, which is simply `True`
whenever a non-empty `host` was configured (`self._enable_ftp = (self.host != "")`), and is forced
`False` for mock/demo printers (`serial` starting with `MOCK-`).

### 1.1 `ImplicitFTP_TLS` subclass

Python's stdlib `ftplib.FTP_TLS` only supports *explicit* FTPS (`AUTH TLS` issued after a plaintext
connect). Bambu printers require *implicit* FTPS (TLS from the first byte on port 990), so the
integration defines a small subclass, `ImplicitFTP_TLS(ftplib.FTP_TLS)`, that:

- Overrides the `sock` property so that any socket assigned to it (including the initial control
  connection) is automatically wrapped in the FTPS `SSLContext` if it isn't already an
  `ssl.SSLSocket` — this is what makes the *implicit* (TLS-from-connect) behavior work, since
  stock `ftplib.FTP_TLS.connect()` doesn't do this itself.
- Overrides `ntransfercmd()` to also TLS-wrap the **data** connection (used for `LIST`/`RETR`/`STOR`),
  reusing the control connection's TLS session (`session=self.sock.session`) so the printer accepts
  session-resumption rather than a fresh handshake per transfer — a documented reliability fix
  ("Increases reliability with some printers").
- Adds `storbinary_no_unwrap()`, a copy of `ftplib`'s standard `storbinary()` that skips the final
  `conn.unwrap()` SSL-shutdown call on the data socket after an upload — added specifically to avoid
  an SSL timeout some printers trigger on that unwrap step. Used for the upload path (§4).

## 2. What gets downloaded, and from where

### 2.1 3MF project-file download (the print's model data)

Triggered from `PrintJob._update_task_data()` → `_download_task_data_from_printer()`, run on a
dedicated background thread (`{device_type}-FTP-{thread_id}`), whenever:

- A print transitions out of `IDLE`/`FAILED`/`FINISH` into an active state and the printer is not
  in the "early FTP download" model family (see §2.3) — the download is attempted only once the
  gcode has fully finished transferring to the printer, to avoid grabbing a partially-written file.
- Or, for early-FTP-capable models, as soon as the printer-reported transfer-to-printer percentage
  (`gcode_file_prepare_percent`) reaches ≥99%.

The FTP thread retries up to **12 times, 5 seconds apart** (60s total) for models that don't
support early download, because (per an in-source comment) those printers can leave the file
absent or mid-write for several seconds after entering the running state.

**Search paths tried, in order** (`ftp_search_paths = ['/cache/', '/']`):

For each of several candidate filenames — derived from the MQTT-reported `subtask_name` (tried
first, as `{name}.3mf` then `{name}.gcode.3mf` if it doesn't already end in `.3mf`) and then the
`gcode_file` field (same suffix variants) — the client checks for the file's existence (via
`ftp.size()`) at `/cache/{filename}` then `/{filename}`. If none of the specific candidate names
are found and no `subtask_name` was reported at all (e.g. printer was rebooted mid-session), it
falls back to an `LIST` scan of both search paths for the most-recently-modified `.3mf` file.

Files under `Metadata/` (an X1 RAM-disk path, e.g. `/data/Metadata/plate_1.gcode`) are explicitly
**not** attempted — they are not reachable over FTP on that hardware
(`_attempt_ftp_download_of_file` returns `None` immediately if `'Metadata'` appears in the path).

Observed real-world path/filename conventions differ by printer family and by whether the print
was started from a local LAN slice-and-send vs. a cloud/MakerWorld print (documented as comments in
`PrintJob.print_update`):

| Scenario | `gcode_file` (MQTT) | `subtask_name` (MQTT) | Actual FTP file location |
|---|---|---|---|
| X1, LAN-mode Orca/Bambu Studio print | `/data/Metadata/plate_1.gcode` | `Clamshell Parts Box` | `/Clamshell Parts Box.gcode.3mf` |
| P1, LAN-mode print | `36mm.gcode.3mf` | `36mm` | `/36mm.gcode.3mf` |
| X1C, cloud print of unsaved workspace | `data/metadata/plate_1.gcode` (ramdisk, unreachable) | `FILENAME` | `/cache/FILENAME.3mf` |
| P1, cloud print of unsaved workspace | `Cube + Cube....3mf` | `Cube + Cube...` | `/cache/Cube + Cube....3mf` |
| X1, MakerWorld cloud print | `/data/metadata/plate_3.gcode` | `Lovers Valentine Day Shadowbox` | `/cache/Lovers Valentine Day Shadowbox.3mf` |
| P1, MakerWorld cloud print | `Lovers Valentine Day Shadowbox.3mf` | `Lovers Valentine Day Shadowbox` | `/cache/Lovers Valentine Day Shadowbox.3mf` |

### 2.2 Local disk cache and naming

Downloaded 3MF files are cached under `{cache_path}/prints/{relative-ftp-path}` where `cache_path`
defaults to `/config/www/media/ha-bambulab/{serial}` (Home Assistant's media-accessible `www`
directory) but is configurable via `file_cache_path`. To let re-prints of the *same-named* file with
*different* slicer settings coexist in the cache, the cached filename is prefixed with the file's
byte size from FTP (`{size}-{filename}`); a legacy (pre-size-prefix) cache path is also checked and
migrated on the fly for backwards compatibility. If a same-size cache entry already exists, no FTP
transfer happens at all — only its modification time is refreshed. Download progress is tracked and
exposed as `PrintJob.model_download_percentage` (0-100), updated via a per-chunk progress callback
passed to `ftp.retrbinary()`.

Once downloaded, the 3MF (a ZIP archive) is opened locally and `Metadata/slice_info.config` +
`Metadata/plate_{N}.png` (cover image) + `Metadata/plate_{N}.gcode` + `Metadata/plate_{N}.json`
(bed type) are extracted — this is where print weight/length, printable/skipped object lists, and
the per-filament-tray usage breakdown ultimately come from, none of which is present in MQTT
telemetry.

### 2.3 `SUPPORTS_EARLY_FTP_DOWNLOAD` model split

```python
elif feature == Features.SUPPORTS_EARLY_FTP_DOWNLOAD:
    return model in (a1_printers | a2_printers | p1_printers)
```

i.e. `A1`, `A1MINI`, `A2L`, `P1P`, `P1S` support grabbing the model file from FTP as soon as the
transfer-to-printer reaches ~99%, while X1-family/H2/P2/X2 printers must wait for the print to
actually reach the `RUNNING` state and are then retried up to 12× over 60s (§2.1) — this is the same
model split used for `Features.CAMERA_IMAGE` (see `camera-protocol.md` §4), i.e. the same product
generations that use the simpler binary chamber-image protocol also expose earlier/more predictable
FTP availability of the model file.

### 2.4 Timelapse download

Triggered on print start (first `IDLE→active` transition, if FTP is enabled), on print
finish/failure/cancellation, via `PrintJob._download_timelapse()` → `_async_download_timelapse()`
(its own background thread, skipped entirely if `timelapse_cache_count == 0`):

1. `_find_latest_file(ftp, ['/timelapse'], ['.mp4', '.avi'])` — lists `/timelapse` and parses
   Unix-style `LIST` output lines (two regex patterns handle the "recent file, no year shown" vs.
   "older file, year shown instead of time" formats FTP servers commonly emit) to find the
   most-recently-modified video file.
2. If found, compares remote size (`ftp.size()`) against any existing local copy at
   `{cache_path}/timelapse/{filename}`; only re-downloads if sizes differ or no local copy exists.
3. Downloads the video via `ftp.retrbinary("RETR {path}", f.write)`.
4. Also downloads a matching thumbnail from `{dirname}/thumbnail/{filename-without-ext}.jpg`
   (sibling `thumbnail/` subdirectory under `/timelapse`).
5. Runs `prune_timelapse_files()` afterward to enforce the configured retention count.

### 2.5 Cache pruning (both print-history and timelapse)

`async_prune_print_history_files()` / `async_prune_timelapse_files()` run once at `connect()` time
and again after each timelapse download, deleting the oldest files (by local mtime) beyond a
configured `keep` count (`print_cache_count` / `timelapse_cache_count`, each independently settable;
`-1` disables pruning, `0` for prints is coerced up to `1` since the most-recent model file is
needed to avoid a redundant FTP re-download on HA restart). Deleting a primary file (`.3mf` or
`.mp4`/`.avi`) also deletes associated sidecar files sharing the same base name (`.jpg`, `.png`,
`.slice_info.config`, `.gcode` for 3MFs; `.jpg`/`.png` for timelapses).

## 3. Directory / path summary

| Path (on printer, via FTP) | Contents |
|---|---|
| `/cache/` | Cloud/MakerWorld-originated `.3mf` project files (primary search location) |
| `/` (root) | LAN-slice-and-send `.3mf` project files (fallback search location) |
| `/timelapse/` | Timelapse video files (`.mp4`, `.avi`) |
| `/timelapse/thumbnail/` | JPEG thumbnails matching each timelapse video's base filename |
| `/data/Metadata/...` | X1 RAM-disk gcode path — reported by MQTT but **not** reachable via FTP (explicitly skipped) |

## 4. File integrity check and upload (newer additions)

Beyond downloading, the client also exposes:

- **`async_ftp_file_check(file_path, expected_size)`** — opens a fresh FTP connection, calls
  `ftp.size(file_path)`, and returns whether it matches an expected size; used to verify a file is
  present/complete on the printer without downloading it.
- **`async_ftp_upload_file(local_path, remote_path, progress_callback)`** — copies the file into the
  local on-disk cache first (so a later re-print doesn't need to re-fetch it), then FTP-uploads it:
  creates any missing remote directory components one path segment at a time (`ftp.mkd()`, ignoring
  "already exists" errors), streams the file via the custom `storbinary_no_unwrap()` (§1.1, 8192-byte
  chunks, with progress callbacks reporting bytes-sent/total), tolerates a benign FTP `426` error
  ("Failure reading network stream") some printers return at the end of a successful transfer, and
  finally re-verifies success by comparing `ftp.size(remote_path)` against the local file size.

## 5. `file:///` vs `ftp:///` URL scheme for the "print project file" MQTT command

Downloading a file *from* the printer (above) is unrelated to how the client tells the printer
*which* file to print via the `project_file` MQTT command
(`commands.py`'s `PRINT_PROJECT_FILE_TEMPLATE`, published as `print.command = "project_file"`,
`print.url = ...`). That command's `url` field must reference the file using one of two schemes,
and which scheme applies depends on the printer model. Two different, **inconsistent** sources
define this logic in the current codebase:

### 5.1 `const.py`'s `LEGACY_SDCARD_PRINTERS` (declared but unused)

```python
# Printers that use file:///sdcard/ URL format for print jobs.
# All other printers default to ftp:/// format.
LEGACY_SDCARD_PRINTERS = [
    Printers.X1, Printers.X1C, Printers.X1E,
    Printers.P1P, Printers.P1S,
    Printers.A1, Printers.A1MINI,
]
```

Per its comment, the intent is: printers in this list use `file:///sdcard/{path}`, everything else
uses `ftp:///{path}`. **However, this constant has zero references anywhere else in the codebase** —
grepping the full `pybambu` package and the rest of the `bambu_lab` integration finds no import or
usage of `LEGACY_SDCARD_PRINTERS` outside of its own declaration in `const.py`. It appears to be a
dead/vestigial constant that does not currently drive any runtime behavior.

### 5.2 The logic actually executed (`coordinator.py`)

The real decision lives in the Home Assistant integration layer, not `pybambu`, in
`BambuDataUpdateCoordinator._service_call_print_project_file()` — the handler for the
`bambu_lab.print_project_file` HA service (`services.yaml`: "Print 3MF project file... stored on
the SD card"):

```python
command["print"]["param"] = f"Metadata/plate_{plate}.gcode"
if '//' in filepath:
    command["print"]["url"] = filepath
else:
    if self.config_entry.data["device_type"] in [Printers.H2C, Printers.H2S, Printers.H2D]:
        command["print"]["url"] = f"ftp:///{filepath}"
    else:
        command["print"]["url"] = f"file:///sdcard/{filepath}"
```

| Condition | Resulting `url` scheme |
|---|---|
| Caller-supplied `filepath` already contains `//` (i.e. is already a full URL) | Used verbatim, unmodified |
| `device_type` is `H2C`, `H2S`, or `H2D` | `ftp:///{filepath}` |
| Any other device type (including `X1`/`X1C`/`X1E`/`P1P`/`P1S`/`A1`/`A1MINI`, all models in `LEGACY_SDCARD_PRINTERS`, but *also* `A2L`, `H2DPRO`, `P2S`, `X2D`, none of which appear in `LEGACY_SDCARD_PRINTERS`) | `file:///sdcard/{filepath}` |

**This diverges from what `LEGACY_SDCARD_PRINTERS` implies**: the const list's stated intent is that
non-legacy models (everything except X1/P1/A1 family) should use `ftp:///`, but the code actually
executed only uses `ftp:///` for three specific H2-family models (`H2C`, `H2S`, `H2D` — notably
*not* `H2DPRO`) and defaults every other model, including newer ones like `A2L`, `P2S`, and `X2D`,
to the legacy `file:///sdcard/` scheme. Whether this is a genuine regression/bug in the integration
or `LEGACY_SDCARD_PRINTERS` is simply stale/aspirational is not determinable from the source alone —
this document describes both as observed, since they disagree.

`filepath` itself, in the non-URL branches, is expected to be a path relative to the target root
implied by the scheme (e.g. `"cache/filename.3mf"` per the HA service field's own example), and
`param` is always set to `Metadata/plate_{plate}.gcode` regardless of which URL scheme is chosen —
i.e. the printer is told to load gcode from its own internal `Metadata/` extraction of whatever 3MF
the `url` points it at, separate from the URL/scheme question above.

## Source

- `references/ha-bambulab/custom_components/bambu_lab/pybambu/bambu_client.py`
  - `ImplicitFTP_TLS` class (implicit-FTPS socket wrapping, `ntransfercmd`, `storbinary_no_unwrap`)
    (lines 294-343)
  - `BambuClient.ftp_connection` (lines 699-704)
  - `BambuClient.__init__` — `_enable_ftp`, `_print_cache_count`, `_timelapse_cache_count`,
    `_cache_path` (lines 357-404)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/models.py`
  - `PrinterInfo.supports_feature` — `SUPPORTS_EARLY_FTP_DOWNLOAD` (lines 176-177)
  - `PrintJob` class overall (lines 881-2079, followed by `class Info` at line 2080)
  - `PrintJob.print_update` — print-lifecycle FTP triggers, path/filename convention comments
    (lines 989-1200)
  - `PrintJob._attempt_ftp_download_of_file` / `_attempt_ftp_download_of_file_from_search_path` /
    `_attempt_ftp_download` — search paths, caching, size-prefixed cache naming (lines 1204-1360)
  - `PrintJob._find_latest_file` — `LIST` output parsing (lines 1362-1443)
  - `PrintJob.async_prune_print_history_files` / `prune_print_history_files` /
    `async_prune_timelapse_files` / `prune_timelapse_files` / `_prune_old_files` (lines 1445-1518)
  - `PrintJob._download_timelapse` / `_async_download_timelapse` (lines 1520-1595)
  - `PrintJob._update_task_data` / `_download_task_data_from_printer` /
    `_async_download_task_data_from_printer` / `_async_download_task_data_from_printer_worker`
    (lines 1597-1650)
  - 3MF ZIP metadata extraction (`Metadata/slice_info.config`, cover image, gcode, bed type)
    (lines 1650-1974 approx., inside `_async_download_task_data_from_printer_worker`)
  - `PrintJob.async_ftp_file_check` / `_sync_ftp_check` (lines 1974-2001)
  - `PrintJob.async_ftp_upload_file` / `_sync_ftp_upload` (lines 2003-2079)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/const.py`
  - `Printers` enum (lines 12-26)
  - `LEGACY_SDCARD_PRINTERS` (lines 28-38, declared but unreferenced elsewhere in the codebase)
  - `Features.SUPPORTS_EARLY_FTP_DOWNLOAD` (line 64)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/commands.py`
  - `PRINT_PROJECT_FILE_TEMPLATE` — `param`/`url` fields (lines 56-77)
- `references/ha-bambulab/custom_components/bambu_lab/coordinator.py`
  - `_service_call_print_project_file` — actual `file:///sdcard/` vs `ftp:///` scheme selection
    (lines 687-716)
- `references/ha-bambulab/custom_components/bambu_lab/services.yaml`
  - `print_project_file` service definition (lines 19-39)
