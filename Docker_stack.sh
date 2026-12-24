#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 areadox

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
#   sudo ./Docker_stack.sh --web      Einrichtung im Browser (Web-Installer)
#   sudo ./Docker_stack.sh --setup    Einstellungen im Terminal neu abfragen
#   sudo ./Docker_stack.sh --check    Nur anzeigen, was geändert würde
#   sudo ./Docker_stack.sh --lang en  English (zuerst angeben, z. B. --lang en --web)
#   sudo ./Docker_stack.sh -h         Hilfe
#
# Beim ersten Start werden die Einstellungen abgefragt und in
# ansible/inventory/local.yml gespeichert (dort auch später änderbar).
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

# --- Sprache ------------------------------------------------------------------
# --lang de|en gilt vor allem anderen, sonst entscheidet die Systemsprache
# (deutsches System = Deutsch, sonst Englisch).
system_lang() { case "${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}" in de*|DE*) echo de ;; *) echo en ;; esac; }
# Bei einer vorhandenen Einrichtung gilt stack_language aus dem Inventory (fehlt der Eintrag: Deutsch).
STACK_LANG=""
if [[ "${1:-}" == "--lang" ]]; then
    [[ "${2:-}" == de || "${2:-}" == en ]] || log_error "--lang: de | en"
    STACK_LANG="$2"
    LANG_CHOSEN=true
    shift 2
elif [[ -r "$INVENTORY" ]]; then
    STACK_LANG=$(sed -n "s/^[[:space:]]*stack_language:[[:space:]]*[\"']\?\(de\|en\)[\"']\?.*/\1/p" "$INVENTORY" | head -1)
    STACK_LANG=${STACK_LANG:-de}
else
    STACK_LANG=$(system_lang)
fi
# t "deutsch" "english" -> Text in der gewählten Sprache
t() { if [[ "$STACK_LANG" == en ]]; then printf '%s' "$2"; else printf '%s' "$1"; fi; }

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    if [[ "$STACK_LANG" == en ]]; then
        cat <<'EOF'
DOCKER STACK – INSTALLATION ON THIS SERVER
Sets up Portainer, Immich, Paperless-ngx, Vaultwarden and Heimdall – including fixed
versions, a daily backup (restic) and optional internal HTTPS with a company domain.

  sudo ./Docker_stack.sh            install or update
  sudo ./Docker_stack.sh --web      setup in the browser (web installer)
  sudo ./Docker_stack.sh --setup    ask for the settings in the terminal again
  sudo ./Docker_stack.sh --check    only show what would be changed
  sudo ./Docker_stack.sh --lang de  Deutsch (put it first, e.g. --lang de --web)
  sudo ./Docker_stack.sh -h         help

The settings are asked for on the first start and saved in
ansible/inventory/local.yml (they can be changed there later).
For several servers: see README.en.md.
EOF
    else
        sed -n '5,25p' "$0" | sed 's/^# \{0,1\}//'
    fi
    exit 0
fi

[[ $EUID -eq 0 ]] || log_error "$(t "Bitte mit sudo ausführen." "Please run with sudo.")"
[[ -f "$ANSIBLE_DIR/site.yml" ]] || log_error "$(t "Ordner ansible/ fehlt – bitte das ganze Repository auschecken." "Folder ansible/ is missing – please check out the whole repository.")"

