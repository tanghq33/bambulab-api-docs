# `Printer` — the Public Client Facade

This page documents `bambulabs_api.Printer`, the single public entry point of
the `bambulabs_api` Python client library (PyPI package `bambulabs_api`,
submodule pinned at tag `2.6.6`, commit `5bd1e84a`). Everything an
application does with this library goes through one `Printer` instance.

`Printer` is a **thin delegating facade**. It owns three sub-clients and,
with only a handful of exceptions (documented below), every public method on
`Printer` is a one-line call-through to one of them:

```python
Printer(ip_address, access_code, serial)
```

| Attribute | Type | Constructed as | Protocol |
|---|---|---|---|
| `self.mqtt_client` | `PrinterMQTTClient` | `PrinterMQTTClient(ip_address, access_code, serial)` | local MQTT (see [local-mqtt/](../local-mqtt/connection.md)) |
| `self.camera_client` | `PrinterCamera` | `PrinterCamera(ip_address, access_code)` | local RTSP-like TCP frame stream (see [camera-and-ftp/camera-protocol.md](../camera-and-ftp/camera-protocol.md)) |
| `self.ftp_client` | `PrinterFTPClient` | `PrinterFTPClient(ip_address, access_code)` | FTPS over TLS (see [camera-and-ftp/ftp-access.md](../camera-and-ftp/ftp-access.md)) |

The constructor only stores `ip_address`, `access_code`, `serial` and builds
these three sub-clients — it does not open any network connection itself.
Note `ftp_client` is not given the printer's `serial`, only `mqtt_client` is.

Because `Printer` adds essentially no protocol logic of its own, this page
does **not** re-derive MQTT payload shapes, camera frame framing, or FTP
directory conventions — see the linked detail pages for that. This page's
job is the *mapping*: which `Printer` method calls which underlying client
method, plus the small number of methods that contain real logic.

## Lifecycle

| `Printer` method | delegates to | purpose |
|---|---|---|
| `connect()` | `self.mqtt_start()` then `self.camera_start()` | Start both the MQTT and camera connections. Does **not** touch the FTP client — FTP is connected per-call. |
| `disconnect()` | `self.mqtt_client.stop()` then `self.camera_client.stop()` | Stop both connections. Note this calls `mqtt_client.stop()` directly rather than going through `self.mqtt_stop()` (same effect). |
| `mqtt_start()` | `self.mqtt_client.connect()` then returns `self.mqtt_client.start()` | Connects the MQTT client, then starts its network loop. Returns the loop's `MQTTErrorCode`. |
| `mqtt_stop()` | `self.mqtt_client.stop()` | Stops the MQTT client loop. |
| `camera_start()` | `self.camera_client.start()` | Starts the camera stream thread/loop; returns `bool` success. |
| `camera_stop()` | `self.camera_client.stop()` | Stops the camera stream. |

---

## Complete Method Map

The tables below cover every public method defined on `Printer` (60 methods,
plus the constructor). "Delegates to" always refers to a call made on
`self.mqtt_client`, `self.ftp_client`, or `self.camera_client` unless noted.

### Connection / Lifecycle status

| `Printer` method | delegates to | purpose | detail page |
|---|---|---|---|
| `camera_client_alive()` | `self.camera_client.alive` (attribute read, not a method call) | Whether the camera stream loop is currently running. | [camera-protocol.md](../camera-and-ftp/camera-protocol.md) |
| `mqtt_client_connected()` | `self.mqtt_client.is_connected()` | Whether the MQTT transport is connected. | [connection.md](../local-mqtt/connection.md) |
| `mqtt_client_ready()` | `self.mqtt_client.ready()` | Whether the MQTT client has received enough state to be considered ready for commands. | [connection.md](../local-mqtt/connection.md) |
| `mqtt_dump()` | `self.mqtt_client.dump()` | Returns the raw accumulated JSON dict the client has recorded from the printer's MQTT reports. | [connection.md](../local-mqtt/connection.md) |

