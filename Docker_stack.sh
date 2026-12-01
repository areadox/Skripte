#!/bin/bash

# =============================================
# DOCKER-STACK-SETUP MIT AUTOMATISCHER PASSWORTGENERIERUNG
# =============================================
# Installiert Docker (offizielles apt-Repo) und richtet einen Stack ein mit:
# • Portainer     (Management-UI)            https://<IP>:9443
# • Immich        (Fotos/Videos)             http://<IP>:2283
# • Paperless-ngx (Dokumentenmanagement)     http://<IP>:8000
# • Vaultwarden   (Passwortmanager, HTTPS)   https://<IP>:8443
# • Heimdall      (Dashboard)                http://<IP>:8081
#
# Aufbau unter /opt/docker_services:
#   .secrets                 Passwörter + Einstellungen (nur root lesbar)
#   immich/                  Original-Compose + .env von Immich (eigenes Projekt)
#   stack/                   Compose für alle anderen Dienste (eigenes Projekt)
#   portainer/ paperless/ vaultwarden/ heimdall/ caddy/   Daten der Dienste
#
# Das Skript ist wiederholbar: vorhandene Passwörter werden wiederverwendet,
# Immich-Dateien und Datenbanken werden nicht überschrieben.
# =============================================

set -o pipefail

# --- Farben ---
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

# --- Globale Variablen ---
CONFIG_DIR="/opt/docker_services"
SECRETS_FILE="$CONFIG_DIR/.secrets"
IMMICH_DIR="$CONFIG_DIR/immich"
STACK_DIR="$CONFIG_DIR/stack"
LOG_FILE="/var/log/docker_stack_setup.log"
HOST_IP=""
MODE="install"

PORT_PORTAINER=9443
PORT_IMMICH=2283
PORT_PAPERLESS=8000
PORT_VAULTWARDEN=8443
PORT_HEIMDALL=8081

# --- Logging ---
log_info()    { echo -e "${BLUE}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[✓]${NC} $1"; }
log_warning() { echo -e "${YELLOW}[⚠]${NC} $1"; }
log_error()   { echo -e "${RED}[✗]${NC} $1"; exit 1; }
log_header()  { echo -e "\n${PURPLE}=== $1 ===${NC}\n"; }

# =============================================
# HILFE
# =============================================
show_help() {
    echo -e "${GREEN}===============================================================================${NC}
${BOLD}DOCKER-STACK-SETUP - HILFE${NC}
${GREEN}===============================================================================${NC}

${CYAN}Verwendung:${NC}
  sudo $0 [OPTIONEN]

${CYAN}Optionen:${NC}
  -h, --help          Zeigt diese Hilfe an
  -update, --update   Aktualisiert Docker und alle Dienste (ohne Neuinstallation)
  --ip <IP>           Host-IP manuell angeben (z.B. --ip 192.168.1.100)

${CYAN}Beispiele:${NC}
  sudo $0                    # Vollständige Installation
  sudo $0 --update           # Bestehende Dienste aktualisieren
  sudo $0 --ip 192.168.1.50  # Installation mit manueller IP
"
    exit 0
}

# =============================================
# ARGUMENTE
# =============================================
parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                show_help
                ;;
            -update|--update)
                MODE="update"
                shift
                ;;
            --ip)
                [[ -n "${2:-}" ]] || log_error "❌ --ip braucht eine IP-Adresse."
                HOST_IP="$2"
                shift 2
                ;;
            *)
                log_error "❌ Unbekannte Option: $1 (siehe --help)"
                ;;
        esac
    done
}

# =============================================
# LOGGING EINRICHTEN
# =============================================
# Alles geht ins Log – Passwörter werden aber nur auf dem Terminal (FD 3)
# ausgegeben, nie in die Log-Datei.
setup_logging() {
    touch "$LOG_FILE" && chmod 600 "$LOG_FILE"
    exec 3>&1
    exec > >(tee -a "$LOG_FILE") 2>&1
}

# =============================================
# SYSTEMVORAUSSETZUNGEN
# =============================================
check_root() {
    if [[ $EUID -ne 0 ]]; then
        echo -e "${RED}[✗]${NC} ❌ Skript muss als root ausgeführt werden (sudo)."
        exit 1
    fi
}

