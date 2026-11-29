#!/bin/bash
# Copyright 2020-2026 Samson (https://github.com/georgio-sd)
# SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
#
# Flashlight 1.1 -> 1.2. Roundcube runs in its own PHP-FPM pool as the webmail user (1.1: apache), so the folders
# it writes to on EFS change owner. base.sh has made the user before this runs; a new install sets the owner itself.
chown -R webmail:webmail /mnt/mailserver/www/webmail/temp /mnt/mailserver/www/webmail/logs
