# Local MQTT Commands: Firmware Upgrade and Print Control

This page documents every `upgrade.*` (firmware update) and `print.*` (print job, AMS, and
calibration control) command sent by a client over the printer's local MQTT `request` topic
(`device/{serial}/request`, QoS 0 unless noted otherwise — see
[`connection.md`](connection.md)), merged from all three vendored reference clients. It is the
unified counterpart to [`docs/OpenBambuAPI/local-mqtt/commands-upgrade-and-print.md`](../../OpenBambuAPI/local-mqtt/commands-upgrade-and-print.md),
[`docs/ha-bambulab/local-mqtt/commands.md`](../../ha-bambulab/local-mqtt/commands.md), and
[`docs/bambulabs_api/local-mqtt/commands.md`](../../bambulabs_api/local-mqtt/commands.md).

The companion page, [`commands-ams-system-camera.md`](commands-ams-system-camera.md), covers the
AMS-mapping concept, `print.skip_objects`, `print.print_option`, `system.*`, `camera.*`, `xcam.*`,
and the temperature/fan/light convenience commands — that split mirrors OpenBambuAPI's own
two-file split of the same command surface, which this project follows for consistency. Command
sequencing/status values referenced below (e.g. `gcode_state`) are documented in
[`print-stages.md`](print-stages.md).

## Preamble: shared envelope conventions

Every command is a JSON object with a single top-level key naming the subsystem (`upgrade` or
`print`), whose value is an object containing at minimum:

- **`sequence_id`** (string) — request correlation ID. The printer echoes it back verbatim in the
  matching `report` payload.
- **`command`** (string) — the sub-command name the firmware dispatches on.

Reports mirror the request's `sequence_id` and `command`, and add a `result` field (`"success"` or
an error string, treated case-insensitively) plus an optional `reason` field not guaranteed to be
present for every command. Below, "generic report envelope" refers to this pattern; several
commands are documented only as returning that generic shape with no command-specific extra
fields recorded, and are noted as "See generic report envelope." Where a source only says `TODO`
for a report (the shape was never reverse-engineered), that is called out explicitly rather than
guessed at.

