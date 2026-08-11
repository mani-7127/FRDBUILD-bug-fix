#!/bin/bash

ROOT="/home/pi/rtc_updates"
DST="/mnt/app/jamun"
BACKUP_ROOT="/home/pi/jamun_backup"
LOG="$ROOT/ota_apply.log"
META="$ROOT/current_update"
LOCK="$ROOT/update.lock"

mkdir -p "$ROOT"
touch "$LOG"
chmod 777 "$LOG"
mkdir -p "$BACKUP_ROOT"

echo "===== PRE-START OTA CHECK $(date) =====" >> "$LOG"

# PERMANENT PERMISSION FIX — runs on every boot regardless of OTA
echo "Fixing /mnt/app/jamun permissions on boot..." >> "$LOG"
chown -R root:root "$DST" >> "$LOG" 2>&1
chmod -R 777 "$DST" >> "$LOG" 2>&1
echo "Permissions fixed." >> "$LOG"

# Clear old runtime logs on every boot
mkdir -p "$DST/log"
rm -f "$DST/log/log.log"
rm -f "$DST/log/restore.log"
touch "$DST/log/log.log"
chmod 777 "$DST/log/log.log"

# ── PENDING ROLLBACK CHECK — runs before normal OTA path ─────────
PENDING_ROLLBACK="$ROOT/pending_rollback"
if [ -f "$PENDING_ROLLBACK" ]; then
  ROLLBACK_SRC=$(cat "$PENDING_ROLLBACK")
  echo "Pending rollback detected. Source: $ROLLBACK_SRC" >> "$LOG"

  if [ ! -d "$ROLLBACK_SRC" ] || [ ! -f "$ROLLBACK_SRC/jamun" ]; then
    echo "ERROR: rollback source invalid or missing jamun binary: $ROLLBACK_SRC" >> "$LOG"
    rm -f "$PENDING_ROLLBACK"
    rm -f "$LOCK"
    exit 1
  fi

  echo "Preserving customer files before rollback..." >> "$LOG"
  PRESERVE_FILES=(
    "settings"
    "gm_codes"
    "license.key"
    "license.lic"
    "ngrok.log"
    "wpa_supplicant.conf"
    "PERMISSION_FIX_CHECK"
  )
  mkdir -p /tmp/jamun_preserve
  for pf in "${PRESERVE_FILES[@]}"; do
    if [ -e "$DST/$pf" ]; then
      cp -r "$DST/$pf" "/tmp/jamun_preserve/$pf" >> "$LOG" 2>&1
      echo "Preserved: $pf" >> "$LOG"
    fi
  done

RESTORE_LOG="$DST/log/restore.log"
  mkdir -p "$DST/log"
  touch "$RESTORE_LOG"
  chmod 777 "$RESTORE_LOG"
  echo "===== RESTORE START $(date) =====" >> "$RESTORE_LOG"
  echo "Backup source: $ROLLBACK_SRC" >> "$RESTORE_LOG"

  echo "Restoring files from backup: $ROLLBACK_SRC -> $DST" >> "$LOG"

