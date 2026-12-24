#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 areadox
"""
Web-Installer für den Docker-Stack.

Wird von "Docker_stack.sh --web" gestartet (mit dem Python der Ansible-venv,
damit PyYAML verfügbar ist). Stellt eine Weboberfläche per HTTPS bereit, über
die die Einstellungen eingegeben werden, schreibt ansible/inventory/local.yml,
startet das Playbook und zeigt den Fortschritt live an. Beendet sich nach der
Installation selbst (oder nach längerer Untätigkeit).

Sicherheit:
  * Zugriff nur mit dem einmaligen Token aus dem Terminal (danach Cookie)
  * HTTPS mit selbstsigniertem Zertifikat (Zugangsdaten gehen übers Netz)
  * POST-Anfragen nur von derselben Herkunft (Origin-Prüfung)
  * läuft nur während der Installation
"""

import argparse
import datetime
import hmac
import http.server
import ipaddress
import json
import os
import re
import secrets
import shutil
import socket
import ssl
import subprocess
import sys
import tempfile
import threading
import time
from http import cookies
from urllib.parse import parse_qs, urlparse

import yaml

COOKIE_NAME = "dsi_token"

# --------------------------------------------------------------------------
# Sprache (Deutsch/Englisch)
# --------------------------------------------------------------------------
HERE = os.path.dirname(os.path.abspath(__file__))
LANG = "de"                     # aktive Sprache; der Installer wird immer nur von einer Person bedient
LANG_CHOSEN = ""                # ausdrücklich gewählt (--lang oder Umschalter auf der Seite)


def tr(de, en):
    """Text in der aktiven Sprache."""
    return en if LANG == "en" else de


def load_table(name):
    """Zeilen „deutsches Stück => englisches Stück“ einlesen."""
    with open(os.path.join(HERE, name), encoding="utf-8") as f:
        return dict(line.rstrip("\n").split(" => ", 1) for line in f if " => " in line and not line.startswith("#"))


def translate_page(html):
    """Seite ins Englische übertragen: längster passender Eintrag aus en.txt, Leerzeichen = beliebiger Leerraum."""
    pairs = sorted(load_table("en.txt").items(), key=lambda kv: -len(kv[0]))
    regex = re.compile("|".join("(" + re.sub(r"(\\ )+", r"\\s+", re.escape(de)) + ")" for de, _ in pairs))
    return regex.sub(lambda m: pairs[m.lastindex - 1][1], html)


def choose_language(accept):
    """Reihenfolge: ausdrücklich gewählt, vorhandene Einrichtung, Sprache des Browsers."""
    if LANG_CHOSEN:
        return LANG_CHOSEN
    if os.path.isfile(ARGS.inventory):
        return "en" if load_hostvars().get("stack_language") == "en" else "de"
    return "de" if (accept or "de").strip().lower().startswith("de") else "en"

IDLE_TIMEOUT = 60 * 60          # Sekunden ohne Anfrage, bis der Installer sich beendet
STACK_DIR = "/opt/docker_services"

SERVICES = [
    # name, Titel, Beschreibung, Subdomain (None = keine Weboberfläche), Port ohne Domain,
    # Schema ohne Domain, Gruppe, standardmäßig aktiv
    ("portainer", "Portainer", "Verwaltung der Docker-Container", "portainer", 9443, "https", "apps", True),
    ("immich", "Immich", "Fotos und Videos (braucht viel Speicher)", "fotos", 2283, "http", "apps", True),
    ("paperless", "Paperless-ngx", "Dokumentenarchiv mit Texterkennung", "dokumente", 8000, "http", "apps", True),
    ("vaultwarden", "Vaultwarden", "Passwortmanager (Bitwarden-kompatibel)", "vault", 8443, "https", "apps", True),
    ("heimdall", "Heimdall", "Startseite mit Links", "start", 8081, "http", "apps", True),
    ("uptime_kuma", "Uptime Kuma", "Überwacht die Dienste und meldet Ausfälle", "status", 3001, "http", "ops", True),
    ("diun", "Diun", "Meldet neue Versionen der Dienste per E-Mail (installiert nichts selbst)",
     None, None, None, "ops", True),
    ("auto_updates", "Automatische Sicherheitsupdates", "Sicherheitsupdates des Betriebssystems automatisch einspielen",
     None, None, None, "ops", True),
    ("wg_easy", "VPN (WireGuard)", "Sicherer Zugriff von unterwegs – braucht Portfreigabe am Router",
     "vpn", 51821, "https", "ops", False),
    ("adguard", "AdGuard Home", "Interner DNS-Server mit Werbefilter – im Router als DNS eintragen",
     "dns", 3000, "http", "ops", False),
    ("pihole", "Pi-hole", "Alternative zu AdGuard: DNS-Server mit Werbefilter – im Router als DNS eintragen",
     "pihole", 8090, "http", "ops", False),
    ("sso", "Zentrales Login", "Ein Firmenkonto mit Zwei-Faktor für alle Dienste (braucht Domain mit Let's Encrypt)",
     None, None, None, "ops", False),
    ("help", "Hilfeseite", "Anleitung für die Mitarbeitenden, mit Kacheln in Heimdall",
     "hilfe", 8082, "http", "ops", True),
]
# Englische Titel und Beschreibungen der Dienste
SERVICES_EN = {
    "portainer": ("Portainer", "Management of the Docker containers"),
    "immich": ("Immich", "Photos and videos (needs a lot of space)"),
    "paperless": ("Paperless-ngx", "Document archive with text recognition"),
    "vaultwarden": ("Vaultwarden", "Password manager (Bitwarden-compatible)"),
    "heimdall": ("Heimdall", "Start page with links"),
    "uptime_kuma": ("Uptime Kuma", "Monitors the services and reports outages"),
    "diun": ("Diun", "Reports new versions of the services by email (does not install anything itself)"),
    "auto_updates": ("Automatic security updates", "Install security updates of the operating system automatically"),
    "wg_easy": ("VPN (WireGuard)", "Secure access on the go – needs a port forwarding in the router"),
    "adguard": ("AdGuard Home", "Internal DNS server with ad filter – enter it as DNS in the router"),
    "pihole": ("Pi-hole", "Alternative to AdGuard: DNS server with ad filter – enter it as DNS in the router"),
    "sso": ("Central login", "One company account with two-factor for all services (needs a domain with Let's Encrypt)"),
    "help": ("Help page", "Instructions for employees, with tiles in Heimdall"),
}


