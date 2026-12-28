<?php
// Copyright 2020-2026 Samson (https://github.com/georgio-sd)
// SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
// Flashlight's settings of the libkolab plugin (used by the calendar). base.sh writes
// plugins/libkolab/config.inc.php at every install: the plugin's own defaults (config.inc.php.dist), then this file.
// DON'T EDIT it there. Your own settings go to /mnt/mailserver/etc/roundcube/custom.inc.php, which is included
// again at the end, so they win here too.

// people's busy times (the calendar's availability and "find a time"), from Flashlight's CalDAV server
$config['kolab_freebusy_server'] = 'http://127.0.0.1:8008/dav/freebusy';
// users share their calendars with chosen people (the "Sharing" tab of a calendar)
$config['kolab_dav_sharing'] = 'sharing';
// the user's main calendar, which the CalDAV server makes at the first sign-in (calendars/<address>/default): first in
// the list, the one new events go to, can't be taken off the list (libkolab's own rule is Cyrus's ".../Default")
$config['kolab_dav_default_folder_regex'] = '~/calendars/[^/]+/default/?$~';

if (is_file('/mnt/mailserver/etc/roundcube/custom.inc.php')) {
    include '/mnt/mailserver/etc/roundcube/custom.inc.php';
}
