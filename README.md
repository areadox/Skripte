# Docker-Stack für kleine Firmen

🇩🇪 Deutsch · [🇬🇧 English](README.en.md)

> **Nur internes HTTPS gebraucht?** Das eigenständige Werkzeug [Interne HTTPS](https://github.com/areadox/intra_https) (eigenes Repository) macht Geräte wie NAS, Drucker oder Proxmox unter `https://name.intern.firma.de` erreichbar, ohne den restlichen Stack.

Richtet auf einem Debian- oder Ubuntu-Server per Ansible diese Dienste ein:

| Dienst | Zweck | ohne Domain | mit Domain |
|---|---|---|---|
| Portainer | Docker-Verwaltung | `https://<IP>:9443` | `https://portainer.<domain>` |
| Immich | Fotos/Videos | `http://<IP>:2283` | `https://fotos.<domain>` |
| Paperless-ngx | Dokumentenarchiv | `http://<IP>:8000` | `https://dokumente.<domain>` |
| Vaultwarden | Passwortmanager | `https://<IP>:8443` | `https://vault.<domain>` |
| Heimdall | Startseite | `http://<IP>:8081` | `https://start.<domain>` |

**Betrieb und Sicherheit:**

| Dienst | Zweck | ohne Domain | mit Domain | Standard |
|---|---|---|---|---|
| Uptime Kuma | Überwachung, meldet Ausfälle | `http://<IP>:3001` | `https://status.<domain>` | an |
| Diun | meldet neue Versionen per E-Mail | – | – | an |
| Automatische Sicherheitsupdates | Updates des Betriebssystems | – | – | an |
| VPN (wg-easy) | Zugriff von unterwegs | `https://<IP>:51821` | `https://vpn.<domain>` | aus |
| AdGuard Home | interner DNS mit Werbefilter | `http://<IP>:3000` | `https://dns.<domain>` | aus |
| Pi-hole | interner DNS mit Werbefilter (Alternative zu AdGuard) | `http://<IP>:8090/admin` | `https://pihole.<domain>/admin` | aus |
| Zentrales Login (Authelia + LLDAP) | ein Firmenkonto mit Zwei-Faktor für alle Dienste | – | `https://login.<domain>`, `https://benutzer.<domain>` | aus |
| Hilfeseite | Anleitung für die Mitarbeitenden, Kacheln in Heimdall | `http://<IP>:8082` | `https://hilfe.<domain>` | an |

Dazu kommen:

- **Feste Versionen**: Alle Images sind auf eine Version festgelegt, nirgends steht `:latest`. Updates passieren nur, wenn du die Version änderst.
- **Tägliches Backup** mit [restic](https://restic.net): Datenbank-Dumps und alle Daten, verschlüsselt und mit Aufbewahrungsregeln.
- **Internes HTTPS** mit echtem Let's-Encrypt-Zertifikat, wenn die Firma eine Domain hat. Es läuft über die DNS-Challenge, dafür muss kein Port aus dem Internet erreichbar sein.
- **Passwörter** werden automatisch erzeugt und in `/opt/docker_services/.secrets` gespeichert. Bei späteren Läufen werden sie wiederverwendet.

Einzelne Dienste lassen sich ab- oder anschalten, z. B. mit `stack_enable_immich: false` oder `stack_enable_wg_easy: true`.

---

## Schnellstart

Auf einem frisch installierten Debian- oder Ubuntu-Server, als Benutzer mit sudo-Rechten:

**Mit einem Befehl.** Er aktualisiert das System, installiert git, holt das Repository nach `/opt/docker-stack-setup` und startet den Web-Installer:

```bash
curl -fsSL https://raw.githubusercontent.com/areadox/Skripte/main/install.sh | sudo bash
```

Danach erscheint im Terminal ein Link zum Web-Installer. Den öffnest du im Browser eines anderen Geräts im selben Netz.

Lieber mit der Abfrage im Terminal statt im Browser:

```bash
curl -fsSL https://raw.githubusercontent.com/areadox/Skripte/main/install.sh | sudo bash -s -- --terminal
```

> Ein Befehl der Form `curl … | sudo bash` führt ein Skript aus dem Internet mit Root-Rechten aus. Wer es vorher lesen will, lädt es zuerst herunter, schaut es sich an und startet es dann:
> ```bash
> curl -fsSLO https://raw.githubusercontent.com/areadox/Skripte/main/install.sh && less install.sh
> ```
> ```bash
> sudo bash install.sh
> ```

**Oder Schritt für Schritt:**

1. System aktualisieren:
   ```bash
   sudo apt update && sudo apt full-upgrade -y
   ```
2. git installieren:
   ```bash
   sudo apt install -y git
   ```
3. Repository holen:
   ```bash
   git clone https://github.com/areadox/Skripte.git
   ```
   ```bash
   cd Skripte
   ```
4. Installer starten, im Browser:
   ```bash
   sudo ./Docker_stack.sh --web
   ```
   oder mit der Abfrage im Terminal:
   ```bash
   sudo ./Docker_stack.sh
   ```

Hat das System-Update einen neuen Kernel eingespielt, starte den Server nach der Installation einmal neu (`sudo reboot`). Die Dienste starten danach automatisch.

---

## Hardware-Voraussetzungen

| | ohne Immich | mit Immich |
|---|---|---|
| **CPU** | 2 Kerne (empfohlen 4) | 4 Kerne (empfohlen 4 oder mehr) |
| **RAM** | 4 GB (empfohlen 8 GB) | 8 GB (empfohlen 12–16 GB) |
| **RAM für Betrieb und Sicherheit** | zusätzlich ca. 0,3 GB | zusätzlich ca. 0,3 GB |
| **RAM für das zentrale Login** | zusätzlich ca. 0,1 GB | zusätzlich ca. 0,1 GB |
| **Speicher für System und Images** | 25 GB | 45 GB |
| **Speicher für Daten** | zusätzlich: Dokumente | zusätzlich: Dokumente, Fotos und Videos |

- **Betriebssystem:** Debian 12/13 oder Ubuntu 22.04/24.04, jeweils 64 Bit (amd64 oder arm64).
- **CPU-Typ bei VMs:** Das Machine-Learning-Image von Immich braucht auf amd64 mindestens den Befehlssatz **x86-64-v2**. In Proxmox den CPU-Typ z. B. auf `host` oder `x86-64-v2-AES` stellen, nicht `kvm64`.
- **SSD empfohlen,** vor allem für die Datenbanken. Die Immich-Datenbank darf nie auf einer Netzwerkfreigabe liegen.
- **Ubuntu mit LVM:** Der Installer nutzt oft nur einen Teil der Platte. Den Rest gibst du mit `lvextend -r -l +100%FREE /dev/ubuntu-vg/ubuntu-lv` frei.
- **Backup-Ziel:** Es sollte mindestens 1,5-mal so groß sein wie die Daten und auf einem anderen Gerät liegen (externe Platte, NAS oder Cloud).

**Woher die Werte kommen:**
- **Immich** braucht laut [offizieller Doku](https://docs.immich.app/install/requirements) mindestens 6 GB RAM und 2 Kerne, empfohlen sind 8 GB und 4 Kerne.
- **Paperless** braucht für die Texterkennung (OCR) zusätzlich etwa 1–2 GB RAM und kurzzeitig viel CPU.
- **Portainer, Vaultwarden, Heimdall und Caddy** zusammen brauchen unter 1 GB RAM.
- **Die Images** benötigen beim ersten Download etwa 15 GB für Immich und 4 GB für Paperless. Dazu kommen Reserve und das Betriebssystem. Das Playbook prüft den freien Platz vor dem Download.

---

## Variante 1: Ein Server, direkt darauf installieren

```bash
git clone https://github.com/areadox/Skripte.git
```
```bash
cd Skripte
```
```bash
sudo ./Docker_stack.sh
```

### Einrichtung im Browser (Web-Installer)

```bash
sudo ./Docker_stack.sh --web
```

Im Terminal erscheint ein Link mit Zugangscode, z. B. `https://192.168.1.10:8888/?token=…`. Öffne ihn im Browser eines anderen Geräts im selben Netz. Der Browser warnt einmal vor dem selbstsignierten Zertifikat, das ist hier normal.

Im Formular wählst du die Dienste, optional Domain und DNS-Anbieter und das Backup-Ziel. Der benötigte Speicherplatz wird direkt angezeigt. Nach einem Klick auf **Installieren** siehst du den Fortschritt live. Am Ende zeigt die Seite die Adressen, die Zugangsdaten und das Backup-Passwort zum Notieren an.

Mit **Drucken / als PDF speichern** bekommst du ein einseitiges **Zugangsdatenblatt** für den Tresor. Darauf stehen alle Adressen und Passwörter, Backup-Ziel und Backup-Passwort, eine Kurzanleitung zur Wiederherstellung und Felder für Aufbewahrungsort und Unterschrift.

- Der Installer ist nur mit dem Zugangscode erreichbar und läuft nur während der Einrichtung. Er beendet sich mit **Installer beenden** oder nach 60 Minuten ohne Aktivität.
- Er schreibt dieselbe `ansible/inventory/local.yml` wie die Abfrage im Terminal. Die beiden Wege sind also austauschbar.
- Spätere Änderungen: `--web` erneut starten. Gespeicherte Zugangsdaten bleiben erhalten, wenn du die Felder leer lässt. Ein vorhandenes Backup-Passwort wird nie geändert.
- Anderer Port: `sudo ./Docker_stack.sh --web --port 9999`

### Einrichtung im Terminal

Ohne `--web` fragt das Skript beim ersten Start die Einstellungen im Terminal ab:

- IP-Adresse des Servers
- welche Dienste installiert werden sollen
- optional eine Domain für internes HTTPS, mit DNS-Anbieter und Zugangsdaten
- Backup-Ziel; das Backup-Passwort wird auf Wunsch automatisch erzeugt

Die Antworten landen in `ansible/inventory/local.yml`. Dort kannst du sie später von Hand ändern oder mit `sudo ./Docker_stack.sh --setup` neu abfragen lassen. Spätere Starts installieren bzw. aktualisieren ohne Rückfragen.

Das Skript installiert Ansible in `/opt/docker-stack-ansible` und führt das Playbook lokal aus. Mit `sudo ./Docker_stack.sh --check --diff` siehst du vorher, was sich ändern würde. Das geht erst, wenn der Stack einmal installiert ist. Zentrales Login, AdGuard-Einrichtung und Heimdall-Kacheln werden dabei nicht geprüft.

### Sprache

Die Installer, die Hilfeseite, die Übersicht am Ende und die Namen der Heimdall-Kacheln gibt es auf Deutsch und Englisch.

- **Terminal:** Es gilt die Sprache des Systems. Selbst wählen: `sudo ./Docker_stack.sh --lang de` oder `--lang en` (als erste Angabe).
- **Browser:** Es gilt die Sprache des Browsers. Umschalten kannst du oben rechts auf der Seite.
- Die Wahl steht im Inventory als `stack_language: de` oder `en`. Eine vorhandene Einrichtung ohne diesen Eintrag bleibt deutsch.
- Adressen wie `https://fotos.<domain>` und die Gruppe `benutzer` sind in beiden Sprachen gleich.
- Das ausführliche Protokoll des Playbooks ist deutsch.

## Variante 2: Ein oder mehrere Server per Ansible vom Admin-PC

Voraussetzungen: Ansible ab Version 2.16 und SSH-Zugang mit sudo-Rechten zum Server.

```bash
cd ansible
```
```bash
ansible-galaxy collection install -r requirements.yml
```
```bash
mkdir -p inventory/group_vars/docker_stack && cp examples/hosts.yml inventory/hosts.yml && cp examples/vault.yml inventory/group_vars/docker_stack/vault.yml
```

Passe `inventory/hosts.yml` und die `vault.yml` an. Verschlüssele danach die Vault-Datei:

```bash
ansible-vault encrypt inventory/group_vars/docker_stack/vault.yml
```
```bash
ansible-playbook site.yml --ask-vault-pass
```

Der Ordner `ansible/inventory/` ist per `.gitignore` ausgeschlossen, damit keine Zugangsdaten im Repository landen.

Alle Einstellungen mit Erklärung findest du in [`ansible/roles/docker_stack/defaults/main.yml`](ansible/roles/docker_stack/defaults/main.yml).

---

## Feste IP: was nötig ist und was nicht

| | Muss fest sein? |
|---|---|
| **Interne IP des Servers** (z. B. `192.168.1.10`) | **ja**, per Reservierung im Router. Mit Domain und automatischem DNS-Update nicht nötig, außer für AdGuard. |
| Öffentliche IP des Anschlusses, für das interne HTTPS | nein |
| Öffentliche IP des Anschlusses, für das VPN | nein, aber dann ein DynDNS-Name |

**Interne IP des Servers:** Sie steckt in den Adressen ohne Domain, im DNS-Eintrag `*.<domain>`, im AdGuard-DNS, in der Verbindung der Dienste zum Login, auf der Hilfeseite und in den Heimdall-Kacheln. Vergibt der Router per DHCP eine andere IP, ist nichts mehr erreichbar. Deshalb reservierst du die IP **im Router fest für den Server**:
- **Fritzbox:** *Heimnetz → Netzwerk → Gerät bearbeiten → „Diesem Netzwerkgerät immer die gleiche IPv4-Adresse zuweisen“*
- **Andere Router:** „DHCP-Reservierung“ oder „statische Zuordnung“

Alternativ stellst du die IP direkt im Server fest ein, unter Ubuntu mit netplan. Bezieht der Server seine IP per DHCP, warnen Installer und Playbook. Hat sich die IP doch einmal geändert: Installer erneut ausführen, neue IP eintragen und den DNS-Eintrag anpassen.

**Ohne feste interne IP, mit Domain und DNS-API:** Schalte das **automatische DNS-Update** ein (`stack_dns_auto_update: true` bzw. im Web-Installer unter *Internes HTTPS*). Dann gilt:
- Ein kleiner Dienst (`dyndns`) prüft alle 5 Minuten die IP des Servers im Netz.
- Er setzt `*.<domain>` beim DNS-Anbieter automatisch darauf, mit demselben API-Token wie für das Zertifikat.
- Beim ersten Start legt er den Eintrag selbst an, du musst also keinen DNS-Eintrag von Hand anlegen.
- Die Dienste erreichen das zentrale Login intern über einen Docker-Namen statt über die IP.

Damit funktionieren alle Adressen `https://…<domain>` auch nach einem IP-Wechsel weiter. Nach einem Wechsel kann es bis zu 10 Minuten dauern, bis die Geräte die neue IP verwenden (Prüfintervall plus DNS-Cache).

*Einschränkungen:*
- **AdGuard Home** braucht weiterhin eine feste IP, weil die Geräte es als DNS-Server per IP ansprechen.
- **Ohne Domain** (Zugriff über `https://<IP>:<Port>`) ist eine feste IP weiterhin nötig.
- Die Zone beim DNS-Anbieter wird aus der Domain abgeleitet: Bei `intern.firma.de` ist das `firma.de`. Bei Domains wie `firma.co.uk` setzt du `stack_dns_zone: firma.co.uk`.
- Das API-Token braucht das Recht, DNS-Einträge der Zone zu **bearbeiten**. Das braucht es für das Zertifikat sowieso.
- Zur Kontrolle: `sudo docker logs dyndns`

**Öffentliche IP, internes HTTPS:** Das Zertifikat kommt über die **DNS-Challenge**. Let's Encrypt kontaktiert den Server dabei nicht, es braucht weder Portfreigabe noch feste öffentliche IP. Das funktioniert auch an DSL- oder Kabelanschlüssen mit wechselnder IP und hinter DS-Lite oder CGNAT.

**Öffentliche IP, VPN:** Die Geräte brauchen von unterwegs eine Adresse, die immer auf den aktuellen Anschluss zeigt. Ohne feste IP nimmst du einen **DynDNS-Namen**, z. B. MyFRITZ! oder deSEC. Hinter DS-Lite oder CGNAT, also ohne eigene öffentliche IPv4, funktioniert das VPN nicht. Dann hilft z. B. ein Business-Anschluss oder ein Wechsel zu „Dual Stack“ beim Anbieter.

---

## Internes HTTPS mit Firmen-Domain

Beispiel: Die Firma besitzt `firma.de`, und die Dienste sollen unter `*.intern.firma.de` erreichbar sein.

1. **DNS-Eintrag anlegen:** `*.intern.firma.de` als A-Record auf die LAN-IP des Servers, z. B. `192.168.1.10`. Das geht im öffentlichen DNS oder im internen DNS bzw. Router. Eine private IP im öffentlichen DNS ist unproblematisch, weil sie von außen nicht erreichbar ist.
2. **API-Token beim DNS-Anbieter erstellen.** Er braucht nur das Recht, DNS-Einträge der Zone zu bearbeiten.
3. **Im Inventory eintragen:**
   ```yaml
   stack_domain: intern.firma.de
   stack_dns_provider: cloudflare
   stack_dns_credentials:
     CF_API_TOKEN: "{{ vault_cf_api_token }}"
   stack_acme_email: it@firma.de
   ```

Caddy holt dann ein **Wildcard-Zertifikat** von Let's Encrypt und verlängert es automatisch. Weil es ein Wildcard-Zertifikat ist, tauchen die einzelnen Dienstnamen nicht in den öffentlichen Zertifikatslogs auf. Die Einzelports werden geschlossen, alles läuft über Port 443.

| `stack_dns_provider` | Benötigte Zugangsdaten (`stack_dns_credentials`) |
|---|---|
| `cloudflare` | `CF_API_TOKEN` |
| `hetzner` | `HETZNER_API_TOKEN` (API-Token eines Projekts in der **Hetzner Console**, Lesen & Schreiben; DNS-Zone dort angelegt) |
| `ionos` | `IONOS_API_TOKEN` (Format `präfix.geheimnis`) |
| `netcup` | `NETCUP_CUSTOMER_NUMBER`, `NETCUP_API_KEY`, `NETCUP_API_PASSWORD` |
| `desec` | `DESEC_TOKEN` |
| `internal` | keine. Caddy nutzt eine eigene CA, deren Root-Zertifikat auf alle Geräte muss. |

**Router mit DNS-Rebind-Schutz (z. B. Fritzbox):** Viele Router blockieren DNS-Antworten, die auf private IPs wie `192.168.x.x` zeigen. Dann lösen die Adressen im Netz nicht auf, obwohl der DNS-Eintrag stimmt. Trag deshalb die Domain als Ausnahme ein. Fritzbox: *Heimnetz → Netzwerk → Netzwerkeinstellungen → DNS-Rebind-Schutz → Hostnamen-Ausnahmen*, dort z. B. `intern.firma.de` eintragen.

**Anbieter ohne DNS-API** (z. B. Strato): Nimm `internal`. Alternativ kannst du die Domain zu einem unterstützten DNS-Anbieter umziehen (Cloudflare ist kostenlos).

### Weitere Dienste mit HTTPS (NAS, Drucker, Router …)

Über denselben Caddy bekommen auch **andere Geräte und Programme im Netz** eine HTTPS-Adresse:

- **mit Domain:** `https://<subdomain>.<domain>`, z. B. `https://nas.intern.firma.de`, mit demselben Wildcard-Zertifikat
- **ohne Domain:** `https://<IP-des-Servers>:<Port>`, z. B. `https://192.168.1.10:9001`, mit dem Zertifikat der eigenen CA

Dazu kommen auf Wunsch eine **Kachel in Heimdall**, ein **Eintrag auf der Hilfeseite** und, wenn das zentrale Login aktiv ist, ein **Login-Schutz** (alle Benutzer oder nur Admins).

**Im Web-Installer** (`sudo ./Docker_stack.sh --web`, Abschnitt *Weitere Dienste mit HTTPS*) legst du Dienste an, änderst oder entfernst sie. Die Adresse, unter der der Dienst später erreichbar ist, siehst du direkt als Vorschau. Beim Speichern wird alles neu eingerichtet. Die anderen Einstellungen bleiben dabei unverändert.

**Oder im Inventory nachliefern**, z. B. in `ansible/inventory/local.yml`:

```yaml
          stack_extra_services:
            - title: NAS
              url: https://192.168.1.20:5001   # Adresse des Geräts im Netz
              subdomain: nas                   # mit Domain
              port: 9001                       # ohne Domain
              insecure: true                   # Gerät hat selbstsigniertes Zertifikat
              login: admins                    # none | users | admins (nur mit zentralem Login)
              description: Dateiablage
            - title: Drucker Büro
              url: http://192.168.1.30
              port: 9002
              rewrite_host: true               # falls die Seite sonst nicht lädt
            - title: Proxmox
              url: https://192.168.1.5:8006    # Proxmox-Host
              subdomain: proxmox
              port: 9003
              insecure: true                   # Proxmox hat ein selbstsigniertes Zertifikat
              login: admins                    # optional: zusätzlich Firmenkonto davor
```

Danach `sudo ./Docker_stack.sh` ausführen. Schneller geht es, wenn nur Proxy, Login, Hilfeseite und Kacheln aktualisiert werden sollen:

```bash
sudo ./Docker_stack.sh --tags stack,sso,help,heimdall
```

**Hinweise:**
- Die Adresse des Geräts muss vom Server aus erreichbar sein. Nimm eine feste IP oder einen Namen, den der Server auflösen kann, und nicht `localhost`.
- **Mit Domain** braucht es keinen eigenen DNS-Eintrag pro Gerät: Der Wildcard-Eintrag `*.<domain>` deckt alle Subdomains ab.
- **Ohne Domain** werden die Ports `9001`, `9002` usw. geöffnet. Bereits belegte Ports lehnt der Installer ab.
- Löschst du einen Dienst, wird er aus Caddy und vom Login entfernt. Eine schon angelegte Heimdall-Kachel bleibt stehen und lässt sich in Heimdall löschen.

---

## Backup

- **Wann:** Täglich um 02:30 Uhr über einen systemd-Timer. Ein verpasster Lauf wird nachgeholt.
- **Was:** Konsistente Dumps der Paperless- und Immich-Datenbank sowie der Vaultwarden-SQLite-Datenbank. Dazu der komplette Ordner `/opt/docker_services` mit Dokumenten, Fotos, Konfiguration und `.secrets`.
- **Aufbewahrung:** 7 tägliche, 4 wöchentliche und 12 monatliche Sicherungen. Sonntags wird zusätzlich das Repository geprüft.
- **Mögliche Ziele:** externe Platte, NAS per SFTP, S3 oder ein restic-REST-Server.
- **Überwachung:** Optional mit `stack_backup_healthcheck_url` (z. B. healthchecks.io). Du bekommst dann eine Mail, wenn ein Backup ausbleibt oder fehlschlägt.

> ⚠️ **Das restic-Passwort unbedingt auch außerhalb des Servers aufbewahren.** Ohne dieses Passwort lässt sich kein Backup wiederherstellen.

Nützliche Befehle:

```bash
sudo docker-stack-backup run
```
```bash
sudo docker-stack-backup snapshots
```
```bash
sudo systemctl list-timers docker-stack-backup.timer
```
```bash
sudo journalctl -u docker-stack-backup
```

### Wiederherstellen (Kurzfassung)

1. Neuen Server aufsetzen und **zuerst** die Daten zurückholen:
   ```bash
   sudo docker-stack-backup restic restore latest --target /
   ```
   Ist das Skript noch nicht installiert, geht es auch mit `restic -r <repo> restore latest --target /`.
2. Playbook bzw. `Docker_stack.sh` ausführen. Die wiederhergestellte `.secrets` sorgt dafür, dass die Passwörter wieder passen.
3. Datenbanken aus den Dumps einspielen. Die Ordner sind nur für root lesbar, deshalb zuerst mit `sudo -i` eine Root-Shell öffnen. Nur die Dienste einspielen, die du nutzt. Die Programme werden dabei angehalten, damit sie nicht gleichzeitig auf die Datenbank zugreifen.

   **Paperless:**
   ```bash
   docker stop paperless
   gunzip -c /opt/docker_services/backup-dumps/paperless.sql.gz | docker exec -i paperless-db psql -U paperless -d paperless
   docker start paperless
   ```
   **Immich** (ohne den Stopp lässt sich die vorhandene Datenbank nicht ersetzen):
   ```bash
   docker stop immich_server
   gunzip -c /opt/docker_services/backup-dumps/immich.sql.gz \
     | sed "s/SELECT pg_catalog.set_config('search_path', '', false);/SELECT pg_catalog.set_config('search_path', 'public, pg_catalog', true);/g" \
     | docker exec -i immich_postgres psql -U postgres -d postgres
   docker start immich_server
   ```
   Die Meldungen `current user cannot be dropped` und `role "postgres" already exists` sind dabei normal.

   **Vaultwarden:**
   ```bash
   docker stop vaultwarden
   rm -f /opt/docker_services/vaultwarden/data/db.sqlite3-wal /opt/docker_services/vaultwarden/data/db.sqlite3-shm
   cp /opt/docker_services/backup-dumps/vaultwarden.sqlite3 /opt/docker_services/vaultwarden/data/db.sqlite3
   docker start vaultwarden
   ```
   **Zentrales Login** (LLDAP mit Benutzern und Gruppen, Authelia mit den Zwei-Faktor-Geräten), nur wenn es eingerichtet ist:
   ```bash
   docker stop authelia lldap
   rm -f /opt/docker_services/lldap/users.db-wal /opt/docker_services/lldap/users.db-shm
   rm -f /opt/docker_services/authelia/db.sqlite3-wal /opt/docker_services/authelia/db.sqlite3-shm
   cp /opt/docker_services/backup-dumps/lldap.sqlite3 /opt/docker_services/lldap/users.db
   cp /opt/docker_services/backup-dumps/authelia.sqlite3 /opt/docker_services/authelia/db.sqlite3
   docker start lldap authelia
   ```
   Beide Datenbanken sind mit Schlüsseln aus `.secrets` verknüpft. Sie passen nur zusammen mit der `.secrets` aus derselben Sicherung.

Für Immich gibt es eine ausführliche Anleitung unter https://docs.immich.app/administration/backup-and-restore.

**Probier die Wiederherstellung mindestens einmal auf einem Testsystem aus.**

---

## Updates

1. Die Version in `defaults/main.yml` bzw. im Inventory hochsetzen, z. B. `stack_version_paperless: "3.6.0"`.
2. **Release-Notes lesen.** Das ist besonders bei Immich wichtig, dort gibt es öfter Änderungen, die nicht abwärtskompatibel sind.
3. Das Playbook erneut ausführen. Vorher am besten ein Backup machen mit `sudo docker-stack-backup run`.

Die Major-Version von Postgres (`stack_version_paperless_postgres`) **nicht** einfach ändern. Dafür ist eine Migration der Daten nötig.

## Betrieb und Sicherheit

### Uptime Kuma (Überwachung)

Beim ersten Aufruf legst du das Admin-Konto an. Danach richtest du für jeden Dienst einen Monitor vom Typ „HTTP(s)“ ein, mit den Adressen aus der Tabelle oben. Unter *Einstellungen → Benachrichtigungen* hinterlegst du, wohin Meldungen gehen, z. B. E-Mail, Teams oder Telegram.

**Backup überwachen:** Leg einen Monitor vom Typ **Push** an, z. B. mit einem Intervall von 25 Stunden. Trag dessen URL im Web-Installer unter *Backup → Überwachung* ein, oder setze `stack_backup_healthcheck_url`. Das Backup meldet sich dann nach jedem Lauf. Bleibt die Meldung aus oder schlägt das Backup fehl, schlägt Uptime Kuma Alarm.

### Diun (neue Versionen)

Diun prüft montags, ob es für die eingesetzten Dienste neuere Versionen gibt, und schickt dann eine E-Mail. Dafür muss der E-Mail-Versand eingerichtet sein. **Diun installiert nichts selbst.** Die Versionen bleiben fest, bis du sie im Inventory änderst (siehe [Updates](#updates)). Weitere Benachrichtigungswege wie Teams oder Telegram gehen über `stack_diun_extra_env`.

### Automatische Sicherheitsupdates

Sicherheitsupdates der Distribution werden täglich per `unattended-upgrades` eingespielt. Die Docker-Pakete sind davon ausgenommen. Ein automatischer Neustart ist ausgeschaltet. Einschalten kannst du ihn mit `stack_auto_updates_reboot: true`, der Zeitpunkt ist dann standardmäßig 04:00 Uhr.

### VPN (wg-easy)

1. **Öffentliche Adresse:** Der Server braucht eine Adresse, unter der er von außen erreichbar ist (`stack_vpn_host`). Das ist entweder eine feste IP oder ein DynDNS-Name, z. B. über die Fritzbox (MyFRITZ!) oder einen DynDNS-Dienst. Siehe auch [Feste IP](#feste-ip-was-nötig-ist-und-was-nicht).
2. **Portfreigabe:** Am Router UDP-Port **51820** auf die IP des Servers weiterleiten.
3. **Geräte anlegen:** In der VPN-Oberfläche (Benutzer `admin`) legst du pro Gerät einen Zugang an. Auf dem Handy scannst du den QR-Code mit der WireGuard-App, am PC importierst du die Konfigurationsdatei.

Über das VPN sind nur das Firmennetz und das VPN-Netz erreichbar (Split-Tunnel), der restliche Internetverkehr läuft normal. Die Einstellungen des ersten Starts änderst du später direkt in der VPN-Oberfläche.

### AdGuard Home (interner DNS)

AdGuard Home wird automatisch eingerichtet, mit dem Admin-Konto aus `.secrets`. Ist eine Domain gesetzt, zeigt `*.<domain>` intern automatisch auf den Server. Damit alle Geräte AdGuard nutzen, trägst du im **Router in den DHCP-Einstellungen die IP des Servers als DNS-Server** ein. VPN-Geräte nutzen AdGuard automatisch.

> Fällt der Server aus, funktioniert die Namensauflösung im Netz nicht mehr. Trag im Router zusätzlich einen zweiten DNS-Server ein, z. B. den Router selbst, wenn das bei deinem Router möglich ist.

### Pi-hole (Alternative zu AdGuard Home)

Wahlweise statt AdGuard Home (`stack_enable_pihole: true`, nicht beide zugleich). Das Passwort für die Weboberfläche steht als `PIHOLE_PASSWORD` in `.secrets` und auf dem Zugangsdatenblatt. Ist eine Domain gesetzt oder „HTTPS über externen Proxy“ aktiv, zeigt `*.<domain>` im Pi-hole automatisch auf den richtigen Server. Damit alle Geräte Pi-hole nutzen, trägst du im **Router die IP des Servers als DNS-Server** ein. Die Upstream-Server stellst du über `stack_pihole_upstreams` ein, Standard ist Quad9. Die Oberfläche liegt unter `/admin/`, alle Links des Stacks führen direkt dorthin. Pi-hole selbst leitet `/` nur beim Namen `pi.hole` weiter.

### HTTPS über das Werkzeug „interne-https“

Statt einer eigenen Domain im Stack kann auch das eigenständige Werkzeug [Interne HTTPS](https://github.com/areadox/intra_https) auf einem anderen Server das HTTPS übernehmen. Installation dort:

```bash
curl -fsSL https://raw.githubusercontent.com/areadox/intra_https/main/install.sh | sudo bash
```

Dann:

- Im Web-Installer bei der Domain nichts eintragen und **„HTTPS stellt ein anderer Server bereit“** ankreuzen, dazu dessen Domain angeben. Im Inventory heißt das `stack_proxy_domain` (optional `stack_proxy_ip`).
- Der Stack veröffentlicht dann unter `http://<IP>:8082/dienste.json` eine Liste seiner Dienste. Sie enthält keine Passwörter.
- In Interne HTTPS unter *Dienste* mit **„+ Hinzufügen → Aus Docker-Stack übernehmen“** einlesen. Kommen im Stack Dienste dazu, einfach erneut übernehmen.
- Beide Projekte werden **unabhängig aktualisiert** (`sudo interne-https update` bzw. `git pull` hier). Sie hängen nur über `dienste.json` zusammen, deren Format in [STACK-SCHNITTSTELLE.md](https://github.com/areadox/intra_https/blob/main/STACK-SCHNITTSTELLE.md) festgelegt ist und nur erweitert wird.

Details: [README von Interne HTTPS](https://github.com/areadox/intra_https#mit-dem-docker-stack-verbinden). Das zentrale Login braucht weiterhin eine eigene Domain im Stack.

### Zentrales Login (Authelia + LLDAP)

Mit `stack_enable_sso: true` (oder im Web-Installer unter *Betrieb & Sicherheit*) bekommen alle Mitarbeitenden **ein Firmenkonto**. Damit melden sie sich bei allen Diensten an, mit Zwei-Faktor per Authenticator-App oder Passkey.

**Voraussetzung:** Eine Domain mit Let's-Encrypt-Zertifikat (`stack_domain` und ein DNS-Anbieter mit API, also nicht `internal`). Sonst vertrauen die Dienste dem Login nicht.

| Dienst | Anbindung | Wer darf rein |
|---|---|---|
| Immich, Paperless, Vaultwarden | eigener Knopf „Mit Firmenkonto anmelden“ (OIDC) | alle Benutzer |
| Portainer, VPN-Oberfläche | eigener Knopf (OIDC) | nur Gruppe `admins` |
| Heimdall | Anmeldung vor dem Öffnen (Forward-Auth) | alle Benutzer |
| Uptime Kuma, AdGuard Home | Anmeldung vor dem Öffnen (Forward-Auth) | nur Gruppe `admins` |

**Einrichtung nach der Installation:**

1. Unter `https://login.<domain>` mit **`it-admin`** und dem Startpasswort anmelden. Das Passwort steht auf dem Zugangsdatenblatt bzw. als `SSO_ADMIN_PASSWORD` in `.secrets`. Danach Zwei-Faktor einrichten und das Passwort ändern.
2. Unter `https://benutzer.<domain>` (Anmeldung als `it-admin`) die Mitarbeitenden anlegen. Alle kommen in die Gruppe **`benutzer`**, die IT zusätzlich in **`admins`**.
3. Bei der ersten Anmeldung per Firmenkonto legen die Dienste das Konto automatisch an. Rechte innerhalb der Dienste vergibst du wie gewohnt in Paperless, Portainer usw.

**Gut zu wissen:**

- **Vaultwarden:** Das Master-Passwort bleibt nötig, weil es den Tresor verschlüsselt. Neue Benutzer lädst du weiterhin unter `/admin` ein.
- **Portainer (Community Edition):** Neu angemeldete Benutzer haben zunächst keine Rechte. Ein Admin gibt sie unter *Users* frei.
- **Notfall-Zugang:** Die lokalen Admin-Konten der Dienste bleiben erhalten (siehe Zugangsdatenblatt). Fällt das Login aus, sind Uptime Kuma, AdGuard und Heimdall gesperrt, weil sie hinter dem Login liegen. Dann `stack_enable_sso: false` setzen und das Playbook erneut ausführen, so ist der Zugriff wieder ohne Login möglich.
- **Passwort-Reset** per Mail funktioniert nur mit eingerichtetem E-Mail-Versand. Ohne ihn landen die Reset-Mails in `/opt/docker_services/authelia/notification.txt`.
- **Backup:** Die Benutzer- und Login-Datenbanken werden mitgesichert.

### Hilfeseite

Ist standardmäßig an und erreichbar unter `https://hilfe.<domain>`, ohne Domain unter `http://<IP>:8082`. Die Seite wird mit den echten Adressen des Servers erzeugt und erklärt den Mitarbeitenden:

- die Anmeldung und das Einrichten von Zwei-Faktor
- den Passwortmanager und die Bitwarden-Apps
- Paperless, die Immich-App und das VPN
- erste Hilfe bei Problemen

Mit `stack_company_name` und `stack_help_contact` (oder im Web-Installer) trägst du Firmenname und Ansprechpartner ein. Die Seite enthält **keine Passwörter** und ist deshalb ohne Anmeldung erreichbar. So hilft sie auch, wenn das Login klemmt.

In **Heimdall** legt das Playbook automatisch Kacheln für alle Dienste und die Hilfeseite an. Kacheln, die du selbst löschst oder änderst, werden nicht wieder angelegt.

### E-Mail-Versand

Optional. Wird genutzt für Update-Meldungen von Diun, Einladungen in Vaultwarden und „Passwort vergessen“ in Paperless. Du richtest ihn im Web-Installer ein (Abschnitt *E-Mail-Versand*) oder im Inventory über `stack_smtp_host`, `stack_smtp_port`, `stack_smtp_security`, `stack_smtp_username`, `stack_smtp_password`, `stack_smtp_from` und `stack_notify_email`.

---

## Hinweise zur Sicherheit

- Docker trägt veröffentlichte Ports **an `ufw` vorbei** ein. Eine ufw-Regel schützt diese Ports also nicht. Begrenze den Zugriff deshalb am Router bzw. an der Netzwerk-Firewall.
- **Zugriff von außen nur per VPN** (z. B. WireGuard oder Tailscale), keine Portfreigaben.
- Portainer hat über den Docker-Socket praktisch Root-Rechte auf dem Server. Gib den Zugang nur Admins.
- In Vaultwarden ist die Registrierung abgeschaltet. Neue Nutzer lädst du über `/admin` ein. Für Einladungs-Mails braucht es SMTP-Einstellungen, ohne die können sich eingeladene Nutzer direkt mit ihrer Adresse registrieren.
- Paperless allein reicht für eine GoBD-konforme Archivierung nicht aus. Dafür braucht es unter anderem eine Verfahrensdokumentation. Kläre das mit dem Steuerberater.

## Unterstützen

Wenn dir die Skripte helfen, freue ich mich über einen Kaffee: [ko-fi.com/areadox](https://ko-fi.com/areadox) – freiwillig und ohne Gegenleistung.

## Lizenz

Copyright (C) 2026 areadox

Dieses Repository ist freie Software: Du darfst es unter den Bedingungen der **GNU General Public License Version 3** oder (nach deiner Wahl) jeder späteren Version weitergeben und verändern. Den vollständigen Text enthält die Datei [LICENSE](LICENSE). SPDX: `GPL-3.0-or-later`.

Die Skripte werden ohne jede Gewährleistung bereitgestellt.

Die eingerichteten Programme werden nicht mitgeliefert, sondern als Docker-Images bzw. Pakete geladen und behalten ihre eigenen Lizenzen. Das gilt z. B. für Portainer, Immich, Paperless-ngx, Vaultwarden, Heimdall, Authelia, LLDAP, Caddy, Pi-hole, AdGuard Home, Uptime Kuma, Diun, wg-easy, restic und Ansible.
