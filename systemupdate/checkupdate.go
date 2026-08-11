package systemupdate

import (
	"EtherCAT/channels"
	"EtherCAT/logger"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
)

var checkForUpdateInProgress bool

// httpGet is http.Get by default. Tests override this to avoid ever
// making a real network call to Google Cloud Storage.
var httpGet = http.Get

// CheckforUpdates — called when user clicks CHECK FOR UPDATES.
// ONLY downloads and stages. Machine keeps running. No EtherCAT stop.
func CheckforUpdates(sendUINotification bool) {
	if checkForUpdateInProgress {
		logger.Info("Check for update already in progress, ignoring")
		return
	}
	if isAnUpdateInProgress() {
		logger.Info("System update already in progress, ignoring")
		return
	}

	logger.Info("Checking for system update...")
	checkForUpdateInProgress = true
	defer func() { checkForUpdateInProgress = false }()

	if err := fetchRelease(sendUINotification); err != nil {
		logger.Error("Error downloading/staging release: ", err)
		if sendUINotification {
			channels.SendAlarm("Update download failed. Check logs.")
		}
	}
}

func fetchRelease(sendUINotification bool) error {
	filename, downloadURL, err := getLatestReleaseInfo()
	if err != nil {
		return fmt.Errorf("failed to discover release: %w", err)
	}

	// Version check — prevent reinstall of same version or downgrade
	installed := readInstalledVersion()
	incoming := extractVersion(filename)

	if installed != "" {
		if incoming == installed {
			logger.Info("Already on latest version: ", installed)
			if sendUINotification {
				channels.SendAlarm("Already up to date. Version " + installed + " is current.")
			}
			return nil
		}
		if incoming < installed {
			logger.Info("GCS version ", incoming, " is older than installed ", installed, " — skipping")
			if sendUINotification {
				channels.SendAlarm("No update available. Installed version " + installed + " is up to date.")
			}
			return nil
		}
	}

	versionFolder := strings.TrimSuffix(filename, ".tar.gz")
	tarPath := filepath.Join(rtcUpdateRoot, filename)
	stagePath := filepath.Join(rtcUpdateRoot, versionFolder)
	currentUpdatePath := filepath.Join(rtcUpdateRoot, "current_update")

	// Already staged and valid — skip download
	if _, err := os.Stat(filepath.Join(stagePath, "jamun")); err == nil {
		logger.Info("Update already staged, skipping download: ", filename)
		if sendUINotification {
			channels.SendAlarm("Update " + filename + " ready. Click Update to install.")
		}
		return nil
	}

	logger.Info("Preparing staged OTA update")
	logger.Info("OTA root: ", rtcUpdateRoot)
	logger.Info("OTA tar path: ", tarPath)
	logger.Info("OTA stage path: ", stagePath)

	// Check disk space before download — need 100MB free
	if err := checkDiskSpace(rtcUpdateRoot, 100*1024*1024); err != nil {
		return fmt.Errorf("insufficient disk space: %w", err)
	}

	if err := os.MkdirAll(rtcUpdateRoot, 0777); err != nil {
		return err
	}

	// Clean any previous partial staged copy
	if err := os.RemoveAll(stagePath); err != nil {
		return err
	}
	// Remove stale current_update so UI cannot install a partial update
	_ = os.Remove(currentUpdatePath)

	logger.Info("Downloading OTA package from Google Cloud Platform...")
	logger.Info("Release bucket: jamun-ota-releases | version: ", filename)

	resp, err := httpGet(downloadURL)
	if err != nil {
		return err
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("download failed with status: %s", resp.Status)
	}

	out, err := os.Create(tarPath)
	if err != nil {
		return err
	}

	_, copyErr := io.Copy(out, resp.Body)
	closeErr := out.Close()

	if copyErr != nil {
		os.Remove(tarPath) // clean partial tar
		return copyErr
	}
	if closeErr != nil {
		os.Remove(tarPath)
		return closeErr
	}

	logger.Info("Download complete: ", tarPath)

	tarFile, err := os.Open(tarPath)
	if err != nil {
		return err
	}
	defer tarFile.Close()

	logger.Info("Extracting staged update into: ", rtcUpdateRoot)

	if err := Untar(tarFile, rtcUpdateRoot); err != nil {
		os.Remove(tarPath) // clean bad tar
		return err
	}

	logger.Info("Extract complete. Validating staged update: ", stagePath)

	if err := validateStagedUpdate(stagePath); err != nil {
		os.RemoveAll(stagePath) // clean broken staged folder
		os.Remove(tarPath)
		return err
	}

	logger.Info("Staged update validated successfully: ", stagePath)

	updateMetaFile, err := os.Create(currentUpdatePath)
	if err != nil {
		return err
	}
	defer updateMetaFile.Close()

	if _, err := updateMetaFile.WriteString("Name:" + filename); err != nil {
		return err
	}

	logger.Info("Current update metadata written: ", currentUpdatePath)

	if sendUINotification {
		channels.SendAlarm("Update " + incoming + " downloaded and staged. Click Update to install.")
	}

	return nil
}

