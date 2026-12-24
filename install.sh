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
#   --lang de|en    Sprache (Standard: Systemsprache) / language (default: system language)
# Beispiel:
#   curl -fsSL https://raw.githubusercontent.com/areadox/Skripte/main/install.sh | sudo bash -s -- --terminal
# =============================================

set -euo pipefail

REPO_URL="https://github.com/areadox/Skripte.git"
DIR="/opt/docker-stack-setup"
MODE="web"
UPGRADE=true

# --- Sprache ------------------------------------------------------------------
# --lang de|en gilt vor allem anderen, sonst entscheidet die Systemsprache
# (deutsches System = Deutsch, sonst Englisch).
system_lang() { case "${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}" in de*|DE*) echo de ;; *) echo en ;; esac; }
STACK_LANG=$(system_lang)
LANG_SET=()
for ((i = 1; i < $#; i++)); do
    n=$((i + 1))
    if [[ "${!i}" == "--lang" ]]; then STACK_LANG="${!n}"; LANG_SET=(--lang "${!n}"); fi
done
# t "deutsch" "english" -> Text in der gewählten Sprache
t() { if [[ "$STACK_LANG" == en ]]; then printf '%s' "$2"; else printf '%s' "$1"; fi; }

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
info()  { echo -e "${BLUE}[INFO]${NC} $1"; }
ok()    { echo -e "${GREEN}[✓]${NC} $1"; }
warn()  { echo -e "${YELLOW}[⚠]${NC} $1"; }
fail()  { echo -e "${RED}[✗]${NC} $1"; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --terminal)   MODE="terminal"; shift ;;
        --lang)       [[ "${2:-}" == de || "${2:-}" == en ]] || fail "$(t "--lang braucht de oder en" "--lang needs de or en")"; shift 2 ;;
        --no-upgrade) UPGRADE=false; shift ;;
        --dir)        [[ -n "${2:-}" ]] || fail "$(t "--dir braucht einen Pfad" "--dir needs a path")"; DIR="$2"; shift 2 ;;
        *)            fail "$(t "Unbekannte Option: $1" "Unknown option: $1")" ;;
    esac
done

[[ $EUID -eq 0 ]] || fail "$(t "Bitte mit sudo ausführen: curl -fsSL … | sudo bash" "Please run with sudo: curl -fsSL … | sudo bash")"
grep -qiE 'debian|ubuntu' /etc/os-release || fail "$(t "Nur für Debian und Ubuntu." "Only for Debian and Ubuntu.")"

export DEBIAN_FRONTEND=noninteractive

info "$(t "Paketlisten aktualisieren ..." "Updating package lists ...")"
apt-get update -qq

if [[ "$UPGRADE" == true ]]; then
    info "$(t "System aktualisieren (kann einige Minuten dauern) ..." "Updating the system (can take a few minutes) ...")"
    apt-get -y -qq -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold full-upgrade
    ok "$(t "System aktualisiert" "System updated")"
fi

info "$(t "git installieren ..." "Installing git ...")"
apt-get install -y -qq git ca-certificates curl >/dev/null
ok "$(t "git installiert" "git installed")"

if [[ -d "$DIR/.git" ]]; then
    info "$(t "Repository aktualisieren ($DIR) ..." "Updating repository ($DIR) ...")"
    git -C "$DIR" pull --ff-only
else
    info "$(t "Repository holen nach $DIR ..." "Fetching repository to $DIR ...")"
    git clone --depth 1 "$REPO_URL" "$DIR"
fi
chmod +x "$DIR/Docker_stack.sh"
ok "$(t "Dateien liegen in $DIR" "Files are in $DIR")"

if [[ -f /var/run/reboot-required ]]; then
    warn "$(t "Das System-Update braucht einen Neustart (z.B. neuer Kernel)." "The system update needs a restart (e.g. new kernel).")"
    warn "$(t "Die Installation läuft trotzdem weiter – danach bitte einmal neu starten: sudo reboot" "The installation continues anyway – please restart once afterwards: sudo reboot")"
fi

cd "$DIR"
if [[ "$MODE" == "terminal" ]]; then
    # Beim Start über "curl | bash" ist die Eingabe das Skript selbst – Tastatur über /dev/tty holen
    [[ -r /dev/tty ]] || fail "$(t "Kein Terminal für die Abfrage verfügbar – bitte ohne --terminal (Browser) starten." "No terminal available for the questions – please start without --terminal (browser).")"
    exec ./Docker_stack.sh "${LANG_SET[@]}" < /dev/tty
else
    exec ./Docker_stack.sh "${LANG_SET[@]}" --web
fi
