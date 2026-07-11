# Camera Frame Protocol (TCP port 6000)

`bambulabs_api`'s `PrinterCamera` (`bambulabs_api/camera_client.py`) implements, from scratch, the
same proprietary binary JPEG-push protocol other reverse-engineering projects call the "chamber
image" stream. It is **not** RTSP and has nothing to do with the printer's port-322 RTSPS camera —
it is a custom framed protocol the printer speaks only on **TCP port 6000**. Everything in this
document is derived from the single `retriever()` method (lines 67-172) that runs as the camera
worker thread's body, plus the small public wrapper methods around it.

## 1. Transport setup

| Aspect | Value |
|---|---|
| Socket | Plain TCP, `socket.create_connection((hostname, port))` |
| Default port | `6000` (constructor default; overridable) |
| TLS wrapping | `ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)` created once outside the connect loop, then `ctx.wrap_socket(sock, server_hostname=self.__hostname)` per connection attempt |
| Certificate validation | **Disabled** — `ctx.check_hostname = False`, `ctx.verify_mode = ssl.CERT_NONE`. The printer presents a self-signed/unverifiable cert and the client makes no attempt to validate it (SNI `server_hostname` is still sent, but nothing checks the response against it) |
| Default credentials | `username="bblp"`, caller-supplied `access_code` (both stored as strings; `access_code` is coerced via `str()`) |

No FTP/MQTT-style handshake or protocol negotiation happens at the TCP or TLS layer — as soon as
the TLS handshake completes, the client writes its auth packet and starts reading.

## 2. Auth packet (`auth_data`)

Immediately after the TLS handshake, and *before reading anything from the socket*, the client
sends one fixed-size binary packet via `sslSock.write(auth_data)`. There is no response/ACK read
for this write — the client proceeds straight into the frame-read loop, and whether auth actually
succeeded is inferred later from read-loop behavior (§4).

The packet is assembled field-by-field with `struct.pack`, four little-endian `uint32` header
words followed by two fixed-width, NUL-padded ASCII strings:

| Offset | Size (bytes) | Field | Value | Source comment |
|---|---|---|---|---|
| `0x00` | 4 | header word 1 | `0x00000040` (LE `uint32`, `struct.pack("<I", 0x40)`) | `'@'\0\0\0` |
| `0x04` | 4 | header word 2 | `0x00003000` (LE `uint32`, `struct.pack("<I", 0x3000)`) | `\0'0'\0\0` |
| `0x08` | 4 | header word 3 | `0x00000000` | `\0\0\0\0` |
| `0x0C` | 4 | header word 4 | `0x00000000` | `\0\0\0\0` |
| `0x10` | 32 | `username` | ASCII-encoded `username` (default `"bblp"`), one byte per character (`struct.pack("<c", ch.encode('ascii'))` in a loop), then NUL (`0x00`) padded out to exactly 32 bytes total (`struct.pack("<x")` repeated `32 - len(username)` times) |
| `0x30` | 32 | `access_code` | ASCII-encoded `access_code`, same per-character pack + NUL-pad-to-32 pattern as `username` |

**Total packet size: 80 bytes** (16-byte header + 32-byte username field + 32-byte access-code
field), written in a single `sslSock.write()` call.

The header constants are packed as fixed 4-byte little-endian words; the inline source comments
(`'@'\0\0\0`, `\0'0'\0\0`, `\0\0\0\0`, `\0\0\0\0`) describe how those same 4-byte spans read as
mixed ASCII/NUL bytes rather than as the numeric values — i.e. byte `0x00` of the packet is literal
ASCII `'@'` (0x40) followed by three NUL bytes, and byte `0x04` is a NUL followed by ASCII `'0'`
(0x30) followed by two more NULs. Both are just alternate readings of the same fixed constants,
not separate data.

