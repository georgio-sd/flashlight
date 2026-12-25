-- Copyright 2020-2026 Samson (https://github.com/georgio-sd)
-- SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
-- The database of Flashlight's CalDAV server (caldav): SabreDAV 4.7.1's tables for principals, calendars and
-- properties (its examples/sql/mysql.*.sql, as they are), and the sign-in cache of caldav-server.php.
-- base.sh runs this file at every install: every table is created only if it is missing.
-- Wider than Sabre's: the fields that hold a mail address or a principal (principals/<address>), so that any valid
-- address fits (Sabre has 80 and 100 bytes); and an event's file name and UID (Sabre has 200 bytes): Outlook's
-- CalDav Synchronizer names a meeting Outlook took from an invitation letter after its GlobalAppointmentID, with the
-- organizer's UID inside (230 bytes and more), and a longer name failed the whole save (500, again at every sync).
-- The ALTER TABLE lines at the end widen them in a database made before (a no-op once done).

CREATE TABLE IF NOT EXISTS calendarobjects (
    id INT(11) UNSIGNED NOT NULL PRIMARY KEY AUTO_INCREMENT,
    calendardata MEDIUMBLOB,
    uri VARBINARY(1024),
    calendarid INTEGER UNSIGNED NOT NULL,
    lastmodified INT(11) UNSIGNED,
    etag VARBINARY(32),
    size INT(11) UNSIGNED NOT NULL,
    componenttype VARBINARY(8),
    firstoccurence INT(11) UNSIGNED,
    lastoccurence INT(11) UNSIGNED,
    uid VARBINARY(1024),
    UNIQUE(calendarid, uri),
    INDEX calendarid_time (calendarid, firstoccurence)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS calendars (
    id INTEGER UNSIGNED NOT NULL PRIMARY KEY AUTO_INCREMENT,
    synctoken INTEGER UNSIGNED NOT NULL DEFAULT '1',
    components VARBINARY(21)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS calendarinstances (
    id INTEGER UNSIGNED NOT NULL PRIMARY KEY AUTO_INCREMENT,
    calendarid INTEGER UNSIGNED NOT NULL,
    principaluri VARBINARY(275),
    access TINYINT(1) NOT NULL DEFAULT '1' COMMENT '1 = owner, 2 = read, 3 = readwrite',
    displayname VARCHAR(100),
    uri VARBINARY(200),
    description TEXT,
    calendarorder INT(11) UNSIGNED NOT NULL DEFAULT '0',
    calendarcolor VARBINARY(10),
    timezone TEXT,
    transparent TINYINT(1) NOT NULL DEFAULT '0',
    share_href VARBINARY(275),
    share_displayname VARCHAR(100),
    share_invitestatus TINYINT(1) NOT NULL DEFAULT '2' COMMENT '1 = noresponse, 2 = accepted, 3 = declined, 4 = invalid',
    UNIQUE(principaluri, uri),
    UNIQUE(calendarid, principaluri),
    UNIQUE(calendarid, share_href)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS calendarchanges (
    id INT(11) UNSIGNED NOT NULL PRIMARY KEY AUTO_INCREMENT,
    uri VARBINARY(1024) NOT NULL,
    synctoken INT(11) UNSIGNED NOT NULL,
    calendarid INT(11) UNSIGNED NOT NULL,
    operation TINYINT(1) NOT NULL,
    INDEX calendarid_synctoken (calendarid, synctoken)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS calendarsubscriptions (
    id INT(11) UNSIGNED NOT NULL PRIMARY KEY AUTO_INCREMENT,
    uri VARBINARY(200) NOT NULL,
    principaluri VARBINARY(275) NOT NULL,
    source TEXT,
    displayname VARCHAR(100),
    refreshrate VARCHAR(10),
    calendarorder INT(11) UNSIGNED NOT NULL DEFAULT '0',
    calendarcolor VARBINARY(10),
    striptodos TINYINT(1) NULL,
    stripalarms TINYINT(1) NULL,
    stripattachments TINYINT(1) NULL,
    lastmodified INT(11) UNSIGNED,
    UNIQUE(principaluri, uri)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS schedulingobjects (
    id INT(11) UNSIGNED NOT NULL PRIMARY KEY AUTO_INCREMENT,
    principaluri VARBINARY(275),
    calendardata MEDIUMBLOB,
    uri VARBINARY(1024),
    lastmodified INT(11) UNSIGNED,
    etag VARBINARY(32),
    size INT(11) UNSIGNED NOT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS principals (
    id INTEGER UNSIGNED NOT NULL PRIMARY KEY AUTO_INCREMENT,
    uri VARBINARY(275) NOT NULL,
    email VARBINARY(255),
    displayname VARCHAR(255),
    UNIQUE(uri)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS groupmembers (
    id INTEGER UNSIGNED NOT NULL PRIMARY KEY AUTO_INCREMENT,
    principal_id INTEGER UNSIGNED NOT NULL,
    member_id INTEGER UNSIGNED NOT NULL,
    UNIQUE(principal_id, member_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS propertystorage (
    id INT UNSIGNED NOT NULL PRIMARY KEY AUTO_INCREMENT,
    path VARBINARY(1024) NOT NULL,
    name VARBINARY(100) NOT NULL,
    valuetype INT UNSIGNED,
    value MEDIUMBLOB,
    UNIQUE KEY path_property (path(600), name(100))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- caldav-server.php: the calendars shared with a user that got their color of the palette (once, at the user's
-- first sign-in after the share; the user's own choice of color stays)
CREATE TABLE IF NOT EXISTS flashlight_shares_colored (
    instance_id INTEGER UNSIGNED NOT NULL PRIMARY KEY
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- caldav-server.php: each version of a meeting that only answers made (the version before -> after): of the
-- organizer's meeting by an attendee's answer, of an attendee's copy by the others' answers; so a program's change
-- or answer to a version from before those answers can still be taken; kept 30 days
CREATE TABLE IF NOT EXISTS flashlight_answer_versions (
    object_id INTEGER UNSIGNED NOT NULL,
    etag_before VARBINARY(32) NOT NULL,
    etag_after VARBINARY(32) NOT NULL,
    created INT UNSIGNED NOT NULL,
    PRIMARY KEY (object_id, etag_before)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- caldav-server.php: a good password check is remembered for a few minutes (an HMAC, never the password)
CREATE TABLE IF NOT EXISTS flashlight_auth_cache (
    username VARBINARY(255) NOT NULL PRIMARY KEY,
    mac BINARY(32) NOT NULL,
    expires INT UNSIGNED NOT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- caldav-server.php: a failed sign-in (an HMAC of the address, name and password) is reported once in 10 minutes
CREATE TABLE IF NOT EXISTS flashlight_auth_failures (
    mac BINARY(32) NOT NULL PRIMARY KEY,
    expires INT UNSIGNED NOT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Databases made before 1.5 had Sabre's 200 bytes for an event's file name and UID (see the top)
ALTER TABLE calendarobjects MODIFY uri VARBINARY(1024), MODIFY uid VARBINARY(1024);
ALTER TABLE calendarchanges MODIFY uri VARBINARY(1024) NOT NULL;
ALTER TABLE schedulingobjects MODIFY uri VARBINARY(1024);
