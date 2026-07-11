# Local MQTT Connection & Auth Handshake

This is the unified reference for how a client opens, authenticates, and maintains an MQTT session
with a Bambu Lab printer. It merges three independently reverse-engineered clients:

- **`pybambu`** (embedded in the `ha-bambulab` Home Assistant integration) — the deepest coverage of
  the actual connection *lifecycle*: reconnect state machine, paho backoff tuning, keepalive/watchdog
  timers, TLS cert bundling, and the full set of MQTT callbacks. Used as the structural base for this
  page.
- **`bambulabs_api`** (standalone PyPI client) — contributes a client-side connection-*readiness*
  pattern (`pushall_timeout` / `pushall_on_connect` / the `__ready` gate) that has no equivalent in
  `pybambu`, plus a contrasting (fully insecure) TLS choice.
- **`OpenBambuAPI`** (protocol-description reference, not a runnable client) — contributes the
  **cloud broker** connection details (absent from the other two, which are LAN-only in the parts we
  read), the general request/report envelope shape, and the **SNI-override** requirement needed to
  make TLS validation actually succeed against the printer's certificate.

Three of the fields below are **contested** across sources rather than settled fact — each is flagged
inline and written up in full in [`../known-discrepancies.md`](../known-discrepancies.md): TLS
certificate validation strategy (#2), `sequence_id` handling (#4), and the shape of the connect-time
full-refresh handshake (#5). Command payloads referenced only in passing here (e.g. `pushall`,
`get_version`) are documented field-by-field in
[`commands-print-and-upgrade.md`](commands-print-and-upgrade.md) and
[`commands-ams-system-camera.md`](commands-ams-system-camera.md).

## 1. Connection modes: local LAN vs. cloud broker

A Bambu printer's MQTT surface is reachable two ways. Both use the same topic layout and the same
request/report envelope shape once connected; only the broker address and credentials differ.

| Mode | Broker host | Port | Username | Password |
|---|---|---|---|---|
| **Local LAN** | printer's LAN IP (`config['host']` in `pybambu`; `hostname` constructor arg in `bambulabs_api`) | 8883 | `"bblp"` (hardcoded literal, identical for every printer) | printer's LAN "Access Code" (8-character code on the printer's touchscreen network settings) |
| **Cloud** | `us.mqtt.bambulab.com` (per OpenBambuAPI's worked example — `pybambu` instead resolves this dynamically as `self.bambu_cloud.cloud_mqtt_host`) | 8883 | `pybambu`: the Bambu account username (`config['username']`). OpenBambuAPI instead documents the literal template `u_{USER_ID}` (numeric Bambu account user ID) | `pybambu`: a bearer-style `auth_token` obtained via `BambuCloud`'s HTTPS login flow. OpenBambuAPI: "the user's Bambu Cloud access token, used verbatim" — same underlying credential, described identically as an out-of-band HTTPS login artifact, not something derived from the MQTT handshake itself |

The cloud username discrepancy above (`config['username']` vs. `u_{USER_ID}`) is not one of the
cross-repo conflicts logged in `known-discrepancies.md` — it plausibly just reflects `pybambu`
storing the *display* username while the wire-level MQTT username is actually the `u_{USER_ID}`
template; neither source's docs settle it definitively, and cloud auth is out of scope for the rest
of this page.

**This page focuses on the local LAN path** — that is what all three references document in the most
depth, and what the rest of this document describes unless stated otherwise.

The user ID used in the cloud username template is not derived from the MQTT handshake — OpenBambuAPI
notes it comes from a separate HTTPS call (`GET /v1/design-user-service/my/preference`) made
beforehand as part of the cloud login flow.

## 2. MQTT client construction

Both real clients pin the protocol to **MQTT v3.1.1** (`mqtt.MQTTv311`), not MQTT 5, but differ in
paho API version and session semantics:

| Aspect | `pybambu` (`BambuClient.connect()`) | `bambulabs_api` (`PrinterMQTTClient.__init__`) |
|---|---|---|
| Constructor | `mqtt.Client(client_id=f"ha-bambulab-{uuid.uuid4()}", protocol=mqtt.MQTTv311, clean_session=True)` | `mqtt.Client(CallbackAPIVersion.VERSION2, protocol=mqtt.MQTTv311)` |
| Callback API version | Legacy (implicit v1-style callback signatures) | Explicit **`CallbackAPIVersion.VERSION2`** — the newer 5-argument callback signatures (`flags`/`disconnect_flags` + `properties` objects) |
| Client ID | Fresh random UUID **every** call to `connect()` — not stable across HA restarts or reconnect cycles that re-invoke `connect()` (fixed only for the lifetime of one `mqtt.Client` object) | Not explicitly set in the excerpted constructor; paho's default random-ID behavior applies |
| `clean_session` | `True` — no persistent broker-side session; client re-subscribes explicitly on every reconnect rather than relying on session resumption | Not set explicitly (paho v2 default) |
| Logger | `self.client.enable_logger()` routes paho's internal debug logging into the integration's logger | Not documented |
| Reconnect backoff | `self.client.reconnect_delay_set(min_delay=1, max_delay=30)` — paho's own exponential backoff, 1s doubling to a 30s ceiling, for reconnects paho itself performs inside `loop_forever()` | Not customized — relies on paho's defaults (see §9) |

`pybambu` also builds a second, simplified `mqtt.Client()` (no explicit client_id/protocol/
clean_session — paho defaults apply) inside `try_connection()`, used only for the HA config flow's
one-shot "test this connection works" validation step; it is not the client used for the long-lived
session.

### Mock mode (`pybambu` only)

If the configured serial starts with `MOCK-`, `pybambu` substitutes a `MockMQTTClient` (from
`pybambu/tests.py`) for the real paho client, and force-disables both FTP and camera support. This is
a synthetic/demo path with no real network connection, not documented further here.

## 3. Authentication

Both real clients authenticate the same way on the local path — plain MQTT username/password, with
the access code carried as the password, **not** used for TLS client-certificate auth:

```python
# pybambu (applied inside connect(), alongside setup_tls())
self.client.username_pw_set("bblp", password=self._access_code)

# bambulabs_api (applied inside __init__, immediately after client construction)
self._client.username_pw_set(username, access)   # username defaults to "bblp"
```

- **Username**: the literal hardcoded string `"bblp"` in both clients, for every printer regardless of
  model/serial.
- **Password**: the printer's LAN Access Code, passed through unmodified — `config.get('access_code',
  '')` in `pybambu`, the `access` constructor argument in `bambulabs_api`.

`pybambu` additionally reuses this exact `"bblp"` / access-code pair for two other local services,
confirming it is the printer's single unified LAN credential rather than something MQTT-specific:

- **FTP** (implicit FTPS, port 990): `ftp.login(user='bblp', passwd=self._access_code)`.
- **Chamber image stream** (port 6000, §10): a custom binary auth header embeds the same username and
  access code as fixed-width, NUL-padded ASCII fields.

## 4. TLS setup and certificate validation

`pybambu` and `bambulabs_api` make **opposite engineering choices** here, and OpenBambuAPI recommends
a third approach neither shipped client actually implements. This is cross-repo conflict **#2** in
[`../known-discrepancies.md`](../known-discrepancies.md#2-tls-certificate-validation-strategy-for-the-local-lan-broker)
— read that entry for the full assessment; the summary:

| Source | Approach | Validates the printer's identity? |
|---|---|---|
| `pybambu` | Loads a bundle of model-specific `.cert` files shipped in `pybambu/certs/*.cert` into one combined trust store; relaxes strict X.509 checks (`verify_flags &= ~ssl.VERIFY_X509_STRICT`) and disables hostname checking (`check_hostname = False`). Opt-in fully-insecure fallback also exists (see below). | Partially — validates against a bundled CA/leaf set, but skips hostname/SNI matching (worked around because it addresses printers by IP). |
| `bambulabs_api` | `tls_set(tls_version=ssl.PROTOCOL_TLS, cert_reqs=ssl.CERT_NONE)` + `tls_insecure_set(True)`. No CA file is supplied at all. | **No.** Encrypted transport only — will complete a TLS handshake with any TLS server on port 8883, including a MITM. |
| OpenBambuAPI | Recommends loading Bambu's own CA bundle (`examples/ca_cert.pem` in the reference tree) **and** overriding SNI to the printer's device/serial ID (not its IP) during the handshake, since the certificate's CN is the serial number, not a DNS name. | Yes, if implemented as recommended — this is presented as the "correct" approach, not something either shipped client actually does in full. |

### `pybambu`'s bundled certificate store

```python
@functools.lru_cache(maxsize=1)
def create_local_ssl_context():
    context = ssl.create_default_context()
    for filename in os.listdir(certs_dir):
        if filename.endswith(".cert"):
            context.load_verify_locations(cafile=os.path.join(certs_dir, filename))
    context.verify_flags &= ~ssl.VERIFY_X509_STRICT
    context.check_hostname = False
    return context
```

Certificate files present in `pybambu/certs/`:

| Filename | Apparent target (from filename) |
|---|---|
| `bambu.cert` | Generic/legacy Bambu printer certificate (X1/P1/A1-family LAN mode firmware) |
| `bambu_h2c_251122.cert` | H2C-series printers (H2C/H2D/H2D Pro/H2S share the "h2" firmware family) |
| `bambu_p2s_250626.cert` | P2S printer |
| `bambu_x2c_260425.cert` | X2-series (e.g. X2D) printers |

**There is no per-model selection logic** — despite the filenames implying model-specific certs, the
code iterates every `*.cert` file and loads all of them into one combined trust store; which cert
actually validates a given handshake depends purely on which CA issued that specific printer's
certificate, not on a `device_type`/model branch.

`pybambu` also exposes an explicit opt-in fully-insecure fallback, `create_insecure_ssl_context()`
(bare `ssl.SSLContext(ssl.PROTOCOL_TLS)` with `check_hostname = False`, `verify_mode = ssl.CERT_NONE`,
plus `tls_insecure_set(True)` on the paho client), selected via the `disable_ssl_verify` config option
— for printers whose LAN cert isn't recognized by the bundled trust store. When enabled, `pybambu`'s
posture converges with `bambulabs_api`'s default (no validation at all).

### SNI-override requirement (OpenBambuAPI)

OpenBambuAPI's example clients (`examples/mqtt.py`, `examples/mqtt.js`) demonstrate a detail absent
from the protocol description itself but necessary in practice: **the TLS handshake's SNI (Server
Name Indication) must be set to the printer's device/serial ID, not its IP address**, for the
certificate's CN (which is the serial number) to have any chance of matching during hostname
verification. The Python example does this by subclassing paho's `Client` and swapping `self._host`
specifically during the TLS handshake step; the JS example passes `servername: deviceID` directly into
`mqtt.connect()`'s options.

Neither `pybambu` nor `bambulabs_api` performs this SNI override — `pybambu` sidesteps the problem by
disabling hostname checking outright (`check_hostname = False`), and `bambulabs_api` sidesteps it by
disabling certificate validation entirely. OpenBambuAPI's recipe is the only one of the three that
pairs CA validation *with* the SNI fix needed to make that validation actually succeed; see
`known-discrepancies.md` conflict #2 for the full discussion of which approach to prefer when writing
a new client.

## 5. Subscribe / publish topics

Identical across all three sources — a client uses exactly two topics per device, scoped by the
printer's serial/device ID:

| Direction | Topic | Purpose |
|---|---|---|
| Subscribe (client ← printer) | `device/{serial}/report` | The printer publishes all telemetry/status/event JSON payloads and command reports here. |
| Publish (client → printer) | `device/{serial}/request` | All commands are published here as JSON. |

```python
# pybambu
def subscribe(self):
    self.client.subscribe(f"device/{self._serial}/report")

def publish(self, msg):
    result = self.client.publish(f"device/{self._serial}/request", json.dumps(msg))
```

Neither `pybambu`'s `subscribe()`/`publish()` nor `bambulabs_api`'s equivalents pass an explicit `qos`
argument, so both default to paho's QoS 0 ("fire and forget"). OpenBambuAPI documents QoS 1 for a
few specific commands as a recommended-but-unverified robustness practice — see
[`../known-discrepancies.md`](../known-discrepancies.md#3-mqtt-qos-level-for-commands) (conflict #3,
not core to the connection handshake itself but relevant background for anything published on the
request topic).

`pybambu`'s `publish()` returns `True`/`False` based on paho's `MQTTMessageInfo.rc` (0 =
`MQTT_ERR_SUCCESS`) and logs success/failure, but does not block for delivery confirmation.

## 6. Request/report envelope shape

OpenBambuAPI documents the *general* envelope shape used for every command family (`info`, `print`,
`pushing`, `system`, `upgrade`, ...): an outer object with a single key naming the command family, and
an inner object carrying `sequence_id` + `command` (requests), plus `result`/`reason` and any
command-specific fields (reports):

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

**This one-key-per-message shape is not what every client actually sends at connect time.** The
concrete connect-time full-refresh handshake differs between `pybambu` and `bambulabs_api` — this is
cross-repo conflict **#5** in
[`../known-discrepancies.md`](../known-discrepancies.md#5-connect-time-full-refresh-handshake-shape):

- **`pybambu` sends two separate publishes**, each following the one-key-per-message shape above,
  from `subscribe_and_request_info()` (called on every successful `on_connect`):

  ```python
  PUSH_ALL = {"pushing": {"sequence_id": "0", "command": "pushall"}}
  GET_VERSION = {"info": {"sequence_id": "0", "command": "get_version"}}

  def subscribe_and_request_info(self):
      self.subscribe()
      self.publish(GET_VERSION)   # publish #1
      self.publish(PUSH_ALL)      # publish #2
  ```

- **`bambulabs_api` sends one combined publish** bundling three top-level keys into a single MQTT
  message, from `_on_connect` (only when `pushall_on_connect=True`, the default — see §11):

  ```json
  {
    "pushing": {"command": "pushall"},
    "info": {"command": "get_version"},
    "upgrade": {"command": "get_history"}
  }
  ```

  Note this combined payload, as read from `bambulabs_api/mqtt_client.py`, **omits `sequence_id`
  entirely** on all three keys — a further divergence from both OpenBambuAPI's general envelope (which
  always includes `sequence_id`) and `pybambu`'s hardcoded `"0"` (see §7). It also requests
  `upgrade.get_history` (firmware upgrade history) instead of `pybambu`'s `START_PUSH` re-nudge
  command (§11) — the two clients' connect-time handshakes are not just differently-shaped but
  request different things.

OpenBambuAPI's documentation describes the general envelope only; it does not itself assert a
connect-time handshake sequence, so it neither confirms nor contradicts either shipped client's
concrete behavior. See `known-discrepancies.md` #5 for the assessment of which shape to prefer when
writing a new client (single-key-per-message, matching the general envelope, is the safer default).

## 7. `sequence_id` handling

Cross-repo conflict **#4** in
[`../known-discrepancies.md`](../known-discrepancies.md#4-sequence_id-handling):

- **`pybambu`** hardcodes the literal string `"0"` for every command it sends (`GET_VERSION`,
  `PUSH_ALL`, `START_PUSH` all use `"sequence_id": "0"`), never incrementing it.
- **`bambulabs_api`**'s general command surface (documented in its own `commands.md`) hardcodes a
  different fixed literal, `"10000000"`. Its connect-time combined handshake message (§6 above)
  actually omits the field altogether, which is its own client's use of the field diverging even from
  its own general-command convention.
- **OpenBambuAPI** documents `sequence_id` as a client-assigned identifier that "the client is expected
  to increment ... by 1 for each command it sends," used to correlate a report with the request that
  triggered it, since the printer echoes back whatever value it was given — treated as an opaque
  string token, not a parsed integer, even in the source's own examples (`"0"`, `"2021"`).

Since both shipped clients work while hardcoding a constant (or omitting it), the printer evidently
does not require unique/incrementing `sequence_id`s to process a command — see the full assessment in
`known-discrepancies.md` #4 for when incrementing actually matters (correlating multiple concurrent
in-flight commands).

## 8. Connection thread & reconnect logic (`pybambu`'s `MqttThread`)

`pybambu` runs the actual network I/O on a dedicated daemon thread, started from `connect()`:

```python
self._mqtt = MqttThread(self)
self._mqtt.start()
```

Its `run()` loop:

1. Picks the host: `self._client.host` (local) or `self._client.bambu_cloud.cloud_mqtt_host` (cloud).
2. Calls `self._client.client.connect(host, self._client._port, keepalive=5)` — **MQTT keepalive is
   5 seconds**; paho itself will consider the connection dead if no PINGRESP/traffic arrives that
   often.
3. Calls `self._client.client.loop_forever(retry_first_connection=False)`, which blocks, servicing the
   MQTT network loop (and paho's own internal reconnect-with-backoff from `reconnect_delay_set(1,
   30)`, §2) until the loop exits or raises.
4. On `TimeoutError`, `ConnectionError`, or `OSError` (specifically errno 113, "no route to host" —
   printer powered off/unreachable): logs (throttled), waits 5 seconds (interruptible by
   `disconnect()`), calls `client.disconnect()` defensively, and loops back to step 2 to retry the
   whole connect.
5. Any other unexpected `OSError`/`Exception`: logged at error level, retried after a 1-second wait.
6. The thread exits cleanly when `loop_forever()` returns normally (e.g. `disconnect()` was called) or
   when a stop event is set.

So `pybambu` has **two layers of reconnect**: paho's own internal backoff inside `loop_forever()`
(1s→30s), and this outer `MqttThread` retry wrapper that restarts the whole `connect()`+
`loop_forever()` pair after network-level exceptions (5s normally, 1s on unexpected errors).

`bambulabs_api` has no equivalent outer retry wrapper documented — its `connect()` /
`start()`/`loop_forever()`/`stop()` methods (§9) are thin pass-throughs to paho's own
`connect_async`/`loop_start`/`loop_forever`/`loop_stop`, so reconnection there relies entirely on
paho's built-in behavior, uncustomized beyond its defaults.

## 9. `bambulabs_api`'s connect/event-loop surface

| Method | Behavior |
|---|---|
| `connect()` | `self._client.connect_async(hostname, port, timeout)` — non-blocking; the actual socket connect happens once the network loop runs. `timeout` doubles as the paho keepalive argument (default 60s — contrast `pybambu`'s hardcoded 5s, §8). |
| `start()` | `self._client.loop_start()` — spawns paho's background network thread. |
| `loop_forever()` | `self._client.loop_forever()` — blocking; runs the network loop on the calling thread. |
| `stop()` | `self._client.loop_stop()` — stops the thread started by `start()`. |
| `is_connected()` | `self._client.is_connected()` — paho's live socket-connected flag, independent of whether any report data has been received yet (contrast `ready()`, §12). |

## 10. `on_connect` / `on_disconnect` / `on_message` callbacks (`pybambu`)

### `on_connect`

```python
def on_connect(self, client_, userdata, flags, result_code, properties=None):
    self._on_connect()
```

`_on_connect()` sets `self._connected = True`, resets `self._device_confirmed = False`, and calls
`subscribe_and_request_info()` (§5, §6).

### `on_disconnect`

```python
def on_disconnect(self, client_, userdata, result_code):
    self._last_error_code = result_code
    self._on_disconnect()
    if self._last_error_code == 5:
        self.client.disconnect()
```

- `result_code == 0` → clean disconnect, logged at debug.
- `result_code == 5` (MQTT CONNACK "Not authorized") → logged as an error the first time seen ("Check
  serial, access code and IP address"), and the client explicitly calls `disconnect()` rather than let
  `MqttThread` keep retrying — auth failures are treated as non-transient.
- Any other non-zero code → logged at debug, throttled.

`_on_disconnect()` tears down session-scoped state: clears slicer-settings/connected/
device-confirmed flags, marks the device offline, stops the watchdog thread if running, and stops the
chamber-image camera thread (§11).

`bambulabs_api`'s `_on_disconnect(client, userdata, disconnect_flags, reason_code, properties)` (paho
v2 signature) simply logs all five arguments at INFO and invokes a user-overridable handler — no
automatic reconnect logic lives here either; see §9.

### `on_message`

`pybambu` handles every payload on `device/{serial}/report`:

1. Ignores messages if the client is already shut down.
2. On the very first message of a session, lazily triggers a one-time slicer-settings update.
3. If a forced `refresh()` is in flight (§11), logs a cleaned-up version of the raw payload at debug
   (paho delivers some payloads with inconsistent Python-repr-like quoting; the code normalizes quotes
   and booleans before logging).
4. Parses the payload via a UTF-8-first, Latin-1-fallback JSON loader.
5. **Cloud-only session-event branch**: a top-level `event` key (never seen on local LAN) triggers
   `_on_connect()`/`_on_disconnect()` re-firing based on `event.event` being `"client.connected"` /
   `"client.disconnected"` — cloud-broker signaling of the printer's own online/offline state, with no
   LAN analogue (the LAN client instead relies on the watchdog, §11, to detect silent disconnects).
6. **Normal telemetry branch**: marks the device online, calls the one-time device-confirmed hook
   (starts watchdog + camera, §11), feeds the watchdog, then dispatches by top-level key — `print` →
   full status update, `info` (`command == "get_version"`) → firmware/hardware info update, `system`
   (with `system.command`) → echoes of commands the client itself issued.
7. Exceptions during processing are caught, logged with the raw payload, and swallowed.

`bambulabs_api`'s `_on_message(client, userdata, msg)` is far simpler: parses the JSON payload, calls
`manual_update(doc)` (merge into accumulated state — see §12), then invokes a user-overridable
handler. `manual_update` is also callable directly without a live MQTT connection (used by its test
suite).

```python
# bambulabs_api manual_update — shallow merge at each top-level key's immediate children
for k, v in doc.items():
    if k not in self._data:
        self._data[k] = {}
    self._data[k] |= v
```

New/changed second-level keys overwrite old ones, but a delta report that omits a second-level key
does not erase a previously known value for it; nested dict/list values under a given second-level key
are replaced wholesale (not deep-merged) when present. After merging, `manual_update` also re-derives
`self.printer_info.firmware_version` from `info.module[].sw_ver` (module `"ota"`), replacing the
placeholder firmware assumption set at construction time.

## 11. Watchdog / keepalive / device-confirmed / camera (`pybambu`)

Two extra background daemon threads exist alongside `MqttThread`:

### `WatchdogThread`

Started only after the **first** telemetry payload is received post-connect, and only if the
printer's IP is known. A data-liveness watchdog independent of MQTT's own 5-second keepalive:

```python
WATCHDOG_TIMER = 60
```

- Tracks the timestamp of the last received telemetry payload.
- If more than 60 seconds elapse without any payload, it fires once (latched, doesn't repeat-fire) and
  marks the device offline, then **re-publishes `START_PUSH`**:
  ```python
  START_PUSH = {"pushing": {"sequence_id": "0", "command": "start"}}
  ```
  — a lighter-weight "please resume pushing" nudge, not a full `pushall`, without tearing down the
  MQTT connection itself.
- Resets its fired-state once fresh data arrives again.
- Stopped and joined whenever `_on_disconnect()` runs.

### Device-confirmed flow

Runs exactly once per successful connection, on receipt of the first non-event telemetry payload:
starts the watchdog thread (if IP known) and starts the camera thread.

### `ChamberImageThread` (port 6000)

Not MQTT, but bootstrapped by the same connection lifecycle and reusing the same local TLS context and
`"bblp"`/access-code credentials — noted here for completeness since it shares the auth/TLS story with
the MQTT link. Started only for printers exposing `Features.CAMERA_IMAGE` (A1/A1-mini/P1P/P1S/A2L
family) rather than RTSP. Opens a plain TCP socket to `{printer_ip}:6000`, wraps it in TLS (SNI = the
printer IP, unlike OpenBambuAPI's serial-based SNI recommendation in §4), writes a fixed 80-byte binary
auth header embedding the `"bblp"` username and access code as NUL-padded ASCII fields, then reads a
16-byte frame header + JPEG payload per image. A zero-length read means "connection rejected — wrong
access code/IP," triggering reconnect (up to 12 attempts) with backoff.

`bambulabs_api` has no equivalent camera/chamber-image connection documented in its MQTT client.

## 12. Full-state refresh: `pushall` flow, and `bambulabs_api`'s readiness gating

Bambu printers only push a subset of telemetry incrementally by default (see
[`unsolicited-reports.md`](unsolicited-reports.md) for the push cadence itself); a **full** state dump
is requested explicitly via `pushall`.

### `pybambu`: three triggers, always `GET_VERSION` + `PUSH_ALL`

```python
PUSH_ALL = {"pushing": {"sequence_id": "0", "command": "pushall"}}
GET_VERSION = {"info": {"sequence_id": "0", "command": "get_version"}}
START_PUSH = {"pushing": {"sequence_id": "0", "command": "start"}}
```

1. **On every successful (re)connect** — `_on_connect()` → `subscribe_and_request_info()` (§6).
2. **On explicit user-triggered refresh** — `refresh()` publishes `GET_VERSION` then `PUSH_ALL`, and
   sets a flag that turns on verbose cleaned-JSON debug logging of subsequent messages (until a full
   dump is observed). Exposed to HA as a "Force Refresh" button and used by diagnostics dumps.
3. **`START_PUSH` on watchdog firing** (§11) — a lighter "please resume pushing" nudge rather than a
   full `pushall`, used when the connection itself is presumed alive but the printer's push behavior
   looks stuck.

`pushall` asks the printer to emit one complete state object (all fields); `start` asks the printer's
push-status service to (re)start its periodic push loop without necessarily forcing every field in one
shot.

### `bambulabs_api`: `pushall_timeout` / `pushall_on_connect` gating

`bambulabs_api` has no watchdog thread, but exposes two constructor parameters (absent from `pybambu`)
that govern the same "make sure I have fresh full state" concern from the *client's* side rather than
via a background timer thread:

| Parameter | Default | Meaning |
|---|---|---|
| `pushall_on_connect` | `True` | Stored as `self.pushall_aggressive`. When true, `_on_connect` publishes the combined handshake payload (§6) — `pushall` + `get_version` + `get_history` — as soon as the CONNACK succeeds. When `False`, the client subscribes to the report topic but sends **no** initial request at all — it only receives whatever the printer pushes unprompted, until something calls `pushall()`/`info_get_version()`/`request_firmware_history()` explicitly. |
| `pushall_timeout` | `60` | Minimum number of seconds between automatic `pushall()` refreshes triggered internally by an `_update()` helper, tracked against `self._last_update` (a Unix timestamp set at the last internal refresh). This rate-limits how often the client will proactively re-request a full dump on its own, distinct from the one-time connect-time handshake gated by `pushall_on_connect`. |

### `bambulabs_api`: `is_connected()` vs. `ready()`, and the `__ready` decorator

A distinction `pybambu` does not draw explicitly (it approximates the same idea with
`_device_confirmed`, §11):

| Method | Definition | Meaning |
|---|---|---|
| `is_connected()` | `self._client.is_connected()` | True once the TCP/TLS/MQTT CONNACK handshake completes — says nothing about whether any *report* data has arrived. |
| `ready()` | `bool(self._data)` | True once at least one report message has been merged into accumulated state. |

```python
@staticmethod
def __ready(func):
    def wrapper(self, *args, **kwargs):
        if not self.ready():
            logger.error("Printer Values Not Available Yet")
            if self.strict:
                raise Exception("Printer not found")
        return func(self, *args, **kwargs)
    return wrapper
```

Applied to the internal accessor helpers used by nearly every public state getter (see
`commands-print-and-upgrade.md` / `commands-ams-system-camera.md` for the getters this gates):

- Before running the wrapped function, checks `ready()`.
- If not ready: always logs an error. If the constructor's `strict=True` was set, raises
  `Exception("Printer not found")`, aborting the call. If `strict=False` (the default), only logs —
  execution continues into the getter, which typically returns a `.get(key, default)` fallback rather
  than raising, since the underlying data dict is still empty.
- Because nearly every state getter routes through this gate, it effectively gates the entire
  read-state surface (not the command/publish surface, which bypasses `__ready`) on at least one
  report having been received since connecting.

This client-side readiness-gating pattern — deferring/erroring on reads until first data arrives,
tunable via `strict` — has no equivalent described in `pybambu`'s connection code, which instead
exposes device-online state via `self._device.info.set_online()` without gating getter calls
themselves.

## 13. Disconnect / teardown (`pybambu`)

`disconnect()` stops and joins (5s timeout each) the `MqttThread`, `WatchdogThread`, and
`ChamberImageThread` in that order, then calls `loop_stop()` and `disconnect()` on the paho client
before dropping the reference. `__aexit__` (async context-manager support) simply calls `disconnect()`.

`bambulabs_api` exposes `stop()` (calls `loop_stop()`) as its teardown primitive; no equivalent
multi-thread join sequence is documented since it has no watchdog/camera threads of its own.

## Source

- `docs/ha-bambulab/local-mqtt/connection.md`
- `docs/bambulabs_api/local-mqtt/connection.md`
- `docs/OpenBambuAPI/local-mqtt/connection.md`

Underlying reference files cited by those per-repo docs:

- `references/ha-bambulab/custom_components/bambu_lab/pybambu/bambu_client.py`
  (`WatchdogThread`, `ChamberImageThread`, `MqttThread`, `BambuClient.__init__`/`connect`/
  `setup_tls`/`local_tls_context`/`subscribe_and_request_info`/`on_connect`/`_on_connect`/
  `start_camera`/`stop_camera`/`_on_device_confirmed`/`on_disconnect`/`_on_disconnect`/
  `_on_watchdog_fired`/`on_message`/`subscribe`/`publish`/`refresh`/`disconnect`/`ftp_connection`/
  `try_connection`, `create_local_ssl_context`/`create_insecure_ssl_context`)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/certs/` — `bambu.cert`,
  `bambu_h2c_251122.cert`, `bambu_p2s_250626.cert`, `bambu_x2c_260425.cert`
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/commands.py` — `GET_VERSION`,
  `PUSH_ALL`, `START_PUSH` definitions
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/const.py` — `Features` enum
- `references/ha-bambulab/custom_components/bambu_lab/button.py` — `BambuLabRefreshButton`
- `references/ha-bambulab/custom_components/bambu_lab/diagnostics.py`
- `references/bambulabs_api/bambulabs_api/mqtt_client.py` (`PrinterMQTTClient.__init__`,
  `is_connected`, `__ready`, `ready`, `_on_disconnect`, `_on_message`, `manual_update`,
  `_on_connect`, `connect`/`start`/`loop_forever`/`stop`, `dump`, `__get_print`/`__get_info`/
  `_update`)
- `references/OpenBambuAPI/mqtt.md` lines 1-135 (Basics, Topics, Requests and reports overview,
  `info.get_version`)
- `references/OpenBambuAPI/examples/mqtt.py` (full file) — local/cloud connection setup, TLS
  context and SNI override, auth call shape
- `references/OpenBambuAPI/examples/mqtt.js` (full file) — same, via the `mqtt` npm package

See also [`../known-discrepancies.md`](../known-discrepancies.md) for the full write-ups of conflicts
#2 (TLS validation strategy), #3 (QoS for commands), #4 (`sequence_id` handling), and #5 (connect
handshake shape) referenced throughout this page.
