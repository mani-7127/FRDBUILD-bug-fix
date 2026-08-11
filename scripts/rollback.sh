#!/bin/bash

BACKUP="$1"
DST="$2"
ROOT="/home/pi/rtc_updates"
LOG="$ROOT/ota_apply.log"
PENDING="$ROOT/pending_rollback"
LOCK="$ROOT/update.lock"

mkdir -p "$ROOT"

echo "===== ROLLBACK APPLY REQUEST $(date) =====" >> "$LOG"
echo "BACKUP=$BACKUP" >> "$LOG"
echo "DST=$DST" >> "$LOG"

if [ -z "$BACKUP" ] || [ -z "$DST" ]; then
  echo "ERROR: Missing arguments. BACKUP=$BACKUP DST=$DST" >> "$LOG"
  rm -f "$LOCK"
  exit 1
fi

if [ ! -d "$BACKUP" ]; then
  echo "ERROR: Backup folder missing: $BACKUP" >> "$LOG"
  rm -f "$LOCK"
  exit 1
fi

if [ ! -f "$BACKUP/jamun" ]; then
  echo "ERROR: jamun binary missing in backup: $BACKUP/jamun" >> "$LOG"
  rm -f "$LOCK"
  exit 1
fi

echo "$BACKUP" > "$PENDING"
chmod 666 "$PENDING"

echo "Restarting jamun service so pre_start_ota.sh can apply rollback..." >> "$LOG"

(
  sleep 1
  systemctl restart jamun.service
) >> "$LOG" 2>&1 &

echo "===== ROLLBACK APPLY HANDOFF DONE $(date) =====" >> "$LOG"
exit 0