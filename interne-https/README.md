# Interne HTTPS – umgezogen

🇩🇪 Deutsch · [🇬🇧 English](README.en.md)

Das Werkzeug ist jetzt ein eigenes Projekt: **https://github.com/areadox/intra_https**

```bash
curl -fsSL https://raw.githubusercontent.com/areadox/intra_https/main/install.sh | sudo bash
```

Danach öffnet `sudo interne-https` die Verwaltung, `sudo interne-https update` holt die neueste Version.

**Bestehende Installation** unter `/opt/skripte/interne-https`: den Befehl oben ausführen oder einfach wie bisher
`sudo /opt/skripte/interne-https/interne-https.sh` aufrufen. Die neue Version wird dann automatisch installiert.
Einstellungen, Zertifikate und der Pi-hole-Abgleich bleiben erhalten.

Zusammen mit dem Docker-Stack: siehe [README des Stacks](../README.md#https-über-das-werkzeug-interne-https) und
[STACK-SCHNITTSTELLE.md](https://github.com/areadox/intra_https/blob/main/STACK-SCHNITTSTELLE.md).