### Print Control

| `Printer` method | delegates to | purpose | detail page |
|---|---|---|---|
| `start_print(filename, plate_number, use_ams=True, ams_mapping=[0], skip_objects=None, flow_calibration=True)` | `self.mqtt_client.start_print_3mf(filename, plate_number, use_ams, ams_mapping, skip_objects, flow_calibration)` | Starts printing a `.3mf` file already on the printer, by plate number. | [commands.md](../local-mqtt/commands.md) |
| `stop_print()` | `self.mqtt_client.stop_print()` | Aborts the current print. | [commands.md](../local-mqtt/commands.md) |
| `pause_print()` | `self.mqtt_client.pause_print()` | Pauses the current print. | [commands.md](../local-mqtt/commands.md) |
| `resume_print()` | `self.mqtt_client.resume_print()` | Resumes a paused print. | [commands.md](../local-mqtt/commands.md) |
| `gcode(gcode, gcode_check=True)` | `self.mqtt_client.send_gcode(gcode, gcode_check=gcode_check)` | Sends a raw G-code line or list of lines; `gcode_check` toggles client-side validity checking. | [commands.md](../local-mqtt/commands.md) |
| `home_printer()` | `self.mqtt_client.auto_home()` | Runs the auto-homing routine. | [commands.md](../local-mqtt/commands.md) |
| `move_z_axis(height)` | `self.mqtt_client.set_bed_height(height)` | Moves the Z axis (despite the name, delegates to a "bed height" setter). | [commands.md](../local-mqtt/commands.md) |
| `skip_objects(obj_list)` | `self.mqtt_client.skip_objects(obj_list=obj_list)` | Tells the printer to skip the given object IDs during the current print. | [commands.md](../local-mqtt/commands.md) |
| `get_skipped_objects()` | `self.mqtt_client.get_skipped_objects()` | Returns the list of object IDs currently marked to skip. | [state-getters.md](../local-mqtt/state-getters.md) |
| `get_current_state()` | `self.mqtt_client.get_current_state()` | Returns a `PrintStatus` value. | [state-getters.md](../local-mqtt/state-getters.md) |
| `get_state()` | `self.mqtt_client.get_printer_state()` | Returns a `GcodeState` value (distinct enum from `get_current_state()`'s `PrintStatus`). | [state-getters.md](../local-mqtt/state-getters.md) |
| `get_percentage()` | `self.mqtt_client.get_last_print_percentage()` | Percentage of current print completed (`int`, `"Unknown"`, or `None`). | [state-getters.md](../local-mqtt/state-getters.md) |
| `get_time()` | `self.mqtt_client.get_remaining_time()` | Remaining print time in seconds (`int`, `"Unknown"`, or `None`). | [state-getters.md](../local-mqtt/state-getters.md) |
| `current_layer_num()` | `self.mqtt_client.current_layer_num()` | Current layer index. | [state-getters.md](../local-mqtt/state-getters.md) |
| `total_layer_num()` | `self.mqtt_client.total_layer_num()` | Total layer count. | [state-getters.md](../local-mqtt/state-getters.md) |
| `get_print_speed()` | `self.mqtt_client.get_print_speed()` | Current print speed setting. | [state-getters.md](../local-mqtt/state-getters.md) |
| `set_print_speed(speed_lvl)` | `self.mqtt_client.set_print_speed_lvl(speed_lvl)` | Sets the print speed level (0–3). Has an assertion — see [Methods with extra logic](#methods-with-extra-logic). | [commands.md](../local-mqtt/commands.md) |
| `subtask_name()` | `self.mqtt_client.subtask_name()` | Name of the current print subtask. | [state-getters.md](../local-mqtt/state-getters.md) |
| `gcode_file()` | `self.mqtt_client.gcode_file()` | Name of the G-code file being printed. | [state-getters.md](../local-mqtt/state-getters.md) |
| `get_file_name()` | `self.mqtt_client.get_file_name()` | Name of the file being printed (separate accessor from `gcode_file()`, same underlying report field family). | [state-getters.md](../local-mqtt/state-getters.md) |
| `print_error_code()` | `self.mqtt_client.print_error_code()` | Current print error code (`0` = normal). | [state-getters.md](../local-mqtt/state-getters.md) |
| `print_type()` | `self.mqtt_client.print_type()` | Whether the active print originated from `cloud` or `local`. | [state-getters.md](../local-mqtt/state-getters.md) |

### Temperature

| `Printer` method | delegates to | purpose | detail page |
|---|---|---|---|
| `get_bed_temperature()` | `self.mqtt_client.get_bed_temperature()` | Current bed temperature (°C), or `None` if not printing. | [state-getters.md](../local-mqtt/state-getters.md) |
| `get_nozzle_temperature()` | `self.mqtt_client.get_nozzle_temperature()` | Current nozzle temperature (°C), or `None` if not printing. | [state-getters.md](../local-mqtt/state-getters.md) |
| `get_chamber_temperature()` | `self.mqtt_client.get_chamber_temperature()` | Current chamber temperature (°C), or `None` if not printing. | [state-getters.md](../local-mqtt/state-getters.md) |
| `set_bed_temperature(temperature)` | `self.mqtt_client.set_bed_temperature(temperature)` | Sets target bed temperature. | [commands.md](../local-mqtt/commands.md) |
| `set_nozzle_temperature(temperature)` | `self.mqtt_client.set_nozzle_temperature(temperature)` | Sets target nozzle temperature. | [commands.md](../local-mqtt/commands.md) |
| `nozzle_type()` | `self.mqtt_client.nozzle_type()` | Returns the registered `NozzleType` (material, e.g. hardened steel/stainless). | [state-getters.md](../local-mqtt/state-getters.md) |
| `nozzle_diameter()` | `self.mqtt_client.nozzle_diameter()` | Returns the registered nozzle diameter (`float`, e.g. `0.4`). | [state-getters.md](../local-mqtt/state-getters.md) |

### Fans

| `Printer` method | delegates to | purpose | detail page |
|---|---|---|---|
| `set_part_fan_speed(speed)` | `self.mqtt_client.set_part_fan_speed(speed)` | Sets the part-cooling fan speed. | [commands.md](../local-mqtt/commands.md) |
| `set_aux_fan_speed(speed)` | `self.mqtt_client.set_aux_fan_speed(speed)` | Sets the auxiliary fan speed. | [commands.md](../local-mqtt/commands.md) |
| `set_chamber_fan_speed(speed)` | `self.mqtt_client.set_chamber_fan_speed(speed)` | Sets the chamber fan speed. | [commands.md](../local-mqtt/commands.md) |

### Filament / AMS

| `Printer` method | delegates to | purpose | detail page |
|---|---|---|---|
| `set_filament_printer(color, filament, ams_id=255, tray_id=254)` | `self.mqtt_client.set_printer_filament(filament, color, ams_id=ams_id, tray_id=tray_id)` | Sets the active filament for a tray/spool. Has validation/conversion logic — see below. Defaults target the external spool (`ams_id=255`, `tray_id=254`). | [filament-and-ams.md](../filament-and-ams.md) |
| `vt_tray()` | `self.mqtt_client.vt_tray()` | Returns the `FilamentTray` for the external ("virtual tray") spool. | [filament-and-ams.md](../filament-and-ams.md) |
| `ams_hub()` | `self.mqtt_client.process_ams()` (called first, for its side effect) then returns `self.mqtt_client.ams_hub` (attribute) | Returns the full `AMSHub` (all attached AMS units). Has extra logic — see below. | [filament-and-ams.md](../filament-and-ams.md) |
| `load_filament_spool()` | `self.mqtt_client.load_filament_spool()` | Loads/inserts the current filament spool. | [commands.md](../local-mqtt/commands.md) |
| `unload_filament_spool()` | `self.mqtt_client.unload_filament_spool()` | Unloads/retracts the current filament spool. | [commands.md](../local-mqtt/commands.md) |
| `retry_filament_action()` | `self.mqtt_client.resume_filament_action()` | Retries/resumes an in-progress filament load/unload/change action. Note the name shift: `retry_*` on `Printer` maps to `resume_*` on the MQTT client. | [commands.md](../local-mqtt/commands.md) |

### Camera

| `Printer` method | delegates to | purpose | detail page |
|---|---|---|---|
| `get_camera_frame()` | `self.get_camera_frame_()` (calls the method below, not the camera client directly) | Public accessor for the latest camera frame, base64-encoded. | [camera-protocol.md](../camera-and-ftp/camera-protocol.md) |
| `get_camera_frame_()` | `self.camera_client.get_frame()` | Internal accessor that actually reads from the camera client. | [camera-protocol.md](../camera-and-ftp/camera-protocol.md) |
| `get_camera_image()` | `self.get_camera_frame_()`, then `PIL.Image.open(BytesIO(base64.b64decode(...)))` | Decodes the latest frame into a Pillow `Image.Image`. | [camera-protocol.md](../camera-and-ftp/camera-protocol.md) |

### FTP / Files

| `Printer` method | delegates to | purpose | detail page |
|---|---|---|---|
| `upload_file(file, filename="ftp_upload.gcode")` | `self.ftp_client.upload_file(file, filename)` | Uploads a file to the printer. Has try/except/finally logic — see below. | [ftp-access.md](../camera-and-ftp/ftp-access.md) |
| `delete_file(file_path)` | `self.ftp_client.delete_file(file_path)` | Deletes a file from the printer's storage. | [ftp-access.md](../camera-and-ftp/ftp-access.md) |

### Calibration / Maintenance

| `Printer` method | delegates to | purpose | detail page |
|---|---|---|---|
| `calibrate_printer(bed_level=True, motor_noise_calibration=True, vibration_compensation=True)` | `self.mqtt_client.calibration(bed_level, motor_noise_calibration, vibration_compensation)` | Runs the selected calibration routine(s). | [commands.md](../local-mqtt/commands.md) |
| `set_auto_step_recovery(auto_step_recovery=True)` | `self.mqtt_client.set_auto_step_recovery(auto_step_recovery)` | Enables/disables automatic step-loss recovery. | [commands.md](../local-mqtt/commands.md) |
| `reboot()` | `self.mqtt_client.reboot()` | Reboots the printer. The docstring warns this may require manually reconnecting afterward. | [commands.md](../local-mqtt/commands.md) |

### Misc Status

| `Printer` method | delegates to | purpose | detail page |
|---|---|---|---|
| `get_light_state()` | `self.mqtt_client.get_light_state()` | Current chamber light state. | [state-getters.md](../local-mqtt/state-getters.md) |
| `turn_light_on()` | `self.mqtt_client.turn_light_on()` | Turns the chamber light on. | [commands.md](../local-mqtt/commands.md) |
| `turn_light_off()` | `self.mqtt_client.turn_light_off()` | Turns the chamber light off. | [commands.md](../local-mqtt/commands.md) |
| `wifi_signal()` | `self.mqtt_client.wifi_signal()` | Wi-Fi signal strength, in dBm, as reported by the printer. | [state-getters.md](../local-mqtt/state-getters.md) |

---

## Methods with extra logic

Everything above is pure pass-through. These five methods are the only
places `client.py` adds behavior beyond forwarding arguments.

### `upload_file(file, filename="ftp_upload.gcode")`

```python
try:
    if file and filename:
        return self.ftp_client.upload_file(file, filename)
except Exception as e:
    raise Exception(f"Exception occurred during file upload: {e}")
finally:
    file.close()
return "No file uploaded."
```

- It does **not** validate that `file` is a real, open, readable file
  object, nor that it exists on disk — it only checks the *truthiness* of
  the `file` and `filename` parameters (`if file and filename:`).
- If both are truthy, it calls `self.ftp_client.upload_file(file, filename)`
  and returns its result directly from inside the `try` block.
- If the FTP upload raises, the `except` clause catches it and re-raises a
  **new**, generic `Exception` wrapping the original message
  (`f"Exception occurred during file upload: {e}"}`) — the original
  exception type/traceback context is discarded (`raise ... from` is not
  used, and the linter suppression comment confirms this is intentional).
- The `finally` block unconditionally calls `file.close()` — this runs
  whether the upload succeeded, raised, or was skipped because `file`/
  `filename` was falsy. **If `file` is falsy (e.g. `None`), this
  `file.close()` call will itself raise `AttributeError`, uncaught**,
  since `None` has no `close()` method and this line sits outside the
  `try`/`except` that only wraps the upload call.
- The trailing `return "No file uploaded."` is reached only when the
  `if file and filename:` condition is false. In practice that means: a
  truthy `file` with a falsy `filename` (`file.close()` in `finally`
  succeeds, then execution falls through to this line). If `file` itself is
  falsy, `finally`'s `file.close()` raises `AttributeError` first, so this
  line is never reached in that case.

### `set_filament_printer(color, filament, ams_id=255, tray_id=254)`

- Asserts `len(color) == 6` ("Color must be a 6 character hex code") —
  this only checks the **length** of the string, not that its characters
  are valid hex digits.
- If `filament` is passed as a `str`, it is converted via `Filament(filament)`
  — an enum-value lookup against the `Filament` catalog documented in
  [filament-and-ams.md](../filament-and-ams.md) — before being passed on.
  If `filament` is already an `AMSFilamentSettings`/`Filament` instance, it
  is passed through unchanged.
- Delegates to `self.mqtt_client.set_printer_filament(filament, color,
  ams_id=ams_id, tray_id=tray_id)`. Default `ams_id=255`/`tray_id=254`
  target the external spool, not an AMS slot.

### `set_print_speed(speed_lvl)`

- Asserts `0 <= speed_lvl <= 3` ("Speed level must be between 0 and 3")
  before delegating to `self.mqtt_client.set_print_speed_lvl(speed_lvl)`.
  Per the docstring: `0` = Slowest, `1` = Slow, `2` = Fast, `3` = Fastest.

### `get_camera_frame()` / `get_camera_frame_()` / `get_camera_image()`

- `get_camera_frame_()` (trailing underscore) is the method that actually
  talks to the camera client: `return self.camera_client.get_frame()`. It
  has no docstring, marking it as the "private" implementation despite not
  having a leading underscore.
- `get_camera_frame()` (public) is pure indirection: `return
  self.get_camera_frame_()`. It exists purely to give the base64-frame
  accessor a conventionally-named public method while `get_camera_frame_()`
  remains available for the third method to reuse.
- `get_camera_image()` calls `self.get_camera_frame_()` directly (not
  `get_camera_frame()`), then decodes: `Image.open(BytesIO(base64.b64decode(
  self.get_camera_frame_())))`, returning a `PIL.Image.Image`. Note this
  means calling `get_camera_image()` fetches a **fresh** frame independently
  of any prior `get_camera_frame()` call — there is no frame caching between
  these methods.

### `ams_hub()`

- Unlike the rest of the getters in this file (which just read already-cached
  state off `self.mqtt_client`), `ams_hub()` first calls
  `self.mqtt_client.process_ams()` — a side-effecting method that re-parses
  AMS state from the client's raw MQTT cache — and only then returns
  `self.mqtt_client.ams_hub`, which is read as a plain **attribute**, not a
  method call. This guarantees the returned `AMSHub` reflects the latest
  processed data rather than a possibly-stale cached object. See
  [filament-and-ams.md](../filament-and-ams.md) for the `AMSHub`/`AMSFilamentSettings`
  data model.

## Source

- `references/bambulabs_api/bambulabs_api/client.py` — full file, 792 lines
  (module docstring, imports, and the single `Printer` class).
