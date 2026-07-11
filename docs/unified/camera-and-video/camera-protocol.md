# Camera Protocol: Binary JPEG Push Stream (TCP Port 6000)

A1 and P1-series printers (specifically `A1`, `A1MINI`, `A2L`, `P1P`, `P1S`)
do not run a standard RTSP camera server. Instead they push a continuous
sequence of JPEG frames over a small proprietary framing protocol on a plain
TCP socket wrapped in TLS, listening on **TCP port 6000**.

For the higher-end product lines (H2/P2S/X1/X2D) that instead expose a real
RTSP(S) server on port 322, see [`rtsp-video.md`](./rtsp-video.md). For
off-LAN/cloud-relayed access to either video source, see
[`cloud-relay-video.md`](./cloud-relay-video.md). Note that TCP port 6000 is
**overloaded**: on models other than A1/P1 it instead carries an unrelated
JSON-framed file-transfer tunnel protocol — see
[`file-tunnel.md`](./file-tunnel.md) for the mutual-exclusivity note.

## 1. Applicability

| Product line | Port-6000 JPEG stream | Port-322 RTSPS |
|---|---|---|
| `A1`, `A1MINI`, `A2L`, `P1P`, `P1S` | Yes (this document) | No |
| `H2` family (`H2C`, `H2D`, `H2DPRO`, `H2S`), `P2S`, `X1` family (`X1`, `X1C`, `X1E`), `X2D` | No | Yes — see [`rtsp-video.md`](./rtsp-video.md) |

The two feature sets are disjoint — a given printer runs exactly one of the
two video transports, never both.

## 2. Transport setup

| Aspect | Value |
|---|---|
| Socket | Plain TCP, immediately wrapped in TLS |
| Port | `6000` |
| Host | Printer's LAN IP |
| TLS context | Client-side context, `server_hostname` set to the printer's IP for SNI. Certificate verification is disabled (`check_hostname = False`, `verify_mode = CERT_NONE`) — the printer presents a self-signed/unverifiable certificate |
| Socket mode | Non-blocking, with reads polled (sleep and retry on `ssl.SSLWantReadError`) |
| Read chunk size | `4096` bytes per `recv()` call — the practical maximum regardless of a larger requested buffer |
| Credentials | Username `bblp` (same account as MQTT/FTP), password = LAN access code |

No FTP/MQTT-style command negotiation happens at the TCP or TLS layer — as
soon as the TLS handshake completes, the client writes its auth packet and
starts reading, with no ACK expected for the write itself.

## 3. Authentication packet (80 bytes)

Sent by the client immediately after the TLS handshake completes, before
reading anything back. The layout is a fixed 80 bytes: four little-endian
`uint32` header words, followed by two fixed-width NUL-padded ASCII strings.

| Offset | Size (bytes) | Field | Value / meaning |
|---|---|---|---|
| `0x00` | 4 | header word 1 (`magic1`) | `0x00000040` (little-endian `uint32`). Equivalently read as ASCII: byte `0x00` is literal `'@'` (0x40) followed by three NUL bytes. |
| `0x04` | 4 | header word 2 (`magic2`) | `0x00003000` (little-endian `uint32`) — byte-for-byte `\0` `'0'` `\0` `\0` under the ASCII reading. |
| `0x08` | 4 | header word 3 (`reserved1` / flags) | `0x00000000` |
| `0x0C` | 4 | header word 4 (`reserved2`) | `0x00000000` |
| `0x10` (16) | 32 | `username` | ASCII `"bblp"`, NUL-padded to fill the full 32 bytes |
| `0x30` (48) | 32 | `access_code` / `password` | ASCII printer LAN access code, NUL-padded to fill the full 32 bytes |

Total size: 16-byte header + 32-byte username field + 32-byte access-code
field = **80 bytes**, written in a single call. There is no response/ACK read
for the auth step itself — the client proceeds straight into the read loop,
and success/failure of auth is inferred from the behavior of subsequent
reads (§5).

## 4. Per-frame header (16 bytes)

Each JPEG frame is preceded by a 16-byte header, always delivered in its own
discrete `recv()` — it never arrives coalesced with image bytes in the same
read.

| Offset | Size | Field | Value / meaning |
|---|---|---|---|
| `0` | 4 | `payload_size` | Little-endian `uint32` size, in bytes, of the JPEG payload that follows (excludes this 16-byte header). |
| `4` | 4 | `itrack` | Constant `0x00000000` |
| `8` | 4 | `flags` | Constant `0x00000001` |
| `12` | 4 | `reserved` | Constant `0x00000000` |

On receiving a 16-byte chunk (while no image buffer is open), the client
resets its reconnect-attempt counter to 0 and allocates a fresh buffer for
the incoming image, sized to the parsed `payload_size`.

## 5. JPEG payload

Subsequent `recv()` chunks (up to 4096 bytes each) are appended to the image
buffer until its length reaches `payload_size`. A frame boundary is
identified purely by accumulated length, not by re-parsing headers
mid-payload — a 16-byte chunk is only ever interpreted as a new header when
no image buffer is currently open.

| Sub-range (within payload) | Content |
|---|---|
| bytes `0:4` | JPEG SOI/JFIF magic — `FF D8 FF E0` (SOI immediately followed by an APP0 marker) |
| bytes `4 : payload_size-2` | Raw JPEG image bytes |
| bytes `payload_size-2 : payload_size` | JPEG EOI magic — `FF D9` |

If more bytes arrive than `payload_size` expects, the client discards the
buffer and resynchronizes by waiting for the next 16-byte header. If both
magic markers validate once the buffer reaches exactly `payload_size`, the
frame is accepted and handed to the caller (stored as the "last frame"/
chamber image); a marker mismatch causes the frame to be dropped.

## 6. Read / reconnect loop

The client runs a connect → auth → read → (on failure) reconnect loop on a
non-blocking socket:

| Aspect | Behavior |
|---|---|
| Idle read (`SSLWantReadError`) | Sleep briefly (up to ~1s), retry |
| Header receipt (`len == 16`) | Reset the reconnect-attempt counter to 0, start a new image buffer |
| Connection closed, no data (`len == 0`) | Treated as a wrong access code or bad IP; log and sleep a few seconds before retrying |
| Unexpected chunk length | Log and sleep before retrying |
| Reconnect attempt limit | Apply a bounded retry count (on the order of a dozen consecutive failed *connection* attempts without a single successful header) before giving up; a successful header resets the counter |
| Socket timeout on read | Non-blocking, with a short explicit read timeout (a few seconds) in addition to the sleep/retry cadence |
| Frame delivery cadence | Frames typically arrive every 1-2s |
| Consumer | Delivered via a callback or stored as the last received frame for polling |

There is no explicit backoff growth beyond a fixed sleep between attempts.