check_system() {
    log_header "SYSTEMVORAUSSETZUNGEN PRÜFEN"

    if ! grep -qiE "debian|ubuntu" /etc/os-release; then
        log_warning "⚠️  Dieses Skript ist für Debian/Ubuntu gedacht."
    fi

    command -v curl &>/dev/null || { apt-get update && apt-get install -y curl; } \
        || log_error "❌ curl konnte nicht installiert werden."

    if ! curl -fsS --max-time 15 -o /dev/null https://download.docker.com; then
        log_error "❌ Keine Internetverbindung (download.docker.com nicht erreichbar)."
    fi

    log_success "✅ Systemvoraussetzungen erfüllt"
}

# =============================================
# HOST-IP ERMITTELN
# =============================================
get_host_ip() {
    log_header "HOST-IP ERMITTELN"

    if [[ -z "$HOST_IP" ]]; then
        # IP der Schnittstelle mit der Default-Route (nicht docker0 o.ä.)
        HOST_IP=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}')
        [[ -z "$HOST_IP" ]] && HOST_IP=$(hostname -I | awk '{print $1}')
    fi

    if [[ ! "$HOST_IP" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
        log_error "❌ Ungültige oder keine Host-IP ('$HOST_IP'). Bitte manuell angeben: --ip <IP>"
    fi

    log_success "✅ Host-IP: $HOST_IP"
}

# =============================================
# PASSWÖRTER (WIEDERVERWENDEN ODER ERZEUGEN)
# =============================================
gen_secret() { openssl rand -hex "${1:-20}"; }

load_or_generate_secrets() {
    log_header "PASSWÖRTER"

    mkdir -p "$CONFIG_DIR" && chmod 755 "$CONFIG_DIR" \
        || log_error "❌ Verzeichnis $CONFIG_DIR konnte nicht erstellt werden."

    local saved_ip=""
    if [[ -f "$SECRETS_FILE" ]]; then
        log_info "🔐 Vorhandene Passwörter werden wiederverwendet ($SECRETS_FILE)"
        saved_ip="$HOST_IP"
        # shellcheck source=/dev/null
        source "$SECRETS_FILE"
        # Eine per --ip übergebene IP hat Vorrang vor der gespeicherten
        [[ -n "$saved_ip" ]] && HOST_IP="$saved_ip"
    else
        log_info "🔐 Generiere neue Passwörter..."
    fi

    # Nur hex-Zeichen: sicher in URLs, YAML und Shell
    : "${PORTAINER_PASSWORD:=$(gen_secret 16)}"
    : "${PAPERLESS_ADMIN_PASSWORD:=$(gen_secret 16)}"
    : "${PAPERLESS_DB_PASSWORD:=$(gen_secret 20)}"
    : "${PAPERLESS_SECRET_KEY:=$(gen_secret 32)}"
    : "${REDIS_PASSWORD:=$(gen_secret 20)}"
    : "${VAULTWARDEN_ADMIN_TOKEN:=$(gen_secret 32)}"
    : "${IMMICH_DB_PASSWORD:=$(gen_secret 20)}"

    umask 077
    cat > "$SECRETS_FILE" << EOF
# 🔐 PASSWÖRTER & EINSTELLUNGEN FÜR DOCKER-SERVICES
# Wird beim nächsten Lauf wiederverwendet – NICHT löschen, sonst passen
# die Datenbank-Passwörter nicht mehr!
HOST_IP="$HOST_IP"
PORTAINER_PASSWORD="$PORTAINER_PASSWORD"
PAPERLESS_ADMIN_PASSWORD="$PAPERLESS_ADMIN_PASSWORD"
PAPERLESS_DB_PASSWORD="$PAPERLESS_DB_PASSWORD"
PAPERLESS_SECRET_KEY="$PAPERLESS_SECRET_KEY"
REDIS_PASSWORD="$REDIS_PASSWORD"
VAULTWARDEN_ADMIN_TOKEN="$VAULTWARDEN_ADMIN_TOKEN"
IMMICH_DB_PASSWORD="$IMMICH_DB_PASSWORD"
EOF
    umask 022
    chmod 600 "$SECRETS_FILE"

    if [[ -f /.secrets ]]; then
        log_warning "⚠️  Alte Datei /.secrets (von der früheren Skriptversion) gefunden – wird nicht mehr benutzt und kann gelöscht werden."
    fi

    log_success "✅ Passwörter in $SECRETS_FILE gespeichert"
}

# =============================================
# DOCKER INSTALLIEREN
# =============================================
install_docker_apt() {
    log_header "DOCKER INSTALLIEREN"

    if command -v docker &>/dev/null && docker compose version &>/dev/null; then
        log_success "✅ Docker und Compose-Plugin bereits installiert – überspringe Installation"
    else
        log_info "📦 Installiere Docker aus dem offiziellen Repository..."

        # shellcheck source=/dev/null
        . /etc/os-release
        local distro="$ID"
        local codename="${VERSION_CODENAME:-}"
        if [[ "$distro" != "ubuntu" && "$distro" != "debian" ]]; then
            if [[ "${ID_LIKE:-}" == *ubuntu* ]]; then
                distro="ubuntu"; codename="${UBUNTU_CODENAME:-$codename}"
            else
                distro="debian"
            fi
        fi
        [[ -n "$codename" ]] || log_error "❌ Distributions-Codename konnte nicht ermittelt werden."

        apt-get remove -y docker.io docker-doc docker-compose podman-docker containerd runc 2>/dev/null

        apt-get update && apt-get install -y ca-certificates curl gnupg \
            || log_error "❌ Basispakete konnten nicht installiert werden."

        install -m 0755 -d /etc/apt/keyrings
        curl -fsSL "https://download.docker.com/linux/$distro/gpg" | gpg --dearmor --yes -o /etc/apt/keyrings/docker.gpg \
            || log_error "❌ Docker-GPG-Schlüssel konnte nicht geladen werden."
        chmod a+r /etc/apt/keyrings/docker.gpg

        echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/$distro $codename stable" \
            > /etc/apt/sources.list.d/docker.list

        apt-get update && apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin \
            || log_error "❌ Docker konnte nicht installiert werden."

        systemctl enable --now docker
        log_success "✅ Docker installiert"
    fi

    if [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != "root" ]]; then
        if ! id -nG "$SUDO_USER" | grep -qw docker; then
            usermod -aG docker "$SUDO_USER"
            log_warning "🔄 Benutzer $SUDO_USER zur Docker-Gruppe hinzugefügt (wirkt nach neuem Login)."
        fi
    fi
}

