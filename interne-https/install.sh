#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 areadox
# Interne HTTPS ist umgezogen nach https://github.com/areadox/intra_https
# Dieser alte Link leitet auf den neuen Installer weiter (Optionen werden durchgereicht).
set -euo pipefail
curl -fsSL https://raw.githubusercontent.com/areadox/intra_https/main/install.sh -o /tmp/intra_https-install.sh
exec bash /tmp/intra_https-install.sh "$@"