def service_text(name, title, desc=""):
    """Titel und Beschreibung eines Dienstes in der aktiven Sprache."""
    return SERVICES_EN[name] if LANG == "en" else (title, desc)


SERVICE_DEFAULT = {sv[0]: sv[7] for sv in SERVICES}

DNS_PROVIDERS = {
    "cloudflare": ("Cloudflare", ["CF_API_TOKEN"]),
    "hetzner": ("Hetzner", ["HETZNER_API_TOKEN"]),
    "ionos": ("IONOS", ["IONOS_API_TOKEN"]),
    "netcup": ("netcup", ["NETCUP_CUSTOMER_NUMBER", "NETCUP_API_KEY", "NETCUP_API_PASSWORD"]),
    "desec": ("deSEC", ["DESEC_TOKEN"]),
    "internal": ("Eigene CA (ohne DNS-API)", []),
}

# Platzbedarf beim ersten Download (GB) – gleiche Werte wie in
# ansible/roles/docker_stack/vars/main.yml (_stack_disk_requirements)
DISK_RESERVE_GB = 3
DISK_GB = {"immich": 15, "paperless": 4, "caddy-build": 2}

# Schlüssel in local.yml, die der Installer verwaltet (alles andere bleibt erhalten)
MANAGED_KEYS = {
    "stack_host_ip", "stack_domain", "stack_dns_provider", "stack_dns_credentials",
    "stack_acme_email", "stack_dns_auto_update", "stack_backup_enabled", "stack_backup_repository",
    "stack_backup_password", "stack_backup_healthcheck_url", "stack_vpn_host",
    "stack_smtp_host", "stack_smtp_port", "stack_smtp_security", "stack_smtp_username",
    "stack_smtp_password", "stack_smtp_from", "stack_notify_email",
    "stack_sso_admin_email", "stack_company_name", "stack_help_contact", "stack_extra_services",
    "stack_proxy_domain", "stack_proxy_ip", "stack_language",
} | {f"stack_enable_{sv[0]}" for sv in SERVICES}

# Subdomains und Ports der eingebauten Dienste (für die Prüfung der weiteren Dienste)
RESERVED_SUBDOMAINS = {sv[3] for sv in SERVICES if sv[3]} | {"login", "benutzer"}
RESERVED_PORTS = {22, 53, 80, 443, 3003, 3004, 9443, 2283, 8000, 8443, 8081, 3001, 51820, 51821, 3000, 8082, 8090, 17170}
RE_URL = re.compile(r"^https?://[A-Za-z0-9.\-]+(:\d{1,5})?(/\S*)?$")
RE_SUBDOMAIN = re.compile(r"^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$")


def slugify(text):
    text = text.lower()
    for a, b in (("ä", "ae"), ("ö", "oe"), ("ü", "ue"), ("ß", "ss")):
        text = text.replace(a, b)
    return re.sub(r"[^a-z0-9-]+", "-", text).strip("-")[:63] or "dienst"


RE_HOST = re.compile(r"^(?=.{1,253}$)([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)*[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$")

RE_DOMAIN = re.compile(r"^(?=.{4,253}$)([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$")
RE_EMAIL = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")


# --------------------------------------------------------------------------
# Hilfsfunktionen
# --------------------------------------------------------------------------
def detect_ip():
    """IP der Schnittstelle mit der Default-Route (ohne Pakete zu senden)."""
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("1.1.1.1", 53))
            return s.getsockname()[0]
    except OSError:
        return ""


def ip_is_dynamic(ip):
    """True, wenn die IP per DHCP bezogen wurde (Kennzeichen "dynamic" in "ip addr")."""
    try:
        out = subprocess.run(["ip", "-4", "-o", "addr", "show"], capture_output=True, text=True, timeout=5).stdout
    except (OSError, subprocess.TimeoutExpired):
        return False
    return any(f" {ip}/" in line and "dynamic" in line for line in out.splitlines())


def free_gb():
    path = "/var/lib/docker" if os.path.isdir("/var/lib/docker") else "/var/lib"
    return shutil.disk_usage(path).free // (1024 ** 3)


def image_present(image):
    if not shutil.which("docker"):
        return False
    try:
        return subprocess.run(["docker", "image", "inspect", image], capture_output=True,
                              timeout=20).returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def role_default(name):
    """Wert aus defaults/main.yml der Rolle (für Versionsnummern)."""
    try:
        with open(os.path.join(ARGS.ansible_dir, "roles/docker_stack/defaults/main.yml")) as f:
            return str(yaml.safe_load(f).get(name, ""))
    except OSError:
        return ""


def missing_disk_groups(settings_or_none=None):
    """Welche Dienstgruppen müssen noch heruntergeladen werden? -> {gruppe: gb}"""
    hostvars = load_hostvars()
    immich_v = hostvars.get("stack_version_immich") or role_default("stack_version_immich")
    paperless_v = hostvars.get("stack_version_paperless") or role_default("stack_version_paperless")
    caddy_v = hostvars.get("stack_version_caddy") or role_default("stack_version_caddy")
    images = {
        "immich": f"ghcr.io/immich-app/immich-server:v{immich_v}",
        "paperless": f"paperlessngx/paperless-ngx:{paperless_v}",
    }
    result = {g: gb for g, gb in DISK_GB.items() if g in images and not image_present(images[g])}
    provider = (settings_or_none or {}).get("dns_provider", "")
    if provider and provider != "internal":
        if not image_present(f"docker-stack-caddy:{caddy_v}-{provider}"):
            result["caddy-build"] = DISK_GB["caddy-build"]
    return result


def load_inventory():
    if not os.path.isfile(ARGS.inventory):
        return None
    with open(ARGS.inventory) as f:
        return yaml.safe_load(f) or {}


def load_hostvars():
    try:
        inv = load_inventory() or {}
        return inv["all"]["children"]["docker_stack"]["hosts"]["localhost"] or {}
    except (KeyError, TypeError, OSError, yaml.YAMLError):
        return {}


def read_secrets():
    result = {}
    try:
        with open(os.path.join(STACK_DIR, ".secrets")) as f:
            for line in f:
                m = re.match(r'^([A-Z_]+)="?([^"]*)"?\s*$', line)
                if m:
                    result[m.group(1)] = m.group(2)
    except OSError:
        pass
    return result


