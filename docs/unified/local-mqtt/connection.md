# Local MQTT Connection & Auth Handshake

This is the reference for how a client opens, authenticates, and maintains an MQTT session with a
Bambu Lab printer.

Command payloads referenced only in passing here (e.g. `pushall`, `get_version`) are documented
field-by-field in [`commands-print-and-upgrade.md`](commands-print-and-upgrade.md) and
[`commands-ams-system-camera.md`](commands-ams-system-camera.md).

## 1. Connection modes: local LAN vs. cloud broker

A Bambu printer's MQTT surface is reachable two ways. Both use the same topic layout and the same
request/report envelope shape once connected; only the broker address and credentials differ.

| Mode | Broker host | Port | Username | Password |
|---|---|---|---|---|
| **Local LAN** | printer's LAN IP address | 8883 | `"bblp"` (hardcoded literal, identical for every printer) | printer's LAN "Access Code" (8-character code on the printer's touchscreen network settings) |
| **Cloud** | regional cloud broker, e.g. `us.mqtt.bambulab.com`, resolved during the cloud login flow | 8883 | Either the Bambu account's display username, or a `u_{USER_ID}` template combining a literal `u_` prefix with the account's numeric user ID | A bearer-style access token obtained via the Bambu Cloud HTTPS login flow, used verbatim as the MQTT password |

The exact wire-level cloud username format (display username vs. the `u_{USER_ID}` template) isn't
fully settled; see [Caveats](../caveats.md). Cloud auth is out of scope for the rest of this page.

**This page focuses on the local LAN path**, which is documented in the most depth and is what the
rest of this document describes unless stated otherwise.

The numeric user ID used in the cloud username template is not derived from the MQTT handshake
itself — it comes from a separate HTTPS call (`GET /v1/design-user-service/my/preference`) made
beforehand as part of the cloud login flow.

## 2. MQTT client construction

The client connects using **MQTT v3.1.1** (not MQTT 5), with a non-persistent session: the client
does not rely on broker-side session resumption, and instead re-subscribes explicitly on every
reconnect. A fresh random client ID is generated for each new connection attempt rather than kept
stable across reconnects. Paho's own exponential reconnect backoff (1 second, doubling up to a 30
second ceiling) governs retries performed inside the network loop itself, layered underneath the
higher-level reconnect logic described in §8.

## 3. Authentication

Authentication on the local path is plain MQTT username/password — the access code is carried as
the password, **not** used for TLS client-certificate auth:

```python
client.username_pw_set("bblp", password=access_code)
```

- **Username**: the literal hardcoded string `"bblp"`, for every printer regardless of model/serial.
- **Password**: the printer's LAN Access Code, passed through unmodified.

This exact `"bblp"` / access-code pair is the printer's single unified LAN credential — it is also
reused for two other local services:

- **FTP** (implicit FTPS, port 990): login with user `bblp`, password = the access code.
- **Chamber image stream** (port 6000, §11): a custom binary auth header embeds the same username
  and access code as fixed-width, NUL-padded ASCII fields.

## 4. TLS setup and certificate validation

Validate the printer's certificate against Bambu's private CA bundle, and override the TLS SNI to
the printer's device/serial ID (not its IP address) during the handshake — the certificate's CN is
the serial number, not a DNS name, so hostname verification will not succeed without the SNI
override.

### Certificate bundle

The trust store is built from a bundle of model-specific CA/leaf certificates, all loaded into one
combined context:

| Filename | Apparent target (from filename) |
|---|---|
| `bambu.cert` | Generic/legacy Bambu printer certificate (X1/P1/A1-family LAN mode firmware) |
| `bambu_h2c_251122.cert` | H2C-series printers (H2C/H2D/H2D Pro/H2S share the "h2" firmware family) |
| `bambu_p2s_250626.cert` | P2S printer |
| `bambu_x2c_260425.cert` | X2-series (e.g. X2D) printers |

There is no per-model selection logic: every certificate file is loaded into one combined trust
store, and which cert actually validates a given handshake depends purely on which CA issued that
specific printer's certificate, not on a model/device-type branch.

### SNI override

