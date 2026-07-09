# Camera / Chamber-Image Streaming Protocol

`ha-bambulab` supports two mutually-exclusive ways of getting a live video feed from a printer,
selected per-model by capability flags in `pybambu/const.py`'s `Features` enum:

1. **A proprietary binary JPEG-over-TLS push stream** on **TCP port 6000** — implemented from
   scratch in `pybambu/bambu_client.py`'s `ChamberImageThread`. Gated by `Features.CAMERA_IMAGE`.
2. **RTSP over TLS ("RTSPS")** on **TCP port 322** — the printer's built-in IP camera server,
   consumed by handing a URL to Home Assistant's generic `Camera`/stream integration rather than
   parsed by `pybambu` itself. Gated by `Features.CAMERA_RTSP`.

A given printer supports exactly one of the two (the feature checks are mutually exclusive sets —
see §4), and `BambuClient.start_camera()` only ever starts the binary-protocol thread; the RTSP
path is wired up entirely in the Home Assistant integration layer (`camera.py`), not in `pybambu`.

## 1. Protocol selection (`BambuClient.start_camera`)

```python
def start_camera(self):
    if not self._device.supports_feature(Features.CAMERA_RTSP):
        if self._device.supports_feature(Features.CAMERA_IMAGE):
            if self._enable_camera and not self._test_mode:
                if self._device.info.ip_address not in ("", "0.0.0.0") and self._access_code != "":
                    self._camera = ChamberImageThread(self)
                    self._camera.start()
```

- If the printer supports `CAMERA_RTSP`, the binary-protocol thread is **never** started — RTSP
  entities are instead created separately by the HA `camera` platform (see §5). `pybambu` itself
  does nothing further for RTSP printers; there is no RTSP client code inside `pybambu`.
- If the printer supports `CAMERA_IMAGE` instead, `ChamberImageThread` is started, provided the
  camera feature is enabled in config, the printer isn't in test/connection-check mode, a real LAN
  IP is known, and an access code is set.
- `start_camera()` is called both right after the first MQTT telemetry payload is processed
  (`_on_device_confirmed()`) and whenever `set_camera_enabled(True)` is invoked (e.g. the user
  flips the "Camera" option on in HA). `stop_camera()` stops and joins the thread; it is called on
  every MQTT disconnect (`_on_disconnect()`) and on client teardown (`disconnect()`).

## 2. Binary protocol: `ChamberImageThread` (TCP port 6000)

### 2.1 Transport

