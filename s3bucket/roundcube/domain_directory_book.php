<?php
// Copyright 2020-2026 Samson (https://github.com/georgio-sd)
// SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
// The address book of the domain_directory plugin: read-only, people and groups of one mail domain, with the
// phone numbers people give for it themselves.
class domain_directory_book extends rcube_addressbook
{
    public $primary_key = 'ID';
    public $readonly = true;
    public $groups = true;
    public $coltypes = ['name' => ['limit' => 1], 'email' => ['limit' => 1, 'subtypes' => ['work']],
        'phone' => ['limit' => 2, 'subtypes' => ['mobile', 'work']]];

    // standard role addresses aren't groups of people
    private const ROLES = ['postmaster', 'abuse', 'hostmaster', 'webmaster', 'mailer-daemon', 'noreply', 'no-reply'];

    private $db;
    private $domain;
    private $filter;
    private $result;
    private $people;
    private $phones = [];
    private $aliases;

    public function __construct($db, string $user)
    {
        $this->db = $db;
        $this->domain = strtolower((string) substr((string) strrchr($user, '@'), 1));
        $this->ready = $this->domain !== '';
    }

    public function get_name()
    {
        return 'Colleagues (' . $this->domain . ')';
    }

    public function set_search_set($filter): void
    {
        $this->filter = $filter;
    }

    public function get_search_set()
    {
        return $this->filter;
    }

    public function reset(): void
    {
        $this->result = null;
        $this->filter = null;
    }

    public function set_group($group_id)
    {
        $this->group_id = $group_id ?: null;
    }

    // address => name of the domain's active mailboxes (and address => phones of those who gave any)
    private function people(): array
    {
        if ($this->people === null) {
            $this->people = [];
            $res = $this->db->query('SELECT email, name, phone_work, phone_ext, phone_mobile FROM directory_mailbox'
                . ' WHERE domain = ? ORDER BY name, email', $this->domain);
            while ($res && ($row = $this->db->fetch_assoc($res))) {
                $email = strtolower($row['email']);
                $this->people[$email] = trim((string) $row['name']);
                if ($row['phone_work'] !== null || $row['phone_ext'] !== null || $row['phone_mobile'] !== null) {
                    $this->phones[$email] = $row;
                }
            }
        }
        return $this->people;
    }

    // alias address => its recipients, for aliases with at least one recipient among the domain's mailboxes
    private function aliases(): array
    {
        if ($this->aliases === null) {
            $this->aliases = [];
            $people = $this->people();
            $res = $this->db->query('SELECT address, goto FROM directory_alias WHERE domain = ? ORDER BY address',
                $this->domain);
            while ($res && ($row = $this->db->fetch_assoc($res))) {
                $address = strtolower($row['address']);
                if (in_array(strstr($address, '@', true), self::ROLES)) {
                    continue;
                }
                $members = array_values(array_unique(array_filter(array_map(
                    fn($a) => strtolower(trim($a)), explode(',', (string) $row['goto'])))));
                if (array_intersect($members, array_keys($people))) {
                    $this->aliases[$address] = $members;
                }
            }
        }
        return $this->aliases;
    }

    private function record(string $email): array
    {
        $name = $this->people()[$email] ?? '';
        $record = ['ID' => bin2hex($email), 'name' => $name !== '' ? $name : $email, 'email:work' => [$email]];
        if (isset($this->phones[$email])) {
            $row = $this->phones[$email];
            $region = domain_directory_phone::region();
            $work = domain_directory_phone::text($row['phone_work'], $row['phone_ext'], $region);
            $mobile = domain_directory_phone::text($row['phone_mobile'], null, $region);
            if ($mobile !== '') {
                $record['phone:mobile'] = [$mobile];
            }
            if ($work !== '') {
                $record['phone:work'] = [$work];
            }
        }
        return $record;
    }

    // the addresses in view: the group's recipients or all people, narrowed by the search
    private function addresses(): array
    {
        $list = $this->group_id !== null
            ? ($this->aliases()[(string) @hex2bin($this->group_id)] ?? [])
            : array_keys($this->people());
        if (is_array($this->filter) && isset($this->filter['ids'])) {
            $list = array_values(array_intersect($list, $this->filter['ids']));
        } elseif (is_array($this->filter) && $this->filter['value'] !== '') {
            $list = array_values(array_filter($list, fn($email) => $this->matches($email)));
        }
        return $list;
    }

    private function matches(string $email): bool
    {
        $value = mb_strtolower($this->filter['value']);
        $name = mb_strtolower($this->people()[$email] ?? '');
        $mode = (int) $this->filter['mode'];
        if ($mode & rcube_addressbook::SEARCH_STRICT) {
            return $email === $value || $name === $value;
        }
        if ($mode & rcube_addressbook::SEARCH_PREFIX) {
            foreach (array_merge([$email], preg_split('/\s+/', $name)) as $word) {
                if ($word !== '' && strpos($word, $value) === 0) {
                    return true;
                }
            }
            return false;
        }
        return strpos($email, $value) !== false || strpos($name, $value) !== false;
    }

    public function list_records($cols = null, $subset = 0, $nocount = false)
    {
        $list = $this->addresses();
        usort($list, fn($a, $b) => strcasecmp($this->record($a)['name'], $this->record($b)['name']));
        $first = ($this->list_page - 1) * $this->page_size;
        $length = $subset != 0 ? abs($subset) : $this->page_size;
        if ($subset < 0) {
            $first += $this->page_size - $length;
        }
        $this->result = new rcube_result_set(count($list), $first);
        foreach (array_slice($list, $first, $length) as $email) {
            $this->result->add($this->record($email));
        }
        return $this->result;
    }

