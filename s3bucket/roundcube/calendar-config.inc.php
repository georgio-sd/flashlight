<?php
// Copyright 2020-2026 Samson (https://github.com/georgio-sd)
// SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
// Flashlight's settings of the calendar plugin. base.sh writes plugins/calendar/config.inc.php at every install: the
// plugin's own defaults (config.inc.php.dist), then this file. DON'T EDIT it there.
// Your own settings go to /mnt/mailserver/etc/roundcube/custom.inc.php, which is included again at the end, so
// they win here too (a plugin's config is read after Roundcube's).

// events live on Flashlight's CalDAV server (calendars shared with mail programs and phones), reached on the
// server itself; the user's mail address and password sign in there
$config['calendar_driver'] = 'caldav';
$config['calendar_caldav_server'] = 'http://127.0.0.1:8008/dav';

// office hours (Kolab's default is 6 to 18); each user can change them in Settings > Preferences > Calendar
$config['calendar_work_start'] = 8;
$config['calendar_work_end'] = 18;

// people may invite others to meetings in a calendar shared with them that they may change: they work in it for
// its owner, whose meetings these are (the owner is the organizer, they are SENT-BY)
$config['calendar_allow_invite_shared'] = true;

if (is_file('/mnt/mailserver/etc/roundcube/custom.inc.php')) {
    include '/mnt/mailserver/etc/roundcube/custom.inc.php';
}