def random_password(length=32):
    alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789"
    return "".join(secrets.choice(alphabet) for _ in range(length))


# --------------------------------------------------------------------------
# Einstellungen: aktueller Stand, Prüfung, Speichern
# --------------------------------------------------------------------------
def current_settings():
    """Vorhandene Einstellungen für das Formular (ohne geheime Werte)."""
    hv = load_hostvars()
    creds = hv.get("stack_dns_credentials") or {}
    return {
        "host_ip": hv.get("stack_host_ip") or detect_ip(),
        "services": {sv[0]: bool(hv.get(f"stack_enable_{sv[0]}", sv[7])) for sv in SERVICES},
        "vpn_host": hv.get("stack_vpn_host", ""),
        "smtp_host": hv.get("stack_smtp_host", ""),
        "smtp_port": hv.get("stack_smtp_port", 587),
        "smtp_security": hv.get("stack_smtp_security", "starttls"),
        "smtp_username": hv.get("stack_smtp_username", ""),
        "smtp_password_saved": bool(hv.get("stack_smtp_password")),
        "smtp_from": hv.get("stack_smtp_from", ""),
        "notify_email": hv.get("stack_notify_email", ""),
        "backup_healthcheck_url": hv.get("stack_backup_healthcheck_url", ""),
        "sso_admin_email": hv.get("stack_sso_admin_email", ""),
        "company_name": hv.get("stack_company_name", ""),
        "help_contact": hv.get("stack_help_contact", ""),
        "extra_services": hv.get("stack_extra_services") or [],
        "domain": hv.get("stack_domain", ""),
        "dns_provider": hv.get("stack_dns_provider", "cloudflare") if hv.get("stack_domain") else "cloudflare",
        "dns_credentials_saved": sorted(k for k, v in creds.items() if v),
        "acme_email": hv.get("stack_acme_email", ""),
        "dns_auto_update": bool(hv.get("stack_dns_auto_update", False)),
        "proxy_domain": hv.get("stack_proxy_domain", ""),
        "proxy_ip": hv.get("stack_proxy_ip", ""),
        "backup_enabled": bool(hv.get("stack_backup_enabled", True)),
        "backup_repository": hv.get("stack_backup_repository", "") or "/var/backups/restic",
        "backup_password_saved": bool(hv.get("stack_backup_password")),
    }