# =============================================
# ALTE INSTALLATION AUFRÄUMEN
# =============================================
migrate_old_layout() {
    # Frühere Skriptversion legte alles in eine einzige docker-compose.yml
    local stamp
    stamp=$(date +%Y%m%d-%H%M%S)
    for f in "$CONFIG_DIR/docker-compose.yml" "$CONFIG_DIR/.env"; do
        if [[ -f "$f" ]]; then
            mv "$f" "$f.old-$stamp"
            log_warning "⚠️  Alte Datei verschoben: $f -> $f.old-$stamp"
        fi
    done
}

# =============================================
# IMMICH EINRICHTEN (EIGENES COMPOSE-PROJEKT)
# =============================================
setup_immich() {
    log_header "IMMICH EINRICHTEN"

    mkdir -p "$IMMICH_DIR" || log_error "❌ Verzeichnis $IMMICH_DIR konnte nicht erstellt werden."

    if [[ -f "$IMMICH_DIR/docker-compose.yml" && -f "$IMMICH_DIR/.env" ]]; then
        log_info "ℹ️  Immich-Dateien existieren bereits – werden nicht überschrieben."
    else
        log_info "📥 Lade Immich-Dateien herunter..."
        curl -fsSL -o "$IMMICH_DIR/docker-compose.yml" \
            "https://github.com/immich-app/immich/releases/latest/download/docker-compose.yml" \
            || log_error "❌ Immich docker-compose.yml konnte nicht heruntergeladen werden."
        curl -fsSL -o "$IMMICH_DIR/.env" \
            "https://github.com/immich-app/immich/releases/latest/download/example.env" \
            || log_error "❌ Immich .env konnte nicht heruntergeladen werden."

        sed -i "s|^DB_PASSWORD=.*|DB_PASSWORD=$IMMICH_DB_PASSWORD|" "$IMMICH_DIR/.env"
        if grep -q '^#\?\s*TZ=' "$IMMICH_DIR/.env"; then
            sed -i 's|^#\?\s*TZ=.*|TZ=Europe/Berlin|' "$IMMICH_DIR/.env"
        else
            echo "TZ=Europe/Berlin" >> "$IMMICH_DIR/.env"
        fi
        chmod 600 "$IMMICH_DIR/.env"
    fi

    # Port prüfen (Immich nutzt standardmäßig 2283)
    if ! grep -q "$PORT_IMMICH:" "$IMMICH_DIR/docker-compose.yml"; then
        log_warning "⚠️  Port $PORT_IMMICH nicht in der Immich-Compose gefunden – bitte Port prüfen."
    fi

    log_success "✅ Immich eingerichtet ($IMMICH_DIR)"
}

