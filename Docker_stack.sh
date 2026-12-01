#!/bin/bash

# =============================================
# DOCKER-STACK – INSTALLATION AUF DIESEM SERVER
# =============================================
# Richtet Portainer, Immich, Paperless-ngx, Vaultwarden und Heimdall ein –
# inkl. festen Versionen, täglichem Backup (restic) und optional internem
# HTTPS mit Firmen-Domain.
#
# Die eigentliche Arbeit macht das Ansible-Playbook in ./ansible. Dieses
# Skript installiert nur Ansible und führt das Playbook lokal aus.
# Für mehrere Server: siehe README.md.
#
#   sudo ./Docker_stack.sh            Installieren bzw. aktualisieren
#   sudo ./Docker_stack.sh --check    Nur anzeigen, was geändert würde
#   sudo ./Docker_stack.sh -h         Hilfe
#
# Einstellungen: ansible/inventory/local.yml (wird beim ersten Start angelegt)
# =============================================

set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
log_info()    { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[✓]${NC} $1"; }
log_warning() { echo -e "${YELLOW}[⚠]${NC} $1"; }
log_error()   { echo -e "${RED}[✗]${NC} $1"; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ANSIBLE_DIR="$SCRIPT_DIR/ansible"
INVENTORY="$ANSIBLE_DIR/inventory/local.yml"
VENV="/opt/docker-stack-ansible"
LOG_FILE="/var/log/docker_stack_setup.log"

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    sed -n '3,19p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
fi

[[ $EUID -eq 0 ]] || log_error "Bitte mit sudo ausführen."
[[ -f "$ANSIBLE_DIR/site.yml" ]] || log_error "Ordner ansible/ fehlt – bitte das ganze Repository auschecken."

# --- Einstellungen anlegen ---------------------------------------------------
if [[ ! -f "$INVENTORY" ]]; then
    mkdir -p "$(dirname "$INVENTORY")"
    cp "$ANSIBLE_DIR/examples/local.yml" "$INVENTORY"
    chmod 600 "$INVENTORY"
    log_warning "Einstellungen angelegt: $INVENTORY"
    log_warning "Bitte dort mindestens das Backup-Ziel und -Passwort eintragen"
    log_warning "(oder stack_backup_enabled: false setzen) und das Skript erneut starten."
    exit 0
fi

# --- Ansible installieren (eigene venv, unabhängig von der Distribution) ------
if [[ ! -x "$VENV/bin/ansible-playbook" ]]; then
    log_info "Installiere Ansible nach $VENV ..."
    apt-get update -qq
    apt-get install -y -qq python3 python3-venv python3-apt >/dev/null
    python3 -m venv "$VENV"
    "$VENV/bin/pip" install -q --upgrade pip
    # pip wählt automatisch die neueste mit dem System-Python kompatible Version
    "$VENV/bin/pip" install -q "ansible-core>=2.16,<2.20"
    log_success "Ansible installiert"
fi

log_info "Installiere/aktualisiere Ansible-Collections..."
"$VENV/bin/ansible-galaxy" collection install -r "$ANSIBLE_DIR/requirements.yml" >/dev/null

# --- Playbook ausführen ------------------------------------------------------
log_info "Starte Playbook (Log: $LOG_FILE) ..."
touch "$LOG_FILE" && chmod 600 "$LOG_FILE"
cd "$ANSIBLE_DIR"
ANSIBLE_LOG_PATH="$LOG_FILE" "$VENV/bin/ansible-playbook" -i "$INVENTORY" site.yml "$@"
