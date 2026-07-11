# FTP-Based File Access (Implicit FTPS, Port 990)

Bambu printers run an **implicit FTPS** file server on **TCP port 990**,
used to download the sliced `.3mf` project file for the current print
(extracting cover-image, weight/length, and per-object metadata that MQTT
telemetry doesn't carry), download timelapse videos, browse still-image and
log directories, and upload files to the printer. This document covers the
wire-level transport as well as the higher-level client conventions
(search-path handling, caching, and the method surface) needed to build a
working client against it.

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
| Connect timeout | 15 seconds is a reasonable default; not necessarily a hard protocol requirement |
| Username | literal `"bblp"` — identical to the MQTT and camera-stream username |
| Password | the printer's LAN access code — identical credential used for local MQTT auth and the camera-stream TLS handshake |
| TLS context | Client TLS context (trust store or insecure fallback, matching whatever is used for local MQTT and the port-6000 camera stream) |
| Data channel protection | `PROT P` — explicitly enables TLS protection on the FTP **data** connection (not just the control connection), so directory listings and file transfers are also encrypted. Issued via `ftp.prot_p()`. |

## 2. Implicit vs. explicit FTPS, and the `ImplicitFTP_TLS` pattern

Standard FTPS libraries (e.g. Python's stdlib `ftplib.FTP_TLS`) implement
*explicit* FTPS: a plaintext control connection is opened first, then the
client issues `AUTH TLS` to upgrade it. Bambu printers instead speak
*implicit* FTPS: the TCP connection is TLS-encrypted from the very first
byte, with no plaintext negotiation step, on port 990. This gap is bridged
with a small subclass (commonly named `ImplicitFTP_TLS`) that adapts an
explicit-FTPS-only client library without reimplementing the whole FTP
protocol:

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
transfers and directory listings, separate from the control connection. The
base (non-TLS-aware) `ntransfercmd` opens that plain data socket, then —
only if `PROT P` has been issued (`self._prot_p` set) — it is wrapped in TLS
too, **reusing the control connection's already-established SSL session**
(`session=self.sock.session`) so the printer can resume the session rather
than perform a full handshake per transfer. Reusing the session this way is
a documented reliability fix — it increases reliability with some printers.
If `PROT P` was never issued, the data connection is returned unencrypted.

### 2.3 Upload quirk: skipping the post-upload TLS `unwrap()`

Some printers hang after an upload unless the TLS layer on the data
connection is torn down (or *not* torn down) at the end of the transfer.
The direction of the fix is firmware/model dependent and not reliably
predictable: on some printers, hanging is avoided by **skipping** the final
`conn.unwrap()` SSL-shutdown call on the data socket after an upload; on
others, hanging is avoided by the opposite — **explicitly calling**
`unwrap()` before reading the final FTP response. Because the two behaviors
directly contradict each other depending on the printer involved, treat this
as unresolved and be prepared to try both if uploads hang against a given
printer — see [caveats](../caveats.md).

The upload sequence, in full: send `TYPE I` (binary/image mode) via
`voidcmd`; open the data connection with `transfercmd(cmd, rest)`
(TLS-wrapped when `PROT P` is active, per §2.2); read from the local file
object in `blocksize`-sized chunks (8192 by default, though callers commonly
pass a larger size such as `32768`) and `sendall` each chunk, invoking an
optional `callback(buf)` after each; then conditionally unwrap as described
above; always close the data connection in a `finally`; and return the final
`226`-style status response read from the control connection.

## 3. Client behavior

### 3.1 Connecting

A single connection factory is typically used for every FTP operation:

```python
def ftp_connection(ip_address: str, access_code: str, tls_context) -> ImplicitFTP_TLS:
    ftp = ImplicitFTP_TLS(context=tls_context)
    ftp.connect(host=ip_address, port=990, timeout=15)
    ftp.login(user='bblp', passwd=access_code)
    ftp.prot_p()
    return ftp
```

### 3.2 3MF project-file download (the print's model data)

Download is triggered whenever a print transitions out of
`IDLE`/`FAILED`/`FINISH` into an active state (on models that don't support
early download — see §3.4 — this is delayed until the gcode has fully
finished transferring to the printer, to avoid grabbing a partially-written
file), or, for early-FTP-capable models, as soon as the printer-reported
transfer-to-printer percentage reaches ≥99%.

For models that don't support early download, retry up to **12 times, 5
seconds apart** (60s total), since those printers can leave the file absent
or mid-write for several seconds after entering the running state.

**Search paths tried, in order** (`/cache/`, then `/`):

For each of several candidate filenames — derived from the MQTT-reported
`subtask_name` (tried first, as `{name}.3mf` then `{name}.gcode.3mf` if it
doesn't already end in `.3mf`) and then the `gcode_file` field (same suffix
variants) — check for the file's existence (via an FTP `SIZE` call) at
`/cache/{filename}` then `/{filename}`. If none of the specific candidate
names are found and no `subtask_name` was reported at all (e.g. printer was
rebooted mid-session), fall back to a `LIST` scan of both search paths for
the most-recently-modified `.3mf` file.

Files under `Metadata/` (an X1 RAM-disk path, e.g.
`/data/Metadata/plate_1.gcode`) are not reachable over FTP on that hardware
and should not be attempted.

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

### 3.3 Local disk cache and naming

Downloaded 3MF files should be cached under a configurable path with a
`prints/{relative-ftp-path}` layout. To let re-prints of the *same-named*
file with *different* slicer settings coexist in the cache, prefix the
cached filename with the file's byte size from FTP (`{size}-{filename}`); a
legacy (pre-size-prefix) cache path should also be checked and migrated on
the fly. If a same-size cache entry already exists, skip the FTP transfer
entirely — only refresh its modification time. Track download progress via a
per-chunk progress callback passed to the FTP retrieve call.

Once downloaded, the 3MF (a ZIP archive) is opened locally and
`Metadata/slice_info.config` + `Metadata/plate_{N}.png` (cover image) +
`Metadata/plate_{N}.gcode` + `Metadata/plate_{N}.json` (bed type) are
extracted — this is where print weight/length, printable/skipped object
lists, and the per-filament-tray usage breakdown ultimately come from, none
of which is present in MQTT telemetry.

### 3.4 Early-FTP-download model split

The same product-generation split used for the port-6000 binary camera
protocol (see [`camera-protocol.md`](./camera-protocol.md) §1) also governs
FTP timing: `A1`, `A1MINI`, `A2L`, `P1P`, `P1S` support grabbing the model
file from FTP as soon as the transfer-to-printer reaches ~99%, while
X1-family/H2/P2/X2 printers must wait for the print to actually reach the
running state and are then retried up to 12× over 60s (§3.2) — i.e. the same
product generations that use the simpler binary chamber-image protocol also
expose earlier/more predictable FTP availability of the model file.

### 3.5 Timelapse download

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

### 3.6 Cache pruning (both print-history and timelapse)

Run pruning once at connect time and again after each timelapse download,
deleting the oldest files (by local mtime) beyond a configured `keep` count
(independently settable for prints vs. timelapses; `-1` disables pruning,
`0` for prints should be coerced up to `1` since the most-recent model file
is needed to avoid a redundant FTP re-download on restart). Deleting a
primary file (`.3mf` or `.mp4`/`.avi`) should also delete associated sidecar
files sharing the same base name (`.jpg`, `.png`, `.slice_info.config`,
`.gcode` for 3MFs; `.jpg`/`.png` for timelapses).

### 3.7 File integrity check and upload

Beyond downloading:

- **File-check** — open a fresh FTP connection, call `SIZE` on the remote
  path, and return whether it matches an expected size; used to verify a
  file is present/complete on the printer without downloading it.
- **Upload** — copy the file into the local on-disk cache first (so a later
  re-print doesn't need to re-fetch it), then FTP-upload it: create any
  missing remote directory components one path segment at a time (`MKD`,
  ignoring "already exists" errors), stream the file using the upload
  sequence from §2.3 (8192-byte chunks, with progress callbacks reporting
  bytes-sent/total), tolerate a benign FTP `426` error ("Failure reading
  network stream") some printers return at the end of a successful transfer,
  and finally re-verify success by comparing the remote and local file
  sizes.

### 3.8 `file:///` vs `ftp:///` URL scheme for the "print project file" MQTT command

Downloading a file *from* the printer (above) is unrelated to how a client
tells the printer *which* file to print via the `project_file` MQTT command
(`print.command = "project_file"`, `print.url = ...`). That command's `url`
field must reference the file using one of two schemes, and which scheme
applies depends on the printer model:

```python
command["print"]["param"] = f"Metadata/plate_{plate}.gcode"
if '//' in filepath:
    command["print"]["url"] = filepath
else:
    if device_type in ("H2C", "H2S", "H2D"):
        command["print"]["url"] = f"ftp:///{filepath}"
    else:
        command["print"]["url"] = f"file:///sdcard/{filepath}"
```

| Condition | Resulting `url` scheme |
|---|---|
| Caller-supplied `filepath` already contains `//` (i.e. is already a full URL) | Used verbatim, unmodified |
| Model is `H2C`, `H2S`, or `H2D` | `ftp:///{filepath}` |
| Any other model (`X1`/`X1C`/`X1E`/`P1P`/`P1S`/`A1`/`A1MINI`/`A2L`/`H2DPRO`/`P2S`/`X2D`) | `file:///sdcard/{filepath}` |

`param` is always set to `Metadata/plate_{plate}.gcode` regardless of which
URL scheme is chosen.

A broader legacy/non-legacy split is sometimes described instead — X1/P1/A1
family models use `file:///sdcard/`, and every other model uses `ftp:///` —
but that does not match the behavior above for newer models (`A2L`, `P2S`,
`X2D`, and `H2DPRO` specifically), which fall through to `file:///sdcard/`.
Treat the per-model table above as authoritative; see
[caveats](../caveats.md) for further detail.

## 4. Recommended connection lifecycle and method surface

Each data-access operation (`upload_file`, `list_directory`, `download_file`,
`delete_file`) should perform its own connect/login/close lifecycle:
`connect(host, port)` → `login(user, access_code)` → `prot_p()` (required for
the data-channel TLS wrap in §2.2 to actually engage) → run the operation →
**always** close the connection afterward, regardless of success or failure.
This means no connection pooling or reuse across calls — each operation is
its own independent FTP session from the printer's perspective.

A client should let FTP errors (permission failures, missing files, etc.)
surface as exceptions to the caller rather than swallowing them and logging
only — a caller that doesn't get an exception, or doesn't check a sentinel
return value, has no other way to detect the failure.

### Method reference

| Operation | FTP command(s) | Behavior |
|---|---|---|
| Upload file | `STOR` | `storbinary('STOR {file_path}', file, blocksize=32768, callback=...)`; use the upload sequence from §2.3 (`TYPE I`, 32768-byte chunks) |
| List directory | `LIST` | `retrlines('LIST {path}', ...)`; returns the raw `LIST` lines. With no path, lists the FTP root |
| List images directory | `LIST image` | The printer's still-image/preview directory |
| List cache directory | `LIST cache` | Cloud/MakerWorld-originated project-file cache |
| List timelapse directory | `LIST timelapse` | Timelapse video files |
| List logger directory | `LIST logger` | Printer log files |
| Last image print | `LIST image` + `RETR` | List `image/`, take the **last** entry in the returned line list, extract the filename from the last whitespace-separated token of that raw `LIST` line (standard Unix `LIST` output ends each line with the filename, but this is fragile against filenames containing spaces), download `image/{filename}`, and decode it as an image. Returns nothing if the image directory listing is empty |
| Download file | `RETR` | `retrbinary('RETR {file_path}', ..., blocksize=524288)` into a fresh buffer; the caller is responsible for seeking back to the start before reading, since the buffer's position is left at the end after writes. A default block size around 512 KiB is typical for downloads, well above the block size used for uploads |
| Delete file | `DELE` | Deletes the given path |
| Close | `QUIT` | Closes a connection opened outside the normal per-call connect/close lifecycle; largely redundant when every other operation already closes its own connection |

The top-level printer directories exposed by the convenience listing
operations are: `image`, `cache`, `timelapse`, `logger`.

Because a fresh connection is opened and closed around every single call,
a compound operation like "get the last printed image" (which lists `image/`
then downloads a file) opens and closes **two** separate FTP connections in
sequence, not one.

## 5. Directory / path summary

| Path (on printer, via FTP) | Contents |
|---|---|
| `/cache/` | Cloud/MakerWorld-originated `.3mf` project files (primary search location) |
| `/` (root) | LAN-slice-and-send `.3mf` project files (fallback search location) |
| `/timelapse/` | Timelapse video files (`.mp4`, `.avi`) |
| `/timelapse/thumbnail/` | JPEG thumbnails matching each timelapse video's base filename |
| `/image/` | Still-image/preview files |
| `/logger/` | Printer log files |
| `/data/Metadata/...` | X1 RAM-disk gcode path — reported by MQTT but **not** reachable via FTP (should be skipped) |
