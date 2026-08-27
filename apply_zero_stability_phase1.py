#!/usr/bin/env python3
from pathlib import Path
import shutil
import sys

ROOT = Path.cwd()
angle = ROOT / "motordriver" / "drive_angle_manipulation.go"
zero = ROOT / "motordriver" / "zero_reference.go"

for p in (angle, zero):
    if not p.exists():
        sys.exit(f"ERROR: {p} not found. Run this from the FRDBUILD-bug-fix repo root.")

for p in (angle, zero):
    backup = p.with_suffix(p.suffix + ".before_zero_fix")
    shutil.copy2(p, backup)
    print(f"backup: {backup}")

text = angle.read_text(encoding="utf-8")

old = '''\tdriverSettings := settings.GetDriverSettings(masterDevice.Name)
\tif driverSettings.HomingApos == 0 {
\t\treturn 0, fmt.Errorf("absolute positioning requires a valid zero reference: homing_apos is 0 for %s", masterDevice.Name)
\t}

\tratio := int64(masterDevice.Device.DriveXRatio)
\tif ratio <= 0 {
\t\treturn 0, fmt.Errorf("absolute positioning requires a positive drive_x_ratio for %s", masterDevice.Name)
\t}
\tcountsPerRevolution := int64(360) * ratio

\tcurrentRaw := int64(masterDevice.PDOPos.Load())
\thomeRaw := int64(driverSettings.HomingApos) + int64(masterDevice.AposCorrection.Load())

\tcompensatedDestination := destination + pitchError - directionalBacklash
\tcanonicalTarget := homeRaw + int64(math.Round(compensatedDestination*float64(ratio)))
'''

new = '''\tdriverSettings := settings.GetDriverSettings(masterDevice.Name)

\tratio := int64(masterDevice.Device.DriveXRatio)
\tif ratio <= 0 {
\t\treturn 0, fmt.Errorf("absolute positioning requires a positive drive_x_ratio for %s", masterDevice.Name)
\t}
\tcountsPerRevolution := int64(360) * ratio

\tcurrentRaw := int64(masterDevice.PDOPos.Load())

\t// MACHINE ZERO SOURCE OF TRUTH:
\t// The operator establishes the mechanical table zero by saving HomeOffset
\t// from the UI after multiturn reset + step alignment.
\t//
\t// currentPosition() uses:
\t//   logical = (raw - AposCorrection - HomeOffsetCounts) / ratio
\t//
\t// So the exact inverse for commanded absolute positions is:
\t//   rawTarget = AposCorrection + HomeOffsetCounts + logicalTargetCounts
\t//
\t// HomingApos is intentionally NOT part of commanded position generation.
\t// Zero Reference, reboot, jog and normal indexing must never redefine zero.
\thomeOffsetCounts := int64(math.Round(float64(driverSettings.HomingOffset) * float64(ratio)))
\tcoordinateZeroRaw := int64(masterDevice.AposCorrection.Load()) + homeOffsetCounts

\tcompensatedDestination := destination + pitchError - directionalBacklash
\tcanonicalTarget := coordinateZeroRaw + int64(math.Round(compensatedDestination*float64(ratio)))
'''

if old not in text:
    sys.exit("ERROR: expected calculateFixedAbsoluteGoal block not found; repo has changed. No files modified beyond backups.")
text = text.replace(old, new, 1)

old_log = '''\tlogger.Info("[ABS-POS] drive=", masterDevice.Name,
\t\t" home=", homeRaw,
\t\t" current=", currentRaw,
'''
new_log = '''\tlogger.Info("[ABS-POS] drive=", masterDevice.Name,
\t\t" homeOffsetDeg=", driverSettings.HomingOffset,
\t\t" homeOffsetCounts=", homeOffsetCounts,
\t\t" coordinateZeroRaw=", coordinateZeroRaw,
\t\t" current=", currentRaw,
'''
if old_log not in text:
    sys.exit("ERROR: expected ABS-POS log block not found.")
