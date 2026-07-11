# FTP-Based File Access (Implicit FTPS, Port 990)

Bambu printers run an **implicit FTPS** file server on **TCP port 990**,
used to download the sliced `.3mf` project file for the current print
(extracting cover-image, weight/length, and per-object metadata that MQTT
telemetry doesn't carry), download timelapse videos, browse still-image and
log directories, and — in some clients — upload files to the printer. This
protocol has been independently reimplemented by both `ha-bambulab` and
`bambulabs_api`, and independently corroborated at the wire level by
OpenBambuAPI; all three agree on the transport parameters. This document
merges all three, and additionally carries forward each project's own
higher-level client behavior (search-path conventions, caching, method
surfaces) since they differ meaningfully in scope.

This is a completely separate protocol from the JSON-framed file-tunnel
protocol some models run on TCP port 6000 — see
[`file-tunnel.md`](./file-tunnel.md), which explicitly is **not** FTP and
does not share any framing with this document. It is also unrelated to the
video transports in [`camera-protocol.md`](./camera-protocol.md) and
[`rtsp-video.md`](./rtsp-video.md), beyond sharing the same `bblp` /
LAN-access-code credential pair.

## 1. Connection parameters

| Parameter | Value |
|---|---|
| URL / port | `ftps://{PRINTER_IP}:990` — **implicit** FTPS: TLS is established immediately on connect, before any FTP command is sent. This is distinct from explicit FTPS/`AUTH TLS` on port 21, which Bambu printers do not use. |
| Host | Printer's LAN IP (the same IP used for MQTT and the camera ports) |
| Connect timeout | 15 seconds (as configured by one reimplementation; not necessarily a hard protocol requirement) |
| Username | literal `"bblp"` (hardcoded) — identical to the MQTT and camera-stream username |
| Password | the printer's LAN access code — identical credential used for local MQTT auth and the camera-stream TLS handshake |
| TLS context | Client TLS context (trust store or insecure fallback, matching whatever is used for local MQTT and the port-6000 camera stream) |
| Data channel protection | `PROT P` — explicitly enables TLS protection on the FTP **data** connection (not just the control connection), so directory listings and file transfers are also encrypted. Issued via `ftp.prot_p()` in both client reimplementations. |

## 2. Implicit vs. explicit FTPS, and the `ImplicitFTP_TLS` pattern

Standard FTPS libraries (e.g. Python's stdlib `ftplib.FTP_TLS`) implement
*explicit* FTPS: a plaintext control connection is opened first, then the
client issues `AUTH TLS` to upgrade it. Bambu printers instead speak
*implicit* FTPS: the TCP connection is TLS-encrypted from the very first
byte, with no plaintext negotiation step, on port 990. Both `ha-bambulab`
and `bambulabs_api` bridge this gap the same way — via a small subclass
(each independently named `ImplicitFTP_TLS`) that adapts an explicit-FTPS-only
client library without reimplementing the whole FTP protocol:

### 2.1 `sock` property override (implicit TLS on the control connection)

```python
@property
def sock(self):
    return self._sock

@sock.setter
def sock(self, value):
    if value is not None and not isinstance(value, ssl.SSLSocket):
        value = self.context.wrap_socket(value)
    self._sock = value
```

The base FTP client's `connect()` internally does
`self.sock = socket.create_connection(...)`, assigning a plain
`socket.socket`. By overriding the `sock` property, `ImplicitFTP_TLS`
intercepts that assignment: any value that isn't already an `ssl.SSLSocket`
is transparently wrapped in TLS before being stored. This means the *first*
socket ever assigned (the control connection) is TLS-wrapped immediately,
achieving implicit FTPS without overriding `connect()` itself.

### 2.2 `ntransfercmd` override (TLS on the data connection)

```python
def ntransfercmd(self, cmd, rest=None):
    conn, size = ftplib.FTP.ntransfercmd(self, cmd, rest)
    if self._prot_p:
        conn = self.context.wrap_socket(conn, server_hostname=self.host,
                                        session=self.sock.session)
    return conn, size
```

FTP uses a *second* TCP connection (the data connection) for actual file
transfers and directory listings, separate from the control connection.
Both reimplementations call the base (non-TLS-aware) `ntransfercmd` to open
that plain data socket, then — only if `PROT P` has been issued
(`self._prot_p` set) — wrap it in TLS too, **reusing the control
connection's already-established SSL session** (`session=self.sock.session`)
so the printer can resume the session rather than perform a full handshake
per transfer. `ha-bambulab`'s doc notes this session-reuse is a documented
reliability fix ("Increases reliability with some printers"). If `PROT P`
was never issued, the data connection is returned unencrypted.

### 2.3 Upload quirk: skipping the post-upload TLS `unwrap()`

Both reimplementations independently work around the same observed printer
behavior — some printers hang after an upload unless the TLS layer on the
data connection is torn down (or *not* torn down) in a specific way — but
they diverge on the fix and its default-on status:

| Aspect | `ha-bambulab` | `bambulabs_api` |
|---|---|---|
| Method name | `storbinary_no_unwrap()` — a separate copy of the standard `storbinary()` | `storbinary()` — overrides the base method directly, with an added `unwrap` flag |
| Behavior | Always skips the final `conn.unwrap()` SSL-shutdown call on the data socket after an upload | Conditionally calls `conn.unwrap()` — only if the socket is an `ssl.SSLSocket` **and** the instance's `unwrap` flag is `True` |
| Default | Used explicitly by the upload path (§4) | `unwrap` defaults to `False` in the constructor, and the client's own usage constructs `ImplicitFTP_TLS()` with no arguments — so this "unwrap to avoid a hang" fix is present in the code but **not enabled** by default |
| Rationale (source comment) | Added specifically to avoid an SSL timeout some printers trigger on the unwrap step | Marked "Fix for `storbinary` waiting indefinitely for response message from server" — i.e. some printers hang after upload unless the TLS layer is explicitly torn down before reading the final FTP response |

Both fixes describe the same class of problem (some printers misbehaving
around the data connection's TLS teardown after an upload) but land on
opposite default behavior — one project always skips `unwrap()`, the other
defaults to *not* skipping it (i.e. behaves like a stock FTPS client unless
explicitly configured otherwise). Whether uploads hang in practice depends
on which printer/firmware is involved; this divergence is preserved here as
observed rather than resolved into one "correct" behavior.

`bambulabs_api`'s `storbinary` implementation, in full sequence: sends
`TYPE I` (binary/image mode) via `voidcmd`; opens the data connection with
`transfercmd(cmd, rest)` (TLS-wrapped when `PROT P` is active, per §2.2);
reads from the local file object in `blocksize`-sized chunks (default
`8192`, though every caller in `PrinterFTPClient` explicitly passes `32768`)
and `sendall`s each chunk, invoking an optional `callback(buf)` after each;
then conditionally unwraps as above; `finally: conn.close()` always closes
the data connection; returns the final `226`-style status response read
from the control connection.

## 3. Client-level behavior: `ha-bambulab`

`ha-bambulab`'s `BambuClient.ftp_connection()` is the single connection
factory used by every FTP operation in that integration:

```python
def ftp_connection(self) -> ImplicitFTP_TLS:
    ftp = ImplicitFTP_TLS(context=self.local_tls_context)
    ftp.connect(host=self._device.info.ip_address, port=990, timeout=15)
    ftp.login(user='bblp', passwd=self._access_code)
    ftp.prot_p()
    return ftp
```

There is no separate "does FTP work" pre-check beyond an `enable_ftp` flag,
which is simply `True` whenever a non-empty host was configured, and is
forced `False` for mock/demo printers.

### 3.1 3MF project-file download (the print's model data)

Triggered whenever a print transitions out of `IDLE`/`FAILED`/`FINISH` into
an active state (for models that don't support early download — see §3.3 —
this is delayed until the gcode has fully finished transferring to the
printer, to avoid grabbing a partially-written file), or, for
early-FTP-capable models, as soon as the printer-reported
transfer-to-printer percentage reaches ≥99%.

The FTP thread retries up to **12 times, 5 seconds apart** (60s total) for
models that don't support early download, since those printers can leave
the file absent or mid-write for several seconds after entering the running
state.

**Search paths tried, in order** (`/cache/`, then `/`):

For each of several candidate filenames — derived from the MQTT-reported
`subtask_name` (tried first, as `{name}.3mf` then `{name}.gcode.3mf` if it
doesn't already end in `.3mf`) and then the `gcode_file` field (same suffix
variants) — the client checks for the file's existence (via an FTP `SIZE`
call) at `/cache/{filename}` then `/{filename}`. If none of the specific
candidate names are found and no `subtask_name` was reported at all (e.g.
printer was rebooted mid-session), it falls back to a `LIST` scan of both
search paths for the most-recently-modified `.3mf` file.

Files under `Metadata/` (an X1 RAM-disk path, e.g.
`/data/Metadata/plate_1.gcode`) are explicitly **not** attempted — they are
not reachable over FTP on that hardware.

Observed real-world path/filename conventions differ by printer family and
by whether the print was started from a local LAN slice-and-send vs. a
cloud/MakerWorld print:

| Scenario | `gcode_file` (MQTT) | `subtask_name` (MQTT) | Actual FTP file location |
|---|---|---|---|
| X1, LAN-mode Orca/Bambu Studio print | `/data/Metadata/plate_1.gcode` | `Clamshell Parts Box` | `/Clamshell Parts Box.gcode.3mf` |
| P1, LAN-mode print | `36mm.gcode.3mf` | `36mm` | `/36mm.gcode.3mf` |
| X1C, cloud print of unsaved workspace | `data/metadata/plate_1.gcode` (ramdisk, unreachable) | `FILENAME` | `/cache/FILENAME.3mf` |
| P1, cloud print of unsaved workspace | `Cube + Cube....3mf` | `Cube + Cube...` | `/cache/Cube + Cube....3mf` |
| X1, MakerWorld cloud print | `/data/metadata/plate_3.gcode` | `Lovers Valentine Day Shadowbox` | `/cache/Lovers Valentine Day Shadowbox.3mf` |
| P1, MakerWorld cloud print | `Lovers Valentine Day Shadowbox.3mf` | `Lovers Valentine Day Shadowbox` | `/cache/Lovers Valentine Day Shadowbox.3mf` |

### 3.2 Local disk cache and naming

Downloaded 3MF files are cached under a configurable path with a
`prints/{relative-ftp-path}` layout. To let re-prints of the *same-named*
file with *different* slicer settings coexist in the cache, the cached
filename is prefixed with the file's byte size from FTP
(`{size}-{filename}`); a legacy (pre-size-prefix) cache path is also checked
and migrated on the fly. If a same-size cache entry already exists, no FTP
transfer happens at all — only its modification time is refreshed. Download
progress is tracked via a per-chunk progress callback passed to the FTP
retrieve call.

Once downloaded, the 3MF (a ZIP archive) is opened locally and
`Metadata/slice_info.config` + `Metadata/plate_{N}.png` (cover image) +
`Metadata/plate_{N}.gcode` + `Metadata/plate_{N}.json` (bed type) are
extracted — this is where print weight/length, printable/skipped object
lists, and the per-filament-tray usage breakdown ultimately come from, none
of which is present in MQTT telemetry.

### 3.3 Early-FTP-download model split

The same product-generation split used for the port-6000 binary camera
protocol (see [`camera-protocol.md`](./camera-protocol.md) §1) also governs
FTP timing: `A1`, `A1MINI`, `A2L`, `P1P`, `P1S` support grabbing the model
file from FTP as soon as the transfer-to-printer reaches ~99%, while
X1-family/H2/P2/X2 printers must wait for the print to actually reach the
running state and are then retried up to 12× over 60s (§3.1) — i.e. the same
product generations that use the simpler binary chamber-image protocol also
expose earlier/more predictable FTP availability of the model file.

### 3.4 Timelapse download

Triggered on print start (first idle-to-active transition, if FTP is
enabled) and on print finish/failure/cancellation:

1. List `/timelapse` and parse Unix-style `LIST` output lines (two regex
   patterns handle the "recent file, no year shown" vs. "older file, year
   shown instead of time" formats FTP servers commonly emit) to find the
   most-recently-modified `.mp4`/`.avi` file.
2. If found, compare remote size (via `SIZE`) against any existing local
   copy; only re-download if sizes differ or no local copy exists.
3. Download the video via `RETR`.
4. Also download a matching thumbnail from `{dirname}/thumbnail/{filename-without-ext}.jpg`
   (sibling `thumbnail/` subdirectory under `/timelapse`).
5. Prune older files afterward to enforce the configured retention count.

### 3.5 Cache pruning (both print-history and timelapse)

Pruning runs once at connect time and again after each timelapse download,
deleting the oldest files (by local mtime) beyond a configured `keep` count
(independently settable for prints vs. timelapses; `-1` disables pruning,
`0` for prints is coerced up to `1` since the most-recent model file is
needed to avoid a redundant FTP re-download on restart). Deleting a primary
file (`.3mf` or `.mp4`/`.avi`) also deletes associated sidecar files sharing
the same base name (`.jpg`, `.png`, `.slice_info.config`, `.gcode` for
3MFs; `.jpg`/`.png` for timelapses).

### 3.6 File integrity check and upload

Beyond downloading:

- **File-check** — opens a fresh FTP connection, calls `SIZE` on the remote
  path, and returns whether it matches an expected size; used to verify a
  file is present/complete on the printer without downloading it.
- **Upload** — copies the file into the local on-disk cache first (so a
  later re-print doesn't need to re-fetch it), then FTP-uploads it: creates
  any missing remote directory components one path segment at a time
  (`MKD`, ignoring "already exists" errors), streams the file via the
  `storbinary_no_unwrap()` variant from §2.3 (8192-byte chunks, with
  progress callbacks reporting bytes-sent/total), tolerates a benign FTP
  `426` error ("Failure reading network stream") some printers return at the
  end of a successful transfer, and finally re-verifies success by comparing
  the remote and local file sizes.

### 3.7 `file:///` vs `ftp:///` URL scheme for the "print project file" MQTT command

Downloading a file *from* the printer (above) is unrelated to how a client
tells the printer *which* file to print via the `project_file` MQTT command
(`print.command = "project_file"`, `print.url = ...`). That command's `url`
field must reference the file using one of two schemes, and which scheme
applies depends on the printer model. `ha-bambulab`'s codebase contains two
different, **inconsistent** sources for this logic:

**A declared-but-unused constant** (`LEGACY_SDCARD_PRINTERS`) states the
intent: printers in `[X1, X1C, X1E, P1P, P1S, A1, A1MINI]` use
`file:///sdcard/{path}`, everything else uses `ftp:///{path}`. This constant
has **zero references** anywhere else in the codebase — it appears to be
dead/vestigial and does not currently drive any runtime behavior.

**The logic actually executed**, in the Home Assistant integration layer
(the handler for the `print_project_file` HA service):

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

**This diverges from what `LEGACY_SDCARD_PRINTERS` implies**: the constant's
stated intent is that non-legacy models (everything except X1/P1/A1 family)
should use `ftp:///`, but the code actually executed only uses `ftp:///` for
three specific H2-family models (`H2C`, `H2S`, `H2D` — notably *not*
`H2DPRO`) and defaults every other model, including newer ones like `A2L`,
`P2S`, and `X2D`, to the legacy `file:///sdcard/` scheme. Whether this is a
genuine regression/bug or the constant is simply stale/aspirational is not
determinable from the source alone — both are documented here as observed,
since they disagree. `param` is always set to `Metadata/plate_{plate}.gcode`
regardless of which URL scheme is chosen.

## 4. Client-level behavior: `bambulabs_api`

`bambulabs_api` exposes the FTP server through `PrinterFTPClient`, built on
the same `ImplicitFTP_TLS` pattern (§2).

### 4.1 Construction and connection parameters

| Parameter | Default | Meaning |
|---|---|---|
| `server_ip` | *(required)* | Printer's LAN IP |
| `access_code` | *(required)* | Printer's LAN access code, used as the FTP password |
| `user` | `'bblp'` | FTP username (fixed Bambu Lab account, same as MQTT/camera) |
| `port` | `990` | Implicit-FTPS port |

Construction creates one `ImplicitFTP_TLS()` instance (default `SSLContext`,
`unwrap` left at its `False` default — see §2.3) and stores the connection
parameters; it does not connect immediately.

### 4.2 `connect_and_run` decorator

Every public data-access method (`upload_file`, `list_directory`,
`download_file`, `delete_file`) is wrapped in a decorator that performs the
full connect/login/close lifecycle around the wrapped method body:

```python
def wrapper(self, *args, **kwargs):
    self.ftps.connect(host=self.server_ip, port=self.port)
    self.ftps.login(self.user, self.access_code)
    self.ftps.prot_p()
    try:
        return func(self, *args, **kwargs)
    except Exception as e:
        logger.error(f"Failed to execute function: {e}")
    finally:
        self.ftps.close()
```

Sequence per call: `connect(host, port)` → `login(user, access_code)` →
`prot_p()` (required for the data-channel TLS wrap in §2.2 to actually
engage) → run the wrapped method → **always** `close()` the connection in a
`finally`, regardless of success or failure.

**Behavior worth flagging explicitly:** the `try/except` around the wrapped
call catches *any* `Exception` and only **logs** it — it does not re-raise.
This means the wrapper returns `None` on failure rather than propagating the
original exception. A caller of e.g. `upload_file()` or `delete_file()` that
doesn't check the return value (or that expects FTP errors like a
permission failure or a missing file to surface as a Python exception) will
silently get `None` back instead — the failure is only visible in logs, not
in the call's exception flow. Every decorator-wrapped method inherits this
behavior.

### 4.3 Method reference

| Method | FTP command(s) | Signature | Behavior |
|---|---|---|---|
| `upload_file` | `STOR` | `(file: BinaryIO, file_path: str) -> str` | Calls `storbinary(f'STOR {file_path}', file, blocksize=32768, callback=...)`; the callback just logs bytes uploaded at debug level. Uses the custom `storbinary` from §2.3 (`TYPE I`, 32768-byte chunks — larger than the class default of 8192) |
| `list_directory` | `LIST` | `(path: str \| None = None) -> tuple[str, list[str]]` | Runs `retrlines(f'LIST {path or ""}', lines.append)`; returns `(ftp_result_string, list_of_raw_LIST_lines)`. With `path=None`, lists the FTP root |
| `list_images_dir` | `LIST image` | `() -> tuple[str, list[str]]` | `list_directory("image")` — the printer's still-image/preview directory |
| `list_cache_dir` | `LIST cache` | `() -> tuple[str, list[str]]` | `list_directory("cache")` — cloud/MakerWorld-originated project-file cache |
| `list_timelapse_dir` | `LIST timelapse` | `() -> tuple[str, list[str]]` | `list_directory("timelapse")` — timelapse video files |
| `list_logger_dir` | `LIST logger` | `() -> tuple[str, list[str]]` | `list_directory("logger")` — printer log files |
| `last_image_print` | `LIST image` + `RETR` | `() -> ImageFile \| None` | Lists `image/`, takes the **last** entry in the returned line list, extracts the filename by taking the last whitespace-separated token of that raw `LIST` line (standard Unix `LIST` output ends each line with the filename, but this is fragile against filenames containing spaces), downloads `image/{filename}` via `download_file`, and opens the resulting bytes as an image. Returns `None` if the image directory listing is empty |
| `download_file` | `RETR` | `(file_path: str, blocksize: int = 524288) -> BytesIO` | Calls `retrbinary(f'RETR {file_path}', b.write, blocksize=blocksize)` into a fresh `BytesIO`, then returns it (caller is responsible for seeking back to 0 before reading, since the buffer's position is left at the end after writes). Default block size (524288 = 512 KiB) is far larger than the upload block size (32768) |
| `delete_file` | `DELE` | `(file_path: str) -> str` | Calls `delete(file_path)`; logs the deletion at info level first |
| `close` | `QUIT` | `() -> None` | Calls `quit()` directly — **not** wrapped by `connect_and_run`, meant for closing a connection opened by some means outside the decorator's own connect/close lifecycle. In normal usage every other method already closes its own connection in the decorator's `finally`, making explicit calls to `close()` largely redundant |

All four known top-level printer directories exposed by the convenience
listing methods are: `image`, `cache`, `timelapse`, `logger`.

### 4.4 Connection lifecycle per call

Because the `connect_and_run` decorator opens a brand-new connection
(`connect` → `login` → `prot_p`) and closes it around **every single call**
to a decorated method, `PrinterFTPClient` performs no connection pooling or
reuse across calls — each `upload_file()`, `list_directory()`,
`download_file()`, or `delete_file()` invocation is its own independent FTP
session from the printer's perspective. `last_image_print()` itself calls
two decorated methods (`list_images_dir()` then `download_file()`), so a
single `last_image_print()` call opens and closes **two** separate FTP
connections in sequence, not one.

## 5. Directory / path summary

| Path (on printer, via FTP) | Contents |
|---|---|
| `/cache/` | Cloud/MakerWorld-originated `.3mf` project files (primary search location) |
| `/` (root) | LAN-slice-and-send `.3mf` project files (fallback search location) |
| `/timelapse/` | Timelapse video files (`.mp4`, `.avi`) |
| `/timelapse/thumbnail/` | JPEG thumbnails matching each timelapse video's base filename |
| `/image/` | Still-image/preview files (`bambulabs_api`'s `list_images_dir`/`last_image_print`) |
| `/logger/` | Printer log files |
| `/data/Metadata/...` | X1 RAM-disk gcode path — reported by MQTT but **not** reachable via FTP (explicitly skipped) |

## Source

- `docs/ha-bambulab/camera-and-ftp/ftp-access.md` (in full) — connection
  parameters, `ImplicitFTP_TLS` subclass, 3MF download search paths/caching,
  timelapse download, cache pruning, integrity check/upload, `file:///` vs
  `ftp:///` URL-scheme divergence
- `docs/bambulabs_api/camera-and-ftp/ftp-access.md` (in full) — independent
  `ImplicitFTP_TLS` reimplementation, `PrinterFTPClient` construction,
  `connect_and_run` decorator, method reference, connection-lifecycle notes
- `docs/OpenBambuAPI/camera-and-video/ftp-and-file-tunnel.md` (FTP-relevant
  portion only — connection parameters corroborating port 990/`bblp`/
  implicit TLS)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/bambu_client.py`
  — `ImplicitFTP_TLS` class (lines 294-343); `BambuClient.ftp_connection`
  (lines 699-704); `BambuClient.__init__` — `_enable_ftp`,
  `_print_cache_count`, `_timelapse_cache_count`, `_cache_path` (lines
  357-404)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/models.py` —
  `PrinterInfo.supports_feature` — `SUPPORTS_EARLY_FTP_DOWNLOAD` (lines
  176-177); `PrintJob` class overall (lines 881-2079); `PrintJob.print_update`
  (lines 989-1200); `PrintJob._attempt_ftp_download_of_file` /
  `_attempt_ftp_download_of_file_from_search_path` / `_attempt_ftp_download`
  (lines 1204-1360); `PrintJob._find_latest_file` (lines 1362-1443);
  `PrintJob.async_prune_print_history_files` / `prune_print_history_files` /
  `async_prune_timelapse_files` / `prune_timelapse_files` /
  `_prune_old_files` (lines 1445-1518); `PrintJob._download_timelapse` /
  `_async_download_timelapse` (lines 1520-1595); `PrintJob._update_task_data`
  / `_download_task_data_from_printer` /
  `_async_download_task_data_from_printer` /
  `_async_download_task_data_from_printer_worker` (lines 1597-1650); 3MF ZIP
  metadata extraction (lines 1650-1974 approx.);
  `PrintJob.async_ftp_file_check` / `_sync_ftp_check` (lines 1974-2001);
  `PrintJob.async_ftp_upload_file` / `_sync_ftp_upload` (lines 2003-2079)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/const.py` —
  `Printers` enum (lines 12-26); `LEGACY_SDCARD_PRINTERS` (lines 28-38,
  declared but unreferenced elsewhere); `Features.SUPPORTS_EARLY_FTP_DOWNLOAD`
  (line 64)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/commands.py` —
  `PRINT_PROJECT_FILE_TEMPLATE` — `param`/`url` fields (lines 56-77)
- `references/ha-bambulab/custom_components/bambu_lab/coordinator.py` —
  `_service_call_print_project_file` (lines 687-716)
- `references/ha-bambulab/custom_components/bambu_lab/services.yaml` —
  `print_project_file` service definition (lines 19-39)
- `references/bambulabs_api/bambulabs_api/ftp_client.py` — `ImplicitFTP_TLS`
  class (lines 16-62); `PrinterFTPClient.__init__` (lines 66-76);
  `connect_and_run` decorator (lines 78-101); `upload_file` (lines 103-106);
  `list_directory` / `list_images_dir` / `list_cache_dir` /
  `list_timelapse_dir` / `list_logger_dir` (lines 108-163);
  `last_image_print` (lines 165-180); `download_file` (lines 182-200);
  `delete_file` (lines 202-205); `close` (lines 207-208)
- `references/OpenBambuAPI/ftp.md` (full, 9 lines) — FTPS connection
  parameters
