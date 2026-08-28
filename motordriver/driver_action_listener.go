package motordriver

//Listen for any action request on Motor to perform from the client. For e.g. reset, zero reference, etc

import (
	channels "EtherCAT/channels"
	logger "EtherCAT/logger"
	"EtherCAT/motordriver/statusnotifier"
	"fmt"
	"strconv"
	"sync/atomic"
	"time"
)

// isActionListening is true while the listenDriverAction goroutine is running.
var isActionListening atomic.Bool

// rotation_direction is a package-level variable used to store the last jog direction.
var rotation_direction int

func initDriverActionListener() {
	logger.Debug("starting driver action listener")
	channels.DriverActionChannel = make(chan channels.DriverAction, 100)
	channels.DriveActionChannelReady()
	isActionListening.Store(false)
	go listenDriverAction()
	deadline := time.Now().Add(1 * time.Second)
	for !isActionListening.Load() && time.Now().Before(deadline) {
		time.Sleep(1 * time.Millisecond)
	}
}

func stopDriverActionListener() {
	channels.NotifyMotorDriver("EXIT_DRIVE_LISTENER", "", "", 0)
}

func getDeviceForAction(msg channels.DriverAction) *MasterDevice {
	devices := getMasterDevices()
	if len(devices) == 0 {
		return nil
	}
	if msg.DriveName != "" {
		for _, d := range devices {
			if d.Name == msg.DriveName {
				return d
			}
		}
		logger.Warn("[ACTION] device not found for DriveName:", msg.DriveName,
			"— falling back to devices[0]")
	}
	return devices[0]
}

