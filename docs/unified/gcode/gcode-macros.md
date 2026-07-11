# G-code Macros and Custom Commands

Every print job Bambu Studio/Orca Slicer generates for a Bambu Lab printer is a plain G-code (or
3MF-embedded G-code) file, but the firmware only accepts files built around a small set of custom
conventions layered on top of standard G-code. This is a *print-file* API surface — instructions
baked into the file itself and interpreted by the printer's firmware as it prints — distinct from
the network-facing MQTT/HTTP APIs documented elsewhere in this documentation. It has two parts:

- **Header blocks** — three guarded comment regions at the top of the file that the firmware
  parses before it will accept the job at all.
- **Custom/extended G-codes and M-codes** — Bambu-specific commands (and Bambu-specific extensions
  to standard commands) that the slicer emits inline in the G-code body to drive AMS filament
  handling, calibration, sensors, lighting, the toolhead camera, and on-screen status messages.
  Several of these commands are stitched together into reusable named snippets ("macros") that the
  slicer inserts as a unit — e.g. the whole AMS load/unload sequence.

Firmware conventions aside, several of these same codes also show up as the payload of a single
network command — `print.gcode_line` — sent over local MQTT by clients that want to trigger one
G-code directly rather than embedding it in a whole print file. See
[Sending G-code via the Local API](#sending-g-code-via-the-local-api) near the end of this page for
a worked set of examples of that pattern, and
[`../security/x509-certificate-auth.md`](../security/x509-certificate-auth.md) for how `gcode_line`'s
`param` field gets transformed (`param_enc`) and signed when sent over local MQTT post-January-2025
firmware.

## Summary Table

| Code / Block | One-line description |
|---|---|
| `HEADER_BLOCK_START`/`END` | Guards general print/slicer metadata comments at the top of the file. |
| `CONFIG_BLOCK_START`/`END` | Guards a dump of the slicer's print-settings config as `key = value` comment lines. |
| `EXECUTABLE_BLOCK_START`/`END` | Guards the actual G-code instructions the firmware executes. |
| AMS unload (macro) | Named sequence that homes X, cuts and retracts filament, and hands control back via `M620`/`M621`. |
| AMS load (macro) | Named sequence that homes X, tool-changes into a tray, purges/primes the new filament, and wipes the nozzle. |
| Manual axis move X/Y/Z (macro) | UI-triggered relative single-axis jog wrapped in reference-mode push/pop and feedrate-limit guards. |
| Manual E move (macro) | UI-triggered relative extruder-only jog. |
| Model scan for first layer (macro) | Triggers a first-layer camera/lidar scan and waits on it. |
| `G28` | Home axes; Bambu extension adds `Z P0 T300` for reduced-precision, high-temperature-tolerant Z homing. |
| `G29` | Bed leveling family; Bambu does not follow Marlin's G29. `G29.2` toggles/loads ABL; bare `G29 A1 ...` performs bed probing. |
| `G39.4` | Fires a canned build-plate-detection routine. |
| `G380` | Probe-target style move used for nozzle wiping/build-plate-overhang cleaning and end-stop avoidance. |
| `G392` | Appears to toggle clog detection on/off around initial bed heating. |
| `M73.2` | Resets/rescales the "time remaining" progress magnitude shown on screen. |
| `M106` | Sets fan speed (part cooling / aux / chamber fan, selected by `P`). |
| `M109` | Wait-for-nozzle-temperature; Bambu firmware also updates the screen to show "Heating". |
| `M400` | "Finish moves" / flush the motion queue; Bambu extension adds `S`/`P` sleep arguments. |
| `M620` | Opens an AMS-related conditional branch / issues AMS calibrate, refresh, select-tray, and remap commands. |
| `M620.1` | Sets extrusion feedrate/temperature parameters consumed by a following `T` tool change. |
| `M620.3` | Toggles filament tangle detection. |
| `M620.10` | Sets long-retraction extrusion parameters used around a `T` tool change. |
| `M620.11` | Performs the long-retraction-on-cut retract/prime around a `T` tool change. |
| `M621` | Closes the conditional branch opened by matching `M620`. |
| `M622` | Opens a flag-conditional branch based on the last `M1002 judge_flag` result. |
| `M622.1` | Enables/disables a setting used just before dynamic extrusion (`M9833`/`M9833.2`). |
| `M623` | Closes the conditional branch opened by `M622`. |
| `M630` | Used early in "reset machine status"; purpose not fully understood. |
| `M960` | Controls toolhead logo light (`S5`) and nozzle light (`S4`). |
| `M971` | Takes a photo (timelapse capture). |
| `M973` | Scanner/camera-stream control: enable/perform scan, start camera stream, disable scanner. |
| `M975` | Turns on vibration suppression/compensation. |
| `M976` | Triggers a model/hotbed scan (first-layer inspection, pre-print hotbed scan). |
| `M981` | Enables/disables the "spaghetti" (print-failure) detector. |
| `M982.2` | Turns on stepper "cog noise reduction". |
| `M991` | Notifies the firmware/UI of a layer-change event (and possibly end-of-timelapse). |
| `M1002` | Multi-purpose UI/state command: screen action codes, filament-type notification, and flag evaluation for `M622`. |
| `M1003` | Enables/disables power-loss recovery. |
| `M1006` | Plays a tune using the stepper motor coils as a speaker. |
| `M1007` | Used around filament-change/clog-detect sequencing; exact purpose unclear. |
| `M9833.2` | Runs right after disabling clog detection near the start of the file; purpose unclear. |
| `T` (tool change) | Selects/changes the active AMS filament slot (or a special sentinel slot), running the firmware's internal load/unload/purge choreography. |

## Header Blocks

Bambu print files require three specially delimited comment regions near the top of the file.
Firmware parses these before starting the job; if the required blocks are missing or malformed,
the printer refuses the job and the screen shows an "Unzip" message instead of printing.

| Block | Start guard | End guard | Contents |
|---|---|---|---|
| Header block | `HEADER_BLOCK_START` | `HEADER_BLOCK_END` | General print/slicer metadata comments. |
| Config block | `CONFIG_BLOCK_START` | `CONFIG_BLOCK_END` | A dump of slicer print-settings, one `key = value` pair per comment line. |
| Executable block | `EXECUTABLE_BLOCK_START` | `EXECUTABLE_BLOCK_END` | The actual G-code instructions that get executed. |

### Config Block Example

The config block is a flat list of commented `key = value` settings copied from the slicer profile.
An excerpt:

```
; CONFIG_BLOCK_START
; accel_to_decel_enable = 1
; accel_to_decel_factor = 50%
```

| Key | Example value | Meaning |
|---|---|---|
| `accel_to_decel_enable` | `1` | Whether acceleration-to-deceleration behavior is enabled. |
| `accel_to_decel_factor` | `50%` | Ratio used for that acceleration-to-deceleration behavior. |

(This excerpt only shows these two keys; the full config block in a real print file contains
many more slicer settings following the same `key = value` comment format.)

## Macros

These are named, reusable G-code snippets the slicer assembles from the custom commands below.
They are documented here as units because each is treated as a single logical operation, even
though it expands to many individual lines.

### AMS Unload

Ejects/retracts the currently loaded filament back into the AMS. Sequence, in order:

1. `M620 S255` — opens an AMS branch (guarded; skipped entirely if AMS is disabled), using the
   constant `255` that has represented "unload at end of print" since the earliest AMS firmware.
2. `M104 S250` — pre-heats the nozzle to 250 C in preparation for retraction.
3. `G28 X` — homes the X axis.
4. A `G91`/`G1 Z3.0 F1200`/`G90` hop — relative-mode lift the nozzle 3 mm, back to absolute mode.
5. `G1 X70` then `G1 Y245` then `G1 Y265 F3000` — position the toolhead near the AMS/purge area.
6. `M109 S250` — wait until the nozzle actually reaches 250 C.
7. `G1 X120`, `G1 X20 Y50`, `G1 Y-3` — further positioning moves.
8. `T255` — the tool-change sentinel that tells the firmware to cut and retract the filament back
   into the AMS.
9. `M104 S25` — drop the nozzle target temperature way down (idle/cool).
10. `G1 X165`, `G1 Y245` — move away from the AMS/purge area.
11. Another `G91`/`G1 Z-3.0 F1200`/`G90` hop — lower the nozzle back down.
12. `M621 S255` — closes the branch opened by the matching `M620 S255`.

### AMS Load

Loads a new filament tray and primes it. Sequence, in order:

1. `M620 S[next_tray_index]` — opens an AMS branch keyed to the tray about to be loaded.
2. `M104 S250` — pre-heat nozzle to 250 C.
3. `G28 X` — home X.
4. `G91`/`G1 Z3.0 F1200`/`G90` — lift 3 mm.
5. `G1 X70`, `G1 Y245`, `G1 Y265 F3000` — position near AMS.
6. `M109 S250` — wait for 250 C.
7. `G1 X120`, `G1 X20 Y50`, `G1 Y-3` — further positioning.
8. `T[next_tray_index]` — tool-change to the target AMS tray, running the firmware's internal
   feed/load choreography.
9. `G1 X54`, `G1 Y265` — position at the purge point.
10. `M400` — wait for motion to finish.
11. `M106 P1 S0` — part-cooling fan off.
12. `G92 E0` then `G1 E40 F200` — zero the extruder axis and extrude 40 mm to feed filament to the
    nozzle.
13. `M400` — wait for motion to finish.
14. `M109 S[new_filament_temp]` — heat to (and wait for) the new filament's target temperature.
15. `M400` — wait again.
16. `M106 P1 S255` — part-cooling fan to full.
17. `G92 E0` then `G1 E5 F300` — small additional purge extrusion.
18. `M400` — wait for motion.
19. `M106 P1 S0` — fan off again.
20. A wipe sequence of back-and-forth `G1 X…` moves at varying feedrates (`F9000`–`F15000`) to
    clean the nozzle tip after purging.
21. `G1 X165`, `G1 Y245` — move away.
22. `G91`/`G1 Z-3.0 F1200`/`G90` — lower nozzle back down.
23. `M621 S[next_tray_index]` — closes the branch opened by the matching `M620`.

### Manual Axis Move (X, Y, or Z)

Used when the user jogs a single axis from the on-screen/app UI:

```gcode
M211 S
M211 X1 Y1 Z1
M1002 push_ref_mode
G91
G1 X# F#
M1002 pop_ref_mode
M211 R
```

`M211` here is used to save (`S`), set (`X1 Y1 Z1`), and restore (`R`) software-endstop state around
the jog. `M1002 push_ref_mode` / `M1002 pop_ref_mode` bracket the move to save/restore whatever
"reference mode" the firmware was in. The actual move is a single relative-mode (`G91`) `G1` on the
requested axis with a caller-supplied distance and feedrate (`X#`/`Y#`/`Z#`, `F#`) — the pattern
shown uses `X#` but the same shape applies with `Y#` or `Z#` substituted for a Y or Z jog.

### Manual E Move

Used when the user jogs the extruder from the UI:

```gcode
M83
G0 E# F#
```

`M83` puts the E axis into relative mode (independent of the X/Y/Z positioning mode), then a single
`G0` move extrudes/retracts by a caller-supplied amount `E#` at feedrate `F#`.

### Model Scan for First Layer

```gcode
M976 S1 P1
M400 P100
```

Triggers the first-layer scan (`M976 S1 P1`, see the `M976` entry below) and then waits
approximately 100 ms (`M400 P100`) for it to complete before continuing.

## Custom G-codes

### G28

Standard Marlin home-axes command. Bambu adds parameters for a faster, lower-precision Z home that
tolerates higher temperatures:

| Example | Meaning |
|---|---|
| `G28 Z P0 T300` | Home Z with reduced precision (`P0`), permitting up to 300 C nozzle temperature during the home. |

### G29

Bambu's G29 family does not follow Marlin's standard G29 (bed-leveling grid probe) semantics.

| Example | Meaning |
|---|---|
| `G29.2 S0` | Turn off Automatic Bed Leveling (ABL). |
| `G29.2 S1` | Turn ABL on — likely also enables recording collision height and/or loads a saved calibration. |
| `G29 A1 X-1.4281 Y82.682 I67.984 J98.7461` | Likely performs bed probing at the given coordinates/parameters; observed guarded by the `g29_before_print_flag` (see `M1002 judge_flag`). |

### G39.4

Fires a built-in build-plate-detection routine. Typically appears guarded by a conditional flag and
followed by `M400` to wait for it to finish. It is expected that Automatic Bed Leveling has already
been turned off (via `G29.2 S0`) before this runs.

### G380

Believed to be Bambu's variant of Marlin's `G38` ("Probe Target"). Used for moves that stop early
on a physical trigger — e.g. the nozzle rubbing against the build plate/overhang during a cleaning
pass, and for an "avoid end stop" homing-safety sequence.

| Parameter | Meaning |
|---|---|
| `Z` (or other axis letter) | Axis being probed/zeroed, and the direction of travel for that probe. |
| `F` | Feedrate. |
| `S` | Bambu-specific probe-mode flag; meaning not confirmed. Two known values: `S2` and `S3`. |

Example from a nozzle-wipe/cleaning sequence:

```gcode
G0 X90 Y-4 F30000
G380 S3 Z-5 F1200
G1 Z2 F1200
G1 X91 F10000
G380 S3 Z-5 F1200
G1 Z2 F1200
```

`S2` is only observed in one place, an early-startup "avoid end stop" sequence where the head moves
up, then down, then back up slightly:

```gcode
;=====avoid end stop =================
G91
G380 S2 Z30 F1200
G380 S3 Z-20 F1200
G1 Z5 F1200
G90
```

### G392

| Example | Meaning |
|---|---|
| `G392 S0` | Appears to *toggle* clog detection — comments in generated files describe this same call as both enabling and disabling clog detection depending on when it runs. Observed placed right after initial bed heating, before the "avoid end stop" and "reset machine status" sequences. |

## Custom M-codes

### M73.2

| Example | Meaning |
|---|---|
| `M73.2 R1.0` | Resets the magnitude/scale used for the "time remaining" estimate on screen. |

### M106

Standard fan-speed command; Bambu uses the `P` index to select which fan:

| Command | Meaning |
|---|---|
| `M106 P1 S0-255` | Part-cooling fan speed, 0 (off) to 255 (100%). |
| `M106 P2 S0-255` | Auxiliary fan speed, 0-255. |
| `M106 P3 S0-255` | Chamber fan speed, 0-255. |

### M109

Standard "wait for nozzle temperature" command. Bambu's firmware additionally updates the on-screen
status to show "Heating" while the wait is in progress.

### M400

Standard "finish current moves"/flush-motion-queue command. Marlin does not define arguments for
it; Bambu's firmware accepts:

| Example | Meaning |
|---|---|
| `M400 S#` | Sleep for approximately `#` seconds after the queue flushes. |
| `M400 P300` | Sleep for approximately `#` milliseconds (`300` ms in this example) after the queue flushes. `S` and `P` can likely be combined. |

### M620

Opens AMS-related branches and issues direct AMS actions.

| Command | Meaning |
|---|---|
| `M620 C#` | Calibrate the AMS unit identified by index `#`. |
| `M620 R#` | Refresh AMS state for tray index `#`. |
| `M620 P#` | Select the AMS tray at index `#`. |
| `M620 M` | Enable filament-slot remapping; commented `;enable remap` in generated files, run only once, before the first `M620` in the file. |
| `M620 S#` | Opens a conditional branch: if "Enable AMS" is unchecked in the slicer, everything up to the matching `M621 S#` is skipped. In practice this has only been seen in the end-of-print unload sequence (`machine_end_gcode`) since at least the 2022-11-03 firmware/slicer generation. `#` is `255` for non-H2D end-of-print unload (a constant carried over from the earliest AMS code); on H2D, `#` is `65535` or `65279` (which is `65535 - 256`), both hardcoded in the machine-end template. |
| `M620 S#A` | Opens a conditional branch like `M620 S#`, but with a trailing `A`. Used for in-print filament changes rather than the final end-of-print unload. The exact effect of the `A` suffix, and its interaction with the `T` commands inside the branch (e.g. `T1000` appearing outside the branch while `T255` appears inside the matching one), is not confirmed — including whether it branches differently when the intended filament is already loaded, or when external (non-AMS) filament is loaded. |

### M620.1

| Example | Meaning |
|---|---|
| `M620.1 E F[old_filament_e_feedrate] T{nozzle_temperature_range_high[previous_extruder]}` | Sets extrusion feedrate/temperature parameters that a following `T` tool change will use. Appears both before and after `T` during filament changes, and shortly after `T` during the initial load. |
| `M620.1 X# Y# F# P<0/1/2>` | Commented "get travel path for change filament" in generated files; observed used with AMS on X1-class printers. |

### M620.3

| Example | Meaning |
|---|---|
| `M620.3 W1` | Turns on filament-tangle detection (commented `=== turn on filament tangle detection===`). |

### M620.10

| Example | Meaning |
|---|---|
| `M620.10 A0 F[old_filament_e_feedrate]` | Run just before a `T` tool change during a filament change (not during initial load or unload). Introduced alongside the "long retraction" feature. |
| `M620.10 A1 F[new_filament_e_feedrate] L[flush_length] H[nozzle_diameter] T[nozzle_temperature_range_high]` | Run shortly after a `T` tool change during a filament change. |

### M620.11

Introduced alongside the "long retraction when cut" feature.

| Example | Meaning |
|---|---|
| `M620.11 S1 I[previous_extruder] E-{retraction_distances_when_cut[previous_extruder]} F1200` | Run before a tool change if the currently loaded filament has long-retraction-on-cut enabled. |
| `M620.11 S1 I[previous_extruder] E{retraction_distances_when_cut[previous_extruder]} F{old_filament_e_feedrate}` | Run after a tool change if the *previous* filament had long-retraction-on-cut enabled. |
| `M620.11 S0` | Run before and after a tool change when the filament being unloaded does not have long-retraction-on-cut enabled. |
| `M620.11 S1 I# E# F#` | Observed with no apparent effect. `I` always matches the tray number of the enclosing `M620 S#` branch, though it is not confirmed whether this is enforced by firmware. |

### M621

| Command | Meaning |
|---|---|
| `M621 S#` | Closes the branch opened by the matching `M620 S#`. |
| `M621 S#A` | Closes the branch opened by the matching `M620 S#A`. |

### M622

Branches based on the outcome of the most recent flag evaluated by `M1002 judge_flag` (see below).

| Command | Meaning |
|---|---|
| `M622 J1` | If the last judged flag was true, continue executing; otherwise skip until the matching `M623`. |
| `M622 J0` | If the last judged flag was false, continue executing; otherwise skip until the matching `M623`. |

### M622.1

| Example | Meaning |
|---|---|
| `M622.1 S0` | Always run immediately before dynamic extrusion (`M9833`). |
| `M622.1 S1` | Commented "for prev firmware, default turned on"; appears to (re-)enable whatever setting is normally already on. |

### M623

| Command | Meaning |
|---|---|
| `M623` | Closes the conditional branch opened by `M622`. |

### M630

| Example | Meaning |
|---|---|
| `M630 S0 P0` | Used early during the "reset machine status" sequence; specific purpose not confirmed. |

### M960

Toolhead LED control, selected by `S`:

| Command | Meaning |
|---|---|
| `M960 S5 P0` / `M960 S5 P1` | Turn the toolhead logo light off (`P0`) or on (`P1`). |
| `M960 S4 P0` / `M960 S4 P1` | Turn the nozzle light off (`P0`) or on (`P1`). |

### M971

Takes a photo, used for timelapse capture. No documented parameters.

### M973

Scanner/camera control:

| Command | Meaning |
|---|---|
| `M973 S1` | Likely enables the scanner. |
| `M973 S2 P16000` | Likely performs a scan (parameter possibly a duration/resolution setting). |
| `M973 S3 P1` | Starts the camera stream. |
| `M973 S4` | Disables the scanner. |

### M975

| Example | Meaning |
|---|---|
| `M975 S1` | Turns on vibration suppression/compensation. Observed run many times through a file, suggesting something else may periodically reset it. |

### M976

| Command | Meaning |
|---|---|
| `M976 S1 P1` | First-layer scan. |
| `M976 S2 P1` | Hot-bed scan performed before printing starts. |

### M981

| Command | Meaning |
|---|---|
| `M981 S0 P20000` | Disables the "spaghetti" (print-failure) detector. |
| `M981 S1 P20000` | Enables the "spaghetti" detector. |

### M982.2

| Example | Meaning |
|---|---|
| `M982.2 S1` | Turns on stepper "cog noise reduction" (commented as such in generated files). |

### M991

| Command | Meaning |
|---|---|
| `M991 S0 P{layer_num}` | Commented "notify layer change" — informs the firmware/UI of the current layer number. |
| `M991 S0 P-1` | Commented "end timelapse at safe pos" in generated files, though that description is doubted as accurate. |

### M1002

Multi-purpose command used for on-screen status/state signaling and for evaluating named boolean
flags consumed by `M622`.

| Form | Meaning |
|---|---|
| `M1002 gcode_claim_action : 0` | Displays a status message on screen; `0` likely clears the message. Other known action codes (see the [Bambu Lab forum G-code thread](https://forum.bambulab.com/t/bambu-lab-x1-specific-g-code/666)): `1` auto bed leveling, `2` heatbed preheating, `4` changing filament, `5` `M400 U1` pause. |
| `M1002 set_filament_type:TYPE` | Likely updates the displayed filament type. `TYPE` observed values include `UNKNOWN`, `PETG`, `PLA`, `TPU-AMS`, `TPU`, among others. |
| `M1002 judge_flag FLAGNAME` | Evaluates a named condition, consumed by a following `M622`. |

Known `FLAGNAME` values for `judge_flag`:

| Flag name | Meaning |
|---|---|
| `build_plate_detect_flag` | Whether build-plate detection is enabled. |
| `g29_before_print_flag` | Whether automatic bed leveling (G29) should run before print. |
| `extrude_cali_flag` | Whether "Flow Dynamics Calibration" was enabled when starting the print. |
| `filament_need_cali_flag` | Purpose not confirmed. |
| `timelapse_record_flag` | Whether timelapse recording is enabled for this print. |
| `g39_3rd_layer_detect_flag` | Purpose not confirmed beyond the name (third-layer detection via G39). |

### M1003

| Command | Meaning |
|---|---|
| `M1003 S0` | Disables power-loss recovery. |
| `M1003 S1` | Enables power-loss recovery. |

### M1006

Plays a tune by driving the stepper motor coils as a speaker. If the printer is configured not to
play sounds, the command is presumably a no-op. Parameters come in note/duration/next-note-delay
triplets per axis-like letter group; example line:

| Example |
|---|
| `M1006 A44 B20 L100 C39 D20 M100 E48 F20 N100` |

The exact per-letter parameter meaning is not spelled out beyond this example.

### M1007

| Example | Meaning |
|---|---|
| `M1007 S0` | Purpose not confirmed. Observed as the second command following clog-detect disable, e.g. during a filament change. |
| `M1007 S1` | Observed run before printing begins, following a filament change and shortly after initialization. |

### M9833.2

| Example | Meaning |
|---|---|
| `M9833.2` | Runs right after clog detection is turned off near the start of the file; purpose not confirmed. |

## Tool Change (T)

`T` is the standard multi-extruder/multi-material tool-change command, heavily extended by Bambu
to drive the AMS.

| Form | Meaning |
|---|---|
| `T255` (also `T65535` on H2D) | Sentinel used only during the tool change that runs when the AMS is unloaded at the end of a print; causes the firmware to cut filament and have the AMS retract it. |
| `T1000` | Sentinel observed used twice, only during startup, in a sequence that also enables vibration compensation and switches to relative-E mode: `M975 S1` (vibration compensation on) → `G90` (absolute positioning) → `M83` (E axis relative) → `T1000`. Its exact effect — including behavior when filament is or isn't already loaded — is not confirmed. |
| `T#` (tray index) | Normal AMS tool change to the filament tray at zero-indexed slot `#` (the GUI and the 3MF's `slice_info.config` display/list trays one-indexed). Runs an internal sequence of canned actions: cutting filament, moving to the purge location, having the AMS retract the current filament, and coordinating AMS and extruder motors with sensor feedback (e.g. retrying filament load up to 3 times before erroring). |

Operational notes on `T`:

- If a bare `M17` (enable steppers) hasn't been issued since the steppers were last disturbed, a
  `T` tool change will freeze.
- A `T` command can freeze if the surrounding setup isn't exactly right; when this happens the
  printer lets the user press stop/cancel, but the print never actually cancels and a power cycle
  is required. It's not confirmed exactly which setup commands are mandatory to avoid this.

## Sending G-code via the Local API

A single G-code line (or several lines joined with `\n`) can be sent directly to the printer
without embedding it in a print file, using the `print.gcode_line` command over local MQTT:

```json
{"print": {"sequence_id": "0", "command": "gcode_line", "param": "<gcode text>"}}
```

`param` can hold either one command or a `\n`-joined batch of several commands — the whole string
is dispatched as a single `gcode_line` call.

The subsections below map common actions to the raw G-code text they correspond to, using the
commands documented above.

### Fan speed → `M106`

Sending `M106 P{fan_num} S{speed}` sets fan speed, using the same `P1`/`P2`/`P3` =
part/aux/chamber convention documented above. `speed` is `0`–`255`. When computing `speed` from a
`0.0`–`1.0` fraction, scale it by multiplying by `255` (`round(255 * fraction)`) — dividing
produces out-of-range, incorrect values.

### Homing → `G28`

A bare `G28` (no parameters) homes all axes using the firmware's standard homing routine. This is
distinct from the reduced-precision, high-temperature-tolerant `G28 Z P0 T300` extension used
internally by the AMS load/unload macros documented above, which is not required for a
general-purpose home command.

### Direct bed/nozzle height move → `G90` / `G0 Z{height}`

Switching to absolute positioning and issuing a single `G0 Z{height}` move repositions the bed
relative to the nozzle: `0` is the bed at the nozzle tip, and `256` is the bed at the bottom of the
printer. This is a simpler, unguarded absolute-mode move, distinct from the Manual Axis Move macro
documented above, which is relative-mode (`G91`), feedrate-limited, and wrapped in
`M211`/reference-mode guards for UI-driven jogging.

### Nozzle/bed temperature → `M104`/`M109`/`M140`/`M190`

Setting a target temperature can either fire-and-forget (`M104 S{temperature}` for the nozzle,
`M140 S{temperature}` for the bed) or set-and-wait (`M109 S{temperature}` / `M190 S{temperature}`,
matching the firmware's own `M109` "Heating" screen update noted above). Which pair is used depends
on firmware version — recent firmware uses the set-and-wait forms by default, while older firmware
uses the fire-and-forget forms. As a safety measure against long blocking waits, a low-temperature
target (below roughly 60 C for the nozzle, 40 C for the bed) is normally not sent as a waiting
command unless explicitly overridden.

### Lighting → `M960` or a dedicated command

The toolhead logo and nozzle lights can be controlled either via G-code (`M960 S5 P0/1` for the
logo light, `M960 S4 P0/1` for the nozzle light, as documented above) or via a dedicated
`system.led_mode` command sent outside of `gcode_line`:

| Payload | Effect |
|---|---|
| `{"system": {"led_mode": "off"}}` | Turn light off. |
| `{"system": {"led_mode": "on"}}` | Turn light on. |

### Constructing and validating raw G-code lines

When building G-code text to send via `gcode_line`, a line is well-formed if:

1. After stripping any `;`-prefixed comment and surrounding whitespace, it starts with `G` or `M`
   immediately followed by one or more digits (e.g. `G28`, `M104`). Dotted extended command names
   (`M620.1`, `M620.10`, `M620.11`, `M622.1`, `M9833.2`) satisfy this by their leading digits and
   are valid.
2. Every parameter token after the command name is a single uppercase letter, an optional `-`
   sign, and one or more digits with an optional decimal fraction (e.g. `S200`, `Z-1.5`, `X10`).

Note that several firmware-accepted forms documented above use a bare letter parameter with **no**
trailing digit — `G28 X` (used in the AMS Unload/Load macros), `M620 M` (enable filament remap),
and the `Z` token in `G28 Z P0 T300` all fall into this category. A strict numeric-parameter
validator following rule 2 above will reject these even though the firmware itself accepts them —
worth accounting for when validating G-code client-side before sending it.