> **Discrepancy — `sequence_id` value in practice.** OpenBambuAPI documents `sequence_id` as a
> client-assigned identifier that "should" increment by 1 per command, for correlating a report
> back to its request. In practice, neither shipped client vendored in this project does that:
> ha-bambulab's client hardcodes the literal string `"0"` for every single command it ever sends,
> and bambulabs_api's client hardcodes the literal string `"10000000"` for every command. Both are
> working, real-world clients. See
> [`../known-discrepancies.md#4-sequence_id-handling`](../known-discrepancies.md#4-sequence_id-handling)
> for the full writeup — treat incrementing `sequence_id` as good practice for a client that has
> multiple commands in flight and needs to correlate reports, not as a firmware requirement. This
> applies uniformly to every command documented below and is not repeated per-command.

---

## Firmware Upgrade (`upgrade.*`)

### upgrade.upgrade_confirm

Confirms/triggers a step of the firmware upgrade sequence.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"upgrade_confirm"`. |
| `src_id` | int | Identifies the requesting client. `1` when sent by Bambu Studio (the slicer) per OpenBambuAPI. ha-bambulab's and bambulabs_api's clients instead send `2` (an "unexplained fixed constant — likely means app/cloud-initiated" per ha-bambulab's source comments). |
| `module` | string | ha-bambulab only: always `"ota"`. |
| `reason` | string | ha-bambulab only: always `""` (unset). |
| `result` | string | ha-bambulab only: always `"success"` (template default, never conditionally set). |
| `upgrade_type` | int | ha-bambulab only: always `4` (unexplained fixed constant — likely enumerates the OTA trigger type). |
| `url` | string | ha-bambulab only: the signed-manifest URL for the firmware package, built by regex-parsing an "offline package" URL scraped from Bambu's public firmware update-check page and substituting `{model}`/`{version}`/`{hash}`/`{stamp}` into a template (`.../offline/{model}/{version}/{hash}/offline-{...}.zip` → `.../upgrade/device/{model}/{version}/product/{hash}/{stamp}.json.sig`). |
| `version` | string | ha-bambulab only: the firmware version string extracted from the same source URL. |

ha-bambulab's fuller example:

```json
{
  "upgrade": {
    "command": "upgrade_confirm",
    "module": "ota",
    "reason": "",
    "result": "success",
    "sequence_id": "0",
    "src_id": 2,
    "upgrade_type": 4,
    "url": "https://public-cdn.bblmw.com/upgrade/device/{model}/{version}/product/{hash}/{stamp}.json.sig",
    "version": "{version}"
  }
}
```

bambulabs_api's minimal shape (its `upgrade_firmware()` wrapper):

```json
{"upgrade": {"command": "upgrade_confirm", "src_id": 2}}
```

**Report**

Not documented by OpenBambuAPI (marked `TODO`); neither other source records a report shape either.

**Known client pitfall (bambulabs_api).** `upgrade_firmware(override=False)` first reads the
available new firmware version (parsed out of `print.upgrade_state.new_ver_list`'s `"ota"` entry),
and refuses to publish `upgrade_confirm` if `new_firmware >= "1.08"` (as a **plain string
comparison**, not a semantic-version comparison) unless `override=True` is passed — logging "You
are about to upgrade to {new_firmware}. Firmware above 1.08 may result in api incompatibility" and
returning `False` instead. Because this is a lexicographic string compare rather than a numeric
one, it can misbehave for version strings whose components aren't uniformly zero-padded (e.g.
`"1.10" >= "1.08"` compares digit-by-digit as `"1.10" >= "1.08"` → `True` correctly here since both
are 4 characters, but the pattern is fragile in general — this is an *observed client
implementation issue*, not a documented protocol fact, and is separate from the `sequence_id`/QoS
discrepancies discussed elsewhere on this page).

### upgrade.consistency_confirm

Another acknowledgement step of the firmware upgrade sequence, structurally identical to
`upgrade_confirm`. Documented only by OpenBambuAPI; neither ha-bambulab's nor bambulabs_api's
client sends this command.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"consistency_confirm"`. |
| `src_id` | int | Identifies the requesting client. Always `1` when sent by Bambu Studio (the slicer). |

**Report**

Not documented by the source (marked `TODO`).

### upgrade.start

Kicks off installation of a firmware package. Documented only by OpenBambuAPI.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"start"`. |
| `src_id` | int | Identifies the requesting client. Always `1` when sent by Bambu Studio (the slicer). |
| `url` | string | Download URL for the firmware package/signature file to install. |
| `module` | string | Which module the firmware targets: `"ota"` (main printer firmware) or `"ams"` (AMS unit firmware). |
| `version` | string | Target firmware version string. |

**Report**

Not documented by the source (marked `TODO`).

### upgrade.get_history

Retrieves the printer's firmware upgrade history, including currently-installed and available
firmware versions for the printer itself and any attached AMS units.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"get_history"`. |

bambulabs_api's `request_firmware_history()` publishes this with no extra fields:
`{"upgrade": {"command": "get_history"}}`.

**Report**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `command` | string | Always `"get_history"`. |
| `sequence_id` | string | Echoes the request's `sequence_id`. |
| `result` | string | `"success"` on success. |
| `reason` | string | Error detail; empty on success. |
| `firmware_optional` | array of objects | One entry per printer/device covered by this history response. See sub-table below. |

`firmware_optional[]` entry fields:

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `firmware` | object | The main device's firmware info: `description` (string), `force_update` (bool), `url` (string, download link for the signed firmware package), `version` (string). |
| `ams` | array of objects | One entry per attached AMS unit. See sub-table below. |

`firmware_optional[].ams[]` entry fields:

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `address` | int | AMS unit index/address. |
| `dev_model_name` | string | AMS hardware model identifier, e.g. `"BL-A001"`. |
| `device_id` | string | Device identifier of the AMS unit. |
| `firmware` | array of objects | Available firmware version(s) for this AMS unit, each with `description` (string), `force_update` (bool), `url` (string), `version` (string). |
| `firmware_current` | string or null | Currently-installed firmware version, or `null` if unknown/not reported. |

bambulabs_api's `get_firmware_history()` / `downgrade_firmware()` read the local cache of this
report back out of `self._data["upgrade"]["firmware_optional"]` — see `upgrade.upgrade_history`
below.

### upgrade.upgrade_history (a.k.a. "Trigger downgrade")

OpenBambuAPI's source has a heading, "Trigger downgrade", for this operation, but marks it `TODO`
with no documented request/report structure. bambulabs_api's client is the only source that
actually implements and documents a concrete shape for triggering a downgrade — via its
`downgrade_firmware(firmware_version: str)` method:

1. Reads the locally-cached firmware history (populated by a prior `get_history` report). If
   empty, logs a warning ("Firmware history not up to date") and returns `False` without
   publishing.
2. Searches the history for an entry whose `firmware.version` equals the requested
   `firmware_version`. If not found, logs a warning ("Firmware {firmware_version} not found in
   listed firmware") and returns `False` without publishing.
3. Otherwise publishes:

```json
{
  "upgrade": {
    "command": "upgrade_history",
    "src_id": 2,
    "firmware_optional": {"firmware": { "...": "the matched firmware object from get_history" }}
  }
}
```

| Field | Type | Meaning |
|---|---|---|
| `command` | string | `"upgrade_history"` — note this reuses/echoes the *report*-side naming from `get_history` rather than a `downgrade`-named command; this may reflect how the firmware's downgrade trigger is actually implemented (as an "apply this specific historical firmware entry" request), or may be a quirk of bambulabs_api's own naming. No other source corroborates or contradicts this. |
| `src_id` | int | Always `2`. |
| `firmware_optional.firmware` | object | The full matched firmware-history entry (as returned by `get_history`) for the version being downgraded to. |

**Report**

Not documented by any source.

### info.get_version

Not an `upgrade.*` or `print.*` command (its top-level key is `info`), but grouped here because
both clients that document it use it exclusively as part of the firmware/version-check workflow
that gates `upgrade.upgrade_confirm`/`upgrade.upgrade_history` above.

**Request**

```json
{"info": {"sequence_id": "0", "command": "get_version"}}
```

No additional fields. ha-bambulab issues this automatically on every (re)connect (see
[`connection.md`](connection.md) for the connect-time handshake); bambulabs_api exposes it as
`info_get_version()`, callable standalone at any time.

**Report**

Arrives as an `info` payload with `info.command == "get_version"`, containing firmware/hardware/
module version info. Full report field breakdown is out of scope for this page — see the unified
state-schema documentation.

---

## Print Control (`print.*`)

### print.stop / print.pause / print.resume

Aborts/pauses/resumes the currently running print. All three take no payload beyond the generic
envelope (OpenBambuAPI additionally documents an always-empty `param` string field).

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | `"stop"`, `"pause"`, or `"resume"`. |
| `param` | string | OpenBambuAPI only: always empty (`""`); unused by these commands. Not present in ha-bambulab's or bambulabs_api's payloads. |

```json
{"print": {"sequence_id": "0", "command": "pause"}}
```

**Report**

See generic report envelope.

**Gating (ha-bambulab).** `PAUSE` is only sent while `gcode_state == "RUNNING"`; `RESUME` only
while `gcode_state == "PAUSE"`; `STOP` while `gcode_state` is `"RUNNING"` or `"PAUSE"`. See
[`print-stages.md`](print-stages.md) for the full `gcode_state` state machine.

> **Discrepancy — MQTT QoS.** OpenBambuAPI states these three commands specifically are published
> at MQTT QoS **1** ("for priority delivery"), rather than the QoS 0 used elsewhere. ha-bambulab's
> client publishes literally everything — including these three — at paho's default QoS **0**,
> with no per-command QoS override anywhere in its code. Both are real, working clients. See
> [`../known-discrepancies.md#3-mqtt-qos-level-for-commands`](../known-discrepancies.md#3-mqtt-qos-level-for-commands)
> for the full analysis — treat QoS 1 here as a "helps robustness, not verified as required"
> recommendation rather than a firmware-enforced rule.

**Known client pitfall (bambulabs_api).** `pause_print()` first reads back the printer's current
`gcode_state`; if it is already `PAUSE`, the method returns `True` immediately **without
publishing anything** (treats "already paused" as a no-op success). `resume_print()` does the
mirror-image check against `RUNNING`. `stop_print()` has no such guard and always publishes. This
is a client-side convenience/idempotency behavior, not a protocol requirement — a caller relying
on this library will not observe an outgoing `pause`/`resume` command on the wire if the printer
was already in the target state.

### print.ams_change_filament

Instructs the printer to switch the active filament using the AMS (tool/filament change to a
specific tray), or to load/unload an external spool.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"ams_change_filament"`. |
| `target` | int | ID of the destination filament tray. Legacy encoding per ha-bambulab: `ams_index*4 + tray` when loading from an AMS tray; `254` when loading from an external spool; `255` for **unload** (used for both `slot_id` and `target` on unload). |
| `curr_temp` | number | Current/old nozzle print temperature (°C), before the change. |
| `tar_temp` | number | Target/new nozzle print temperature (°C) required for the incoming filament. |
| `ams_id` | int | ha-bambulab only: AMS unit index (0-based), or `255` for an external spool, or `255 - i` for a second external spool slot (H2-series dual external spool). |
| `slot_id` | int | ha-bambulab only: tray index within the AMS (0-based), or `0`/`255` for external-spool/unload cases. |

```json
{
  "print": {
    "command": "ams_change_filament",
    "sequence_id": "0",
    "ams_id": 0,
    "slot_id": 1,
    "target": 1,
    "curr_temp": 0,
    "tar_temp": 220
  }
}
```

**Report**

Not documented by any source (marked `TODO` in OpenBambuAPI).

**Firmware/model gating (ha-bambulab).** This command requires `Features.AMS_SWITCH_COMMAND`;
printers without it must fall back to an older per-tray G-code mechanism (not itself documented as
a command constant by that source — the integration simply refuses the service call).

| Model family | `AMS_SWITCH_COMMAND` supported when |
|---|---|
| P1 (P1P/P1S) | firmware ≥ `01.02.99.10` |
| X1E | never (unknown support) |
| X1/X1C | firmware ≥ `01.05.06.01` |
| A1/A1mini, A2L, H2-series, P2S, X2D | always supported |

**Client convenience wrapper (bambulabs_api).** `load_filament_spool()` and
`unload_filament_spool()` both call this command targeting the external spool:

```json
{"print": {"command": "ams_change_filament", "target": 255, "curr_temp": 215, "tar_temp": 215}}
```
```json
{"print": {"command": "ams_change_filament", "target": 254, "curr_temp": 215, "tar_temp": 215}}
```

`curr_temp`/`tar_temp` are hardcoded to `215`°C regardless of the filament actually being
loaded/unloaded — a real caller trying to swap to/from a filament with a very different nozzle
temperature (e.g. a low-temp TPU or a high-temp engineering material) gets this fixed value sent
either way; this is an *observed client implementation choice*, not a protocol requirement (the
field itself, per OpenBambuAPI/ha-bambulab, is meant to carry the actual target temperature for
the incoming filament).

### print.ams_get_rfid

Requests that the printer read the RFID tag embedded in a filament spool loaded in a given AMS
tray.

**Caveat:** unlike most other commands in this reference, OpenBambuAPI documents both the request
and report as using the camelCase key `sequenceId` rather than the usual snake_case
`sequence_id`.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequenceId` | string | Request correlation ID (camelCase, not `sequence_id`, per OpenBambuAPI). ha-bambulab's own example instead uses `sequence_id` — the two sources disagree on the exact key casing; treat this as unresolved without a packet capture. |
| `command` | string | Always `"ams_get_rfid"`. |
| `ams_id` | int | Index of the AMS unit to read from. |
| `slot_id` | int | Index of the tray within that AMS unit to read from. |

**Report**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequenceId` | string | Echoes the request's `sequenceId`. |
| `command` | string | Always `"ams_get_rfid"`. |
| `result` | string | `"success"` on success. |
| `reason` | string | Error detail; `"success"` in the documented success example. |
| `ams_id` | int | Echoes the request's `ams_id`. |
| `slot_id` | int | Echoes the request's `slot_id`. |

**Firmware/model gating and fallback (ha-bambulab).** Only used when
`Features.AMS_READ_RFID_COMMAND` is supported; otherwise the client falls back to raw G-code
`M620 R{global_tray_index}\n` (sent via `print.gcode_line`, see below), where
`global_tray_index = ams_id*4 + slot_id`.

| Model family | `AMS_READ_RFID_COMMAND` supported when |
|---|---|
| A1/A1mini | firmware ≥ `01.06.00.00` |
| P1 | firmware ≥ `01.08.01.00` |
| X1E | never (unknown) |
| X1/X1C | firmware ≥ `01.09.00.00` |
| others (A2L, H2-series, P2S, X2D) | always supported |

### print.ams_user_setting

Changes AMS-unit-wide behavior settings (as opposed to per-filament settings). Documented only by
OpenBambuAPI; neither ha-bambulab's nor bambulabs_api's client sends this command.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"ams_user_setting"`. |
| `ams_id` | int | Index of the AMS unit being configured. |
| `startup_read_option` | bool | Whether the AMS should read tray RFID tags automatically on printer startup. |
| `tray_read_option` | bool | Whether the AMS should read a tray's RFID tag automatically when a spool is inserted. |

**Report**

Not documented by the source (marked `TODO`).

### print.ams_filament_setting

Changes the stored filament profile/settings for one specific tray in one specific AMS unit (or
the external spool).

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"ams_filament_setting"`. |
| `ams_id` | int | Index of the AMS unit, or `255` for the external spool. |
| `tray_id` | int | Index of the tray within that AMS unit (0-based), or `254` for the external spool. |
| `tray_info_idx` | string | Identifier of the filament profile/preset being applied to the tray (OpenBambuAPI notes this is "probably" the setting ID of the filament profile — not fully confirmed). ha-bambulab defaults this to `""` from the service-call field of the same name. |
| `tray_color` | string | Filament color, hex-encoded as `RRGGBBAA` (alpha channel always forced to `FF`). ha-bambulab accepts input with or without a leading `#`, uppercases before sending; bambulabs_api's wrapper (below) asserts the input is exactly 6 hex characters (length only, not validated as actual hex digits) before appending `FF`. |
| `nozzle_temp_min` | int | Minimum nozzle temperature (°C) recommended for this filament. ha-bambulab default `'200'` (a string default, coerced by the printer) when not supplied by the caller. |
| `nozzle_temp_max` | int | Maximum nozzle temperature (°C) recommended for this filament. ha-bambulab default `'240'`. |
| `tray_type` | string | Filament material type, e.g. `"PLA"`, `"ABS"`. ha-bambulab notes its live call is actually populated from the caller-supplied value defaulting to `""`, which overrides the template's own `"PLA"` default. |

```json
{
  "print": {
    "sequence_id": "0",
    "command": "ams_filament_setting",
    "ams_id": 0,
    "tray_id": 0,
    "tray_info_idx": "",
    "tray_color": "000000FF",
    "nozzle_temp_min": 0,
    "nozzle_temp_max": 0,
    "tray_type": "PLA"
  }
}
```

**Report**

Not documented by any source (marked `TODO` in OpenBambuAPI).

**Requires** either a non-empty AMS tray or the external spool (ha-bambulab refuses to run against
an empty AMS tray), and `Features.AMS` when not targeting the external spool.

**Client convenience wrapper (bambulabs_api).** `set_printer_filament(filament_material, colour,
ams_id=255, tray_id=254)` — defaults target the external spool (`ams_id=255`, `tray_id=254`).
Precondition: `assert len(colour) == 6` ("Colour must be a 6 character hex string") — raises
`AssertionError` if not exactly 6 characters (length only, not checked as valid hex). `tray_color`
in the outgoing payload is `colour.upper() + "FF"`. The other four fields
(`tray_info_idx`/`nozzle_temp_min`/`nozzle_temp_max`/`tray_type`) are pulled directly from an
`AMSFilamentSettings` dataclass (e.g. `Filament.BAMBU_PLA_BASIC = ("GFA00", 190, 230, "PLA")` — see
`references/bambulabs_api/bambulabs_api/filament_info.py`).

### print.ams_control

Sends a basic AMS-wide control action.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"ams_control"`. |
| `param` | string | Action to perform. OpenBambuAPI documents `"resume"`, `"reset"`, or `"pause"`. ha-bambulab additionally uses `"done"` (to signal the AMS filament-load/change wizard step is complete) but its client never sends `"reset"` or `"pause"`. bambulabs_api's `resume_filament_action()` only ever sends `"resume"`. |

```json
{"print": {"sequence_id": "0", "command": "ams_control", "param": "resume"}}
```

The three sources' documented `param` enums do not fully agree — `"resume"` is corroborated by
all three, but `"reset"`/`"pause"` (OpenBambuAPI) and `"done"` (ha-bambulab) each appear in only
one source. Since none contradicts the others (each is additive, not a conflicting claim about the
same value), this is presented as a merged enum rather than a flagged discrepancy: treat the full
accepted set as `"resume"`, `"reset"`, `"pause"`, `"done"` pending confirmation from a firmware
source or packet capture.

**Report**

Not documented by any source (marked `TODO` in OpenBambuAPI).

ha-bambulab exposes this as two named templates: `RETRY_LOAD_FILAMENT_TEMPLATE` (`param: "resume"`
— resumes/retries an AMS filament-load operation waiting on user action, e.g. after clearing a
jam) and `DONE_LOAD_FILAMENT_TEMPLATE` (`param: "done"`).

### print.ams_filament_drying

AMS 2 Pro / AMS HT dryer control. Documented only by ha-bambulab; neither OpenBambuAPI nor
bambulabs_api's client covers this command.

**Request**

| Field | Type | Required/Range | Meaning |
|---|---|---|---|
| `sequence_id` | string | — | Request correlation ID. |
| `command` | string | — | Always `"ams_filament_drying"`. |
| `ams_id` | int | required | AMS unit index. |
| `temp` | int | start only; `45`–`85` (`≤ 65` unless the unit is specifically an "AMS HT" model) | Drying target temperature in °C. |
| `cooling_temp` | int | start only; hardcoded `45` | "Must be at least 45 or the command is ignored" (source comment). |
| `duration` | int | start only; `1`–`24` | Drying duration in hours. |
| `humidity` | int | always `0` in this client | Present in the payload but never set by any code path. |
| `mode` | int | `1` = start drying, `0` = stop drying | |
| `rotate_tray` | bool | start only; default `False` | Whether to periodically rotate/index the tray during drying. |

```json
{
  "print": {
    "sequence_id": "0",
    "command": "ams_filament_drying",
    "ams_id": 0,
    "temp": 55,
    "cooling_temp": 45,
    "duration": 4,
    "humidity": 0,
    "mode": 1,
    "rotate_tray": false
  }
}
```

**Report**

Not documented.

Only valid for AMS models whose HA `model` string is `"AMS 2 Pro"` or `"AMS HT"`. Feature gate
`Features.AMS_DRYING_SETTINGS` further restricts availability:

| Model family | `AMS_DRYING_SETTINGS` supported when |
|---|---|
| P2S | firmware ≥ `01.01.50.40` |
| H2C | firmware ≥ `01.01.50.00` |
| all others | not supported |

(Separately, `Features.AMS_DRYING` — presence of AMS drying data/capability at all, as opposed to
this settings command specifically — is available on all models except A1 below fw `01.06.10.33`
and P1 below fw `01.07.50.18`, and unsupported on X1E.)

### print.print_speed

Selects one of the printer's four fixed print-speed presets.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"print_speed"`. |
| `param` | string | Speed preset level, sent as a string digit. Per ha-bambulab's `SPEED_PROFILE` map: `"1"` = silent, `"2"` = standard, `"3"` = sport, `"4"` = ludicrous — matching OpenBambuAPI's own labels of silent/standard/sport/ludicrous exactly. |

**Report**

See generic report envelope.

No explicit model/firmware gating found in any source — assumed universal.

**Client convenience wrapper (bambulabs_api).** `set_print_speed_lvl(speed_lvl=1)` publishes
`{"print": {"command": "print_speed", "param": f"{speed_lvl}"}}` with no range validation of
`speed_lvl` — an out-of-range value (e.g. `5`) is sent to the printer as-is.

### print.gcode_file

Starts printing a bare (non-project) G-code file already present on the printer's own filesystem,
addressed by an absolute path.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"gcode_file"`. |
| `param` | string | Absolute filename/path on the printer's filesystem of the `.gcode` file to print. |

**Report**

See generic report envelope.

**Caveats (OpenBambuAPI).** On some printer models/firmware, two other operations documented
elsewhere on this page must be triggered via this command pointed at a fixed on-printer script,
rather than via their own dedicated commands:
- Calibration: `/usr/etc/print/auto_cali_for_user.gcode` (see `print.calibration` below).
- Filament unload: `/usr/etc/print/filament_unload.gcode` (see `print.unload_filament` below).

### print.gcode_line

Sends one or more raw G-code lines for the printer to execute immediately (not a print job start).
This is the generic raw-G-code channel — several higher-level client operations are implemented
purely by formatting a G-code string and sending it through this same command.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"gcode_line"`. |
| `param` | string | Raw G-code to execute. Multiple commands can be sent in one payload by separating lines with `\n`. |
| `user_id` | string | OpenBambuAPI only: optional caller-supplied identifier. |

```json
{"print": {"sequence_id": "0", "command": "gcode_line", "param": "G28\n"}}
```

**Report**

See generic report envelope.

**G-code operations built on this channel (ha-bambulab):**

- **Free-form G-code** (`send_command` service): `param = f"{data.get('command')}\n"`.
- **Axis jog / homing** (`move_axis` service):
  - `"G28\n"` when `axis == 'HOME'`.
  - Otherwise:
    ```
    M211 S
    M211 X1 Y1 Z1
    M1002 push_ref_mode
    G91
    G1 {axis}{distance}.0 F{speed}
    M1002 pop_ref_mode
    M211 R
    ```
    with `axis` ∈ `{X, Y, Z}`, `distance` (integer, `abs(distance) <= 100`, sign flipped for Y/Z on
    non-CoreXY printers), and `speed` = `900` for Z, `3000` otherwise. Invalid axis or
    `|distance| > 100` is rejected client-side before publishing.
- **Extrude/retract** (`extrude_retract` service): `"M83 \nG0 E{distance}.0 F900\n"`, `distance =
  +10` for extrude / `-10` for retract. Blocked client-side if the active nozzle temperature is
  below 170°C unless `force: true` is passed.
- **AMS RFID read fallback** (only when `Features.AMS_READ_RFID_COMMAND` is unsupported — see
  `print.ams_get_rfid` above): `"M620 R{global_tray_index}\n"`, where `global_tray_index =
  ams_id*4 + slot_id`.

**Further G-code-based convenience wrappers (bambulabs_api).** Temperature-setting
(`set_bed_temperature`/`set_nozzle_temperature`, including a firmware-string-comparison bug), fan
speed (`set_part_fan_speed`/`set_aux_fan_speed`/`set_chamber_fan_speed`, including a float-division
bug), light on/off, bed-height jog, and `auto_home()` are all also implemented as raw G-code sent
through this same `gcode_line` channel — documented in
[`commands-ams-system-camera.md`](commands-ams-system-camera.md) alongside the rest of the
temperature/fan/light command surface, per this project's topic split.

**Validation (bambulabs_api).** `send_gcode(gcode_command, gcode_check=True)` accepts either a
single string or a `list[str]` (joined with `\n` and sent as one command). When `gcode_check` is
`True` (default), every line is validated by `is_valid_gcode()`:
1. Strips everything from the first `;` onward (comment removal), then strips whitespace.
2. If the remaining line is empty, or does not match `^[GM]\d+` (must start with `G` or `M`
   immediately followed by one or more digits, e.g. `G28`, `M104`), the line is rejected.
3. Every whitespace-separated parameter token after the command must match `^[A-Z]-?\d+(\.\d+)?$`
   (a single uppercase letter, optional `-`, one or more digits, optional decimal fraction, e.g.
   `S200`, `Z-1.5`) or the line is rejected.

A failed validation raises `ValueError("Invalid G-code command")` rather than silently dropping
the line.

**Known client pitfall (bambulabs_api).** `set_auto_step_recovery(auto_step_recovery=True)`
publishes `{"print": {"command": "gcode_line", "auto_recovery": true}}` — i.e. it uses the
`gcode_line` command name but supplies an `auto_recovery` boolean field instead of a `param`
G-code string, via the raw `__publish_command` helper rather than the G-code-line helper. This
looks like it is actually trying to invoke the *separate* `print.print_option` command's
`auto_recovery` toggle (documented in `commands-ams-system-camera.md`) but sends the wrong
`command` value while doing so — the payload as coded does not match either command's documented
shape. Flagged here as an *observed client implementation issue*, not a protocol fact.

### print.calibration

Starts the printer's calibration routine(s), selected via a bitmask.

**Caveats:**
- On some printer models/firmware, calibration must instead be triggered via `print.gcode_file`
  pointing at `/usr/etc/print/auto_cali_for_user.gcode` (see above).
- The `option` field is a bitmask: bit 0 (value `1`) = lidar calibration, bit 1 (value `2`) = bed
  levelling, bit 2 (value `4`) = vibration compensation, bit 3 (value `8`) = motor noise
  cancellation. Bits are OR'd together to request multiple steps in one call.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"calibration"`. |
| `option` | int | Bitmask of calibration steps to run: bit 0 = lidar calibration, bit 1 = bed levelling, bit 2 = vibration compensation, bit 3 = motor noise cancellation. |

**Report**

Not documented by any source (marked `TODO` in OpenBambuAPI).

**Client convenience wrapper (bambulabs_api).** `calibration(bed_levelling=True,
motor_noise_cancellation=True, vibration_compensation=True)` builds the same bitmask (`bed_levelling`
→ bit 1 = `2`, `vibration_compensation` → bit 2 = `4`, `motor_noise_cancellation` → bit 3 = `8` —
consistent with OpenBambuAPI's bit layout above) and publishes
`{"print": {"command": "calibration", "option": <bitmask>}}`. With all three parameters at their
defaults (`True`), `option = 2 | 4 | 8 = 14`. Note this wrapper never sets bit 0 (lidar
calibration) — it has no parameter for it at all, so lidar calibration cannot be requested through
this convenience method, only through a raw `print.calibration` call with `option` including `1`.

### print.unload_filament

Unloads the currently loaded filament from the extruder/nozzle. Documented only by OpenBambuAPI.
This is distinct from unloading via `print.ams_change_filament` with `target: 254`/`255` (see
above) — that command targets AMS/external-spool tray selection, whereas this dedicated command
takes no target parameter at all.

**Caveat:** on some printer models/firmware, this must instead be triggered via `print.gcode_file`
pointing at `/usr/etc/print/filament_unload.gcode` (see above).

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"unload_filament"`. |

**Report**

Not documented by the source (report body is marked `// TODO` in the example payload).

### print.project_file

Starts printing a "project" — a plate baked out of a sliced `.3mf` project file — as opposed to a
bare G-code file. This is the command used to kick off ordinary prints sliced with Bambu Studio.

**Request**

| Field | Type | Meaning / Allowed values |
|---|---|---|
| `sequence_id` | string | Request correlation ID. |
| `command` | string | Always `"project_file"`. |
| `param` | string | Path within the project archive to the sliced plate G-code, e.g. `"Metadata/plate_X.gcode"` where `X` is the plate index. ha-bambulab and bambulabs_api both build this exact template, defaulting `X` to `1`. |
| `project_id` | string | Cloud project identifier. Always `"0"` for local (non-cloud-tracked) prints. |
| `profile_id` | string | Cloud slicing-profile identifier. Always `"0"` for local prints. |
| `task_id` | string | Cloud task identifier. Always `"0"` for local prints. |
| `subtask_id` | string | Cloud subtask identifier. Always `"0"` for local prints. |
| `subtask_name` | string | Display name for the print job/subtask. ha-bambulab derives this as `os.path.basename(filepath)`. |
| `file` | string | Filename to print. OpenBambuAPI notes it's "not needed when `url` already specifies a full filepath"; bambulabs_api's wrapper always sends it regardless. |
| `url` | string | Location of the `.3mf` project file, as a URL whose root/protocol varies by storage location: `"file:///mnt/sdcard"` for the printer's own storage, `"ftp:///myfile.3mf"` or `"ftp:///cache/myotherfile.3mf"` for a file on an SD card via the printer's local FTP server. ha-bambulab builds `ftp:///{filepath}` for H2C/H2S/H2D, or `file:///sdcard/{filepath}` for legacy-SD-card families (X1/X1C/X1E/P1P/P1S/A1/A1mini). bambulabs_api's wrapper always builds `f"ftp:///{filename}"` regardless of model. |
| `md5` | string | MD5 checksum of the project file, used by the printer to verify file integrity before printing. |
| `timelapse` | bool | Whether to record a timelapse of this print. |
| `bed_type` | string | Build plate type. OpenBambuAPI/ha-bambulab: always `"auto"` for local prints (auto-detected). bambulabs_api's wrapper instead hardcodes `"textured_plate"` — an actual field-value discrepancy between sources' clients, not just a documentation gap; a caller of bambulabs_api gets a fixed plate type sent regardless of what's physically installed. |
| `bed_levelling` / `bed_leveling` | bool | Whether to run bed levelling calibration before printing. **Note the field name itself varies by source's spelling**: OpenBambuAPI's table (transcribed from its own source) uses the British double-L spelling `bed_levelling`; both ha-bambulab and bambulabs_api use the single-L `bed_leveling`. Two of three sources agree on `bed_leveling`; treat that as the more likely wire spelling, but this is not independently confirmed by a packet capture. |
| `flow_cali` | bool | Whether to run flow-rate calibration before printing. |
| `vibration_cali` | bool | Whether to run vibration compensation calibration before printing. |
| `layer_inspect` | bool | Whether to enable first-layer inspection during the print. |
| `ams_mapping` | array of int (OpenBambuAPI's documented fixed 5-element right-aligned encoding) or comma-separated-string-derived list (ha-bambulab, template default `[0]`, only set when `use_ams=True`) | Maps the project's sliced filament slots to physical AMS trays. Full encoding documented in [`commands-ams-system-camera.md`](commands-ams-system-camera.md#ams-mapping-configuration-ams_mapping), including a note on this cross-source variance. |
| `use_ams` | bool | Whether to source filament from the AMS for this print (vs. the external/manual spool holder). |
| `skip_objects` | array of int or null | bambulabs_api's wrapper only: embeds the skip-list directly in the `project_file` payload (see `print.skip_objects` in `commands-ams-system-camera.md` for the equivalent standalone command). Passed through as `None` if the caller passed `None` **or** an empty list (`[]` is falsy — the wrapper explicitly rewrites an empty-but-non-`None` list to `None`); a non-empty list passes through unchanged. Not documented by either other source as a `project_file` field. |

```json
{
  "print": {
    "sequence_id": 0,
    "command": "project_file",
    "param": "Metadata/plate_1.gcode",
    "url": "ftp:///my_model.3mf",
    "bed_type": "auto",
    "timelapse": false,
    "bed_leveling": true,
    "flow_cali": true,
    "vibration_cali": true,
    "layer_inspect": true,
    "use_ams": false,
    "ams_mapping": [0],
    "subtask_name": "my_model.3mf",
    "profile_id": "0",
    "project_id": "0",
    "subtask_id": "0",
    "task_id": "0"
  }
}
```

**Report**

See generic report envelope.

**Client convenience wrapper (bambulabs_api).** `start_print_3mf(filename, plate_number,
use_ams=True, ams_mapping=[0], skip_objects=None, flow_calibration=True)` publishes with
`sequence_id` hardcoded to `"10000000"` (see the preamble note on `sequence_id`), `bed_leveling`
and `vibration_cali` always `True` (not configurable via this method), `layer_inspect` always
`False`, and `param` built either from `f"Metadata/plate_{int(plate_number)}.gcode"` if
`plate_number` is an `int`, or passed through **verbatim** if the caller already supplied a
non-`int` (i.e. string) value.

---

## Source

- `docs/OpenBambuAPI/local-mqtt/commands-upgrade-and-print.md` (merged as the base for this page),
  citing `references/OpenBambuAPI/mqtt.md` lines 396-859.
- `docs/ha-bambulab/local-mqtt/commands.md` (per-model/firmware-version gating detail, additional
  fields, and G-code-channel derivations folded in throughout), citing:
  - `references/ha-bambulab/custom_components/bambu_lab/pybambu/commands.py` (full file, lines 1-172)
  - `references/ha-bambulab/custom_components/bambu_lab/pybambu/const.py`: `Features` `IntEnum`
    (lines 40-68), `SPEED_PROFILE` dict (lines 192-197), `AMS_DRYING_MODELS`/`AMS_MODELS` (lines
    213-223)
  - `references/ha-bambulab/custom_components/bambu_lab/pybambu/models.py`:
    `BambuLabDevice.supports_feature` (~lines 157-308), `SpeedProfile.SetSpeed` (~lines 3185-3193)
  - `references/ha-bambulab/custom_components/bambu_lab/pybambu/utils.py` — `upgrade_template`
    (~lines 414-431)
  - `references/ha-bambulab/custom_components/bambu_lab/coordinator.py` —
    `_handle_service_call_event` and per-service handlers (~lines 244-718)
  - `references/ha-bambulab/custom_components/bambu_lab/button.py` — full file
- `docs/bambulabs_api/local-mqtt/commands.md` (known client pitfalls and convenience-wrapper
  callouts folded in throughout), citing `references/bambulabs_api/bambulabs_api/mqtt_client.py`:
  - `set_temperature_support` (lines 25-31), `is_valid_gcode` (lines 34-57)
  - `__publish_command` (lines 424-438), `start_print_3mf` (lines 467-514)
  - `skip_objects` (lines 535-552), `stop_print`/`pause_print`/`resume_print` (lines 574-603)
  - `__send_gcode_line`/`send_gcode` (lines 605-638)
  - `set_auto_step_recovery` (lines 819-832), `set_print_speed_lvl` (lines 834-846)
  - `set_printer_filament` (lines 880-914)
  - `load_filament_spool`/`unload_filament_spool`/`resume_filament_action` (lines 916-966)
  - `calibration` (lines 968-995)
  - `info_get_version`/`request_firmware_history`/`pushall` (lines 311-368)
  - `new_printer_firmware`/`upgrade_firmware`/`downgrade_firmware` (lines 1131-1214)
  - `references/bambulabs_api/bambulabs_api/filament_info.py` — `AMSFilamentSettings`, `Filament` enum