def validate(data):
    """Prüft die Formulardaten. Rückgabe: (fehler: dict feld->text, normalisierte daten)."""
    errors = {}
    saved = load_hostvars()
    s = {}

    ip = str(data.get("host_ip", "")).strip()
    try:
        if ipaddress.ip_address(ip).version != 4:
            raise ValueError
        s["host_ip"] = ip
    except ValueError:
        errors["host_ip"] = tr("Bitte eine gültige IPv4-Adresse eingeben.", "Please enter a valid IPv4 address.")

    services = data.get("services") or {}
    s["services"] = {sv[0]: bool(services.get(sv[0], False)) for sv in SERVICES}
    if not any(s["services"][sv[0]] for sv in SERVICES if sv[6] == "apps"):
        errors["services"] = tr("Mindestens einen Dienst auswählen.", "Select at least one service.")

    # VPN
    s["vpn_host"] = str(data.get("vpn_host", "")).strip()
    if s["services"].get("wg_easy"):
        if not s["vpn_host"]:
            errors["vpn_host"] = tr("Öffentliche Adresse wird für das VPN benötigt.", "The public address is needed for the VPN.")
        elif not RE_HOST.match(s["vpn_host"]):
            errors["vpn_host"] = tr("Ungültige Adresse (Beispiel: firma.dyndns.org oder 203.0.113.10).", "Invalid address (example: company.dyndns.org or 203.0.113.10).")

    # E-Mail-Versand (optional)
    s["smtp_host"] = str(data.get("smtp_host", "")).strip()
    if s["smtp_host"]:
        if not RE_HOST.match(s["smtp_host"]):
            errors["smtp_host"] = tr("Ungültiger Servername.", "Invalid server name.")
        try:
            s["smtp_port"] = int(data.get("smtp_port") or 587)
            if not 0 < s["smtp_port"] < 65536:
                raise ValueError
        except (TypeError, ValueError):
            errors["smtp_port"] = tr("Ungültiger Port.", "Invalid port.")
            s["smtp_port"] = 587
        s["smtp_security"] = data.get("smtp_security", "starttls")
        if s["smtp_security"] not in ("starttls", "force_tls", "off"):
            errors["smtp_security"] = tr("Bitte auswählen.", "Please choose.")
        s["smtp_username"] = str(data.get("smtp_username", "")).strip()
        s["smtp_password"] = str(data.get("smtp_password", "")) or str(saved.get("stack_smtp_password", ""))
        if "'" in s["smtp_password"]:
            errors["smtp_password"] = tr("Darf kein ' enthalten.", "Must not contain '.")
        s["smtp_from"] = str(data.get("smtp_from", "")).strip()
        if not RE_EMAIL.match(s["smtp_from"]):
            errors["smtp_from"] = tr("Absender-Adresse wird benötigt.", "The sender address is required.")
        s["notify_email"] = str(data.get("notify_email", "")).strip()
        if s["notify_email"] and not RE_EMAIL.match(s["notify_email"]):
            errors["notify_email"] = tr("Ungültige E-Mail-Adresse.", "Invalid email address.")

    if s["services"].get("adguard") and s["services"].get("pihole"):
        errors["services_ops"] = tr("AdGuard Home und Pi-hole bitte nicht zusammen – beide sind DNS-Server (Port 53).", "Please do not use AdGuard Home and Pi-hole together – both are DNS servers (port 53).")

    domain = str(data.get("domain", "")).strip().lower().rstrip(".")
    # HTTPS über externen Proxy (nur ohne eigene Domain)
    s["proxy_domain"] = "" if domain else str(data.get("proxy_domain", "")).strip().lower().rstrip(".")
    s["proxy_ip"] = str(data.get("proxy_ip", "")).strip() if s["proxy_domain"] else ""
    if s["proxy_domain"] and not RE_DOMAIN.match(s["proxy_domain"]):
        errors["proxy_domain"] = tr("Domain wie intranet.firma.de angeben.", "Enter a domain like intranet.company.com.")
    if s["proxy_ip"]:
        try:
            if ipaddress.ip_address(s["proxy_ip"]).version != 4:
                raise ValueError
        except ValueError:
            errors["proxy_ip"] = tr("IPv4-Adresse des Proxy-Servers.", "IPv4 address of the proxy server.")
    s["domain"] = domain
    if domain:
        if not RE_DOMAIN.match(domain):
            errors["domain"] = tr("Ungültige Domain (Beispiel: intern.firma.de).", "Invalid domain (example: internal.company.com).")
        provider = data.get("dns_provider", "")
        if provider not in DNS_PROVIDERS:
            errors["dns_provider"] = tr("Bitte einen Anbieter auswählen.", "Please choose a provider.")
        else:
            s["dns_provider"] = provider
            old_creds = saved.get("stack_dns_credentials") or {}
            new_creds = data.get("dns_credentials") or {}
            creds = {}
            for key in DNS_PROVIDERS[provider][1]:
                value = str(new_creds.get(key, "")).strip() or str(old_creds.get(key, ""))
                if not value:
                    errors[f"cred_{key}"] = tr("Wird benötigt.", "Required.")
                elif "'" in value:
                    errors[f"cred_{key}"] = tr("Darf kein ' enthalten.", "Must not contain '.")
                creds[key] = value
            s["dns_credentials"] = creds
        email = str(data.get("acme_email", "")).strip()
        if email and not RE_EMAIL.match(email):
            errors["acme_email"] = tr("Ungültige E-Mail-Adresse.", "Invalid email address.")
        s["acme_email"] = email
        s["dns_auto_update"] = bool(data.get("dns_auto_update")) and data.get("dns_provider") != "internal"

    # Zentrales Login
    if s["services"].get("sso"):
        if not domain:
            errors["sso"] = tr("Das zentrale Login braucht eine Domain (Abschnitt 4).", "The central login needs a domain (section 4).")
        elif data.get("dns_provider") == "internal":
            errors["sso"] = (tr("Das zentrale Login braucht ein echtes Zertifikat – bitte einen DNS-Anbieter "
                             "statt „Eigene CA“ wählen.", "The central login needs a real certificate – please choose a DNS provider instead of “Own CA”."))
    s["sso_admin_email"] = str(data.get("sso_admin_email", "")).strip()
    if s["sso_admin_email"] and not RE_EMAIL.match(s["sso_admin_email"]):
        errors["sso_admin_email"] = tr("Ungültige E-Mail-Adresse.", "Invalid email address.")
    s["company_name"] = str(data.get("company_name", "")).strip()[:80]
    s["help_contact"] = str(data.get("help_contact", "")).strip()[:500]

    # Weitere Dienste mit internem HTTPS
    extras, subs, ports = [], set(), set()
    for i, e in enumerate((data.get("extra_services") or [])[:50]):
        x = {"title": str(e.get("title", "")).strip()[:60], "url": str(e.get("url", "")).strip()}
        if not x["title"]:
            errors[f"extra_{i}_title"] = tr("Name fehlt.", "Name is missing.")
        if not RE_URL.match(x["url"]):
            errors[f"extra_{i}_url"] = tr("Adresse wie http://192.168.1.20 oder https://nas.lan:5001 angeben.", "Enter an address like http://192.168.1.20 or https://nas.lan:5001.")
        x["subdomain"] = slugify(str(e.get("subdomain", "")).strip() or x["title"])
        if not RE_SUBDOMAIN.match(x["subdomain"]):
            errors[f"extra_{i}_subdomain"] = tr("Nur Kleinbuchstaben, Ziffern und Bindestrich.", "Only lower-case letters, digits and hyphens.")
        elif x["subdomain"] in RESERVED_SUBDOMAINS or x["subdomain"] in subs:
            errors[f"extra_{i}_subdomain"] = tr("Schon vergeben.", "Already taken.")
        subs.add(x["subdomain"])
        port_raw = str(e.get("port", "")).strip()
        if port_raw:
            try:
                x["port"] = int(port_raw)
                if not 1024 <= x["port"] <= 65535:
                    raise ValueError
            except ValueError:
                errors[f"extra_{i}_port"] = tr("Port zwischen 1024 und 65535.", "Port between 1024 and 65535.")
                x["port"] = 0
            if x.get("port") and (x["port"] in RESERVED_PORTS or x["port"] in ports):
                errors[f"extra_{i}_port"] = tr("Port schon belegt.", "Port already in use.")
            ports.add(x.get("port"))
        elif not domain:
            errors[f"extra_{i}_port"] = tr("Ohne Domain wird ein Port gebraucht (z.B. 9001).", "Without a domain a port is needed (e.g. 9001).")
        x["login"] = e.get("login", "none") if e.get("login") in ("none", "users", "admins") else "none"
        if x["login"] != "none" and not s["services"].get("sso"):
            errors[f"extra_{i}_login"] = tr("Login-Schutz geht nur mit zentralem Login (Abschnitt 3).", "Login protection only works with the central login (section 3).")
        for key in ("insecure", "rewrite_host"):
            if e.get(key):
                x[key] = True
        if not e.get("tile", True):
            x["tile"] = False
        desc = str(e.get("description", "")).strip()[:120]
        if desc:
            x["description"] = desc
        if x["login"] == "none":
            del x["login"]
        extras.append(x)
    s["extra_services"] = extras

    s["backup_enabled"] = bool(data.get("backup_enabled"))
    if s["backup_enabled"]:
        repo = str(data.get("backup_repository", "")).strip()
        if not repo:
            errors["backup_repository"] = tr("Bitte ein Backup-Ziel angeben.", "Please enter a backup destination.")
        s["backup_repository"] = repo
        hc = str(data.get("backup_healthcheck_url", "")).strip()
        if hc and not re.match(r"^https?://\S+$", hc):
            errors["backup_healthcheck_url"] = tr("Muss mit http:// oder https:// beginnen.", "Must start with http:// or https://.")
        s["backup_healthcheck_url"] = hc
        if saved.get("stack_backup_password"):
            # Ein vorhandenes Repository ist mit diesem Passwort verschlüsselt – nie ändern.
            # Wurde es in dieser Sitzung erzeugt (z.B. erster Versuch fehlgeschlagen),
            # muss es am Ende trotzdem angezeigt werden.
            s["backup_password"] = saved["stack_backup_password"]
            s["backup_password_generated"] = s["backup_password"] in SESSION_PASSWORDS
        elif data.get("backup_password_auto", True):
            s["backup_password"] = random_password()
            s["backup_password_generated"] = True
        else:
            pw = str(data.get("backup_password", ""))
            if len(pw) < 12:
                errors["backup_password"] = tr("Mindestens 12 Zeichen.", "At least 12 characters.")
            s["backup_password"] = pw
            s["backup_password_generated"] = False

    # Speicherplatz
    groups = missing_disk_groups(s if domain else None)
    needed = DISK_RESERVE_GB + sum(
        gb for g, gb in groups.items()
        if (g == "caddy-build") or s["services"].get(g, False))
    s["disk"] = {"free_gb": free_gb(), "needed_gb": needed}
    if s["disk"]["free_gb"] < needed:
        errors["disk"] = (tr(f"Zu wenig Speicherplatz: {s['disk']['free_gb']} GB frei, benötigt ca. "
                          f"{needed} GB. Platte vergrößern oder Dienste (v.a. Immich) abwählen.", f"Not enough disk space: {s['disk']['free_gb']} GB free, approx. {needed} GB needed. Enlarge the drive or deselect services (especially Immich)."))
    return errors, s