| Aspect | Value |
|---|---|
| Transport | Plain TCP socket (`socket.create_connection`) immediately wrapped in TLS (`ssl.SSLSocket`) |
| Port | `6000` (hardcoded) |
| Host | `self._client._device.info.ip_address` (the printer's LAN IP, learned from MQTT `info.command == get_version` payloads) |
| TLS context | `BambuClient.local_tls_context` — the same trust store / insecure fallback used for local MQTT (see `docs/ha-bambulab/local-mqtt/connection.md` §4); `server_hostname` is set to the printer's IP for SNI |
| Socket mode | Set non-blocking (`sslSock.setblocking(False)`) once the auth data has been written |
| Read chunk size | `4096` bytes per `recv()` call — comment in source notes this is the practical max regardless of a larger buffer request |

### 2.2 Authentication handshake

Immediately after the TLS handshake completes, the client writes an 80-byte binary auth blob
(`auth_data`) to the socket, built with a series of `struct.pack` calls, **before reading
anything**:

```python
auth_data += struct.pack("<I", 0x40)    # 4 bytes, LE
auth_data += struct.pack("<I", 0x3000)  # 4 bytes, LE
auth_data += struct.pack("<I", 0)       # 4 bytes, LE
auth_data += struct.pack("<I", 0)       # 4 bytes, LE
# then username 'bblp', NUL-padded to 32 bytes
# then access_code, NUL-padded to 32 bytes
```

Byte layout of the full 80-byte handshake payload:

| Offset | Size (bytes) | Field | Value / meaning |
|---|---|---|---|
| 0x00 | 4 | `magic1` | `0x00000040` (little-endian `uint32`) — fixed constant |
| 0x04 | 4 | `magic2` | `0x00003000` (little-endian `uint32`) — fixed constant |
| 0x08 | 4 | `reserved1` | `0x00000000` |
| 0x0C | 4 | `reserved2` | `0x00000000` |
| 0x10 | 32 | `username` | ASCII `"bblp"` (literal, hardcoded — same account used for MQTT/FTP) followed by `0x00` padding to fill the full 32 bytes |
| 0x30 | 32 | `access_code` | ASCII printer LAN access code (`BambuClient._access_code`), followed by `0x00` padding to fill the full 32 bytes |

Total size: 16 (header) + 32 (username field) + 32 (access-code field) = **80 bytes**, written in
one `sslSock.write(auth_data)` call. There is no response/ACK read for the auth step itself — the
client proceeds straight into the read loop, and success/failure of auth is inferred from the
behavior of subsequent reads (§2.4).

### 2.3 Frame format on the wire

Each JPEG frame the printer pushes is delivered as a **16-byte header immediately followed by the
JPEG bytes**, and — per an inline comment in the source — the 16-byte header always arrives as its
own discrete `recv()` (never coalesced with image bytes in the same read):

**16-byte frame header:**

| Offset | Size | Field | Meaning |
|---|---|---|---|
| 0 | 4 | `payload_size` | Little-endian size, in bytes, of the JPEG payload that follows (does **not** include this 16-byte header). Note: the code reads only bytes `[0:3]` via `int.from_bytes(dr[0:3], byteorder='little')` — i.e. it only consumes the low 3 bytes of this 4-byte field, capping the representable size at `0xFFFFFF` (~16 MB). |
| 4 | 4 | constant | `0x00000000` |
| 8 | 4 | constant | `0x00000001` |
| 12 | 4 | constant | `0x00000000` |

**JPEG payload** (length = `payload_size`, arrives across one or more subsequent `recv()` calls of
up to 4096 bytes each, reassembled by the client):

| Sub-range (within payload) | Content |
|---|---|
| bytes `0:4` | JPEG SOI/JFIF magic — `FF D8 FF E0` (`jpeg_start`, checked exactly against these 4 bytes, not just the standard 2-byte `FFD8` SOI marker) |
| bytes `4 : payload_size-2` | Raw JPEG image bytes |
| bytes `payload_size-2 : payload_size` | JPEG EOI magic — `FF D9` (`jpeg_end`) |

The client accumulates payload bytes into a growing `bytearray` (`img`) until `len(img) ==
payload_size`, then validates both magic markers before accepting the frame; a mismatch on either
marker is logged as an error and the (corrupt) frame is dropped. If more bytes arrive than
expected (`len(img) > payload_size`), the buffer is discarded and the client waits for the next
16-byte header to resynchronize.

### 2.4 Read / reconnect loop

```
outer loop (up to MAX_CONNECT_ATTEMPTS = 12 connection attempts):
    open TCP socket to (ip, 6000)
    TLS-wrap it, write the 80-byte auth blob
    set socket non-blocking
    inner loop (until stopped):
        recv() up to 4096 bytes
          ssl.SSLWantReadError  -> no new data yet; sleep up to 1s and retry (normal steady-state
                                    idle condition between frames, which arrive every 1-2s)
          len(dr) == 16          -> treat as a new frame header; reset connect_attempts to 0
                                     (first successful header = connection considered "up");
                                     parse payload_size, start a fresh image buffer
          len(dr) == 0            -> connection was closed with no data — interpreted as rejection
                                      due to a wrong access code or bad IP; raises RuntimeError,
                                      caught by the outer loop, which sleeps 2s and retries
          any other length while no image buffer is open -> logged as unexpected, raises
                                      RuntimeError (same 2s retry as above)
          otherwise (mid-image)   -> append to the image buffer; see §2.3 for completion handling
    on OSError errno 113 (host unreachable) -> debug log only, sleep 2s, retry outer loop
    on any other OSError/Exception -> error log, sleep 2s, retry outer loop
```

- `MAX_CONNECT_ATTEMPTS = 12`: the outer connect loop gives up (thread exits) after 12 consecutive
  failed connection attempts without ever successfully receiving a 16-byte header. A successful
  header receipt resets the counter to 0, so the limit only applies to consecutive *connection*
  failures, not to occasional dropped/garbled frames within an otherwise-healthy stream.
- On success, a completed and validated JPEG is handed to `self._client.on_jpeg_received(img)`,
  which stores it via `self._device.chamber_image.set_image(bytes)` for HA's
  `BambuLabImageCamera.camera_image()` to return on demand (poll-based; there is no push/websocket
  fan-out inside the integration — HA polls the stored last frame).
- The thread is a daemon thread (`ChamberImageThread(threading.Thread)`), started/stopped alongside
  the MQTT connection lifecycle (see §1); `stop()` sets a `threading.Event` that the loop checks at
  every wait point so shutdown is responsive rather than waiting for a full read timeout.

## 3. RTSP protocol (printers with `Features.CAMERA_RTSP`)

`pybambu` does not implement an RTSP client. It only parses the RTSP URL the printer reports over
MQTT and exposes it as a model property; HA's own `Camera`/stream platform (via `ffmpeg`/GStreamer
under the hood) does the actual RTSP session.

