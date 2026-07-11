# Unsolicited (or Semi-Solicited) Reports

Most of the local MQTT protocol follows a request/report pattern (see [`connection.md`](connection.md)
§6 for the general envelope shape): the client publishes a command with a `sequence_id`, and the
printer replies with a matching report. The messages on this page are different — the printer emits
them on its own initiative (as state changes or as log/telemetry events occur), rather than strictly
in direct response to a specific request. They are "semi-solicited" in the sense that a client can
nudge some of them into appearing sooner or in full (e.g. by sending `pushing.pushall` — see
`connection.md` §12 for that flow, and its `pybambu`/`bambulabs_api` client-side variants), but the
printer will also emit them unprompted during normal operation.

This page is carried forward from the OpenBambuAPI reference, which is the only one of the three
vendored sources to document this "unsolicited push" behavior explicitly; it is not merged with
anything from `ha-bambulab` or `bambulabs_api`.

## print.push_status

The printer's main status push — this is the message that carries almost the entire live device
state (print progress, temperatures, AMS state, fan speeds, HMS errors, etc.).

Behavior differs by hardware:

- **X1 series**: every `push_status` report is a complete snapshot of the full status object.
- **P1 series**: for performance reasons, a `push_status` report normally contains only the fields
  that changed since the previous report (a delta), not the full object. A client can force a complete
  snapshot by sending the `pushing.pushall` request.

The full field-by-field schema of this status object is documented separately at
[`state-schema/overview.md`](state-schema/overview.md) — this page only covers the push's
trigger/cadence behavior, not its contents. For the command-side counterparts that request/consume
this data, see [`commands-print-and-upgrade.md`](commands-print-and-upgrade.md).

## mc_print.push_info

A free-form log-line push: the printer reports internal log/telemetry lines as they occur under the
`mc_print` topic key with `command: "push_info"`. The line contents end up in the `param` field as a
string. Like `push_status`, a client can request re-delivery via `pushing.pushall`.

Generic shape:

```json
{
  "mc_print": {
    "command": "push_info",
    "param": "{log line string}",
    "sequence_id": "{sequence id}"
  }
}
```

Because `param` is just a string, the printer uses several distinct message formats within it for
different kinds of events. The formats documented in the source are:

| `param` pattern | Meaning | Example |
|---|---|---|
| `[LINK] GcodeLine (N) l=L from HHMM ok: {gcode}` | Echoes a raw G-code line the printer executed, with an internal line counter/offset | `[LINK] GcodeLine (8) l=15 from 0600 ok: M106 P2 S255` |
| `[BMC] M900 KX.XXXX, LX.XXXXX, MX.XXXXX` | Reported after a LIDAR-based pressure-advance calibration; the `K`/`L`/`M` values are the calibrated pressure-advance parameters | `[BMC] M900 K0.0250, L1.02030, M0.03500` |
| `[AMS][TASK]amsX temp:XX.X;humidity:XX%;humidity_idx:X` | Raw AMS humidity telemetry for AMS unit `X`: temperature reading, raw humidity percentage, and a discretized humidity index/level | `[AMS][TASK]ams0 temp:18.4;humidity:30%;humidity_idx:4` |

Full examples from the source:

```json
{
  "mc_print": {
    "command": "push_info",
    "param": "[LINK] GcodeLine (8) l=15 from 0600 ok: M106 P2 S255 \n\n",
    "sequence_id": "107"
  }
}
```

```json
{
  "mc_print": {
    "command": "push_info",
    "param": "[BMC] M900 KX.XXXX, LX.XXXXX, MX.XXXXX",
    "sequence_id": "2004"
  }
}
```

```json
{
  "mc_print": {
    "command": "push_info",
    "param": "[AMS][TASK]ams0 temp:18.4;humidity:30%;humidity_idx:4",
    "sequence_id": "83"
  }
}
```

The AMS humidity telemetry line above overlaps in subject matter with the structured AMS state fields
documented in [`commands-ams-system-camera.md`](commands-ams-system-camera.md); this free-form
`mc_print.push_info` line is a raw log echo, not the structured AMS report itself.

## Source

- `docs/OpenBambuAPI/local-mqtt/unsolicited-reports.md`

Underlying reference file cited by that per-repo doc:

- `references/OpenBambuAPI/mqtt.md` lines 859-1145.
