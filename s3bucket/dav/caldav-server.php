<?php
// Copyright 2020-2026 Samson (https://github.com/georgio-sd)
// SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
// Flashlight's CalDAV server (SabreDAV), at https://<mail domain>/dav/ for mail programs and phones, and at
// http://127.0.0.1:8008/dav for the webmail calendar. Runs in its own PHP-FPM pool as the dav user.
// DON'T EDIT THIS FILE: base.sh rewrites it at every install from the Flashlight release.
//
// - Users sign in with their mail address and mail password, checked by Dovecot (an IMAP login on 127.0.0.1); a
//   good check is remembered for 10 minutes, so phones that sync often don't log in to Dovecot at every request.
//   Failed sign-ins are written to logs/auth.log with the client's address (the fail2ban jail dav-auth).
// - A user's principal and first calendar are created at the first sign-in. That calendar is named after its
//   owner (the mailbox's name in PostfixAdmin, or the address before the @) and follows a change of that name,
//   until the user gives it a name of its own.
// - Users share their calendars with people of the same mail domain, read or read-write (the Kolab calendar's
//   "sharing" mode, draft-pot-webdav-resource-sharing); people are found only in the user's own domain. A shared
//   calendar is reported with its owner and gets the owner's color of a palette; mail programs see the owner in
//   its name ("Name (address)", or "Calendar name, Name (address)"), the webmail shows it by itself.
// - In a shared calendar, events marked private are shown to the others as "Busy" (only their time), and so are
//   confidential ones to those who may only read it; such an event can't be changed by them, and a program's
//   "Busy" copy never goes over the real event.
// - Meetings are scheduled by the server (RFC 6638): invited people of the domain find a meeting in their calendar
//   at once, waiting for their answer; the answers update the organizer's meeting. A mailbox that never signed in
//   gets its calendar when it is first invited. Copies in the users' scheduling inboxes go after 30 days.
//   A change of a meeting's time sets the answers back to "waiting", and the organizer's change made on a phone
//   that hadn't synced the latest answers yet is taken with those answers (logs/meetings.log). Meetings of Outlook
//   with CalDav Synchronizer, which sends its letters itself, are scheduled by the server for colleagues only.
// - Work in a calendar of someone else that the user may change is done for its owner (an assistant's work): its
//   meetings are the owner's (the owner is their organizer, the user SENT-BY), invitations, changes and answers go
//   out as the owner, and the answers come back to the owner's meeting.
// - Changes made in mail programs and phones reach people outside the domain by letter (iMIP), sent with the
//   user's own sign-in on port 587 (logs/imip.log); the webmail sends its own letters. Their answers, and
//   invitations of people outside, go into the calendar when such a letter is delivered (FlashlightLetters; the
//   admin's switches in /mnt/mailserver/etc/calendar/custom.ini).
// - Mail programs and phones get a read-only address book "Colleagues (<domain>)" (CardDAV): the people of the
//   user's own mail domain with the phone numbers they gave in the webmail, so a phone suggests them as attendees.
// - /dav/freebusy/<address>.ifb gives a person's busy times, without titles, to users of the same domain (the
//   CalConnect "Freebusy Read URL" the Kolab calendar asks for).

use Sabre\HTTP\RequestInterface;
use Sabre\HTTP\ResponseInterface;

require __DIR__ . '/vendor/autoload.php';
// the database password and the key of the sign-in cache (written by base.sh, readable by the dav user only)
$cfg = require __DIR__ . '/config.php';

$pdo = new PDO('mysql:unix_socket=/var/lib/mysql/mysql.sock;dbname=caldav;charset=utf8mb4', 'caldav', $cfg['db_pass'],
    [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]);

// People are found (for sharing, meetings and programs' searches) only in the signed-in user's own mail domain.
// A mailbox of that domain that never signed in gets its principal and first calendar when it is first needed:
// a meeting it is invited to, or a calendar shared with it.
class FlashlightPrincipals extends Sabre\DAVACL\PrincipalBackend\PDO
{
    // the user's own first calendar: blue, without a name of its own (named after its owner, FlashlightNames)
    public const OWN_COLOR = '#1E88E5';

    public ?string $domain = null;
    public ?Sabre\CalDAV\Backend\PDO $calendars = null;

    // the principal and first calendar of a mailbox, if they aren't there yet
    public function provision(string $email): void
    {
        $uri = 'principals/' . $email;
        $this->pdo->prepare('INSERT IGNORE INTO principals (uri, email, displayname) VALUES (?, ?, ?)')
            ->execute([$uri, $email, $email]);
        if ($this->calendars && !$this->calendars->getCalendarsForUser($uri)) {
            $this->calendars->createCalendar($uri, 'default', ['{http://apple.com/ns/ical/}calendar-color' => self::OWN_COLOR]);
        }
    }

    // an active mailbox (the webmail's directory view lists only those)
    public function active_mailbox(string $email): bool
    {
        $mailbox = $this->pdo->prepare('SELECT 1 FROM roundcube.directory_mailbox WHERE email = ?');
        $mailbox->execute([strtolower($email)]);
        return (bool) $mailbox->fetchColumn();
    }

    private function in_domain(?string $address): bool
    {
        return $this->domain !== null && $address !== null && strtolower((string) strrchr($address, '@')) === $this->domain;
    }

    public function findByUri($uri, $principalPrefix)
    {
        if (stripos($uri, 'mailto:') === 0 && !$this->in_domain(substr($uri, 7))) {
            return null;
        }
        $found = parent::findByUri($uri, $principalPrefix);
        // an active mailbox of the domain gets its principal and first calendar here when it has none yet (people
        // search makes principals without a calendar): its first meeting or share needs them
        if (stripos($uri, 'mailto:') === 0 && $this->active_mailbox(substr($uri, 7))) {
            $email = strtolower(substr($uri, 7));
            $this->provision($email);
            $found = 'principals/' . $email;
        }
        return $found !== null && $this->in_domain($found) ? $found : null;
    }