# =============================================
# ÜBRIGE DIENSTE (EIGENES COMPOSE-PROJEKT)
# =============================================
write_stack_files() {
    log_header "DIENSTE KONFIGURIEREN"

    local puid=1000 pgid=1000
    if [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != "root" ]]; then
        puid=$(id -u "$SUDO_USER"); pgid=$(id -g "$SUDO_USER")
    fi

    mkdir -p "$STACK_DIR" \
        "$CONFIG_DIR"/portainer/data \
        "$CONFIG_DIR"/paperless/{data,media,export,consume,db,redis} \
        "$CONFIG_DIR"/vaultwarden/data \
        "$CONFIG_DIR"/heimdall/config \
        "$CONFIG_DIR"/caddy/{data,config} \
        || log_error "❌ Verzeichnisse konnten nicht erstellt werden."
    chown "$puid:$pgid" "$CONFIG_DIR"/paperless/{data,media,export,consume}

    # Portainer liest das Admin-Passwort aus einer Datei (nur bei Erstinitialisierung)
    umask 077
    printf '%s' "$PORTAINER_PASSWORD" > "$CONFIG_DIR/portainer/admin_password"

    # Secrets kommen in die .env, die Compose-Datei selbst enthält keine Passwörter
    cat > "$STACK_DIR/.env" << EOF
HOST_IP=$HOST_IP
CONFIG_DIR=$CONFIG_DIR
PUID=$puid
PGID=$pgid
TZ=Europe/Berlin
PAPERLESS_ADMIN_PASSWORD=$PAPERLESS_ADMIN_PASSWORD
PAPERLESS_DB_PASSWORD=$PAPERLESS_DB_PASSWORD
PAPERLESS_SECRET_KEY=$PAPERLESS_SECRET_KEY
REDIS_PASSWORD=$REDIS_PASSWORD
VAULTWARDEN_ADMIN_TOKEN=$VAULTWARDEN_ADMIN_TOKEN
EOF
    umask 022
    chmod 600 "$STACK_DIR/.env"

    # Caddy als HTTPS-Proxy für Vaultwarden (Web-Tresor/Apps brauchen HTTPS).
    # 'tls internal' = selbstsigniertes Zertifikat einer lokalen Caddy-CA.
    cat > "$CONFIG_DIR/caddy/Caddyfile" << 'EOF'
{
	auto_https disable_redirects
	default_sni {$HOST_IP}
	skip_install_trust
}

https://{$HOST_IP}:8443 {
	tls internal
	reverse_proxy vaultwarden:80
}
EOF

    cat > "$STACK_DIR/docker-compose.yml" << 'EOF'
name: docker_services

