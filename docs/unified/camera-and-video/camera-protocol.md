# Camera Protocol: Binary JPEG Push Stream (TCP Port 6000)

A1 and P1-series printers (and, per `ha-bambulab`'s feature-flag model, exactly
the set `A1`, `A1MINI`, `A2L`, `P1P`, `P1S`) do not run a standard RTSP camera
server. Instead they push a continuous sequence of JPEG frames over a small
proprietary framing protocol on a plain TCP socket wrapped in TLS, listening
on **TCP port 6000**. This protocol has been independently reimplemented from
scratch by at least three reference projects (`ha-bambulab`'s
`ChamberImageThread`, `bambulabs_api`'s `PrinterCamera`, and documented
separately again — for A1/P1 specifically — inside OpenBambuAPI's combined
video document), and all three agree on the wire format down to the byte,
modulo naming choices and how much of each header field each client actually
bothers to parse. This page merges all three into one canonical description.

For the higher-end product lines (H2/P2S/X1/X2D) that instead expose a real
RTSP(S) server on port 322, see [`rtsp-video.md`](./rtsp-video.md). For
off-LAN/cloud-relayed access to either video source, see
[`cloud-relay-video.md`](./cloud-relay-video.md). Note that TCP port 6000 is
**overloaded**: on models other than A1/P1 it instead carries an unrelated
JSON-framed file-transfer tunnel protocol — see
[`file-tunnel.md`](./file-tunnel.md) for the explicit mutual-exclusivity note.

## 1. Applicability

| Product line | Port-6000 JPEG stream | Port-322 RTSPS |
|---|---|---|
| `A1`, `A1MINI`, `A2L`, `P1P`, `P1S` | Yes (this document) | No |
| `H2` family (`H2C`, `H2D`, `H2DPRO`, `H2S`), `P2S`, `X1` family (`X1`, `X1C`, `X1E`), `X2D` | No | Yes — see [`rtsp-video.md`](./rtsp-video.md) |

The two feature sets are disjoint — a given printer runs exactly one of the
two video transports, never both. `ha-bambulab` derives this from its
`Features.CAMERA_IMAGE` vs. `Features.CAMERA_RTSP` flags; OpenBambuAPI's video
doc corroborates the same A1/P1-vs.-everything-else split independently.

## 2. Transport setup

| Aspect | Value |
|---|---|
| Socket | Plain TCP (`socket.create_connection`), immediately wrapped in TLS |
| Port | `6000` (hardcoded / default across all three implementations) |
| Host | Printer's LAN IP |
| TLS context | Client-side context, `server_hostname` set to the printer's IP for SNI. Both from-scratch reimplementations (`ha-bambulab`, `bambulabs_api`) disable certificate verification (`check_hostname = False`, `verify_mode = CERT_NONE`) — the printer presents a self-signed/unverifiable certificate |
| Socket mode | Non-blocking, with reads polled (both reimplementations sleep and retry on `ssl.SSLWantReadError`) |
| Read chunk size | `4096` bytes per `recv()` call — noted by both reimplementations as the practical maximum regardless of a larger requested buffer |
| Credentials | Username `bblp` (hardcoded, same account as MQTT/FTP), password = LAN access code |

No FTP/MQTT-style command negotiation happens at the TCP or TLS layer — as
soon as the TLS handshake completes, the client writes its auth packet and
starts reading, with no ACK expected for the write itself.

## 3. Authentication packet (80 bytes)

Sent by the client immediately after the TLS handshake completes, before
reading anything back. All three source docs describe an identical 80-byte
layout (four little-endian `uint32` header words, then two fixed-width
NUL-padded ASCII strings):

| Offset | Size (bytes) | Field | Value / meaning |
|---|---|---|---|
| `0x00` | 4 | header word 1 (`magic1`) | `0x00000040` (little-endian `uint32`). Read alternately as ASCII by one implementation's inline comments: byte `0x00` is literal `'@'` (0x40) followed by three NUL bytes — same constant, not a separate field. |
| `0x04` | 4 | header word 2 (`magic2`) | `0x00003000` (little-endian `uint32`) — byte-for-byte, `\0` `'0'` `\0` `\0` under the ASCII reading. |
| `0x08` | 4 | header word 3 (`reserved1` / flags) | `0x00000000` |
| `0x0C` | 4 | header word 4 (`reserved2`) | `0x00000000` |
| `0x10` (16) | 32 | `username` | ASCII `"bblp"` (hardcoded — same account used for MQTT/FTP), NUL-padded to fill the full 32 bytes |
| `0x30` (48) | 32 | `access_code` / `password` | ASCII printer LAN access code, NUL-padded to fill the full 32 bytes |

