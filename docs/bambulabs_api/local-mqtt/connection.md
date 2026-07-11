# Local MQTT Connection & Handshake

This document describes how `bambulabs_api` (PyPI package `bambulabs_api`, a standalone Python
client library for Bambu Lab printers) opens, authenticates, and maintains a local-LAN MQTT
session with a printer. All behavior below is read directly from
`bambulabs_api/mqtt_client.py` (1318 lines, read in full), the sole file implementing the
`PrinterMQTTClient` class.

## 1. `PrinterMQTTClient.__init__`

```python
PrinterMQTTClient(
    hostname: str,
    access: str,
    printer_serial: str,
    username: str = "bblp",
    port: int = 8883,
    timeout: int = 60,
    pushall_timeout: int = 60,
    pushall_on_connect: bool = True,
    strict: bool = False,
)
```

| Parameter | Type | Default | Meaning |
|---|---|---|---|
| `hostname` | `str` | required | Printer's LAN IP/hostname; broker address for `connect_async`. |
| `access` | `str` | required | The printer's local "Access Code" (shown on printer's network settings screen); used as the MQTT password. Stored on the instance as `self._access`. |
| `printer_serial` | `str` | required | Printer serial number; used to build both the command topic and the report subscription topic. |
| `username` | `str` | `"bblp"` | MQTT username — hardcoded default for local LAN connections (matches every other reverse-engineered client). |
| `port` | `int` | `8883` | MQTT broker TCP port (implicit TLS). |
| `timeout` | `int` | `60` | Passed straight through to `mqtt.Client.connect_async(hostname, port, timeout)` — the paho "keepalive" argument. |
| `pushall_timeout` | `int` | `60` | Minimum number of seconds between automatic `pushall()` refreshes triggered internally by `_update()` (see §6). |
| `pushall_on_connect` | `bool` | `True` | Stored as `self.pushall_aggressive`. When true, `_on_connect` publishes the initial handshake payload (pushall + get_version + get_history) as soon as the CONNACK succeeds. |
| `strict` | `bool` | `False` | Stored as `self.strict`. Gates the behavior of the `__ready` decorator (see §7): if `True`, calling a gated getter/command before any data has arrived raises `Exception("Printer not found")` instead of merely logging an error. |

Additional state initialized in `__init__` (not constructor parameters):

| Attribute | Initial value | Purpose |
|---|---|---|
| `self._data` | `{}` | The full merged state dict, populated by incoming `report` messages. |
| `self._last_update` | `0` | Unix timestamp of the last internal `pushall()` refresh, used by `_update()`. |
| `self.ams_hub` | `AMSHub()` | Empty AMS hub, populated by `process_ams()`. |
| `self.printer_info` | `PrinterFirmwareInfo(PrinterType.P1S, "01.04.00.00")` | Default/placeholder printer type+firmware assumption used by `set_temperature_support()` until real firmware info arrives via `manual_update()`. |
| `self.command_topic` | `f"device/{printer_serial}/request"` | Topic every outbound command is published to. |
| `self.on_connect_handler` / `self.on_message_handler` / `self.on_disconnect_handler` | no-op lambdas | User-overridable hooks invoked at the end of each paho callback. |

## 2. Underlying paho client construction

```python
self._client: mqtt.Client = mqtt.Client(
    CallbackAPIVersion.VERSION2,
    protocol=mqtt.MQTTv311,
)
self._client.username_pw_set(username, access)
```

- Uses paho's **CallbackAPIVersion.VERSION2** (the newer 5-callback-arg signatures — hence
  `_on_connect`/`_on_disconnect` take `flags`/`disconnect_flags` and `properties` objects).
- Protocol pinned to **MQTT v3.1.1** (`mqtt.MQTTv311`), not MQTT 5.
- Auth is plain username/password: `username_pw_set(username, access)` — i.e. the access code is
  transmitted as the MQTT password, not used for TLS client-cert auth.

## 3. TLS setup

