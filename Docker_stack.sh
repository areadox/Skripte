#!/bin/bash

# =============================================
# DOCKER-STACK-SETUP MIT AUTOMATISCHER PASSWORTGENERIERUNG
# =============================================
# Installiert Docker über apt und richtet einen vollständigen Stack ein mit:
# • Portainer (Management-UI)
# • Paperless-ngx (Dokumentenmanagement)
# • Bitwarden RS (Passwortmanager)
# • Heimdall (Dashboard)
# • Immich (Fotos/Video-Alternative zu Google)
#
# 🔐 ALLE PASSWÖRTER WERDEN AUTOMATISCH GENERIERT UND SICHER GESPEICHERT
# 📁 KONFIGURATIONEN WERDEN IN /opt/docker_services ABGELEGT
# =============================================

# --- Farben & Logging ---
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m' # No Color

LOG_FILE="/var/log/docker_stack_setup.log"
SECRETS_FILE="$CONFIG_DIR/.secrets"
exec > >(tee -a "$LOG_FILE") 2>&1

log_info() { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[✓]${NC} $1"; }
log_warning() { echo -e "${YELLOW}[⚠]${NC} $1"; }
log_error() { echo -e "${RED}[✗]${NC} $1"; exit 1; }
log_header() { echo -e "\n${PURPLE}=== $1 ===${NC}\n"; }

# --- Globale Variablen ---
DOCKER_COMPOSE_VERSION="2.24.5"
CONFIG_DIR="/opt/docker_services"
COMPOSE_FILE="$CONFIG_DIR/docker-compose.yml"
ENV_FILE="$CONFIG_DIR/.env"
HOST_IP=""
DOCKER_COMPOSE_BIN="/usr/local/bin/docker-compose"
NETWORK_NAME="docker_services_network"

# =============================================
# HILFE-FUNKTION
# =============================================
show_help() {
    cat << "EOF"
${GREEN}===============================================================================
${BOLD}DOCKER-STACK-SETUP - HILFE${NC}
===============================================================================

${CYAN}Verwendung:${NC}
  sudo $0 [OPTION]

${CYAN}Optionen:${NC}
  -h, --help       Zeigt diese Hilfe an
  -update, --update Aktualisiert alle Docker-Dienste (ohne Neuinstallation)
      --ip <IP>    Manuelle IP-Adresse angeben (z.B. --ip 192.168.1.100)

${CYAN}Beispiele:${NC}
  sudo $0                    # Führt eine vollständige Neuinstallation aus
  sudo $0 --update           # Aktualisiert bestehende Dienste
  sudo $0 -h                 # Zeigt diese Hilfe an
  sudo $0 --ip 192.168.1.50  # Installiert mit manueller IP

${GREEN}===============================================================================
EOF
    exit 0
}

# =============================================
# UPDATE-FUNKTION
# =============================================
update_services() {
    log_header "DIENSTE AKTUALISIEREN"

    if [[ ! -f "$COMPOSE_FILE" ]]; then
        log_error "docker-compose.yml nicht gefunden! Führe eine Neuinstallation aus."
    fi

    log_info "🔄 Überprüfe auf Docker-Updates..."
    apt-get update && apt-get install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin

    log_info "📥 Lade neue Images herunter..."
    if ! timeout 900 docker-compose -f "$COMPOSE_FILE" pull; then
        log_error "❌ Images konnten nicht heruntergeladen werden. Prüfe deine Internetverbindung."
    fi

    log_info "🚀 Starte Dienste neu..."
    if ! docker-compose -f "$COMPOSE_FILE" up -d --remove-orphans; then
        log_error "❌ Dienste konnten nicht aktualisiert werden. Prüfe: $LOG_FILE"
    fi

    sleep 45
    if docker ps | grep -q "immich-server"; then
        log_success "✅ Alle Dienste wurden erfolgreich aktualisiert!"
        show_access_info
    else
        log_error "⚠️  Einige Dienste konnten nicht gestartet werden. Prüfe Logs: $LOG_FILE"
    fi
}

# =============================================
# SYSTEMVORAUSSETZUNGEN PRÜFEN
# =============================================
check_system() {
    log_header "SYSTEMVORAUSSETZUNGEN PRÜFEN"

    if [[ $EUID -ne 0 ]]; then
        log_error "❌ Skript muss als root ausgeführt werden (sudo)."
    fi

    if ! grep -qiE "debian|ubuntu" /etc/os-release; then
        log_warning "⚠️  Dieses Skript ist für Debian/Ubuntu optimiert."
    fi

    if ! ping -c 1 github.com &> /dev/null; then
        log_error "❌ Keine Internetverbindung. Prüfe dein Netzwerk."
    fi

    log_success "✅ Systemvoraussetzungen erfüllt"
}

# =============================================
# HOST-IP ERMITTELN
# =============================================
get_host_ip() {
    log_header "HOST-IP ERMITTELN"

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --ip)
                HOST_IP="$2"
                shift 2
                ;;
            *)
                shift
                ;;
        esac
    done

    if [[ -z "$HOST_IP" ]]; then
        HOST_IP=$(hostname -I | awk '{print $1}')
        if [[ -z "$HOST_IP" ]]; then
            log_error "❌ Host-IP konnte nicht automatisch ermittelt werden. Bitte gib sie manuell an: --ip <IP>"
        fi
    fi

    log_success "✅ Host-IP: $HOST_IP"
}

