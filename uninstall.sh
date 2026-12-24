#!/usr/bin/env bash
set -euo pipefail
SERVICE_NAME="basepanel"
INSTALL_DIR="${BASEPANEL_DIR:-/opt/basepanel}"

if [[ $EUID -ne 0 ]]; then
  echo "Please run as root (sudo bash uninstall.sh)"
  exit 1
fi

systemctl disable --now "${SERVICE_NAME}" 2>/dev/null || true
rm -f "/etc/systemd/system/${SERVICE_NAME}.service"
systemctl daemon-reload
echo "BasePanel service removed. Application files in ${INSTALL_DIR} were kept (remove manually if desired)."
