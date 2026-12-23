<!-- Copyright 2020-2026 Samson (https://github.com/georgio-sd). SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE) -->
# Building the calendar packages

The webmail calendar is Kolab's Roundcube calendar plugin with a CalDAV server of Flashlight's own on SabreDAV.
The mail server installs both from two prebuilt packages in the public bucket. Nothing in this file runs on the
mail server. The build host only needs PHP (with the xml, mbstring and zip extensions, which the mail server has
too), so use a temporary EC2 instance, or a stand's server as a normal user:
the script writes only to the folder it is given (the build changes nothing else there, except git, which is
installed for it and removed after).

Current build `fl21`, built 2026-12-22 on AlmaLinux 10.3 with PHP 8.3.38 and Composer 2.11.3:

| Package | Contents | SHA-256 |
|---|---|---|
| `roundcube-kolab-calendar-3.6.1-fl21.tar.gz` | Kolab's plugins calendar, libcalendaring and libkolab at release 3.6.1 (commit `ca804db0`) with our patches; their libraries in `libkolab/vendor/`, with libphonenumber for the phone numbers of the "Colleagues" address book (Roundcube loads them all); the compiled Elastic styles | `56b81dafc5f8f6ed016b4df03c8f7762ab7989a7db57fef19f16270452349a27` |
| `sabredav-4.7.1-fl21.tar.gz` | `vendor/` of the CalDAV server: SabreDAV 4.7.1 and its libraries | `630689d3ced3b578a07c56c3151ae0703f5438815f3f737757255af01689b5c8` |

Published in `packages/` of the release folder (`s3://flashlight-mail-server/vX.Y/packages/`). A rebuild from the
same files gives the same archives (fixed owners, order and times), so the checksums show that a package is the
one this folder describes.

## What is in `build/calendar/`

- `build.sh`: the build. It takes Kolab's plugins from https://git.kolab.org/diffusion/RPK/ at the release commit,
  applies the patches, installs the libraries at the exact versions of the `composer.lock` files, compiles the
  plugins' Elastic styles against the release's Roundcube package (checked by its SHA-256) and packs both archives.
- `patches/`: our changes to Kolab's plugins, until Kolab takes them:
  - `01-attendees-form.patch`: the event dialog hid the "Add participant" field of an event saved without
    participants (the calendar sends an empty list, which counts as "the user isn't the organizer").
  - `02-sequence-warning.patch`: a PHP warning (`Undefined array key "sequence"`) when an event with participants
    changes and the stored copy has no sequence number.
  - `03-sharing-server-url.patch`: the calendar's Sharing tab sends the DAV server's address from the browser, and
    the server side connects there with the user's password. Only a DAV server of the installation's own
    configuration is accepted now (Kolab marks the spot as a TODO).
  - `04-shared-calendars-off.patch`: a calendar shared with the user appears in the list switched off (its
    events hidden until the user switches it on); the user's own calendars start switched on, as before. The
    user's choice is remembered as before.
  - `05-refresh-active-calendars.patch`: the browser asks for changes every few minutes, and switches on a
    calendar it gets a change for (meant for an event the user adds to a hidden calendar). The server answered
    for every calendar (with the CalDAV driver, "active" is always true there), so a switched-off calendar came
    back on when someone else changed it. Now it answers only for the calendars the user has switched on.
  - `06-answer-styles.patch` (Elastic and Larry): Kolab drew a meeting waiting for the user's answer, a declined
    one and a cancelled one alike (pale), and gave "maybe" no class at all. Now: waiting pale with a dashed frame
    and an italic title, "maybe" hatched, declined pale and struck through, cancelled grey and struck through.
  - `07-current-date-zone.patch`: the calendar keeps its dates without a time zone (as UTC inside) and turned the
    shown date into the browser's time as UTC midnight, which is the evening before west of UTC. So the small
    calendar jumped to the day before after a click that changed the week, "Create" in the day view could open
    the day before and printing could take the week before. Now the date is taken as shown.
  - `08-php-warnings.patch`: PHP warnings in the webmail's log (`Undefined array key "role"`, `"status"`,
    `"comment"`, `"free_busy"`, `"_savemode"` and others) when answering an invitation, saving a meeting or opening
    an answer letter; `"_msguid"`, `"_mailbox"` and `"COUNT"` when a recurring event is changed for "this and all
    future" (fields of Kolab's own IMAP storage, and the count of a series that ends on a date or never);
    `Trying to access array offset on null` for the name of a calendar the server sent no properties for. The
    plugins read fields an event, participant or calendar may not have. Now a missing field counts as empty, as
    before but without the warning; an answer request without its list of participants no longer stops with a
    fatal error. `"_instance"` and `"thisandfuture"` when a series with changed or separately answered occurrences
    is answered for all occurrences: Kolab finds the occurrences to take the answer by a field only its IMAP storage
    fills. Now it goes by the occurrences' dates (all of them for an answer to the whole series, as before).
  - `09-dav-file-names.patch`: the plugins took an event's file name on the server for its UID (Kolab's own
    comment: "for now we assume object's href is <calendar-href>/<uid>.ics") and wrote the file name into the
    event as its UID when saving it. A meeting the server delivers (`sabredav-<random>.ics`), or an event moved on
    an iPad (iOS encodes an "@" in the name twice), lost its UID that way, and the answers no longer reached the
    organizer's meeting. Now the webmail's cache keeps each event's location (a column `href` in
    `kolab_cache_dav_event`, `_task` and `_contact`), compares the server's list by location, keeps the event's own
    UID, and saves, deletes and moves an event at its own location. The column is in `mysql.initial.sql` only:
    1.4 is the first release with the calendar, so there is no database to bring up to date (a later change of
    the schema needs a dated file in `SQL/mysql/`).
  - `10-privacy-class.patch`: the plugins didn't read or write an event's privacy (`CLASS`), so saving an event in
    the webmail dropped "private" or "confidential", and the event was shown in full to the people the calendar is
    shared with. Now the privacy is read and written (a class a program made up counts as private, RFC 5545), and
    an edit keeps it and the other programs' `X-` properties, which the edit dialog doesn't show. The webmail also
    wrote the user as the organizer of every event it saved, of one in a shared calendar too: now only of a
    meeting (an event with participants).
  - `11-privacy-field.patch` (Elastic): a "Privacy" field (Public, Confidential, Private: ever more hidden) in the
    event dialog, and the privacy of a private or confidential event in its view. The labels are Kolab's own, in
    all its languages.
  - `12-work-for-owner.patch`: work in a calendar of someone else that the user may change is done for its owner
    (an assistant's work; Flashlight's CalDAV server schedules it as the owner's). A meeting made there has the
    owner as its organizer and the user as `SENT-BY` (the plugins wrote the user as the organizer, so the answers
    didn't reach the owner's meeting); moving or deleting it asks whether to notify the participants, as for the
    user's own meetings (the plugins took it for someone else's meeting and sent nothing). The participants' list in
    the text of an invitation letter no longer names the organizer. With `calendar_allow_invite_shared` (set in
    Flashlight's calendar settings) the user may invite people there.
  - `13-new-event-calendar.patch`: a new event goes to a calendar on the screen only: of those with an "eye" on
    (else of the switched-on ones), the ones the user may add events to. The only one; else the one selected in the
    list; else the user's main calendar; else their first own one; else the first in the list. With none, no event
    dialog opens and a warning (`nocalendarshown`) tells the user to show a calendar they may add events to. The
    plugins took the selected calendar, often one off the screen, whose new events the user then didn't see.
  - `14-answer-for-owner.patch`: in a calendar the user may change, the owner's invitations show the answer
    buttons, and the user answers for the owner (the answer letter names the owner, `SENT-BY` the user; Kolab's own
    way of answering for a resource).
  - `15-dialog-organizer.patch`: the event dialog showed the user as the organizer of a new meeting in a calendar
    of someone else (the meeting was saved with the owner, patch 12); now it shows the owner, and a new meeting
    there gets `SENT-BY` the user in the webmail's own letters too.
  - `16-quickview-refresh.patch`: while calendars are shown alone (the "eye"), the browser's check for changes
    drew changed events of the other switched-on calendars into the view. Now they wait until those calendars are
    shown. Kolab's matching of the shown calendars in that code had its arguments the wrong way round.
  - `17-owner-name.patch`: the name of the owner of a calendar of someone else, from Flashlight's view of the
    mailboxes (`directory_mailbox`): the event dialog shows the organizer as "Name (address)", and a meeting made
    there names its organizer.
  - `18-remember-quickview.patch`: the calendars shown alone (the "eye") are remembered with the calendars' other
    settings of the user (as their switches are), and shown so again at the next visit.
  - `19-utc-times-local.patch`: the time of an invitation or answer letter was shown in the event's own time zone,
    and Gmail writes its times in UTC ("16:00 - 17:00 (UTC)" for an 11:00 meeting in New York). A time in UTC is
    shown in the user's time zone now; an event with a time zone of its own is shown as before.
  - `20-quickview-leave.patch`: with two calendars shown alone (the "eye", one added with Ctrl), taking both eyes
    off one by one brought the switched-on calendars back but left the last one of the eye on the screen, even
    with all switches off. Its events are taken away now.
  - `21-busy-time.patch`: "Count in my busy time", a switch in the properties of the user's own calendars (on by
    default, as RFC 6638 and phones have it): the calendar's `schedule-calendar-transp` (`opaque` or
    `transparent`), read and written by libkolab's DAV client. Flashlight's CalDAV server leaves the events of a
    calendar with it off out of the person's free/busy (colleagues' busy times, the availability of attendees), and
    Sabre does the same when it schedules. A calendar made on a phone gets the switch in the webmail too.
  - `22-calendar-order.patch`: the calendar list starts with the user's main calendar, then their other ones, then
    other people's (libkolab sorted all by name). The main calendar is the one of `kolab_dav_default_folder_regex`
    (Flashlight's libkolab settings: `calendars/<address>/default`, which the server makes at the first sign-in).
  - `23-colleague-busy-times.patch`: colleagues' busy times on the grid. The list's search (Enter) finds people of
    the user's own mail domain in "Colleagues" (`directory_mailbox`); one switched on joins the list as "Name
    (address)" and shows that person's busy times as "Busy" blocks without titles, from the server's free/busy
    service (a new read-only calendar class, `caldav_user_calendar`, modelled on Kolab's own `kolab_user_calendar`,
    which needs Kolab's LDAP; Kolab's CalDAV driver had it commented out). The added colleagues are kept in the
    user's preferences (`calendar_colleagues`); "Remove from list" (shown for the CalDAV driver now, for these
    calendars only) takes one out. A calendar shared with the user shows its owner first: "Name (address):
    calendar", "Name (address)" for the owner's main calendar, the owner's calendars together (libkolab put the
    owner's address before the calendar's name). Fixes found on the way: Kolab's `init_calendars()` cleared its
    refresh flag after selecting a calendar, so removing the selected calendar set the later ones up again (shown
    twice, a removed one back on the grid); a calendar removed while shown alone ("eye") left its events on the
    grid; the eye wasn't marked in the search results in Elastic (a selector found them in Larry only) nor on a row
    added while the list was filtered; switching a search result on while calendars were shown alone showed it
    twice; a change of the calendars' switches is saved only when something changed (Roundcube saves all the
    preferences as the request read them, so an unchanged repeat could undo another request's change).
  - `24-dav-sequence.patch`: a change of a meeting's time, repetition, place or status didn't count its
    `SEQUENCE` up (RFC 5545): the Kolab format does it itself when it writes an event, the CalDAV storage writes
    the sequence it gets, and nothing set it. The stored meeting and the letters to people outside kept the first
    invitation's number, by which mail programs tell an update from an old letter. Now the CalDAV driver counts it
    up where it sets the answers back to "waiting" (a change of one occurrence: Kolab's own count, as before), and
    the letter about a deleted meeting (`CANCEL`) counts it up too (RFC 5546: a cancellation is a significant
    revision; it went with the number of the last update).
  - `25-floating-times.patch`: a floating time (`DTSTART:20261224T090000`, without a time zone and not UTC: the same
    wall time anywhere, RFC 5545) was taken for UTC, as sabre/vobject does when it is given no zone. The webmail
    showed such an event hours off (9:00 as 4:00 in New York), and saving it for any reason moved it there on every
    device. Now it is read in the user's own zone, and saved with that zone. All-day dates aren't touched.
  - `26-closed-events.patch`: an event the user sees only as "Busy" (the owner's private one, in a calendar the user
    may change; the server marks it `X-FLASHLIGHT-BUSY`) had **Edit** and **Delete** in its dialog, and the server
    refused the change ("Failed to save changes"). It can only be looked at now.
  - `27-split-series.patch`: "this and all later occurrences" of a series with deleted (`EXDATE`) or changed
    occurrences. Kolab lost them on the way: moved to another time, the old series' deleted occurrences came back;
    with another change (the title), the later deleted ones came back and the new series got a copy of every changed
    one, the earlier ones too. And the deleted ones were left out when the occurrences for the new series' `COUNT` were
    counted, which counts them (RFC 5545), so the series got a day too long. Now the earlier ones stay in the old
    series, and the later ones go to the new one (moved to another time, it takes the deleted ones along; the changed
    ones take the new time).
- `kolab/`: the plugins' libraries: sabre/vobject 4.5.9 and PEAR HTTP_Request2 2.7.0 (with their dependencies),
  and Flashlight's own: libphonenumber-for-php-lite 9.0.46 (Google's phone number rules, for the phone numbers
  users give for the "Colleagues" address book; with symfony/polyfill-mbstring).
  Left out on purpose: caxy/php-htmldiff (GPL 2.0) and lolli42/finediff, which only the event history needs, and
  the CalDAV driver has no history.