# =============================================
# PASSWÖRTER GENERIEREN
# =============================================
generate_passwords() {
    log_header "PASSWÖRTER GENERIEREN"

    log_info "🔐 Generiere sichere Passwörter..."

    PORTTAINER_PASSWORD=$(openssl rand -base64 20)
    PAPERLESS_ADMIN_PASSWORD=$(openssl rand -base64 20)
    BITWARDEN_ADMIN_PASSWORD=$(openssl rand -base64 20)
    POSTGRES_PASSWORD=$(openssl rand -base64 20)
    REDIS_PASSWORD=$(openssl rand -base64 20)
    BITWARDEN_ADMIN_TOKEN=$(openssl rand -hex 32)

    mkdir -p "$CONFIG_DIR"
    {
        echo "# 🔐 PASSWÖRTER FÜR DOCKER-SERVICES"
        echo "# 📁 Speicherort: $SECRETS_FILE"
        echo ""
        echo "PORTTAINER_PASSWORD=\"$PORTTAINER_PASSWORD\""
        echo "PAPERLESS_ADMIN_PASSWORD=\"$PAPERLESS_ADMIN_PASSWORD\""
        echo "BITWARDEN_ADMIN_PASSWORD=\"$BITWARDEN_ADMIN_PASSWORD\""
        echo "POSTGRES_PASSWORD=\"$POSTGRES_PASSWORD\""
        echo "REDIS_PASSWORD=\"$REDIS_PASSWORD\""
        echo "BITWARDEN_ADMIN_TOKEN=\"$BITWARDEN_ADMIN_TOKEN\""
    } > "$SECRETS_FILE"
    chmod 600 "$SECRETS_FILE"

    log_success "✅ Passwörter wurden in $SECRETS_FILE gespeichert"
    log_warning "🔑 Speichere diese Passwörter sicher!"
}

