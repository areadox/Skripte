#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 areadox
# =============================================
# DOCKER-STACK – SCHNELLINSTALLATION
# =============================================
# Aktualisiert das System, installiert git, holt dieses Repository und
# startet den Installer (standardmäßig im Browser).
#
#   curl -fsSL https://raw.githubusercontent.com/areadox/Skripte/main/install.sh | sudo bash
#
# Optionen (an "bash -s --" anhängen):
#   --terminal      Einstellungen im Terminal abfragen statt im Browser
#   --no-upgrade    System nicht aktualisieren (nur Paketlisten)
#   --dir <pfad>    Zielordner (Standard: /opt/docker-stack-setup)
# Beispiel:
#   curl -fsSL https://raw.githubusercontent.com/areadox/Skripte/main/install.sh | sudo bash -s -- --terminal
# =============================================

set -euo pipefail

REPO_URL="https://github.com/areadox/Skripte.git"
DIR="/opt/docker-stack-setup"
MODE="web"
UPGRADE=true

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
info()  { echo -e "${BLUE}[INFO]${NC} $1"; }
ok()    { echo -e "${GREEN}[✓]${NC} $1"; }
warn()  { echo -e "${YELLOW}[⚠]${NC} $1"; }
fail()  { echo -e "${RED}[✗]${NC} $1"; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --terminal)   MODE="terminal"; shift ;;
        --no-upgrade) UPGRADE=false; shift ;;
        --dir)        [[ -n "${2:-}" ]] || fail "--dir braucht einen Pfad"; DIR="$2"; shift 2 ;;
        *)            fail "Unbekannte Option: $1" ;;
    esac
done

[[ $EUID -eq 0 ]] || fail "Bitte mit sudo ausführen: curl -fsSL … | sudo bash"
grep -qiE 'debian|ubuntu' /etc/os-release || fail "Nur für Debian und Ubuntu."

export DEBIAN_FRONTEND=noninteractive

info "Paketlisten aktualisieren ..."
apt-get update -qq

if [[ "$UPGRADE" == true ]]; then
    info "System aktualisieren (kann einige Minuten dauern) ..."
    apt-get -y -qq -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold full-upgrade
    ok "System aktualisiert"
fi

info "git installieren ..."
apt-get install -y -qq git ca-certificates curl >/dev/null
ok "git installiert"

if [[ -d "$DIR/.git" ]]; then
    info "Repository aktualisieren ($DIR) ..."
    git -C "$DIR" pull --ff-only
else
    info "Repository holen nach $DIR ..."
    git clone --depth 1 "$REPO_URL" "$DIR"
fi
chmod +x "$DIR/Docker_stack.sh"
ok "Dateien liegen in $DIR"

if [[ -f /var/run/reboot-required ]]; then
    warn "Das System-Update braucht einen Neustart (z.B. neuer Kernel)."
    warn "Die Installation läuft trotzdem weiter – danach bitte einmal neu starten: sudo reboot"
fi

cd "$DIR"
if [[ "$MODE" == "terminal" ]]; then
    # Beim Start über "curl | bash" ist die Eingabe das Skript selbst – Tastatur über /dev/tty holen
    [[ -r /dev/tty ]] || fail "Kein Terminal für die Abfrage verfügbar – bitte ohne --terminal (Browser) starten."
    exec ./Docker_stack.sh < /dev/tty
else
    exec ./Docker_stack.sh --web
fi
