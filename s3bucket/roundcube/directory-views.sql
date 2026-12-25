-- Copyright 2020-2026 Samson (https://github.com/georgio-sd)
-- SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
-- What Roundcube may read of PostfixAdmin's database, for the domain_directory plugin (the "Colleagues" address
-- book): active mailboxes with their address, name, domain and phones, and active aliases with their recipients.
-- Nothing else (no passwords, quotas or settings). The views live in Roundcube's database and run with the rights of
-- their creator (root, at every install from base.sh): Roundcube's database user gets no access to PostfixAdmin's.
-- The CalDAV server's database user reads directory_mailbox too (calendars are named after their owners).
-- An alias that is a mailbox's own address (its forwarding) and the catch-all (@domain) aren't groups.
-- calendar_known_address lets the CalDAV server tell whether a user knows the organizer of an invitation from
-- outside: the addresses the user wrote to or trusts (collected by Roundcube) and those of the user's contacts
-- (a contact's field may hold several addresses).
-- directory_phone holds the phone numbers users give for the book themselves (Settings > Preferences > Phone
-- numbers): international form (E.164), work extension or internal number apart. Its rows go with their Roundcube
-- user. directory_mailbox shows them next to the mailbox.

CREATE TABLE IF NOT EXISTS directory_phone (
    user_id int(10) UNSIGNED NOT NULL,
    work varchar(20) DEFAULT NULL,
    work_ext varchar(10) DEFAULT NULL,
    mobile varchar(20) DEFAULT NULL,
    PRIMARY KEY (user_id),
    CONSTRAINT directory_phone_user_id_fk FOREIGN KEY (user_id) REFERENCES users (user_id)
        ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE OR REPLACE SQL SECURITY DEFINER VIEW directory_mailbox AS
    SELECT m.username AS email, m.name, m.domain, p.work AS phone_work, p.work_ext AS phone_ext,
        p.mobile AS phone_mobile
    FROM postfix.mailbox m
    LEFT JOIN users u ON u.username = m.username
    LEFT JOIN directory_phone p ON p.user_id = u.user_id
    WHERE m.active = 1;

CREATE OR REPLACE SQL SECURITY DEFINER VIEW directory_alias AS
    SELECT a.address, a.goto, a.domain FROM postfix.alias a
    WHERE a.active = 1 AND a.address NOT LIKE '@%'
      AND NOT EXISTS (SELECT 1 FROM postfix.mailbox m WHERE m.username = a.address);

CREATE OR REPLACE SQL SECURITY DEFINER VIEW calendar_known_address AS
    SELECT u.username AS user, c.email FROM collected_addresses c JOIN users u ON u.user_id = c.user_id
    UNION ALL
    SELECT u.username AS user, c.email FROM contacts c JOIN users u ON u.user_id = c.user_id WHERE c.del = 0;