Both the username and access-code fields are built by packing exactly `len(value)` characters and
then padding with exactly `32 - len(value)` NUL bytes; the code does not truncate or bounds-check
`value` first, so a username or access code longer than 32 ASCII characters would overrun its
32-byte field (the padding loop's range becomes empty/negative and is simply skipped) and misalign
every field after it. In practice Bambu access codes are 8 digits and the username is the fixed
`"bblp"`, so this path isn't normally hit, but it is a real latent bug in the packing logic.

## 3. Wire frame format

Each JPEG frame the printer pushes arrives as a fixed **16-byte header**, followed by the raw JPEG
bytes making up the frame's payload.

### 3.1 16-byte frame header

The client distinguishes a header chunk from a payload chunk purely by **length**: any `recv()`
call that returns exactly 16 bytes while no image buffer is currently open is treated as a new
frame header (`elif len(dr) == 16:`).

| Offset | Size | Field | Parsing |
|---|---|---|---|
| `0` | 3 | `payload_size` | Parsed as a little-endian integer via `int.from_bytes(dr[0:3], byteorder='little')` — **only the first 3 bytes of the header are consumed**, not all 4 that would normally make up a `uint32`. This caps the representable payload size at `0xFFFFFF` (16,777,215 bytes, ~16 MiB) and silently ignores whatever byte 3 (`dr[3]`) actually contains. This is a real, callable-out quirk of the implementation — it is not simply reading a `uint32`. |
| `3` | 1 | *(unused)* | Not read by the client at all |
| `4-15` | 12 | *(unused)* | Not read/parsed by the client; no field beyond `payload_size` is extracted from the header |

On receiving a header, the client resets `connect_attempts` to 0, allocates a fresh empty
`bytearray()` for `img`, and stores the parsed `payload_size`.

### 3.2 JPEG payload

Subsequent `recv()` chunks (each up to 4096 bytes, see §4) are appended to `img` as long as an
image buffer is open (`img is not None`) and data was received (`len(dr) > 0`):

- If `len(img)` exceeds `payload_size` at any point, the buffer is discarded (`img = None`) — the
  client resynchronizes by waiting for the next 16-byte header.
- Once `len(img) == payload_size` exactly, the accumulated bytes are validated against two fixed
  JPEG magic-byte markers before being accepted as a frame:

| Check | Expected bytes | Meaning |
|---|---|---|
| First 4 bytes of `img` | `FF D8 FF E0` | JPEG SOI (Start of Image, `FFD8`) immediately followed by an APP0 marker (`FFE0`) — a stricter check than the generic 2-byte `FFD8` SOI alone |
| Last 2 bytes of `img` | `FF D9` | JPEG EOI (End of Image) marker |

If both markers match, `img` is published as `self.last_frame`. If either check fails, the frame
is silently dropped (`pass` — no log message is emitted for a bad frame, unlike other error paths
in this method). Either way, `img` is reset to `None` afterward so the next 16-byte `recv()` starts
a new frame.

## 4. Read loop and error handling

The read loop runs on a non-blocking socket with a 5-second timeout
(`sslSock.setblocking(False)`, `sslSock.settimeout(5.0)`), reading up to `4096` bytes per call —
the source notes this is effectively the maximum chunk size regardless of a larger requested
buffer. Behavior branches on the length of each `recv()` result:

| `recv()` result | Handled as | Behavior |
|---|---|---|
| `ssl.SSLWantReadError` raised | No data ready yet (non-blocking socket) | `time.sleep(1)`, `continue` — retry the read |
| any other `Exception` | Unexpected socket/TLS error | Logs `"Exception. Type: ... Args: ..."`, `time.sleep(1)`, `break` out of the inner read loop (falls through to the outer reconnect loop) |
| `len(dr) == 16` and no image buffer open | New frame header | Parse `payload_size` (§3.1), reset `connect_attempts = 0`, start a new `img` buffer |
| image buffer open and `len(dr) > 0` | Payload continuation | Append to `img`; check completion/markers (§3.2) |
| `len(dr) == 0` | Connection closed with no data | Logs `"Wrong access code or IP"`, `time.sleep(5)`, `break` out of the inner loop (reconnect) |
| any other chunk length (image buffer not open, and not 16 or 0 bytes) | Unexpected/desynchronized data | Logs `"something bad happened"`, `time.sleep(1)`, `break` out of the inner loop (reconnect) |

### Outer reconnect loop

The whole connect → auth → read sequence runs inside `while self.alive:`. Every path out of the
inner read loop (clean break, exception, or the read loop's own `while self.alive` condition going
false) falls into a `finally: time.sleep(5); logger.info("Reconnecting...")`, and the outer loop
immediately opens a fresh `socket.create_connection(...)` and repeats the whole handshake —
including sending a fresh 80-byte auth packet — from scratch. There is no backoff growth or
attempt limit: `connect_attempts` is incremented on each new outer-loop connection but is never
read or compared against any threshold anywhere in the method, so reconnection continues
indefinitely for as long as `self.alive` is `True`.

Socket-level connect errors (`socket.error` raised while wrapping the socket in TLS or during the
initial `getsockopt(SO_ERROR)` check) are caught separately, logged as `"Error in socket: ..."`,
and `continue` immediately back to the top of the outer `while self.alive` loop (skipping the
5-second `finally` sleep on that specific path, since `continue` here is inside the `with
socket.create_connection(...)` block's `try`, not the outer `try/finally`).

## 5. Public surface

| Member | Signature | Behavior |
|---|---|---|
| `PrinterCamera.__init__` | `(hostname, access_code, port=6000, username='bblp')` | Stores connection parameters; does not connect. `self.last_frame = None`, `self.alive = False` initially |
| `start()` | `() -> bool` | If not already running, sets `self.alive = True` and starts `retriever()` on a **daemon** `Thread`; returns `True`. Returns `False` (no-op) if already running |
| `stop()` | `() -> None` | Sets `self.alive = False` and `join()`s the worker thread, then clears the thread reference. The read/reconnect loops check `self.alive` at multiple points, so shutdown is not instantaneous — it can take up to the length of an in-progress 5s sleep/read timeout |
| `get_frame()` | `() -> str` | Base64-encodes `self.last_frame` (`base64.b64encode(...).decode("utf-8")`) and returns it as a `str`. Raises a plain `Exception("No frame available.")` if `self.last_frame` is still `None` (i.e. called before any complete, marker-validated frame has been received) |
| `retriever()` | `() -> None` (thread target) | The full connect/auth/read/reconnect state machine described above; not intended to be called directly — invoked as the `start()`-spawned thread's target |

`last_frame` is a plain instance attribute (a `bytearray`/`bytes` of raw JPEG data once set) with
no locking around reads/writes — `get_frame()` can be called concurrently with the worker thread
overwriting `self.last_frame`, relying on CPython's GIL for basic memory safety rather than an
explicit lock or queue.

## Source

- `references/bambulabs_api/bambulabs_api/camera_client.py`
  - `PrinterCamera.__init__` (lines 17-31)
  - `PrinterCamera.start` / `stop` (lines 33-59)
  - `PrinterCamera.get_frame` (lines 61-65)
  - `PrinterCamera.retriever` — TLS setup, `auth_data` packing (lines 70-89, 96-117), frame-header
    and payload state machine (lines 118-164), outer reconnect loop (lines 96, 166-172)