func listenDriverAction() {
	isActionListening.Store(true)
	for {
		msg := <-channels.DriverActionChannel

		switch msg.Action {
		case channels.RESET:
			performSysReset(true)

		case channels.MANUAL_JOG:
			device := getDeviceForAction(msg)
			if device == nil {
				logger.Error("[MANUAL_JOG] no device available")
				continue
			}
			rotation_direction = msg.Direction
			notifyDriverStatusWithWait("rotation_direction", strconv.Itoa(msg.Direction), device)
			if err := ManualJog(device, msg.Direction); err != nil {
				logger.Error("[MANUAL_JOG] failed:", err)
				statusnotifier.Alarm(err.Error())
			}

		case channels.STOP_JOG:
			device := getDeviceForAction(msg)
			if device == nil {
				continue
			}
			StopJog(device)

		case channels.ZERO_REF:
			device := getDeviceForAction(msg)
			if device == nil {
				continue
			}
			go moveToZero(device)

		case channels.STEP_MODE_ENABLE:
			logger.Debug("step mode enabled - configureDriver bypassed")

		case channels.STEP_MODE:
			device := getDeviceForAction(msg)
			if device == nil {
				continue
			}
			pos, _ := strconv.ParseFloat(msg.Value, 64)
			notifyDriverStatusWithWait("rotation_direction", strconv.Itoa(msg.Direction), device)
			stepMode(device, pos)

		case channels.SET_RPM:
			device := getDeviceForAction(msg)
			if device == nil {
				continue
			}
			rpm, _ := strconv.ParseInt(msg.Value, 0, 32)
			setRpm(device, int(rpm))

		case channels.MOVE_TO_POSITION:
			device := getDeviceForAction(msg)
			if device == nil {
				continue
			}
			degree, _ := strconv.ParseFloat(msg.Value, 64)
			go moveMotorToDegree(device, degree)

		case channels.START_EXECUTION:
			device := getDeviceForAction(msg)
			if device == nil {
				continue
			}
			logger.Trace("program exec started")
			notifyDriverStatus("reset", "", device)

		case channels.POSITION_MODE:
			device := getDeviceForAction(msg)
			if device == nil {
				continue
			}
			notifyDriverStatus("mode", msg.Value, device)

		case channels.SHORTEST_PATH_ENABLED:
			device := getDeviceForAction(msg)
			if device == nil {
				continue
			}
			notifyDriverStatus("shortest_path_enable", msg.Value, device)

		case channels.EMERGENCY:
			device := getDeviceForAction(msg)
			if device == nil {
				continue
			}
			// Emergency is destructive to the active program. A single reset event
			// aborts the execution generation and clears all persisted resume state.
			channels.WriteCommandExecInput("reset", "")
			stopECSCheck()
			emergency(device)
			PowerOffAll(getMasterDevices())
			statusnotifier.SocketMessage("emergency_done", "emergency completed")
			statusnotifier.Alarm("Software Emergency pressed")

		case channels.PROGRAM_EXEC_COMPLETED:
			device := getDeviceForAction(msg)
			if device == nil {
				continue
			}
			logger.Trace("program exec completed")
			notifyDriverStatus("reset", "", device)

		case channels.FAST_POWER_OFF:
			device := getDeviceForAction(msg)
			if device == nil {
				continue
			}
			FastPowerOff(device)

		case channels.RESET_MULTI_TURN:
			device := getDeviceForAction(msg)
			if device == nil {
				logger.Error("[RESET_MULTI_TURN] no device available")
				continue
			}

			logger.Info("[RESET_MULTI_TURN] requested for:", device.Name)
			if err := resetMultiTurn([]*MasterDevice{device}); err != nil {
				logger.Error("[RESET_MULTI_TURN] failed:", err)
				statusnotifier.Alarm("Multi-turn reset failed: " + err.Error())
				continue
			}
			finalSW := uint16(device.PDOStatus.Load() & 0xFFFF)
			if finalSW&0x0008 == 0 {
				// The multi-turn SDO clear succeeded AND the automatic CiA-402 fault
				// reset cleared the fault. Clear the cached alarm used by the existing UI.
				statusnotifier.AlarmCleared()
				statusnotifier.SocketMessage(
					"multiturn_reset_done",
					"Multi-turn reset successful. Drive fault cleared.",
				)
				logger.Info("[RESET_MULTI_TURN] completed and fault cleared for:", device.Name,
					fmt.Sprintf("sw=0x%04X", finalSW))
			} else {
				// The encoder clear itself completed, but the drive still reports Fault.
				// Do NOT clear the alarm — the operator must still see the real fault.
				statusnotifier.SocketMessage(
					"multiturn_reset_done",
					"Multi-turn reset completed, but drive fault remains. Power cycle the drive.",
				)
				logger.Warn("[RESET_MULTI_TURN] data clear completed but fault remains for:", device.Name,
					fmt.Sprintf("sw=0x%04X", finalSW))
			}

		case channels.SET_WORK_OFFSET:
			device := getDeviceForAction(msg)
			if device == nil {
				continue
			}
			notifyDriverStatusWithWait("workoffset", msg.Value, device)

		case channels.SETTINGS_CHANGED:
			applyClampIfSettingsChanged()

		case channels.STOP_PROGRAM_EXECUTION:
			device := getDeviceForAction(msg)
			if device == nil {
				continue
			}
			stopECSCheck()
			if IsPDOActive() && device.PdoReady {
				if device.IsJogEnabled() {
					_ = StopJog(device)
					_ = device.SetTargetVelocityPDO(0)
					logger.Info("[PDO] STOP_PROGRAM_EXECUTION: jog stopped immediately")
				}
				if device.IsPosEnabled() {
					logger.Info("[PDO] STOP_PROGRAM_EXECUTION: position move allowed to complete before stopping")
				}
			}

		case channels.EXIT_DRIVE_LISTENER:
			logger.Debug("stopping driver action listener")
			isActionListening.Store(false)
			return

		default:
			logger.Error("listenDriverAction->unrecognized driver action type passed", msg.Action)
		}
	}
}

func doneDriverAction() {
	channels.NotifyCmdComplete()
}