# ── Root files ──────────────────────────────────────────────────
  for item in jamun jamun.service ethercatinterface.c ethercatinterface.h ethercatinterface.o libethercatinterface.so version.txt; do
    if [ -e "$ROLLBACK_SRC/$item" ]; then
      rm -rf "$DST/$item" >> "$LOG" 2>&1
      cp "$ROLLBACK_SRC/$item" "$DST/$item" >> "$LOG" 2>&1
      SIZE=$(du -sh "$DST/$item" 2>/dev/null | cut -f1)
      echo "[FILE] Restored: $item (size: $SIZE) from $ROLLBACK_SRC/$item -> $DST/$item" >> "$LOG"
      echo "[FILE] $item (size: $SIZE)" >> "$RESTORE_LOG"
    else
      echo "[FILE] Skipped (not in backup): $item" >> "$LOG"
      echo "[FILE] Skipped (not in backup): $item" >> "$RESTORE_LOG"
    fi
  done

  # ── Folders — copy all files except .go ─────────────────────────
  for folder in commands configs scripts www_v2; do
    if [ -d "$ROLLBACK_SRC/$folder" ]; then
      rm -rf "$DST/$folder" >> "$LOG" 2>&1
      mkdir -p "$DST/$folder"
      echo "[FOLDER] Restoring: $folder from $ROLLBACK_SRC/$folder -> $DST/$folder" >> "$LOG"
      echo "[FOLDER] Restoring: $folder" >> "$RESTORE_LOG"
      find "$ROLLBACK_SRC/$folder" -type f ! -name "*.go" | while read src_file; do
        rel_path="${src_file#$ROLLBACK_SRC/$folder/}"
        dst_file="$DST/$folder/$rel_path"
        mkdir -p "$(dirname "$dst_file")"
        cp "$src_file" "$dst_file"
        SIZE=$(du -sh "$dst_file" 2>/dev/null | cut -f1)
        echo "  [FILE] $folder/$rel_path (size: $SIZE)" >> "$LOG"
        echo "  [FILE] $folder/$rel_path (size: $SIZE)" >> "$RESTORE_LOG"
      done
    else
      echo "[FOLDER] Skipped (not in backup): $folder" >> "$LOG"
      echo "[FOLDER] Skipped (not in backup): $folder" >> "$RESTORE_LOG"
    fi
  done

  echo "===== RESTORE COMPLETE $(date) =====" >> "$RESTORE_LOG"

  # Write rollback success marker — jamun reads on next boot and sends alarm
  RESTORED_VERSION=$(cat "$ROLLBACK_SRC/version.txt" 2>/dev/null | tr -d '[:space:]')
  echo "$RESTORED_VERSION" > "$ROOT/rollback_success"
  chmod 666 "$ROOT/rollback_success"
  echo "Rollback success marker written: $RESTORED_VERSION" >> "$LOG"

  chown -R root:root "$DST" >> "$LOG" 2>&1
  chmod -R 777 "$DST" >> "$LOG" 2>&1

  echo "Restoring customer files after rollback..." >> "$LOG"
  for pf in "${PRESERVE_FILES[@]}"; do
    if [ -e "/tmp/jamun_preserve/$pf" ]; then
      cp -r "/tmp/jamun_preserve/$pf" "$DST/$pf" >> "$LOG" 2>&1
      chmod -R 777 "$DST/$pf" >> "$LOG" 2>&1
      echo "Restored: $pf" >> "$LOG"
    fi
  done
  rm -rf /tmp/jamun_preserve

  rm -f "$PENDING_ROLLBACK"
  rm -f "$LOCK"
  echo "===== ROLLBACK APPLIED SUCCESSFULLY $(date) =====" >> "$LOG"
  exit 0
fi
# ───────────────────────────────────────────────────────────────────

# No pending OTA — normal boot
if [ ! -f "$META" ]; then
  echo "No pending update. Normal boot." >> "$LOG"
  exit 0
fi

# Read filename — check not empty
FILE=$(grep "^Name:" "$META" | cut -d':' -f2 | xargs)

if [ -z "$FILE" ]; then
  echo "ERROR: current_update has empty Name field" >> "$LOG"
  rm -f "$LOCK"
  exit 1
fi

VERSION_DIR="${FILE%.tar.gz}"
SRC="$ROOT/$VERSION_DIR"
BACKUP="$BACKUP_ROOT/$(date +%Y-%m-%d-%H-%M-%S)"

echo "Pending update: $FILE" >> "$LOG"
echo "SRC=$SRC" >> "$LOG"
echo "DST=$DST" >> "$LOG"
echo "BACKUP=$BACKUP" >> "$LOG"

# Validate staged folder exists
if [ ! -d "$SRC" ]; then
  echo "ERROR: staged update folder missing: $SRC" >> "$LOG"
  rm -f "$META"
  rm -f "$LOCK"
  exit 1
fi

# Validate jamun binary exists
if [ ! -f "$SRC/jamun" ]; then
  echo "ERROR: jamun binary missing in staged folder: $SRC/jamun" >> "$LOG"
  rm -f "$META"
  rm -f "$LOCK"
  exit 1
fi

# Check disk space before backup (need at least 50MB free)
AVAILABLE_KB=$(df /home/pi --output=avail | tail -1)
NEEDED_KB=51200
if [ "$AVAILABLE_KB" -lt "$NEEDED_KB" ]; then
  echo "ERROR: Not enough disk space for backup. Available: ${AVAILABLE_KB}KB, Need: ${NEEDED_KB}KB" >> "$LOG"
  rm -f "$LOCK"
  exit 1
fi

# Backup current app
echo "Backing up current app to $BACKUP ..." >> "$LOG"
mkdir -p "$BACKUP"

