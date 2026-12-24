# Interne HTTPS – moved

[🇩🇪 Deutsch](README.md) · 🇬🇧 English

The tool is now a project of its own: **https://github.com/areadox/intra_https**

```bash
curl -fsSL https://raw.githubusercontent.com/areadox/intra_https/main/install.sh | sudo bash
```

After that, `sudo interne-https` opens the management interface and `sudo interne-https update` fetches the latest version.

**Existing installation** under `/opt/skripte/interne-https`: run the command above or simply call
`sudo /opt/skripte/interne-https/interne-https.sh` as before. The new version is then installed automatically.
Settings, certificates and the Pi-hole synchronisation are kept.

Together with the Docker stack: see the [README of the stack](../README.en.md#https-via-the-tool-interne-https) and
[STACK-SCHNITTSTELLE.en.md](https://github.com/areadox/intra_https/blob/main/STACK-SCHNITTSTELLE.en.md).