### 3.1 Where the URL comes from

The printer includes its RTSP URL in the `print.ipcam` object of its regular MQTT telemetry
payload:

```json
"ipcam": {
  "ipcam_dev": "1",
  "ipcam_record": "enable",
  "mode_bits": 2,
  "resolution": "1080p",
  "rtsp_url": "rtsps://192.168.1.64/streaming/live/1",
  "timelapse": "disable",
  "tutk_server": "disable"
}
```

`pybambu/models.py`'s `Camera.print_update()` reads this straight through:

```python
self.rtsp_url = data.get("ipcam", {}).get("rtsp_url", self.rtsp_url)
```

- Scheme is **`rtsps://`** (RTSP-over-TLS), not plain `rtsp://`.
- No port is present in the URL as reported by the printer in the observed test fixtures — the
  integration layer supplies a default port (see §3.2).
- A value of the literal string `"disable"` means live view is currently turned off on the printer
  (e.g. user disabled it, or a print isn't running and the camera is powered down); the client
  fires an `event_printer_live_view_disabled` callback the first time this is observed while the
  camera option is enabled, and the HA camera entity is not created (or created but non-streaming)
  in this state.

### 3.2 URL rewriting at the integration layer (`camera.py`)

`BambuLabRtspCamera.stream_source()` (in `custom_components/bambu_lab/camera.py`, the HA
integration layer — not `pybambu`) rewrites the printer-reported URL before handing it to HA's
stream backend, injecting the LAN auth credentials as URL userinfo and normalizing host/port:

```python
parsed_url = urlparse(self.coordinator.get_model().camera.rtsp_url)
split_host = parsed_url.netloc.split(':')
port = "322" if (len(split_host) == 1) else split_host[1]
url = fr"{parsed_url.scheme}://bblp:{self._access_code}@{self._host}:{port}{parsed_url.path}"
```

| Component | Source |
|---|---|
| Scheme | Preserved from the printer's reported URL (`rtsps`) |
| Userinfo | `bblp:{access_code}` — hardcoded username `bblp` plus the same LAN access code used for MQTT/FTP, injected into the URL even though the printer's own `rtsp_url` value carries no credentials |
| Host | Overridden with the configured integration host (`config_entry.options['host']`) when available, rather than trusting the host embedded in the printer's own `rtsp_url` — the code comments that the printer sometimes reports an incorrect IP in that field |
| Port | Taken from the parsed URL's `netloc` if present, otherwise defaults to **`322`** |
| Path | Preserved verbatim from the printer's URL (observed as `/streaming/live/1`) |

So the effective, fully-resolved stream URL pattern is:

```
rtsps://bblp:<access_code>@<printer_ip>:322/streaming/live/1
```

The access code is redacted (`**REDACTED**`) before this URL is ever written to the debug log.

If `self._host` (the configured host) is empty — e.g. a cloud-only/no-local-IP configuration —
the code falls back to using the host/port exactly as embedded in the printer-reported
`rtsp_url` instead of overriding it.

### 3.3 Fallback still image

`BambuLabRtspCamera.camera_image()` does not attempt to grab a still frame from the RTSP stream
itself; it synthesizes a placeholder 320×240 black JPEG with a red "!" warning glyph (via `PIL`)
whenever HA needs a still image and the live stream isn't otherwise available (e.g. thumbnail
requests before the stream has connected). This is purely a UI fallback and not part of the
Bambu-side protocol.