```python
self._client.tls_set(
    tls_version=ssl.PROTOCOL_TLS,
    cert_reqs=ssl.CERT_NONE
)
self._client.tls_insecure_set(True)
```

| Call | Effect |
|---|---|
| `tls_set(tls_version=ssl.PROTOCOL_TLS, cert_reqs=ssl.CERT_NONE)` | Enables TLS on the socket but with `cert_reqs=ssl.CERT_NONE` — the client does **not** validate the server's certificate chain against any CA bundle. No CA file is supplied. |
| `tls_insecure_set(True)` | Additionally disables hostname verification against the certificate's Subject/SAN. |

Net effect: the connection is encrypted in transit but the client performs **no certificate
validation whatsoever** — it will happily complete a TLS handshake with any TLS server (including a
MITM) presenting the printer's typical self-signed cert on port 8883. This mirrors the general
pattern of trusting the LAN and relying on the access-code password for authentication rather than
PKI trust.

## 4. Topics

| Topic | Direction | Purpose |
|---|---|---|
| `device/{printer_serial}/request` | Publish (outbound) | `self.command_topic`; every command method (`__publish_command`, `__send_gcode_line`) publishes its JSON payload here. |
| `device/{printer_serial}/report` | Subscribe (inbound) | Subscribed in `_on_connect` via `client.subscribe(...)`; the printer publishes all state/status JSON documents here. Each inbound message is handled by `_on_message`. |

## 5. Connect / event loop lifecycle

| Method | Behavior |
|---|---|
| `connect()` | Calls `self._client.connect_async(self._hostname, self._port, self._timeout)` — a non-blocking, asynchronous connect; the actual socket connect happens once the network loop runs. |
| `start()` | Calls and returns `self._client.loop_start()` — spawns paho's background network thread. |
| `loop_forever()` | Calls and returns `self._client.loop_forever()` — blocking call that runs the network loop on the calling thread until disconnected/stopped. |
| `stop()` | Calls `self._client.loop_stop()` — stops the background thread started by `start()`. |
| `is_connected()` | Returns `self._client.is_connected()` — the paho client's live socket-connected flag (independent of whether any data has been received yet). |

## 6. `_on_connect` — the handshake

Signature (paho `CallbackAPIVersion.VERSION2`):
`_on_connect(client, userdata, flags, rc, properties)`.

Logic:

1. Logs the connection result code.
2. If `rc == 0` or `not rc.is_failure`:
   - Subscribes to `device/{printer_serial}/report`.
   - **If `self.pushall_aggressive` is `True`** (i.e. `pushall_on_connect` was left at its default
     `True`), publishes a single combined handshake command to `command_topic`:

     ```json
     {
       "pushing": {"command": "pushall"},
       "info": {"command": "get_version"},
       "upgrade": {"command": "get_history"}
     }
     ```

     This one publish requests three things at once: (a) a full state dump (`pushing.pushall`),
     (b) hardware/firmware module info (`info.get_version`), and (c) firmware upgrade history
     (`upgrade.get_history`).
   - Logs "Connection Handshake Completed".
3. Else (connection failed): logs a warning with the result code.
4. In all cases, finally invokes the user-overridable `self.on_connect_handler(self, client,
   userdata, flags, rc, properties)`.

If `pushall_on_connect=False` was passed to the constructor, the client subscribes to the report
topic but sends **no** initial request — it will only receive whatever the printer chooses to push
unsolicited, until something calls `pushall()`/`info_get_version()`/`request_firmware_history()`
explicitly.

## 7. `_on_disconnect`

Signature: `_on_disconnect(client, userdata, disconnect_flags, reason_code, properties)`. Logs all
five arguments at `INFO` level, then invokes the user-overridable
`self.on_disconnect_handler(self, client, userdata, disconnect_flags, reason_code, properties)`.
No automatic reconnect logic lives here — reconnection relies on paho's own `connect_async`/loop
retry behavior (not customized by this class beyond the defaults).

## 8. `_on_message` → `manual_update` — merging incoming state

