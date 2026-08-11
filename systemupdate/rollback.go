package systemupdate

import (
	"EtherCAT/channels"
	"EtherCAT/logger"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

var rollbackScriptPath = "/mnt/app/jamun/scripts/rollback.sh"

var isRollbackInProgress bool

// BackupInfo describes a single backup folder under jamun_backup, used to
// populate the confirmation dialog on the frontend before rollback runs.
type BackupInfo struct {
	Path      string `json:"path"`
	Timestamp string `json:"timestamp"`
	Version   string `json:"version"`
}

// GetLatestBackup returns info about the most recent backup folder under
// /home/pi/jamun_backup, or an error if none exist. Used by the frontend
// to show "Rollback to version X from <time>?" before the user confirms.
func GetLatestBackup() (BackupInfo, error) {
	var info BackupInfo

	entries, err := os.ReadDir(backupRoot)
	if err != nil {
		return info, fmt.Errorf("cannot read backup root: %w", err)
	}

	var folders []string
	for _, e := range entries {
		if e.IsDir() {
			folders = append(folders, e.Name())
		}
	}

	if len(folders) == 0 {
		return info, fmt.Errorf("no backups found in %s", backupRoot)
	}

	// Folder names are timestamps "2006-01-02-15-04-05" — sorting
	// lexically gives chronological order.
	sort.Strings(folders)
	latest := folders[len(folders)-1]

	info.Path = filepath.Join(backupRoot, latest)
	info.Timestamp = latest

	versionFile := filepath.Join(info.Path, "version.txt")
	if data, err := os.ReadFile(versionFile); err == nil {
		info.Version = strings.TrimSpace(string(data))
	} else {
		info.Version = "unknown"
	}

	return info, nil
}

// PerformRollback restores the latest backup over the live install and
// restarts the service. Mirrors PerformSystemUpdate's staged async model:
// the actual file copy happens in rollback.sh after jamun exits, so the
// binary currently running is never overwritten out from under itself.
func PerformRollback(sendUINotification bool) error {
	if isRollbackInProgress {
		logger.Info("Rollback already in progress, ignoring request")
		return fmt.Errorf("rollback already in progress")
	}
	if isAnUpdateInProgress() {
		logger.Info("System update in progress, cannot rollback now")
		return fmt.Errorf("update in progress, cannot rollback")
	}

	backup, err := GetLatestBackup()
	if err != nil {
		logger.Error("Rollback aborted: ", err)
		if sendUINotification {
			channels.SendAlarm("Rollback failed: no backup available.")
		}
		return err
	}

	if _, err := os.Stat(rollbackScriptPath); os.IsNotExist(err) {
		logger.Error("Rollback script missing: ", rollbackScriptPath)
		if sendUINotification {
			channels.SendAlarm("Rollback failed: rollback script missing.")
		}
		return err
	}
	os.Chmod(rollbackScriptPath, 0777)

	isRollbackInProgress = true
	logger.Info("Starting rollback to backup: ", backup.Path)

	cmd := exec.Command("bash", rollbackScriptPath, backup.Path, installPath)
	cmd.Stdout = nil
	cmd.Stderr = nil

	if err := cmd.Start(); err != nil {
		logger.Error("Failed to start rollback script: ", err)
		if sendUINotification {
			channels.SendAlarm("Rollback failed: unable to launch rollback script.")
		}
		isRollbackInProgress = false
		return err
	}

	logger.Info("Rollback script started. PID: ", cmd.Process.Pid)

	if sendUINotification {
		channels.SendAlarm("Restoring backup version: " + backup.Version + ".  Backup File: " + backup.Timestamp + ".  Bootup system to restore this version.")
	}

	// Give rollback.sh time to call systemctl restart before jamun exits
	time.Sleep(3 * time.Second)

	isRollbackInProgress = false
	logger.Info("Exiting jamun so systemd can restart with rolled-back version...")
	os.Exit(2)
	return nil
}

var rollbackMarkerPath = "/home/pi/rtc_updates/rollback_success"

// CheckRollbackSuccess checks if a rollback was just completed on this boot.
// Sends alarm to UI confirming restore is complete then deletes the marker.
func CheckRollbackSuccess() {
	data, err := os.ReadFile(rollbackMarkerPath)
	if err != nil {
		return // no marker — normal boot
	}
	version := strings.TrimSpace(string(data))
	os.Remove(rollbackMarkerPath)
	logger.Info("Rollback completed successfully. Now running version: ", version)
	time.Sleep(5 * time.Second)
	channels.SendAlarm("Rollback complete. Now running version: " + version + ". System restored successfully.")
}
