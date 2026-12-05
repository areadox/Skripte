#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 areadox
"""Interne HTTPS ist umgezogen nach https://github.com/areadox/intra_https.

Diese Datei leitet nur noch weiter, damit ein bereits eingerichteter
Pi-hole-Abgleich (systemd: interne-https-sync) nach dem Umzug weiterläuft.
"""
import os
import sys

NEW = "/opt/intra_https/app/web.py"
if os.path.exists(NEW):
    os.execv(sys.executable, [sys.executable, NEW] + sys.argv[1:])
sys.exit("Interne HTTPS ist umgezogen. Neu installieren (Einstellungen bleiben erhalten):\n"
         "  curl -fsSL https://raw.githubusercontent.com/areadox/intra_https/main/install.sh | sudo bash")