Total size: 16-byte header + 32-byte username field + 32-byte access-code
field = **80 bytes**, written in a single call. There is no response/ACK read
for the auth step itself in any of the three implementations — the client
proceeds straight into the read loop, and success/failure of auth is inferred
from the behavior of subsequent reads (§5).

**Implementation quirk (bambulabs_api only):** its packing loop builds the
`username`/`access_code` fields by packing exactly `len(value)` characters and
padding with exactly `32 - len(value)` NUL bytes, with no truncation or
bounds-check — a value longer than 32 ASCII characters would overrun its
field and misalign everything after it. Not normally hit in practice, since
Bambu access codes are always 8 digits and the username is the fixed `"bblp"`.

## 4. Per-frame header (16 bytes)

Each JPEG frame is preceded by a 16-byte header, always delivered in its own
discrete `recv()` (both reimplementations note it never arrives coalesced
with image bytes in the same read). The three source docs use different
field names for the same bytes; this table reconciles them:

| Offset | Size | Field (canonical name) | Also called | Value / meaning |
|---|---|---|---|---|
| `0` | 4 | `payload_size` | — | Little-endian size, in bytes, of the JPEG payload that follows (excludes this 16-byte header). **Reconciliation note:** the wire field is a full 4-byte `uint32`, but both from-scratch reimplementations (`ha-bambulab`, `bambulabs_api`) only ever parse the **low 3 bytes** (`int.from_bytes(dr[0:3], byteorder='little')`), silently ignoring byte 3. This caps the size they can represent at `0xFFFFFF` (~16 MiB) and is a real quirk of those two clients, not a documented protocol limit — OpenBambuAPI's doc describes this same offset as a plain 4-byte payload-size field without flagging the 3-byte-only parsing behavior. |
| `4` | 4 | constant `0x00000000` | **`itrack`** in OpenBambuAPI's naming (value `0`) | Same bytes across all three docs (value `0`); `ha-bambulab` treats it as an unparsed fixed constant, `bambulabs_api` doesn't read it at all, OpenBambuAPI names the field `itrack` and documents it as always `0`. Presented here under both names since they refer to the identical 4 bytes. |
| `8` | 4 | constant `0x00000001` | `Flags` in OpenBambuAPI's naming (value `1`) | Same bytes across all three docs (value `1`); `ha-bambulab` treats it as a fixed constant, `bambulabs_api` doesn't read it, OpenBambuAPI calls it `Flags`. |
| `12` | 4 | constant `0x00000000` | `Reserved` in OpenBambuAPI's naming | Same bytes across all three docs (value `0`); not parsed by either reimplementation. |

On receiving a 16-byte chunk (while no image buffer is open), all
implementations reset their reconnect-attempt counter to 0 and allocate a
fresh buffer for the incoming image, sized to the parsed `payload_size`.

## 5. JPEG payload

Subsequent `recv()` chunks (up to 4096 bytes each) are appended to the image
buffer until its length reaches `payload_size`. Both reimplementations
distinguish a frame boundary purely by accumulated length, not by re-parsing
headers mid-payload — a 16-byte chunk is only ever interpreted as a new
header when no image buffer is currently open.

| Sub-range (within payload) | Content |
|---|---|
| bytes `0:4` | JPEG SOI/JFIF magic. **`ha-bambulab` and `bambulabs_api`** check the full 4 bytes `FF D8 FF E0` (SOI immediately followed by an APP0 marker) — a stricter check than the bare 2-byte SOI. **OpenBambuAPI's** doc lists only the standard 2-byte `FF D8` SOI marker as the check to sanity against. Both checks pass on a well-formed frame; the 4-byte check is simply the more specific of the two, not a different protocol requirement. |
| bytes `4 : payload_size-2` | Raw JPEG image bytes |
| bytes `payload_size-2 : payload_size` | JPEG EOI magic — `FF D9`, agreed by all three docs |