# =============================================
# DOCKER & DOCKER COMPOSE INSTALLIEREN
# =============================================
install_docker_apt() {
    log_header "DOCKER & DOCKER COMPOSE INSTALLIEREN"

    log_info "📦 Installiere Docker und Docker Compose über apt..."

    apt-get remove -y docker docker-engine docker.io containerd runc 2>/dev/null

    apt-get update && apt-get install -y \
        ca-certificates curl gnupg lsb-release software-properties-common

    mkdir -p /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable" | tee /etc/apt/sources.list.d/docker.list > /dev/null

    apt-get update
    apt-get install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin

    if ! command -v docker-compose &> /dev/null; then
        curl -SL "https://github.com/docker/compose/releases/download/v$DOCKER_COMPOSE_VERSION/docker-compose-linux-$(uname -m)" -o "$DOCKER_COMPOSE_BIN"
        chmod +x "$DOCKER_COMPOSE_BIN"
    fi

    if ! id -nG "$SUDO_USER" | grep -qw "docker"; then
        usermod -aG docker "$SUDO_USER"
        log_warning "🔄 Benutzer $SUDO_USER zur Docker-Gruppe hinzugefügt. Starte neu für Änderungen."
    fi

    log_success "✅ Docker und Docker Compose installiert"
}

# =============================================
# IMMICH-DATEIEN HERUNTERLADEN
# =============================================
download_immich_files() {
    log_header "IMMICH-DATEIEN HERUNTERLADEN"

    mkdir -p "$CONFIG_DIR" || log_error "❌ Verzeichnis $CONFIG_DIR konnte nicht erstellt werden."

    log_info "📥 Lade Immich-Dateien herunter..."
    if ! wget -O "$COMPOSE_FILE" "https://github.com/immich-app/immich/releases/latest/download/docker-compose.yml"; then
        log_error "❌ docker-compose.yml konnte nicht heruntergeladen werden."
    fi

    if ! wget -O "$ENV_FILE" "https://github.com/immich-app/immich/releases/latest/download/example.env"; then
        log_error "❌ .env konnte nicht heruntergeladen werden."
    fi

    log_success "✅ Immich-Dateien erfolgreich heruntergeladen"
}

# =============================================
# NETZWERK DEFINIEREN
# =============================================
define_network() {
    log_header "NETZWERK DEFINIEREN"

    log_info "🌐 Definiere Netzwerk: $NETWORK_NAME..."
    sed -i "1i networks:\n  $NETWORK_NAME:\n    driver: bridge\n" "$COMPOSE_FILE"
    log_success "✅ Netzwerk $NETWORK_NAME definiert"
}

# =============================================
# PORTAINER INSTALLIEREN
# =============================================
install_portainer() {
    log_header "PORTAINER INSTALLIEREN"

    log_info "📁 Erstelle Portainer-Verzeichnis..."
    mkdir -p "$CONFIG_DIR/portainer_data" || log_error "❌ Verzeichnis konnte nicht erstellt werden."

    load_passwords

    log_info "🔧 Füge Portainer zur docker-compose.yml hinzu..."
    cat >> "$COMPOSE_FILE" << EOF

  portainer:
    image: portainer/portainer-ce:latest
    container_name: portainer
    restart: unless-stopped
    security_opt:
      - no-new-privileges:true
    volumes:
      - /etc/localtime:/etc/localtime:ro
      - /var/run/docker.sock:/var/run/docker.sock:ro
      - $CONFIG_DIR/portainer_data:/data
    ports:
      - "9443:9443"
    networks:
      - $NETWORK_NAME
    environment:
      - TZ=Europe/Berlin
      - PORTAINER_ADMIN_PASSWORD=$PORTTAINER_PASSWORD
EOF

    log_success "✅ Portainer mit Passwort hinzugefügt"
    log_warning "🔑 Portainer Admin-Passwort: $PORTTAINER_PASSWORD"
}