`_on_message(client, userdata, msg)`:
1. `doc = json.loads(msg.payload)` — parses the inbound JSON report.
2. Calls `self.manual_update(doc)`.
3. Invokes the user-overridable `self.on_message_handler(self, client, userdata, msg)`.

`manual_update(doc: dict[str, Any])` — also public, so it can be called directly (as the test
suite does) without a live MQTT connection:

```python
for k, v in doc.items():
    if k not in self._data:
        self._data[k] = {}
    self._data[k] |= v
```

- For each **top-level key** in the incoming document (e.g. `"print"`, `"info"`, `"system"`,
  `"upgrade"`), if that key doesn't yet exist in `self._data` it is initialized to `{}`.
- The incoming sub-dict is then merged into the existing one with the dict-union operator `|=`
  (Python 3.9+ `dict.update`-equivalent) — i.e. **shallow merge at the top-level-key's immediate
  children**: new/changed second-level keys overwrite old ones, but the printer's typical "delta"
  reports (which only include changed second-level fields) do not wipe out previously known
  second-level fields that weren't present in this particular message. Nested dict/list values
  under a given second-level key are replaced wholesale (not deep-merged) when present in the
  incoming payload.
- After merging, `logger.debug(self._data)` dumps the full accumulated state.
- Finally, `manual_update` calls `self.firmware_version()` (reads `info.module[].sw_ver` for the
  module named `"ota"`) and, if non-`None`, overwrites `self.printer_info.firmware_version` — this
  is how the placeholder firmware version set in `__init__` gets replaced by the printer's real
  reported version, which in turn affects `set_temperature_support()`'s firmware-gating logic
  (see `commands.md`).

## 9. `is_connected()` vs `ready()`

| Method | Definition | Meaning |
|---|---|---|
| `is_connected()` | `self._client.is_connected()` | True once the underlying TCP/TLS/MQTT CONNACK handshake has completed — says nothing about whether any *report* data has arrived. |
| `ready()` | `bool(self._data)` | True once at least one report message has been merged into `self._data` (i.e. `self._data` is non-empty). This is the readiness gate used by the `__ready` decorator (§10), not connection status. |

## 10. `dump()`

`dump() -> dict[Any, Any]` returns `self._data` directly (not a copy) — the full accumulated state
tree as merged by `manual_update`, keyed by top-level namespace (`"print"`, `"info"`, `"system"`,
`"upgrade"`, etc.).

## 11. The `__ready` decorator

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

- Applied to the two private accessor helpers `__get_print` and `__get_info` (used internally by
  nearly every public getter — see `state-getters.md`).
- Before executing the wrapped function, checks `self.ready()` (i.e. `bool(self._data)`).
- If not ready:
  - Always logs `"Printer Values Not Available Yet"` at `ERROR` level.
  - **If `self.strict` is `True`**, raises a bare `Exception("Printer not found")`, aborting the
    call entirely.
  - **If `self.strict` is `False`** (the default), the error is only logged — execution
    continues into the wrapped function, which will typically return whatever default value the
    underlying `.get(key, default)` lookup produces (since `self._data` is still `{}` at that
    point) rather than raising.
- Because nearly every state getter routes through `__get_print`/`__get_info`, this decorator
  effectively gates the entire read-state surface (not the command/publish surface, which does not
  use `__ready`) on at least one report having been received since connecting.

## Source

- `references/bambulabs_api/bambulabs_api/mqtt_client.py`
  - `PrinterMQTTClient.__init__` — lines 65–137
  - `is_connected` — lines 139–148
  - `__ready` (decorator) — lines 150–162
  - `ready` — lines 164–165
  - `_on_disconnect` — lines 167–184
  - `_on_message` — lines 185–195
  - `manual_update` — lines 197–206
  - `_on_connect` — lines 208–254
  - `connect` / `start` / `loop_forever` / `stop` — lines 256–284
  - `dump` — lines 286–293
  - `__get_print` / `__get_info` / `_update` — lines 295–309
