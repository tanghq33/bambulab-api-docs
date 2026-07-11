# RTSP(S) Video Stream (X1/P2S/H2-series, Port 322)

H2-series, P2S, and X1-family printers (`H2C`, `H2D`, `H2DPRO`, `H2S`, `P2S`,
`X1`, `X1C`, `X1E`, `X2D`) run a standard RTSP server wrapped in TLS
("RTSPS") on **TCP port 322**, rather than the proprietary JPEG-push
protocol A1/P1-series printers use on port 6000 (documented in
[`camera-protocol.md`](./camera-protocol.md)). Both video transports
require the same `bblp` / LAN-access-code credential pair used elsewhere on
the printer (MQTT, FTP). For off-LAN consumption when this LAN-only stream
isn't reachable, see [`cloud-relay-video.md`](./cloud-relay-video.md).

## 1. Connection parameters

| Parameter | Value |
|---|---|
| URL | `rtsps://{PRINTER_IP}:322/streaming/live/1` |
| Transport | RTSP over TLS ("RTSPS") |
| TLS | Yes |
| Authentication | Required |
| Username | `bblp` |
| Password | LAN access code |

A consumer typically hands the URL off to an existing RTSP/TLS media stack
(e.g. `ffmpeg` or GStreamer) rather than implementing the RTSP session
protocol from scratch.

## 2. Where the URL comes from

The printer includes its RTSP URL in the `print.ipcam` object of its regular
MQTT telemetry payload:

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

- Scheme is **`rtsps://`** (RTSP-over-TLS), not plain `rtsp://`.
- No port is present in the URL as reported by the printer in observed
  fixtures — a consumer must supply the default port itself (see §3).
- A value of the literal string `"disable"` for `rtsp_url` means live view is
  currently turned off on the printer (e.g. the user disabled it, or a print
  isn't running and the camera is powered down). A client observing this
  should not attempt to open the stream and should treat it as "live view
  disabled" rather than a connection failure.

## 3. URL rewriting / defaults at the consumer layer

Because the printer's own `rtsp_url` value carries no credentials, and
sometimes an incorrect/unreachable host, a consumer is expected to rewrite
the printer-reported URL before opening it — this happens in the consumer's
own code that drives the RTSP client, not at the MQTT parsing layer:

```python
parsed_url = urlparse(rtsp_url_from_mqtt)
split_host = parsed_url.netloc.split(':')
port = "322" if (len(split_host) == 1) else split_host[1]
url = f"{parsed_url.scheme}://bblp:{access_code}@{host}:{port}{parsed_url.path}"
```

| Component | Rule |
|---|---|
| Scheme | Preserved from the printer's reported URL (`rtsps`) |
| Userinfo | `bblp:{access_code}` — hardcoded username `bblp` plus the LAN access code, injected as URL userinfo even though the printer's own `rtsp_url` value carries no credentials |
| Host | Overridden with the configured/known printer host rather than trusting the host embedded in the printer's own `rtsp_url` — printers have been observed reporting an incorrect IP in this field. If no separately-known host is available (e.g. a cloud-only configuration with no local IP), falling back to the host/port exactly as embedded in the printer-reported `rtsp_url` is the documented fallback. |
| Port | Taken from the parsed URL's `netloc` if present, otherwise defaults to **`322`** |
| Path | Preserved verbatim from the printer's URL (observed as `/streaming/live/1`) |

So the effective, fully-resolved stream URL pattern in practice is:

```
rtsps://bblp:<access_code>@<printer_ip>:322/streaming/live/1
```

The access code should be redacted before any such URL is written to logs.

### Fallback still image

A consumer that needs a still-image representation of the camera (e.g. for a
thumbnail before the live stream has connected) cannot grab a still frame
from the RTSP stream itself without a full media pipeline; a client can
synthesize a placeholder image locally whenever a live frame isn't otherwise
available. This is purely a client-side UI fallback, not part of the
printer-side protocol.

## 4. H2S/H2D: same endpoint, off by default

H2S and H2D printers serve the identical
`rtsps://{PRINTER_IP}:322/streaming/live/1` feed, but on the firmware builds
observed (H2S `01.02.00.00`, H2D `01.02.00.00`) the LAN RTSPS server ships
**disabled**:

| Aspect | Behavior when disabled | Behavior once enabled |
|---|---|---|
| TCP port 322 | Connection is closed immediately on connect | Accepts connections |
| MQTT `print.ipcam.rtsp_url` | Literal string `"disable"` | `"rtsps://{PRINTER_IP}:322/streaming/live/1"` |
| Credentials | N/A | Same `bblp` + access-code as other RTSPS-capable models |

To enable it, on the printer's touchscreen: Settings → General → the
liveview toggle (label varies by firmware track — seen as "LAN Mode
Liveview", "LAN Only Liveview", or "Local RTSP Stream") must be switched on.

If the toggle is left off, the direct `rtsps://` URL stays gated, but the
printer remains reachable through the cloud-relay transports (TUTK / Agora
P2P) — see [`cloud-relay-video.md`](./cloud-relay-video.md) — since the
official slicer's media-playback path falls through to those automatically.

### Model comparison

| Model family | RTSPS at `:322` | Default state | Enable action needed |
|---|---|---|---|
| X1 series, P2S | Yes | On | None observed |
| H2S, H2D (fw `01.02.00.00`) | Yes (same URL) | Off | Manual touchscreen toggle |
| H2C, H2DPRO, X2D | Yes | Not separately verified | Not separately verified |

## 5. Model-to-protocol mapping

Every printer model falls into exactly one of the two video-transport sets —
RTSP and the port-6000 binary image protocol are never both active for the
same device:

| Transport | Port / protocol | Printer models |
|---|---|---|
| RTSPS | `rtsps://` port 322 | H2 family (`H2C`, `H2D`, `H2DPRO`, `H2S`), `P2S`, X1 family (`X1`, `X1C`, `X1E`), `X2D` |
| Binary JPEG push | TCP port 6000 (see [`camera-protocol.md`](./camera-protocol.md)) | `A1`, `A1MINI`, `A2L`, `P1P`, `P1S` |

This split also governs an unrelated feature, early-FTP model-file
availability — the same product generations that use the binary
chamber-image protocol also expose earlier/more predictable FTP availability
of the sliced model file; see [`ftp-access.md`](./ftp-access.md).
