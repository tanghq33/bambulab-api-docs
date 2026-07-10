# MQTT Connection & Request/Report Envelope

Bambu Lab printers expose almost their entire runtime state and command surface over MQTT. Every
payload in both directions is JSON. There are two brokers a client can connect to — Bambu's cloud
broker (proxying commands to the printer over the internet) and the printer's own local broker
(direct LAN connection, no cloud round-trip) — and both use the same topic layout and the same
request/report envelope shape once connected.

## Cloud MQTT broker

| Aspect | Value |
|---|---|
| URL | `mqtt://us.mqtt.bambulab.com:8883` |
| TLS | Required |
| Authentication | Required |
| Username | `u_{USER_ID}` — the numeric Bambu account user ID, substituted into this fixed template |
| Password | The user's Bambu Cloud access token, used verbatim (no prefix/suffix added) |

The user ID portion of the username is not derived from the MQTT handshake itself — it comes from a
separate HTTPS call to Bambu's cloud API (`GET /v1/design-user-service/my/preference`), which returns
the account's user ID as part of its response. The access token used as the password is likewise
obtained beforehand, via the cloud login flow, not through MQTT.

## Local MQTT broker

| Aspect | Value |
|---|---|
| URL | `mqtt://{PRINTER_IP}:8883` |
| TLS | Required |
| Authentication | Required |
| Username | `bblp` (fixed literal string, identical for every printer) |
| Password | The printer's LAN "Access Code" (labeled `dev_access_code` on the `Device` object), found on the printer's touchscreen network settings |

Unlike the cloud broker, the local broker's credentials require no prior API call — the access code
is read directly off the printer. The broker also accepts wildcard (`#`) topic subscriptions.

TLS on the local broker uses a certificate that isn't in the system trust store, so a client must
load Bambu's own CA bundle to validate it; see `tls.md` in the vendored reference tree for certificate
details. Both of the small example clients bundled with this reference project
(`examples/mqtt.py`, `examples/mqtt.js`) confirm the auth mechanics above end-to-end, and additionally
show that connecting to the printer's own LAN certificate requires overriding **SNI** (Server Name
Indication) to the printer's device/serial ID rather than its IP address — the Python example does
this by subclassing paho's `Client` to swap `self._host` during the TLS handshake, and the JS example
passes `servername: deviceID` directly into the `mqtt.connect()` options. Neither is present in the
protocol description itself; both are practical details a real client needs to get the TLS handshake
to succeed against the printer's certificate.

## Topics

Once connected (to either broker), a client uses exactly two topics per device, both scoped by the
printer's device/serial ID:

| Topic | Direction | Purpose |
|---|---|---|
| `device/{DEVICE_ID}/report` | printer → client | Every payload the printer emits: status pushes, and responses/reports for commands the client issued. A client subscribes here to receive anything at all. |
| `device/{DEVICE_ID}/request` | client → printer | Every command a client sends. A client publishes JSON payloads here to control the printer or ask it for information. |

## Request / report envelope

Every command and every corresponding response is wrapped in the same two-level JSON shape: an outer
object with a single key naming the command *family* (`{TYPE}`, e.g. `info`, `print`, `pushing`,
`system`, `upgrade`), and an inner object carrying the actual fields.

**Request (client → printer, on `.../request`):**

```json
{
    "{TYPE}": {
        "sequence_id": "0",
        "command": "{COMMAND}"
    }
}
```

**Report (printer → client, on `.../report`):**

```json
{
    "{TYPE}": {
        "sequence_id": "0",
        "command": "{COMMAND}",
        "result": "success",
        "reason": ""
    }
}
```

| Field | Wire type | Meaning |
|---|---|---|
| `{TYPE}` (outer key) | string (object key) | Names the command family/namespace, e.g. `info`, `pushing`, `print`, `system`, `upgrade`. Determines which inner fields are meaningful. |
| `sequence_id` | string | A client-assigned request identifier. The client is expected to increment it by 1 for each command it sends; the printer's report echoes back the exact same `sequence_id` it was given, letting a client correlate a report with the request that triggered it. |
| `command` | string | Names the specific operation within the `{TYPE}` family, e.g. `get_version`, `pushall`. Echoed back unchanged in the report. |
| `result` | string | Present only on reports. Indicates whether the command succeeded — the value `"success"` is the documented positive case; comparisons should be done case-insensitively, since the source notes the printer's casing isn't guaranteed. |
| `reason` | string | Present only on reports, and only for some commands — carries a failure explanation when applicable. Absent entirely for commands that don't populate it. |
| `...` (additional fields) | varies | A report otherwise echoes back all the parameters that were present in the original request, alongside any parameters/results specific to that command. |

Note that `sequence_id` appears as a JSON string (`"0"`, `"2021"`) in every example in the source,
not a numeric literal — clients should treat it as an opaque string token for comparison purposes
rather than parsing it as an integer, even though it represents a monotonically increasing counter.

## Worked example: `info.get_version`

The simplest command in the protocol: it asks the printer to report its firmware/hardware module
inventory, with no arguments beyond the envelope itself.

**Request**

| Field | Value |
|---|---|
| Outer key | `info` |
| `sequence_id` | `"0"` |
| `command` | `"get_version"` |

```json
{
    "info": {
        "sequence_id": "0",
        "command": "get_version"
    }
}
```

**Report**

The report's `info` object carries `command`, `sequence_id` (echoed), and a `module` array — one
entry per firmware-flashable component/board inside the printer (and, when present, its attachments
such as an AMS unit).

| Field | Wire type | Meaning |
|---|---|---|
| `command` | string | Echoed back as `"get_version"`. |
| `sequence_id` | string | Echoed back from the request. |
| `module` | array of objects | One entry per hardware/firmware module the printer knows about. See table below for the shape of each entry. |

**`module[]` entry fields**

| Field | Wire type | Meaning | Example |
|---|---|---|---|
| `name` | string | Identifies which physical module/board this entry describes, e.g. `"ota"` (the OTA/update subsystem itself), `"rv1126"` (the printer's vision/AI SoC), `"th"` (a temperature/humidity-adjacent board), `"mc"` (main control board), `"xm"` (an auxiliary module, unpopulated on many printers). Attached accessories such as an AMS unit report under prefixed names (e.g. `"ams/0"`) not shown in this particular example payload. | `"mc"` |
| `hw_ver` | string | Hardware revision code for this module. Empty string for modules that don't carry a distinct hardware version (e.g. the pure-software `"ota"` entry). | `"MC07"` |
| `sn` | string | Serial number of this specific module/board. Empty for modules with no independent serial (e.g. `"ota"`, `"xm"` in this example). Redacted in the source example but present as a real value on actual hardware. | (redacted in source) |
| `sw_ver` | string | Firmware/software version string for this module. Some modules report a single dotted version; the main control board (`"mc"`) in the source example reports two versions separated by `/`, suggesting a dual-bank (A/B) firmware slot scheme. | `"00.00.10.48/00.00.10.48"` |

## Source

- `references/OpenBambuAPI/mqtt.md` lines 1-135 (Basics, Topics, Requests and reports overview,
  `info.get_version`)
- `references/OpenBambuAPI/examples/mqtt.py` (full file, 98 lines) — local/cloud connection setup,
  TLS context and SNI override, auth call shape
- `references/OpenBambuAPI/examples/mqtt.js` (full file, 68 lines) — same, via the `mqtt` npm package