    public function search($fields, $value, $mode = 0, $select = true, $nocount = false, $required = [])
    {
        if ($fields === $this->primary_key || $fields === [$this->primary_key]) {
            $ids = is_array($value) ? $value : explode(self::SEPARATOR, (string) $value);
            $this->filter = ['ids' => array_map(fn($id) => (string) @hex2bin($id), $ids)];
        } else {
            $value = is_array($value) ? implode(' ', array_filter($value)) : (string) $value;
            $this->filter = ['value' => trim($value), 'mode' => (int) $mode];
        }
        return $select ? $this->list_records(null, 0, $nocount) : $this->count();
    }

    public function count()
    {
        return new rcube_result_set(count($this->addresses()), ($this->list_page - 1) * $this->page_size);
    }

    public function get_result()
    {
        return $this->result;
    }

    public function get_record($id, $assoc = false)
    {
        $email = (string) @hex2bin($id);
        $known = isset($this->people()[$email]);
        foreach ($this->aliases() as $members) {
            $known = $known || in_array($email, $members);
        }
        if (!$known) {
            return false;
        }
        $record = $this->record($email);
        $this->result = new rcube_result_set(1);
        $this->result->add($record);
        return $assoc ? $record : $this->result;
    }

    public function list_groups($search = null, $mode = 0)
    {
        $groups = [];
        foreach (array_keys($this->aliases()) as $address) {
            if (is_string($search) && $search !== '') {
                $search = mb_strtolower($search);
                $hit = ($mode & rcube_addressbook::SEARCH_STRICT) ? $address === $search
                    : (($mode & rcube_addressbook::SEARCH_PREFIX) ? strpos($address, $search) === 0
                    : strpos($address, $search) !== false);
                if (!$hit) {
                    continue;
                }
            }
            $groups[] = ['ID' => bin2hex($address), 'name' => $address];
        }
        return $groups;
    }

    public function get_group($group_id)
    {
        $address = (string) @hex2bin($group_id);
        return isset($this->aliases()[$address]) ? ['ID' => $group_id, 'name' => $address] : null;
    }

    // how many people a group has
    public function group_size($group_id): int
    {
        return count($this->aliases()[(string) @hex2bin($group_id)] ?? []);
    }

    public function get_record_groups($id)
    {
        $email = (string) @hex2bin($id);
        $groups = [];
        foreach ($this->aliases() as $address => $members) {
            if (in_array($email, $members)) {
                $groups[bin2hex($address)] = $address;
            }
        }
        return $groups;
    }
}

// Phone numbers with Google's libphonenumber (in the calendar's libraries): a number is kept in its international
// form (E.164, "+12125550123"), a work extension or internal number apart, and shown in the national form when it
// is of the server's country (directory_phone_region in the Roundcube config), in the international one otherwise.
class domain_directory_phone
{
    public static function available(): bool
    {
        return class_exists('libphonenumber\PhoneNumberUtil');
    }

    public static function region(): string
    {
        return strtoupper((string) rcmail::get_instance()->config->get('directory_phone_region', 'US'));
    }

    // [E.164 or null, extension or null] of what the user typed; an empty field gives [null, null]. With
    // $internal (the work phone) an extension may follow the number, and 2-6 digits alone are an internal number.
    // Throws InvalidArgumentException with the reason, for the user.
    public static function parse(string $input, string $region, bool $internal): array
    {
        $input = trim(preg_replace('/\s+/u', ' ', $input));
        if ($input === '') {
            return [null, null];
        }
        if ($internal && preg_match('/^\d{2,6}$/', $input)) {
            return [null, $input];
        }
        $util = libphonenumber\PhoneNumberUtil::getInstance();
        try {
            $number = $util->parse($input, $region);
        } catch (libphonenumber\NumberParseException $e) {
            throw new InvalidArgumentException('this is not a phone number');
        }
        if (!$util->isValidNumber($number)) {
            throw new InvalidArgumentException('there is no such number; a number of another country needs "+" and its'
                . ' country code');
        }
        $ext = (string) $number->getExtension();
        if ($ext !== '' && !$internal) {
            throw new InvalidArgumentException('an extension is only for the work phone');
        }
        if (strlen($ext) > 10) {
            throw new InvalidArgumentException('the extension is too long');
        }
        return [$util->format($number, libphonenumber\PhoneNumberFormat::E164), $ext !== '' ? $ext : null];
    }

    // the number as people read it: "(212) 555-0123 ext. 205", "+44 7911 123456", "ext. 205" (internal)
    public static function text(?string $e164, ?string $ext, string $region): string
    {
        $ext = (string) $ext;
        if ((string) $e164 === '') {
            return $ext !== '' ? 'ext. ' . $ext : '';
        }
        if (!self::available()) {
            return $e164 . ($ext !== '' ? ' ext. ' . $ext : '');
        }
        $util = libphonenumber\PhoneNumberUtil::getInstance();
        try {
            $number = $util->parse($e164, $region);
        } catch (libphonenumber\NumberParseException $e) {
            return $e164 . ($ext !== '' ? ' ext. ' . $ext : '');
        }
        if ($ext !== '') {
            $number->setExtension($ext);
        }
        return $util->format($number, $util->getRegionCodeForNumber($number) === $region
            ? libphonenumber\PhoneNumberFormat::NATIONAL : libphonenumber\PhoneNumberFormat::INTERNATIONAL);
    }
}
