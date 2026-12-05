#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 areadox
# Interne HTTPS ist umgezogen nach https://github.com/areadox/intra_https (/opt/intra_https).
# Dieser alte Aufruf installiert bei Bedarf die neue Version und leitet dorthin weiter.
# Einstellungen in /opt/interne-https bleiben erhalten.
set -euo pipefail
NEW=/opt/intra_https/interne-https.sh
if [[ ! -x "$NEW" ]]; then
    [[ $EUID -eq 0 ]] || { echo "Bitte mit sudo ausführen."; exit 1; }
    echo "Interne HTTPS ist umgezogen – neue Version wird installiert ..."
    curl -fsSL https://raw.githubusercontent.com/areadox/intra_https/main/install.sh -o /tmp/intra_https-install.sh
    exec bash /tmp/intra_https-install.sh --no-upgrade
fi
exec "$NEW" "$@"