services:
  portainer:
    image: portainer/portainer-ce:latest
    container_name: portainer
    restart: unless-stopped
    command: --admin-password-file /run/portainer_admin_password
    security_opt:
      - no-new-privileges:true
    volumes:
      - /etc/localtime:/etc/localtime:ro
      - /var/run/docker.sock:/var/run/docker.sock
      - ${CONFIG_DIR}/portainer/data:/data
      - ${CONFIG_DIR}/portainer/admin_password:/run/portainer_admin_password:ro
    ports:
      - "9443:9443"

  paperless:
    image: ghcr.io/paperless-ngx/paperless-ngx:latest
    container_name: paperless
    restart: unless-stopped
    depends_on:
      - paperless-db
      - paperless-redis
    volumes:
      - ${CONFIG_DIR}/paperless/data:/usr/src/paperless/data
      - ${CONFIG_DIR}/paperless/media:/usr/src/paperless/media
      - ${CONFIG_DIR}/paperless/export:/usr/src/paperless/export
      - ${CONFIG_DIR}/paperless/consume:/usr/src/paperless/consume
    environment:
      USERMAP_UID: ${PUID}
      USERMAP_GID: ${PGID}
      PAPERLESS_URL: http://${HOST_IP}:8000
      PAPERLESS_SECRET_KEY: ${PAPERLESS_SECRET_KEY}
      PAPERLESS_REDIS: redis://:${REDIS_PASSWORD}@paperless-redis:6379
      PAPERLESS_DBHOST: paperless-db
      PAPERLESS_DBNAME: paperless
      PAPERLESS_DBUSER: paperless
      PAPERLESS_DBPASS: ${PAPERLESS_DB_PASSWORD}
      PAPERLESS_ADMIN_USER: admin
      PAPERLESS_ADMIN_PASSWORD: ${PAPERLESS_ADMIN_PASSWORD}
      PAPERLESS_TIME_ZONE: ${TZ}
      PAPERLESS_OCR_LANGUAGE: deu+eng
    ports:
      - "8000:8000"

  paperless-db:
    image: postgres:16
    container_name: paperless-db
    restart: unless-stopped
    volumes:
      - ${CONFIG_DIR}/paperless/db:/var/lib/postgresql/data
    environment:
      POSTGRES_DB: paperless
      POSTGRES_USER: paperless
      POSTGRES_PASSWORD: ${PAPERLESS_DB_PASSWORD}

  paperless-redis:
    image: redis:7
    container_name: paperless-redis
    restart: unless-stopped
    command: ["redis-server", "--requirepass", "${REDIS_PASSWORD}"]
    volumes:
      - ${CONFIG_DIR}/paperless/redis:/data

  vaultwarden:
    image: vaultwarden/server:latest
    container_name: vaultwarden
    restart: unless-stopped
    volumes:
      - ${CONFIG_DIR}/vaultwarden/data:/data
    environment:
      DOMAIN: https://${HOST_IP}:8443
      SIGNUPS_ALLOWED: "false"
      INVITATIONS_ALLOWED: "true"
      ADMIN_TOKEN: ${VAULTWARDEN_ADMIN_TOKEN}
    # kein Port nach außen – Zugriff nur über Caddy (HTTPS)

  caddy:
    image: caddy:2
    container_name: vaultwarden-proxy
    restart: unless-stopped
    depends_on:
      - vaultwarden
    environment:
      HOST_IP: ${HOST_IP}
    volumes:
      - ${CONFIG_DIR}/caddy/Caddyfile:/etc/caddy/Caddyfile:ro
      - ${CONFIG_DIR}/caddy/data:/data
      - ${CONFIG_DIR}/caddy/config:/config
    ports:
      - "8443:8443"

  heimdall:
    image: lscr.io/linuxserver/heimdall:latest
    container_name: heimdall
    restart: unless-stopped
    environment:
      PUID: ${PUID}
      PGID: ${PGID}
      TZ: ${TZ}
    volumes:
      - ${CONFIG_DIR}/heimdall/config:/config
    ports:
      - "8081:80"
EOF

    docker compose --project-directory "$STACK_DIR" -f "$STACK_DIR/docker-compose.yml" config -q \
        || log_error "❌ Die erzeugte docker-compose.yml ist ungültig."

    log_success "✅ Dienste konfiguriert ($STACK_DIR)"
}

# =============================================
# COMPOSE-HILFSFUNKTIONEN
# =============================================
compose() {
    local dir="$1"; shift
    docker compose --project-directory "$dir" -f "$dir/docker-compose.yml" "$@"
}

pull_and_up() {
    local dir="$1" name="$2"
    log_info "📥 $name: Lade Images herunter (kann einige Minuten dauern)..."
    timeout 1800 compose "$dir" pull || log_error "❌ $name: Images konnten nicht geladen werden."
    log_info "🚀 $name: Starte Container..."
    compose "$dir" up -d --remove-orphans || log_error "❌ $name: Container konnten nicht gestartet werden. Siehe $LOG_FILE"
}

# Wartet, bis alle Dienste eines Projekts laufen (max. 3 Minuten)
wait_for_running() {
    local dir="$1" name="$2" total running _
    total=$(compose "$dir" config --services | wc -l)
    for _ in $(seq 1 36); do
        running=$(compose "$dir" ps --services --status running | wc -l)
        if [[ "$running" -eq "$total" ]]; then
            log_success "✅ $name: alle $total Container laufen"
            return 0
        fi
        sleep 5
    done
    log_warning "⚠️  $name: nur $running von $total Containern laufen:"
    compose "$dir" ps
    return 1
}

start_services() {
    log_header "DIENSTE STARTEN"

    pull_and_up "$IMMICH_DIR" "Immich"
    pull_and_up "$STACK_DIR" "Stack"

    local ok=0
    wait_for_running "$IMMICH_DIR" "Immich" || ok=1
    wait_for_running "$STACK_DIR" "Stack" || ok=1
    [[ $ok -eq 0 ]] || log_error "❌ Nicht alle Dienste laufen. Logs: docker compose -f <dir>/docker-compose.yml logs"
}