def save_inventory(s):
    if s.get("backup_password_generated"):
        SESSION_PASSWORDS.add(s["backup_password"])
    inv = load_inventory() or {}
    hosts = (inv.setdefault("all", {}).setdefault("children", {})
             .setdefault("docker_stack", {}).setdefault("hosts", {}))
    hv = hosts.get("localhost") or {}
    for key in MANAGED_KEYS:
        hv.pop(key, None)
    hv.setdefault("ansible_connection", "local")
    hv.setdefault("ansible_python_interpreter", "/usr/bin/python3")
    hv["stack_language"] = LANG
    hv["stack_host_ip"] = s["host_ip"]
    for name, enabled in s["services"].items():
        if enabled != SERVICE_DEFAULT[name]:
            hv[f"stack_enable_{name}"] = enabled
    if s["services"].get("wg_easy"):
        hv["stack_vpn_host"] = s["vpn_host"]
    if s.get("extra_services"):
        hv["stack_extra_services"] = s["extra_services"]
    for key in ("sso_admin_email", "company_name", "help_contact"):
        if s.get(key):
            hv[f"stack_{key}"] = s[key]
    if s.get("smtp_host"):
        for key in ("smtp_host", "smtp_port", "smtp_security", "smtp_username", "smtp_password",
                    "smtp_from", "notify_email"):
            if s.get(key) not in (None, ""):
                hv[f"stack_{key}"] = s[key]
    if s["domain"]:
        hv["stack_domain"] = s["domain"]
        hv["stack_dns_provider"] = s["dns_provider"]
        if s.get("dns_credentials"):
            hv["stack_dns_credentials"] = s["dns_credentials"]
        if s.get("acme_email"):
            hv["stack_acme_email"] = s["acme_email"]
        if s.get("dns_auto_update"):
            hv["stack_dns_auto_update"] = True
    if s.get("proxy_domain"):
        hv["stack_proxy_domain"] = s["proxy_domain"]
        if s.get("proxy_ip"):
            hv["stack_proxy_ip"] = s["proxy_ip"]
    hv["stack_backup_enabled"] = s["backup_enabled"]
    if s["backup_enabled"]:
        hv["stack_backup_repository"] = s["backup_repository"]
        hv["stack_backup_password"] = s["backup_password"]
        if s.get("backup_healthcheck_url"):
            hv["stack_backup_healthcheck_url"] = s["backup_healthcheck_url"]
    hosts["localhost"] = hv

    os.makedirs(os.path.dirname(ARGS.inventory), exist_ok=True)
    tmp = ARGS.inventory + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write("---\n")
        f.write(f"# {tr('Erzeugt vom Web-Installer am', 'Created by the web installer on')} {datetime.datetime.now():%Y-%m-%d %H:%M:%S}.\n")
        f.write(tr("# Kann von Hand geändert werden; alle Optionen: "
                "ansible/roles/docker_stack/defaults/main.yml\n", "# Can be edited by hand; all options: ansible/roles/docker_stack/defaults/main.yml\n"))
        yaml.safe_dump(inv, f, allow_unicode=True, sort_keys=False, default_flow_style=False)
    os.replace(tmp, ARGS.inventory)


# --------------------------------------------------------------------------
# Playbook-Lauf
# --------------------------------------------------------------------------
class Run:
    lock = threading.Lock()
    status = "idle"          # idle | running | success | failed
    lines = []
    current_task = ""
    started = None
    finished = None
    settings = None
    proc = None


def run_playbook(settings):
    with Run.lock:
        Run.status, Run.lines, Run.current_task = "running", [], tr("Starte ...", "Starting ...")
        Run.started, Run.finished, Run.settings = time.time(), None, settings
    env = dict(os.environ, ANSIBLE_NOCOLOR="1", ANSIBLE_FORCE_COLOR="0", PYTHONUNBUFFERED="1", PYTHONWARNINGS="ignore",
               ANSIBLE_LOG_PATH=ARGS.log)
    cmd = [ARGS.playbook, "-i", ARGS.inventory, "site.yml"]
    try:
        Run.proc = subprocess.Popen(cmd, cwd=ARGS.ansible_dir, env=env, stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT, text=True, bufsize=1)
        for line in Run.proc.stdout:
            line = line.rstrip("\n")
            with Run.lock:
                Run.lines.append(line)
                m = re.match(r"^TASK \[(?:docker_stack : )?(.*?)\]", line)
                if m:
                    Run.current_task = m.group(1)
        rc = Run.proc.wait()
    except OSError as exc:
        with Run.lock:
            Run.lines.append(tr(f"Fehler beim Start von Ansible: {exc}", f"Error starting Ansible: {exc}"))
        rc = 1
    with Run.lock:
        Run.status = "success" if rc == 0 else "failed"
        Run.finished = time.time()