text = text.replace(old_log, new_log, 1)
angle.write_text(text, encoding="utf-8")

text = zero.read_text(encoding="utf-8")

old_target = '''\t// Force direction by converting "degToMove" into a relative pulse target:
\t// targetPulse = currentPulse + (degToMove * DriveXRatio)
\tcurrentPulse := device.PDOPos.Load() // Phase 4: read from this device's own PDO state
\tdeltaPulse := int32(float64(device.Device.DriveXRatio) * degToMove)
\ttargetPulse := currentPulse + deltaPulse
'''

new_target = '''\t// ZERO REFERENCE IS A MOVE, NOT A CALIBRATION.
\t// Machine zero is the HomeOffset saved by the operator in the UI.
\t// Use the same fixed absolute target engine as G90/A0 so repeated zero
\t// commands cannot accumulate previous positioning residuals.
\tcurrentPulse := device.PDOPos.Load()
\ttargetPulse, targetErr := calculateFixedAbsoluteGoal(
\t\tdevice,
\t\ttargetPosition,
\t\tdegToMove,
\t\t0.0, // zero datum: no pitch compensation
\t\t0.0, // zero datum: no backlash compensation
\t)
\tif targetErr != nil {
\t\tnotifyDriverStatus("motor_running", "false", device)
\t\treturn targetErr
\t}
'''

if old_target not in text:
    sys.exit("ERROR: expected zero-reference relative target block not found.")
text = text.replace(old_target, new_target, 1)

old_fast = '''\tif deltaPulse == 0 {
\t\tlogger.Info("[PDO-ZERO] Already at zero reference — skipping PP handshake, saving reference directly")
\t\tnotifyDriverStatus("motor_running", "false", device)

\t\taposAtZero := device.PDOPos.Load()
\t\tif err := settings.SaveHomingReference(device.Device.Name, aposAtZero); err != nil {
\t\t\tlogger.Error("[PDO-ZERO] SaveHomingReference failed:", err)
\t\t} else {
\t\t\tlogger.Info("HomingApos saved after zero ref (already at zero):", aposAtZero, "for driver:", device.Device.Name)
\t\t}

'''
new_fast = '''\tif targetPulse == currentPulse {
\t\tlogger.Info("[PDO-ZERO] Already at fixed machine zero — skipping PP handshake. HomeOffset unchanged.")
\t\tnotifyDriverStatus("motor_running", "false", device)

'''
if old_fast not in text:
    sys.exit("ERROR: expected zero-reference fast-path SaveHomingReference block not found.")
text = text.replace(old_fast, new_fast, 1)

old_move_log = '''\tlogger.Info("[PDO-ZERO] CSP ramp to zero via relative pulse target. current:", currentPulse, "target:", targetPulse)
'''
new_move_log = '''\tlogger.Info("[PDO-ZERO] Moving to fixed HomeOffset-based zero. current:", currentPulse,
\t\t" target:", targetPulse, " homeOffset:", envSettings.HomingOffset)
'''
if old_move_log not in text:
    sys.exit("ERROR: expected PDO-ZERO move log not found.")
text = text.replace(old_move_log, new_move_log, 1)

old_save = '''\taposAtZero := device.PDOPos.Load()
\tif err := settings.SaveHomingReference(device.Device.Name, aposAtZero); err != nil {
\t\tlogger.Error("[PDO-ZERO] SaveHomingReference failed:", err)
\t} else {
\t\tlogger.Info("HomingApos saved after zero ref:", aposAtZero, "for driver:", device.Device.Name)
\t}

'''
if old_save not in text:
    sys.exit("ERROR: expected post-move SaveHomingReference block not found.")
text = text.replace(old_save, "", 1)

zero.write_text(text, encoding="utf-8")

print("SUCCESS: Phase-1 zero stability changes applied.")
print("Next run:")
print("  gofmt -w motordriver/drive_angle_manipulation.go motordriver/zero_reference.go")
print("  git diff --check")
print("  git diff -- motordriver/drive_angle_manipulation.go motordriver/zero_reference.go")
