<?php
// Copyright 2020-2026 Samson (https://github.com/georgio-sd)
// SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
// Flashlight's Roundcube plugin: a read-only address book of the user's own mail domain. People are the domain's
// active mailboxes, groups are its aliases (PostfixAdmin), read through two views in Roundcube's database
// (directory_mailbox, directory_alias) that show only addresses, names, phones and alias recipients. Users give
// their own work and mobile numbers for it in Settings > Preferences > Phone numbers (table directory_phone).
// DON'T EDIT THIS FILE: base.sh rewrites it at every boot from the Flashlight release.
class domain_directory extends rcube_plugin
{
    public $task = 'mail|addressbook|calendar|settings';
    public const ID = 'domain';
    private const SECTION = 'phones';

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
        // the user's own phone numbers (needs the phone library, which comes with the calendar's libraries)
        if ($rcmail->task === 'settings' && domain_directory_phone::available()) {
            $this->add_hook('preferences_sections_list', [$this, 'phone_section']);
            $this->add_hook('preferences_list', [$this, 'phone_form']);
            $this->add_hook('preferences_save', [$this, 'phone_save']);
            // the section's icon in Elastic's list: a handset, as the skin draws the others (Font Awesome)
            if ($rcmail->output instanceof rcmail_output_html) {
                $rcmail->output->add_header(html::tag('style', [],
                    '.listing.iconized tr.' . self::SECTION . ' > td.section:before { content: "\f879"; }'));
            }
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

    public function phone_section($p)
    {
        $p['list'][self::SECTION] = ['id' => self::SECTION, 'section' => 'Phone numbers'];
        return $p;
    }

    public function phone_form($p)
    {
        if ($p['section'] !== self::SECTION) {
            return $p;
        }
        $rcmail = rcmail::get_instance();
        $row = $this->phones($rcmail);
        $region = domain_directory_phone::region();
        $fields = [
            'mobile' => ['Mobile phone', domain_directory_phone::text($row['mobile'] ?? null, null, $region),
                'Your colleagues see these numbers in the address book "' . $this->book()->get_name() . '", in the'
                . ' webmail and on their phones. A number without "+" and a country code is taken as a number of '
                . $region . '.'],
            'work' => ['Work phone', domain_directory_phone::text($row['work'] ?? null, $row['work_ext'] ?? null, $region),
                'An extension goes after the number with "ext" or "x": (212) 555-0123 ext 205. An internal number'
                . ' (2-6 digits) can stand alone: 205.'],
        ];
        $options = [];
        foreach ($fields as $name => [$title, $value, $hint]) {
            $input = new html_inputfield(['name' => '_phone_' . $name, 'id' => 'rcmfd_phone_' . $name, 'size' => 30,
                'maxlength' => 40, 'type' => 'tel', 'autocomplete' => 'off']);
            $options[$name] = ['title' => html::label('rcmfd_phone_' . $name, rcube::Q($title)),
                'content' => $input->show($value) . html::div('hint', rcube::Q($hint))];
        }
        $p['blocks']['main'] = ['name' => rcube::Q('Phone numbers for colleagues'), 'options' => $options];
        return $p;
    }

    public function phone_save($p)
    {
        if ($p['section'] !== self::SECTION) {
            return $p;
        }
        $region = domain_directory_phone::region();
        try {
            [$mobile] = domain_directory_phone::parse(
                (string) rcube_utils::get_input_string('_phone_mobile', rcube_utils::INPUT_POST), $region, false);
        } catch (InvalidArgumentException $e) {
            return ['abort' => true, 'result' => false, 'message' => 'Mobile phone: ' . $e->getMessage()] + $p;
        }
        try {
            [$work, $work_ext] = domain_directory_phone::parse(
                (string) rcube_utils::get_input_string('_phone_work', rcube_utils::INPUT_POST), $region, true);
        } catch (InvalidArgumentException $e) {
            return ['abort' => true, 'result' => false, 'message' => 'Work phone: ' . $e->getMessage()] + $p;
        }
        $rcmail = rcmail::get_instance();
        $user_id = $rcmail->user->ID;
        if ($work === null && $work_ext === null && $mobile === null) {
            $rcmail->db->query('DELETE FROM directory_phone WHERE user_id = ?', $user_id);
        } else {
            $rcmail->db->query('INSERT INTO directory_phone (user_id, work, work_ext, mobile) VALUES (?, ?, ?, ?)'
                . ' ON DUPLICATE KEY UPDATE work = VALUES(work), work_ext = VALUES(work_ext), mobile = VALUES(mobile)',
                $user_id, $work, $work_ext, $mobile);
        }
        if ($rcmail->db->is_error()) {
            return ['abort' => true, 'result' => false] + $p;
        }
        $p['prefs'] = [];
        return $p;
    }

    private function phones(rcmail $rcmail): array
    {
        $res = $rcmail->db->query('SELECT work, work_ext, mobile FROM directory_phone WHERE user_id = ?',
            $rcmail->user->ID);
        return ($res && ($row = $rcmail->db->fetch_assoc($res))) ? $row : [];
    }

    private function book()
    {
        $rcmail = rcmail::get_instance();
        return new domain_directory_book($rcmail->db, (string) $rcmail->get_user_name());
    }
}

require_once __DIR__ . '/domain_directory_book.php';
