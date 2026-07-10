# FTPS and LAN File Tunnel (Ports 990 and 6000)

Bambu printers expose file access over two unrelated protocols: a standard
FTPS server on port 990, and — on some models — a proprietary framed file
protocol on TCP port 6000. The two are not interchangeable, and the port-6000
protocol is not available on every printer family: A1 and P1 series printers
use that same port number for the direct-JPEG video stream described in
[`rtsp-video.md`](./rtsp-video.md) instead, so simply probing port 6000 is
not a reliable way to detect which protocol (if any) is present.

## FTPS (port 990)

| Parameter | Value |
|---|---|
| URL | `ftps://{DEVICE_IP}:990` |
| TLS | Implicit (TLS established immediately on connect, not via an explicit `AUTH TLS` command) |
| Username | `bblp` |
| Password | `dev_access_code` — the LAN access code, from a `Device` object |

## LAN File Tunnel (TCP 6000)

Distinct from the FTPS server, this protocol carries directory listing,
upload, download, and delete operations against the printer's storage over a
custom framed TCP protocol. It is model-dependent — see the caveats below.

### Transport

| Parameter | Value |
|---|---|
| Host | `{PRINTER_IP}:6000` |
| TLS | Yes — observed as TLS 1.2 with cipher suite `ECDHE-RSA-AES256-GCM-SHA384` |
| Authentication | Required — a single fixed-size packet sent immediately after the TLS handshake completes |

### Authentication packet

A 64-byte fixed-size packet:

| Offset | Length | Field |
|---|---|---|
| `0x00` | 8 | Literal `bblp\0\0\0\0` |
| `0x08` | 32 | `dev_access_code` — the 8-character LAN access code, zero-padded to fill the field |
| `0x28` | 24 | Reserved (zero) |

On success, the server sends no explicit acknowledgment — it simply begins
accepting framed messages as described below.

### Message framing

After authentication, every message consists of a 16-byte header followed by
a JSON body. All multi-byte integers are little-endian.

| Offset | Length | Field | Notes |
|---|---|---|---|
| `0x00` | 4 | `payload_size` | Length of the JSON body, in bytes |
| `0x04` | 4 | `sequence` | Client-chosen request id, echoed back in the reply |
| `0x08` | 4 | `cmdtype` | Command class — see table below |
| `0x0c` | 4 | `mtype` | Message kind: `0x3001` = control, `0x3003` = start-of-data (streaming chunk) |

The JSON body follows the same request/reply envelope shape used elsewhere on
the printer:

```json
// request
{ "cmdtype": <int>, "sequence": <int>, "req": { ... } }

// reply
{ "cmdtype": <int>, "sequence": <int>, "result": <int>, "reply": { ... } }
```

A `result` of `0` indicates success; any other value is command-specific.

### Commands (`cmdtype` values)

| `cmdtype` | Name | Direction | Notes |
|---|---|---|---|
| `1` | `LIST_INFO` | req/reply | Directory listing |
| `2` | `SUB_FILE` | req/reply | Subscribe to file-change notifications |
| `3` | `FILE_DEL` | req/reply | Delete a file |
| `4` | `FILE_DOWNLOAD` | streaming | Reply is followed by additional `mtype 0x3003` frames carrying file chunks |
| `5` | `FILE_UPLOAD` | streaming | Same chunked shape as download, in reverse |
| `7` | `REQUEST_MEDIA_ABILITY` | req/reply | Probe for which media features the printer supports |

These command names line up with the symbols in Bambu's own open-source
`bambu_net_oss` reference implementation (`LocalControlTunnel.cpp`).

### Caveats

- On H2S firmware `01.02.00.00`, sending `LIST_INFO` (`cmdtype 1`) returns `{ "cmdtype": 0xFFFFFFFF, "mtype": 0x3001, "result": 2 }` — the opcode appears to have been retired on that firmware. Other H2 firmware builds were not tested.
- On A1 (and possibly P1) printers, TCP port 6000 instead serves the direct-JPEG video stream documented in [`rtsp-video.md`](./rtsp-video.md), not this file-tunnel protocol — which port 6000 protocol is present is model-dependent, so opening the port is not a reliable feature-detection signal.

## Source

- `references/OpenBambuAPI/ftp.md` (full, 9 lines) — FTPS connection parameters
- `references/OpenBambuAPI/lan-file-tunnel.md` (full, 73 lines) — port-6000 file tunnel transport, auth packet, message framing, commands, caveats