# --- Einstellungen abfragen --------------------------------------------------
# Wert für YAML in einfache Anführungszeichen setzen
yq() { local v=${1//\'/\'\'}; printf "'%s'" "$v"; }

# Zufälliges Passwort (nur Buchstaben/Ziffern)
random_pw() { LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom 2>/dev/null | head -c "${1:-32}" || true; }

# ask VAR "Frage" "Vorgabe"
ask() {
    local answer
    read -r -p "$(echo -e "${BLUE}?${NC} $2${3:+ [$3]}: ")" answer
    printf -v "$1" '%s' "${answer:-${3:-}}"
}

# ask_secret VAR "Frage"  (Eingabe unsichtbar, darf nicht leer sein)
ask_secret() {
    local answer=""
    while [[ -z "$answer" ]]; do
        read -r -s -p "$(echo -e "${BLUE}?${NC} $2: ")" answer
        echo
    done
    printf -v "$1" '%s' "$answer"
}

# ask_yn "Frage" j|n  -> Rückgabe 0 = ja
ask_yn() {
    local answer hint
    hint=$(t "[J/n]" "[Y/n]")
    [[ "$2" == "n" ]] && hint=$(t "[j/N]" "[y/N]")
    read -r -p "$(echo -e "${BLUE}?${NC} $1 $hint: ")" answer
    answer=${answer:-$2}
    [[ "${answer,,}" == j* || "${answer,,}" == y* ]]
}

run_setup() {
    echo
    echo -e "${GREEN}$(t "=== EINRICHTUNG ===" "=== SETUP ===")${NC}"
    echo "$(t "Enter übernimmt jeweils den Vorschlag in [eckigen Klammern]." "Enter accepts the suggestion in [square brackets].")"
    echo

    local detected_ip host_ip
    detected_ip=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}' || true)
    [[ -z "$detected_ip" ]] && detected_ip=$(hostname -I 2>/dev/null | awk '{print $1}' || true)
    echo "$(t "Diese IP muss fest bleiben (Adressen, Zertifikate, DNS und Login hängen daran)." "This IP must stay fixed (addresses, certificates, DNS and login depend on it).")"
    echo "$(t "Bitte im Router für diesen Server reservieren (\"DHCP-Reservierung\", Fritzbox: \"immer die gleiche IPv4-Adresse zuweisen\")." "Please reserve it for this server in your router (\"DHCP reservation\", Fritzbox: \"always assign the same IPv4 address\").")"
    ask host_ip "$(t "IP-Adresse dieses Servers im Netzwerk" "IP address of this server in the network")" "$detected_ip"
    [[ "$host_ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || log_error "$(t "Ungültige IP: $host_ip" "Invalid IP: $host_ip")"
    if ip -4 -o addr show 2>/dev/null | grep " $host_ip/" | grep -q dynamic; then
        log_warning "$(t "Die IP $host_ip kommt per DHCP vom Router – ohne Reservierung kann sie sich ändern!" "The IP $host_ip comes from the router via DHCP – without a reservation it can change!")"
    fi

    # --- Dienste ---
    local svc enable_lines=""
    echo
    if ! ask_yn "$(t "Alle Dienste installieren (Portainer, Immich, Paperless, Vaultwarden, Heimdall)?" "Install all services (Portainer, Immich, Paperless, Vaultwarden, Heimdall)?")" j; then
        for svc in portainer immich paperless vaultwarden heimdall; do
            if ! ask_yn "$(t "  ${svc^} installieren?" "  Install ${svc^}?")" j; then
                enable_lines+="          stack_enable_${svc}: false"$'\n'
            fi
        done
    fi

    # --- Betrieb & Sicherheit ---
    local vpn_host=""
    echo
    echo "$(t "Betrieb & Sicherheit:" "Operation & security:")"
    ask_yn "$(t "  Uptime Kuma (Überwachung, meldet Ausfälle)?" "  Uptime Kuma (monitoring, reports outages)?")" j || enable_lines+="          stack_enable_uptime_kuma: false"$'\n'
    ask_yn "$(t "  Diun (meldet neue Versionen per E-Mail)?" "  Diun (reports new versions by email)?")" j || enable_lines+="          stack_enable_diun: false"$'\n'
    ask_yn "$(t "  Automatische Sicherheitsupdates des Betriebssystems?" "  Automatic security updates of the operating system?")" j || enable_lines+="          stack_enable_auto_updates: false"$'\n'
    if ask_yn "$(t "  VPN (WireGuard) für Zugriff von unterwegs? Braucht Portfreigabe am Router." "  VPN (WireGuard) for access on the go? Needs a port forwarding in the router.")" n; then
        enable_lines+="          stack_enable_wg_easy: true"$'\n'
        while [[ -z "$vpn_host" ]]; do
            echo "$(t "    Ohne feste öffentliche IP einen DynDNS-Namen nehmen (z.B. MyFRITZ!, deSEC)." "    Without a fixed public IP, use a DynDNS name (e.g. MyFRITZ!, deSEC).")"
            echo "$(t "    Hinter DS-Lite/CGNAT (keine eigene öffentliche IPv4) funktioniert das VPN nicht." "    The VPN does not work behind DS-Lite/CGNAT (no public IPv4 of your own).")"
            ask vpn_host "$(t "    Öffentliche Adresse des Servers (DynDNS-Name oder feste IP)" "    Public address of the server (DynDNS name or fixed IP)")" ""
        done
        enable_lines+="          stack_vpn_host: $(yq "$vpn_host")"$'\n'
    fi
    if ask_yn "$(t "  AdGuard Home (interner DNS-Server mit Werbefilter)?" "  AdGuard Home (internal DNS server with ad filter)?")" n; then
        enable_lines+="          stack_enable_adguard: true"$'\n'
    elif ask_yn "$(t "  Pi-hole (DNS-Server mit Werbefilter, Alternative zu AdGuard)?" "  Pi-hole (DNS server with ad filter, alternative to AdGuard)?")" n; then
        enable_lines+="          stack_enable_pihole: true"$'\n'
    fi

    # --- Domain / HTTPS ---
    local domain="" provider="internal" email="" cred_lines="" key value ddns=false proxy_lines=""
    echo
    echo "$(t "Interne Domain für HTTPS, z.B. intern.firma.de (Dienste dann unter" "Internal domain for HTTPS, e.g. internal.company.com (services are then at")"
    echo "$(t "https://vault.intern.firma.de usw.). Leer lassen = Zugriff über IP und Ports." "https://vault.internal.company.com etc.). Leave empty = access via IP and ports.")"
    ask domain "Domain" ""
    if [[ -n "$domain" ]]; then
        echo
        echo "$(t "Woher soll das Zertifikat kommen?" "Where should the certificate come from?")"
        echo "  1) Cloudflare   2) Hetzner   3) IONOS   4) netcup   5) deSEC"
        echo "$(t "  6) eigene CA (kein DNS-API nötig, Root-Zertifikat muss auf alle Geräte)" "  6) own CA (no DNS API needed, root certificate must be installed on all devices)")"
        local choice
        ask choice "$(t "Auswahl" "Choice")" "1"
        local -a keys=()
        case "$choice" in
            1) provider=cloudflare; keys=(CF_API_TOKEN) ;;
            2) provider=hetzner;    keys=(HETZNER_API_TOKEN) ;;
            3) provider=ionos;      keys=(IONOS_API_TOKEN) ;;
            4) provider=netcup;     keys=(NETCUP_CUSTOMER_NUMBER NETCUP_API_KEY NETCUP_API_PASSWORD) ;;
            5) provider=desec;      keys=(DESEC_TOKEN) ;;
            6) provider=internal ;;
            *) log_error "$(t "Ungültige Auswahl: $choice" "Invalid choice: $choice")" ;;
        esac
        if [[ ${#keys[@]} -gt 0 ]]; then
            echo "$(t "Zugangsdaten für $provider (Eingabe wird nicht angezeigt):" "Credentials for $provider (input is not shown):")"
            cred_lines="          stack_dns_credentials:"$'\n'
            for key in "${keys[@]}"; do
                ask_secret value "  $key"
                cred_lines+="            $key: $(yq "$value")"$'\n'
            done
            ask email "$(t "E-Mail für Let's Encrypt (optional)" "Email for Let's Encrypt (optional)")" ""
            echo
            if ask_yn "$(t "DNS-Eintrag *.$domain automatisch anlegen und bei IP-Wechsel anpassen (gleiches API-Token)?" "Create the DNS record *.$domain automatically and update it when the IP changes (same API token)?")" j; then
                ddns=true
            fi
        fi
        echo
        if [[ "$ddns" == true ]]; then
            log_info "$(t "Der DNS-Eintrag *.$domain wird automatisch auf die aktuelle Server-IP gesetzt." "The DNS record *.$domain is set to the current server IP automatically.")"
        else
            log_warning "$(t "Denk an den DNS-Eintrag:  *.$domain  ->  $host_ip" "Remember the DNS record:  *.$domain  ->  $host_ip")"
        fi
    else
        echo
        if ask_yn "$(t "Stellt ein anderer Server (z.B. das Werkzeug interne-https) das HTTPS bereit?" "Does another server (e.g. the tool intra_https) provide HTTPS?")" n; then
            local proxy_domain="" proxy_ip=""
            while [[ -z "$proxy_domain" ]]; do
                ask proxy_domain "$(t "  Domain des anderen Servers (z.B. intranet.firma.de)" "  Domain of the other server (e.g. intranet.company.com)")" ""
            done
            ask proxy_ip "$(t "  IP des anderen Servers (optional, für AdGuard/Pi-hole)" "  IP of the other server (optional, for AdGuard/Pi-hole)")" ""
            proxy_lines="          stack_proxy_domain: $(yq "$proxy_domain")"$'\n'
            [[ -n "$proxy_ip" ]] && proxy_lines+="          stack_proxy_ip: $(yq "$proxy_ip")"$'\n'
            log_info "$(t "Danach in Interne HTTPS (github.com/areadox/intra_https) unter Dienste '+ Hinzufügen -> Aus Docker-Stack übernehmen' mit $host_ip:8082 nutzen." "Afterwards, in Internal HTTPS (github.com/areadox/intra_https), use '+ Add -> Import from Docker stack' under Services with $host_ip:8082.")"
        fi
    fi

    # --- Zentrales Login ---
    local sso_lines="" sso_mail
    if [[ -n "$domain" && "$provider" != "internal" ]]; then
        echo
        if ask_yn "$(t "Zentrales Login einrichten (ein Firmenkonto mit Zwei-Faktor für alle Dienste)?" "Set up the central login (one company account with two-factor for all services)?")" n; then
            sso_lines+="          stack_enable_sso: true"$'\n'
            ask sso_mail "$(t "  E-Mail-Adresse des ersten Admin-Kontos (it-admin)" "  Email address of the first admin account (it-admin)")" "it-admin@$domain"
            sso_lines+="          stack_sso_admin_email: $(yq "$sso_mail")"$'\n'
        fi
    fi

    # --- Hilfeseite ---
    local help_lines="" company contact
    echo
    if ask_yn "$(t "Hilfeseite für die Mitarbeitenden einrichten (mit Kacheln in Heimdall)?" "Set up the help page for employees (with tiles in Heimdall)?")" j; then
        ask company "$(t "  Firmenname (optional)" "  Company name (optional)")" ""
        ask contact "$(t "  Ansprechpartner bei Problemen, z.B. 'Max Muster, Tel. 0123/456' (optional)" "  Contact for problems, e.g. 'Jane Doe, phone 0123/456' (optional)")" ""
        [[ -n "$company" ]] && help_lines+="          stack_company_name: $(yq "$company")"$'\n'
        [[ -n "$contact" ]] && help_lines+="          stack_help_contact: $(yq "$contact")"$'\n'
    else
        help_lines+="          stack_enable_help: false"$'\n'
    fi

    # --- E-Mail-Versand ---
    local smtp_lines="" smtp_host smtp_port smtp_sec smtp_user smtp_pw="" smtp_from notify sec_choice
    echo
    if ask_yn "$(t "E-Mail-Versand einrichten (Update-Meldungen, Einladungen in Vaultwarden)?" "Set up sending email (update messages, invitations in Vaultwarden)?")" n; then
        ask smtp_host "$(t "  SMTP-Server" "  SMTP server")" ""
        echo "$(t "  Verschlüsselung: 1) STARTTLS (Port 587)   2) SSL/TLS (Port 465)   3) keine" "  Encryption: 1) STARTTLS (port 587)   2) SSL/TLS (port 465)   3) none")"
        ask sec_choice "$(t "  Auswahl" "  Choice")" "1"
        case "$sec_choice" in
            2) smtp_sec=force_tls; smtp_port=465 ;;
            3) smtp_sec=off; smtp_port=25 ;;
            *) smtp_sec=starttls; smtp_port=587 ;;
        esac
        ask smtp_port "  Port" "$smtp_port"
        ask smtp_user "$(t "  Benutzername" "  Username")" ""
        [[ -n "$smtp_user" ]] && ask_secret smtp_pw "$(t "  Passwort" "  Password")"
        ask smtp_from "$(t "  Absender-Adresse (z.B. server@firma.de)" "  Sender address (e.g. server@company.com)")" "$smtp_user"
        ask notify "$(t "  Empfänger für Meldungen (z.B. it@firma.de)" "  Recipient for messages (e.g. it@company.com)")" ""
        smtp_lines+="          stack_smtp_host: $(yq "$smtp_host")"$'\n'
        smtp_lines+="          stack_smtp_port: $smtp_port"$'\n'
        smtp_lines+="          stack_smtp_security: $smtp_sec"$'\n'
        [[ -n "$smtp_user" ]] && smtp_lines+="          stack_smtp_username: $(yq "$smtp_user")"$'\n'
        [[ -n "$smtp_pw" ]] && smtp_lines+="          stack_smtp_password: $(yq "$smtp_pw")"$'\n'
        smtp_lines+="          stack_smtp_from: $(yq "$smtp_from")"$'\n'
        [[ -n "$notify" ]] && smtp_lines+="          stack_notify_email: $(yq "$notify")"$'\n'
    fi

    # --- Backup ---
    local backup=true repo="" bpw=""
    echo
    if ask_yn "$(t "Tägliches Backup einrichten?" "Set up a daily backup?")" j; then
        echo "$(t "Ziel: Ordner (z.B. externe Platte /mnt/backup/restic), sftp:benutzer@nas:/pfad," "Destination: folder (e.g. external drive /mnt/backup/restic), sftp:user@nas:/path,")"
        echo "$(t "s3:... oder rest:... – im echten Betrieb NICHT auf derselben Platte!" "s3:... or rest:... – in production NOT on the same drive!")"
        ask repo "$(t "Backup-Ziel" "Backup destination")" "/var/backups/restic"
        echo
        local existing_bpw=""
        if [[ -f "$INVENTORY" ]]; then
            existing_bpw=$(sed -n 's/^[[:space:]]*stack_backup_password:[[:space:]]*//p' "$INVENTORY" | sed 's/[[:space:]]\+#.*$//' | head -1)
            existing_bpw=${existing_bpw#\'}; existing_bpw=${existing_bpw%\'}; existing_bpw=${existing_bpw//\'\'/\'}
            existing_bpw=${existing_bpw#\"}; existing_bpw=${existing_bpw%\"}
        fi
        if [[ ${#existing_bpw} -ge 12 ]]; then
            bpw="$existing_bpw"
            log_info "$(t "Vorhandenes Backup-Passwort wird beibehalten (das Backup ist damit verschlüsselt)." "The existing backup password is kept (the backup is encrypted with it).")"
        elif ask_yn "$(t "Backup-Passwort automatisch erzeugen?" "Generate the backup password automatically?")" j; then
            bpw=$(random_pw 32)
        else
            while [[ ${#bpw} -lt 12 ]]; do
                ask_secret bpw "$(t "Backup-Passwort (mind. 12 Zeichen)" "Backup password (at least 12 characters)")"
            done
        fi
    else
        backup=false
    fi

    # --- Datei schreiben ---
    mkdir -p "$(dirname "$INVENTORY")"
    umask 077
    {
        echo "---"
        echo "# $(t "Erzeugt von Docker_stack.sh am" "Created by Docker_stack.sh on") $(date '+%F %T')."
        echo "$(t "# Kann von Hand geändert werden; alle Optionen: ansible/roles/docker_stack/defaults/main.yml" "# Can be edited by hand; all options: ansible/roles/docker_stack/defaults/main.yml")"
        echo "all:"
        echo "  children:"
        echo "    docker_stack:"
        echo "      hosts:"
        echo "        localhost:"
        echo "          ansible_connection: local"
        echo "          ansible_python_interpreter: /usr/bin/python3"
        echo "          stack_language: $STACK_LANG"
        echo "          stack_host_ip: $(yq "$host_ip")"
        [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != root ]] && echo "          stack_docker_users: [$(yq "$SUDO_USER")]"
        printf '%s' "$enable_lines"
        printf '%s' "$proxy_lines"
        printf '%s' "$smtp_lines"
        printf '%s' "$sso_lines"
        printf '%s' "$help_lines"
        if [[ -n "$domain" ]]; then
            echo "          stack_domain: $(yq "$domain")"
            echo "          stack_dns_provider: $provider"
            printf '%s' "$cred_lines"
            [[ -n "$email" ]] && echo "          stack_acme_email: $(yq "$email")"
            [[ "$ddns" == true ]] && echo "          stack_dns_auto_update: true"
        fi
        echo "          stack_backup_enabled: $backup"
        if [[ "$backup" == true ]]; then
            echo "          stack_backup_repository: $(yq "$repo")"
            echo "          stack_backup_password: $(yq "$bpw")"
        fi
    } > "$INVENTORY"
    umask 022
    chmod 600 "$INVENTORY"

    echo
    log_success "$(t "Einstellungen gespeichert: $INVENTORY" "Settings saved: $INVENTORY")"
    if [[ "$backup" == true && "$bpw" != "${existing_bpw:-}" ]]; then
        echo
        echo -e "${YELLOW}=====================================================================${NC}"
        echo -e "${YELLOW} $(t "BACKUP-PASSWORT – JETZT NOTIEREN und außerhalb des Servers aufbewahren" "BACKUP PASSWORD – WRITE IT DOWN NOW and keep it outside the server")${NC}"
        echo -e "${YELLOW} $(t "(ohne dieses Passwort ist keine Wiederherstellung möglich)" "(without this password no restore is possible)")${NC}"
        echo -e "${YELLOW}=====================================================================${NC}"
        echo
        echo "    $bpw"
        echo
        read -r -p "$(t "Notiert? Weiter mit Enter ... " "Written down? Press Enter to continue ... ")" _
    fi
    echo
}

web_mode=false
web_port=8888
if [[ "${1:-}" == "--web" ]]; then
    web_mode=true
    shift
    if [[ "${1:-}" == "--port" ]]; then
        [[ "${2:-}" =~ ^[0-9]+$ ]] || log_error "$(t "--port braucht eine Zahl" "--port needs a number")"
        web_port="$2"
        shift 2
    fi
fi

needs_setup=false
if [[ "$web_mode" == true ]]; then
    : # Einstellungen kommen aus dem Browser
elif [[ "${1:-}" == "--setup" ]]; then
    shift
    needs_setup=true
elif [[ ! -f "$INVENTORY" ]] || cmp -s "$INVENTORY" "$ANSIBLE_DIR/examples/local.yml"; then
    # fehlt oder ist noch die unveränderte Vorlage
    needs_setup=true
fi

if [[ "$needs_setup" == true ]]; then
    if [[ ! -t 0 ]]; then
        log_error "$(t "Keine Eingabe möglich (kein Terminal). Einstellungen bitte in $INVENTORY eintragen (Vorlage: ansible/examples/local.yml)." "No input possible (no terminal). Please enter the settings in $INVENTORY (template: ansible/examples/local.yml).")"
    fi
    if [[ -f "$INVENTORY" ]] && ! cmp -s "$INVENTORY" "$ANSIBLE_DIR/examples/local.yml"; then
        ask_yn "$(t "Vorhandene Einstellungen in $INVENTORY überschreiben?" "Overwrite the existing settings in $INVENTORY?")" n || exit 0
    fi
    run_setup
    ask_yn "$(t "Jetzt installieren?" "Install now?")" j || { log_info "$(t "Später starten mit: sudo $0" "Start later with: sudo $0")"; exit 0; }
fi

# --- Ansible installieren (eigene venv, unabhängig von der Distribution) ------
if [[ ! -x "$VENV/bin/ansible-playbook" ]]; then
    log_info "$(t "Installiere Ansible nach $VENV ..." "Installing Ansible to $VENV ...")"
    apt-get update -qq
    apt-get install -y -qq python3 python3-venv python3-apt >/dev/null
    python3 -m venv "$VENV"
    "$VENV/bin/pip" install -q --upgrade pip
    # pip wählt automatisch die neueste mit dem System-Python kompatible Version
    "$VENV/bin/pip" install -q "ansible-core>=2.16,<2.20"
    log_success "$(t "Ansible installiert" "Ansible installed")"
fi

log_info "$(t "Installiere/aktualisiere Ansible-Collections..." "Installing/updating Ansible collections...")"
"$VENV/bin/ansible-galaxy" collection install -r "$ANSIBLE_DIR/requirements.yml" >/dev/null

# --- Web-Installer -----------------------------------------------------------
if [[ "$web_mode" == true ]]; then
    command -v openssl >/dev/null || apt-get install -y -qq openssl >/dev/null
    touch "$LOG_FILE" && chmod 600 "$LOG_FILE"
    exec "$VENV/bin/python" "$SCRIPT_DIR/installer/web_installer.py" \
        --ansible-dir "$ANSIBLE_DIR" \
        --inventory "$INVENTORY" \
        --playbook "$VENV/bin/ansible-playbook" \
        --log "$LOG_FILE" \
        --port "$web_port" \
        --lang "${LANG_CHOSEN:+$STACK_LANG}"
fi

# --- Playbook ausführen ------------------------------------------------------
log_info "$(t "Starte Playbook (Log: $LOG_FILE) ..." "Starting the playbook (log: $LOG_FILE) ...")"
touch "$LOG_FILE" && chmod 600 "$LOG_FILE"
cd "$ANSIBLE_DIR"
PYTHONWARNINGS=ignore ANSIBLE_LOG_PATH="$LOG_FILE" "$VENV/bin/ansible-playbook" -i "$INVENTORY" site.yml "$@"