    // Programs' people search (the iPad's "Invitees", for example) looks through all active mailboxes of the
    // user's domain, by address and by name, not only those that have a principal already; a mailbox found gets
    // its principal (named after the person; its calendar only comes with its first meeting or share)
    public function searchPrincipals($prefixPath, array $searchProperties, $test = 'allof')
    {
        $found = array_filter(parent::searchPrincipals($prefixPath, $searchProperties, $test), fn($uri) => $this->in_domain($uri));
        $values = array_filter(array_map(fn($v) => trim(preg_replace('/^mailto:/i', '', (string) $v)), $searchProperties), 'strlen');
        if ($this->domain === null || $prefixPath !== 'principals' || !$values) {
            return array_values($found);
        }
        $match = implode($test === 'anyof' ? ' OR ' : ' AND ', array_fill(0, count($values), '(email LIKE ? OR name LIKE ?)'));
        $args = [substr($this->domain, 1)];
        foreach ($values as $value) {
            $like = '%' . addcslashes($value, '%_\\') . '%';
            array_push($args, $like, $like);
        }
        $mailboxes = $this->pdo->prepare("SELECT email, name FROM roundcube.directory_mailbox WHERE domain = ? AND ($match)
            ORDER BY name, email LIMIT 50");
        $mailboxes->execute($args);
        $add = $this->pdo->prepare('INSERT INTO principals (uri, email, displayname) VALUES (?, ?, ?)
            ON DUPLICATE KEY UPDATE displayname = VALUES(displayname)');
        foreach ($mailboxes->fetchAll(PDO::FETCH_ASSOC) as $mailbox) {
            $email = strtolower($mailbox['email']);
            $uri = 'principals/' . $email;
            $add->execute([$uri, $email, trim((string) $mailbox['name']) !== '' ? trim($mailbox['name']) : $email]);
            $found[] = $uri;
        }
        return array_values(array_unique($found));
    }
}

// A person's principal (name and address) can be read by the signed-in people of the same mail domain, so that
// programs can show the people their search finds (Sabre's default: only by the person itself)
class FlashlightUserPrincipal extends Sabre\CalDAV\Principal\User
{
    public function getACL()
    {
        $acl = parent::getACL();
        $domain = $this->principalBackend instanceof FlashlightPrincipals ? $this->principalBackend->domain : null;
        $email = strtolower((string) ($this->principalProperties['{http://sabredav.org/ns}email-address'] ?? ''));
        if ($domain !== null && $email !== '' && strtolower((string) strrchr($email, '@')) === $domain) {
            $acl[] = ['privilege' => '{DAV:}read', 'principal' => '{DAV:}authenticated', 'protected' => true];
        }
        return $acl;
    }
}

class FlashlightPrincipalCollection extends Sabre\CalDAV\Principal\Collection
{
    public function getChildForPrincipal(array $principalInfo)
    {
        return new FlashlightUserPrincipal($this->principalBackend, $principalInfo);
    }
}

// Meeting letters (iMIP) to people the server can't deliver to: outside the user's domain or on other mail servers.
// Only for changes made in mail programs and phones (not on the webmail's port 8008: the webmail sends its own
// letters). A letter goes from the user's own address, signed in to the server's sending port (587) with the user's
// own address and password, as any letter the user sends; it carries the meeting as text/calendar, which mail
// programs show as an invitation (or answer, or cancellation). Each letter is logged in logs/imip.log.
// Also an answer letter to a colleague whose meeting was made in Outlook, besides the answer the server puts into
// their meeting: Outlook shows the attendees' answers only from answer letters (CalDav Synchronizer doesn't bring
// them), and phones answer without letters. Not for answers from Outlook itself or the webmail: they send their own.
class FlashlightImip
{
    public static ?array $login = null;
    public static ?PDO $pdo = null;
    public static ?FlashlightNames $names = null;

    // Outlook's meetings: CalDav Synchronizer gives them Outlook's meeting ID as the UID
    private const OUTLOOK_UID = '040000008200E00074C5B7101A82E008';

    public static function schedule(Sabre\VObject\ITip\Message $message): void
    {
        $status = (string) $message->scheduleStatus;
        $for_outlook = strtoupper((string) $message->method) === 'REPLY' && strncmp($status, '1.2', 3) === 0
            && strncasecmp((string) $message->uid, self::OUTLOOK_UID, strlen(self::OUTLOOK_UID)) === 0
            && strncasecmp((string) ($_SERVER['HTTP_USER_AGENT'] ?? ''), 'CalDavSynchronizer/', 19) !== 0;
        if (($_SERVER['SERVER_PORT'] ?? '') === '8008' || (strncmp($status, '3.7', 3) !== 0 && !$for_outlook) || !$message->significantChange
            || stripos((string) $message->sender, 'mailto:') !== 0 || stripos((string) $message->recipient, 'mailto:') !== 0
            || self::$login === null) {
            return;
        }
        $from = strtolower(substr($message->sender, 7));
        $to = substr($message->recipient, 7);
        if (($from !== self::$login[0] && !self::works_for(self::$login[0], $from)) || !preg_match('/^[^\s<>@]+@[^\s<>@]+$/', $to)) {
            return;
        }
        $event = $message->message->VEVENT ?? null;
        $summary = $event && isset($event->SUMMARY) ? (string) $event->SUMMARY : 'Meeting';
        $subject = match (strtoupper($message->method)) {
            'CANCEL' => 'Cancelled: ' . $summary,
            'REPLY' => self::answer($message) . ': ' . $summary,
            default => ($event && (int) (string) ($event->SEQUENCE ?? 0) > 0 ? 'Updated invitation: ' : 'Invitation: ') . $summary,
        };
        $text = $subject . "\r\n";
        if ($event && isset($event->DTSTART)) {
            $text .= 'When: ' . $event->DTSTART->getDateTime()->format('l, F j, Y, H:i T') . "\r\n";
        }
        if ($event && isset($event->LOCATION) && (string) $event->LOCATION !== '') {
            $text .= 'Where: ' . $event->LOCATION . "\r\n";
        }
        $text .= 'Organizer: ' . ($event && isset($event->ORGANIZER) ? substr((string) $event->ORGANIZER, 7) : $from) . "\r\n";
        foreach ($message->message->select('VEVENT') as $part) {      // (what programs and their server tell each other)
            foreach ([...$part->select('ORGANIZER'), ...$part->select('ATTENDEE')] as $person) {
                unset($person['SCHEDULE-AGENT'], $person['SCHEDULE-STATUS']);
            }
            // (an invitation accepted in Outlook from its letter: the organizer knows it only by its own UID)
            if (strtoupper($message->method) === 'REPLY' && ($uid = FlashlightMeetings::wrapped_uid((string) $part->UID)) !== null) {
                $part->UID = $uid;
            }
        }
        $boundary = 'flashlight-' . bin2hex(random_bytes(12));
        // the sender's name: as the program wrote it, else from PostfixAdmin (an iPhone writes none, or the address)
        $name = trim((string) $message->senderName);
        if ($name === '' || strcasecmp($name, $from) === 0) {
            $name = self::$names?->person($from) ?? '';
        }
        $name = $name === '' ? '' : (preg_match('/[^\x20-\x7e]/', $name) ? self::header($name)
            : '"' . addcslashes($name, '"\\') . '"') . ' ';
        $headers = [
            'From: ' . $name . '<' . $from . '>',
            ...($from !== self::$login[0] ? ['Sender: <' . self::$login[0] . '>'] : []),
            'To: <' . $to . '>',
            'Subject: ' . self::header($subject),
            'Date: ' . date('r'),
            'Message-ID: <' . bin2hex(random_bytes(16)) . strrchr($from, '@') . '>',
            'MIME-Version: 1.0',
            'Content-Type: multipart/alternative; boundary="' . $boundary . '"',
        ];
        $data = implode("\r\n", $headers) . "\r\n\r\n"
            . '--' . $boundary . "\r\nContent-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n"
            . chunk_split(base64_encode($text)) . '--' . $boundary . "\r\n"
            . 'Content-Type: text/calendar; charset=UTF-8; method=' . strtoupper($message->method) . "\r\n"
            . "Content-Transfer-Encoding: base64\r\n\r\n" . chunk_split(base64_encode($message->message->serialize()))
            . '--' . $boundary . "--\r\n";
        // the envelope is the user's own (the mail server takes only the signed-in user's address there)
        $error = self::send(self::$login[0], self::$login[1], self::$login[0], $to, $data);
        if (!$for_outlook) {                                   // (delivered here already: that status stays)
            $message->scheduleStatus = $error === null ? '1.1;Sent by mail' : '5.1;Could not send the letter';
        }
        @file_put_contents(__DIR__ . '/logs/imip.log', sprintf("%s %s %s from %s to %s: %s\n", date('Y-m-d H:i:s'),
            strtoupper($message->method), preg_replace('/[^\x20-\x7e]/', '?', substr($summary, 0, 60)), $from, $to,
            ($error ?? 'sent') . ($for_outlook ? ' (also delivered here; for Outlook, which shows answers from letters)' : '')),
            FILE_APPEND | LOCK_EX);
    }

    // whether the user may change a calendar of this person (works in it for them: FlashlightSchedule)
    private static function works_for(string $user, string $person): bool
    {
        $shared = self::$pdo?->prepare("SELECT 1 FROM calendarinstances s
            JOIN calendarinstances o ON o.calendarid = s.calendarid AND o.access = 1
            WHERE s.principaluri = ? AND s.access = 3 AND o.principaluri = ? LIMIT 1");
        $shared?->execute(['principals/' . $user, 'principals/' . $person]);
        return (bool) $shared?->fetchColumn();
    }

    private static function answer(Sabre\VObject\ITip\Message $message): string
    {
        foreach ($message->message->VEVENT->ATTENDEE ?? [] as $attendee) {
            $partstat = strtoupper((string) ($attendee['PARTSTAT'] ?? ''));
            if ($partstat === 'ACCEPTED') return 'Accepted';
            if ($partstat === 'TENTATIVE') return 'Tentative';
            if ($partstat === 'DECLINED') return 'Declined';
        }
        return 'Answer';
    }

    // a header value in plain ASCII, or encoded (RFC 2047)
    private static function header(string $value): string
    {
        return preg_match('/[^\x20-\x7e]/', $value) ? '=?UTF-8?B?' . base64_encode($value) . '?=' : $value;
    }

    // one letter over SMTP on 127.0.0.1:587: STARTTLS (the certificate is for the mail host, not checked on the
    // server itself, as for the webmail), AUTH PLAIN with the user's sign-in; returns null or the error
    private static function send(string $user, string $password, string $from, string $to, string $data): ?string
    {
        $context = stream_context_create(['ssl' => ['verify_peer' => false, 'verify_peer_name' => false]]);
        $s = @stream_socket_client('tcp://127.0.0.1:587', $errno, $error, 10, STREAM_CLIENT_CONNECT, $context);
        if (!$s) {
            return "no connection: $error";
        }
        stream_set_timeout($s, 30);
        $talk = function (?string $line, string $expect) use ($s): ?string {
            if ($line !== null) {
                fwrite($s, $line . "\r\n");
            }
            $reply = '';
            while (($l = fgets($s)) !== false) {
                $reply .= $l;
                if (strlen($l) < 4 || $l[3] !== '-') {
                    break;
                }
            }
            return strncmp($reply, $expect, 3) === 0 ? null : trim(strtok($reply, "\r\n") ?: 'no answer');
        };
        $body = preg_replace('/^\./m', '..', $data);
        $error = $talk(null, '220') ?? $talk('EHLO localhost', '250') ?? $talk('STARTTLS', '220')
            ?? (stream_socket_enable_crypto($s, true, STREAM_CRYPTO_METHOD_TLS_CLIENT) ? null : 'TLS failed')
            ?? $talk('EHLO localhost', '250') ?? $talk('AUTH PLAIN ' . base64_encode("\0$user\0$password"), '235')
            ?? $talk("MAIL FROM:<$from>", '250') ?? $talk("RCPT TO:<$to>", '250') ?? $talk('DATA', '354')
            ?? $talk($body . "\r\n.", '250');
        fwrite($s, "QUIT\r\n");
        fclose($s);
        return $error;
    }
}

// The organizer's changes to a meeting, made in programs that don't keep up with the answers:
// - A program saves a change only to the version of the meeting it has (If-Match); if answers came in since then,
//   Sabre refuses it (412) and DAVx5 (Android) then drops the change and keeps the server's version. It syncs only
//   every 15 minutes, so a change made on the phone soon after someone answered was lost. When only answers
//   changed the meeting since the program's version (the server remembers each version an answer made, table
//   flashlight_answer_versions), the change is taken, with those answers copied into it. Other changes in
//   between (from another device, for example) still refuse it: they would be lost.
// - The same for an attendee's answer: when someone answers, Sabre sends the other attendees the meeting with that
//   answer in it, so their copies get a new version too, and an answer made on a phone right after was refused
//   and dropped the same way. The server remembers each version of an attendee's copy that only others' answers
//   made; an answer to such an older version is taken, with the other attendees' answers as on the server.
// - A change of a meeting's time or repetition sets the attendees' answers back to "waiting" (the webmail and
//   Apple's programs do it themselves, Android's calendar doesn't): they answer again for the new time. Taking
//   single occurrences out (EXDATE) is no new time, nor is ending a series earlier: the ones left are as they were.
// - A series moved to another time keeps its deleted occurrences deleted: the webmail and Google Calendar leave them
//   (EXDATE) at the old time, where they match nothing, so most programs would show them again.
// - Otherwise an attendee's answer on the server stays where the organizer's program saves none ("waiting"):
//   Outlook knows only the answers that came by letter, and when it takes one it saves the meeting with the
//   phones' answers as "waiting". It also counts the SEQUENCE up then; when nothing but answers changed, the
//   SEQUENCE stays, so the attendees' copies change only in answers and a phone's answer to the version before
//   is still taken.
// The program gets no ETag for a meeting changed here, so it downloads it again (CalDav Synchronizer gets an
// ETag that isn't the event's, see outlook_etag). Each case: logs/meetings.log.
// - A second event with the UID of one already in the calendar is refused (RFC 4791 5.3.2.1, CALDAV:no-uid-conflict,
//   with the existing one's address), which Sabre doesn't check: Outlook can keep two copies of a meeting (one it
//   took from the invitation letter), and CalDav Synchronizer saved the second as a new event. The plugin gives
//   such an event Outlook's meeting ID as its UID, with the meeting's UID inside it; that second copy isn't refused
//   but taken into the first (the plugin would try again every minute), and the plugin then deletes it in Outlook.
//   So is Outlook's copy of a meeting its organizer here has deleted: not kept, the plugin deletes it in Outlook.
class FlashlightUidConflict extends Sabre\DAV\Exception\Forbidden
{
    public function __construct(private string $href)
    {
        parent::__construct('The calendar has an event with this UID already: ' . $href);
    }

    public function serialize(Sabre\DAV\Server $server, DOMElement $errorNode)
    {
        $doc = $errorNode->ownerDocument;
        $conflict = $doc->createElementNS('urn:ietf:params:xml:ns:caldav', 'cal:no-uid-conflict');
        $conflict->appendChild($doc->createElementNS('DAV:', 'd:href', htmlspecialchars($this->href, ENT_XML1)));
        $errorNode->appendChild($conflict);
    }
}

class FlashlightMeetings
{
    // the paths whose change is taken although the program's version is older (before_put -> change)
    private static array $merge = [];
    // the organizer's meeting before an answer is written into it, or an attendee's copy before the organizer's
    // meeting comes to it: [object id, etag, data], by UID and recipient
    private static array $before = [];

    public function __construct(private PDO $pdo, private Sabre\DAV\Server $server, private FlashlightNames $names)
    {
    }

    // CalDav Synchronizer gives an Outlook item it has no server copy for the item's GlobalObjectId as its UID;
    // for a meeting from another program's invitation that hex wraps the meeting's own UID ("vCal-Uid", 1, UID, 0)
    public static function wrapped_uid(string $uid): ?string
    {
        return preg_match('/^040000008200E00074C5B7101A82E008[0-9A-F]{40}[0-9A-F]{8}7643616C2D55696401000000((?:[0-9A-F]{2})+?)00$/i',
            $uid, $m) ? hex2bin($m[1]) : null;
    }

    // a new event whose UID the calendar has under another name already: refused (see FlashlightUidConflict), or
    // Outlook's second copy of a meeting taken into the first (see outlook_twin); runs before Sabre's checks and
    // scheduling (100), which would take the second copy as a new meeting
    public function uid_conflict(string $path, &$data, Sabre\DAV\ICollection $parent, &$modified)
    {
        if (!$parent instanceof Sabre\CalDAV\Calendar) {
            return;
        }
        $text = is_resource($data) ? stream_get_contents($data) : (string) $data;
        if (is_resource($data)) {
            $data = $text;
        }
        if (!preg_match('/^UID:(.*?)\r?$/mi', preg_replace('/\r?\n[ \t]/', '', $text), $uid)) {
            return;
        }
        $uid = trim($uid[1]);
        $wrapped = self::wrapped_uid($uid);
        $id = (int) substr($parent->getShareResourceUri(), strlen('/ns/share/'));
        $other = $this->pdo->prepare('SELECT uri FROM calendarobjects WHERE calendarid = ? AND uid = ? LIMIT 1');
        $other->execute([$id, $uid]);
        if ($uri = $other->fetchColumn()) {
            throw new FlashlightUidConflict($this->server->getBaseUri() . Sabre\Uri\split($path)[0] . '/' . $uri);
        }
        if ($wrapped === null) {
            return;
        }
        $other->execute([$id, $wrapped]);
        if ($uri = $other->fetchColumn()) {
            return $this->outlook_twin($path, $text, $parent, Sabre\Uri\split($path)[0] . '/' . $uri, $wrapped);
        }
        return $this->outlook_orphan($path, $text, $parent, $wrapped);
    }

    // Outlook's copy of a meeting its organizer, a user of this server, has deleted: the server copy went (deleted
    // on a phone, in the webmail, by a clean-up) while Outlook changed its own one, and CalDav Synchronizer saves
    // Outlook's as new. Keeping it would bring a deleted meeting back; so the server answers "created" without
    // keeping it, and the plugin deletes it in Outlook at its next sync (as Outlook's second copy, outlook_twin).
    private function outlook_orphan(string $path, string $text, Sabre\CalDAV\Calendar $parent, string $uid): ?bool
    {
        try {
            $event = Sabre\VObject\Reader::read($text);
        } catch (Throwable $e) {
            return null;
        }
        $organizer = isset($event->VEVENT->ORGANIZER) ? self::address($event->VEVENT->ORGANIZER) : '';
        $summary = preg_replace('/[^\x20-\x7e]/', '?', substr((string) ($event->VEVENT->SUMMARY ?? ''), 0, 60));
        $event->destroy();
        $owner = strtolower(substr(FlashlightSchedule::owner($parent, $this->names), strlen('principals/')));
        if ($organizer === '' || $organizer === $owner) {
            return null;
        }
        // only for an organizer of this server (one with a calendar), whose calendars no longer have the meeting
        $has = $this->pdo->prepare('SELECT COUNT(*) FROM calendarinstances WHERE principaluri = ?');
        $has->execute(['principals/' . $organizer]);
        if (!$has->fetchColumn()) {
            return null;
        }
        $meeting = $this->pdo->prepare('SELECT COUNT(*) FROM calendarobjects o JOIN calendarinstances i ON i.calendarid = o.calendarid
            WHERE i.principaluri = ? AND o.uid = ?');
        $meeting->execute(['principals/' . $organizer, $uid]);
        if ($meeting->fetchColumn()) {
            return null;
        }
        @file_put_contents(__DIR__ . '/logs/meetings.log', sprintf("%s %s by %s: Outlook's copy of a meeting its organizer deleted, not kept\n",
            date('Y-m-d H:i:s'), $summary, FlashlightImip::$login[0] ?? '-'), FILE_APPEND | LOCK_EX);
        return $this->kept_out($path, $parent, $text);
    }

    // CalDav Synchronizer takes a missing ETag after a save as "fetch it" (GET) and keeps the version it gets as the
    // one Outlook has: a change the server made (the organizer's part of an attendee's copy kept, answers kept, the
    // SCHEDULE-AGENT mark dropped) stayed out of Outlook until the next change on the server. So it gets the ETag
    // of what it sent instead: the event's own differs, and at its next sync the plugin brings the server's
    // version into Outlook.
    private static array $sent = [];

    public function outlook_sent(RequestInterface $request, ResponseInterface $response): void
    {
        if (strncasecmp((string) $request->getHeader('User-Agent'), 'CalDavSynchronizer/', 19) === 0) {
            $body = $request->getBodyAsString();
            $request->setBody($body);
            self::$sent[$request->getPath()] = md5($body);
        }
    }

    public function outlook_etag(RequestInterface $request, ResponseInterface $response): void
    {
        $sent = self::$sent[$request->getPath()] ?? null;
        if ($sent === null || !in_array($response->getStatus(), [201, 204], true) || $response->hasHeader('ETag')) {
            return;
        }
        $response->setHeader('ETag', '"' . $sent . '"');
        // a save the plugin makes with that ETag before it fetched the server's version (Outlook changed again
        // meanwhile) is a save over the version it saved: that ETag leads to the event's own, as an answer's version
        [$parentPath, $name] = Sabre\Uri\split($request->getPath());
        $calendar = $this->server->tree->getNodeForPath($parentPath);
        if ($calendar instanceof Sabre\CalDAV\SharedCalendar) {
            $row = $this->pdo->prepare('SELECT id, etag FROM calendarobjects WHERE calendarid = ? AND uri = ?');
            $row->execute([(int) substr($calendar->getShareResourceUri(), strlen('/ns/share/')), $name]);
            if (($row = $row->fetch(PDO::FETCH_ASSOC)) && $row['etag'] !== $sent) {
                $this->pdo->prepare('REPLACE INTO flashlight_answer_versions (object_id, etag_before, etag_after, created) VALUES (?, ?, ?, ?)')
                    ->execute([$row['id'], $sent, $row['etag'], time()]);
            }
        }
    }

    // Outlook's second copy of a meeting deleted or changed in Outlook before the plugin deleted it there: the
    // plugin deletes it (or saves its change) at its address with If-Match, which fails for no event (412) and is
    // tried again every minute. Deleting it is done already; a change is taken as the second copy anew.
    public function outlook_gone(RequestInterface $request, ResponseInterface $response)
    {
        $path = $request->getPath();
        if (strncasecmp((string) $request->getHeader('User-Agent'), 'CalDavSynchronizer/', 19) !== 0
            || !preg_match('/^040000008200E00074C5B7101A82E008[0-9A-F]+\.ics$/i', Sabre\Uri\split($path)[1])
            || $this->server->tree->nodeExists($path)
            || !$this->server->tree->getNodeForPath(Sabre\Uri\split($path)[0]) instanceof Sabre\CalDAV\Calendar) {
            return;
        }
        if ($request->getMethod() === 'PUT') {
            $request->removeHeader('If-Match');
            return;
        }
        $response->setStatus(204);
        $response->setHeader('Content-Length', '0');
        return false;
    }

    // Outlook's second copy of a meeting (one it made from the invitation letter without seeing the synced copy):
    // refusing it makes CalDav Synchronizer try again every minute with an error. So the server answers "created"
    // but keeps no second event: the attendee's answer in it, if it has one the server copy hasn't, goes into the
    // server copy (as a change of that copy, with the attendee copy protection); the calendar's list of changes
    // says the second copy's address was deleted, so at its next sync the plugin deletes that copy from Outlook, as
    // one deleted on the server.
    private function outlook_twin(string $path, string $text, Sabre\CalDAV\Calendar $parent, string $first, string $uid): bool
    {
        $owner = strtolower(substr(FlashlightSchedule::owner($parent, $this->names), strlen('principals/')));
        $node = $this->server->tree->getNodeForPath($first);
        $old = Sabre\VObject\Reader::read($node->get());
        $twin = Sabre\VObject\Reader::read($text);
        $answer = fn($cal) => array_values(array_map(fn($a) => strtoupper((string) ($a['PARTSTAT'] ?? 'NEEDS-ACTION')),
            array_filter($cal->getBaseComponent('VEVENT')?->select('ATTENDEE') ?? [],
                fn($a) => self::address($a) === $owner)))[0] ?? '';
        $organizer = isset($old->VEVENT->ORGANIZER) ? self::address($old->VEVENT->ORGANIZER) : '';
        $mine = $answer($twin);
        $what = 'dropped, the server copy has all of it';
        if ($organizer !== '' && $organizer !== $owner && in_array($mine, ['ACCEPTED', 'TENTATIVE', 'DECLINED'], true)
            && $mine !== $answer($old)) {
            foreach ($twin->select('VEVENT') as $event) {
                $event->UID = $uid;
            }
            // the change goes through the server's usual steps for the first copy's address
            $request = $this->server->httpRequest;
            $url = $request->getUrl();
            $request->setUrl($this->server->getBaseUri() . Sabre\HTTP\encodePath($first));
            try {
                $this->server->updateFile($first, $twin->serialize());
            } finally {
                $request->setUrl($url);
            }
            $what = 'its answer ' . $mine . ' taken into the server copy';
        }
        $summary = preg_replace('/[^\x20-\x7e]/', '?', substr((string) ($old->VEVENT->SUMMARY ?? ''), 0, 60));
        @file_put_contents(__DIR__ . '/logs/meetings.log', sprintf("%s %s by %s: Outlook's second copy of the meeting %s\n",
            date('Y-m-d H:i:s'), $summary, FlashlightImip::$login[0] ?? '-', $what), FILE_APPEND | LOCK_EX);
        $old->destroy();
        $twin->destroy();
        return $this->kept_out($path, $parent, $text);
    }

    // a new event from CalDav Synchronizer answered as created but not kept: the plugin learns of deletions from the
    // calendar's list of changes (sync-collection), so its address goes there as deleted, as Sabre writes it
    // (operation 3), and the plugin deletes the item in Outlook at its next sync
    private function kept_out(string $path, Sabre\CalDAV\Calendar $parent, string $text): bool
    {
        $id = (int) substr($parent->getShareResourceUri(), strlen('/ns/share/'));
        $this->pdo->prepare('INSERT INTO calendarchanges (uri, synctoken, calendarid, operation) SELECT ?, synctoken, id, 3 FROM calendars WHERE id = ?')
            ->execute([Sabre\Uri\split($path)[1], $id]);
        $this->pdo->prepare('UPDATE calendars SET synctoken = synctoken + 1 WHERE id = ?')->execute([$id]);
        $response = $this->server->httpResponse;
        $response->setStatus(201);
        $response->setHeader('Content-Length', '0');
        $response->setHeader('ETag', '"' . md5($text) . '"');
        return false;
    }

    // before Sabre delivers an answer to the organizer, or the meeting to an attendee: the version of the
    // recipient's copy
    public function answer_before(Sabre\VObject\ITip\Message $message): void
    {
        if (!in_array(strtoupper((string) $message->method), ['REPLY', 'REQUEST'], true)
            || stripos((string) $message->recipient, 'mailto:') !== 0) {
            return;
        }
        $object = $this->pdo->prepare('SELECT o.id, o.etag, o.calendardata FROM calendarobjects o
            JOIN calendarinstances i ON i.calendarid = o.calendarid AND i.access = 1
            JOIN principals p ON p.uri = i.principaluri
            WHERE p.email = ? AND o.uid = ? LIMIT 1');
        $object->execute([strtolower(substr($message->recipient, 7)), (string) $message->uid]);
        self::$before[$message->uid . ' ' . $message->recipient] = $object->fetch(PDO::FETCH_NUM) ?: null;
    }

    // after it: the version the answer made (for an attendee's copy: only if nothing but others' answers changed)
    public function answer_after(Sabre\VObject\ITip\Message $message): void
    {
        $key = $message->uid . ' ' . $message->recipient;
        $before = self::$before[$key] ?? null;
        unset(self::$before[$key]);
        if (!$before || strncmp((string) $message->scheduleStatus, '1.2', 3) !== 0) {
            return;
        }
        $now = $this->pdo->prepare('SELECT etag, calendardata FROM calendarobjects WHERE id = ?');
        $now->execute([$before[0]]);
        [$after, $data] = $now->fetch(PDO::FETCH_NUM) ?: [false, ''];
        if ($after === false || $after === $before[1]) {
            return;
        }
        if (strtoupper((string) $message->method) === 'REQUEST'
            && !self::only_answers($before[2], $data, self::address($message->recipient))) {
            return;
        }
        $this->pdo->prepare('REPLACE INTO flashlight_answer_versions (object_id, etag_before, etag_after, created)
            VALUES (?, ?, ?, ?)')->execute([$before[0], $before[1], $after, time()]);
    }

    // two versions of a copy that differ only in the answers of attendees other than its owner (and in the
    // stamps a program or Sabre writes with every save); an occurrence of its own that only answers made counts
    // as answers too: when someone answers for one occurrence of a repeating meeting, Sabre gives that occurrence
    // its own entry in the organizer's meeting and in the other attendees' copies
    private static function only_answers(string $old, string $new, string $owner): bool
    {
        $plain = function (string $data) use ($owner): ?string {
            try {
                $calendar = Sabre\VObject\Reader::read($data);
            } catch (Throwable $e) {
                return null;
            }
            unset($calendar->PRODID);
            self::drop_answer_occurrences($calendar);
            foreach ($calendar->select('VEVENT') as $event) {
                unset($event->DTSTAMP, $event->{'LAST-MODIFIED'});
                foreach ($event->select('ATTENDEE') as $attendee) {
                    if (self::address($attendee) !== $owner) {
                        unset($attendee['PARTSTAT'], $attendee['RSVP'], $attendee['SCHEDULE-STATUS']);
                    }
                }
            }
            $text = $calendar->serialize();
            $calendar->destroy();
            return $text;
        };
        $a = $plain($old);
        return $a !== null && $a === $plain($new);
    }

    // a change to an older version of an event: taken if only answers came in since that version (and the meeting
    // has the same occurrences of its own on both sides)
    public function before_put(RequestInterface $request, ResponseInterface $response): void
    {
        $sent = trim((string) $request->getHeader('If-Match'));
        $path = $request->getPath();
        if ($sent === '' || $sent === '*' || str_contains($sent, ',') || !$this->server->tree->nodeExists($path)) {
            return;
        }
        $node = $this->server->tree->getNodeForPath($path);
        if (!$node instanceof Sabre\CalDAV\ICalendarObject) {
            return;
        }
        [$parentPath, $name] = Sabre\Uri\split($path);
        $calendar = $this->server->tree->getNodeForPath($parentPath);
        $current = trim((string) $node->getETag(), '"');
        $sent = trim($sent, '"');
        if (!$calendar instanceof Sabre\CalDAV\SharedCalendar || $sent === $current) {
            return;
        }
        $id = $this->pdo->prepare('SELECT id FROM calendarobjects WHERE calendarid = ? AND uri = ?');
        $id->execute([(int) substr($calendar->getShareResourceUri(), strlen('/ns/share/')), $name]);
        $id = $id->fetchColumn();
        $next = $this->pdo->prepare('SELECT etag_after FROM flashlight_answer_versions WHERE object_id = ? AND etag_before = ?');
        for ($etag = $sent, $steps = 0; $etag !== $current; $steps++) {
            $next->execute([$id, $etag]);
            $etag = $next->fetchColumn();
            if ($etag === false || $steps > 100) {
                return;
            }
        }
        $body = $request->getBodyAsString();
        $request->setBody($body);
        try {
            $mine = Sabre\VObject\Reader::read($body);
            $theirs = Sabre\VObject\Reader::read($node->get());
        } catch (Throwable $e) {
            return;
        }
        // (occurrences of their own that only answers made don't count: the program's own answer for one
        // occurrence makes one, and so do the others' answers on the server)
        self::drop_answer_occurrences($mine);
        self::drop_answer_occurrences($theirs);
        if (self::occurrences($mine) !== self::occurrences($theirs)) {
            return;
        }
        $request->setHeader('If-Match', '"' . $current . '"');
        self::$merge[$path] = true;
    }

    // the organizer's change, before Sabre sends it to the attendees (its listener runs at 100)
    public function change(RequestInterface $request, ResponseInterface $response, Sabre\VObject\Component\VCalendar $vCal,
        $calendarPath, &$modified, $isNew): void
    {
        $path = $request->getPath();
        $merge = isset(self::$merge[$path]);
        unset(self::$merge[$path]);
        if ($isNew) {
            return;
        }
        $owner = strtolower(substr(FlashlightSchedule::owner($this->server->tree->getNodeForPath($calendarPath), $this->names),
            strlen('principals/')));
        $old = Sabre\VObject\Reader::read($this->server->tree->getNodeForPath($path)->get());
        $reset = $kept = $left = $moved = [];
        $same_sequence = false;
        // an attendee's copy of someone else's meeting: only the attendee's own part is taken from the program
        $organizer = isset($old->VEVENT->ORGANIZER) ? self::address($old->VEVENT->ORGANIZER) : '';
        $attending = $organizer !== '' && $organizer !== $owner && self::attends($old, $owner);
        if ($attending) {
            [$kept, $left] = self::protect($old, $vCal, $owner);
            if (strncasecmp((string) $request->getHeader('User-Agent'), 'CalDavSynchronizer/', 19) === 0
                && self::outlook_placeholder($old, $vCal, $owner)) {
                $left[] = "Outlook's tentative for the series";
            }
        }
        foreach ($attending ? [] : $vCal->select('VEVENT') as $event) {
            if (($was = self::same($old, $event)) && $dates = self::move_exdates($was, $event)) {
                $moved = array_merge($moved, $dates);
            }
            if (!isset($event->ORGANIZER) || self::address($event->ORGANIZER) !== $owner || !$was = self::same($old, $event)) {
                continue;
            }
            if (self::rescheduled($was, $event)) {
                foreach ($event->select('ATTENDEE') as $attendee) {
                    if (self::address($attendee) !== $owner && strtoupper((string) ($attendee['PARTSTAT'] ?? 'NEEDS-ACTION')) !== 'NEEDS-ACTION') {
                        $attendee['PARTSTAT'] = 'NEEDS-ACTION';
                        $attendee['RSVP'] = 'TRUE';
                        $reset[] = self::address($attendee);
                    }
                }
            } else {
                // the attendees' answers on the server stay where the program has none: a program that doesn't
                // know an answer (Outlook knows only the answers that came by letter) saves "waiting" for it. A
                // change to an older version keeps every answer on the server; the program's own answers of others
                // (from letters) are taken otherwise.
                $answers = [];
                foreach ($was->select('ATTENDEE') as $attendee) {
                    $answers[self::address($attendee)] = [strtoupper((string) ($attendee['PARTSTAT'] ?? '')), $attendee];
                }
                foreach ($event->select('ATTENDEE') as $attendee) {
                    [$answer, $theirs] = $answers[self::address($attendee)] ?? ['', null];
                    $mine = strtoupper((string) ($attendee['PARTSTAT'] ?? ''));
                    if (self::address($attendee) !== $owner && $answer !== '' && $answer !== $mine
                        && ($merge || ($answer !== 'NEEDS-ACTION' && ($mine === '' || $mine === 'NEEDS-ACTION')))) {
                        $attendee['PARTSTAT'] = $answer;
                        if (isset($theirs['RSVP'])) {
                            $attendee['RSVP'] = (string) $theirs['RSVP'];
                        } else {
                            unset($attendee['RSVP']);
                        }
                        $kept[] = self::address($attendee);
                    }
                }
                // nothing but answers changed: the SEQUENCE stays (Outlook counts it up when it takes an answer
                // letter; the attendees' copies would change with it, and an answer a phone sends meanwhile, for
                // the version before, would be refused)
                $sequence = (int) (string) ($was->SEQUENCE ?? 0);
                if ((int) (string) ($event->SEQUENCE ?? 0) > $sequence && self::same_but_answers($was, $event)) {
                    $event->SEQUENCE->setValue($sequence);     // (in its place: a copy must stay the same text)
                    $same_sequence = true;
                }
            }
        }
        $old->destroy();
        if ($reset || $kept || $left || $moved || $attending || $same_sequence) {
            $modified = true;
        }
        if ($reset || $kept || $left || $moved || $merge || $same_sequence) {
            $summary = preg_replace('/[^\x20-\x7e]/', '?', substr((string) ($vCal->VEVENT->SUMMARY ?? ''), 0, 60));
            $what = array_filter([$merge ? ($attending ? 'answer to an older version taken' : 'change to an older version taken') : '',
                $kept ? 'answers kept: ' . implode(', ', array_unique($kept)) : '',
                $left ? "the organizer's part kept, not the program's: " . implode(', ', array_unique($left)) : '',
                $reset ? 'new time, answers back to waiting: ' . implode(', ', array_unique($reset)) : '',
                $moved ? 'deleted occurrences moved with the series: ' . implode(', ', $moved) : '',
                $same_sequence ? 'only answers changed: SEQUENCE kept' : '']);
            @file_put_contents(__DIR__ . '/logs/meetings.log', sprintf("%s %s by %s: %s\n", date('Y-m-d H:i:s'),
                $summary, FlashlightImip::$login[0] ?? '-', implode('; ', $what)), FILE_APPEND | LOCK_EX);
        }
    }

    // two versions of an event that differ only in the attendees' answers, the stamps and the SEQUENCE
    private static function same_but_answers(Sabre\VObject\Component $a, Sabre\VObject\Component $b): bool
    {
        $plain = function (Sabre\VObject\Component $event): string {
            $copy = clone $event;
            unset($copy->DTSTAMP, $copy->{'LAST-MODIFIED'}, $copy->SEQUENCE);
            foreach ($copy->select('ATTENDEE') as $attendee) {
                unset($attendee['PARTSTAT'], $attendee['RSVP'], $attendee['SCHEDULE-STATUS']);
            }
            return $copy->serialize();
        };
        return $plain($a) === $plain($b);
    }

    private static function address($property): string
    {
        return strtolower(preg_replace('/^mailto:/i', '', trim((string) $property)));
    }

    // the owner is an attendee of some event of the meeting
    private static function attends(Sabre\VObject\Document $calendar, string $owner): bool
    {
        foreach ($calendar->select('VEVENT') as $event) {
            foreach ($event->select('ATTENDEE') as $attendee) {
                if (self::address($attendee) === $owner) {
                    return true;
                }
            }
        }
        return false;
    }

    // An attendee's copy of a meeting is the organizer's version with the attendee's own part (RFC 6638 3.2.2.1):
    // their answer (PARTSTAT, a delegation), alarms, free/busy (TRANSP), a task's progress, the stamps, their
    // programs' X- properties, EXDATEs (declined occurrences) and new occurrences of their own with only such changes.
    // The rest comes from the server's copy: a program that saves the whole meeting (Outlook's CalDav Synchronizer
    // writes it as Outlook keeps it: a Windows time zone, only the organizer and the user as attendees, no
    // STATUS:CANCELLED) can't change it for the other attendees' answers, the organizer's time or a cancellation.
    // RFC 6638 refuses other changes (403); the server takes the allowed part instead, as programs drop a refused
    // change whole, the answer with it. $vCal becomes the result; returns [others' answers kept, what was left out].
    private static function protect(Sabre\VObject\Document $old, Sabre\VObject\Component\VCalendar $vCal, string $owner): array
    {
        $result = clone $old;
        $mine = [];
        foreach ($vCal->select('VEVENT') as $event) {
            $mine[self::key($event)] = $event;
        }
        $master = null;
        $kept = $left = [];
        foreach ($result->select('VEVENT') as $event) {
            $key = self::key($event);
            if ($key === '') {
                $master = $event;
            }
            if (isset($mine[$key])) {
                self::own_part($event, $mine[$key], $owner, $kept, $left);
                unset($mine[$key]);
            }
        }
        // occurrences the attendee answered apart: built from the organizer's event, with the attendee's part
        foreach ($mine as $key => $event) {
            if ($key === '' || !$master) {
                $left[] = 'events of its own';
                continue;
            }
            $occurrence = clone $master;
            foreach (['RRULE', 'RDATE', 'EXDATE', 'DTSTART', 'DTEND', 'DURATION', 'RECURRENCE-ID'] as $name) {
                $occurrence->remove($name);
            }
            foreach (['RECURRENCE-ID', 'DTSTART', 'DTEND', 'DURATION'] as $name) {
                foreach ($event->select($name) as $property) {
                    $occurrence->add(clone $property);
                }
            }
            self::own_part($occurrence, $event, $owner, $kept, $left, false);
            $result->add($occurrence);
        }
        // the time zones the attendee's own occurrences or EXDATEs use (Outlook writes its own TZID)
        $zones = array_map(fn($zone) => (string) $zone->TZID, $result->select('VTIMEZONE'));
        $used = [];
        foreach ($result->select('VEVENT') as $event) {
            foreach ($event->children() as $property) {
                if ($property instanceof Sabre\VObject\Property && isset($property['TZID'])) {
                    $used[(string) $property['TZID']] = true;
                }
            }
        }
        foreach ($vCal->select('VTIMEZONE') as $zone) {
            if (isset($used[(string) $zone->TZID]) && !in_array((string) $zone->TZID, $zones, true)) {
                $result->add(clone $zone);
            }
        }
        foreach ($vCal->children() as $child) {
            $vCal->remove($child);
        }
        foreach ($result->children() as $child) {
            $vCal->add(clone $child);
        }
        $result->destroy();
        return [array_values(array_unique($kept)), array_values(array_unique($left))];
    }

    // the attendee's own part of an event, from their program's version ($mine) into the organizer's ($event)
    private static function own_part(Sabre\VObject\Component $event, Sabre\VObject\Component $mine, string $owner,
        array &$kept, array &$left, bool $compare = true): void
    {
        $allowed = ['TRANSP', 'PERCENT-COMPLETE', 'COMPLETED', 'CREATED', 'DTSTAMP', 'LAST-MODIFIED'];
        if ($compare) {
            $left = array_merge($left, self::differences($event, $mine, $owner, $kept));
        }
        // the answer, a delegation, the attendee's X- parameters
        $theirs = null;
        foreach ($mine->select('ATTENDEE') as $attendee) {
            if (self::address($attendee) === $owner) {
                $theirs = $attendee;
            }
        }
        foreach ($event->select('ATTENDEE') as $attendee) {
            if ($theirs && self::address($attendee) === $owner) {
                foreach ($theirs->parameters() as $name => $parameter) {
                    if (in_array($name, ['PARTSTAT', 'DELEGATED-TO'], true) || str_starts_with($name, 'X-')) {
                        $attendee[$name] = $parameter->getParts();
                    }
                }
            }
        }
        $there = array_map([self::class, 'address'], $event->select('ATTENDEE'));
        foreach ($mine->select('ATTENDEE') as $attendee) {
            $from = array_map([self::class, 'address'], isset($attendee['DELEGATED-FROM']) ? $attendee['DELEGATED-FROM']->getParts() : []);
            if (in_array($owner, $from, true) && !in_array(self::address($attendee), $there, true)) {
                $event->add(clone $attendee);
            }
        }
        // alarms, free/busy, progress, stamps: the attendee's as they are
        foreach ($event->select('VALARM') as $alarm) {
            $event->remove($alarm);
        }
        foreach ($mine->select('VALARM') as $alarm) {
            $event->add(clone $alarm);
        }
        foreach ($allowed as $name) {
            $event->remove($name);
            foreach ($mine->select($name) as $property) {
                $event->add(clone $property);
            }
        }
        // their programs' X- properties (those the program sends replace the server's of the same name)
        foreach ($mine->children() as $property) {
            if ($property instanceof Sabre\VObject\Property && str_starts_with($property->name, 'X-')) {
                $event->remove($property->name);
            }
        }
        foreach ($mine->children() as $property) {
            if ($property instanceof Sabre\VObject\Property && str_starts_with($property->name, 'X-')) {
                $event->add(clone $property);
            }
        }
        // occurrences the attendee declined by an EXDATE (the organizer's EXDATEs stay)
        if (!isset($event->{'RECURRENCE-ID'})) {
            $have = [];
            foreach ($event->select('EXDATE') as $exdate) {
                foreach ($exdate->getDateTimes() as $moment) {
                    $have[] = $moment->getTimestamp();
                }
            }
            foreach ($mine->select('EXDATE') as $exdate) {
                $new = array_filter($exdate->getDateTimes(), fn($moment) => !in_array($moment->getTimestamp(), $have, true));
                if ($new) {
                    $event->add(clone $exdate);
                }
            }
        }
    }

    // what the program's version changed beyond the attendee's part (for the log), and the attendees whose answers
    // differ in it (the server's are kept)
    private static function differences(Sabre\VObject\Component $event, Sabre\VObject\Component $mine, string $owner,
        array &$kept): array
    {
        $own = ['TRANSP', 'PERCENT-COMPLETE', 'COMPLETED', 'CREATED', 'DTSTAMP', 'LAST-MODIFIED', 'EXDATE', 'ATTENDEE',
            'VALARM', 'SEQUENCE'];
        $plain = function (Sabre\VObject\Component $component, string $name): array {
            $values = [];
            foreach ($component->select($name) as $property) {
                $values[] = $property instanceof Sabre\VObject\Property\ICalendar\DateTime
                    ? implode(',', array_map(fn($moment) => $moment->getTimestamp(), $property->getDateTimes())) . ($property->hasTime() ? '' : 'D')
                    : $property->getValue();
            }
            sort($values);
            return $values;
        };
        $names = [];
        foreach ([$event, $mine] as $component) {
            foreach ($component->children() as $child) {
                if ($child instanceof Sabre\VObject\Property && !in_array($child->name, $own, true) && !str_starts_with($child->name, 'X-')) {
                    $names[$child->name] = true;
                }
            }
        }
        $differ = [];
        foreach (array_keys($names) as $name) {
            if ($plain($event, $name) !== $plain($mine, $name)) {
                $differ[] = $name;
            }
        }
        $answers = [];
        foreach ($event->select('ATTENDEE') as $attendee) {
            $answers[self::address($attendee)] = strtoupper((string) ($attendee['PARTSTAT'] ?? 'NEEDS-ACTION'));
        }
        $theirs = [];
        foreach ($mine->select('ATTENDEE') as $attendee) {
            $address = self::address($attendee);
            $theirs[] = $address;
            if ($address !== $owner && isset($answers[$address])
                && $answers[$address] !== strtoupper((string) ($attendee['PARTSTAT'] ?? 'NEEDS-ACTION'))) {
                $kept[] = $address;
            }
        }
        if (array_diff(array_keys($answers), $theirs, array_map([self::class, 'address'], $mine->select('ATTENDEE')))) {
            $differ[] = 'attendees missing';
        }
        return $differ;
    }

    // an event's own occurrence key: its RECURRENCE-ID, or '' for the event itself
    private static function key(Sabre\VObject\Component $event): string
    {
        return isset($event->{'RECURRENCE-ID'}) ? (string) $event->{'RECURRENCE-ID'}->getDateTime()->getTimestamp() : '';
    }

    // Outlook marks a repeating meeting nobody answered "tentative" as soon as one occurrence is answered (its own
    // placeholder: its letter to the organizer has the occurrence's answer only), and CalDav Synchronizer saves that
    // as the attendee's answer for the series. Kept "waiting" when the series was waiting and the attendee has
    // answers for occurrences; a real "tentative" for the series comes as Outlook's letter (FlashlightLetters).
    private static function outlook_placeholder(Sabre\VObject\Document $old, Sabre\VObject\Component\VCalendar $new, string $owner): bool
    {
        $master = function (Sabre\VObject\Document $calendar): ?Sabre\VObject\Component {
            foreach ($calendar->select('VEVENT') as $event) {
                if (!isset($event->{'RECURRENCE-ID'})) {
                    return $event;
                }
            }
            return null;
        };
        $mine = function (?Sabre\VObject\Component $event) use ($owner): ?Sabre\VObject\Property {
            foreach ($event ? $event->select('ATTENDEE') : [] as $attendee) {
                if (self::address($attendee) === $owner) {
                    return $attendee;
                }
            }
            return null;
        };
        $was = $master($old);
        $now = $master($new);
        $before = $mine($was);
        $after = $mine($now);
        if (!$was || !$now || !isset($now->RRULE) || !$after || !$before
            || strtoupper((string) ($before['PARTSTAT'] ?? 'NEEDS-ACTION')) !== 'NEEDS-ACTION'
            || strtoupper((string) ($after['PARTSTAT'] ?? '')) !== 'TENTATIVE') {
            return false;
        }
        // the attendee's answers for occurrences: taken out (Outlook's decline) or answered apart
        $answered = isset($now->EXDATE);
        foreach ($new->select('VEVENT') as $event) {
            $answer = isset($event->{'RECURRENCE-ID'}) ? $mine($event) : null;
            if ($answer && strtoupper((string) ($answer['PARTSTAT'] ?? 'NEEDS-ACTION')) !== 'NEEDS-ACTION') {
                $answered = true;
            }
        }
        if (!$answered) {
            return false;
        }
        $after['PARTSTAT'] = 'NEEDS-ACTION';
        $after['RSVP'] = 'TRUE';
        return true;
    }

    // removes the occurrences of their own that differ from the repeating event only in answers: the same time,
    // the same title, place, attendees and the rest
    private static function drop_answer_occurrences(Sabre\VObject\Document $calendar): void
    {
        $master = null;
        foreach ($calendar->select('VEVENT') as $event) {
            if (!isset($event->{'RECURRENCE-ID'})) {
                $master = $event;
            }
        }
        if ($master === null || !isset($master->DTSTART)) {
            return;
        }
        $length = fn($e) => isset($e->DTEND) ? $e->DTEND->getDateTime()->getTimestamp() - $e->DTSTART->getDateTime()->getTimestamp()
            : (isset($e->DURATION) ? Sabre\VObject\DateTimeParser::parseDuration((string) $e->DURATION, true) : null);
        $plain = function (Sabre\VObject\Component $e): array {
            $e = clone $e;
            foreach (['UID', 'DTSTAMP', 'LAST-MODIFIED', 'CREATED', 'SEQUENCE', 'DTSTART', 'DTEND', 'DURATION', 'RECURRENCE-ID',
                'RRULE', 'RDATE', 'EXDATE', 'EXRULE', 'TRANSP', 'VALARM'] as $name) {
                unset($e->$name);
            }
            // (the attendee's own part, see own_part(): free/busy, alarms and the programs' X- properties, which a
            // program writes into the series only, Outlook's X-MICROSOFT-CDO-BUSYSTATUS for one)
            foreach ($e->children() as $child) {
                if ($child instanceof Sabre\VObject\Property && str_starts_with(strtoupper($child->name), 'X-')) {
                    $e->remove($child);
                }
            }
            // the people by their addresses only: programs write an occurrence's attendees with other parameters
            // than the series (DAVx5: an empty CN=, no PARTSTAT for the others)
            foreach ([...$e->select('ATTENDEE'), ...$e->select('ORGANIZER')] as $person) {
                foreach (array_keys($person->parameters()) as $name) {
                    unset($person[$name]);
                }
                $person->setValue(self::address($person));
            }
            $lines = explode("\n", str_replace("\r\n ", '', $e->serialize()));
            $lines = array_values(array_filter(array_map('trim', $lines), fn($l) => $l !== ''));
            sort($lines);
            return $lines;
        };
        $base = $plain($master);
        foreach ($calendar->select('VEVENT') as $event) {
            if (isset($event->{'RECURRENCE-ID'}, $event->DTSTART)
                && $event->DTSTART->getDateTime()->getTimestamp() === $event->{'RECURRENCE-ID'}->getDateTime()->getTimestamp()
                && $length($event) === $length($master) && $plain($event) === $base) {
                $calendar->remove($event);
            }
        }
    }

    private static function occurrences(Sabre\VObject\Document $calendar): array
    {
        $keys = array_map([self::class, 'key'], $calendar->select('VEVENT'));
        sort($keys);
        return $keys;
    }

    // the same event (or the same changed occurrence) in another version of the meeting
    private static function same(Sabre\VObject\Document $calendar, Sabre\VObject\Component $event): ?Sabre\VObject\Component
    {
        foreach ($calendar->select('VEVENT') as $other) {
            if (self::key($other) === self::key($event)) {
                return $other;
            }
        }
        return null;
    }

    // the attendees have to answer again: an occurrence has another time than before, or there are new ones. A series
    // that only ends earlier ("this and all later ones" moved or deleted, fewer times) asks nobody again.
    private static function rescheduled(Sabre\VObject\Component $was, Sabre\VObject\Component $event): bool
    {
        [$old, $new] = [self::when($was), self::when($event)];
        if ($old === $new) {
            return false;
        }
        if (!isset($was->RRULE, $was->DTSTART) || $old[0] !== $new[0] || array_diff($new[2], $old[2])) {
            return true;
        }
        $rest = fn(array $rule) => array_diff_key($rule, ['COUNT' => 1, 'UNTIL' => 1]);
        if (!isset($event->RRULE)) {
            return false;                                      // the first occurrence only is left
        }
        if ($rest($old[1]) !== $rest($new[1])) {
            return true;
        }
        // an occurrence after the old series' last one?
        $start = $was->DTSTART->getDateTime();
        if (isset($old[1]['COUNT'])) {
            $end = $start;
            for ($i = new Sabre\VObject\Recur\RRuleIterator($was->RRULE->getParts(), $start), $n = 0; $i->valid() && $n < 5000; $i->next(), $n++) {
                $end = $i->current();
            }
        } elseif (isset($old[1]['UNTIL'])) {
            $end = Sabre\VObject\DateTimeParser::parse($old[1]['UNTIL'], $start->getTimezone());
        } else {
            return false;                                      // it had no end
        }
        $i = new Sabre\VObject\Recur\RRuleIterator($event->RRULE->getParts(), $event->DTSTART->getDateTime());
        $i->fastForward($end->modify('+1 second'));
        return $i->valid();
    }

    // The deleted occurrences (EXDATE) of a series moved to another time: those left at the old time go along. Returns
    // the days moved.
    private static function move_exdates(Sabre\VObject\Component $was, Sabre\VObject\Component $event): array
    {
        if (!isset($was->RRULE, $was->DTSTART, $was->EXDATE, $event->RRULE, $event->DTSTART, $event->EXDATE)
            || $was->DTSTART->hasTime() !== $event->DTSTART->hasTime()) {
            return [];
        }
        [$from, $to] = [$was->DTSTART->getDateTime(), $event->DTSTART->getDateTime()];
        $wall = fn(DateTimeInterface $d) => new DateTimeImmutable($d->format('Y-m-d H:i:s'), new DateTimeZone('UTC'));
        $shift = $wall($to)->getTimestamp() - $wall($from)->getTimestamp();
        $occurs = function (Sabre\VObject\Component $series, DateTimeInterface $start, DateTimeInterface $date): bool {
            $i = new Sabre\VObject\Recur\RRuleIterator($series->RRULE->getParts(), $start);
            $i->fastForward($date);
            return $i->valid() && $i->current()->getTimestamp() === $date->getTimestamp();
        };
        $moved = [];
        foreach ($shift === 0 ? [] : $event->select('EXDATE') as $property) {
            $dates = $property->getDateTimes($to->getTimezone());
            $changed = false;
            foreach ($dates as &$date) {
                $new = $wall($date->setTimezone($from->getTimezone()))->modify(sprintf('%+d seconds', $shift));
                $new = new DateTimeImmutable($new->format('Y-m-d H:i:s'), $to->getTimezone());
                if ($occurs($was, $from, $date) && !$occurs($event, $to, $date) && $occurs($event, $to, $new)) {
                    $moved[] = $date->setTimezone($from->getTimezone())->format('Y-m-d');
                    $date = $new;
                    $changed = true;
                }
            }
            unset($date);
            if ($changed) {
                // written as the series' start is (its time zone is described in the event); any other as UTC
                $zone = (string) ($event->DTSTART['TZID'] ?? '');
                $start = (string) $event->DTSTART;
                $format = $event->DTSTART->hasTime() ? 'Ymd\THis' : 'Ymd';
                $utc = $event->DTSTART->hasTime() && $zone === '' && str_ends_with($start, 'Z');
                unset($property['TZID']);
                if ($zone !== '') {
                    $property['TZID'] = $zone;
                }
                $property->setParts(array_map(fn($d) => $utc ? $d->setTimezone(new DateTimeZone('UTC'))->format($format . '\Z')
                    : $d->setTimezone($to->getTimezone())->format($format), $dates));
            }
        }
        return $moved;
    }

    // An event's time and repetition: [start and length, the rule, the dates added], compared as moments (a program may
    // write the same time another way, or a rule with what is meant anyway)
    private static function when(Sabre\VObject\Component $event): array
    {
        if (!isset($event->DTSTART)) {
            return [[], [], []];
        }
        $start = $event->DTSTART->getDateTime();
        if (isset($event->DTEND)) {
            $end = $event->DTEND->getDateTime();
        } elseif (isset($event->DURATION)) {
            $end = $start->add(Sabre\VObject\DateTimeParser::parseDuration((string) $event->DURATION));
        } else {
            $end = $event->DTSTART->hasTime() ? $start : $start->modify('+1 day');
        }
        $rule = isset($event->RRULE) ? $event->RRULE->getParts() : [];
        $rule = array_map(fn($part) => is_array($part) ? implode(',', $part) : (string) $part, $rule);
        if (($rule['INTERVAL'] ?? '') === '1') {
            unset($rule['INTERVAL']);
        }
        if (!isset($rule['INTERVAL'])) {
            unset($rule['WKST']);                              // counts only for "every 2 weeks" and the like
        }
        ksort($rule);
        // occurrences taken out (EXDATE) don't count: the others keep their time, so the answers stay
        $dates = [];
        foreach ($event->select('RDATE') as $property) {
            foreach ($property->getDateTimes() as $date) {
                $dates[] = $date->getTimestamp();
            }
        }
        sort($dates);
        return [[$start->getTimestamp(), $event->DTSTART->hasTime(), $end->getTimestamp()], $rule, $dates];
    }
}

// Calendar names. A calendar without a name of its own (NULL in the database) is named after its owner when it
// is shown: the user's first calendar, and a calendar shared with the user that the user didn't rename. The owner's
// name comes from PostfixAdmin (the mailbox's "Name", through the view roundcube.directory_mailbox), so a changed
// name shows at once.
// Work in a calendar shared with the user that they may change is done for its owner, as an assistant does: the
// meetings there are the owner's, so the server sends their invitations, changes and cancellations as the owner,
// the answers come back to the owner's meeting, and an invitation of the owner answered there is answered as the
// owner. A meeting a program saves there with the user as its organizer gets the owner as its organizer, with the
// user as SENT-BY (RFC 5545). (Sabre itself schedules as the one who saves: their copy of the calendar.)
class FlashlightSchedule extends Sabre\CalDAV\Schedule\Plugin
{
    public function __construct(private FlashlightNames $names, private FlashlightCalendars $calendars)
    {
    }

    // the busy times programs ask for (an attendee's, when a meeting is planned on an iPhone), in the person's zone
    protected function getFreeBusyForEmail($email, DateTimeInterface $start, DateTimeInterface $end, Sabre\VObject\Component $request)
    {
        $this->calendars->busyTimes = true;
        try {
            $answer = parent::getFreeBusyForEmail($email, $start, $end, $request);
        } finally {
            $this->calendars->busyTimes = false;
        }
        if (isset($answer['calendar-data'])) {
            FlashlightCalendars::dropEmptyTimes($answer['calendar-data']);
        }
        return $answer;
    }

    public function initialize(Sabre\DAV\Server $server)
    {
        parent::initialize($server);
        // before FlashlightMeetings (90) and the scheduling (100)
        $server->on('calendarObjectChange', [$this, 'organizer'], 80);
        $server->on('calendarObjectChange', [$this, 'outlook'], 85);
    }

    // the principal a calendar's meetings belong to: its owner's, for a calendar shared with the user too
    public static function owner(Sabre\DAV\INode $calendar, FlashlightNames $names): string
    {
        if ($calendar instanceof Sabre\CalDAV\SharedCalendar
            && $calendar->getShareAccess() !== Sabre\DAV\Sharing\Plugin::ACCESS_SHAREDOWNER
            && $owner = $names->owner((int) substr($calendar->getShareResourceUri(), strlen('/ns/share/')))) {
            return 'principals/' . $owner[0];
        }
        return $calendar->getOwner();
    }

    // Sabre's, scheduling as the calendar's owner
    public function calendarObjectChange(RequestInterface $request, ResponseInterface $response, Sabre\VObject\Component\VCalendar $vCal,
        $calendarPath, &$modified, $isNew)
    {
        if (!$this->scheduleReply($this->server->httpRequest)) {
            return;
        }
        $owner = self::owner($this->server->tree->getNodeForPath($calendarPath), $this->names);
        $old = $isNew ? null : Sabre\VObject\Reader::read($this->server->tree->getNodeForPath($request->getPath())->get());
        $this->letters_of_outlook($owner, $old, $vCal);
        $this->every_letter = $this->sends_no_letters($vCal);
        if (!$this->answered_in_outlook($owner, $vCal)) {
            $this->processICalendarChange($old, $vCal, $this->getAddressesForPrincipal($owner), [], $modified);
        }
        $old?->destroy();
    }

    // Who writes to the people outside about a meeting (FlashlightImip or the program itself):
    // - Outlook writes itself about every change made in it, whoever made the meeting. The server then leaves these people
    //   out: marked SCHEDULE-AGENT=CLIENT in the meeting before and after the change. (Marked by Outlook only after it,
    //   in a meeting made in the webmail or changed on a phone, they looked removed from it, and the server sent them
    //   a cancellation.)
    // - Phones and Macs never write. The mark Outlook has left in a meeting means nothing for a change made on them:
    //   the server writes (a cancellation or a new time didn't reach the people outside).
    // - Other programs (Thunderbird) write themselves if they mark the organizer; else the server does.
    private bool $every_letter = false;

    private function letters_of_outlook(string $owner, ?Sabre\VObject\Component\VCalendar ...$meetings): void
    {
        if (strncasecmp((string) $this->server->httpRequest->getHeader('User-Agent'), 'CalDavSynchronizer/', 19) !== 0) {
            return;
        }
        $domain = strtolower((string) strrchr($owner, '@'));
        foreach (array_filter($meetings) as $meeting) {
            foreach ($meeting->select('VEVENT') as $event) {
                foreach ($event->select('ATTENDEE') as $attendee) {
                    if (strtolower((string) strrchr(trim((string) $attendee), '@')) !== $domain) {
                        $attendee['SCHEDULE-AGENT'] = 'CLIENT';
                    }
                }
            }
        }
    }

    // an answer to an organizer outside, given in Outlook: its letter is Outlook's too
    private function answered_in_outlook(string $owner, Sabre\VObject\Component\VCalendar $meeting): bool
    {
        $organizer = strtolower((string) strrchr(trim((string) ($meeting->VEVENT->ORGANIZER ?? '')), '@'));
        return strncasecmp((string) $this->server->httpRequest->getHeader('User-Agent'), 'CalDavSynchronizer/', 19) === 0
            && $organizer !== '' && $organizer !== strtolower((string) strrchr($owner, '@'));
    }

    private function sends_no_letters(Sabre\VObject\Component\VCalendar $meeting): bool
    {
        $agent = (string) $this->server->httpRequest->getHeader('User-Agent');
        if (($_SERVER['SERVER_PORT'] ?? '') === '8008' || strncasecmp($agent, 'CalDavSynchronizer/', 19) === 0) {
            return false;
        }
        return preg_match('~^(iOS|iPadOS|macOS|Mac[ _+]OS[ _+]X|DAVx5)/~i', $agent)
            || strtoupper((string) ($meeting->VEVENT->ORGANIZER['SCHEDULE-AGENT'] ?? '')) !== 'CLIENT';
    }

    // for the change itself only, not for what its delivery to colleagues sets off
    protected function createITipBroker(): Sabre\VObject\ITip\Broker
    {
        $broker = parent::createITipBroker();
        $broker->scheduleAgentServerRules = !$this->every_letter;
        $this->every_letter = false;
        return $broker;
    }

    // Sabre's (a deleted meeting is cancelled, a deleted invitation declined), as the calendar's owner
    public function beforeUnbind($path)
    {
        if ($this->server->httpRequest->getMethod() === 'MOVE') {
            return;
        }
        $node = $this->server->tree->getNodeForPath($path);
        if (!$node instanceof Sabre\CalDAV\ICalendarObject || $node instanceof Sabre\CalDAV\Schedule\ISchedulingObject
            || !$this->scheduleReply($this->server->httpRequest)) {
            return;
        }
        $calendar = $this->server->tree->getNodeForPath(Sabre\Uri\split($path)[0]);
        $owner = self::owner($calendar, $this->names);
        $meeting = Sabre\VObject\Reader::read($node->get());
        $this->letters_of_outlook($owner, $meeting);
        $this->every_letter = $this->sends_no_letters($meeting);
        foreach ($this->createITipBroker()->parseEvent(null, $this->getAddressesForPrincipal($owner), $meeting) as $message) {
            $this->deliver($message);
        }
        $meeting->destroy();
    }

    // a meeting saved in the owner's calendar with the user as its organizer: the owner's, sent by the user
    public function organizer(RequestInterface $request, ResponseInterface $response, Sabre\VObject\Component\VCalendar $vCal,
        $calendarPath, &$modified, $isNew): void
    {
        $calendar = $this->server->tree->getNodeForPath($calendarPath);
        $owner = substr(self::owner($calendar, $this->names), strlen('principals/'));
        $user = substr((string) $calendar->getOwner(), strlen('principals/'));
        if ($owner === $user) {
            return;
        }
        $changed = false;
        // who made a meeting there for the owner is kept when a program leaves it out of a change
        $sent = [];
        if (!$isNew) {
            $old = Sabre\VObject\Reader::read($this->server->tree->getNodeForPath($request->getPath())->get());
            foreach ($old->select('VEVENT') as $event) {
                if (isset($event->ORGANIZER['SENT-BY'])) {
                    $sent[strtolower(trim((string) $event->ORGANIZER))] = (string) $event->ORGANIZER['SENT-BY'];
                }
            }
            $old->destroy();
        }
        foreach ($vCal->select('VEVENT') as $event) {
            $organizer = isset($event->ORGANIZER) ? strtolower(preg_replace('/^mailto:/i', '', trim((string) $event->ORGANIZER))) : '';
            if ($organizer !== '' && !isset($event->ORGANIZER['SENT-BY']) && isset($sent[strtolower(trim((string) $event->ORGANIZER))])) {
                $event->ORGANIZER['SENT-BY'] = $sent[strtolower(trim((string) $event->ORGANIZER))];
                $modified = true;
            }
            if ($organizer === $user) {
                $event->ORGANIZER = 'mailto:' . $owner;
                $event->ORGANIZER['CN'] = $this->names->person($owner);
                $event->ORGANIZER['SENT-BY'] = 'mailto:' . $user;
                $changed = true;
                // the organizer's own entry among the attendees (phones add one) is the owner's too
                $listed = array_map(fn($a) => strtolower(preg_replace('/^mailto:/i', '', trim((string) $a))), $event->select('ATTENDEE'));
                if (!in_array($owner, $listed, true)) {
                    foreach ($event->select('ATTENDEE') as $attendee) {
                        if (strtolower(preg_replace('/^mailto:/i', '', trim((string) $attendee))) === $user) {
                            $attendee->setValue('mailto:' . $owner);
                            $attendee['CN'] = $this->names->person($owner);
                        }
                    }
                }
            } elseif ($organizer === $owner) {
                // (the webmail writes the owner without a name)
                if (!isset($event->ORGANIZER['CN'])) {
                    $event->ORGANIZER['CN'] = $this->names->person($owner);
                    $modified = true;
                }
                // a new meeting the user made there for the owner (an iPad writes the owner, without SENT-BY)
                if ($isNew && !isset($event->ORGANIZER['SENT-BY'])) {
                    $event->ORGANIZER['SENT-BY'] = 'mailto:' . $user;
                    $changed = true;
                }
            }
        }
        if ($changed) {
            $modified = true;
            $summary = preg_replace('/[^\x20-\x7e]/', '?', substr((string) ($vCal->VEVENT->SUMMARY ?? ''), 0, 60));
            @file_put_contents(__DIR__ . '/logs/meetings.log', sprintf("%s %s by %s: organizer %s (sent by %s)\n",
                date('Y-m-d H:i:s'), $summary, $user, $owner, $user), FILE_APPEND | LOCK_EX);
        }
    }

    // Outlook (classic) with CalDav Synchronizer sends the letters of its meetings itself (invitations, changes,
    // answers) and marks the organizer and every attendee SCHEDULE-AGENT=CLIENT, so the server sends none of its own
    // (RFC 6638). Colleagues would then get only the letter, which doesn't go into their calendars (FlashlightLetters
    // takes only letters from outside). The mark is dropped for the people of the owner's own domain: the server puts
    // the meeting into their calendars and brings their answers back, as for meetings of the webmail and phones (the
    // organizer's mark goes too: Sabre copies it into the colleagues' meetings, where it would stop their answers).
    // People outside keep it and get only Outlook's letters (letters_of_outlook).
    // In a manager's calendar Outlook takes the meeting an assistant made there for a received one, and lists its
    // organizer, the manager, among the attendees too, waiting for an answer. The manager stays as the server has them:
    // not listed, or with their answer.
    public function outlook(RequestInterface $request, ResponseInterface $response, Sabre\VObject\Component\VCalendar $vCal,
        $calendarPath, &$modified, $isNew): void
    {
        if (strncasecmp((string) $request->getHeader('User-Agent'), 'CalDavSynchronizer/', 19) !== 0) {
            return;
        }
        $owner = substr(self::owner($this->server->tree->getNodeForPath($calendarPath), $this->names), strlen('principals/'));
        $domain = strtolower((string) strrchr($owner, '@'));
        $address = fn($person) => strtolower(preg_replace('/^mailto:/i', '', trim((string) $person)));
        $listed = null;
        foreach ($vCal->select('VEVENT') as $event) {
            // an invitation Outlook saved from its letter is kept under the organizer's own UID, not Outlook's one with
            // that UID inside: the organizer's changes are looked for by it (and would make a second event)
            if (($uid = FlashlightMeetings::wrapped_uid((string) $event->UID)) !== null) {
                $event->UID = $uid;
                $modified = true;
            }
            foreach (isset($event->ORGANIZER) && $address($event->ORGANIZER) === $owner ? $event->select('ATTENDEE') : [] as $attendee) {
                if ($address($attendee) !== $owner || !in_array(strtoupper((string) ($attendee['PARTSTAT'] ?? '')), ['', 'NEEDS-ACTION'], true)) {
                    continue;
                }
                if ($listed === null) {
                    $listed = false;
                    if (!$isNew) {
                        $old = Sabre\VObject\Reader::read($this->server->tree->getNodeForPath($request->getPath())->get());
                        foreach ($old->select('VEVENT') as $was) {
                            $listed = $listed || in_array($owner, array_map($address, $was->select('ATTENDEE')), true);
                        }
                        $old->destroy();
                    }
                }
                if ($listed) {
                    $attendee['PARTSTAT'] = 'ACCEPTED';
                    unset($attendee['RSVP']);
                } else {
                    $event->remove($attendee);
                }
                $modified = true;
            }
            foreach ([...$event->select('ORGANIZER'), ...$event->select('ATTENDEE')] as $person) {
                if (isset($person['SCHEDULE-AGENT']) && strtoupper((string) $person['SCHEDULE-AGENT']) === 'CLIENT'
                    && strtolower((string) strrchr(trim((string) $person), '@')) === $domain) {
                    unset($person['SCHEDULE-AGENT']);
                    $modified = true;
                }
            }
        }
    }
}

// The "Colleagues (<domain>)" address book of mail programs and phones (CardDAV): the active mailboxes of the user's
// own mail domain with their names and phones, as the webmail's "Colleagues" book but without its groups (a phone can't invite
// a group's people). Read only: the book and its cards give their owner the read right alone, and every write is
// refused. Its ID is the user's principal, so each card knows whose it is.
class FlashlightColleagues extends Sabre\CardDAV\Backend\AbstractBackend
{
    private array $cards = [];

    public function __construct(private PDO $pdo)
    {
    }

    public function getAddressBooksForUser($principalUri)
    {
        if (($domain = self::domain($principalUri)) === null) {
            return [];
        }
        return [[
            'id' => $principalUri,
            'uri' => 'colleagues',
            'principaluri' => $principalUri,
            '{DAV:}displayname' => 'Colleagues (' . $domain . ')',
            '{' . Sabre\CardDAV\Plugin::NS_CARDDAV . '}addressbook-description' => 'People of ' . $domain,
            '{http://calendarserver.org/ns/}getctag' => md5(implode(' ', array_column($this->cards($principalUri), 'etag'))),
        ]];
    }

    public function getCards($addressBookId)
    {
        return array_values($this->cards($addressBookId));
    }

    public function getCard($addressBookId, $cardUri)
    {
        return $this->cards($addressBookId)[$cardUri] ?? false;
    }

    public function getMultipleCards($addressBookId, array $uris)
    {
        $cards = $this->cards($addressBookId);
        return array_values(array_filter(array_map(fn($uri) => $cards[$uri] ?? null, $uris)));
    }

    public function updateAddressBook($addressBookId, Sabre\DAV\PropPatch $propPatch)
    {
    }

    public function createAddressBook($principalUri, $url, array $properties)
    {
        throw new Sabre\DAV\Exception\Forbidden('There are no address books of your own here');
    }

    public function deleteAddressBook($addressBookId)
    {
        throw new Sabre\DAV\Exception\Forbidden('The colleagues\' address book is read only');
    }

    public function createCard($addressBookId, $cardUri, $cardData)
    {
        throw new Sabre\DAV\Exception\Forbidden('The colleagues\' address book is read only');
    }

    public function updateCard($addressBookId, $cardUri, $cardData)
    {
        throw new Sabre\DAV\Exception\Forbidden('The colleagues\' address book is read only');
    }

    public function deleteCard($addressBookId, $cardUri)
    {
        throw new Sabre\DAV\Exception\Forbidden('The colleagues\' address book is read only');
    }

    private static function domain(string $principalUri): ?string
    {
        return preg_match('#^principals/[^/@]+@([^/@]+)$#', $principalUri, $m) ? strtolower($m[1]) : null;
    }

    // the cards by file name (vCard 3.0: name, structured name with the last word as the family name, address,
    // phones in the international form as the webmail keeps them: the phone shows them its own way; a work
    // extension follows a pause ","; an internal number alone stays as it is)
    private function cards(string $principalUri): array
    {
        if (isset($this->cards[$principalUri])) {
            return $this->cards[$principalUri];
        }
        $cards = [];
        if (($domain = self::domain($principalUri)) !== null) {
            $people = $this->pdo->prepare('SELECT email, name, phone_work, phone_ext, phone_mobile'
                . ' FROM roundcube.directory_mailbox WHERE domain = ? ORDER BY email');
            $people->execute([$domain]);
            foreach ($people->fetchAll(PDO::FETCH_NUM) as [$email, $name, $work, $ext, $mobile]) {
                $email = strtolower((string) $email);
                $name = trim((string) $name);
                $words = $name === '' ? [] : preg_split('/\s+/u', $name);
                $family = count($words) > 1 ? array_pop($words) : '';
                $uid = 'colleague-' . md5($email);
                $card = new Sabre\VObject\Component\VCard(['VERSION' => '3.0', 'PRODID' => '-//Flashlight//Colleagues//EN',
                    'UID' => $uid, 'FN' => $name !== '' ? $name : $email, 'N' => [$family, implode(' ', $words), '', '', '']]);
                $card->add('EMAIL', $email, ['TYPE' => ['INTERNET', 'WORK']]);
                if ((string) $mobile !== '') {
                    $card->add('TEL', $mobile, ['TYPE' => ['CELL', 'VOICE']]);
                }
                if ((string) $work !== '' || (string) $ext !== '') {
                    $card->add('TEL', (string) $work !== '' ? $work . ((string) $ext !== '' ? ',' . $ext : '') : $ext,
                        ['TYPE' => ['WORK', 'VOICE']]);
                }
                $data = $card->serialize();
                $card->destroy();
                $cards[$uid . '.vcf'] = ['uri' => $uid . '.vcf', 'carddata' => $data, 'etag' => '"' . md5($data) . '"',
                    'size' => strlen($data), 'lastmodified' => null,
                    'acl' => [['privilege' => '{DAV:}read', 'principal' => $principalUri, 'protected' => true]]];
            }
        }
        return $this->cards[$principalUri] = $cards;
    }
}

// the address book nodes, giving their owner the read right alone (FlashlightColleagues)
class FlashlightAddressBookRoot extends Sabre\CardDAV\AddressBookRoot
{
    public function getChildForPrincipal(array $principal)
    {
        return new FlashlightAddressBookHome($this->carddavBackend, $principal['uri']);
    }
}

class FlashlightAddressBookHome extends Sabre\CardDAV\AddressBookHome
{
    public function getChildren()
    {
        return array_map(fn($book) => new FlashlightAddressBook($this->carddavBackend, $book),
            $this->carddavBackend->getAddressBooksForUser($this->principalUri));
    }

    public function getACL()
    {
        return [['privilege' => '{DAV:}read', 'principal' => $this->principalUri, 'protected' => true]];
    }
}

class FlashlightAddressBook extends Sabre\CardDAV\AddressBook
{
    public function getACL()
    {
        return [['privilege' => '{DAV:}read', 'principal' => $this->addressBookInfo['principaluri'], 'protected' => true]];
    }

    public function getChildACL()
    {
        return $this->getACL();
    }
}

class FlashlightNames
{
    private static array $people = [];

    public function __construct(private PDO $pdo)
    {
    }

    // a person's name in PostfixAdmin, '' if none
    public function person(string $email): string
    {
        if (!isset(self::$people[$email])) {
            $name = $this->pdo->prepare('SELECT name FROM roundcube.directory_mailbox WHERE email = ?');
            $name->execute([$email]);
            self::$people[$email] = trim((string) $name->fetchColumn());
        }
        return self::$people[$email];
    }

    // a calendar without a name of its own, as its owner sees it: the person's name, or the address before the @
    public function own(string $email): string
    {
        return $this->person($email) !== '' ? $this->person($email) : strstr($email, '@', true);
    }

    // the owner as mail programs show it with a shared calendar, short for phones: "Name (user@)", or "user@" (the
    // domain is the user's own: shared calendars stay within it)
    public function label(string $email): string
    {
        $user = strstr($email, '@', true) . '@';
        return $this->person($email) !== '' ? $this->person($email) . ' (' . $user . ')' : $user;
    }

    // [the owner's address, the calendar's name of its own or null] of a calendar
    public function owner(int $calendarId): ?array
    {
        $owner = $this->pdo->prepare('SELECT principaluri, displayname FROM calendarinstances WHERE calendarid = ? AND access = 1');
        $owner->execute([$calendarId]);
        $row = $owner->fetch(PDO::FETCH_ASSOC);
        return $row ? [substr($row['principaluri'], strlen('principals/')), $row['displayname']] : null;
    }

    // a shared calendar the user didn't rename, owner first: in mail programs "Name (user@): calendar" ("Name (user@)"
    // for the owner's first calendar); the webmail gets the owner's name of it alone and puts "Name (address)" before
    // it itself
    public function shared(int $calendarId, bool $webmail): ?string
    {
        if (!$owner = $this->owner($calendarId)) {
            return null;
        }
        [$email, $name] = $owner;
        if ($webmail) {
            return $name ?? $this->own($email);
        }
        return $name === null ? $this->label($email) : $this->label($email) . ': ' . $name;
    }
}

class FlashlightCalendars extends Sabre\CalDAV\Backend\PDO
{
    // The Kolab calendar sends the whole sharing list back with every change, the owner too (as the Cyrus server
    // wants it); the owner isn't a sharee, so that entry is left out (Sabre would fail on it). Sabre copies the
    // calendar's name to the people it is shared with: they get none of their own, so they see the owner's.
    public function updateInvites($calendarId, array $sharees)
    {
        $owner = $this->pdo->prepare('SELECT principaluri, displayname FROM calendarinstances WHERE calendarid = ? AND access = 1');
        $owner->execute([$calendarId[0]]);
        $owner = $owner->fetch(PDO::FETCH_ASSOC);
        $sharees = array_values(array_filter($sharees, fn($s) =>
            $s->access !== Sabre\DAV\Sharing\Plugin::ACCESS_SHAREDOWNER && $s->principal !== $owner['principaluri']));
        if ($sharees) {
            $access = $this->pdo->prepare('SELECT id, access FROM calendarinstances WHERE calendarid = ? AND access IN (2, 3)');
            $access->execute([$calendarId[0]]);
            $before = $access->fetchAll(PDO::FETCH_KEY_PAIR);
            parent::updateInvites($calendarId, $sharees);
            $this->pdo->prepare('UPDATE calendarinstances SET displayname = NULL
                WHERE calendarid = ? AND access IN (2, 3) AND displayname <=> ?')->execute([$calendarId[0], $owner['displayname']]);
            $access->execute([$calendarId[0]]);
            $after = $access->fetchAll(PDO::FETCH_KEY_PAIR);
            // a person who may now change the calendar, or only read it, sees its confidential events otherwise:
            // their programs learn it from the calendar's changes (they download only what changed)
            if (array_diff_assoc(array_intersect_key($after, $before), $before)) {
                $marked = $this->pdo->prepare("SELECT uri, calendardata FROM calendarobjects WHERE calendarid = ? AND calendardata LIKE '%CONFIDENTIAL%'");
                $marked->execute([$calendarId[0]]);
                foreach ($marked->fetchAll(PDO::FETCH_KEY_PAIR) as $uri => $data) {
                    if (preg_match('/^CLASS(?:;[^:\r\n]*)?:\s*CONFIDENTIAL\s*$/mi', (string) $data)) {
                        $this->addChange($calendarId[0], $uri, 2);
                    }
                }
            }
        }
    }

    // A name saved that is the one shown anyway (the webmail sends the name with every change of a calendar's
    // settings, its color for example) keeps the calendar without a name of its own, so it goes on following the
    // owner's name
    public function updateCalendar($calendarId, Sabre\DAV\PropPatch $propPatch)
    {
        $mutations = $propPatch->getMutations();
        if (isset($mutations['{DAV:}displayname']) && is_string($mutations['{DAV:}displayname'])) {
            [$calendar, $instance] = $calendarId;
            $names = new FlashlightNames($this->pdo);
            $access = $this->pdo->prepare('SELECT access FROM calendarinstances WHERE id = ?');
            $access->execute([$instance]);
            $owner = $names->owner($calendar);
            $shown = (int) $access->fetchColumn() === 1
                ? ($owner ? [$names->own($owner[0])] : [])
                : [$names->shared($calendar, true), $names->shared($calendar, false)];
            if (in_array(trim($mutations['{DAV:}displayname']), $shown, true)) {
                $propPatch->handle('{DAV:}displayname', function () use ($instance) {
                    $this->pdo->prepare('UPDATE calendarinstances SET displayname = NULL WHERE id = ?')->execute([$instance]);
                    return true;
                });
            }
        }
        parent::updateCalendar($calendarId, $propPatch);
    }

    // Events marked private or confidential (CLASS) in a shared calendar: the people it is shared with see only
    // their time, as "Busy" - private ones always, confidential ones if they may only read the calendar (those who
    // may change it see confidential events in full, to keep the owner's schedule). A class a program made up counts
    // as private (RFC 5545). FlashlightPrivate keeps these events from being changed by those who see them as "Busy".
    private array $access = [];
    // the calendar searched by calendarQuery (its filters test what the user sees)
    private ?array $query = null;

    // the user's access to a calendar ([calendar id, instance id]): 1 own, 2 read, 3 read-write
    private function access(array $calendarId): int
    {
        if (!isset($this->access[$calendarId[1]])) {
            $access = $this->pdo->prepare('SELECT access FROM calendarinstances WHERE id = ?');
            $access->execute([$calendarId[1]]);
            $this->access[$calendarId[1]] = (int) $access->fetchColumn();
        }
        return $this->access[$calendarId[1]];
    }

    public static function hidden(string $data, int $access): bool
    {
        if ($access === Sabre\DAV\Sharing\Plugin::ACCESS_SHAREDOWNER
            || !preg_match_all('/^CLASS(?:;[^:\r\n]*)?:([^\r\n]*)/mi', $data, $classes)) {
            return false;
        }
        foreach ($classes[1] as $class) {
            $class = strtoupper(trim($class));
            if ($class !== 'PUBLIC' && ($class !== 'CONFIDENTIAL' || $access !== Sabre\DAV\Sharing\Plugin::ACCESS_READWRITE)) {
                return true;
            }
        }
        return false;
    }

    // what the user sees of an event: null if all of it, else the "Busy" copy (its time, repetition and status),
    // marked X-FLASHLIGHT-BUSY (programs keep it when they write the event back: FlashlightPrivate)
    private function busy(array $calendarId, $data): ?string
    {
        $data = is_resource($data) ? stream_get_contents($data) : (string) $data;
        if (!self::hidden($data, $this->access($calendarId))) {
            return null;
        }
        $calendar = Sabre\VObject\Reader::read($data);
        $keep = ['UID', 'DTSTAMP', 'DTSTART', 'DTEND', 'DURATION', 'DUE', 'RRULE', 'RDATE', 'EXDATE', 'RECURRENCE-ID',
            'TRANSP', 'STATUS', 'CLASS'];
        foreach ($calendar->children() as $child) {
            if ($child instanceof Sabre\VObject\Property) {
                if (!in_array($child->name, ['VERSION', 'PRODID', 'CALSCALE'], true)) {
                    $calendar->remove($child);
                }
            } elseif ($child->name !== 'VTIMEZONE') {
                foreach ($child->children() as $part) {
                    if (!$part instanceof Sabre\VObject\Property || !in_array($part->name, $keep, true)) {
                        $child->remove($part);
                    }
                }
                $child->add('SUMMARY', 'Busy');
                $child->add('X-FLASHLIGHT-BUSY', 'TRUE');
            }
        }
        $busy = $calendar->serialize();
        $calendar->destroy();
        return $busy;
    }

    private function shown(array $calendarId, array $object): array
    {
        if (isset($object['calendardata']) && ($busy = $this->busy($calendarId, $object['calendardata'])) !== null) {
            $object['calendardata'] = $busy;
            $object['etag'] = '"' . md5($busy) . '"';
            $object['size'] = strlen($busy);
        }
        return $object;
    }

    // the list of a calendar's events gives the "Busy" copies' etags and sizes
    public function getCalendarObjects($calendarId)
    {
        $objects = parent::getCalendarObjects($calendarId);
        if ($this->access($calendarId) === Sabre\DAV\Sharing\Plugin::ACCESS_SHAREDOWNER) {
            return $objects;
        }
        $marked = $this->pdo->prepare("SELECT uri, calendardata FROM calendarobjects WHERE calendarid = ? AND calendardata LIKE '%CLASS%'");
        $marked->execute([$calendarId[0]]);
        $busy = [];
        foreach ($marked->fetchAll(PDO::FETCH_KEY_PAIR) as $uri => $data) {
            if (($copy = $this->busy($calendarId, $data)) !== null) {
                $busy[$uri] = $copy;
            }
        }
        foreach ($objects as &$object) {
            if (isset($busy[$object['uri']])) {
                $object['etag'] = '"' . md5($busy[$object['uri']]) . '"';
                $object['size'] = strlen($busy[$object['uri']]);
            }
        }
        return $objects;
    }

    public function getCalendarObject($calendarId, $objectUri)
    {
        $object = parent::getCalendarObject($calendarId, $objectUri);
        return $object ? $this->shown($calendarId, $object) : null;
    }

    public function getMultipleCalendarObjects($calendarId, array $uris)
    {
        return array_map(fn($object) => $this->shown($calendarId, $object), parent::getMultipleCalendarObjects($calendarId, $uris));
    }

    // Busy times are moments, but an all-day event is only a date, and some events have a time without a time zone:
    // when they are depends on where the person is. The standard's answer is the calendar's own zone
    // (calendar-timezone, RFC 4791), which hardly any program sets; Sabre then takes UTC, and an all-day event would
    // make a person in New York busy from 7 PM the evening before. Here it is the zone of the person's main calendar,
    // else the server's (the template's TimeZone). True while busy times are worked out:
    public bool $busyTimes = false;
    private const ZONE = '{' . Sabre\CalDAV\Plugin::NS_CALDAV . '}calendar-timezone';

    public function zone(array $calendars): DateTimeZone
    {
        foreach ($calendars as $calendar) {
            if ($calendar['uri'] === 'default' && ($calendar['share-access'] ?? 1) == 1 && !empty($calendar[self::ZONE])) {
                try {
                    return Sabre\VObject\Reader::read($calendar[self::ZONE])->VTIMEZONE->getTimeZone();
                } catch (Throwable) {
                    // not a time zone: the server's
                }
            }
        }
        return new DateTimeZone(date_default_timezone_get());
    }

    // for Sabre, which takes the zone from the calendars
    public function getCalendarsForUser($principalUri)
    {
        $calendars = parent::getCalendarsForUser($principalUri);
        if ($this->busyTimes) {
            $zone = "BEGIN:VCALENDAR\r\nBEGIN:VTIMEZONE\r\nTZID:" . $this->zone($calendars)->getName()
                . "\r\nEND:VTIMEZONE\r\nEND:VCALENDAR\r\n";
            foreach ($calendars as &$calendar) {
                $calendar[self::ZONE] = $zone;
            }
        }
        return $calendars;
    }

    // A busy time without length: an event that ends when the asked time begins, or begins when it ends
    public static function dropEmptyTimes(Sabre\VObject\Component\VCalendar $calendar): void
    {
        foreach ($calendar->VFREEBUSY->select('FREEBUSY') as $time) {
            [$from, $to] = explode('/', (string) $time);
            if ($from === $to) {
                $calendar->VFREEBUSY->remove($time);
            }
        }
    }

    public function calendarQuery($calendarId, array $filters)
    {
        // Sabre searches all-day events in UTC: for busy times a day more on both sides, so that none is missed (what
        // is outside the asked time is left out when the times are put together)
        if ($this->busyTimes && isset($filters['comp-filters'][0]['time-range'])) {
            $range = &$filters['comp-filters'][0]['time-range'];
            $range['start'] = DateTimeImmutable::createFromInterface($range['start'])->modify('-1 day');
            $range['end'] = DateTimeImmutable::createFromInterface($range['end'])->modify('+1 day');
            unset($range);
        }
        $this->query = $calendarId;
        try {
            return parent::calendarQuery($calendarId, $filters);
        } finally {
            $this->query = null;
        }
    }

    protected function validateFilterForObject(array $object, array $filters)
    {
        if ($this->query && isset($object['calendardata'])) {
            $object = $this->shown($this->query, $object);
        }
        return parent::validateFilterForObject($object, $filters);
    }
}

// An event a person sees as "Busy" (FlashlightCalendars) can't be changed, deleted, moved or written over by them: a
// calendar they may change doesn't tell their program which events are closed, so the server refuses it as a missing
// right ({DAV:}need-privileges, which programs take as "read-only").
// A "Busy" copy (X-FLASHLIGHT-BUSY) never goes over the real event: a program still has it after the person got the
// right to see the event in full (the iPad's calendar may skip that change, and its "move to another calendar" moves
// the real event, then writes its own copy over it). The server answers that the program's copy is out of date
// (412), and the program downloads the real event.
class FlashlightPrivate
{
    private const BUSY = '/^X-FLASHLIGHT-BUSY[;:]/mi';

    public function __construct(private PDO $pdo, private Sabre\DAV\Server $server)
    {
    }

    public function guard(RequestInterface $request, ResponseInterface $response): void
    {
        $method = $request->getMethod();
        $path = $request->getPath();
        $this->check($path, $method === 'PUT' ? '{DAV:}write-content' : '{DAV:}unbind');
        if (in_array($method, ['MOVE', 'COPY'], true) && $request->getHeader('Destination')) {
            $this->check($this->server->calculateUri($request->getHeader('Destination')), '{DAV:}write-content');
        }
        if ($method === 'PUT') {
            $body = $request->getBodyAsString();
            $request->setBody($body);
            if (preg_match(self::BUSY, $body) && ($stored = $this->stored($path)) && !preg_match(self::BUSY, $stored[1])) {
                throw new Sabre\DAV\Exception\PreconditionFailed('The event changed: download it again', 'If-Match');
            }
        }
    }

    private function check(string $path, string $privilege): void
    {
        if (($stored = $this->stored($path)) && $stored[0] !== Sabre\DAV\Sharing\Plugin::ACCESS_SHAREDOWNER
            && FlashlightCalendars::hidden($stored[1], $stored[0])) {
            throw new Sabre\DAVACL\Exception\NeedPrivileges($path, [$privilege]);
        }
    }

    // an event as it is stored, with the user's access to its calendar: [access, data], or null
    private function stored(string $path): ?array
    {
        if (!$this->server->tree->nodeExists($path)) {
            return null;
        }
        [$parentPath, $name] = Sabre\Uri\split($path);
        $calendar = $this->server->tree->getNodeForPath($parentPath);
        if (!$calendar instanceof Sabre\CalDAV\SharedCalendar) {
            return null;
        }
        $data = $this->pdo->prepare('SELECT calendardata FROM calendarobjects WHERE calendarid = ? AND uri = ?');
        $data->execute([(int) substr($calendar->getShareResourceUri(), strlen('/ns/share/')), $name]);
        $data = $data->fetchColumn();
        return $data === false ? null : [$calendar->getShareAccess(), is_resource($data) ? stream_get_contents($data) : (string) $data];
    }
}

class FlashlightAuth extends Sabre\DAV\Auth\Backend\AbstractBasic
{
    // a good password check is remembered this long (a changed password works at once; the old one still works
    // for up to this long on a device that used it)
    private const CACHE_SECONDS = 600;
    // a calendar shared with the user gets the color of the palette chosen by its owner (the same for all of that
    // owner's calendars); the user can change it
    private const PALETTE = ['#E53935', '#43A047', '#FB8C00', '#8E24AA', '#00ACC1', '#6D4C41', '#D81B60', '#7CB342',
        '#3949AB', '#F4511E'];

    public function __construct(private PDO $pdo, private Sabre\CalDAV\Backend\PDO $calendars,
        private FlashlightPrincipals $principals, private string $cache_key)
    {
        $this->realm = 'Mail';
    }

    // the address in lower case is the user's name everywhere
    public function check(RequestInterface $request, ResponseInterface $response)
    {
        $auth = new Sabre\HTTP\Auth\Basic($this->realm, $request, $response);
        $credentials = $auth->getCredentials();
        if (!$credentials) {
            return [false, "No 'Authorization: Basic' header found"];
        }
        $user = strtolower(trim($credentials[0]));
        if (!$this->validateUserPass($user, $credentials[1])) {
            return [false, 'Username or password was incorrect'];
        }
        // the letters to people outside go with the user's own sign-in (FlashlightImip)
        FlashlightImip::$login = [$user, $credentials[1]];
        return [true, $this->principalPrefix . $user];
    }

    protected function validateUserPass($username, $password)
    {
        if (!preg_match('/^[^\s@]+@[^\s@]+$/', $username) || $password === '') {
            $this->failed($username, $password, true);
            return false;
        }
        $ok = $this->password_ok($username, $password);
        if ($ok !== true) {
            // (no answer from Dovecot isn't a wrong password: neither remembered nor reported)
            if ($ok === false) {
                $this->failed($username, $password, false);
            }
            return false;
        }
        $uri = 'principals/' . $username;
        $this->principals->provision($username);
        $this->principals->domain = strtolower(strrchr($username, '@'));
        $this->shared_calendars($username, $uri);
        // the user's scheduling inbox keeps a copy of each meeting message delivered to them (the meeting itself is
        // in the calendar); only Apple's programs read and remove them, so older ones go after 30 days
        $this->pdo->prepare('DELETE FROM schedulingobjects WHERE principaluri = ? AND lastmodified < ?')
            ->execute([$uri, time() - 30 * 86400]);
        // the versions answers made (FlashlightMeetings): a program is weeks behind at most
        $this->pdo->prepare('DELETE FROM flashlight_answer_versions WHERE created < ?')->execute([time() - 30 * 86400]);
        return true;
    }

    // The sign-in cache keeps an HMAC of the address and password, never the password. A wrong password tried again
    // within 10 minutes from the same address (failed() remembers it) is refused at once, without asking Dovecot.
    // true: right, false: wrong, null: Dovecot gave no answer.
    private function password_ok(string $username, string $password): ?bool
    {
        $mac = hash_hmac('sha256', $username . "\0" . $password, $this->cache_key, true);
        $cached = $this->pdo->prepare('SELECT mac FROM flashlight_auth_cache WHERE username = ? AND expires > ?');
        $cached->execute([$username, time()]);
        $known = $cached->fetchColumn();
        if ($known !== false && hash_equals($known, $mac)) {
            return true;
        }
        $failed = $this->pdo->prepare('SELECT 1 FROM flashlight_auth_failures WHERE mac = ? AND expires > ?');
        $failed->execute([$this->failure_mac($username, $password), time()]);
        if ($failed->fetchColumn()) {
            return false;
        }
        $ok = self::imap_login($username, $password);
        if ($ok === true) {
            $this->pdo->prepare('REPLACE INTO flashlight_auth_cache (username, mac, expires) VALUES (?, ?, ?)')
                ->execute([$username, $mac, time() + self::CACHE_SECONDS]);
            $this->pdo->prepare('DELETE FROM flashlight_auth_cache WHERE expires < ?')->execute([time()]);
        }
        return $ok;
    }

    // One IMAP login to Dovecot (AUTHENTICATE PLAIN with the initial response), telling it the client's address first
    // (IMAP ID, trusted from 127.0.0.1: login_trusted_networks in dovecot.conf): Dovecot logs that address, and its
    // slow-down after failed logins (when it is on: without fail2ban) hits that address, not every user of the calendar
    // (all of whose checks come from 127.0.0.1). fail2ban's IMAP jails skip these logins (lip=127.0.0.1); dav-auth
    // counts them.
    private static function imap_login(string $user, string $password): ?bool
    {
        $s = @stream_socket_client('tcp://127.0.0.1:143', $errno, $error, 5);
        if (!$s) {
            return null;
        }
        stream_set_timeout($s, 15);
        fgets($s);
        $client = $_SERVER['REMOTE_ADDR'] ?? '';
        if (filter_var($client, FILTER_VALIDATE_IP)) {
            fwrite($s, 'a ID ("x-originating-ip" "' . $client . '")' . "\r\n");
            while (($line = fgets($s)) !== false && strncmp($line, 'a ', 2) !== 0) {
            }
        }
        fwrite($s, 'b AUTHENTICATE PLAIN ' . base64_encode("\0$user\0$password") . "\r\n");
        $ok = null;
        while (($line = fgets($s)) !== false) {
            if (strncmp($line, 'b ', 2) === 0) {
                $ok = strncmp($line, 'b OK', 4) === 0;
                break;
            }
        }
        fwrite($s, "c LOGOUT\r\n");
        fclose($s);
        return $ok;
    }

    private function failure_mac(string $username, string $password): string
    {
        return hash_hmac('sha256', ($_SERVER['REMOTE_ADDR'] ?? '-') . "\0" . $username . "\0" . $password, $this->cache_key, true);
    }

    // A wrong password, remembered for 10 minutes (an HMAC of the address, name and password) and reported for
    // fail2ban once: a program with an old or mistyped password retries it at every sync (DAVx5 several times at
    // once), and that isn't guessing; every other password counts. The client's address comes before the name it
    // tried, which is cut and cleaned (a name can't fake an address in the line).
    private function failed(string $username, string $password, bool $always): void
    {
        $this->pdo->prepare('DELETE FROM flashlight_auth_failures WHERE expires < ?')->execute([time()]);
        $new = $this->pdo->prepare('INSERT IGNORE INTO flashlight_auth_failures (mac, expires) VALUES (?, ?)');
        $new->execute([$this->failure_mac($username, $password), time() + 600]);
        if (!$new->rowCount() && !$always) {
            return;
        }
        $name = substr(preg_replace('/[^\x21-\x7e]/', '?', $username), 0, 100);
        @file_put_contents(__DIR__ . '/logs/auth.log', sprintf("%s DAV login failed from %s for user %s\n",
            date('Y-m-d H:i:s'), $_SERVER['REMOTE_ADDR'] ?? '-', $name), FILE_APPEND | LOCK_EX);
    }

    // Calendars shared with the user before their first sign-in waited without a principal (Sabre marks them
    // invalid): now they are theirs, if the owner is of the same domain. A newly shared calendar (Sabre copies the
    // owner's color to it) gets the owner's color of the palette, once (flashlight_shares_colored remembers it):
    // the user may change it.
    private function shared_calendars(string $username, string $uri): void
    {
        $waiting = $this->pdo->prepare("SELECT i.id, o.principaluri AS owner FROM calendarinstances i
            JOIN calendarinstances o ON o.calendarid = i.calendarid AND o.access = 1
            WHERE i.principaluri IS NULL AND LOWER(i.share_href) = ?");
        $waiting->execute(['mailto:' . $username]);
        $claim = $this->pdo->prepare('UPDATE calendarinstances SET principaluri = ?, share_invitestatus = 2 WHERE id = ?');
        foreach ($waiting->fetchAll(PDO::FETCH_ASSOC) as $row) {
            if (strtolower((string) strrchr($row['owner'], '@')) === strtolower(strrchr($username, '@'))) {
                $claim->execute([$uri, $row['id']]);
            }
        }
        $new = $this->pdo->prepare('SELECT i.id, o.principaluri AS owner FROM calendarinstances i
            JOIN calendarinstances o ON o.calendarid = i.calendarid AND o.access = 1
            WHERE i.principaluri = ? AND i.access IN (2, 3)
              AND i.id NOT IN (SELECT instance_id FROM flashlight_shares_colored)');
        $new->execute([$uri]);
        $color = $this->pdo->prepare('UPDATE calendarinstances SET calendarcolor = ? WHERE id = ?');
        $seen = $this->pdo->prepare('INSERT IGNORE INTO flashlight_shares_colored (instance_id) VALUES (?)');
        foreach ($new->fetchAll(PDO::FETCH_ASSOC) as $row) {
            $color->execute([self::PALETTE[crc32($row['owner']) % count(self::PALETTE)], $row['id']]);
            $seen->execute([$row['id']]);
        }
    }
}

// Letters about meetings from people outside (iMIP): Dovecot hands each delivered letter with a calendar part to
// http://127.0.0.1:8008/dav/imip/<mailbox> (a Sieve script, with a key written by base.sh), and the meeting goes
// into the user's calendar, as the admin's settings let it (/mnt/mailserver/etc/calendar/custom.ini):
// - an answer to the user's meeting (REPLY, answers_from_outside = yes) is taken into the meeting, from an attendee
//   answering for themselves, not to an older version of it;
// - an invitation (REQUEST, invitations_from_outside = all or known) goes into the user's first calendar, waiting
//   for the user's answer, if the user is invited and, with "known", knows the organizer (wrote to them or has them
//   in contacts, as Roundcube keeps them, or has a meeting with them); its changes and its cancellation (CANCEL)
//   change the meeting. A change or cancellation of one occurrence of a series is left to the letter (Sabre would
//   change the whole series).
// Only a genuine letter from outside counts (see genuine()), from the organizer or the one sending for them for an
// invitation. The letter stays in the mailbox (logs/imip.log). Colleagues' meetings don't need it: the server
// delivers them. Except a colleague's answer by letter (see colleague()): Outlook with CalDav Synchronizer answers
// by letter at once, and the add-in sends the answer only at a later sync, or never (an answer given before the
// add-in linked Outlook's copy of the invitation to the server's). Such an answer goes into the organizer's
// meeting and into the copies of the attendees here, the attendee's own among them.
class FlashlightLetters
{
    public function __construct(private PDO $pdo, private Sabre\CalDAV\Backend\PDO $calendars,
        private FlashlightPrincipals $principals)
    {
    }

    // [method, what was done]
    public function take(string $mailbox, string $letter): array
    {
        [$head, $body] = self::split($letter);
        $from = self::address(self::header($head, 'From')[0] ?? '');
        $ics = self::calendar(self::header($head, 'Content-Type')[0] ?? '', self::header($head, 'Content-Transfer-Encoding')[0] ?? '', $body);
        try {
            $vcal = $ics !== null ? Sabre\VObject\Reader::read($ics) : null;
        } catch (Throwable $e) {
            $vcal = null;
        }
        if (!$vcal || !isset($vcal->VEVENT)) {
            return ['-', 'no meeting in it'];
        }
        $method = strtoupper((string) $vcal->METHOD);
        if ($from !== '' && self::colleague($head, $from)) {
            // (a colleague's invitation, change or cancellation is in the calendars already: the server delivers it)
            return [$method, $method === 'REPLY' ? $this->colleague_answer($mailbox, $from, $vcal) : 'a colleague\'s letter, delivered by the server'];
        }
        if ($method === 'REPLY') {
            if (self::setting('answers_from_outside', 'yes') === 'no') {
                return [$method, 'switched off (answers_from_outside)'];
            }
        } elseif ($method === 'REQUEST' || $method === 'CANCEL') {
            $mode = self::setting('invitations_from_outside', 'known');
            if ($mode !== 'all' && $mode !== 'known') {
                return [$method, 'switched off (invitations_from_outside)'];
            }
        } else {
            return [$method ?: '-', 'not an invitation or answer'];
        }
        if ($from === '' || !self::genuine($head, $from)) {
            return [$method, 'not authenticated'];
        }
        return [$method, $method === 'REPLY' ? $this->answer($mailbox, $from, $vcal) : $this->invitation($mailbox, $from, $vcal, $method, $mode)];
    }

    // the admin's settings, with their defaults
    private static function setting(string $name, string $default): string
    {
        static $ini = null;
        $ini ??= @parse_ini_file('/mnt/mailserver/etc/calendar/custom.ini', false, INI_SCANNER_RAW) ?: [];
        return strtolower(trim((string) ($ini[$name] ?? $default), " \t\"'"));
    }

    // the user's own copy of a meeting: [row, its calendar data] or null
    private function stored(string $mailbox, string $uid): ?array
    {
        $found = $this->pdo->prepare('SELECT o.id, o.uri, o.etag, o.calendardata, i.calendarid, i.id AS instance FROM calendarobjects o
            JOIN calendarinstances i ON i.calendarid = o.calendarid AND i.access = 1
            WHERE i.principaluri = ? AND o.uid = ? LIMIT 1');
        $found->execute(['principals/' . $mailbox, $uid]);
        $row = $found->fetch(PDO::FETCH_ASSOC);
        return $row ? [$row, Sabre\VObject\Reader::read($row['calendardata'])] : null;
    }

    private static function master(Sabre\VObject\Component\VCalendar $vcal): ?Sabre\VObject\Component
    {
        foreach ($vcal->select('VEVENT') as $vevent) {
            if (!isset($vevent->{'RECURRENCE-ID'})) {
                return $vevent;
            }
        }
        return null;
    }

    private function answer(string $mailbox, string $from, Sabre\VObject\Component\VCalendar $reply): string
    {
        $event = $reply->VEVENT;
        $uid = (string) $event->UID;
        if (!isset($event->ATTENDEE) || self::address((string) $event->ATTENDEE) !== $from) {
            return 'not the sender\'s own answer';
        }
        if (!$stored = $this->stored($mailbox, $uid)) {
            return 'no such meeting';
        }
        [$row, $meeting] = $stored;
        $master = null;
        foreach ($meeting->select('VEVENT') as $vevent) {
            $master ??= $vevent;
        }
        if (!$master || !isset($master->ORGANIZER) || self::address((string) $master->ORGANIZER) !== $mailbox) {
            return 'not the organizer\'s meeting';
        }
        // the attendee as the meeting writes them (Sabre adds an unknown sender as a new attendee)
        $sender = null;
        foreach ($meeting->select('VEVENT') as $vevent) {
            foreach ($vevent->select('ATTENDEE') as $attendee) {
                if (self::address((string) $attendee) === $from) {
                    $sender = (string) $attendee;
                }
            }
        }
        if ($sender === null) {
            return 'not an attendee';
        }
        if (isset($event->SEQUENCE, $master->SEQUENCE) && (int) (string) $event->SEQUENCE < (int) (string) $master->SEQUENCE) {
            return 'an answer to an older version';
        }
        $message = new Sabre\VObject\ITip\Message();
        $message->method = 'REPLY';
        $message->component = 'VEVENT';
        $message->uid = $uid;
        $message->sender = $sender;
        $message->recipient = 'mailto:' . $mailbox;
        $message->message = $reply;
        $updated = (new Sabre\VObject\ITip\Broker())->processMessage($message, $meeting);
        if (!$updated) {
            return 'not taken';
        }
        $this->save($row, $updated);
        return 'taken: ' . strtolower((string) ($event->ATTENDEE['PARTSTAT'] ?? '?'));
    }

    private function invitation(string $mailbox, string $from, Sabre\VObject\Component\VCalendar $invitation, string $method,
        string $mode): string
    {
        $event = $invitation->VEVENT;
        $uid = (string) $event->UID;
        $organizer = isset($event->ORGANIZER) ? self::address((string) $event->ORGANIZER) : '';
        $sentBy = isset($event->ORGANIZER['SENT-BY']) ? self::address((string) $event->ORGANIZER['SENT-BY']) : '';
        if ($uid === '' || $organizer === '' || ($from !== $organizer && $from !== $sentBy)) {
            return 'not from the organizer';
        }
        $invited = false;
        foreach ($invitation->select('VEVENT') as $vevent) {
            foreach ($vevent->select('ATTENDEE') as $attendee) {
                $invited = $invited || self::address((string) $attendee) === $mailbox;
            }
        }
        if (!$invited) {
            return 'the user isn\'t invited';
        }
        $stored = $this->stored($mailbox, $uid);
        if (!self::master($invitation)) {
            return 'one occurrence of a series: left to the letter';
        }
        if (!$stored) {
            if ($method === 'CANCEL') {
                return 'no such meeting';
            }
            if ($mode === 'known' && !$this->known($mailbox, $organizer)) {
                return 'the organizer isn\'t known to the user';
            }
        } else {
            $master = self::master($stored[1]);
            if (!$master || !isset($master->ORGANIZER) || self::address((string) $master->ORGANIZER) !== $organizer) {
                return 'a meeting of another organizer';
            }
            if (isset($event->SEQUENCE, $master->SEQUENCE) && (int) (string) $event->SEQUENCE < (int) (string) $master->SEQUENCE) {
                return 'an older version';
            }
        }
        $message = new Sabre\VObject\ITip\Message();
        $message->method = $method;
        $message->component = 'VEVENT';
        $message->uid = $uid;
        $message->sequence = (int) (string) ($event->SEQUENCE ?? 0);
        $message->sender = 'mailto:' . $organizer;
        $message->recipient = 'mailto:' . $mailbox;
        $message->message = $invitation;
        $meeting = (new Sabre\VObject\ITip\Broker())->processMessage($message, $stored[1] ?? null);
        if (!$meeting) {
            return 'not taken';
        }
        if ($stored) {
            $this->save($stored[0], $meeting);
            return $method === 'CANCEL' ? 'cancelled' : 'changed';
        }
        // a new meeting, in the user's first calendar (made if the user has none yet)
        $this->principals->provision($mailbox);
        $calendar = $this->pdo->prepare('SELECT calendarid, id FROM calendarinstances WHERE principaluri = ? AND access = 1 ORDER BY id LIMIT 1');
        $calendar->execute(['principals/' . $mailbox]);
        if (!$calendar = $calendar->fetch(PDO::FETCH_NUM)) {
            return 'no calendar';
        }
        $name = preg_match('/^[A-Za-z0-9@._-]{1,190}$/', $uid) ? $uid . '.ics' : bin2hex(random_bytes(16)) . '.ics';
        $taken = $this->pdo->prepare('SELECT 1 FROM calendarobjects WHERE calendarid = ? AND uri = ?');
        $taken->execute([$calendar[0], $name]);
        if ($taken->fetchColumn()) {
            $name = bin2hex(random_bytes(16)) . '.ics';
        }
        $this->calendars->createCalendarObject([(int) $calendar[0], (int) $calendar[1]], $name, $meeting->serialize());
        return 'added, waiting for the user\'s answer';
    }

    // the user wrote to the organizer or has them in contacts (as Roundcube keeps them), or has a meeting with them
    private function known(string $mailbox, string $organizer): bool
    {
        $addresses = $this->pdo->prepare('SELECT email FROM roundcube.calendar_known_address WHERE LOWER(user) = ? AND email LIKE ?');
        $addresses->execute([$mailbox, '%' . addcslashes($organizer, '%_\\') . '%']);
        foreach ($addresses->fetchAll(PDO::FETCH_COLUMN) as $field) {
            if (in_array($organizer, preg_split('/[\s,;]+/', strtolower((string) $field)), true)) {
                return true;
            }
        }
        $meeting = $this->pdo->prepare("SELECT 1 FROM calendarobjects o JOIN calendarinstances i ON i.calendarid = o.calendarid
            AND i.access = 1 WHERE i.principaluri = ? AND LOWER(CONVERT(o.calendardata USING utf8mb4)) LIKE ? LIMIT 1");
        $meeting->execute(['principals/' . $mailbox, '%mailto:' . addcslashes($organizer, '%_\\') . '%']);
        return (bool) $meeting->fetchColumn();
    }

    // a changed meeting saved; a phone's change made before it synced this one is merged with it (FlashlightMeetings)
    private function save(array $row, Sabre\VObject\Component\VCalendar $meeting): void
    {
        $this->calendars->updateCalendarObject([(int) $row['calendarid'], (int) $row['instance']], $row['uri'], $meeting->serialize());
        $etag = $this->pdo->prepare('SELECT etag FROM calendarobjects WHERE id = ?');
        $etag->execute([$row['id']]);
        $this->pdo->prepare('REPLACE INTO flashlight_answer_versions (object_id, etag_before, etag_after, created) VALUES (?, ?, ?, ?)')
            ->execute([$row['id'], $row['etag'], $etag->fetchColumn(), time()]);
    }

    // A colleague's answer: the letter came in through our Postfix with a sign-in (ESMTPSA), and the sender of its
    // envelope, which Postfix lets a user give only as one of their own addresses (reject_authenticated_sender_
    // login_mismatch), is the letter's From. Dovecot writes the envelope sender into its own Received header (LMTP)
    // above Postfix's, so neither can come from the sender.
    private static function colleague(string $head, string $from): bool
    {
        $received = self::header($head, 'Received');
        $host = preg_quote(gethostname(), '/');
        return count($received) >= 2
            && preg_match('/\bby ' . $host . ' with LMTP\b.*\(envelope-from <([^<>\s]+)>\)/i', $received[0], $envelope)
            && strtolower($envelope[1]) === $from
            && preg_match('/\bby ' . $host . ' \(Postfix\) with ESMTPSA\b/i', $received[1]);
    }

    // a colleague's answer by letter: taken into the organizer's meeting (as an answer from outside), then into the
    // copies of the meeting in the calendars of the attendees here, the answering one's own among them; an answer
    // already there (the add-in or the webmail brought it) changes nothing
    private function colleague_answer(string $mailbox, string $from, Sabre\VObject\Component\VCalendar $reply): string
    {
        $uid = (string) $reply->VEVENT->UID;
        if ($stored = $this->stored($mailbox, $uid)) {
            if (self::answered($stored[1], $reply, $from)) {
                return 'a colleague\'s answer, there already';
            }
        }
        $result = $this->answer($mailbox, $from, $reply);
        if (!str_starts_with($result, 'taken')) {
            return 'a colleague\'s answer, ' . $result;
        }
        $copies = $this->pdo->prepare('SELECT o.id, o.uri, o.etag, o.calendardata, i.calendarid, i.id AS instance FROM calendarobjects o
            JOIN calendarinstances i ON i.calendarid = o.calendarid AND i.access = 1
            WHERE o.uid = ? AND i.principaluri <> ?');
        $copies->execute([$uid, 'principals/' . $mailbox]);
        $changed = 0;
        foreach ($copies->fetchAll(PDO::FETCH_ASSOC) as $row) {
            $copy = Sabre\VObject\Reader::read($row['calendardata']);
            $organizer = isset($copy->VEVENT->ORGANIZER) ? self::address((string) $copy->VEVENT->ORGANIZER) : '';
            if ($organizer !== $mailbox || self::answered($copy, $reply, $from)) {
                continue;
            }
            $sender = null;
            foreach ($copy->select('VEVENT') as $vevent) {
                foreach ($vevent->select('ATTENDEE') as $attendee) {
                    if (self::address((string) $attendee) === $from) {
                        $sender = (string) $attendee;
                    }
                }
            }
            if ($sender === null) {
                continue;
            }
            $message = new Sabre\VObject\ITip\Message();
            $message->method = 'REPLY';
            $message->component = 'VEVENT';
            $message->uid = $uid;
            $message->sender = $sender;
            $message->recipient = 'mailto:' . $mailbox;
            $message->message = $reply;
            if ($updated = (new Sabre\VObject\ITip\Broker())->processMessage($message, $copy)) {
                $this->save($row, $updated);
                $changed++;
            }
        }
        return 'a colleague\'s answer, ' . $result . ($changed ? ', and in ' . $changed . ' attendee cop' . ($changed > 1 ? 'ies' : 'y') : '');
    }

    // A user's own answer to an organizer outside, from the letter on its way out (Postfix hands over each user's
    // answer, base.sh): taken into the user's copy of the meeting. Outlook answers by letter at once; when its add-in
    // sees the server's copy only after that, it links the two without comparing the answers, and the user's phone and
    // webmail went on showing the meeting as unanswered. The sender is the letter's envelope, which Postfix lets a user
    // give only as one of their own addresses. null: nothing to do (a colleague's meeting: the server takes that answer
    // when it is delivered; an answer that is there already, from the webmail or a phone; a meeting the server doesn't have).
    public function sent(string $sender, string $letter): ?string
    {
        [$head, $body] = self::split($letter);
        $ics = self::calendar(self::header($head, 'Content-Type')[0] ?? '', self::header($head, 'Content-Transfer-Encoding')[0] ?? '', $body);
        try {
            $reply = $ics !== null ? Sabre\VObject\Reader::read($ics) : null;
        } catch (Throwable $e) {
            $reply = null;
        }
        if (!$reply || !isset($reply->VEVENT->ATTENDEE) || strtoupper((string) $reply->METHOD) !== 'REPLY'
            || self::address((string) $reply->VEVENT->ATTENDEE) !== $sender) {
            return null;
        }
        $uid = (string) $reply->VEVENT->UID;
        $uid = FlashlightMeetings::wrapped_uid($uid) ?? $uid;
        if (!($stored = $this->stored($sender, $uid)) || self::answered($stored[1], $reply, $sender)) {
            return null;
        }
        [$row, $copy] = $stored;
        $master = self::master($copy) ?? $copy->VEVENT;
        $organizer = isset($master->ORGANIZER) ? self::address((string) $master->ORGANIZER) : '';
        if ($organizer === '' || strrchr($organizer, '@') === strrchr($sender, '@')) {
            return null;
        }
        // (Outlook leaves the organizer out of its answers)
        if (isset($reply->VEVENT->ORGANIZER) && self::address((string) $reply->VEVENT->ORGANIZER) !== $organizer) {
            return 'a meeting of another organizer';
        }
        if ((int) (string) ($reply->VEVENT->SEQUENCE ?? 0) < (int) (string) ($master->SEQUENCE ?? 0)) {
            return 'an answer to an older version';
        }
        // the user as the meeting writes them (Sabre adds an unknown sender as a new attendee)
        $attendee = null;
        foreach ($copy->select('VEVENT') as $event) {
            foreach ($event->select('ATTENDEE') as $person) {
                $attendee = self::address((string) $person) === $sender ? (string) $person : $attendee;
            }
        }
        if ($attendee === null) {
            return 'not an attendee';
        }
        foreach ($reply->select('VEVENT') as $event) {
            $event->UID = $uid;
        }
        $message = new Sabre\VObject\ITip\Message();
        $message->method = 'REPLY';
        $message->component = 'VEVENT';
        $message->uid = $uid;
        $message->sender = $attendee;
        $message->recipient = (string) $master->ORGANIZER;
        $message->message = $reply;
        if (!$updated = (new Sabre\VObject\ITip\Broker())->processMessage($message, $copy)) {
            return 'not taken';
        }
        $this->save($row, $updated);
        return 'taken into their own calendar: ' . strtolower((string) ($reply->VEVENT->ATTENDEE['PARTSTAT'] ?? '?'));
    }

    // the copy has the answer already: for each occurrence answered (or the series), the same PARTSTAT, in the
    // occurrence's own entry or, without one, in the series
    private static function answered(Sabre\VObject\Document $copy, Sabre\VObject\Component\VCalendar $reply, string $from): bool
    {
        $partstat = function (?Sabre\VObject\Component $event) use ($from): ?string {
            foreach ($event ? $event->select('ATTENDEE') : [] as $attendee) {
                if (self::address((string) $attendee) === $from) {
                    return strtoupper((string) ($attendee['PARTSTAT'] ?? 'NEEDS-ACTION'));
                }
            }
            return null;
        };
        $events = [];
        foreach ($copy->select('VEVENT') as $event) {
            $events[isset($event->{'RECURRENCE-ID'}) ? $event->{'RECURRENCE-ID'}->getDateTime()->getTimestamp() : 'master'] = $event;
        }
        foreach ($reply->select('VEVENT') as $answer) {
            $key = isset($answer->{'RECURRENCE-ID'}) ? $answer->{'RECURRENCE-ID'}->getDateTime()->getTimestamp() : 'master';
            $mine = strtoupper((string) ($answer->ATTENDEE['PARTSTAT'] ?? ''));
            if ($mine === '' || $partstat($events[$key] ?? $events['master'] ?? null) !== $mine) {
                return false;
            }
        }
        return true;
    }

    // Genuine: a letter from outside (our Postfix took it without a sign-in: ESMTP or ESMTPS, not ESMTPSA), with the
    // Authentication-Results header our server wrote on taking it (right below Postfix's Received header, above the
    // sender's own headers, so a sender can't write one there) saying dmarc=pass for the sender's domain, or
    // dkim=pass for a signature of the sender's domain or its parent (OpenDKIM's check without the spam filter)
    private static function genuine(string $head, string $from): bool
    {
        preg_match_all('/^([A-Za-z0-9-]+):[ \t]*(.*)$/m', $head, $m, PREG_SET_ORDER);
        $host = preg_quote(gethostname(), '/');
        $results = null;
        $taken = false;
        foreach ($m as [, $name, $value]) {
            $name = strtolower($name);
            if (!$taken) {
                if ($name === 'received' && preg_match('/\bby ' . $host . ' \(Postfix\) with (\S+)/i', $value, $proto)) {
                    if (!preg_match('/^E?SMTPS?$/i', $proto[1])) {
                        return false;
                    }
                    $taken = true;
                }
            } elseif ($name === 'received') {
                break;
            } elseif ($name === 'authentication-results') {
                $results = $value;
                break;
            }
        }
        $parts = array_map('trim', explode(';', (string) $results));
        if ($results === null || strcasecmp(array_shift($parts), gethostname()) !== 0) {
            return false;
        }
        $domain = substr(strrchr($from, '@'), 1);
        foreach ($parts as $part) {
            if (preg_match('/^dmarc=pass\b.*\bheader\.from=([^\s;]+)/i', $part, $r) && strcasecmp($r[1], $domain) === 0) {
                return true;
            }
            if (preg_match('/^dkim=pass\b.*\bheader\.d=([^\s;]+)/i', $part, $r)) {
                $signer = strtolower($r[1]);
                if ($signer === $domain || str_ends_with($domain, '.' . $signer)) {
                    return true;
                }
            }
        }
        return false;
    }

    private static function split(string $part): array
    {
        $at = preg_match('/\r?\n\r?\n/', $part, $m, PREG_OFFSET_CAPTURE) ? $m[0][1] : strlen($part);
        return [preg_replace('/\r?\n[ \t]+/', ' ', substr($part, 0, $at)), (string) substr($part, $at + strlen($m[0][0] ?? ''))];
    }

    private static function header(string $head, string $name): array
    {
        preg_match_all('/^' . preg_quote($name, '/') . ':[ \t]*(.*)$/mi', $head, $m);
        return array_map('trim', $m[1]);
    }

    private static function address(string $value): string
    {
        $value = preg_replace('/^mailto:/i', '', trim($value));
        if (preg_match('/<([^<>\s]+@[^<>\s]+)>/', $value, $m)) {
            $value = $m[1];
        }
        return preg_match('/^[^\s<>@]+@[^\s<>@]+$/', $value) ? strtolower($value) : '';
    }

    // the text/calendar part of a letter (in nested multiparts too), decoded
    private static function calendar(string $type, string $encoding, string $body, int $depth = 0): ?string
    {
        if (stripos($type, 'text/calendar') === 0) {
            return match (strtolower(trim($encoding))) {
                'base64' => base64_decode($body),
                'quoted-printable' => quoted_printable_decode($body),
                default => $body,
            };
        }
        if ($depth > 5 || stripos($type, 'multipart/') !== 0 || !preg_match('/boundary="?([^";]+)"?/i', $type, $m)) {
            return null;
        }
        foreach (explode('--' . $m[1], $body) as $part) {
            [$head, $content] = self::split(ltrim($part, "\r\n"));
            $found = self::calendar(self::header($head, 'Content-Type')[0] ?? '',
                self::header($head, 'Content-Transfer-Encoding')[0] ?? '', $content, $depth + 1);
            if ($found !== null) {
                return $found;
            }
        }
        return null;
    }
}

// a person's busy times from their own calendars (events marked free and cancelled ones don't count, nor calendars
// the owner took out of their busy time: schedule-calendar-transp "transparent", RFC 6638, as Sabre's own scheduling
// does); an active mailbox of the domain without a calendar yet has no events, so it is free (unknown would look like
// a wrong address)
function freebusy(string $email, FlashlightAuth $auth, Sabre\CalDAV\Backend\PDO $calendars, FlashlightPrincipals $principals): void
{
    [$ok, $principal] = $auth->check(Sabre\HTTP\Sapi::getRequest(), new Sabre\HTTP\Response());
    if (!$ok) {
        header('WWW-Authenticate: Basic realm="Mail", charset="UTF-8"');
        http_response_code(401);
        return;
    }
    $user = substr($principal, strlen('principals/'));
    $email = strtolower(rawurldecode($email));
    $calendars->busyTimes = true;
    $own = array_filter($calendars->getCalendarsForUser('principals/' . $email), fn($c) => ($c['share-access'] ?? 1) == 1);
    // only people of the user's own mail domain who have a calendar or an active mailbox
    if (strrchr($email, '@') !== strrchr($user, '@') || (!$own && !$principals->active_mailbox($email))) {
        http_response_code(404);
        return;
    }
    $utc = new DateTimeZone('UTC');
    $range = function (string $name, string $default) use ($utc) {
        $value = isset($_GET[$name]) ? DateTime::createFromFormat('Ymd\THis\Z', (string) $_GET[$name], $utc) : false;
        return $value ?: new DateTime($default, $utc);
    };
    $start = $range('start', '-7 days');
    $end = $range('end', '+26 weeks');
    $filter = ['name' => 'VCALENDAR', 'prop-filters' => [], 'is-not-defined' => false, 'time-range' => null,
        'comp-filters' => [['name' => 'VEVENT', 'comp-filters' => [], 'prop-filters' => [], 'is-not-defined' => false,
            'time-range' => ['start' => $start, 'end' => $end]]]];
    $objects = [];
    $transp = '{' . Sabre\CalDAV\Plugin::NS_CALDAV . '}schedule-calendar-transp';
    foreach ($own as $cal) {
        if (isset($cal[$transp]) && $cal[$transp]->getValue() === 'transparent') {
            continue;
        }
        foreach ($calendars->getMultipleCalendarObjects($cal['id'], $calendars->calendarQuery($cal['id'], $filter)) as $o) {
            $objects[] = Sabre\VObject\Reader::read($o['calendardata']);
        }
    }
    $result = (new Sabre\VObject\FreeBusyGenerator($start, $end, $objects, $calendars->zone($own)))->getResult();
    FlashlightCalendars::dropEmptyTimes($result);
    $result->VFREEBUSY->add('ORGANIZER', 'mailto:' . $email);
    header('Content-Type: text/calendar; charset=utf-8');
    echo $result->serialize();
}

$principals = new FlashlightPrincipals($pdo);
$calendars = new FlashlightCalendars($pdo);
$principals->calendars = $calendars;
$auth = new FlashlightAuth($pdo, $calendars, $principals, $cfg['cache_key']);

// a letter about a meeting, from Dovecot on the server itself (FlashlightLetters)
if (preg_match('#^/imip/([^/@]+@[^/]+)$#', $_SERVER['PATH_INFO'] ?? '', $m)) {
    if (($_SERVER['SERVER_PORT'] ?? '') !== '8008' || ($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST'
        || !isset($cfg['imip_key']) || !hash_equals($cfg['imip_key'], (string) ($_SERVER['HTTP_X_FLASHLIGHT_KEY'] ?? ''))) {
        http_response_code(403);
        exit;
    }
    $mailbox = strtolower(rawurldecode($m[1]));
    $letter = (string) file_get_contents('php://input', false, null, 0, 10 * 1024 * 1024);
    [$method, $result] = (new FlashlightLetters($pdo, $calendars, $principals))->take($mailbox, $letter);
    [$head] = preg_split('/\r?\n\r?\n/', $letter, 2);
    preg_match('/^From:[ \t]*(.*)$/mi', preg_replace('/\r?\n[ \t]+/', ' ', $head), $from);
    @file_put_contents(__DIR__ . '/logs/imip.log', sprintf("%s %s letter from %s to %s: %s\n", date('Y-m-d H:i:s'),
        $method, substr(preg_replace('/[^\x20-\x7e]/', '?', trim($from[1] ?? '-')), 0, 100), $mailbox, $result),
        FILE_APPEND | LOCK_EX);
    http_response_code(204);
    exit;
}

// a user's answer to an invitation on its way out, from Postfix on the server itself (FlashlightLetters::sent)
if (($_SERVER['PATH_INFO'] ?? '') === '/imip-sent') {
    if (($_SERVER['SERVER_PORT'] ?? '') !== '8008' || ($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST'
        || !isset($cfg['imip_key']) || !hash_equals($cfg['imip_key'], (string) ($_SERVER['HTTP_X_FLASHLIGHT_KEY'] ?? ''))) {
        http_response_code(403);
        exit;
    }
    $sender = strtolower(trim((string) ($_SERVER['HTTP_X_FLASHLIGHT_SENDER'] ?? '')));
    $result = (new FlashlightLetters($pdo, $calendars, $principals))->sent($sender,
        (string) file_get_contents('php://input', false, null, 0, 10 * 1024 * 1024));
    if ($result !== null) {
        @file_put_contents(__DIR__ . '/logs/imip.log', sprintf("%s REPLY letter sent by %s: %s\n", date('Y-m-d H:i:s'),
            substr(preg_replace('/[^\x20-\x7e]/', '?', $sender), 0, 100), $result), FILE_APPEND | LOCK_EX);
    }
    http_response_code(204);
    exit;
}

if (preg_match('#^/freebusy/([^/]+)\.ifb$#', $_SERVER['PATH_INFO'] ?? '', $m)) {
    freebusy($m[1], $auth, $calendars, $principals);
    exit;
}

$server = new Sabre\DAV\Server([
    new FlashlightPrincipalCollection($principals),
    new Sabre\CalDAV\CalendarRoot($principals, $calendars),
    new FlashlightAddressBookRoot($principals, new FlashlightColleagues($pdo)),
]);
$server->setBaseUri('/dav/');
$names = new FlashlightNames($pdo);
// A calendar shared with the user is reported with its real owner ({DAV:}owner): Sabre names the user, and the
// Kolab calendar would then take a read-only calendar for the user's own and offer to edit its events (the webmail
// also shows the owner's address before the name of such a calendar)
$server->on('propFind', function (Sabre\DAV\PropFind $propFind, Sabre\DAV\INode $node) use ($names, $server) {
    if (!$node instanceof Sabre\DAV\Sharing\ISharedNode
        || $node->getShareAccess() === Sabre\DAV\Sharing\Plugin::ACCESS_SHAREDOWNER
        || !$owner = $names->owner((int) substr($node->getShareResourceUri(), strlen('/ns/share/')))) {
        return;
    }
    $propFind->handle('{DAV:}owner', fn() => new Sabre\DAV\Xml\Property\Href($server->getBaseUri() . 'principals/' . $owner[0] . '/'));
}, 10);
// The name of a calendar without one of its own (FlashlightNames). After Sabre's own listener at 120, which sets
// all of a calendar's properties at once.
$server->on('propFind', function (Sabre\DAV\PropFind $propFind, Sabre\DAV\INode $node) use ($names) {
    if (!$node instanceof Sabre\CalDAV\SharedCalendar
        || (!$propFind->isAllProps() && $propFind->getStatus('{DAV:}displayname') === null)
        || (string) $propFind->get('{DAV:}displayname') !== '') {
        return;
    }
    $calendar = (int) substr($node->getShareResourceUri(), strlen('/ns/share/'));
    if ($node->getShareAccess() === Sabre\DAV\Sharing\Plugin::ACCESS_SHAREDOWNER) {
        $owner = $names->owner($calendar);
        $name = $owner ? $names->own($owner[0]) : null;
    } else {
        $name = $names->shared($calendar, ($_SERVER['SERVER_PORT'] ?? '') === '8008');
    }
    if ($name !== null) {
        $propFind->set('{DAV:}displayname', $name);
    }
}, 125);
$server->addPlugin(new Sabre\DAV\Auth\Plugin($auth));
// a listing shows only what the user may read (Sabre lists the names of the others too: of someone else's events
// and cards, a card's name telling whose address it is)
$acl = new Sabre\DAVACL\Plugin();
$acl->hideNodesFromListings = true;
$server->addPlugin($acl);
$server->addPlugin(new Sabre\CalDAV\Plugin());
// the colleagues' address book (FlashlightColleagues)
$server->addPlugin(new Sabre\CardDAV\Plugin());
// meetings (RFC 6638): when the organizer saves a meeting, the server puts it in the calendars of the people of its
// domain it invites (waiting for their answer), and their answers, changes and cancellations go back and forth by
// themselves; people outside get the webmail's invitation letters
$server->addPlugin(new FlashlightSchedule($names, $calendars));
// people the server couldn't deliver to get a letter (FlashlightImip)
FlashlightImip::$pdo = $pdo;
FlashlightImip::$names = $names;
$server->on('schedule', [FlashlightImip::class, 'schedule'], 120);
// the organizer's changes in programs that don't keep up with the answers (FlashlightMeetings): after the sign-in
// and the access check (10, 20), and before Sabre sends a change (100) or delivers an answer (100)
$meetings = new FlashlightMeetings($pdo, $server, $names);
$server->on('beforeMethod:PUT', [$meetings, 'before_put']);
$server->on('beforeCreateFile', [$meetings, 'uid_conflict'], 50);
$server->on('beforeMethod:DELETE', [$meetings, 'outlook_gone'], 40);
$server->on('beforeMethod:PUT', [$meetings, 'outlook_gone'], 40);
$server->on('beforeMethod:PUT', [$meetings, 'outlook_sent'], 45);
$server->on('afterMethod:PUT', [$meetings, 'outlook_etag']);
$server->on('calendarObjectChange', [$meetings, 'change'], 90);
$server->on('schedule', [$meetings, 'answer_before'], 90);
$server->on('schedule', [$meetings, 'answer_after'], 115);
// events others see as "Busy" (FlashlightPrivate): after the sign-in and the access check (10, 20)
$private = new FlashlightPrivate($pdo, $server);
foreach (['PUT', 'DELETE', 'MOVE', 'COPY'] as $method) {
    $server->on('beforeMethod:' . $method, [$private, 'guard'], 30);
}
$server->addPlugin(new Sabre\DAV\Sync\Plugin());
$server->addPlugin(new Sabre\DAV\Sharing\Plugin());
$server->addPlugin(new Sabre\CalDAV\SharingPlugin());
$server->addPlugin(new Sabre\CalDAV\ICSExportPlugin());
// other properties programs set on calendars (the Kolab calendar saves its "alarms" with the color and the name;
// without a place for it, Sabre would refuse the whole change)
$server->addPlugin(new Sabre\DAV\PropertyStorage\Plugin(new Sabre\DAV\PropertyStorage\Backend\PDO($pdo)));
$server->exec();