// readInstalledVersion reads version.txt from the live app directory.
// Returns "" if not found — treated as unknown, download allowed.
func readInstalledVersion() string {
	data, err := os.ReadFile(filepath.Join(installPath, "version.txt"))
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(data))
}

// extractVersion parses "jamun_v2.0.0.4.tar.gz" → "2.0.0.4"
func extractVersion(filename string) string {
	name := strings.TrimSuffix(filename, ".tar.gz")
	name = strings.TrimPrefix(name, "jamun_v")
	return name
}

// checkDiskSpace returns error if available bytes < needed
func checkDiskSpace(path string, neededBytes uint64) error {
	var stat syscallStatfs
	if err := syscallStatfsCall(path, &stat); err != nil {
		return nil // if we can't check, allow download
	}
	available := stat.Bavail * uint64(stat.Bsize)
	if available < neededBytes {
		return fmt.Errorf("%d MB available, need %d MB",
			available/1024/1024, neededBytes/1024/1024)
	}
	return nil
}

func getLatestReleaseInfo() (filename string, downloadURL string, err error) {
	listURL := "https://storage.googleapis.com/storage/v1/b/jamun-ota-releases/o?prefix=releases/"

	resp, err := httpGet(listURL)
	if err != nil {
		return "", "", err
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return "", "", fmt.Errorf("bucket list failed: %s", resp.Status)
	}

	var result struct {
		Items []struct {
			Name string `json:"name"`
		} `json:"items"`
	}

	if err := json.NewDecoder(resp.Body).Decode(&result); err != nil {
		return "", "", err
	}

	for _, item := range result.Items {
		if strings.HasSuffix(item.Name, ".tar.gz") {
			filename = filepath.Base(item.Name)
			downloadURL = "https://storage.googleapis.com/jamun-ota-releases/" + item.Name
			return filename, downloadURL, nil
		}
	}

	return "", "", fmt.Errorf("no .tar.gz release found in bucket")
}

func validateStagedUpdate(stagePath string) error {
	requiredFiles := []string{"jamun", "libethercatinterface.so", "ethercatinterface.h"}
	requiredDirs := []string{"commands", "configs", "scripts"}

	for _, file := range requiredFiles {
		fullPath := filepath.Join(stagePath, file)
		info, err := os.Stat(fullPath)
		if err != nil {
			return fmt.Errorf("required file missing: %s", fullPath)
		}
		if info.IsDir() {
			return fmt.Errorf("expected file but got directory: %s", fullPath)
		}
		logger.Info("Validated file: ", fullPath)
	}

	for _, dir := range requiredDirs {
		fullPath := filepath.Join(stagePath, dir)
		info, err := os.Stat(fullPath)
		if err != nil {
			return fmt.Errorf("required directory missing: %s", fullPath)
		}
		if !info.IsDir() {
			return fmt.Errorf("expected directory but got file: %s", fullPath)
		}
		logger.Info("Validated directory: ", fullPath)
	}

	return nil
}
