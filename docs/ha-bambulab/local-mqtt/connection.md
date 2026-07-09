# Local LAN MQTT Connection & Auth Handshake

This document describes how `pybambu` (the reverse-engineered Bambu Lab client embedded in the
`ha-bambulab` Home Assistant integration) opens, authenticates, and maintains an MQTT session with
a printer over the local LAN. It also covers the sibling "chamber image" TLS stream on port 6000,
since it shares the same TLS trust store and access-code auth model as the MQTT link.

All behavior below is inferred by reading `custom_components/bambu_lab/pybambu/bambu_client.py` in
full (852 lines) plus the small amount of supporting code it imports from `commands.py` and
`const.py`.

## 1. Overview of the connection lifecycle

`BambuClient` (a `@dataclass`, defined in `bambu_client.py`) is constructed once per configured
printer from a `config` dict (assembled by the HA config flow) containing keys such as `host`,
`access_code`, `auth_token`, `device_type`, `local_mqtt`, `serial`, `username`, `region`, `email`,
etc. Two connection modes are supported, selected by `config['local_mqtt']` (bool):

| Mode | `local_mqtt` | Broker host | Port | Username | Password |
|---|---|---|---|---|---|
| Local LAN | `True` | `config['host']` (printer's LAN IP) | 8883 | `"bblp"` (hardcoded) | printer's LAN access code (`config['access_code']`) |
| Bambu Cloud | `False` | `self.bambu_cloud.cloud_mqtt_host` | 8883 | `config['username']` | `config['auth_token']` (bearer-style cloud auth token) |

The cloud path is included here only for contrast — this document (and this docs pass) focuses on
the **local** path, but the same `BambuClient`/`MqttThread` code drives both, and the mode is chosen
per-connection-attempt via `self._client._local_mqtt` / `self._local_mqtt`.

`connect()` is the top-level async entry point HA calls once per config entry. It:

1. Builds a real `paho.mqtt.client.Client` (or a `MockMQTTClient` if the serial starts with
   `"MOCK-"`, used for the integration's test/demo mode).
2. Wires up `on_connect`, `on_disconnect`, `on_message`.
3. Configures paho's automatic reconnect backoff.
4. Builds the TLS context (off the event loop, via `run_in_executor`) and applies it.
5. Sets the MQTT username/password depending on local vs cloud mode.
6. Starts a dedicated background thread (`MqttThread`) that owns the blocking `connect()` +
   `loop_forever()` call and handles reconnect-on-failure.
7. Kicks off print-history/timelapse file pruning (unrelated to the MQTT handshake itself).

## 2. MQTT client construction

From `BambuClient.connect()`:

```python
self.client = mqtt.Client(client_id=f"ha-bambulab-{uuid.uuid4()}",
                          protocol=mqtt.MQTTv311,
                          clean_session=True)
self.client.enable_logger()
```

| Aspect | Value | Notes |
|---|---|---|
| Client ID | `ha-bambulab-{uuid4()}` | A fresh random UUID is generated **every** call to `connect()`, so the client ID is not stable across HA restarts or reconnect cycles that re-invoke `connect()`. Within a single `connect()` call it is fixed for the lifetime of that `mqtt.Client` object. |
| Protocol version | `mqtt.MQTTv311` (MQTT 3.1.1) | Not MQTT 5. |
| `clean_session` | `True` | No persistent session state is requested from the broker; on reconnect the client re-subscribes explicitly rather than relying on session resumption. |
| Logger | `self.client.enable_logger()` | Routes paho's internal debug logging into the integration's logger. |
| Reconnect backoff | `self.client.reconnect_delay_set(min_delay=1, max_delay=30)` | Paho's built-in exponential backoff: starts at 1s, doubles up to a 30s ceiling between automatic reconnect attempts made by paho itself (separate from the outer `MqttThread` retry loop described in §6). |

A second, simplified `mqtt.Client()` (no explicit client_id/protocol/clean_session args, so paho's
defaults apply) is constructed in `try_connection()`, used only for the one-shot "test this
connection works" flow invoked from the HA config flow's validation step — it is not the client used
for the long-lived session.

### Mock mode

If `config['serial']` starts with `MOCK-`, `self.client` is a `MockMQTTClient` (from
`pybambu/tests.py`) instead of a real paho client, and both camera and FTP support are force-disabled
(`_enable_ftp = False`, `_enable_camera = False`, `_mock = True`). This is a synthetic/demo path, not
a real network connection.

## 3. Authentication

Auth is applied via `username_pw_set()`, called from `setup_tls()`'s sibling code inside `connect()`:

```python
if self._local_mqtt:
    self.client.username_pw_set("bblp", password=self._access_code)
else:
    self.client.username_pw_set(self._username, password=self._auth_token)
```

- **Local LAN auth**: username is the literal hardcoded string `"bblp"` for every printer regardless
  of model/serial. The password is the printer's LAN "Access Code" (an 8-character code shown on the
  printer's touchscreen under network settings), passed through unmodified from
  `config.get('access_code', '')`.
- **Cloud auth**: username is the Bambu account username (`config.get('username', '')`), password is
  a bearer auth token (`config.get('auth_token', '')`) obtained separately via `BambuCloud`'s HTTPS
  login flow (`pybambu/bambu_cloud.py`) — not derived from the MQTT handshake itself.

The exact same `"bblp"` / access-code credential pair is reused for two other local services on the
printer, confirming it is the printer's single unified LAN credential, not something MQTT-specific:

- **FTP** (`ftp_connection()`): `ftp.login(user='bblp', passwd=self._access_code)` over implicit
  FTPS on port 990, used to browse/download gcode & 3mf project files.
  ```python
  ftp.connect(host=self._device.info.ip_address, port=990, timeout=15)
  ftp.login(user='bblp', passwd=self._access_code)
  ftp.prot_p()
  ```
- **Chamber image stream** (`ChamberImageThread`, port 6000, see §8): a custom binary auth header
  embeds the same `"bblp"` username and access code as fixed-width, NUL-padded ASCII fields.

## 4. TLS setup (port 8883) and certificate selection

`self._port = 8883` is set unconditionally in `__init__` and used for both local and cloud MQTT
connections. TLS is mandatory in both modes — `setup_tls()` is always called (via
`loop.run_in_executor`, since `tls_set()`/`tls_set_context()` are blocking calls):

```python
def setup_tls(self):
    if self._local_mqtt:
        self.client.tls_set_context(self.local_tls_context)
        if self._disable_ssl_verify:
            self.client.tls_insecure_set(True)
    else:
        self.client.tls_set()
```

- **Cloud mode**: `self.client.tls_set()` with no arguments — uses the system/default CA trust
  store, since Bambu's cloud MQTT broker presents a certificate from a public CA.
- **Local mode**: uses a custom SSL context built by the module-level, `@functools.lru_cache(maxsize=1)`-cached
  factory function `create_local_ssl_context()`:

  ```python
  @functools.lru_cache(maxsize=1)
  def create_local_ssl_context():
      script_path = os.path.abspath(__file__)
      directory_path = os.path.dirname(script_path)
      context = ssl.create_default_context()
      certs_dir = os.path.join(directory_path, "certs")
      for filename in os.listdir(certs_dir):
          if filename.endswith(".cert"):
              context.load_verify_locations(cafile=os.path.join(certs_dir, filename))
      context.verify_flags &= ~ssl.VERIFY_X509_STRICT
      context.check_hostname = False
      return context
  ```

### Certificate files present (`pybambu/certs/`)

| Filename | Apparent target (from filename) |
|---|---|
| `bambu.cert` | Generic/legacy Bambu printer certificate (covers X1/P1/A1-family LAN mode firmware, based on naming convention vs. the other files which are named per newer product line + date) |
| `bambu_h2c_251122.cert` | H2C-series printers (H2C/H2D/H2D Pro/H2S share the "h2" firmware family) — dated cert, suggesting a firmware/cert rotation around November 2025 |
| `bambu_p2s_250626.cert` | P2S printer — dated cert, suggesting a rotation around June 2025 |
| `bambu_x2c_260425.cert` | X2-series (e.g. X2D) printers — dated cert, suggesting a rotation around April 2026 |

**Important — there is no per-model/per-generation selection logic in the code.** Despite the
filenames implying model-specific certificates, `create_local_ssl_context()` simply iterates every
`*.cert` file in the `certs/` directory and calls `context.load_verify_locations()` on all of them,
building one combined trust store containing every known Bambu printer CA/leaf certificate. Which
cert actually validates a given TLS handshake depends on which CA issued that specific printer's
certificate — the client does not branch on `device_type`/model to pick a cert file. This is
reinforced by `context.check_hostname = False`, which disables hostname/SNI verification entirely
(worked around because printers are addressed by LAN IP, not a name matching the cert's CN/SAN), and
by explicitly clearing `ssl.VERIFY_X509_STRICT` to tolerate certs that Python 3.13+ would otherwise
reject for missing a Key Usage extension.

`local_tls_context` (a property) chooses between this strict context and a fully insecure one:

```python
@property
def local_tls_context(self):
    if self._disable_ssl_verify:
        return create_insecure_ssl_context()
    else:
        return create_local_ssl_context()
```

`create_insecure_ssl_context()` (also `lru_cache`d) builds a bare `ssl.SSLContext(ssl.PROTOCOL_TLS)`
with `check_hostname = False` and `verify_mode = ssl.CERT_NONE` — i.e. certificate validation is
skipped entirely. This is opt-in via the `disable_ssl_verify` config option, and also propagates
`tls_insecure_set(True)` on the paho client. It is used for printers whose LAN certificate isn't
recognized by the bundled trust store (e.g. very new hardware not yet covered by a shipped `.cert`
file), at the cost of no longer authenticating the printer's identity over TLS.

## 5. Subscribe / publish topics

Once connected, `subscribe_and_request_info()` is called from `_on_connect()`:

```python
def subscribe_and_request_info(self):
    self.subscribe()
    self.publish(GET_VERSION)
    self.publish(PUSH_ALL)
```

| Direction | Topic | Purpose |
|---|---|---|
| Subscribe (client ← printer) | `device/{serial}/report` | The printer publishes all telemetry/status/event JSON payloads here. `serial` is the printer's serial number (`self._serial`). |
| Publish (client → printer) | `device/{serial}/request` | All commands (see `commands.md`) are published here as JSON. |

```python
def subscribe(self):
    self.client.subscribe(f"device/{self._serial}/report")

def publish(self, msg):
    result = self.client.publish(f"device/{self._serial}/request", json.dumps(msg))
    ...
```

`publish()` returns `True`/`False` based on paho's `MQTTMessageInfo.rc` (0 = `MQTT_ERR_SUCCESS`),
logging success/failure but not blocking for delivery confirmation (no QoS/`wait_for_publish` logic
is used — default QoS 0 "fire and forget" from paho's defaults, since neither `subscribe()` nor
`publish()` pass an explicit `qos` argument).

## 6. Connection thread & reconnect logic (`MqttThread`)

The actual network I/O runs on a dedicated daemon thread, `MqttThread`, started from `connect()`:

```python
self._mqtt = MqttThread(self)
self._mqtt.start()
```

Its `run()` loop:

1. Picks the host: `self._client.host` (local) or `self._client.bambu_cloud.cloud_mqtt_host` (cloud).
2. Calls `self._client.client.connect(host, self._client._port, keepalive=5)` — **MQTT keepalive is
   5 seconds**, i.e. the client expects a PINGRESP (or other traffic) at least that often or paho
   itself will consider the connection dead.
3. Calls `self._client.client.loop_forever(retry_first_connection=False)`, which blocks, servicing
   the MQTT network loop (and paho's own internal reconnect-with-backoff, per the
   `reconnect_delay_set(1, 30)` config from §2) until the loop exits or raises.
4. On `TimeoutError`, `ConnectionError`, or `OSError` (specifically `errno 113`, "no route to host" —
   the case when the printer is powered off/unreachable), the loop logs (throttled to avoid repeat
   spam via an `exceptionSeen` sentinel), waits 5 seconds (`self._stop_event.wait(5)`, which also
   lets `disconnect()` interrupt the wait), calls `self._client.client.disconnect()` defensively, and
   loops back to step 2 to retry the whole connect.
5. Any other unexpected `OSError`/`Exception` is logged at error level and retried after a 1-second
   wait instead of 5.
6. The thread exits cleanly when `loop_forever()` returns normally (e.g. `disconnect()` was called) or
   when `self._stop_event` is set.

So there are effectively **two layers of reconnect**: paho's own internal backoff inside
`loop_forever()` (1s→30s), and this outer `MqttThread` retry wrapper that restarts the whole
`connect()`+`loop_forever()` pair after network-level exceptions (5s normally, 1s on unexpected
errors).

## 7. `on_connect` / `on_disconnect` / `on_message` callbacks

### `on_connect`

```python
def on_connect(self, client_, userdata, flags, result_code, properties=None):
    self._on_connect()
```

`_on_connect()` sets `self._connected = True`, resets `self._device_confirmed = False`, and calls
`subscribe_and_request_info()` (subscribe to the report topic, then publish `GET_VERSION` and
`PUSH_ALL` — see §5 and §9).

### `on_disconnect`

```python
def on_disconnect(self, client_, userdata, result_code):
    ...
    self._last_error_code = result_code
    self._on_disconnect()
    if self._last_error_code == 5:
        self.client.disconnect()
```

- `result_code == 0` → clean disconnect, logged at debug.
- `result_code == 5` (MQTT CONNACK "Not authorized" / access denied) → logged as an error
  ("Check serial, access code and IP address") the first time it's seen, and the client is told to
  `disconnect()` explicitly rather than let `MqttThread` keep retrying — auth failures are treated as
  non-transient.
- Any other non-zero code → logged at debug (throttled so repeats of the same code aren't re-logged
  at a higher severity every time).

`_on_disconnect()` (shared with the "client.disconnected" cloud-event path in `on_message`, see
below) tears down session-scoped state: `_loaded_slicer_settings = False`, `_connected = False`,
`_device_confirmed = False`, marks the device offline (`self._device.info.set_online(False)`), stops
the watchdog thread if running, and stops the chamber-image camera thread.

### `on_message`

Handles every payload delivered on `device/{serial}/report`:

1. Ignores messages if `self.client is None` (already shut down).
2. On the very first message of a session, lazily triggers `self.slicer_settings.update()` once
   (`_loaded_slicer_settings` latch).
3. If `self._refreshed` (i.e. a forced `refresh()` is in flight — see §9), logs a cleaned-up/pretty
   version of the raw payload at debug level (paho delivers X1 payloads with inconsistent
   Python-repr-like quoting, so the code regex-normalizes `'`→`"`, `True`/`False`→`true`/`false`,
   and strips backslash-n line continuations before logging).
4. Parses the payload via `safe_json_loads()` (UTF-8 first, Latin-1 fallback for the rare printer
   that emits non-UTF-8 bytes).
5. **Cloud MQTT session-event branch**: if the payload has a top-level `event` key (only ever seen on
   the cloud MQTT feed, not local), it inspects `event.event`:
   - `"client.connected"` → the actual printer just came online on the cloud broker; the code calls
     `_on_disconnect()` first (defensively, "we aren't guaranteed to receive a client.disconnected
     event") then `_on_connect()`, effectively forcing a fresh subscribe+`GET_VERSION`+`PUSH_ALL`.
   - `"client.disconnected"` → calls `_on_disconnect()`.
   - This branch is cloud-only signaling of the printer's own online/offline state as seen by Bambu's
     cloud broker; it does not apply to local LAN connections (there is no analogous "device
     connected" wrapper event on the LAN topic — the LAN client instead relies on the watchdog, §8, to
     detect silent disconnects).
6. **Normal telemetry branch** (no `event` key): marks the device online
   (`self._device.info.set_online(True)`), calls `_on_device_confirmed()` (first-payload hook, starts
   the watchdog + camera — see §8), feeds the watchdog (`self._watchdog.received_data()`), then
   dispatches by top-level key:
   - `print_data.get("print")` → `self._device.print_update(data=...)` (full status/telemetry
     object). If that payload's `msg` field is `0` (a full "push_status" / pushall-style dump), the
     `_refreshed` debug-logging flag is cleared.
   - `info` with `info.command == "get_version"` → `self._device.info_update(data=...)` (response to
     the `GET_VERSION` command; carries firmware/hardware/model identification).
   - `system` with a `system.command` present → `self._device.observe_system_command(data=...)`
     (echoes of commands the client itself issued, e.g. `ledctrl` acknowledgements).
7. Any exception during processing is caught, logged with the raw payload dumped at debug level, and
   swallowed (does not crash the MQTT thread).

## 8. Watchdog / keepalive / device-confirmed / camera

Two extra background daemon threads exist alongside `MqttThread`:

### `WatchdogThread`

Started only after the **first** telemetry payload is received post-connect (`_on_device_confirmed()`),
and only if the printer's IP address is known (non-empty, not `0.0.0.0`). It is a data-liveness
watchdog independent of MQTT's own 5-second keepalive:

```python
WATCHDOG_TIMER = 60
```

- Tracks `self._last_received_data`, refreshed by `received_data()` every time `on_message` processes
  a normal telemetry payload.
- If more than 60 seconds elapse without any payload, it "fires" once (`_watchdog_fired` latch avoids
  repeated firing) and calls `self._client._on_watchdog_fired()`:
  ```python
  def _on_watchdog_fired(self):
      self._device.info.set_online(False)
      self.publish(START_PUSH)
  ```
  i.e. marks the device offline in HA and re-publishes the `START_PUSH` command (`{"pushing": {...,
  "command": "start"}}`) to try to kick the printer into resuming its periodic status pushes, without
  tearing down the MQTT connection itself.
- The watchdog resets its fired-state once fresh data arrives again (interval drops back under 60s).
- Stopped and joined whenever `_on_disconnect()` runs.

### Device-confirmed flow

`_on_device_confirmed()` runs exactly once per successful connection (idempotent via
`_device_confirmed`), on receipt of the first non-event telemetry payload. It starts the watchdog
thread (if IP known) and calls `start_camera()`.

### `ChamberImageThread` (port 6000)

Not MQTT, but bootstrapped by the same connection lifecycle and using the same local TLS context and
`"bblp"`/access-code credentials, so documented here for completeness. `start_camera()` only starts it
when the printer supports `Features.CAMERA_IMAGE` (not `CAMERA_RTSP`) — i.e. the A1/A1-mini/P1P/P1S/
A2L family, which expose a proprietary JPEG-over-TLS push stream rather than RTSP. It:

1. Opens a plain TCP socket to `{printer_ip}:6000`, wraps it with `local_tls_context` (SNI = printer
   IP), and immediately writes a fixed 80-byte binary auth header: four little-endian `uint32`s
   (`0x40`, `0x3000`, `0`, `0`) followed by the username `"bblp"` NUL-padded to 32 bytes and the
   access code NUL-padded to 32 bytes.
2. Reads a 16-byte frame header per image (bytes 0-3 = little-endian payload size, remaining bytes
   reserved/constant), then reads exactly that many bytes as the JPEG payload (validated against
   `FFD8FFE0` start / `FFD9` end magic bytes) and hands it to `on_jpeg_received()`.
3. Treats a zero-length read as "connection rejected — wrong access code/IP" and reconnects (up to 12
   attempts) with backoff/sleep on error.

## 9. Full-state refresh: `pushall` flow

Bambu printers only push a subset of telemetry incrementally by default; a **full** state dump is
requested explicitly using the `pushall` command (documented in full in `commands.md`):

```python
PUSH_ALL = {"pushing": {"sequence_id": "0", "command": "pushall"}}
GET_VERSION = {"info": {"sequence_id": "0", "command": "get_version"}}
START_PUSH = {"pushing": {"sequence_id": "0", "command": "start"}}
```

This flow is triggered in three places, always as the pair `GET_VERSION` + `PUSH_ALL`:

1. **On every successful (re)connect** — `_on_connect()` → `subscribe_and_request_info()` (§5),
   ensuring the client always has fresh version/model info and a complete status snapshot immediately
   after (re)establishing the session, rather than waiting for the printer's next periodic partial
   update.
2. **On explicit user-triggered refresh** — `BambuClient.refresh()`:
   ```python
   async def refresh(self):
       self._refreshed = True
       self.publish(GET_VERSION)
       self._refreshed = True
       self.publish(PUSH_ALL)
   ```
   This also sets `self._refreshed = True`, which turns on the verbose cleaned-JSON debug logging of
   subsequent incoming messages in `on_message` (§7) until a `print.msg == 0` full dump is observed
   (which resets `_refreshed` back to `False`). Exposed to HA as the "Force Refresh" button
   (`button.py`, `BambuLabRefreshButton`) and used by `diagnostics.py` when generating a diagnostics
   dump.
3. **`START_PUSH` on watchdog firing** — as noted in §8, a stalled data feed causes `START_PUSH`
   (`pushing.command = "start"`) to be republished rather than `pushall`; this is a lighter-weight
   "please resume pushing" nudge rather than a full reprint of every field, used because the
   connection itself is still presumed alive (only the printer's push behavior looks stuck).

The distinction the code draws: `pushall` (`PUSH_ALL`) asks the printer to emit one complete state
object (all fields, not just deltas); `start` (`START_PUSH`) asks the printer's push-status service to
(re)start its periodic push loop without necessarily forcing every field to be included in one shot.
Both are published to the same `device/{serial}/request` topic under different top-level keys
(`pushing`), distinct from the `print`/`system`/`upgrade`/`info` top-level keys used by the commands
in `commands.md`.

## 10. Disconnect / teardown

`disconnect()` stops and joins (5s timeout each) the `MqttThread`, `WatchdogThread`, and
`ChamberImageThread` in that order, then calls `self.client.loop_stop()` and
`self.client.disconnect()` on the paho client before dropping the reference. `__aexit__` (async
context-manager support) simply calls `disconnect()`.

## Source

- `references/ha-bambulab/custom_components/bambu_lab/pybambu/bambu_client.py`
  - `WatchdogThread` (class, ~lines 37-73)
  - `ChamberImageThread` (class, ~lines 76-216)
  - `MqttThread` (class, ~lines 219-292)
  - `BambuClient.__init__` (~lines 357-404)
  - `BambuClient.local_tls_context` / `setup_tls` (~lines 442-455)
  - `BambuClient.connect` (~lines 457-487)
  - `BambuClient.subscribe_and_request_info` / `on_connect` / `_on_connect` (~lines 489-526)
  - `BambuClient.start_camera` / `stop_camera` (~lines 504-520)
  - `BambuClient._on_device_confirmed` (~lines 528-541)
  - `BambuClient.on_disconnect` / `_on_disconnect` / `_on_watchdog_fired` (~lines 543-580)
  - `BambuClient.on_message` (~lines 585-634)
  - `BambuClient.subscribe` / `publish` (~lines 636-650)
  - `BambuClient.refresh` (~lines 652-659)
  - `BambuClient.disconnect` (~lines 665-696)
  - `BambuClient.ftp_connection` (~lines 699-704)
  - `BambuClient.try_connection` (~lines 706-808, alternate/test connection path)
  - `create_local_ssl_context` / `create_insecure_ssl_context` (~lines 827-852)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/certs/` — `bambu.cert`,
  `bambu_h2c_251122.cert`, `bambu_p2s_250626.cert`, `bambu_x2c_260425.cert`
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/commands.py` — `GET_VERSION`,
  `PUSH_ALL`, `START_PUSH` definitions (lines 24-32)
- `references/ha-bambulab/custom_components/bambu_lab/pybambu/const.py` — `Features` enum
  (`CAMERA_RTSP`, `CAMERA_IMAGE`, lines 40-68), used by `start_camera()`
- `references/ha-bambulab/custom_components/bambu_lab/button.py` — `BambuLabRefreshButton`
  (invokes `BambuClient.refresh()`)
- `references/ha-bambulab/custom_components/bambu_lab/diagnostics.py` — uses `PUSH_ALL`/`GET_VERSION`
  directly for diagnostics dumps