# =============================================
# ZUSÄTZLICHE DIENSTE HINZUFÜGEN (KORRIGIERT!)
# =============================================
add_additional_services() {
    log_header "ZUSÄTZLICHE DIENSTE HINZUFÜGEN"

    load_passwords

    log_info "📁 Erstelle Verzeichnisse..."
    mkdir -p "$CONFIG_DIR"/{paperless/{data,media,export,consume},postgres/data,redis/data,bitwarden/data,heimdall/config} || \
        log_error "❌ Verzeichnisse konnten nicht erstellt werden"

    log_info "🔧 Füge Paperless, Bitwarden und Heimdall hinzu..."

    # Paperless
    cat >> "$COMPOSE_FILE" << EOF

  paperless:
    image: ghcr.io/paperless-ngx/paperless-ngx:latest
    container_name: paperless
    restart: unless-stopped
    depends_on:
      - redis
      - postgres
    volumes:
      - $CONFIG_DIR/paperless/data:/usr/src/paperless/data
      - $CONFIG_DIR/paperless/media:/usr/src/paperless/media
      - $CONFIG_DIR/paperless/export:/usr/src/paperless/export
      - $CONFIG_DIR/paperless/consume:/usr/src/paperless/consume
    environment:
      - PAPERLESS_REDIS=redis://redis:6379
      - PAPERLESS_DBHOST=postgres
      - PAPERLESS_DBNAME=paperless
      - PAPERLESS_DBUSER=paperless
      - PAPERLESS_DBPASS=$POSTGRES_PASSWORD
      - PAPERLESS_ADMIN_USER=admin
      - PAPERLESS_ADMIN_PASSWORD=$PAPERLESS_ADMIN_PASSWORD
      - PAPERLESS_TIME_ZONE=Europe/Berlin
    ports:
      - "8000:8000"
    networks:
      - $NETWORK_NAME

  postgres:
    image: postgres:15
    container_name: postgres
    restart: unless-stopped
    volumes:
      - $CONFIG_DIR/postgres/data:/var/lib/postgresql/data
    environment:
      - POSTGRES_DB=paperless
      - POSTGRES_USER=paperless
      - POSTGRES_PASSWORD=$POSTGRES_PASSWORD
    networks:
      - $NETWORK_NAME

  redis:
    image: redis:7
    container_name: redis
    restart: unless-stopped
    command: redis-server --requirepass $REDIS_PASSWORD
    volumes:
      - $CONFIG_DIR/redis/data:/data
    networks:
      - $NETWORK_NAME
EOF

    # Bitwarden (KORRIGIERT - restart gehört NICHT in volumes!)
    cat >> "$COMPOSE_FILE" << EOF

  bitwarden:
    image: vaultwarden/server:latest
    container_name: bitwarden
    restart: unless-stopped
    volumes:
      - $CONFIG_DIR/bitwarden/data:/data
    environment:
      - ROCKET_ENV=production
      - SIGNUPS_ALLOWED=false
      - ADMIN_TOKEN=$BITWARDEN_ADMIN_TOKEN
      - ADMIN_PASSWORD=$BITWARDEN_ADMIN_PASSWORD
    ports:
      - "8080:80"
    networks:
      - $NETWORK_NAME
EOF

    # Heimdall
    cat >> "$COMPOSE_FILE" << EOF

  heimdall:
    image: lscr.io/linuxserver/heimdall:latest
    container_name: heimdall
    restart: unless-stopped
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=Europe/Berlin
    volumes:
      - $CONFIG_DIR/heimdall/config:/config
    ports:
      - "8081:80"
    networks:
      - $NETWORK_NAME
EOF

    log_success "✅ Alle Dienste mit korrekter Struktur hinzugefügt"
}

# =============================================
# PORTS ANPASSEN
# =============================================
adjust_ports() {
    log_header "PORTS ANPASSEN"

    log_info "🔧 Passe Ports an..."

    sed -i 's/9000:9000/9443:9443/g' "$COMPOSE_FILE" 2>/dev/null
    sed -i 's/3001:3001/2283:3001/g' "$COMPOSE_FILE" 2>/dev/null

    if [[ -f "$ENV_FILE" ]]; then
        sed -i "s|IMMICH_SERVER_URL=http://localhost:3001|IMMICH_SERVER_URL=http://$HOST_IP:2283|g" "$ENV_FILE"
    fi

    log_success "✅ Ports angepasst"
}

