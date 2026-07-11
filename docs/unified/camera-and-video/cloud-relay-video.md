# Cloud-Relayed Video (`bambu:///` URL Scheme)

The local video transports documented in [`camera-protocol.md`](./camera-protocol.md)
(binary JPEG push on port 6000, A1/P1) and [`rtsp-video.md`](./rtsp-video.md)
(RTSPS on port 322, H2/P2S/X1/X2D) only work while the consumer is on the
same LAN as the printer. When off-LAN, Bambu's proprietary network plugin
(`libBambuSource.so`) instead opens one of several cloud-relay transports and
hides the choice behind a single `bambu:///…` URL string. Any client that
wants to consume the video stream without depending on that plugin needs to
recognize the URL shape and implement the matching transport itself. This
content is unique to the OpenBambuAPI reverse-engineering effort — neither of
the other two reference projects documented in this repo implement or
describe a cloud-relay video path.

## URL scheme dispatch table

The plugin's `Bambu_Create` / `Bambu_Open` entry point picks the transport
based on the URL prefix. Observed prefixes:

| Prefix | Transport | Notes |
|---|---|---|
| `bambu:///tutk?uid=<UID>&authkey=<KEY>&passwd=<PW>&region=<R>` | ThroughTek Kalay (TUTK) P2P | Credentials (`uid`, `authkey`, `passwd`) are obtained from the cloud `POST /v1/iot-service/api/user/ttcode` endpoint — see [`../cloud-http/project-and-tasks.md`](../cloud-http/project-and-tasks.md) for that endpoint's request/response shape. The plugin then drives the transport through the standard TUTK/IOTC AVAPI call sequence — see below. |
| `bambu:///agora?app=<APP>&...` | Agora.io P2P | Used for the "go-live"/collaborative-print path. Query parameters carry an app id, a channel, and a per-session token. |
| `bambu:///local/<host>?...` | LAN port-6000 tunnel | Direct TCP connection to port 6000 on the printer's IP — the same transport documented for A1/P1 direct JPEG video in [`camera-protocol.md`](./camera-protocol.md) (on models where port 6000 carries that protocol rather than the file tunnel — see [`file-tunnel.md`](./file-tunnel.md) for the mutual-exclusivity note). |
| `bambu:///rtsps___<rtsps-url>` | LAN RTSPS via live555 | The embedded `<rtsps-url>` is an ordinary RTSPS URL with `://` replaced by `___` so it fits the `bambu:///host` shape. Used for X1 and P2S, pointing at port 322 — see [`rtsp-video.md`](./rtsp-video.md). |
| `bambu:///rtsp___<rtsp-url>` | LAN RTSP (no TLS) via live555 | Same `___` substitution; observed only on a couple of dev/test firmware builds. |

The same URL string is also what a client gets back from the plugin's
`bambu_network_get_camera_url` callback, so a reimplementation of either side
(the callback producer, or a consumer replacing `libBambuSource.so`) only
needs to agree on this prefix list.

### URL fingerprint suffix

When the slicer's `MediaPlayCtrl` hands a `bambu:///…` URL to `Bambu_Create`,
it appends identifying query parameters:

| Parameter | Meaning |
|---|---|
| `device` | Device/printer id |
| `net_ver` | Network plugin version |
| `dev_ver` | Printer firmware version |
| `cli_id` | Slicer's UUID (`app_config` `slicer_uuid`) |
| `cli_ver` | Slicer version, e.g. `02.07.00.55` |

The plugin appears to fingerprint on these fields: captures show `tutk` opens
failing when the `device` or `net_ver` parameter is missing, so a client that
talks to `Bambu_Create` directly (rather than through the slicer GUI) needs to
mirror them. This was verified against `bambu_network_agent/02.07.00.50`;
other plugin builds may be less strict.

## Driving the TUTK/Kalay transport

For the `tutk` prefix, the plugin drives the ThroughTek IOTC/AVAPI library
through a fixed call sequence:

| Step | Call | Purpose |
|---|---|---|
| 1 | `IOTC_Initialize2` | Initialize the IOTC client library |
| 2 | `IOTC_Connect_ByUIDEx` | Establish a P2P session to the device UID |
| 3 | `avClientStartEx` | Start an AV client session over the IOTC channel, using the `authkey`/`passwd` obtained from the cloud `ttcode` endpoint |
| 4 | `avSendIOCtrl(IOTYPE_USER_IPCAM_START)` | Tell the camera-side endpoint to begin streaming |
| 5 | `avRecvFrameData2` | Pull encoded video frames from the session |

The credentials consumed in step 3 are exactly the `uid`/`authkey`/`passwd`
fields obtained from the cloud `ttcode` endpoint referenced in the dispatch
table above; see [`../cloud-http/project-and-tasks.md`](../cloud-http/project-and-tasks.md)
for that endpoint's request/response shape.

## H.264 codec-extradata format (consumer side)

For the `tutk`, `agora`, and `rtsps___` transports, once a stream is opened
the plugin exposes a `StreamInfo.format_buffer` field holding the H.264 codec
extradata — the SPS/PPS parameter-set bytes a decoder needs before it can
decode any frame. Observed in captures from H2S and H2D firmware (not
exhaustively re-checked on other models):

- The buffer holds exactly one SPS NAL unit (NAL type 7) immediately followed by one PPS NAL unit (NAL type 8), with no length prefix or start code separating the two.
- The framing used to delimit the NAL units at the *start* of the buffer varies by capture. Three layouts have been observed:

| Framing | Description |
|---|---|
| Annex-B | `0x00 0x00 0x00 0x01` (or 3-byte) start codes precede each NAL |
| AVCC | Each NAL is prefixed with its own length as a 32-bit big-endian integer |
| Bare | No framing at all — the buffer is just the raw NAL bodies back-to-back |

A robust parser has to try Annex-B start-code detection first, fall back to
reading a big-endian length prefix if no start code is found, and otherwise
treat whatever bytes remain as a single bare NAL — classifying each resulting
NAL by its type byte (masked to the low 5 bits) as SPS (7) or PPS (8), then
feeding both into the SDP `sprop-parameter-sets` field for the RTP/RTSP
decoder setup.

The failure mode that surfaced this requirement: treating the entire
`format_buffer` as a single SPS record and leaving the PPS empty decodes to a
black screen, because the resulting SDP `sprop-parameter-sets` value is
missing the PPS half.

## Source

- `docs/OpenBambuAPI/camera-and-video/cloud-relay-video.md` (in full) — URL
  scheme dispatch table, TUTK/IOTC call sequence, URL fingerprint suffix,
  H.264 codec-extradata format and parsing requirements
- `references/OpenBambuAPI/cloud-video.md` (full, 105 lines) — same content
  at the underlying-reference layer
