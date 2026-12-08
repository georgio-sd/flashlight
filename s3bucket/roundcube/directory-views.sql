-- Copyright 2020-2026 Samson (https://github.com/georgio-sd)
-- SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
-- What Roundcube may read of PostfixAdmin's database, for the domain_directory plugin (the "Colleagues" address
-- book): active mailboxes with their address, name and domain, and active aliases with their recipients. Nothing
-- else (no passwords, quotas or settings). The views live in Roundcube's database and run with the rights of
-- their creator (root, at every boot from base.sh): Roundcube's database user gets no access to PostfixAdmin's.
-- The CalDAV server's database user reads directory_mailbox too (calendars are named after their owners).
-- An alias that is a mailbox's own address (its forwarding) and the catch-all (@domain) aren't groups.

CREATE OR REPLACE SQL SECURITY DEFINER VIEW directory_mailbox AS
    SELECT username AS email, name, domain FROM postfix.mailbox WHERE active = 1;

CREATE OR REPLACE SQL SECURITY DEFINER VIEW directory_alias AS
    SELECT a.address, a.goto, a.domain FROM postfix.alias a
    WHERE a.active = 1 AND a.address NOT LIKE '@%'
      AND NOT EXISTS (SELECT 1 FROM postfix.mailbox m WHERE m.username = a.address);
