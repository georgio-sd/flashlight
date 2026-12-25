<?php
// Copyright 2020-2026 Samson (https://github.com/georgio-sd)
// SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
// Flashlight's Roundcube plugin: tells Dovecot the address of the person signing in (IMAP ID "x-originating-ip",
// before the password check), which Dovecot trusts from 127.0.0.1 (login_trusted_networks in dovecot.conf). After
// failed logins Dovecot slows down that address alone, not every webmail user (all of whom come from 127.0.0.1),
// and its log names the real address.
// DON'T EDIT THIS FILE: base.sh rewrites it at every install from the Flashlight release.
class client_address extends rcube_plugin
{
    public function init()
    {
        $this->add_hook('storage_connect', [$this, 'storage_connect']);
    }

    public function storage_connect($args)
    {
        $address = rcube_utils::remote_addr();
        if ($address && filter_var($address, FILTER_VALIDATE_IP)) {
            $args['preauth_ident'] = array_merge((array) ($args['preauth_ident'] ?? []), ['x-originating-ip' => $address]);
        }
        return $args;
    }
}