The TLS handshake's SNI (Server Name Indication) must be set to the printer's device/serial ID, not
its IP address, for the certificate's CN (the serial number) to have any chance of matching during
hostname verification. In practice this means overriding the hostname used specifically for the TLS
handshake step (e.g. by subclassing the MQTT client to swap the host used for TLS, or passing a
`servername` option) while still dialing the printer's real IP address for the TCP connection
itself.

### Skipping validation

Skipping certificate validation entirely is possible — treat the transport as encrypted-but-
unauthenticated (`CERT_NONE`, no CA loaded) — but this leaves the connection vulnerable to a MITM
on the local network, since it will complete a TLS handshake with any TLS server on port 8883. A
relaxed middle ground (loading the CA bundle above but skipping hostname/SNI matching) is also
possible, since printers are typically addressed by IP; this validates against the bundled CA/leaf
set but does not confirm you're talking to the specific printer you intended. See
[Caveats](../caveats.md) for known implementation variance in how strictly this is enforced.

## 5. Subscribe / publish topics

A client uses exactly two topics per device, scoped by the printer's serial/device ID:

| Direction | Topic | Purpose |
|---|---|---|
| Subscribe (client ← printer) | `device/{serial}/report` | The printer publishes all telemetry/status/event JSON payloads and command reports here. |
| Publish (client → printer) | `device/{serial}/request` | All commands are published here as JSON. |

```python
def subscribe():
    client.subscribe(f"device/{serial}/report")

def publish(msg):
    client.publish(f"device/{serial}/request", json.dumps(msg))
```

Commands are typically published at MQTT QoS 0 ("fire and forget"). For `print.pause` /
`print.resume` / `print.stop` specifically, QoS 1 is recommended for priority delivery — though
QoS 0 is also known to work reliably for these commands in practice.

## 6. Request/report envelope shape

Every command family (`info`, `print`, `pushing`, `system`, `upgrade`, ...) uses the same general
envelope: an outer object with a single key naming the command family, and an inner object carrying
`sequence_id` + `command` (requests), plus `result`/`reason` and any command-specific fields
(reports):

```json
// Request
{ "{TYPE}": { "sequence_id": "0", "command": "{COMMAND}" } }

// Report
{ "{TYPE}": { "sequence_id": "0", "command": "{COMMAND}", "result": "success", "reason": "" } }
```

| Field | Wire type | Meaning |
|---|---|---|
| `{TYPE}` (outer key) | string (object key) | Command family/namespace, e.g. `info`, `pushing`, `print`, `system`, `upgrade`. |
| `sequence_id` | string | Client-assigned request identifier, echoed back unchanged in the report — see §7. |
| `command` | string | Specific operation within the `{TYPE}` family, e.g. `get_version`, `pushall`. Echoed back unchanged. |
| `result` | string | Report-only. `"success"` is the documented positive case; compare case-insensitively since casing isn't guaranteed. |
| `reason` | string | Report-only, and only for some commands — failure explanation when applicable. |
| *(additional fields)* | varies | A report otherwise echoes the request's parameters plus any command-specific result data. |

### Connect-time full-refresh handshake

On every successful (re)connect, request a full state refresh by publishing two separate messages,
each following the one-key-per-message shape above:

```json
{"info": {"sequence_id": "0", "command": "get_version"}}
{"pushing": {"sequence_id": "0", "command": "pushall"}}
```

This is the safer default because it matches the general envelope shape exactly. A combined
variant — bundling `pushing.pushall`, `info.get_version`, and `upgrade.get_history` into a single
publish with multiple top-level keys, and omitting `sequence_id` altogether — has also been
observed; see [Caveats](../caveats.md) for the tradeoffs.

## 7. `sequence_id` handling

`sequence_id` is a client-assigned identifier used to correlate a report with the request that
triggered it, since the printer echoes back whatever value it was given. Treat it as an opaque
string token, not a parsed integer. As good practice, increment it by 1 for each command sent — this
matters once a client has multiple commands in flight and needs to correlate reports to requests.
That said, the printer does not require unique or incrementing `sequence_id` values to process a
command: a fixed constant value works for a client that never needs to correlate concurrent
in-flight commands.

## 8. Connection thread & reconnect logic