## 4. Model-to-protocol mapping

Both features are computed in `pybambu/models.py`'s `PrinterInfo.supports_feature()`, evaluated
against disjoint printer-model sets (from `pybambu/const.py`'s `Printers` enum) — every printer
model falls into exactly one of the two sets, so RTSP and the binary image protocol are never both
active for the same device:

| `Features` flag | Port / protocol | Printer models |
|---|---|---|
| `CAMERA_RTSP` (=12) | `rtsps://` port 322 | H2 family (`H2C`, `H2D`, `H2DPRO`, `H2S`), `P2S`, X1 family (`X1`, `X1C`, `X1E`), `X2D` |
| `CAMERA_IMAGE` (=13) | Binary JPEG push, TCP port 6000 | `A1`, `A1MINI`, `A2L`, `P1P`, `P1S` |

```python
if feature == Features.CAMERA_RTSP:
    return model in (h2_printers | p2_printers | x1_printer | x1e_printer | x2_printers)
elif feature == Features.CAMERA_IMAGE:
    return model in (a1_printers | a2_printers | p1_printers)
```

In short: the higher-end/X1-derived and H2/X2/P2 product lines expose a real RTSP IP-camera
server, while the A1/A1-mini/A2/P1 lines only expose the simpler proprietary JPEG-push stream on
port 6000. This split is also reused elsewhere for an unrelated but related feature,
`Features.SUPPORTS_EARLY_FTP_DOWNLOAD`, which uses the *identical* model set as `CAMERA_IMAGE`
(`A1`/`A1MINI`/`A2L`/`P1P`/`P1S`) — see `docs/ha-bambulab/camera-and-ftp/ftp-access.md`.

The HA `camera` platform (`camera.py`) also gates entity creation on this same flag pair: it
creates a `BambuLabRtspCamera` only if `supports_feature(Features.CAMERA_RTSP)` (and the printer's
current `rtsp_url` isn't `None`/`"disable"`), and creates a `BambuLabImageCamera` only if
`supports_feature(Features.CAMERA_IMAGE)` — so exactly one camera entity type is ever registered
per printer.

## Source

- `references/ha-bambulab/custom_components/bambu_lab/pybambu/bambu_client.py`
  - `ChamberImageThread` class, auth-blob construction and frame parsing (lines 76-216)
  - `BambuClient.start_camera` / `stop_camera` (lines 504-520)
  - `BambuClient.on_jpeg_received` (line 582-583)
  - `create_local_ssl_context` / `create_insecure_ssl_context` (lines 827-852), reused as
    `local_tls_context` for the port-6000 TLS wrap
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/const.py`
  - `Printers` enum (lines 12-26)
  - `Features` enum, `CAMERA_RTSP` / `CAMERA_IMAGE` / `SUPPORTS_EARLY_FTP_DOWNLOAD` (lines 40-68)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/models.py`
  - `PrinterInfo.supports_feature` — `CAMERA_RTSP`/`CAMERA_IMAGE`/`SUPPORTS_EARLY_FTP_DOWNLOAD`
    model-set checks (lines 157-177)
  - `Camera` dataclass, `rtsp_url`/`timelapse`/`recording`/`resolution` parsing from MQTT
    `print.ipcam` (lines 426-466)
  - `ChamberImage.set_image` / `get_image` (around lines 3396-3455)
- `references/ha-bambulab/custom_components/bambu_lab/camera.py`
  - `async_setup_entry` — entity creation gated on `CAMERA_RTSP`/`CAMERA_IMAGE` (lines 28-46)
  - `BambuLabRtspCamera.stream_source` — URL rewriting, port-322 default (lines 83-98)
  - `BambuLabRtspCamera.camera_image` — placeholder still-image generation (lines 100-134)
  - `BambuLabImageCamera.camera_image` — returns the last `ChamberImageThread`-delivered frame
    (lines 155-156)