def result_info():
    """Adressen und Zugangsdaten nach erfolgreicher Installation."""
    s = Run.settings or {}
    sec = read_secrets()
    urls = []
    for name, title, _desc, sub, port, scheme, _group, _default in SERVICES:
        if not s.get("services", {}).get(name) or sub is None:
            continue
        public = s.get("domain") or s.get("proxy_domain")
        url = f"https://{sub}.{public}" if public else f"{scheme}://{s['host_ip']}:{port}"
        urls.append({"name": name, "title": service_text(name, title)[0], "url": url})
    for e in s.get("extra_services", []):
        public = s.get("domain") or s.get("proxy_domain")
        url = f"https://{e['subdomain']}.{public}" if public else f"https://{s['host_ip']}:{e.get('port')}"
        urls.append({"name": "extra_" + e["subdomain"], "title": e["title"], "url": url, "extra": True,
                     "login": e.get("login", "none")})
    if s.get("services", {}).get("sso") and s.get("domain"):
        urls.insert(0, {"name": "authelia", "title": tr("Mein Konto (Login)", "My account (login)"),
                        "url": f"https://login.{s['domain']}"})
        urls.append({"name": "lldap", "title": tr("Benutzerverwaltung", "User management"), "url": f"https://benutzer.{s['domain']}"})
    creds = []
    if s.get("services", {}).get("portainer"):
        creds.append({"service": "portainer", "user": "admin", "label": tr("Portainer (Benutzer admin)", "Portainer (user admin)"), "value": sec.get("PORTAINER_PASSWORD", "")})
    if s.get("services", {}).get("paperless"):
        creds.append({"service": "paperless", "user": "admin", "label": tr("Paperless (Benutzer admin)", "Paperless (user admin)"), "value": sec.get("PAPERLESS_ADMIN_PASSWORD", "")})
    if s.get("services", {}).get("vaultwarden"):
        creds.append({"service": "vaultwarden", "user": "", "label": tr("Vaultwarden Admin-Token (/admin)", "Vaultwarden admin token (/admin)"), "value": sec.get("VAULTWARDEN_ADMIN_TOKEN", "")})
    if s.get("services", {}).get("wg_easy"):
        creds.append({"service": "wg_easy", "user": "admin", "label": tr("VPN-Oberfläche (Benutzer admin)", "VPN interface (user admin)"), "value": sec.get("WG_EASY_PASSWORD", "")})
    if s.get("services", {}).get("adguard"):
        creds.append({"service": "adguard", "user": "admin", "label": tr("AdGuard Home (Benutzer admin)", "AdGuard Home (user admin)"), "value": sec.get("ADGUARD_PASSWORD", "")})
    if s.get("services", {}).get("pihole"):
        creds.append({"service": "pihole", "user": "", "label": tr("Pi-hole (nur Passwort)", "Pi-hole (password only)"), "value": sec.get("PIHOLE_PASSWORD", "")})
    if s.get("services", {}).get("sso"):
        admin_mail = s.get("sso_admin_email") or f"it-admin@{s.get('domain')}"
        creds.insert(0, {"service": "authelia", "user": "it-admin", "label": tr("Firmen-Login: it-admin (Startpasswort)", "Company login: it-admin (initial password)"),
                         "value": sec.get("SSO_ADMIN_PASSWORD", "")})
        creds.append({"service": "lldap", "user": "admin", "label": tr("Benutzerverwaltung (Benutzer admin, Notfall)", "User management (user admin, emergency)"),
                      "value": sec.get("LLDAP_ADMIN_PASSWORD", "")})
        if s.get("services", {}).get("immich"):
            creds.append({"service": "immich", "user": admin_mail, "label": tr(f"Immich Notfall-Admin ({admin_mail})", f"Immich emergency admin ({admin_mail})"),
                          "value": sec.get("IMMICH_ADMIN_PASSWORD", "")})
    hints = []
    if s.get("domain") and s.get("dns_provider") != "internal":
        if s.get("dns_auto_update"):
            hints.append(tr(f"DNS: *.{s['domain']} wird automatisch auf die aktuelle Server-IP gesetzt.", f"DNS: *.{s['domain']} is set to the current server IP automatically."))
        else:
            hints.append(tr(f"DNS-Eintrag nötig: *.{s['domain']} → {s['host_ip']}", f"DNS record needed: *.{s['domain']} → {s['host_ip']}"))
    if s.get("domain") and s.get("dns_provider") == "internal" or (not s.get("domain") and s.get("services", {}).get("vaultwarden")):
        hints.append(tr("Eigene Zertifizierungsstelle: Root-Zertifikat auf den Geräten installieren: "
                     f"{STACK_DIR}/caddy/data/caddy/pki/authorities/local/root.crt", f"Own certificate authority: install the root certificate on the devices: {STACK_DIR}/caddy/data/caddy/pki/authorities/local/root.crt"))
    if s.get("services", {}).get("immich"):
        hints.append(tr("Immich: Admin-Konto beim ersten Aufruf anlegen.", "Immich: create the admin account on the first visit."))
    if s.get("services", {}).get("uptime_kuma"):
        hints.append(tr("Uptime Kuma: Admin-Konto beim ersten Aufruf anlegen, dann Monitore für die Dienste "
                     "anlegen. Für das Backup einen Push-Monitor anlegen und dessen URL im Installer "
                     "unter Backup → Überwachung eintragen.", "Uptime Kuma: create the admin account on the first visit, then create monitors for the services. For the backup, create a push monitor and enter its URL in the installer under Backup → Monitoring."))
    if s.get("services", {}).get("wg_easy"):
        hints.append(tr(f"VPN: Am Router UDP-Port 51820 auf {s.get('host_ip')} weiterleiten. Geräte in der "
                     "VPN-Oberfläche anlegen und per QR-Code in der WireGuard-App einrichten.", f"VPN: forward UDP port 51820 to {s.get('host_ip')} in the router. Add devices in the VPN interface and set them up in the WireGuard app via QR code."))
    if s.get("services", {}).get("adguard") or s.get("services", {}).get("pihole"):
        hints.append(tr(f"DNS: Im Router (DHCP-Einstellungen) {s.get('host_ip')} als DNS-Server eintragen.", f"DNS: enter {s.get('host_ip')} as the DNS server in the router (DHCP settings)."))
    if s.get("proxy_domain"):
        hints.append(tr(f"HTTPS über externen Proxy: In Interne HTTPS (github.com/areadox/intra_https) unter Dienste „+ Hinzufügen → Aus Docker-Stack übernehmen“ mit der Adresse "
                     f"{s.get('host_ip')}:8082 klicken.", f"HTTPS via external proxy: in Internal HTTPS (github.com/areadox/intra_https), under Services, click “+ Add → Import from Docker stack” with the address {s.get('host_ip')}:8082."))
    if s.get("services", {}).get("sso"):
        hints.append(tr("Zentrales Login: Mit it-admin und dem Startpasswort anmelden, Zwei-Faktor einrichten und "
                     "Passwort ändern. Mitarbeitende in der Benutzerverwaltung anlegen (Gruppe „benutzer“, "
                     "IT zusätzlich „admins“). Die lokalen Admin-Konten bleiben als Notfall-Zugang erhalten.", "Central login: sign in with it-admin and the initial password, set up two-factor and change the password. Add employees in the user management (group “benutzer”, IT also “admins”). The local admin accounts are kept as emergency access."))
    if s.get("services", {}).get("diun") and not (s.get("smtp_host") and s.get("notify_email")):
        hints.append(tr("Diun: Ohne E-Mail-Einstellungen stehen neue Versionen nur im Log (docker logs diun).", "Diun: without email settings, new versions only appear in the log (docker logs diun)."))
    return {
        "urls": urls,
        "credentials": creds,
        "backup_password": s.get("backup_password") if s.get("backup_enabled") else None,
        "backup_password_new": bool(s.get("backup_password_generated")),
        "secrets_file": f"{STACK_DIR}/.secrets",
        "hints": hints,
        # Zusatzangaben für das Zugangsdatenblatt zum Ausdrucken
        "sheet": {
            "hostname": socket.gethostname(),
            "host_ip": s.get("host_ip", ""),
            "domain": s.get("domain", ""),
            "created": datetime.datetime.now().strftime("%d.%m.%Y %H:%M"),
            "backup_enabled": bool(s.get("backup_enabled")),
            "backup_repository": s.get("backup_repository", ""),
            "backup_schedule": str(load_hostvars().get("stack_backup_schedule")
                                   or role_default("stack_backup_schedule")),
            "stack_dir": STACK_DIR,
        },
    }


