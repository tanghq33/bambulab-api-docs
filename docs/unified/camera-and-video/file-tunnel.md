# LAN File Tunnel (TCP Port 6000, JSON-Framed)

Distinct from both the FTPS server on port 990 (see
[`ftp-access.md`](./ftp-access.md)) and the binary JPEG video push protocol
on port 6000 (see [`camera-protocol.md`](./camera-protocol.md)), some models
run a proprietary **JSON-framed** file-transfer protocol layered directly on
TCP port 6000, carrying directory listing, upload, download, and delete
operations against the printer's storage. This content is unique to the
OpenBambuAPI reference — neither `ha-bambulab` nor `bambulabs_api` implement
or document this protocol at all.

> **Port 6000 is shared, not dual-purpose.** This file-tunnel protocol and
> the direct-JPEG video stream documented in
> [`camera-protocol.md`](./camera-protocol.md) are **mutually exclusive on
> the same port, per model**: A1 (and possibly P1) printers serve the
> direct-JPEG video protocol on port 6000; other models that support this
> file tunnel serve *this* JSON-framed protocol on the same port number
> instead. A given printer/firmware never runs both protocols
> simultaneously on port 6000 — which one (if either) is present is
> model-dependent, so simply opening a TCP connection to port 6000 is
> **not** a reliable way to detect which protocol is present. A client must
> know its target model's protocol ahead of time rather than probing.

## Transport

| Parameter | Value |
|---|---|
| Host | `{PRINTER_IP}:6000` |
| TLS | Yes — observed as TLS 1.2 with cipher suite `ECDHE-RSA-AES256-GCM-SHA384` |
| Authentication | Required — a single fixed-size packet sent immediately after the TLS handshake completes |

## Authentication packet

A 64-byte fixed-size packet:

| Offset | Length | Field |
|---|---|---|
| `0x00` | 8 | Literal `bblp\0\0\0\0` |
| `0x08` | 32 | `dev_access_code` — the 8-character LAN access code, zero-padded to fill the field |
| `0x28` | 24 | Reserved (zero) |

On success, the server sends no explicit acknowledgment — it simply begins
accepting framed messages as described below.

Note this is a **different** auth-packet shape from the 80-byte `bblp` +
access-code packet used by the port-6000 direct-JPEG video protocol (see
[`camera-protocol.md`](./camera-protocol.md) §3) — another reason the two
protocols cannot be distinguished by probing alone; a client must send the
correct packet for whichever protocol the target model actually runs.

## Message framing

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

## Commands (`cmdtype` values)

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

## Caveats

- On H2S firmware `01.02.00.00`, sending `LIST_INFO` (`cmdtype 1`) returns
  `{ "cmdtype": 0xFFFFFFFF, "mtype": 0x3001, "result": 2 }` — the opcode
  appears to have been retired on that firmware. Other H2 firmware builds
  were not tested.
- On A1 (and possibly P1) printers, TCP port 6000 instead serves the direct-
  JPEG video stream documented in [`camera-protocol.md`](./camera-protocol.md),
  not this file-tunnel protocol — see the mutual-exclusivity note at the top
  of this document.

## Source

- `docs/OpenBambuAPI/camera-and-video/ftp-and-file-tunnel.md` (file-tunnel
  portion only — port-6000 transport, auth packet, message framing,
  commands, caveats)
- `references/OpenBambuAPI/lan-file-tunnel.md` (full, 73 lines) — port-6000
  file tunnel transport, auth packet, message framing, commands, caveats