- `dav/`: SabreDAV 4.7.1 for the CalDAV server.
- `less/`: less.php 5.5.2, used only to compile the styles (Kolab's own build uses lessc, which needs Node.js).

All three pin PHP 8.3 (`config.platform`), the server's PHP.

## Build (as a normal user)

```bash
sudo dnf install -y git php-cli php-xml php-mbstring php-pecl-zip   # git only for the build: sudo dnf remove -y git after it
git clone https://github.com/georgio-sd/flashlight && cd flashlight
bash build/calendar/build.sh ~/calendar-out
```

It prints both archives' SHA-256. Look into them before publishing:

```bash
cd ~/calendar-out
tar tzf roundcube-kolab-calendar-*.tar.gz | cut -d/ -f1 | sort -u        # calendar libcalendaring libkolab
tar tzf roundcube-kolab-calendar-*.tar.gz | grep -E 'libkolab.css$|vendor/autoload.php$'
tar tzf sabredav-*.tar.gz | cut -d/ -f1-3 | sort -u                      # vendor/sabre/... and vendor/psr/log
```

Upload them to `s3://flashlight-mail-server/vX.Y/packages/` and update their names in `base.sh` and in the
`Files` list of `1-dns-preset.yaml`, and the table above.

## Taking a newer version

- **Kolab's plugins**: read the commits since our release (`git log roundcubemail-plugins-kolab-3.6.1..TAG --
  plugins/calendar plugins/libcalendaring plugins/libkolab`), set `KOLAB_VERSION` and `KOLAB_COMMIT` in
  `build.sh`, and check that each patch still applies (`git apply --check`); drop a patch Kolab has taken. Update
  `kolab/composer.json` if the plugins' own `composer.json` files ask for other library versions. New SQL files in
  `plugins/calendar/drivers/caldav/SQL/mysql/` or `plugins/libkolab/SQL/mysql/` are applied by the installer
  (Roundcube's `bin/updatedb.sh`).
- **A library or SabreDAV**: change the version in `kolab/composer.json` or `dav/composer.json` and refresh the
  lock (`php composer.phar update --working-dir=build/calendar/dav`, on the build host). libphonenumber comes out
  every two weeks or so with the countries' new number ranges: take the latest one at each release.
- **Roundcube**: when the release takes a newer Roundcube package, set `RC_TAR`, `RC_URL` and `RC_SHA256` in
  `build.sh` and rebuild: the styles are compiled against Roundcube's own sources.

Raise `BUILD` (`fl21`, ...) for a rebuild of the same versions with other patches or libraries. Test a fresh
install and an instance replacement with the new packages: webmail calendar, a phone or Thunderbird over CalDAV,
an invitation, sharing a calendar, a phone number in Settings > Preferences > Phone numbers, a colleague's busy
times (search, switch on, remove from list) and a calendar's "Count in my busy time".
