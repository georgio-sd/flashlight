<?php
// Copyright 2020-2026 Samson (https://github.com/georgio-sd)
// SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
// Flashlight's Roundcube plugin: a read-only address book of the user's own mail domain. People are the domain's
// active mailboxes, groups are its aliases (PostfixAdmin), read through two views in Roundcube's database
// (directory_mailbox, directory_alias) that show only addresses, names and alias recipients.
// DON'T EDIT THIS FILE: base.sh rewrites it at every boot from the Flashlight release.
class domain_directory extends rcube_plugin
{
    public $task = 'mail|addressbook|calendar';
    public const ID = 'domain';

    public function init()
    {
        $this->add_hook('addressbooks_list', [$this, 'address_sources']);
        $this->add_hook('addressbook_get', [$this, 'get_address_book']);
        // in the suggestions of the mail and calendar participant fields
        $rcmail = rcmail::get_instance();
        $sources = (array) $rcmail->config->get('autocomplete_addressbooks', 'sql');
        if (!in_array(self::ID, $sources)) {
            $sources[] = self::ID;
            $rcmail->config->set('autocomplete_addressbooks', $sources);
        }
    }

    public function address_sources($p)
    {
        $book = $this->book();
        if ($book->ready) {
            $p['sources'][self::ID] = ['id' => self::ID, 'name' => $book->get_name(), 'readonly' => true,
                'groups' => true, 'autocomplete' => true];
        }
        return $p;
    }

    public function get_address_book($p)
    {
        if ($p['id'] === self::ID) {
            $p['instance'] = $this->book();
        }
        return $p;
    }

    private function book()
    {
        require_once __DIR__ . '/domain_directory_book.php';
        $rcmail = rcmail::get_instance();
        return new domain_directory_book($rcmail->db, (string) $rcmail->get_user_name());
    }
}