if ! cp -r "$DST/." "$BACKUP/" >> "$LOG" 2>&1; then
  echo "ERROR: backup failed — aborting OTA" >> "$LOG"
  rm -f "$LOCK"
  exit 1
fi
echo "Backup complete: $BACKUP" >> "$LOG"

# ── PRESERVE customer files before OTA ──────────────────────────
PRESERVE_FILES=(
  "settings"
  "gm_codes"
  "license.key"
  "license.lic"
  "ngrok.log"
  "wpa_supplicant.conf"
  "PERMISSION_FIX_CHECK"        # ← fix this name after confirming
)
echo "Preserving customer files..." >> "$LOG"
mkdir -p /tmp/jamun_preserve
for pf in "${PRESERVE_FILES[@]}"; do
  if [ -e "$DST/$pf" ]; then
    cp -r "$DST/$pf" "/tmp/jamun_preserve/$pf" >> "$LOG" 2>&1
    echo "Preserved: $pf" >> "$LOG"
  fi
done
# ────────────────────────────────────────────────────────────────

# Replace files one by one — rollback on any failure
echo "Replacing files..." >> "$LOG"

for item in jamun commands configs scripts settings gm_codes www_v2 libethercatinterface.so ethercatinterface.h version.txt; do
  if [ -e "$SRC/$item" ]; then
    echo "Updating: $SRC/$item -> $DST/$item" >> "$LOG"

    if ! rm -rf "$DST/$item" >> "$LOG" 2>&1; then
      echo "ERROR: failed to remove $DST/$item — rolling back" >> "$LOG"
      cp -r "$BACKUP/." "$DST/" >> "$LOG" 2>&1
      chmod -R 777 "$DST" >> "$LOG" 2>&1
      rm -f "$LOCK"
      exit 1
    fi

    if ! cp -r "$SRC/$item" "$DST/$item" >> "$LOG" 2>&1; then
      echo "ERROR: failed to copy $SRC/$item — rolling back" >> "$LOG"
      cp -r "$BACKUP/." "$DST/" >> "$LOG" 2>&1
      chmod -R 777 "$DST" >> "$LOG" 2>&1
      rm -f "$LOCK"
      exit 1
    fi
  else
    echo "Skipping (not in package): $item" >> "$LOG"
  fi
done

# Fix permissions after copy
echo "Fixing permissions post-OTA..." >> "$LOG"
chown -R root:root "$DST" >> "$LOG" 2>&1
chmod -R 777 "$DST" >> "$LOG" 2>&1

# ── RESTORE preserved customer files after OTA ──────────────────
echo "Restoring customer files..." >> "$LOG"
for pf in "${PRESERVE_FILES[@]}"; do
  if [ -e "/tmp/jamun_preserve/$pf" ]; then
    cp -r "/tmp/jamun_preserve/$pf" "$DST/$pf" >> "$LOG" 2>&1
    chmod -R 777 "$DST/$pf" >> "$LOG" 2>&1
    echo "Restored: $pf" >> "$LOG"
  fi
done
rm -rf /tmp/jamun_preserve
# ────────────────────────────────────────────────────────────────

# Auto-write version.txt from tar name — always correct regardless of tar contents
DETECTED_VERSION=$(echo "$VERSION_DIR" | sed 's/jamun_v//')
echo "$DETECTED_VERSION" > "$DST/version.txt"
chmod 777 "$DST/version.txt"
echo "version.txt written: $DETECTED_VERSION" >> "$LOG"


# Remove OTA flags
rm -f "$META"
rm -f "$LOCK"

# CLEANUP — delete everything staged so rtc_updates is clean for next OTA
echo "Cleaning up staging area..." >> "$LOG"
rm -rf "$SRC" >> "$LOG" 2>&1
rm -f "$ROOT/$FILE" >> "$LOG" 2>&1
# Belt-and-braces: remove any other leftover jamun_v* folders or tars
find "$ROOT" -maxdepth 1 -mindepth 1 -type d -name "jamun_v*" -exec rm -rf {} + >> "$LOG" 2>&1
find "$ROOT" -maxdepth 1 -name "jamun_v*.tar.gz" -delete >> "$LOG" 2>&1
echo "Staging area cleaned." >> "$LOG"

echo "===== PRE-START OTA DONE $(date) =====" >> "$LOG"
exit 0