# --------------------------------------------------------------------------
# HTTP
# --------------------------------------------------------------------------
LAST_REQUEST = time.time()
SHUTDOWN = threading.Event()


class Handler(http.server.BaseHTTPRequestHandler):
    server_version = "DockerStackInstaller"
    sys_version = ""

    def log_message(self, fmt, *args):  # ruhig bleiben
        pass

    # --- Antworten ---
    def send(self, code, body, ctype="application/json; charset=utf-8", extra=None):
        if isinstance(body, (dict, list)):
            body = json.dumps(body, ensure_ascii=False)
        data = body.encode("utf-8") if isinstance(body, str) else body
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Content-Security-Policy",
                         "default-src 'self'; style-src 'self' 'unsafe-inline'; "
                         "script-src 'self' 'unsafe-inline'; frame-ancestors 'none'")
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(data)

    # --- Zugriffsschutz ---
    def authorized(self):
        c = cookies.SimpleCookie(self.headers.get("Cookie", ""))
        value = c[COOKIE_NAME].value if COOKIE_NAME in c else ""
        return hmac.compare_digest(value.encode(), TOKEN.encode())

    def same_origin(self):
        origin = self.headers.get("Origin")
        return origin is None or urlparse(origin).netloc == self.headers.get("Host", "")

    def deny(self):
        time.sleep(1)
        self.send(403, tr(PAGE_DENIED, PAGE_DENIED_EN), "text/html; charset=utf-8")

    def read_json(self):
        length = int(self.headers.get("Content-Length", "0") or 0)
        if length > 100_000:
            raise ValueError(tr("zu groß", "too large"))
        return json.loads(self.rfile.read(length) or b"{}")

    # --- GET ---
    def do_GET(self):
        global LAST_REQUEST, LANG, LANG_CHOSEN
        LAST_REQUEST = time.time()
        url = urlparse(self.path)
        if url.path == "/":
            token = parse_qs(url.query).get("token", [""])[0]
            if token:
                if hmac.compare_digest(token.encode(), TOKEN.encode()):
                    self.send(303, "", extra={
                        "Location": "/",
                        "Set-Cookie": f"{COOKIE_NAME}={TOKEN}; Path=/; Secure; HttpOnly; SameSite=Strict",
                    })
                else:
                    self.deny()
                return
            if not self.authorized():
                return self.deny()
            wanted = parse_qs(url.query).get("lang", [""])[0]
            if wanted in ("de", "en"):
                LANG_CHOSEN = wanted
            LANG = choose_language(self.headers.get("Accept-Language"))
            return self.send(200, tr(PAGE_HTML, PAGE_HTML_EN), "text/html; charset=utf-8")
        if not self.authorized():
            return self.deny()
        if url.path == "/api/info":
            settings = current_settings()
            groups = missing_disk_groups()
            return self.send(200, {
                "settings": settings,
                "services": [{"name": n, "title": service_text(n, t, d)[0], "desc": service_text(n, t, d)[1], "sub": sub, "port": p, "scheme": sc,
                              "group": g} for n, t, d, sub, p, sc, g, _ in SERVICES],
                "providers": [{"id": k, "title": tr(v[0], "Own CA (without DNS API)") if k == "internal" else v[0], "keys": v[1]} for k, v in DNS_PROVIDERS.items()],
                "disk": {"free_gb": free_gb(), "reserve_gb": DISK_RESERVE_GB, "missing": groups},
                "first_install": not os.path.isfile(os.path.join(STACK_DIR, ".secrets")),
                "ip_dynamic": ip_is_dynamic(settings["host_ip"]),
                "status": Run.status,
            })
        if url.path == "/api/progress":
            start = int(parse_qs(url.query).get("from", ["0"])[0] or 0)
            with Run.lock:
                resp = {
                    "status": Run.status,
                    "task": TASKS_EN.get(Run.current_task, Run.current_task) if LANG == "en" else Run.current_task,
                    "lines": Run.lines[start:],
                    "next": len(Run.lines),
                    "elapsed": int((Run.finished or time.time()) - Run.started) if Run.started else 0,
                }
            if resp["status"] == "success":
                resp["result"] = result_info()
            return self.send(200, resp)
        self.send(404, {"error": tr("nicht gefunden", "not found")})

    # --- POST ---
    def do_POST(self):
        global LAST_REQUEST
        LAST_REQUEST = time.time()
        if not self.authorized() or not self.same_origin():
            return self.deny()
        path = urlparse(self.path).path
        if path == "/api/shutdown":
            self.send(200, {"ok": True})
            SHUTDOWN.set()
            return
        try:
            data = self.read_json()
        except (ValueError, json.JSONDecodeError):
            return self.send(400, {"error": tr("Ungültige Anfrage", "Invalid request")})
        if path == "/api/validate":
            errors, s = validate(data)
            return self.send(200, {"ok": not errors, "errors": errors, "disk": s["disk"]})
        if path == "/api/install":
            with Run.lock:
                if Run.status == "running":
                    return self.send(409, {"error": tr("Installation läuft bereits", "Installation is already running")})
            errors, s = validate(data)
            if errors:
                return self.send(200, {"ok": False, "errors": errors, "disk": s["disk"]})
            save_inventory(s)
            threading.Thread(target=run_playbook, args=(s,), daemon=True).start()
            return self.send(200, {"ok": True})
        self.send(404, {"error": tr("nicht gefunden", "not found")})


