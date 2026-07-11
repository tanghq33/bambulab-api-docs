# Print Stage ID Reference

Bambu printers report their current activity during a print/calibration job as a numeric `stg_cur`
field inside the `print` status object pushed on the `device/{serial}/report` MQTT topic (see
[`unsolicited-reports.md`](unsolicited-reports.md) for the push cadence of that status object, and
[`connection.md`](connection.md) for the connection/handshake this all rides on top of).

This mapping is unique to the `ha-bambulab` reference: its embedded client, `pybambu`, maps the raw
numeric `stg_cur` ID to a symbolic string identifier via a `CURRENT_STAGE_IDS` dict, which Home
Assistant then exposes as a "current stage" sensor's state. Neither `bambulabs_api` nor OpenBambuAPI
document this numeric-ID-to-name mapping at all, so this table is carried forward from `pybambu`
without a cross-repo merge.

All entries below reproduce every key in `pybambu`'s `CURRENT_STAGE_IDS` dict, with a plain-English
description. Descriptions are inferred from the identifier name and surrounding context — this is a
reverse-engineered client; Bambu has not published authoritative documentation for these IDs. Where a
description is genuinely just a rephrasing of the identifier with no independent corroborating detail
in the source, that is noted rather than invented.

## Special / non-numeric keys

| Key | Identifier | Description |
|---|---|---|
| `"default"` | `unknown` | Fallback used when a stage ID is looked up that isn't present in the map at all (defensive default, not a value the printer sends). |
| `-1` | `idle` | Reported by X1-family printers when no stage is active (idle/not printing). |
| `255` | `idle` | Reported by P1-family printers when no stage is active (idle/not printing). Functionally identical to `-1`; different printer firmware families simply picked different idle sentinel values. Marked `# DUPLICATED` in source since it maps to the same string as `-1`. |

## Numeric stage IDs (0-77)

