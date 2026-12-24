#!/usr/bin/env bash
set -euo pipefail

# BasePanel Installer v1.0.0
# Repository: https://github.com/shahbazimasoud/BasePanel.git

REPO_URL="${BASEPANEL_REPO_URL:-https://github.com/shahbazimasoud/BasePanel.git}"
INSTALL_DIR="${BASEPANEL_DIR:-/opt/basepanel}"
SERVICE_NAME="basepanel"
APP_PORT="${FRONTEND_PORT:-3000}"

GREEN='\033[0;32m'
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

log() { echo -e "${CYAN}[BasePanel]${NC} $1"; }
ok()  { echo -e "${GREEN}[OK]${NC} $1"; }
warn(){ echo -e "${YELLOW}[WARN]${NC} $1"; }
err() { echo -e "${RED}[ERROR]${NC} $1"; exit 1; }

if [[ $EUID -ne 0 ]]; then
  err "Please run as root (sudo bash install.sh)"
fi

log "Starting BasePanel v1.0.0 installation into ${INSTALL_DIR}..."

# 1. System packages
if command -v apt-get >/dev/null 2>&1; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -y
  apt-get install -y curl git ca-certificates gnupg postgresql postgresql-contrib openssl
elif command -v dnf >/dev/null 2>&1; then
  dnf install -y curl git ca-certificates postgresql-server postgresql-contrib openssl
else
  warn "Unsupported package manager. Ensure Node.js 20+, git, openssl, and PostgreSQL are installed."
fi

# 2. Node.js 20+
if ! command -v node >/dev/null 2>&1 || [[ "$(node -v | cut -d. -f1 | tr -d v)" -lt 20 ]]; then
  log "Installing Node.js 22 LTS..."
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
  apt-get install -y nodejs
fi
ok "Node.js $(node -v) ready"

# 3. Clone or update repository
if [[ -d "${INSTALL_DIR}/.git" ]]; then
  log "Existing installation found. Pulling latest changes..."
  git -C "${INSTALL_DIR}" fetch --all --prune
  git -C "${INSTALL_DIR}" pull --ff-only || warn "Could not fast-forward; continuing with existing files."
else
  log "Cloning ${REPO_URL}..."
  mkdir -p "$(dirname "${INSTALL_DIR}")"
  git clone "${REPO_URL}" "${INSTALL_DIR}"
fi

# 4. PostgreSQL setup
DB_NAME="${DB_NAME:-basepanel_db}"
DB_USER="${DB_USER:-basepanel_user}"
DB_PASSWORD="${DB_PASSWORD:-$(openssl rand -hex 16)}"

if systemctl list-unit-files | grep -q postgresql; then
  systemctl enable --now postgresql || true
  su - postgres -c "psql -tc \"SELECT 1 FROM pg_roles WHERE rolname='${DB_USER}'\" | grep -q 1 || psql -c \"CREATE USER ${DB_USER} WITH PASSWORD '${DB_PASSWORD}';\"" || true
  su - postgres -c "psql -tc \"SELECT 1 FROM pg_database WHERE datname='${DB_NAME}'\" | grep -q 1 || psql -c \"CREATE DATABASE ${DB_NAME} OWNER ${DB_USER};\"" || true
  ok "PostgreSQL database ${DB_NAME} configured"
fi

# 5. Environment file
if [[ ! -f "${INSTALL_DIR}/.env" ]]; then
  VAULT_SECRET="$(openssl rand -hex 32)"
  JWT_SECRET="$(openssl rand -hex 32)"
  cat > "${INSTALL_DIR}/.env" <<EOF
NODE_ENV=production
FRONTEND_PORT=${APP_PORT}
HOST=0.0.0.0
DB_HOST=127.0.0.1
DB_PORT=5432
DB_NAME=${DB_NAME}
DB_USER=${DB_USER}
DB_PASSWORD=${DB_PASSWORD}
VAULT_SECRET=${VAULT_SECRET}
JWT_SECRET=${JWT_SECRET}
GITHUB_REPO=shahbazimasoud/BasePanel
GITHUB_TOKEN=
EOF
  chmod 600 "${INSTALL_DIR}/.env"
  ok "Created ${INSTALL_DIR}/.env"
else
  ok "Keeping existing ${INSTALL_DIR}/.env"
fi

# 6. Install dependencies & build
cd "${INSTALL_DIR}"
log "Installing Node.js dependencies..."
npm install --no-audit --no-fund
log "Building BasePanel production bundle..."
npm run build
ok "Build complete"

# 7. Apply PostgreSQL schema if available
if command -v psql >/dev/null 2>&1 && [[ -f "${INSTALL_DIR}/backend/schema.sql" ]]; then
  # shellcheck disable=SC1091
  set -a && source "${INSTALL_DIR}/.env" && set +a
  PGPASSWORD="${DB_PASSWORD}" psql -h "${DB_HOST}" -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" -f "${INSTALL_DIR}/backend/schema.sql" >/dev/null 2>&1 || warn "Schema auto-apply skipped (will initialize on first boot)."
fi

# 8. Systemd service
cat > "/etc/systemd/system/${SERVICE_NAME}.service" <<EOF
[Unit]
Description=BasePanel Enterprise Management Panel
After=network.target postgresql.service

[Service]
Type=simple
WorkingDirectory=${INSTALL_DIR}
EnvironmentFile=${INSTALL_DIR}/.env
Environment=NODE_ENV=production
ExecStart=$(command -v node) ${INSTALL_DIR}/dist/server.cjs
Restart=always
RestartSec=5
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now "${SERVICE_NAME}"
ok "BasePanel v1.0.0 is running on http://0.0.0.0:${APP_PORT}"
