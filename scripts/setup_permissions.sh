#!/bin/bash
# setup_permissions.sh
# Run ONCE on each new Pi after first SD card flash.
# After this, pre_start_ota.sh handles permissions automatically.

set -e

echo "=== Jamun Permission Setup ==="

# Install ACL if not present
apt-get install -y acl

# /mnt/app/jamun — app install directory
mkdir -p /mnt/app/jamun
chmod -R 777 /mnt/app/jamun
chown -R root:root /mnt/app/jamun
setfacl -R -d -m u::rwx,g::rwx,o::rwx /mnt/app/jamun
setfacl -R -m u::rwx,g::rwx,o::rwx /mnt/app/jamun

# Write version.txt from installed jamun binary folder
# This is read by checkupdate.go to detect installed version
# and prevent reinstalling the same version
VERSION_FILE="/mnt/app/jamun/version.txt"
if [ ! -f "$VERSION_FILE" ]; then
  echo "unknown" > "$VERSION_FILE"
  chmod 777 "$VERSION_FILE"
  echo "Created version.txt (unknown — will be set correctly after first OTA)"
else
  echo "version.txt already exists: $(cat $VERSION_FILE)"
fi

# /home/pi/rtc_updates — OTA staging area
mkdir -p /home/pi/rtc_updates
chmod -R 777 /home/pi/rtc_updates
chown -R pi:pi /home/pi/rtc_updates
touch /home/pi/rtc_updates/ota_apply.log
chmod 777 /home/pi/rtc_updates/ota_apply.log

# /home/pi/jamun_backup — rollback backups
mkdir -p /home/pi/jamun_backup
chmod -R 777 /home/pi/jamun_backup
chown -R pi:pi /home/pi/jamun_backup

# Reload and enable systemd service
systemctl daemon-reload
systemctl enable jamun.service

echo "=== Setup complete. This Pi is ready for OTA. ==="