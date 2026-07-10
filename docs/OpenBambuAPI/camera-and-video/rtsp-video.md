# Local Video: RTSP (X1/P2S/H2) and Direct JPEG (A1/P1)

Bambu printers expose live video locally over one of two completely different
transports, chosen by product family. X1-derived and H2-series printers run a
standard RTSP server wrapped in TLS ("RTSPS"). A1 and P1 series printers
instead push raw JPEG frames over a small proprietary framing protocol on a
plain TCP socket. Both require the same `bblp` / LAN-access-code credential
pair used elsewhere on the printer (MQTT, FTP). For consumption over the
internet (off-LAN) when neither of these is reachable, see
[`cloud-relay-video.md`](./cloud-relay-video.md).

## X1 and P2S: RTSP(S) Server (port 322)

| Parameter | Value |
|---|---|
| URL | `rtsps://{PRINTER_IP}:322/streaming/live/1` |
| Transport | RTSP over TLS ("RTSPS") |
| TLS | Yes — see [`tls.md`](../../../references/OpenBambuAPI/tls.md) for CA/SNI details |
| Authentication | Required |
| Username | `bblp` |
| Password | `dev_access_code` — the LAN access code, from a `Device` object |

## H2 Series (H2S, H2D): Same Endpoint, Off by Default

H2S and H2D printers serve the identical `rtsps://{PRINTER_IP}:322/streaming/live/1`
feed, but on the firmware builds observed (H2S `01.02.00.00`, H2D `01.02.00.00`)
the LAN RTSPS server ships disabled:

| Aspect | Behavior when disabled | Behavior once enabled |
|---|---|---|
| TCP port 322 | Connection is closed immediately on connect | Accepts connections |
| MQTT `push_status` field `ipcam.rtsp_url` | Literal string `"disable"` | `"rtsps://{PRINTER_IP}:322/streaming/live/1"` |
| Credentials | N/A | Same `bblp` + `dev_access_code` as X1/P2S |

To enable it, on the printer's touchscreen: Settings → General → the liveview
toggle (label varies by firmware track — seen as "LAN Mode Liveview", "LAN
Only Liveview", or "Local RTSP Stream") must be switched on.

If the toggle is left off, the direct `rtsps://` URL stays gated, but the
printer remains reachable through the cloud-relay transports (TUTK / Agora
P2P) — see [`cloud-relay-video.md`](./cloud-relay-video.md) — since the
slicer's media-playback path falls through to those automatically.

### Model comparison

| Model family | RTSPS at `:322` | Default state | Enable action needed |
|---|---|---|---|
| X1 series, P2S | Yes | On | None observed |
| H2S, H2D (fw `01.02.00.00`) | Yes (same URL) | Off | Manual touchscreen toggle |

## A1 and P1 Series: Direct JPEG-over-TCP (port 6000)

A1 and P1 series printers run a bespoke TCP server that pushes a continuous
sequence of 1280x720 JPEG images rather than serving standard RTSP. All
multi-byte integers in this protocol are little-endian.

| Parameter | Value |
|---|---|
| Host | `{PRINTER_IP}:6000` |
| TLS | Yes — see [`tls.md`](../../../references/OpenBambuAPI/tls.md) |
| Authentication | Required |
| Username | `bblp` |
| Password | `dev_access_code` — the LAN access code, from a `Device` object |

Note: TCP port 6000 is overloaded across printer families — on other models
(not A1/P1) it instead carries a file-transfer tunnel protocol with its own,
unrelated framing. See [`ftp-and-file-tunnel.md`](./ftp-and-file-tunnel.md).

### Authentication packet

Sent by the client immediately after the TLS handshake, before reading anything back:

| Offset | Size | Field |
|---|---|---|
| 0 | 4 bytes | Inlined payload size (`0x40`) |
| 4 | 4 bytes | Type (`0x3000`) |
| 8 | 4 bytes | Flags (`0`) |
| 12 | 4 bytes | Reserved (`0`) |
| 16 | 32 bytes | Username, ASCII, right-padded with null bytes |
| 48 | 32 bytes | Password, ASCII, right-padded with null bytes |

Total size: 80 bytes.

### Per-frame header

The server sends this 16-byte header immediately before each JPEG frame:

| Offset | Size | Field |
|---|---|---|
| 0 | 4 bytes | Payload size (size of the JPEG data that follows) |
| 4 | 4 bytes | itrack (`0`) |
| 8 | 4 bytes | Flags (`1`) |
| 12 | 4 bytes | Reserved (`0`) |

### Image payload

- After the header, the server sends exactly `payload size` bytes of JPEG image data.
- Data may arrive split across multiple reads (observed chunk sizes up to 4096 bytes); a client must concatenate chunks until the declared payload size is reached.
- Frame integrity can be sanity-checked against the standard JPEG magic bytes:

| Marker | Bytes | Position |
|---|---|---|
| Start of Image (SOI) | `FF D8` | Start of payload |
| End of Image (EOI) | `FF D9` | End of payload |

## Source

- `references/OpenBambuAPI/video.md` (full, 84 lines) — X1/P2S RTSPS connection details, H2-series off-by-default behavior and enable procedure, A1/P1 direct-JPEG protocol (auth packet, frame header, image reassembly)