| ID | Identifier | Description |
|---|---|---|
| 0 | `printing` | Actively extruding/printing the model (the normal steady-state "printing" stage). |
| 1 | `auto_bed_leveling` | Running automatic bed leveling calibration before/during print start. |
| 2 | `heatbed_preheating` | Heating the print bed to its target temperature. |
| 3 | `sweeping_xy_mech_mode` | Vibration compensation sweep on the X/Y axes (explicitly annotated "Vibration compensation" in source) — measuring mechanical resonance to tune motion control. |
| 4 | `changing_filament` | Performing a filament change (e.g. AMS-driven color/material swap) mid-print. |
| 5 | `m400_pause` | Paused due to an `M400` G-code wait-for-moves-to-finish checkpoint (a scripted/gcode-triggered pause point, not a user or error pause). |
| 6 | `paused_filament_runout` | Paused because the printer detected the filament has run out. |
| 7 | `heating_hotend` | Heating the nozzle/hotend to its target temperature. |
| 8 | `calibrating_extrusion` | Running extrusion calibration (tuning extrusion amount/flow). |
| 9 | `scanning_bed_surface` | Scanning the bed surface (e.g. lidar/vision-based surface mapping) prior to printing. |
| 10 | `inspecting_first_layer` | AI-camera-based first-layer inspection, checking the first layer prints correctly. |
| 11 | `identifying_build_plate_type` | Detecting which build plate is installed (e.g. via RFID/vision) to select appropriate print settings. |
| 12 | `calibrating_micro_lidar` | Calibrating the micro-lidar sensor used for bed scanning/first-layer inspection. Source marks this `# DUPLICATED?` against ID 18 — both IDs map to the same string, and it is not established from the source whether these represent genuinely distinct firmware stages that happen to share a name, or a duplicate/legacy mapping. |
| 13 | `homing_toolhead` | Homing the toolhead (X/Y/Z reference positioning). |
| 14 | `cleaning_nozzle_tip` | Running a nozzle-tip cleaning routine (e.g. wiping/purging before print). |
| 15 | `checking_extruder_temperature` | Verifying the extruder/nozzle has reached and stabilized at the expected temperature. |
| 16 | `paused_user` | Paused because the user explicitly requested a pause. |
| 17 | `paused_front_cover_falling` | Paused because the front cover/door was detected opening or falling during print (safety pause). |
| 18 | `calibrating_micro_lidar` | Same string as ID 12; see note there. Source marks this `# DUPLICATED?` as well. |
| 19 | `calibrating_extrusion_flow` | Running extrusion flow-rate calibration (distinct from the more general ID 8 "calibrating_extrusion" — likely a flow-ratio-specific sub-step). |
| 20 | `paused_nozzle_temperature_malfunction` | Paused due to a detected nozzle temperature fault/malfunction. |
| 21 | `paused_heat_bed_temperature_malfunction` | Paused due to a detected heated-bed temperature fault/malfunction. |
| 22 | `filament_unloading` | Unloading filament (e.g. retracting a spool out of the hotend/AMS path). |
| 23 | `paused_skipped_step` | Paused because a required step in the print sequence was skipped/missed. |
| 24 | `filament_loading` | Loading filament (feeding a spool into the hotend/AMS path). |
| 25 | `calibrating_motor_noise` | Running motor noise calibration (tuning stepper motor behavior to reduce noise/resonance). |
| 26 | `paused_ams_lost` | Paused because communication with the AMS unit was lost. |
| 27 | `paused_low_fan_speed_heat_break` | Paused because the heatbreak cooling fan speed was detected too low (risk of heat creep/clog). |
| 28 | `paused_chamber_temperature_control_error` | Paused due to a chamber temperature control fault. |
| 29 | `cooling_chamber` | Actively cooling the print chamber (e.g. before opening, or between calibration steps requiring a lower temperature). |
| 30 | `paused_user_gcode` | Paused due to a user-inserted G-code pause command (e.g. `M25`/`M0` embedded in the sliced file), distinct from `paused_user` (ID 16) which is a UI/API-triggered pause. |
| 31 | `motor_noise_showoff` | A "showoff"/demonstration routine related to motor noise (possibly a calibration-result playback or demo mode rather than active calibration); genuinely ambiguous beyond the literal name — no corroborating detail in source. |
| 32 | `paused_nozzle_filament_covered_detected` | Paused because a detector found filament/debris covering or obstructing the nozzle. |
| 33 | `paused_cutter_error` | Paused due to a filament cutter mechanism error (AMS/toolhead cutter fault). |
| 34 | `paused_first_layer_error` | Paused because a first-layer inspection failure was detected. |
| 35 | `paused_nozzle_clog` | Paused because a nozzle clog was detected. |
| 36 | `check_absolute_accuracy_before_calibration` | Pre-check step run before absolute accuracy calibration begins. |
| 37 | `absolute_accuracy_calibration` | Running absolute positioning accuracy calibration. |
| 38 | `check_absolute_accuracy_after_calibration` | Post-check/verification step run after absolute accuracy calibration completes. |
| 39 | `calibrate_nozzle_offset` | Calibrating nozzle offset (e.g. for multi-nozzle/multi-tool printers, aligning nozzle position). |
| 40 | `bed_level_high_temperature` | Bed leveling performed at (or compensating for) high bed temperature. |
| 41 | `check_quick_release` | Checking the quick-release mechanism (e.g. toolhead or nozzle quick-swap latch) is properly engaged. |
| 42 | `check_door_and_cover` | Checking that doors/covers are closed (safety interlock check). |
| 43 | `laser_calibration` | Calibrating an integrated laser module (engraving/cutting-capable printers, e.g. H2-series with laser accessory). |
| 44 | `check_plaform` | Checking the build platform/plate (name appears to contain a typo for "platform" in the source itself). |
| 45 | `check_birdeye_camera_position` | Checking the position/alignment of the "birdeye" (overhead) camera. |
| 46 | `calibrate_birdeye_camera` | Calibrating the overhead ("birdeye") camera. |
| 47 | `bed_level_phase_1` | First phase of a multi-phase bed leveling routine. |
| 48 | `bed_level_phase_2` | Second phase of a multi-phase bed leveling routine. |
| 49 | `heating_chamber` | Heating the print chamber to its target temperature. |
| 50 | `heated_bedcooling` | Cooling the heated bed (name concatenation suggests "heated bed cooling"). |
| 51 | `print_calibration_lines` | Printing calibration test lines (e.g. extrusion/flow test lines) prior to the main print. |
| 52 | `check_material` | Checking installed material/filament (e.g. verifying the correct filament is loaded). |
| 53 | `calibrating_live_view_camera` | Calibrating the live-view (streaming) camera. |
| 54 | `waiting_for_heatbed_temperature` | Waiting for the heated bed to reach its target temperature before proceeding. |
| 55 | `check_material_position` | Checking the physical position of installed material (e.g. spool/tray seating). |
| 56 | `calibrating_cutter_model_offset` | Calibrating the filament cutter's offset for a specific tool/model configuration. |
| 57 | `measuring_surface` | Measuring a surface (likely the build plate, possibly as part of surface-type detection/leveling). |
| 58 | `thermal_preconditioning` | Preconditioning the printer thermally (bringing components to a target temperature range before precision operations). |
| 59 | `homing_blade_holder` | Homing the blade/cutter holder mechanism to its reference position. |
| 60 | `calibrating_camera_offset` | Calibrating the offset between a camera and the toolhead/nozzle reference frame. |
| 61 | `calibrating_blade_holder_position` | Calibrating the position of the blade/cutter holder. |
| 62 | `hotend_pick_place_test` | Testing a hotend pick-and-place mechanism (relevant to multi-tool/tool-changer printers, e.g. H2-series hotend rack). |
| 63 | `waiting_chamber_temperature_equalize` | Waiting for chamber temperature to equalize/stabilize. |
| 64 | `preparing_hotend` | Preparing the hotend for use (e.g. pre-heat/purge sequence before printing or a tool change). |
| 65 | `calibrating_detection_nozzle_clumping` | Calibrating the detection system used to identify nozzle clumping/clogging. |
| 66 | `purifying_chamber_air` | Running chamber air purification/filtration. |
| 67 | `measuring_rotary_attachment` | Measuring a rotary attachment (e.g. rotary/4th-axis accessory calibration). |
| 68 | `moving_toolhead_above_purge_chute` | Moving the toolhead into position above the purge chute (for filament purging between colors/materials). |
| 69 | `cooling_nozzle` | Actively cooling the nozzle. |
| 70 | `moving_toolhead_to_center_of_heatbed` | Moving the toolhead to the center of the heated bed (a common reference/parking position for calibration steps). |
| 71 | `active_arc_fitting` | Running an "arc fitting" calibration/measurement routine (likely fitting a geometric arc model to sensor data, e.g. for lidar/bed-mesh calibration); exact meaning beyond the literal name is not established by the source. |
| 72 | `hotend_type_detection` | Detecting which hotend type/model is installed. |
| 73 | `build_plate_alignment_detection` | Detecting build plate alignment. |
| 74 | `heatbed_surface_foreign_object_detection` | Scanning the heatbed's top surface for foreign objects/debris before printing. |
| 75 | `heatbed_underside_foreign_object_detection` | Scanning the heatbed's underside for foreign objects/debris. |
| 76 | `pre_extrusion_before_printing` | Performing a small pre-extrusion (priming) step immediately before the main print begins. |
| 77 | `preparing_ams` | Preparing the AMS unit (e.g. initializing/homing internal AMS mechanisms) before use. |

## Derived data

`CURRENT_STAGE_OPTIONS` (also in `pybambu`'s `const.py`) is simply
`list(set(CURRENT_STAGE_IDS.values()))` — the deduplicated set of all identifier strings above, used
to populate the valid-options list for the HA sensor/select entity backed by this data. Because it's
derived via a Python `set`, its element order is not guaranteed/stable across runs.

## Source

- `docs/ha-bambulab/local-mqtt/print-stages.md`

Underlying reference file cited by that per-repo doc:

- `references/ha-bambulab/custom_components/bambu_lab/pybambu/const.py`
  - `CURRENT_STAGE_IDS` dict (lines 85-169)
  - `CURRENT_STAGE_OPTIONS` (line 171)
