<?php
// Copyright 2020-2026 Samson (https://github.com/georgio-sd)
// SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
/**
 * Flashlight overrides for PostfixAdmin 4.
 * DON'T EDIT THIS FILE: base.sh rewrites it at every install from the Flashlight release, so upgrades can
 * change it. Your own settings go to /mnt/mailserver/etc/postfixadmin/custom.php, included at the end.
 * Only settings that differ from PostfixAdmin's own config.inc.php are listed here;
 * everything else keeps the upstream default. For example, encrypt = php_crypt stores
 * mailbox passwords as bcrypt ($2y$) hashes, which Dovecot reads through
 * default_pass_scheme = CRYPT (old md5crypt $1$ hashes keep working too).
 * Values in curly braces are filled in by base.sh.
 */
$CONF['configured'] = true;
$CONF['setup_password'] = '{setup_password}';

$CONF['database_type'] = 'mysqli';
$CONF['database_host'] = 'localhost';
$CONF['database_user'] = 'postfix';
$CONF['database_password'] = '{database_password}';
$CONF['database_name'] = 'postfix';

// The sender of PostfixAdmin's own mail (welcome mail of a new mailbox, broadcast, Send Email): the server's own
// postmaster, not the admin's outside address (replies still reach the admin: postmaster@ forwards there)
$CONF['admin_email'] = 'postmaster@{maindomain}';

// Aliases created with every new domain: postmaster@ is required for any mail domain (RFC 5321),
// abuse@ receives spam complaints about this server. Others (hostmaster@, webmaster@...) are added by hand if needed.
$CONF['default_aliases'] = array(
    'abuse' => '{admin_email}',
    'postmaster' => '{admin_email}',
);

// Mail lives in /mnt/mailserver/mail/<domain>/<user@domain>/ (matches Dovecot's mail_location)
$CONF['domain_path'] = 'YES';
$CONF['domain_in_mailbox'] = 'YES';

// No default limits for new domains; quotas are on and counted in MB
$CONF['aliases'] = '0';
$CONF['mailboxes'] = '0';
$CONF['maxquota'] = '0';
$CONF['domain_quota_default'] = '0';
$CONF['quota'] = 'YES';
$CONF['quota_multiplier'] = '1048576';

$CONF['footer_text'] = 'Return to https://{admindomain}/padmin/';
$CONF['footer_link'] = 'https://{admindomain}/padmin/';

// Mailbox passwords: at least 12 characters, with a digit, an upper case and a lower case letter. All rules are in
// one check, so the form names them all at once (PostfixAdmin shows only the first failed rule). A new mailbox
// whose password fields are left empty gets a random 12-character password, shown once after creation; on edit,
// empty fields keep the password as it is.
$CONF['generate_password'] = 'YES';
$CONF['password_validation'] = array(
    'flashlight' => function ($password) {
        return mb_strlen($password) >= 12 && preg_match('/[0-9]/', $password)
            && preg_match('/[A-Z]/', $password) && preg_match('/[a-z]/', $password) ? ''
            : 'Password needs at least 12 characters, with at least one digit, one upper case and one lower case letter. For a new mailbox, leave it empty to get a random one.';
    },
);

// Your own settings (read last, so they win): /mnt/mailserver/etc/postfixadmin/custom.php
// It is never changed by Flashlight upgrades; set values there as in this file, e.g. $CONF['page_size'] = '50';
if (is_file('/mnt/mailserver/etc/postfixadmin/custom.php')) {
    include '/mnt/mailserver/etc/postfixadmin/custom.php';
}
