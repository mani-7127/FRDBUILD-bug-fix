#!/bin/bash

SRC="$1"
DST="$2"
ROOT="/home/pi/rtc_updates"
LOG="$ROOT/ota_apply.log"
META="$ROOT/current_update"
LOCK="$ROOT/update.lock"

mkdir -p "$ROOT"

echo "===== OTA APPLY REQUEST $(date) =====" >> "$LOG"
echo "SRC=$SRC" >> "$LOG"
echo "DST=$DST" >> "$LOG"

if [ -z "$SRC" ] || [ -z "$DST" ]; then
  echo "ERROR: Missing arguments. SRC=$SRC DST=$DST" >> "$LOG"
  rm -f "$LOCK"
  exit 1
fi

if [ ! -f "$META" ]; then
  echo "ERROR: current_update missing. Cannot apply OTA." >> "$LOG"
  rm -f "$LOCK"
  exit 1
fi

if [ ! -d "$SRC" ]; then
  echo "ERROR: Source folder missing: $SRC" >> "$LOG"
  rm -f "$LOCK"
  exit 1
fi

if [ ! -f "$SRC/jamun" ]; then
  echo "ERROR: jamun binary missing: $SRC/jamun" >> "$LOG"
  rm -f "$LOCK"
  exit 1
fi

# FIX 4: chmod staged scripts (SRC), not the old DST scripts
echo "Preparing staged scripts permissions..." >> "$LOG"
chmod 777 "$SRC/scripts/"*.sh 2>/dev/null

echo "Restarting jamun service so pre_start_ota.sh can apply update..." >> "$LOG"

(
  sleep 1
  systemctl restart jamun.service
) >> "$LOG" 2>&1 &

echo "===== OTA APPLY HANDOFF DONE $(date) =====" >> "$LOG"
exit 0