def make_cert(tmpdir, ip):
    cert, key = os.path.join(tmpdir, "cert.pem"), os.path.join(tmpdir, "key.pem")
    san = "subjectAltName=DNS:localhost,IP:127.0.0.1" + (f",IP:{ip}" if ip else "")
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2",
                    "-subj", "/CN=Docker-Stack-Installer", "-addext", san,
                    "-keyout", key, "-out", cert], check=True, capture_output=True)
    return cert, key


def watchdog(server):
    while not SHUTDOWN.wait(10):
        idle = time.time() - LAST_REQUEST
        if idle > IDLE_TIMEOUT and Run.status != "running":
            print(tr("Keine Aktivität seit 60 Minuten – Installer wird beendet.", "No activity for 60 minutes – closing the installer."), flush=True)
            break
    # nach "Fertig" kurz warten, damit die Antwort noch ankommt
    time.sleep(1)
    server.shutdown()


def main():
    global ARGS, TOKEN, LANG, LANG_CHOSEN
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--ansible-dir", required=True)
    p.add_argument("--inventory", required=True)
    p.add_argument("--playbook", required=True, help="Pfad zu ansible-playbook")
    p.add_argument("--log", default="/var/log/docker_stack_setup.log")
    p.add_argument("--listen", default="0.0.0.0")
    p.add_argument("--port", type=int, default=8888)
    p.add_argument("--lang", choices=["", "de", "en"], default="",
                   help="Sprache; leer = vorhandene Einrichtung bzw. Browser / language; empty = existing setup or browser")
    ARGS = p.parse_args()
    LANG_CHOSEN = ARGS.lang
    # Bis der Browser sich meldet, gilt für das Terminal die Systemsprache
    LANG = choose_language(os.environ.get("LC_ALL") or os.environ.get("LANG") or "en")
    TOKEN = secrets.token_urlsafe(24)

    ip = detect_ip()
    tmpdir = tempfile.mkdtemp(prefix="dsi-")
    try:
        cert, key = make_cert(tmpdir, ip)
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.minimum_version = ssl.TLSVersion.TLSv1_2
        ctx.load_cert_chain(cert, key)
        server = http.server.ThreadingHTTPServer((ARGS.listen, ARGS.port), Handler)
        server.daemon_threads = True
        server.socket = ctx.wrap_socket(server.socket, server_side=True)
    except OSError as exc:
        print(tr(f"Installer konnte nicht starten: {exc}", f"Installer could not start: {exc}"), file=sys.stderr)
        shutil.rmtree(tmpdir, ignore_errors=True)
        return 1
    finally:
        # Schlüssel liegen nur noch im Speicher
        shutil.rmtree(tmpdir, ignore_errors=True)

    host = ip or "<IP-dieses-Servers>"
    print()
    print("=" * 74)
    print(tr(" WEB-INSTALLER GESTARTET – im Browser öffnen:", " WEB INSTALLER STARTED – open in the browser:"))
    print()
    print(f"   https://{host}:{ARGS.port}/?token={TOKEN}")
    print()
    print(tr(" Der Browser warnt vor dem Zertifikat (selbstsigniert) – das ist hier", " The browser warns about the certificate (self-signed) – this is"))
    print(tr(" normal: 'Erweitert' → 'Weiter zu ...' wählen.", " normal here: choose 'Advanced' → 'Proceed to ...'."))
    print(tr(" Beenden: im Browser auf 'Installer beenden' oder hier Strg+C.", " To quit: 'Close installer' in the browser or Ctrl+C here."))
    print("=" * 74, flush=True)

    threading.Thread(target=watchdog, args=(server,), daemon=True).start()
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        if Run.proc and Run.proc.poll() is None:
            print(tr("Installation läuft noch – warte auf das Ende ...", "Installation is still running – waiting for it to finish ..."), flush=True)
            Run.proc.wait()
        server.server_close()
    print(tr(f"Web-Installer beendet. Status der Installation: {Run.status}", f"Web installer closed. Installation status: {Run.status}"), flush=True)
    return 0 if Run.status in ("success", "idle") else 1


ARGS = None
TOKEN = ""
SESSION_PASSWORDS = set()   # in dieser Sitzung erzeugte Backup-Passwörter

PAGE_DENIED = """<!doctype html><html lang="de"><meta charset="utf-8"><title>Kein Zugriff</title>
<body style="font-family:system-ui;max-width:40rem;margin:4rem auto;padding:0 1rem">
<h1>Kein Zugriff</h1><p>Bitte den vollständigen Link mit <code>?token=…</code> aus dem Terminal öffnen.</p>
</body></html>"""

PAGE_DENIED_EN = """<!doctype html><html lang="en"><meta charset="utf-8"><title>No access</title>
<body style="font-family:system-ui;max-width:40rem;margin:4rem auto;padding:0 1rem">
<h1>No access</h1><p>Please open the full link with <code>?token=…</code> from the terminal.</p>
</body></html>"""

with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "web_installer.html"),
          encoding="utf-8") as _f:
    PAGE_HTML = _f.read()
PAGE_HTML_EN = translate_page(PAGE_HTML)
TASKS_EN = load_table("aufgaben_en.txt")

if __name__ == "__main__":
    sys.exit(main())