If more bytes arrive than `payload_size` expects, both reimplementations
discard the buffer and resynchronize by waiting for the next 16-byte header.
If both magic markers validate once the buffer reaches exactly
`payload_size`, the frame is accepted and handed to the caller (stored as the
"last frame"/chamber image); a marker mismatch causes the frame to be
dropped (logged as an error in `ha-bambulab`; silently, with no log, in
`bambulabs_api`).

## 6. Read / reconnect loop

Both from-scratch client implementations run a broadly similar
connect → auth → read → (on failure) reconnect loop on a non-blocking
socket, but differ in reconnect-limit behavior:

| Aspect | `ha-bambulab` (`ChamberImageThread`) | `bambulabs_api` (`PrinterCamera.retriever`) |
|---|---|---|
| Idle read (`SSLWantReadError`) | Sleep up to 1s, retry | `time.sleep(1)`, continue |
| Header receipt (`len == 16`) | Reset attempt counter to 0, start new buffer | Reset `connect_attempts` to 0, start new buffer |
| Connection closed, no data (`len == 0`) | Interpreted as wrong access code / bad IP; raises, caught by outer loop; 2s sleep before retry | Logged as `"Wrong access code or IP"`; 5s sleep, break to outer reconnect loop |
| Unexpected chunk length | Logged, raises; 2s sleep before retry | Logged as `"something bad happened"`; 1s sleep, break to outer reconnect loop |
| Reconnect attempt limit | **`MAX_CONNECT_ATTEMPTS = 12`** — thread gives up entirely after 12 consecutive failed *connection* attempts without a single successful header; a successful header resets the counter | **No limit** — `connect_attempts` is incremented but never compared against a threshold; reconnection continues indefinitely as long as the client is alive |
| Socket timeout on read | Non-blocking, no explicit timeout value noted beyond the sleep/retry cadence | Non-blocking with an explicit 5-second `settimeout(5.0)` |
| Frame delivery cadence | Frames observed arriving every 1-2s | Not separately documented |
| Consumer | Delivered via a callback (`on_jpeg_received`) storing the last frame for polling | Stored as `self.last_frame`; `get_frame()` base64-encodes it on demand, raising if no frame has been received yet |

Neither implementation has any explicit backoff growth beyond a fixed
sleep between attempts (2s or 5s depending on the failure branch).

## Source

- `docs/ha-bambulab/camera-and-ftp/camera-protocol.md` §§1-2, §4 (protocol
  selection, `ChamberImageThread` transport/auth/frame-format/read-loop,
  model-to-protocol mapping)
- `docs/bambulabs_api/camera-and-ftp/camera-protocol.md` (`PrinterCamera`
  transport/auth-packet/frame-format/read-loop/public surface, in full)
- `docs/OpenBambuAPI/camera-and-video/rtsp-video.md` (A1/P1 direct-JPEG
  section only — transport, auth packet, per-frame header incl. the
  `itrack` naming, image payload)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/bambu_client.py`
  — `ChamberImageThread` class, auth-blob construction and frame parsing
  (lines 76-216); `BambuClient.start_camera`/`stop_camera` (lines 504-520);
  `BambuClient.on_jpeg_received` (lines 582-583)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/const.py` —
  `Printers` enum (lines 12-26); `Features` enum, `CAMERA_RTSP`/
  `CAMERA_IMAGE` (lines 40-68)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/models.py` —
  `PrinterInfo.supports_feature` (lines 157-177)
- `references/bambulabs_api/bambulabs_api/camera_client.py` —
  `PrinterCamera.__init__`/`start`/`stop` (lines 17-59); `get_frame` (lines
  61-65); `retriever` — TLS setup, `auth_data` packing (lines 70-89, 96-117),
  frame-header and payload state machine (lines 118-164), outer reconnect
  loop (lines 96, 166-172)
- `references/OpenBambuAPI/video.md` (full, 84 lines) — A1/P1 direct-JPEG
  protocol section (auth packet, frame header, image reassembly)