# =============================================
# DIENSTE STARTEN
# =============================================
start_services() {
    log_header "DIENSTE STARTEN"

    log_info "📥 Lade Images herunter (kann einige Minuten dauern)..."
    if ! timeout 900 docker-compose -f "$COMPOSE_FILE" pull; then
        log_error "❌ Images konnten nicht heruntergeladen werden. Prüfe Internetverbindung."
    fi

    log_info "🚀 Starte Docker-Dienste..."
    if ! docker-compose -f "$COMPOSE_FILE" up -d; then
        log_error "❌ Dienste konnten nicht gestartet werden. Prüfe: $LOG_FILE"
    fi

    sleep 45
    if docker ps | grep -q "immich-server"; then
        log_success "✅ Alle Dienste laufen erfolgreich!"
    else
        log_error "⚠️  Einige Dienste konnten nicht gestartet werden. Prüfe Logs: $LOG_FILE"
    fi
}

# =============================================
# PASSWÖRTER LADEN
# =============================================
load_passwords() {
    if [[ ! -f "$SECRETS_FILE" ]]; then
        log_error "❌ Passwortdatei nicht gefunden!"
    fi
    source "$SECRETS_FILE"
}

# =============================================
# ZUGRIFFSDATEN ANZEIGEN
# =============================================
show_access_info() {
    load_passwords

    echo -e "\n${GREEN}${BOLD}===============================================================================${NC}"
    echo -e "${GREEN}${BOLD}=== ZUGRIFFSDATEN FÜR DEINEN DOCKER-STACK ===${NC}"
    echo -e "${GREEN}${BOLD}===============================================================================${NC}"

    echo -e "\n${CYAN}🌐 Web-Interfaces:${NC}"
    echo "  📁 Portainer       ${BOLD}https://$HOST_IP:9443${NC}"
    echo "  📁 Immich          ${BOLD}http://$HOST_IP:2283${NC}"
    echo "  📁 Paperless       ${BOLD}http://$HOST_IP:8000${NC}"
    echo "  📁 Bitwarden       ${BOLD}http://$HOST_IP:8080${NC}"
    echo "  📁 Heimdall        ${BOLD}http://$HOST_IP:8081${NC}"

    echo -e "\n${CYAN}🔐 WICHTIGE PASSWÖRTER:${NC}"
    echo "  🔑 Portainer Admin:      ${BOLD}$PORTTAINER_PASSWORD${NC}"
    echo "  🔑 Paperless Admin:      ${BOLD}$PAPERLESS_ADMIN_PASSWORD${NC}"
    echo "  🔑 Bitwarden Admin:      ${BOLD}$BITWARDEN_ADMIN_PASSWORD${NC}"
    echo "  🔑 Bitwarden Admin Token: ${BOLD}$BITWARDEN_ADMIN_TOKEN${NC}"

    echo -e "\n${CYAN}📂 Verzeichnisse:${NC}"
    echo "  📁 Konfigurationen:      ${BOLD}$CONFIG_DIR${NC}"
    echo "  📁 Passwörter:           ${BOLD}$SECRETS_FILE${NC}"
    echo "  📁 Logs:                 ${BOLD}$LOG_FILE${NC}"

    echo -e "\n${YELLOW}${BOLD}⚠️  WICHTIG:${NC} Speichere die Passwörter sicher!"
    echo -e "${GREEN}${BOLD}✅ Installation abgeschlossen!${NC}\n"
}

# =============================================
# HAUPTPROGRAMM
# =============================================
main() {
    for arg in "$@"; do
        if [[ "$arg" == "-h" || "$arg" == "--help" ]]; then
            show_help
        elif [[ "$arg" == "-update" || "$arg" == "--update" ]]; then
            update_services
            exit 0
        fi
    done

    check_system
    get_host_ip "$@"
    generate_passwords
    install_docker_apt
    download_immich_files
    define_network
    install_portainer
    add_additional_services
    adjust_ports
    start_services
    show_access_info
}

main "$@"