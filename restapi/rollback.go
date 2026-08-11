package restapi

import (
	"EtherCAT/systemupdate"
	"encoding/json"
	"net/http"
)

// rollbackCheck — GET /rollback/check
// Returns info about the latest available backup so the frontend can show
// "Rollback to version X from <timestamp>?" before the user confirms.
func rollbackCheck(w http.ResponseWriter, r *http.Request) {
	setupCorsResponse(&w, r)
	if (*r).Method == "OPTIONS" {
		return
	}
	if (*r).Method != "GET" {
		w.WriteHeader(http.StatusMethodNotAllowed)
		return
	}

	backup, err := systemupdate.GetLatestBackup()
	w.Header().Set("Content-Type", "application/json")

	if err != nil {
		w.WriteHeader(http.StatusNotFound)
		json.NewEncoder(w).Encode(TextResponse{Status: "error", Response: err.Error()})
		return
	}

	json.NewEncoder(w).Encode(struct {
		Status    string `json:"status"`
		Version   string `json:"version"`
		Timestamp string `json:"timestamp"`
	}{
		Status:    "success",
		Version:   backup.Version,
		Timestamp: backup.Timestamp,
	})
}

// rollbackApply — POST /rollback/apply
// Called only after the user has confirmed the rollback in the frontend
// dialog. Triggers the restore of the latest backup and a service restart.
func rollbackApply(w http.ResponseWriter, r *http.Request) {
	setupCorsResponse(&w, r)
	if (*r).Method == "OPTIONS" {
		return
	}
	if (*r).Method != "POST" {
		w.WriteHeader(http.StatusMethodNotAllowed)
		return
	}

	w.Header().Set("Content-Type", "application/json")

	// PerformRollback calls os.Exit(2) on success to let systemd restart
	// the service, so a normal success response is never actually sent —
	// the connection just drops as the process exits. We respond first
	// in a goroutine-safe way by triggering it after writing the ack.
	go systemupdate.PerformRollback(true)

	json.NewEncoder(w).Encode(TextResponse{
		Status:   "success",
		Response: "Rollback started. System will restart shortly.",
	})
}
