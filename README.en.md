# Docker stack for small companies

[🇩🇪 Deutsch](README.md) · 🇬🇧 English

> **Only need internal HTTPS?** The standalone tool [Interne HTTPS](https://github.com/areadox/intra_https/blob/main/README.en.md) (separate repository) makes devices such as NAS, printers or Proxmox available at `https://name.intern.firma.de` without the rest of the stack.

> The web installer, the terminal prompts and the help page are currently in German. This guide gives the German labels with the English meaning in brackets. `firma.de` stands for your company's domain in all examples.

Uses Ansible to set up these services on a Debian or Ubuntu server:

| Service | Purpose | without a domain | with a domain |
|---|---|---|---|
| Portainer | Docker management | `https://<IP>:9443` | `https://portainer.<domain>` |
| Immich | Photos/videos | `http://<IP>:2283` | `https://fotos.<domain>` |
| Paperless-ngx | Document archive | `http://<IP>:8000` | `https://dokumente.<domain>` |
| Vaultwarden | Password manager | `https://<IP>:8443` | `https://vault.<domain>` |
| Heimdall | Start page | `http://<IP>:8081` | `https://start.<domain>` |

**Operation and security:**

| Service | Purpose | without a domain | with a domain | Default |
|---|---|---|---|---|
| Uptime Kuma | Monitoring, reports outages | `http://<IP>:3001` | `https://status.<domain>` | on |
| Diun | reports new versions by e-mail | – | – | on |
| Automatic security updates | operating system updates | – | – | on |
| VPN (wg-easy) | access while away | `https://<IP>:51821` | `https://vpn.<domain>` | off |
| AdGuard Home | internal DNS with ad filter | `http://<IP>:3000` | `https://dns.<domain>` | off |
| Pi-hole | internal DNS with ad filter (alternative to AdGuard) | `http://<IP>:8090/admin` | `https://pihole.<domain>/admin` | off |
| Central login (Authelia + LLDAP) | one company account with two-factor for all services | – | `https://login.<domain>`, `https://benutzer.<domain>` | off |
| Help page | guide for staff, tiles in Heimdall | `http://<IP>:8082` | `https://hilfe.<domain>` | on |

In addition:

- **Fixed versions**: All images are pinned to a version; `:latest` is not used anywhere. Updates only happen when you change the version.
- **Daily backup** with [restic](https://restic.net): database dumps and all data, encrypted and with retention rules.
- **Internal HTTPS** with a real Let's Encrypt certificate if the company has a domain. It uses the DNS challenge, so no port has to be reachable from the internet.
- **Passwords** are generated automatically and stored in `/opt/docker_services/.secrets`. They are reused in later runs.

Individual services can be switched off or on, e.g. with `stack_enable_immich: false` or `stack_enable_wg_easy: true`.

---

## Quick start

On a freshly installed Debian or Ubuntu server, as a user with sudo rights:

**With one command.** It updates the system, installs git, fetches the repository to `/opt/docker-stack-setup` and starts the web installer:

```bash
curl -fsSL https://raw.githubusercontent.com/areadox/Skripte/main/install.sh | sudo bash
```

A link to the web installer then appears in the terminal. Open it in the browser of another device on the same network.

If you prefer the terminal prompts to the browser:

```bash
curl -fsSL https://raw.githubusercontent.com/areadox/Skripte/main/install.sh | sudo bash -s -- --terminal
```

> A command of the form `curl … | sudo bash` runs a script from the internet with root rights. If you want to read it first, download it, look at it and then start it:
> ```bash
> curl -fsSLO https://raw.githubusercontent.com/areadox/Skripte/main/install.sh && less install.sh
> ```
> ```bash
> sudo bash install.sh
> ```

**Or step by step:**

1. Update the system:
   ```bash
   sudo apt update && sudo apt full-upgrade -y
   ```
2. Install git:
   ```bash
   sudo apt install -y git
   ```
3. Fetch the repository:
   ```bash
   git clone https://github.com/areadox/Skripte.git
   ```
   ```bash
   cd Skripte
   ```
4. Start the installer, in the browser:
   ```bash
   sudo ./Docker_stack.sh --web
   ```
   or with prompts in the terminal:
   ```bash
   sudo ./Docker_stack.sh
   ```

If the system update installed a new kernel, restart the server once after the installation (`sudo reboot`). The services then start automatically.

---

## Hardware requirements

| | without Immich | with Immich |
|---|---|---|
| **CPU** | 2 cores (4 recommended) | 4 cores (4 or more recommended) |
| **RAM** | 4 GB (8 GB recommended) | 8 GB (12–16 GB recommended) |
| **RAM for operation and security** | approx. 0.3 GB extra | approx. 0.3 GB extra |
| **RAM for the central login** | approx. 0.1 GB extra | approx. 0.1 GB extra |
| **Storage for system and images** | 25 GB | 45 GB |
| **Storage for data** | extra: documents | extra: documents, photos and videos |

- **Operating system:** Debian 12/13 or Ubuntu 22.04/24.04, 64-bit in each case (amd64 or arm64).
- **CPU type for VMs:** On amd64, Immich's machine learning image needs at least the instruction set **x86-64-v2**. In Proxmox, set the CPU type to `host` or `x86-64-v2-AES`, for example, not `kvm64`.
- **SSD recommended,** especially for the databases. The Immich database must never be on a network share.
- **Ubuntu with LVM:** The installer often uses only part of the disk. Free up the rest with `lvextend -r -l +100%FREE /dev/ubuntu-vg/ubuntu-lv`.
- **Backup target:** It should be at least 1.5 times as large as the data and be on a different device (external disk, NAS or cloud).

**Where the figures come from:**
- **Immich** needs at least 6 GB RAM and 2 cores according to the [official documentation](https://docs.immich.app/install/requirements); 8 GB and 4 cores are recommended.
- **Paperless** needs about 1–2 GB of additional RAM and briefly a lot of CPU for text recognition (OCR).
- **Portainer, Vaultwarden, Heimdall and Caddy** together need less than 1 GB RAM.
- **The images** need about 15 GB for Immich and 4 GB for Paperless on first download. Add a reserve and the operating system. The playbook checks the free space before downloading.

---

## Option 1: One server, install directly on it

```bash
git clone https://github.com/areadox/Skripte.git
```
```bash
cd Skripte
```
```bash
sudo ./Docker_stack.sh
```

### Setup in the browser (web installer)

```bash
sudo ./Docker_stack.sh --web
```

A link with an access code appears in the terminal, e.g. `https://192.168.1.10:8888/?token=…`. Open it in the browser of another device on the same network. The browser warns once about the self-signed certificate; that is normal here.

In the form you choose the services, optionally a domain and DNS provider, and the backup target. The storage space required is shown immediately. After clicking **Install** you see the progress live. At the end, the page shows the addresses, the credentials and the backup password for you to note down.

**Print / save as PDF** gives you a one-page **credentials sheet** for the safe. It contains all addresses and passwords, the backup target and backup password, short restore instructions and fields for storage location and signature.

- The installer can only be reached with the access code and only runs during setup. It ends with **Close installer** or after 60 minutes of inactivity.
- It writes the same `ansible/inventory/local.yml` as the terminal prompts. The two methods are therefore interchangeable.
- Later changes: start `--web` again. Stored credentials are kept if you leave the fields empty. An existing backup password is never changed.
- Different port: `sudo ./Docker_stack.sh --web --port 9999`

### Setup in the terminal

Without `--web`, the script asks for the settings in the terminal on first start:

- IP address of the server
- which services are to be installed
- optionally a domain for internal HTTPS, with DNS provider and credentials
- backup target; the backup password is generated automatically if you wish

The answers are stored in `ansible/inventory/local.yml`. You can change them there by hand later or have them asked again with `sudo ./Docker_stack.sh --setup`. Later starts install or update without asking.

The script installs Ansible in `/opt/docker-stack-ansible` and runs the playbook locally. `sudo ./Docker_stack.sh --check --diff` shows you beforehand what would change. This only works once the stack has been installed. The central login, the AdGuard setup and the Heimdall tiles are not checked.

### Language

The installers, the help page, the final overview and the names of the Heimdall tiles are available in German and English.

- **Terminal:** the language of the system is used. To choose it yourself: `sudo ./Docker_stack.sh --lang en` or `--lang de` (as the first option).
- **Browser:** the language of the browser is used. You can switch at the top right of the page.
- The choice is stored in the inventory as `stack_language: en` or `de`. An existing setup without this entry stays German.
- Addresses such as `https://fotos.<domain>` and the group `benutzer` are the same in both languages.
- The detailed log of the playbook is in German.

## Option 2: One or more servers via Ansible from the admin PC

Requirements: Ansible version 2.16 or later and SSH access with sudo rights to the server.

```bash
cd ansible
```
```bash
ansible-galaxy collection install -r requirements.yml
```
```bash
mkdir -p inventory/group_vars/docker_stack && cp examples/hosts.yml inventory/hosts.yml && cp examples/vault.yml inventory/group_vars/docker_stack/vault.yml
```

Adjust `inventory/hosts.yml` and `vault.yml`. Then encrypt the vault file:

```bash
ansible-vault encrypt inventory/group_vars/docker_stack/vault.yml
```
```bash
ansible-playbook site.yml --ask-vault-pass
```

The folder `ansible/inventory/` is excluded via `.gitignore` so that no credentials end up in the repository.

You will find all settings with explanations (in German) in [`ansible/roles/docker_stack/defaults/main.yml`](ansible/roles/docker_stack/defaults/main.yml).

---

## Fixed IP: what is needed and what is not

| | Must it be fixed? |
|---|---|
| **Internal IP of the server** (e.g. `192.168.1.10`) | **yes**, via a reservation in the router. Not needed with a domain and automatic DNS update, except for AdGuard. |
| Public IP of the connection, for internal HTTPS | no |
| Public IP of the connection, for the VPN | no, but then a dynamic DNS name |

**Internal IP of the server:** It is part of the addresses without a domain, the DNS entry `*.<domain>`, the AdGuard DNS, the services' connection to the login, the help page and the Heimdall tiles. If the router assigns a different IP via DHCP, nothing can be reached any more. Therefore reserve the IP **for the server in the router**:
- **Fritzbox:** *Heimnetz → Netzwerk → Gerät bearbeiten → "Diesem Netzwerkgerät immer die gleiche IPv4-Adresse zuweisen"* (Home Network → Network → edit device → "Always assign this network device the same IPv4 address")
- **Other routers:** "DHCP reservation" or "static mapping"

Alternatively, set a fixed IP directly on the server, on Ubuntu with netplan. If the server gets its IP via DHCP, installer and playbook warn you. If the IP has changed after all: run the installer again, enter the new IP and adjust the DNS entry.

**Without a fixed internal IP, with a domain and DNS API:** Switch on the **automatic DNS update** (`stack_dns_auto_update: true` or in the web installer under *Internes HTTPS* (Internal HTTPS)). Then:
- A small service (`dyndns`) checks the server's IP on the network every 5 minutes.
- It automatically points `*.<domain>` to it at the DNS provider, using the same API token as for the certificate.
- It creates the entry itself on first start, so you do not have to create a DNS entry by hand.
- The services reach the central login internally via a Docker name instead of the IP.

This way, all addresses `https://…<domain>` keep working even after the IP changes. After a change it can take up to 10 minutes until the devices use the new IP (check interval plus DNS cache).

*Limitations:*
- **AdGuard Home** still needs a fixed IP because the devices address it as a DNS server by IP.
- **Without a domain** (access via `https://<IP>:<Port>`) a fixed IP is still required.
- The zone at the DNS provider is derived from the domain: for `intern.firma.de` it is `firma.de`. For domains such as `firma.co.uk`, set `stack_dns_zone: firma.co.uk`.
- The API token needs the right to **edit** DNS entries of the zone. It needs this for the certificate anyway.
- To check: `sudo docker logs dyndns`

**Public IP, internal HTTPS:** The certificate is obtained via the **DNS challenge**. Let's Encrypt does not contact the server, so neither a port forwarding nor a fixed public IP is needed. This also works on DSL or cable connections with a changing IP and behind DS-Lite or CGNAT.

**Public IP, VPN:** While away, the devices need an address that always points to the current connection. Without a fixed IP, use a **dynamic DNS name**, e.g. MyFRITZ! or deSEC. Behind DS-Lite or CGNAT, i.e. without your own public IPv4, the VPN does not work. In that case a business connection or a switch to "dual stack" with your provider can help, for example.

---

## Internal HTTPS with a company domain

Example: The company owns `firma.de`, and the services are to be available under `*.intern.firma.de`.

1. **Create a DNS entry:** `*.intern.firma.de` as an A record pointing to the server's LAN IP, e.g. `192.168.1.10`. This can be done in the public DNS or in the internal DNS or router. A private IP in the public DNS is not a problem because it cannot be reached from outside.
2. **Create an API token with the DNS provider.** It only needs the right to edit DNS entries of the zone.
3. **Enter it in the inventory:**
   ```yaml
   stack_domain: intern.firma.de
   stack_dns_provider: cloudflare
   stack_dns_credentials:
     CF_API_TOKEN: "{{ vault_cf_api_token }}"
   stack_acme_email: it@firma.de
   ```

Caddy then obtains a **wildcard certificate** from Let's Encrypt and renews it automatically. Because it is a wildcard certificate, the individual service names do not appear in the public certificate logs. The individual ports are closed and everything runs via port 443.

| `stack_dns_provider` | Credentials required (`stack_dns_credentials`) |
|---|---|
| `cloudflare` | `CF_API_TOKEN` |
| `hetzner` | `HETZNER_API_TOKEN` (API token of a project in the **Hetzner Console**, read & write; DNS zone created there) |
| `ionos` | `IONOS_API_TOKEN` (format `prefix.secret`) |
| `netcup` | `NETCUP_CUSTOMER_NUMBER`, `NETCUP_API_KEY`, `NETCUP_API_PASSWORD` |
| `desec` | `DESEC_TOKEN` |
| `internal` | none. Caddy uses its own CA, whose root certificate has to be installed on all devices. |

**Routers with DNS rebind protection (e.g. Fritzbox):** Many routers block DNS answers that point to private IPs such as `192.168.x.x`. The addresses then do not resolve on the network even though the DNS entry is correct. Therefore enter the domain as an exception. Fritzbox: *Heimnetz → Netzwerk → Netzwerkeinstellungen → DNS-Rebind-Schutz → Hostnamen-Ausnahmen* (Home Network → Network → Network Settings → DNS Rebind Protection → Host name exceptions), and enter e.g. `intern.firma.de` there.

**Providers without a DNS API** (e.g. Strato): use `internal`. Alternatively you can move the domain to a supported DNS provider (Cloudflare is free).

### More services with HTTPS (NAS, printers, router …)

Via the same Caddy, **other devices and programs on the network** can also get an HTTPS address:

- **with a domain:** `https://<subdomain>.<domain>`, e.g. `https://nas.intern.firma.de`, with the same wildcard certificate
- **without a domain:** `https://<IP-of-the-server>:<Port>`, e.g. `https://192.168.1.10:9001`, with the certificate of the stack's own CA

If you wish, you also get a **tile in Heimdall**, an **entry on the help page** and, if the central login is active, **login protection** (all users or admins only).

**In the web installer** (`sudo ./Docker_stack.sh --web`, section *More services with HTTPS*) you create, change or remove services. The address at which the service will be available is shown immediately as a preview. When you save, everything is set up again. The other settings remain unchanged.

**Or add them in the inventory**, e.g. in `ansible/inventory/local.yml`:

```yaml
          stack_extra_services:
            - title: NAS
              url: https://192.168.1.20:5001   # address of the device on the network
              subdomain: nas                   # with a domain
              port: 9001                       # without a domain
              insecure: true                   # device has a self-signed certificate
              login: admins                    # none | users | admins (only with the central login)
              description: File storage
            - title: Office printer
              url: http://192.168.1.30
              port: 9002
              rewrite_host: true               # if the page does not load otherwise
            - title: Proxmox
              url: https://192.168.1.5:8006    # Proxmox host
              subdomain: proxmox
              port: 9003
              insecure: true                   # Proxmox has a self-signed certificate
              login: admins                    # optional: company account in front of it as well
```

Then run `sudo ./Docker_stack.sh`. It is faster if only proxy, login, help page and tiles are to be updated:

```bash
sudo ./Docker_stack.sh --tags stack,sso,help,heimdall
```

**Notes:**
- The device's address must be reachable from the server. Use a fixed IP or a name the server can resolve, not `localhost`.
- **With a domain**, no separate DNS entry per device is needed: the wildcard entry `*.<domain>` covers all subdomains.
- **Without a domain**, the ports `9001`, `9002` and so on are opened. The installer rejects ports that are already in use.
- If you delete a service, it is removed from Caddy and from the login. A Heimdall tile that has already been created stays and can be deleted in Heimdall.

---

## Backup

- **When:** Daily at 02:30 via a systemd timer. A missed run is made up for.
- **What:** Consistent dumps of the Paperless and Immich databases and of the Vaultwarden SQLite database. Plus the complete folder `/opt/docker_services` with documents, photos, configuration and `.secrets`.
- **Retention:** 7 daily, 4 weekly and 12 monthly backups. On Sundays the repository is checked as well.
- **Possible targets:** external disk, NAS via SFTP, S3 or a restic REST server.
- **Monitoring:** Optional with `stack_backup_healthcheck_url` (e.g. healthchecks.io). You then get an e-mail if a backup is missing or fails.

> ⚠️ **Be sure to keep the restic password outside the server as well.** No backup can be restored without this password.

Useful commands:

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

### Restoring (short version)

1. Set up a new server and retrieve the data **first**:
   ```bash
   sudo docker-stack-backup restic restore latest --target /
   ```
   If the script is not installed yet, `restic -r <repo> restore latest --target /` works too.
2. Run the playbook or `Docker_stack.sh`. The restored `.secrets` makes sure that the passwords match again.
3. Import the databases from the dumps. Only root can read the folders, so open a root shell with `sudo -i` first. Import only the services you use. The programs are stopped while you do this so that they do not access the database at the same time.

   **Paperless:**
   ```bash
   docker stop paperless
   gunzip -c /opt/docker_services/backup-dumps/paperless.sql.gz | docker exec -i paperless-db psql -U paperless -d paperless
   docker start paperless
   ```
   **Immich** (the existing database cannot be replaced without stopping it):
   ```bash
   docker stop immich_server
   gunzip -c /opt/docker_services/backup-dumps/immich.sql.gz \
     | sed "s/SELECT pg_catalog.set_config('search_path', '', false);/SELECT pg_catalog.set_config('search_path', 'public, pg_catalog', true);/g" \
     | docker exec -i immich_postgres psql -U postgres -d postgres
   docker start immich_server
   ```
   The messages `current user cannot be dropped` and `role "postgres" already exists` are normal here.

   **Vaultwarden:**
   ```bash
   docker stop vaultwarden
   rm -f /opt/docker_services/vaultwarden/data/db.sqlite3-wal /opt/docker_services/vaultwarden/data/db.sqlite3-shm
   cp /opt/docker_services/backup-dumps/vaultwarden.sqlite3 /opt/docker_services/vaultwarden/data/db.sqlite3
   docker start vaultwarden
   ```
   **Central login** (LLDAP with users and groups, Authelia with the two-factor devices), only if it is set up:
   ```bash
   docker stop authelia lldap
   rm -f /opt/docker_services/lldap/users.db-wal /opt/docker_services/lldap/users.db-shm
   rm -f /opt/docker_services/authelia/db.sqlite3-wal /opt/docker_services/authelia/db.sqlite3-shm
   cp /opt/docker_services/backup-dumps/lldap.sqlite3 /opt/docker_services/lldap/users.db
   cp /opt/docker_services/backup-dumps/authelia.sqlite3 /opt/docker_services/authelia/db.sqlite3
   docker start lldap authelia
   ```
   Both databases are tied to keys from `.secrets`. They only work together with the `.secrets` from the same backup.

For Immich there are detailed instructions at https://docs.immich.app/administration/backup-and-restore.

**Try out the restore at least once on a test system.**

---

## Updates

1. Increase the version in `defaults/main.yml` or in the inventory, e.g. `stack_version_paperless: "3.6.0"`.
2. **Read the release notes.** This is especially important for Immich, which more often has changes that are not backwards compatible.
3. Run the playbook again. It is best to make a backup first with `sudo docker-stack-backup run`.

Do **not** simply change the major version of Postgres (`stack_version_paperless_postgres`). That requires a migration of the data.

## Operation and security

### Uptime Kuma (monitoring)

You create the admin account the first time you open it. Then set up a monitor of type "HTTP(s)" for each service, using the addresses from the table above. Under *Settings → Notifications* you define where messages go, e.g. e-mail, Teams or Telegram.

**Monitoring the backup:** Create a monitor of type **Push**, e.g. with an interval of 25 hours. Enter its URL in the web installer under *Backup → Überwachung* (Monitoring), or set `stack_backup_healthcheck_url`. The backup then reports after every run. If the report is missing or the backup fails, Uptime Kuma raises the alarm.

### Diun (new versions)

On Mondays, Diun checks whether there are newer versions of the services in use and then sends an e-mail. E-mail sending must be set up for this. **Diun does not install anything itself.** The versions stay fixed until you change them in the inventory (see [Updates](#updates)). Other notification channels such as Teams or Telegram are possible via `stack_diun_extra_env`.

### Automatic security updates

The distribution's security updates are installed daily via `unattended-upgrades`. The Docker packages are excluded. Automatic restart is switched off. You can switch it on with `stack_auto_updates_reboot: true`; the default time is then 04:00.

### VPN (wg-easy)

1. **Public address:** The server needs an address at which it can be reached from outside (`stack_vpn_host`). This is either a fixed IP or a dynamic DNS name, e.g. via the Fritzbox (MyFRITZ!) or a dynamic DNS service. See also [Fixed IP](#fixed-ip-what-is-needed-and-what-is-not).
2. **Port forwarding:** On the router, forward UDP port **51820** to the server's IP.
3. **Create devices:** In the VPN interface (user `admin`), create an access for each device. On a phone, scan the QR code with the WireGuard app; on a PC, import the configuration file.

Only the company network and the VPN network can be reached via the VPN (split tunnel); all other internet traffic takes its normal route. You later change the settings from the first start directly in the VPN interface.

### AdGuard Home (internal DNS)

AdGuard Home is set up automatically, with the admin account from `.secrets`. If a domain is set, `*.<domain>` automatically points to the server internally. To make all devices use AdGuard, enter the **server's IP as the DNS server in the router's DHCP settings**. VPN devices use AdGuard automatically.

> If the server fails, name resolution on the network no longer works. Enter a second DNS server in the router as well, e.g. the router itself, if your router allows it.

### Pi-hole (alternative to AdGuard Home)

Can be used instead of AdGuard Home (`stack_enable_pihole: true`, not both at once). The password for the web interface is stored as `PIHOLE_PASSWORD` in `.secrets` and is on the credentials sheet. If a domain is set or "HTTPS über externen Proxy" (HTTPS via external proxy) is active, `*.<domain>` in Pi-hole automatically points to the right server. To make all devices use Pi-hole, enter the **server's IP as the DNS server in the router**. You set the upstream servers via `stack_pihole_upstreams`; the default is Quad9. The interface is at `/admin/`, and all links in the stack lead straight there. Pi-hole itself only redirects `/` for the name `pi.hole`.

### HTTPS via the tool "interne-https"

Instead of a domain in the stack itself, the standalone tool [Interne HTTPS](https://github.com/areadox/intra_https/blob/main/README.en.md) on another server can also take care of HTTPS. Installation there:

```bash
curl -fsSL https://raw.githubusercontent.com/areadox/intra_https/main/install.sh | sudo bash
```

Then:

- In the web installer, leave the domain empty and tick **"Another server provides HTTPS"**, and enter that server's domain. In the inventory this is called `stack_proxy_domain` (optionally `stack_proxy_ip`).
- The stack then publishes a list of its services at `http://<IP>:8082/dienste.json`. It contains no passwords.
- In Internal HTTPS, under *Services*, read it in with **"+ Add → Import from Docker stack"**. If services are added to the stack, simply import them again.
- Both projects are **updated independently** (`sudo interne-https update` or `git pull` here). They are only connected through `dienste.json`, whose format is defined in [STACK-SCHNITTSTELLE.en.md](https://github.com/areadox/intra_https/blob/main/STACK-SCHNITTSTELLE.en.md) and will only be extended.

Details: [README of Interne HTTPS](https://github.com/areadox/intra_https/blob/main/README.en.md). The central login still needs its own domain in the stack.

### Central login (Authelia + LLDAP)

With `stack_enable_sso: true` (or in the web installer under *Betrieb & Sicherheit* (Operation & security)), all staff get **one company account**. They use it to sign in to all services, with two-factor via an authenticator app or passkey.

**Requirement:** A domain with a Let's Encrypt certificate (`stack_domain` and a DNS provider with an API, i.e. not `internal`). Otherwise the services do not trust the login.

| Service | Connection | Who may enter |
|---|---|---|
| Immich, Paperless, Vaultwarden | own button "Mit Firmenkonto anmelden" (Sign in with company account) (OIDC) | all users |
| Portainer, VPN interface | own button (OIDC) | group `admins` only |
| Heimdall | sign-in before opening (forward auth) | all users |
| Uptime Kuma, AdGuard Home | sign-in before opening (forward auth) | group `admins` only |

**Setup after installation:**

1. Sign in at `https://login.<domain>` with **`it-admin`** and the initial password. The password is on the credentials sheet or stored as `SSO_ADMIN_PASSWORD` in `.secrets`. Then set up two-factor and change the password.
2. Create the staff at `https://benutzer.<domain>` (signed in as `it-admin`). Everyone goes into the group **`benutzer`**, and IT additionally into **`admins`**.
3. On first sign-in with the company account, the services create the account automatically. You assign rights within the services as usual in Paperless, Portainer and so on.

**Good to know:**

- **Vaultwarden:** The master password is still needed because it encrypts the vault. You still invite new users under `/admin`.
- **Portainer (Community Edition):** Newly signed-in users have no rights at first. An admin grants them access under *Users*.
- **Emergency access:** The local admin accounts of the services are kept (see the credentials sheet). If the login fails, Uptime Kuma, AdGuard and Heimdall are locked because they are behind the login. In that case set `stack_enable_sso: false` and run the playbook again; access is then possible without the login.
- **Password reset** by e-mail only works if e-mail sending is set up. Without it, the reset e-mails end up in `/opt/docker_services/authelia/notification.txt`.
- **Backup:** The user and login databases are included in the backup.

### Help page

Is on by default and available at `https://hilfe.<domain>`, without a domain at `http://<IP>:8082`. The page is generated with the server's real addresses and explains to staff:

- signing in and setting up two-factor
- the password manager and the Bitwarden apps
- Paperless, the Immich app and the VPN
- first aid for problems

With `stack_company_name` and `stack_help_contact` (or in the web installer) you enter the company name and contact person. The page contains **no passwords** and can therefore be opened without signing in. This way it also helps when the login is stuck.

In **Heimdall**, the playbook automatically creates tiles for all services and the help page. Tiles you delete or change yourself are not created again.

### Sending e-mail

Optional. Used for Diun's update messages, invitations in Vaultwarden and "forgotten password" in Paperless. You set it up in the web installer (section *Sending email*) or in the inventory via `stack_smtp_host`, `stack_smtp_port`, `stack_smtp_security`, `stack_smtp_username`, `stack_smtp_password`, `stack_smtp_from` and `stack_notify_email`.

---

## Security notes

- Docker adds published ports **bypassing `ufw`**. A ufw rule therefore does not protect these ports. Restrict access at the router or the network firewall instead.
- **Access from outside only via VPN** (e.g. WireGuard or Tailscale), no port forwarding.
- Through the Docker socket, Portainer has practically root rights on the server. Give access to admins only.
- Registration is switched off in Vaultwarden. You invite new users via `/admin`. Invitation e-mails need SMTP settings; without them, invited users can register directly with their address.
- Paperless alone is not enough for archiving in compliance with GoBD (the German rules for digital bookkeeping). Among other things, this requires process documentation. Clarify this with your tax adviser.

## Support

If the scripts help you, I'd appreciate a coffee: [ko-fi.com/areadox](https://ko-fi.com/areadox) – voluntary, no strings attached.

## Licence

Copyright (C) 2026 areadox

This repository is free software: you may redistribute and modify it under the terms of the **GNU General Public License version 3** or (at your option) any later version. The full text is in the file [LICENSE](LICENSE). SPDX: `GPL-3.0-or-later`.

The scripts are provided without any warranty.

The programs that are set up are not included but downloaded as Docker images or packages, and keep their own licences. This applies, for example, to Portainer, Immich, Paperless-ngx, Vaultwarden, Heimdall, Authelia, LLDAP, Caddy, Pi-hole, AdGuard Home, Uptime Kuma, Diun, wg-easy, restic and Ansible.