The MQTT network I/O runs on a dedicated background thread, separate from the caller's own thread.
Its loop:

1. Picks the broker host (local IP, or the resolved cloud broker host).
2. Connects with a short keepalive — 5 seconds is used to detect a dead connection quickly; paho
   itself considers the connection dead if no PINGRESP/traffic arrives within that window. (Longer
   keepalives, up to the protocol's usual ~60s default, are also viable if faster dead-connection
   detection isn't a priority.)
3. Runs the blocking MQTT network loop, which also services paho's own internal reconnect-with-
   backoff (1s → 30s ceiling, §2).
4. On a transport-level error (timeout, connection error, or "no route to host" — printer powered
   off/unreachable): logs (throttled), waits 5 seconds (interruptible by an explicit disconnect
   request), disconnects defensively, and retries the whole connect from step 2.
5. Any other unexpected error: logged, retried after a 1-second wait.
6. The thread exits cleanly on an explicit disconnect, or when a stop signal is set.

This gives two layers of reconnect: paho's own internal backoff inside the blocking network loop
(1s→30s), and an outer retry wrapper that restarts the whole connect+loop pair after network-level
exceptions (5s normally, 1s on unexpected errors).

A thinner implementation is also possible: pass-throughs to the underlying MQTT library's own
`connect`/`loop_start`/`loop_forever`/`loop_stop` primitives, relying entirely on the library's
built-in reconnect behavior with no outer supervisory thread. This trades resilience against
transport-level errors for simplicity.

## 9. Connection state and callbacks

### `on_connect`

On a successful CONNACK: mark the connection as live, reset any "first data received" flag, and
publish the connect-time full-refresh handshake (§6, §8).

### `on_disconnect`

- Clean disconnect (`result_code == 0`) → logged at debug level.
- CONNACK "Not authorized" (`result_code == 5`) → logged as an error ("check serial, access code,
  and IP address"), and the client should treat this as non-transient and stop retrying, rather than
  let the reconnect logic keep looping — an authorization failure will not resolve itself by
  retrying.
- Any other non-zero code → logged at debug level, throttled.

A disconnect should also tear down session-scoped state: clear connected/device-confirmed flags,
mark the device offline, stop the watchdog (§11) if running, and stop the chamber-image camera
thread (§11) if running.

### `on_message`

Every payload on `device/{serial}/report` is handled as follows:

1. Ignore messages once the client has already begun shutting down.
2. On the very first message of a session, trigger a one-time settings/state initialization.
3. Parse the payload as JSON (UTF-8 first, with a Latin-1 fallback for payloads that aren't clean
   UTF-8).
4. **Cloud-only session-event branch**: a top-level `event` key (never seen on local LAN) signals
   the printer's own online/offline state via `event.event` being `"client.connected"` /
   `"client.disconnected"` — the LAN path has no equivalent event and instead relies on the
   watchdog (§11) to detect silent disconnects.
5. **Normal telemetry branch**: mark the device online, run the one-time "device confirmed" step
   (starts the watchdog + camera, §11) if this is the first telemetry payload of the session, feed
   the watchdog, then dispatch by top-level key — `print` → full status update, `info` (with
   `command == "get_version"`) → firmware/hardware info update, `system` (with `system.command`) →
   echoes of commands the client itself issued.
6. Exceptions during processing are caught, logged with the raw payload, and swallowed rather than
   propagated.

Merging a report into accumulated local state is a shallow merge at each top-level key's immediate
children:

```python
for k, v in doc.items():
    if k not in data:
        data[k] = {}
    data[k] |= v
```

New/changed second-level keys overwrite old ones, but a delta report that omits a second-level key
does not erase a previously known value for it; nested dict/list values under a given second-level
key are replaced wholesale (not deep-merged) when present. After merging, firmware version can be
re-derived from `info.module[].sw_ver` (module `"ota"`), replacing any placeholder assumed at
construction time.

## 10. Readiness gating: connected vs. ready

Track two distinct connection states, since a live socket doesn't mean any data has arrived yet:

| State | Definition | Meaning |
|---|---|---|
| Connected | Live socket/TLS/MQTT CONNACK | True once the transport-level handshake completes — says nothing about whether any *report* data has arrived. |
| Ready | At least one report merged into local state | True once the client actually has usable data to serve. |

A read-state accessor gated on readiness should, when not yet ready: log a warning/error, and either
raise (strict mode, for callers who need a hard guarantee) or fall through to a default value (lenient
mode, for callers who can tolerate a temporarily-empty read). Because nearly every state getter
routes through this gate, it effectively gates the entire read-state surface (not the command/publish
surface) on at least one report having been received since connecting.

Two tunables commonly used to control readiness on connect:

| Concern | Typical default | Meaning |
|---|---|---|
| Request a full refresh automatically on every successful connect | on | As soon as the connection succeeds, publish the connect-time handshake (§6) immediately, rather than waiting passively for whatever the printer pushes unprompted. |
| Minimum interval between proactive full-refresh requests | 60 seconds | Rate-limits how often the client will proactively re-request a full dump on its own (distinct from the one-time connect-time handshake). |

## 11. Watchdog / keepalive / device-confirmed / camera

### Data-liveness watchdog

Independent of MQTT's own keepalive, track the timestamp of the last received telemetry payload.
This watchdog is started only after the first telemetry payload is received post-connect, and only
if the printer's IP is known.

- Timer: 60 seconds.
- If more than 60 seconds elapse without any payload, fire once (latched, not repeat-firing), mark
  the device offline, and re-publish a lightweight "resume pushing" nudge rather than a full
  `pushall`:
  ```json
  {"pushing": {"sequence_id": "0", "command": "start"}}
  ```
  This does not tear down the MQTT connection itself.
- Reset the fired-state once fresh data arrives again.
- Stop the watchdog whenever the connection is torn down.

### Device-confirmed flow

Runs exactly once per successful connection, on receipt of the first non-event telemetry payload:
starts the watchdog thread (if IP known) and starts the camera thread.

### Chamber image stream (port 6000)

Not MQTT, but bootstrapped by the same connection lifecycle and reusing the same local TLS context
and `"bblp"`/access-code credentials. Used by printers exposing a MJPEG-style chamber camera feed
rather than RTSP (the A1/A1-mini/P1P/P1S/A2L family). Opens a plain TCP socket to
`{printer_ip}:6000`, wraps it in TLS (SNI = the printer's IP here, unlike the serial-based SNI
override recommended for the MQTT connection in §4), writes a fixed 80-byte binary auth header
embedding the `"bblp"` username and access code as NUL-padded ASCII fields, then reads a 16-byte
frame header + JPEG payload per image. A zero-length read means "connection rejected — wrong access
code/IP," triggering reconnect (up to 12 attempts) with backoff.

## 12. Full-state refresh: the `pushall` flow

Bambu printers only push a subset of telemetry incrementally by default (see
[`unsolicited-reports.md`](unsolicited-reports.md) for the push cadence itself); a **full** state
dump is requested explicitly via `pushall`.

```json
{"pushing": {"sequence_id": "0", "command": "pushall"}}
{"info": {"sequence_id": "0", "command": "get_version"}}
{"pushing": {"sequence_id": "0", "command": "start"}}
```

`pushall` asks the printer to emit one complete state object (all fields); `start` asks the
printer's push-status service to (re)start its periodic push loop without necessarily forcing every
field in one shot; `get_version` retrieves firmware/hardware/module version info.

A full refresh should be triggered in at least these situations:

1. **On every successful (re)connect** — publish `get_version` then `pushall` (§6).
2. **On an explicit user-triggered refresh** — publish `get_version` then `pushall` again; useful
   for a manual "force refresh" action or for diagnostics.
3. **On watchdog firing** (§11) — publish the lighter `start` nudge rather than a full `pushall`,
   used when the connection itself is presumed alive but the printer's push behavior looks stuck.

## 13. Disconnect / teardown

Tear down in this order: stop and join (with a timeout, e.g. 5s each) the network thread, the
watchdog thread, and the chamber-image camera thread, then stop the network loop and disconnect the
underlying MQTT client before dropping the reference. An async context-manager `__aexit__`, if
exposed, should simply invoke this same teardown.