# =============================================
# UPDATE
# =============================================
update_services() {
    log_header "DIENSTE AKTUALISIEREN"

    [[ -f "$SECRETS_FILE" && -f "$IMMICH_DIR/docker-compose.yml" ]] \
        || log_error "❌ Keine bestehende Installation gefunden. Bitte zuerst ohne --update ausführen."

    log_info "🔄 Aktualisiere Docker-Pakete..."
    apt-get update && apt-get install -y --only-upgrade docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin \
        || log_warning "⚠️  Docker-Pakete konnten nicht aktualisiert werden."

    log_warning "ℹ️  Vor Immich-Updates die Release-Notes lesen: https://github.com/immich-app/immich/releases"

    write_stack_files
    start_services
}

# =============================================
# ZUGRIFFSDATEN ANZEIGEN
# =============================================
# Passwörter nur aufs Terminal (FD 3), nicht ins Log
show_access_info() {
    local B="$BOLD" N="$NC"
    {
        echo -e "\n${GREEN}${B}===============================================================================${N}"
        echo -e "${GREEN}${B}=== ZUGRIFFSDATEN FÜR DEINEN DOCKER-STACK ===${N}"
        echo -e "${GREEN}${B}===============================================================================${N}"

        echo -e "\n${CYAN}🌐 Web-Interfaces:${N}"
        echo -e "  📁 Portainer       ${B}https://$HOST_IP:$PORT_PORTAINER${N}   (Benutzer: admin)"
        echo -e "  📁 Immich          ${B}http://$HOST_IP:$PORT_IMMICH${N}    (Admin beim ersten Aufruf anlegen)"
        echo -e "  📁 Paperless       ${B}http://$HOST_IP:$PORT_PAPERLESS${N}    (Benutzer: admin)"
        echo -e "  📁 Vaultwarden     ${B}https://$HOST_IP:$PORT_VAULTWARDEN${N}   (Admin-Panel: /admin)"
        echo -e "  📁 Heimdall        ${B}http://$HOST_IP:$PORT_HEIMDALL${N}"

        echo -e "\n${CYAN}🔐 WICHTIGE PASSWÖRTER:${N}"
        echo -e "  🔑 Portainer admin:          ${B}$PORTAINER_PASSWORD${N}"
        echo -e "  🔑 Paperless admin:          ${B}$PAPERLESS_ADMIN_PASSWORD${N}"
        echo -e "  🔑 Vaultwarden Admin-Token:  ${B}$VAULTWARDEN_ADMIN_TOKEN${N}"

        echo -e "\n${CYAN}📂 Verzeichnisse:${N}"
        echo -e "  📁 Konfiguration:  ${B}$CONFIG_DIR${N}"
        echo -e "  📁 Passwörter:     ${B}$SECRETS_FILE${N}  (anzeigen: sudo cat $SECRETS_FILE)"
        echo -e "  📁 Log:            ${B}$LOG_FILE${N}"

        echo -e "\n${YELLOW}${B}⚠️  Hinweise:${N}"
        echo -e "  • Vaultwarden nutzt ein selbstsigniertes Zertifikat (Browser-Warnung ist normal)."
        echo -e "    Für die Bitwarden-Apps die Caddy-CA importieren:"
        echo -e "    $CONFIG_DIR/caddy/data/caddy/pki/authorities/local/root.crt"
        echo -e "  • Registrierung ist aus – neue Nutzer im Vaultwarden-Admin-Panel einladen."
        echo -e "  • Portainer: Passwort gilt nur bei der Ersteinrichtung."
        echo -e "\n${GREEN}${B}✅ Fertig!${N}\n"
    } >&3
}

# =============================================
# HAUPTPROGRAMM
# =============================================
main() {
    parse_args "$@"
    check_root
    setup_logging
    check_system

    if [[ "$MODE" == "update" ]]; then
        [[ -n "$HOST_IP" ]] && local cli_ip="$HOST_IP"
        # shellcheck source=/dev/null
        source "$SECRETS_FILE" 2>/dev/null || log_error "❌ $SECRETS_FILE nicht gefunden. Bitte zuerst installieren."
        [[ -n "${cli_ip:-}" ]] && HOST_IP="$cli_ip"
        get_host_ip
        load_or_generate_secrets
        update_services
    else
        get_host_ip
        load_or_generate_secrets
        install_docker_apt
        migrate_old_layout
        setup_immich
        write_stack_files
        start_services
    fi

    show_access_info
}

main "$@"
