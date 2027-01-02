<!-- Copyright 2020-2026 Samson (https://github.com/georgio-sd). SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE) -->
# Changelog

All notable changes of Flashlight Mail Server. Each release has a tag (`v1.0`, ...) and a page under GitHub
Releases with its templates. How to move a server to a newer release: [docs/UPGRADING.md](docs/UPGRADING.md).

## [Unreleased]

Changes for the next release (1.8). Its installer files are in the public bucket folder `v1.8/`; the `v1.7/`
folder is frozen.

| Program | 1.7 | 1.8 |
|---|---|---|
| AlmaLinux (server base image) | 10.3 | 10.3 |
| Roundcube (webmail) | 1.7.7 | 1.7.7 |
| Roundcube skin Larry | 03ccd35 | 03ccd35 |
| PostfixAdmin | 4.0.7 | 4.0.7 |
| phpMyAdmin | 5.2.3 | 5.2.3 |
| Rspamd (spam filter) | 4.3.5 | 4.3.5 |
| oletools (macro check in attachments) | 0.60.2 | 0.60.2 |
| olefy (connects oletools to Rspamd) | 9c01c57 | 9c01c57 |
| amazon-efs-utils (EFS client) | 4.0.2 with a patch | 4.0.2 with a patch |
| Kolab calendar plugins (webmail calendar) | 3.6.1 | 3.6.1 |
| SabreDAV (CalDAV/CardDAV server) | 4.7.1 | 4.7.1 |
| libphonenumber (phone numbers) | 9.0.46 | 9.0.46 |

### Added

- Telemetry: once a day, and after each install, the server sends the author of Flashlight a short report of numbers and
  settings, like the number of mailboxes and the instance type. It has no mail, domain names, mailbox addresses, names or
  passwords, and there is no setting to turn it off. What is sent and why:
  [ARCHITECTURE](docs/ARCHITECTURE.md#telemetry).

### Changed

- After a failed stack update the previous server goes back into service sooner, by up to a minute: it notices earlier that
  the new one is gone.

## [1.7] - 2026-12-30

A new server now takes over from the old one within about half a minute, also at the scheduled rebuild: it is installed
while the old one still works. If the new one fails, a working server is left. When the mail storage (EFS) can't be
reached for longer, you get an email while it lasts. The statistics page shows what the storage costs. The data on EFS
need no migration.

| Program | 1.6 | 1.7 |
|---|---|---|
| AlmaLinux (server base image) | 10.3 | 10.3 |
| Roundcube (webmail) | 1.7.7 | 1.7.7 |
| Roundcube skin Larry | 03ccd35 | 03ccd35 |
| PostfixAdmin | 4.0.7 | 4.0.7 |
| phpMyAdmin | 5.2.3 | 5.2.3 |
| Rspamd (spam filter) | 4.3.5 | 4.3.5 |
| oletools (macro check in attachments) | 0.60.2 | 0.60.2 |
| olefy (connects oletools to Rspamd) | 9c01c57 | 9c01c57 |
| amazon-efs-utils (EFS client) | 4.0.2 with a patch | 4.0.2 with a patch |
| Kolab calendar plugins (webmail calendar) | 3.6.1 | 3.6.1 |
| SabreDAV (CalDAV/CardDAV server) | 4.7.1 | 4.7.1 |
| libphonenumber (phone numbers) | 9.0.46 | 9.0.46 |

### Upgrading from 1.6

Follow [docs/UPGRADING.md](docs/UPGRADING.md). It has three steps, in this order, and none of them can be left out:

1. maintenance mode: stage 2 with `x-maintenance.yaml`;
2. stage 1 with `1-dns-preset.yaml`;
3. stage 2 with `2-deployment.yaml`, back to service.

No parameter needs to change: keep them all as they are. There is nothing to switch on afterwards either. If you have a
`user-script.sh` of your own that needs a restart of the server, see "Changed" below.

The data need no migration: the event log shows `UPGRADE data 1.6 -> 1.7` and `UPGRADE data now at 1.7`. If the
install fails before the server is ready, the data go back to 1.6 by themselves (`data back at Flashlight 1.6`).

From 1.1 to 1.5, upgrade straight to 1.7 and keep the parameters; read the notes of the releases in between too,
above all those of 1.5: it has important security fixes of the spam filter.
From 1.0, upgrade to 1.4 first: a new server of 1.7 refuses the data of 1.0.

### Added

- An email when the mail storage (EFS) doesn't answer for 10 minutes: mail is down then, and until now you only learned it
  afterwards, when the storage was back and the server had restarted itself.
- The page "Mail storage statistics" shows what the storage costs a month by AWS's list prices of your region, and what it
  would cost without Infrequent Access. It appears after the first night. For this the server may read the metrics of AWS
  CloudWatch (`cloudwatch:GetMetricStatistics`) and reads AWS's public price list once a night.

### Changed

- Less time without mail when settings change: about half a minute instead of one and a half to two minutes. The new server
  prepares its settings and restarts while the previous one still works, and the calendar's programs on the mail storage,
  about 1800 files, are no longer deleted and unpacked again every time, only what differs is written.
- The scheduled rebuild and the move to a cheaper Spot pool install the new server first: mail is down for about half a
  minute instead of 6 to 10 minutes. If the new server fails, the old one goes on, and with AlertEmail you get an email. By
  hand: `replace-instance --planned "reason"`. For this the server may ask its own Auto Scaling group for a second instance
  (`autoscaling:SetDesiredCapacity`).
- `user-script.sh`: the server isn't restarted after it any more. What it enables starts with the other services. If you need
  a restart, make `reboot` its last command: the install goes on after that.

### Fixed

- When AWS took a new Spot instance back in the middle of a stack update, the update failed. Now the next instance goes on
  with it.
- When AWS took the previous Spot instance back during a stack update, the instance that replaced it could take over from the
  update's new server, which worked already, and mail was down a second time. Now it waits and goes.

### How it was tested

Replacing a mail server is the moment when the most can go wrong. So this release was tested with real failures on a server of
its own: mail was asked for from outside every second, and a program wrote to the database all the time. After every failure
one whole server had to be left, by itself: all services up, every message and every database row still there.

The tests ran for more than 20 hours. In that time 105 servers were started, and 73 times it was checked that the one in
service was whole.

- **The new server fails**: it breaks off, hangs, restarts, or is terminated without a word. Before it has taken over, mail
  isn't interrupted at all. After that the previous server comes back by itself, in 1 to 2 minutes (if the new one hangs, once
  its time limit is reached; if it was upgrading the data, they go back first, which takes about 5 minutes more).
- **AWS takes a Spot instance back**, with real interruptions at bad moments: the previous server or the new one, just before
  the takeover, in the middle of a data upgrade. The next instance goes on with the work.
- **The mail storage (EFS) can't be reached** for 3 to 20 minutes, by the previous server or the new one, even at the very
  moment of the takeover. The databases stay undamaged, and the server goes on once the storage answers. After 10 minutes an
  email says so.
- **The upgrade from 1.6** was broken off three times in a row: a failure after the data had been upgraded, a Spot
  interruption and a terminated server in the middle of the upgrade. The next instance finished it, and the data were the same
  as before.
- **Other trouble**: AWS has no capacity for a new server, a stack update begins during a planned replacement, Amazon Route 53
  refuses or doesn't answer, an installer file is missing, the update of the operating system is cut off, `user-script.sh`
  fails, hangs or restarts the server.
- **17 random failures**: one of the two servers was hit at a moment nobody had chosen.

## [1.6] - 2026-12-28

The server gets over trouble with the mail storage (EFS) by itself: it connects again at once after a short break, restarts
after a long one, and keeps trying when the storage can't be reached at its start. A database that hangs no longer holds up
a replacement or an update, and a new server takes the public address only once it can work with it. The installation guide
now has the steps to restore from a backup. The data on EFS need no migration.

| Program | 1.5 | 1.6 |
|---|---|---|
| AlmaLinux (server base image) | 10.3 | 10.3 |
| Roundcube (webmail) | 1.7.7 | 1.7.7 |
| Roundcube skin Larry | 03ccd35 | 03ccd35 |
| PostfixAdmin | 4.0.7 | 4.0.7 |
| phpMyAdmin | 5.2.3 | 5.2.3 |
| Rspamd (spam filter) | 4.3.5 | 4.3.5 |
| oletools (macro check in attachments) | 0.60.2 | 0.60.2 |
| olefy (connects oletools to Rspamd) | 9c01c57 | 9c01c57 |
| amazon-efs-utils (EFS client) | 4.0.2 | **4.0.2 with a patch** |
| Kolab calendar plugins (webmail calendar) | 3.6.1 | 3.6.1 |
| SabreDAV (CalDAV/CardDAV server) | 4.7.1 | 4.7.1 |
| libphonenumber (phone numbers) | 9.0.46 | 9.0.46 |

### Upgrading from 1.5

Follow [docs/UPGRADING.md](docs/UPGRADING.md). It has three steps, in this order, and none of them can be left out:

1. maintenance mode: stage 2 with `x-maintenance.yaml`;
2. stage 1 with `1-dns-preset.yaml`;
3. stage 2 with `2-deployment.yaml`, back to service.

No parameter needs to change: keep them all as they are. There is nothing to switch on afterwards either.

The data need no migration: the event log shows `UPGRADE data 1.5 -> 1.6` and `UPGRADE data now at 1.6`. If the
install fails before the server is ready, the data go back to 1.5 by themselves (`data back at Flashlight 1.5`).

From 1.1, 1.2, 1.3 or 1.4, upgrade straight to 1.6 and keep the parameters; read the notes of the releases in between too,
above all those of 1.5: it has important security fixes of the spam filter.
From 1.0, upgrade to 1.4 first: a new server of 1.6 refuses the data of 1.0.

### Added

- After a long break of the connection to the mail storage (EFS), 5 minutes or more, the server restarts itself as soon as
  the storage answers again. Before, its database could hang until somebody ended it by hand. The event log has a
  `REBOOT` line, and with AlertEmail you get an email. If the storage can't be reached when the server starts, it keeps
  trying, and mail works once it is there. How it works, and how to switch it off: docs/ARCHITECTURE.md, "After a long
  break".
- docs/INSTALL.md, "Restoring from a backup": messages of a mailbox, a database, or the whole mail storage on a new server,
  step by step. "Replacing the server now" has a way with one and a half to two minutes without mail instead of 6 to 10.

### Changed

- Newer libraries in the calendar server and the webmail's calendar: sabre/uri 2.3.7 and 3.1.3, sabre/event 5.1.10,
  sabre/xml 4.1.3. They read some addresses of calendars and events more correctly.

### Fixed

- When Amazon EFS closed several connections in a row, most likely in the first minutes after a server had started, mail
  could stand still for half a minute: the EFS client waited longer before every new try. The server now has the client
  with a patch of ours and connects again at once. The patch was sent to AWS.
- A database that hung couldn't be stopped, and a replacement of the server, or the takeover by a new one, waited for it with
  mail down, for more than an hour in a test. It now gets a minute, then it is ended by force, with a `WARN` line in the event
  log. No data are lost by that.
- A new server took the public address at once, before it knew that the previous one had stopped. When it then gave up, the
  address was gone with it, and mail stood still although the previous server worked. It now takes the address only once the
  previous server has stopped and its own database runs.
- A new server that couldn't reach the mail storage (EFS) after its restart stayed down without a word, and a stack update
  waited for it for up to 100 minutes. It now tries again every minute and starts once the storage is there. After 10 minutes
  a stack update fails, and the previous server comes back if the release hasn't changed; after an update to a newer release
  run the update again. After a replacement by AWS you get an email (AlertEmail).
- The email "server install failed, no retry" didn't say what to do, and took a stack whose last operation had broken off for
  one that couldn't be read. It now names the case and the steps.

## [1.5] - 2026-12-27

Important security fixes of the spam filter, calendars and contacts out of beta, much less time without mail when
settings change, and upgrades and server replacements that survive far more. The data on EFS need no migration.

| Program | 1.4 | 1.5 |
|---|---|---|
| AlmaLinux (server base image) | 10.3 | 10.3 |
| Roundcube (webmail) | 1.7.7 | 1.7.7 |
| Roundcube skin Larry | 03ccd35 | 03ccd35 |
| PostfixAdmin | 4.0.7 | 4.0.7 |
| phpMyAdmin | 5.2.3 | 5.2.3 |
| Rspamd (spam filter) | 4.3.2 | **4.3.5** |
| oletools (macro check in attachments) | 0.60.2 | 0.60.2 |
| olefy (connects oletools to Rspamd) | 9c01c57 | 9c01c57 |
| amazon-efs-utils (EFS client) | 4.0.1 | **4.0.2** |
| Kolab calendar plugins (webmail calendar) | 3.6.1 | 3.6.1 |
| SabreDAV (CalDAV/CardDAV server) | 4.7.1 | 4.7.1 |
| libphonenumber (phone numbers) | 9.0.45 | **9.0.46** |

### Upgrading from 1.4

Follow [docs/UPGRADING.md](docs/UPGRADING.md). It has three steps, in this order, and none of them can be left out:

1. maintenance mode: stage 2 with `x-maintenance.yaml`;
2. stage 1 with `1-dns-preset.yaml`;
3. stage 2 with `2-deployment.yaml`, back to service.

No parameter needs to change: keep them all as they are.

The data need no migration: the event log shows `UPGRADE data 1.4 -> 1.5` and `UPGRADE data now at 1.5`. If the
install fails before the server is ready, the data go back to 1.4 by themselves (`data back at Flashlight 1.4`).

From 1.1, 1.2 or 1.3, upgrade straight to 1.5 and keep the parameters; read the notes of the releases in between too.
From 1.0, upgrade to 1.4 first: a new server of 1.5 refuses the data of 1.0.

### Changed

- Calendars and contacts are no longer beta. They were tested step by step, by scripts that work in the programs as
  people do: the webmail, Outlook with CalDav Synchronizer, an iPhone and an Android phone (both virtual; on Android
  DAVx⁵ and Google Calendar), and a Gmail user outside. The tests cover meetings and series, shared calendars and an
  assistant's work, private events, busy times, groups, and the address book. The errors of the calendar they found are
  fixed (see "Fixed"); what the programs themselves can't do is in the guide, docs/CALENDAR.md.
- Mail storage statistics page: it explains that AWS counts every file in the Infrequent Access class as at
  least 128 KB. When mail nobody opened for 30 days moves there, the storage size jumps (small messages count up to
  128 KB each), while the storage costs less.
- Webmail: its scripts, styles and images come straight from the web server, not through PHP. A page opens
  faster the first time, and several users logging in at once no longer keep each other waiting.
- Rspamd 4.3.5 (spam filter, with the fixes of 4.3.3 and 4.3.4): a small crafted 7z attachment can no longer stall
  it, and a 7z archive can no longer hide a blocked file from the attachment check; a crafted From address
  can no longer make the DMARC check look at another domain; attachments hidden by unusual MIME markup or encodings
  are found and checked; other crafted messages can no longer crash or stall it, or run a script in its web interface
  when they are learned there; SPF checks no longer fail for a while on some short DNS answers; fewer false
  hidden-text marks on newsletters. A message that stalls the filter twice within an hour is refused for a
  day with a temporary error (Rspamd's new protection).
- AttachmentPolicy `Gmail` and `Strict`: mail with an archive whose list of files can't be read, crafted to hide it or
  damaged, now goes to Junk, as mail with an encrypted archive does. Before, that only added a point.
- Limits on outgoing mail: mail to colleagues (the sender's own mail domain) is counted apart, 200 messages an hour
  and 1000 a day, so an invitation to a large meeting no longer stops at the 30th participant. Mail to the outside
  keeps its 30 an hour and 300 a day. If you have limits of your own in `override.d/ratelimit.conf`, they stay as they
  are, for all mail together; docs/INSTALL.md says how to get the separate ones.
- amazon-efs-utils 4.0.2 (mounts the mail storage): the current release of the EFS client. Its fixes are for ways of
  mounting that Flashlight doesn't use.
- Macro check in attachments: two libraries of oletools are updated (pyparsing 3.3.4, msoffcrypto-tool 6.1.2). A crafted
  PowerPoint file with false record sizes is rejected, and a fault of pyparsing 3.3.3 in reading macro code is gone.
- libphonenumber 9.0.46 (the rules for phone numbers in the webmail's settings): new number ranges in Austria,
  Brazil, Germany, Iran, Norway, Pakistan, Taiwan, Turkey and some smaller countries.
- **Upgrades from 1.0 go through 1.4.** The new server refuses the data of 1.0, before it takes the running server's place:
  update to 1.4 first, then to 1.5. From 1.1 and later, upgrade straight to 1.5.

### Fixed

- Postfix: files of your own in `/mnt/mailserver/etc/postfix/`, tables for `header_checks` or `transport_maps` for example,
  were deleted at every install; only `main.local.cf` stayed. They stay now. Which table types to use: docs/INSTALL.md,
  "Customizing the server".
- Your own cron jobs that call one of Flashlight's scripts (`db-backup` at another time, for example) were deleted from the
  crontab at every install.
- Calendar: an answer to a meeting given on an Android phone (DAVx⁵) was lost without a word when another
  attendee had answered since the phone's last sync: the phone showed the answer, then took it back. The server
  now takes such an answer, and keeps the other attendees' answers.
- Calendar: a meeting moved in the webmail (or with a new place, repetition or status) kept the number of its
  first version (`SEQUENCE`), and so did the letters to people outside about the change; a cancellation letter
  went with the number of the last update. Mail programs use the number to tell an update from an old letter. The
  webmail now counts it up for both.
- Calendar with Outlook (CalDav Synchronizer): an answer to a colleague's meeting was sometimes lost, and Outlook
  could drop the other attendees from the user's copy of a meeting or undo its cancellation (seen then on the
  user's phone or in the webmail). The server now takes only the attendee's own part from a program: the answer,
  alarms, free/busy; the meeting itself stays as the organizer made it.
- Calendar with Outlook (CalDav Synchronizer): a meeting Outlook kept twice (a second copy made from the
  invitation letter) made the add-in fail at every sync with an error, until the copy was deleted by hand. The
  server now takes the answer given in the second copy into the meeting, and the add-in removes the copy from
  Outlook at the next sync. Events whose file name or UID is longer than 200 characters are taken too.
- Calendar: deleting one occurrence of a repeating meeting set every attendee's answer for the whole series back
  to "waiting". Now only a new time or repetition does.
- Calendar: an answer for one occurrence of a repeating meeting, given on an Android phone (DAVx⁵) after another
  attendee had answered for another occurrence, was refused and lost. The server now takes it.
- Calendar with Outlook (CalDav Synchronizer): what the server kept of a meeting when Outlook saved it (the
  organizer's part, such as a deleted occurrence) reached Outlook only with the next change on the server. It now
  comes at the next sync. The setup in docs/CALENDAR.md adds "Conflict resolution: Outlook wins", so that an
  answer given in Outlook while the meeting changed on the server isn't overwritten.
- Calendar with Outlook (CalDav Synchronizer): an answer given in Outlook right after the invitation came, before
  the add-in's next sync, never reached the organizer's meeting (Outlook's letter to a colleague wasn't taken). The
  server now takes a colleague's answer letter into the meeting and into the attendees' copies.
- Calendar with Outlook (CalDav Synchronizer): a meeting its organizer had deleted could come back from Outlook
  when the user's copy was deleted on another device while Outlook changed it. The server no longer keeps it, and
  the add-in removes it from Outlook at the next sync.
- Calendar with Outlook (CalDav Synchronizer): answering one occurrence of a repeating meeting in Outlook showed
  the organizer "tentative" for the whole series, which Outlook sets by itself. The series now stays waiting for
  an answer until one is given for it.
- Calendar with Outlook (CalDav Synchronizer): in a meeting organized in Outlook, Outlook never showed the answers
  given on phones (iPhone, Android): it shows only the answers that come by letter, and phones answer through the
  server. The server now also sends the organizer a phone's answer as a letter.
- Calendar with Outlook (CalDav Synchronizer): when Outlook took an answer letter for a meeting it organized, it
  saved the meeting with the phones' answers as "waiting", and the server set them back in every copy, on the
  phones too; a phone that answered at that moment lost its answer. The server now keeps the answers it has, and
  such a save changes the attendees' copies only in the answers.
- Calendar: an event written without a time zone (some programs and imported files do that) showed at the wrong
  time in the webmail, by the user's distance from UTC (9:00 as 4:00 in New York), and saving it there moved it on
  every device. The webmail now shows it at its own time, as phones and Outlook do.
- Calendar: an all-day event made its owner busy for colleagues at the wrong hours, by the distance from UTC (in
  New York from 7 PM the evening before to 7 PM), and so did an event written without a time zone. The busy times
  now follow the server's time zone (TimeZone), in the webmail and in the availability phones and mail programs ask
  for.
- Calendar: in a calendar shared with the right to change it, the webmail offered **Edit** and **Delete** for the
  owner's private events (shown as "Busy"), then failed to save. Such an event can only be looked at now.
- Calendar with Outlook (CalDav Synchronizer): when an assistant moved a manager's meeting in Outlook, the manager
  appeared among the participants of their own meeting, waiting for an answer.
- Calendar: moving or deleting "this and all later" occurrences of a repeating meeting, or ending it earlier, set the
  answers for the unchanged ones back to "waiting" too. Now they stay.
- Calendar: a deleted occurrence of a repeating event came back when the whole series was moved to another time in the
  webmail or on an Android phone, on most devices. It stays deleted now. (An iPhone and Outlook drop such exceptions
  themselves when they move a series.)
- Calendar: when "this and all later" occurrences were changed in the webmail, in a series with deleted or moved ones,
  deleted ones came back, moved ones could show twice, and the series got one more at its end.
- Calendar: a group of the company ("Colleagues") the user had once written to was suggested as a person in
  **Participants**, before the group itself. Chosen so, it wasn't turned into its members, and the meeting didn't come
  into their calendars. Now the group is suggested.
- Calendar: the letter to someone outside about a meeting made on an iPhone came from a bare address. It now carries
  the person's name from PostfixAdmin.
- Calendar with Outlook (CalDav Synchronizer): when a meeting saved by Outlook was moved, cancelled or answered on a
  phone, people outside didn't learn of it. The server now sends them the letter.
- Calendar with Outlook (CalDav Synchronizer): when a meeting made in the webmail, or changed on an Android phone, was
  then changed in Outlook, people outside got Outlook's letter and then a false cancellation from the server. And a
  reminder added on an Android phone sent them the invitation once more. Neither happens now.
- Calendar with Outlook (CalDav Synchronizer): when someone outside moved a meeting whose invitation Outlook had saved
  from the letter, it showed twice in the webmail and on phones, at the old time and at the new one, and its
  cancellation wasn't taken. The change now goes into the same meeting.
- Calendar with Outlook (CalDav Synchronizer): an invitation from someone outside, answered in Outlook right after it
  came, before the add-in's next sync, stayed unanswered on the user's phone and in the webmail (the organizer got the
  answer). The mail server now hands a user's own answer to the calendar too. If you set `transport_maps` in your
  `main.local.cf`, see docs/INSTALL.md, "Customizing the server".
- Calendar guide (docs/CALENDAR.md): what an assistant can do in each program, how to add a shared calendar on
  Android and in Outlook, and what to do when someone outside doesn't see a meeting (their spam folder).
- Upgrade backups: the nightly cleaning of database dumps deleted the dumps in them after 28 days, not 90 (since 1.3).
- Failed upgrades: the backup is checked before the data are brought back from it. If a file of it is missing or
  damaged, nothing is changed, and the event log says which one. Before, the databases whose dumps were missing were
  dropped from the server (their copies stayed in `failed/`). What to do then: docs/UPGRADING.md, "If the upgrade
  backup isn't whole".
- Failed upgrades: while a release was changing the data, and when bringing them back failed, the data still counted
  as the old release's, so the previous server could start working on half-changed data. They now count as the new
  release's from the start of the upgrade. If that can't be recorded, the install stops before it changes anything.
- An upgrade cut off halfway (a Spot interruption, for example) and followed by an install of the next release was
  forgotten, and the new release was built on half-upgraded data. The data now go back to the backup first, whatever
  release was being installed. If the data were used by an older server since, the install stops and asks: see
  docs/UPGRADING.md, "If an old upgrade was left open".
- Upgrades: if the end of an upgrade couldn't be written to the EFS, nobody learned of it, and the next install brought
  back the data from before the upgrade. The server now tries for half a minute, then writes a `FAILED` line and sends
  an email with the command that closes the upgrade; the nightly backup tries it too.
- Failed upgrades: when bringing the data back failed twice (a dump that MariaDB refused, for example), every further
  try failed too, even with the cause gone, also `upgrade-data rollback` by hand. And after the second try the
  webmail had no `temp` and `logs` folders, so the next install stopped.
- Failed upgrades: the spam filter's own data (its web interface settings, statistics and the whitelist of partner
  domains) are in the upgrade backup too, and go back with the rest.
- Failed upgrades: the databases as the failed install left them are kept in the backup's `failed/` before the old
  ones are restored. How long bringing the data back took is in the event log and in `HISTORY`.
- Failed upgrades: an install that failed early, on data another install had left half-upgraded, restored the
  databases to its own disk instead of the EFS and reported success. It now leaves the upgrade open for the next
  install. The same goes for an instance that doesn't have the EFS. The event log says why and what to do.
- Web application updates: when an update failed and the old database couldn't be loaded back, the event log still said
  that the old version was restored. It now says what is missing and where it is.
- Backups: if the server went in the middle of writing one (a Spot interruption, for example), the cut-off file looked
  like a good one: a nightly database dump, or the archive of a web application's old version, whose unpacked folder was
  then deleted. Files are now written aside and get their name only when they are whole.
- Upgrade backups older than 90 days were deleted only at the next upgrade. The nightly backup now does it, except for
  the backup of an upgrade that isn't finished.
- New server: if the instance metadata of AWS didn't answer in the first moments after the reboot, a good install was
  not reported to CloudFormation, which then rolled the stack update back. The server now waits for it.
- New server: a good install counted as failed when a service needed more than 2 minutes to start after the reboot
  (the antivirus and the spam filter on a small instance, for example), and an update was rolled back. The server now
  waits up to 6 minutes.
- Stack updates: when the signal that the new server works got lost on its way to CloudFormation, the stack rolled back
  and deleted the good server, with no trace in the event log. The signal is now repeated, and if it doesn't get
  through, there is a `WARN` line and an email.
- After a failed stack update the previous server wrote `RESUME`, "the Elastic IP is back", even when the address or a
  service wasn't. It now goes on trying until everything is back, also after a restart, starts the missing services
  again every minute, and sends an email after 6 minutes.
- After a failed stack update the previous server went back into service without looking whether an upgrade of the data
  was still open: on data changed in part, or in a way that let the next install bring back old data over the new. It
  now closes its own upgrade, and if the data need a new install, it asks for one and sends an email. If the data
  belong to a newer release, you get an email too.
- After a failed stack update that changed settings, the previous server came back without some of its own: answers to
  meetings from people outside no longer reached the calendar, Flashlight's cron jobs were those of the failed server
  (no weekly price check after a failed change from Spot to On-Demand), and the virus scanner's signatures were gone
  after a failed switching-off of the antivirus.
- Stack updates: when the previous server didn't stop its services in time, because it had lost its connection to the mail
  storage for example, the new one could start on the databases while the old one still used them. It now ends the update
  before it touches the databases, and says which server it is and what to do: docs/UPGRADING.md, "If the previous server
  didn't stop".
- After a long break of the connection to the mail storage (EFS), MariaDB's log could fill the server's disk. When MariaDB
  starts, a log over 500 MB is now cut to its last megabyte. MariaDB itself can hang after such a break: docs/INSTALL.md,
  "Troubleshooting", has the command that helps.
- Mail programs got no answer from the server for up to a minute and a half at random moments, a few times a day at most: when
  the connection to the mail storage (EFS) broke for a moment, Postfix waited for a lock there. Its locks are on the
  server itself now.
- After a new server took the public address, it sometimes waited a minute for a lost connection to AWS, and mail was down
  that much longer.
- New server: when Amazon Route 53 didn't answer or refused while a replacement checked the DNS records of your domains, its
  install failed, and mail stayed down until another one worked. The install now goes on, as the records are there from
  before; you get an email with the command that checks them later. One domain with a problem no longer keeps the others
  from their records.
- Stack updates: a previous server that was just coming back could take the public address from the new one, or stop its
  install. The new server now takes the address again before `READY`.
- New server: `READY` is no longer written, and a stack update no longer ends well, when another instance has just
  taken the mail storage over.
- Stack updates: when the install of the new server hung, CloudFormation deleted it after 30 minutes, before the
  install's own limit (60 minutes) could stop it, and an upgrade of the data stayed half done. The install is now
  stopped after 30 minutes, brings the data back and reports the failure. CloudFormation waits up to 100 minutes, only
  for a server that is gone without a word: a good or a failed install ends the wait at once, as before. An update also
  has the time now when AWS takes the new Spot instance back in the middle of it.
- New server: the first steps of the install (the update of the operating system, the AWS CLI, the downloads) had no
  time limit. When one of them hung after a replacement, mail was down with no further try and no email. They have limits
  now, and slow package mirrors are left for faster ones. If the update of the operating system fails, the event log
  has a `WARN` line.
- New server: a server that lost the mail storage to another one at the very end of its install, while your
  `user-script.sh` ran, went on with it, rebooted and started its services on the other server's data for a moment. It
  now stops at once and stays idle. A server that stays up for diagnosis after three failed installs also lets go of
  the mail storage: its database kept running there, so the install of the next server could fail.
- Your own install script (`user-script.sh`) ran also after a failed install, on a half-made server, before the data
  went back, and even when another server had taken the mail storage over. And if it hung, the install never ended: no
  email, no further try. It now runs only after a good install and is stopped after 10 minutes. If yours takes
  longer, move the long part to a cron job.
- New server: when the installer couldn't be downloaded from the config bucket, a stack update waited for its whole
  timeout. It now fails at once, also without AlertEmail, and the server in service isn't touched. The email says why. The
  same goes for a stage 2 that is updated to 1.5 before stage 1.
- New server: the EC2 console's system log ("Get system log") shows each step of the install and, if it fails, the reason,
  without SSH.
- Stack updates while the server is in service (a change of settings): mail is down for one and a half to two minutes
  instead of 4 to 5 minutes. The new server installs all packages and gets all files while the old one still works. If
  one of them fails or hangs, the update fails and mail wasn't down at all. Before it uses the databases, the new server
  makes sure that the old one has closed them.
- Antivirus: an install failed when the servers of the virus signatures didn't answer, although the mail storage had the
  signatures of the last hours. The server now starts with those and updates them once it runs. When the antivirus is
  switched on for the first time, the signatures are downloaded before the new server takes over.
- New server: MariaDB gets several tries to start, for example while the mail storage still keeps the locks of a
  server that was gone without a shutdown. If it doesn't start, the event log says why.
- New server: the installer's files come from the config bucket in one download instead of about 60, which saves most of a
  minute.
- New server: a file of the installer that is missing in the config bucket, or can't be read, is named in the event log or
  the email (before: `base.sh exit 127 at command ''`), in the first minute of the install.
- Your own install script: when it couldn't be downloaded, the server was installed without it and nobody learned of it.
  The event log has a `USER` line now. A file with a longer name (`user-script.sh.old`) no longer counts as the script.
- New server: if the install script itself broke off (killed because the memory was full, for example), nobody reported it,
  and an upgrade of the data stayed half done. The data now go back and the failure is reported like any other.
- New server: when AWS replaced the server while a stack update was running or rolling back (a Spot interruption, for
  example) and the install failed, there was no second try and no alert email. Now there are both, and the server
  reports nothing to the stack update, which waits for another one.
- New server: when an install failed and the Auto Scaling group didn't take the request for another try, no try
  followed, and the server stayed down. The instance now shuts down, and the group starts a new one.
- Upgrades: a database of your own with a space in its name stopped every upgrade, and a MariaDB user with one kept a
  failed upgrade from being undone.

## [1.4] - 2026-12-17

Calendars and contacts (BETA) in the webmail and for phones and computers, mail programs that set themselves up
from a mail address, upgrades that survive a Spot interruption or a second install at the same time, and
Rspamd 4.3.2. The data on EFS need no migration.

| Program | 1.3 | 1.4 |
|---|---|---|
| AlmaLinux (server base image) | 10.3 | 10.3 |
| Roundcube (webmail) | 1.7.7 | 1.7.7 |
| Roundcube skin Larry | 03ccd35 | 03ccd35 |
| PostfixAdmin | 4.0.7 | 4.0.7 |
| phpMyAdmin | 5.2.3 | 5.2.3 |
| Rspamd (spam filter) | 4.3.1 | **4.3.2** |
| oletools (macro check in attachments) | 0.60.2 | 0.60.2 |
| olefy (connects oletools to Rspamd) | 9c01c57 | 9c01c57 |
| amazon-efs-utils (EFS client) | 4.0.0 | **4.0.1** |
| Kolab calendar plugins (webmail calendar) | — | **3.6.1** |
| SabreDAV (CalDAV/CardDAV server) | — | **4.7.1** |
| libphonenumber (phone numbers) | — | **9.0.45** |

### Upgrading from 1.3

Follow [docs/UPGRADING.md](docs/UPGRADING.md). No parameter needs to change: keep them all as they are.

The data need no migration: the event log shows `UPGRADE data 1.3 -> 1.4` and `UPGRADE data now at 1.4`. The
new instance makes what the calendar needs: the `caldav` database and the calendar's tables in Roundcube's.
Each user's calendar is made at their first sign-in. If the install fails before the server is ready, the data
go back to 1.3 by themselves (`data back at Flashlight 1.3`), as in 1.3.

The calendar is on for everyone at once. It is BETA: to keep it out of the webmail for now, see
[Turning the calendar off](docs/CALENDAR.md#turning-the-calendar-off).

The stage 1 update adds discovery records to every mail domain's zone: SRV for `_imaps`, `_submission`,
`_submissions`, `_caldavs` and `_carddavs`, and TXT for the last two. If you made records with these names
yourself, Flashlight's replace them.

If you have global Sieve scripts of your own in `sieve_before2` to `sieve_before10`
(`/mnt/mailserver/etc/dovecot/custom.conf`), move them to `sieve_before11` or later before the upgrade: those
slots are Flashlight's now.

From 1.1 or 1.2, upgrade straight to 1.4 and keep the parameters; read the notes of the releases in between too.
From 1.0, first change the parameters listed under "Upgrading from 1.0" of 1.1 below.

### Added

- Calendars and contacts (BETA), guide: [docs/CALENDAR.md](docs/CALENDAR.md). A calendar in the webmail, and
  CalDAV and CardDAV for phones and computers (iPhone, iPad, Android with DAVx5, Thunderbird, Mac, classic
  Outlook for Windows with the free CalDav Synchronizer add-in):
  - meetings with invitations and answers by mail, with colleagues and people outside;
  - a calendar shown to colleagues to read, or to read and change: an assistant makes meetings in the manager's
    calendar in the manager's name, and answers invitations for them;
  - private and confidential events: others see "Busy" and the time only;
  - invitations and answers from outside go into the calendar by themselves; by default an invitation only from
    someone you wrote to or have in your contacts, settings in `/mnt/mailserver/etc/calendar/custom.ini`;
  - the address book "Colleagues" with everyone of the mail domain, in the webmail and on phones, with the mobile
    and work numbers each person adds in the webmail's settings;
  - a colleague's busy times on your calendar: find them in the calendar list's search; each calendar has "Count
    in my busy time" for what colleagues see;
  - deleting a mailbox also deletes its calendars, keeping a copy in the trash (`.ics` files);
  - the administrator can turn the calendar off in the webmail with one setting
    ([how](docs/CALENDAR.md#turning-the-calendar-off)).
- Mail programs and phones set themselves up from a mail address: the DNS of each mail domain gets the records
  that point them to the server for mail (IMAP, sending), calendars and contacts.

### Changed

- With fail2ban on, Dovecot no longer makes every login from an address wait a few seconds after a failed one: an
  office behind one address no longer waits because of one phone with an old password. fail2ban guards the logins;
  without it the slow-down stays.

- A failed webmail sign-in counts only for the web, not for mail programs; so does a failed calendar sign-in (new
  in this release): a phone with an old calendar password doesn't get its owner's mail programs banned.

- Global Sieve scripts: the slots `sieve_before2` to `sieve_before10` are Flashlight's now; an administrator's own
  scripts go from `sieve_before11`.

- Quieter logs: scanners' requests for missing PHP files no longer reach PHP and no longer log "Primary script
  unknown", refused requests by IP address no longer log an error each, and sshd no longer logs
  "AuthorizedKeysCommand path is not absolute" (EC2 Instance Connect, which the server doesn't use, is removed
  instead of overridden).
- Mail storage statistics page: the storage growth figures stand in even columns, so the row no longer shifts as the
  periods fill in, and the size stored now is set apart from them.
- amazon-efs-utils 4.0.1 (mounts the mail storage): the encrypted connection to EFS keeps its local port while the
  EFS proxy restarts, so nothing else can take it and the mail storage stays reachable.
- Rspamd 4.3.2 (spam filter): a critical memory error in its HTTP handling is fixed, it accepts only well-formed
  HTTP, and a worker that hangs is restarted after about 4 minutes; PDF attachments are checked faster and more
  accurately.
- The users of OpenDKIM, Valkey, Rspamd and ClamAV's updater have fixed IDs (5003 to 5006), like the mail and
  webmail users: their files on the mail storage keep the right owner whichever release's instance runs on it,
  also when an instance of the previous release takes over again after a failed upgrade.

### Fixed

- Two installs on the mail storage at once no longer break each other. When the old server is replaced (a Spot
  interruption) while a stack update installs the new one, the older install now stops as soon as the newer one
  takes the mail storage over, and leaves the data to it; before, both went on, ran two databases on the same
  files, and an upgrade could end with data that had to be restored by hand. An upgrade that an interrupted
  install left unfinished is now undone first and then made afresh.
- One user's wrong password no longer slows down sign-in to the webmail for everyone: the mail server delayed
  all sign-ins coming through the webmail after a few failures. fail2ban now sees the real address of each
  webmail sign-in.

## [1.3] - 2026-12-02

Upgrades that are all or nothing, ClamAV security fixes as soon as EPEL has them, stricter mailbox passwords,
refusing Junk to addresses that forward outside (off by default), and a newer EFS client. The data on EFS need
no migration.

| Program | 1.2 | 1.3 |
|---|---|---|
| AlmaLinux (server base image) | 10.3 | 10.3 |
| Roundcube (webmail) | 1.7.7 | 1.7.7 |
| Roundcube skin Larry | 03ccd35 | 03ccd35 |
| PostfixAdmin | 4.0.7 | 4.0.7 |
| phpMyAdmin | 5.2.3 | 5.2.3 |
| Rspamd (spam filter) | 4.3.1 | 4.3.1 |
| oletools (macro check in attachments) | 0.60.2 | 0.60.2 |
| olefy (connects oletools to Rspamd) | 9c01c57 | 9c01c57 |
| amazon-efs-utils (EFS client) | 3.4.0 | **4.0.0** |

### Upgrading from 1.2

Follow [docs/UPGRADING.md](docs/UPGRADING.md). No parameter needs to change: keep them all as they are.

The data need no migration. The new instance backs them up first, as every upgrade now does, and the event log
shows `UPGRADE data 1.2 -> 1.3` and `UPGRADE data now at 1.3`. If the install fails before the server is ready,
the data go back to 1.2 by themselves (`data back at Flashlight 1.2`) and the 1.2 server runs on them as before:
fix the cause and upgrade again (UPGRADING, "If the upgrade fails").

Mailbox passwords set from now on need at least 12 characters, with a digit, an upper case and a lower case
letter; the passwords you have keep working.

From 1.1, upgrade straight to 1.3 and keep the parameters; read the notes of 1.2 below too (webmail's network
access). From 1.0, first change the parameters listed under "Upgrading from 1.0" of 1.1 below.

### Security

- The server's AWS role may associate only its own stack's Elastic IP (it could associate any address of the
  account): a compromised server can't take the address of another server or service.
- Port 25 no longer relays mail from the server itself without a login: a process on the server (a broken-into
  admin application, for one) can't send spam out through it. Mail to your own domains is still accepted
  (PostfixAdmin's welcome mail), and Flashlight's own mail goes through the sendmail command as before.
- Mailbox passwords set in PostfixAdmin need at least 12 characters, with a digit, an upper case and a lower case
  letter (before: 5 characters, 3 letters, 2 digits). A new mailbox with the password fields left empty gets a
  random password. Existing passwords keep working.
- ClamAV gets its security fixes as soon as EPEL has them for the next AlmaLinux minor release (ClamAV 1.4.7, with
  fixes for crafted mail and files, reached only that branch): every new instance takes ClamAV from there when
  nothing else has to change for it, and otherwise keeps the one of its own branch (with a `WARN` when the next
  branch needs other packages).
- EPEL is pinned to the server's AlmaLinux minor release again: a newer `epel-release` changed its repository line,
  and the pin missed it. Without it, a server rebuilt after a new Red Hat minor release but before AlmaLinux's could
  get EPEL packages made for the newer system.

### Added

- Optional: mail that would go to Junk is refused instead of forwarded when it is addressed to an alias that
  forwards to an outside mailbox (Gmail, for example), so the outside service doesn't count forwarded spam against
  your server. Off by default; one crontab line turns it on, with exceptions such as `abuse@` in a settings file
  (INSTALL, "The spam filter").

### Changed

- A failed upgrade always leaves the data at the previous release. Until now the data were brought back only
  when a data change itself failed; an install that failed later left them at the new release, so going back to
  the previous release needed a restore by hand, and after a stack update without maintenance mode the old
  instance kept its services stopped. Now every upgrade is backed up and stays open until the new instance is
  ready, and a failed install restores the backup before it reports the failure: going back just works, and the
  old instance resumes service by itself.
- Upgrade backups (`/mnt/mailserver/backup/upgrade-*`) say what they are: each has a `HISTORY` file with what it
  holds and how the upgrade ended, and the folder of a failed attempt also keeps its install log. Once a later
  upgrade works, what the failed attempt left is packed into one archive overnight. The database dumps in them are
  compressed. UPGRADING explains the folder ("What's in backup/").
- A stage 2 update to a new release always installs a new instance. Until now CloudFormation kept the running
  one when the release didn't change the instance's start commands, and the new release came only with the next
  replacement (a Spot interruption, for example). The event log also warns when the stage 2 template and the
  installer files from stage 1 are of different releases.
- The weekly Spot price check no longer replaces the server only for it to land in the same pool, with minutes
  without mail and nothing saved. It compares current prices instead of 7-day averages, and with the second
  cheapest pool, from 25% up (was 30% above the cheapest): AWS's choice of the new pool may pass over the
  cheapest one, so at least two pools must be well below. A server younger than 14 days, and one whose group has
  only two pools, is left alone.
- AttachmentPolicy `Strict` also refuses 17 more Windows file types from Outlook's blocked list, among them
  shortcut and launcher files used in attacks (settingcontent-ms, appref-ms, application, search-ms, library-ms,
  appcontent-ms, website), Windows Sandbox files (wsb), Shell Scrap objects (shs), desktop themes (theme), data
  link files (udl), HTML components (htc), and the PowerShell files that were missing (ps2, ps2xml, psdm1, pssc).
- amazon-efs-utils 4.0.0 (mounts the mail storage): the encrypted connection to EFS comes back more reliably after
  a network hiccup (retries with backoff, detection of a dead connection).
- The Mail storage statistics page shows what the storage holds besides mail: the web applications, the database,
  upgrade backups and dumps, and file overhead (EFS stores every file in 4 KB blocks, plus metadata), instead of
  one "Other". A (?) next to each part of the storage bars explains it. INSTALL explains why a small server
  stores more than its mail.
- The backup of a web application kept after its update is one archive (`old.tar.gz`) instead of its folder of
  thousands of files: smaller, and far fewer files on EFS.
- PostfixAdmin's own mail (the welcome mail of a new mailbox, broadcasts) comes from `postmaster@` of the main
  domain instead of the admin's AdminEmail address; replies still reach the admin, as `postmaster@` forwards
  there.

## [1.2] - 2026-11-29

Webmail kept apart from the rest of the server, the Mail storage statistics page, messages up to 25 MB, Trash
and Junk emptied after 30 days, spam learning that works with Outlook's folders, and fixes of stage 1 rollbacks.
The data on EFS change: one migration.

| Program | 1.1 | 1.2 |
|---|---|---|
| AlmaLinux (server base image) | 10.3 | 10.3 |
| Roundcube (webmail) | 1.7.7 | 1.7.7 |
| Roundcube skin Larry | 03ccd35 | 03ccd35 |
| PostfixAdmin | 4.0.7 | 4.0.7 |
| phpMyAdmin | 5.2.3 | 5.2.3 |
| Rspamd (spam filter) | 4.3.1 | 4.3.1 |
| oletools (macro check in attachments) | 0.60.2 | 0.60.2 |
| olefy (connects oletools to Rspamd) | 9c01c57 | 9c01c57 |
| amazon-efs-utils (EFS client) | 3.4.0 | 3.4.0 |

### Upgrading from 1.1

Follow [docs/UPGRADING.md](docs/UPGRADING.md). Every parameter of a 1.1 stack is still allowed: keep them all
as they are. Two defaults changed (DnsPreset has none, InstanceLifecycle is On-Demand), but a stack keeps its
own values at updates.

The data change: the new instance backs up the data and runs one migration, which hands Roundcube's temporary
files and logs on EFS to its new user `webmail`; the event log shows `UPGRADE step 1.1-1.2 done`.

Webmail may now connect only to IMAP, sending and ManageSieve on the server itself. Roundcube plugins of your
own that connect elsewhere need an exception (INSTALL, Customizing the server); the `password` plugin with the
`sql` driver no longer works by design.

From 1.0, upgrade straight to 1.2; the parameters to change first are under "Upgrading from 1.0" of 1.1 below.

### Security

- The config bucket refuses requests without TLS (a bucket policy); Flashlight and the AWS tools use HTTPS anyway.
- Webmail runs in its own PHP pool as its own user: a hole in Roundcube no longer reaches the admin site's
  configs, among them the password of the database of all mailboxes. The data change: one migration.
- Webmail may connect only to IMAP, sending and ManageSieve on the server itself: a hole in Roundcube can't send
  spam through the server, reach the spam filter's controls or the internet. Exceptions for a plugin of yours go
  to `/mnt/mailserver/etc/nftables/webmail.nft` (INSTALL, Customizing the server).

### Added

- A second SPF record next to Flashlight's (added instead of editing it) is deleted at the next server start,
  with a WARN line in `/mnt/mailserver/log/instance.log` that shows it: with two, every SPF check fails, this
  server's mail included. Applies to every mail domain and to `mail.<main domain>`.
- **Mail storage statistics** on the admin site (`/storage_stats/`, a tile on the start page): who uses the mail
  storage. The storage as AWS bills it (Standard and Infrequent Access) and its growth; each domain and mailbox
  with its size, unread mail and Trash, Junk and Sent, with amber marks for mailboxes that may be forgotten and for full quotas
  (thresholds of your own in `/mnt/mailserver/etc/storage-stats/custom.ini`);
  the deleted mailboxes and the days they have left. A snapshot is taken every night at 04:15 from Dovecot's own
  totals, light on the server; history is kept 13 months per mailbox and 5 years per domain and for the storage.
  Both tables also as CSV.
- An icon for the admin site in the browser tab.
- Trash and spam folders in another language, or of other names: the admin can add them in Dovecot's
  `custom.conf`, so they are emptied after 30 days and teach the spam filter (INSTALL, Customizing the server,
  with a command that lists the folders of all mailboxes).

### Fixed

- Spam deleted from Junk in Outlook (which moves it to its own Deleted Items folder) no longer teaches the spam
  filter that it isn't spam. Moving mail into or out of Outlook's Junk Email folder (or folders named Spam or
  Junk E-mail) now teaches the filter like Junk does.
- A failed first creation of stage 1 no longer ends in ROLLBACK_FAILED with a config bucket that has to be
  emptied and deleted by hand: the rollback empties the bucket, so it is deleted with the rest. A rollback within
  a few minutes after the reverse DNS of the Elastic IP was set no longer fails either (AWS refused to remove a
  record it was still applying): stage 1 now waits until the record is applied, then removes it.
- The rollback of a failed first creation of stage 1 removes only the A records of `admin.` and `mail.` that point
  to the stack's own Elastic IP, which is released right after. It no longer deletes the domain's MX, DKIM and
  DMARC records when stage 1 is stopped by another resource, a timeout or a cancel (1.1 fixed only a failure of
  the DNS step itself), and it no longer leaves A records pointing to the released address after such a failure.

### Changed

- Stage 2's DnsPreset parameter (the name of the stage 1 stack) has no default any more; it was
  `MailServerDnsPreset`. The console now asks for the name, so a stage 1 stack named after the domain
  (`example-com`, as INSTALL recommends) isn't paired with a wrong default, and a name with a dot is refused before
  anything is created. Existing stacks keep their value at updates.
- New servers run On-Demand by default (InstanceLifecycle; it was Spot). Spot, much cheaper but with 5 to 10
  minutes without mail when AWS takes an instance back, is now a choice. Existing stacks keep their setting at
  updates.
- The templates have a description, shown in the CloudFormation console, and the first parameter of each stage
  reminds how to name its stack (`example-com`, `example-com-server`).
- fail2ban's settings file (`/mnt/mailserver/etc/fail2ban/custom.local`) starts with commented examples on a new
  install: addresses that are never banned (an office behind one router, the administrator's own address), milder
  limits, shorter or no repeat bans, and rules against slow password guessing (a few tries per hour from each
  address). INSTALL explains Flashlight's limits and how repeat bans grow. An existing file is not changed.
- fail2ban's rule for the administration site counts only wrong user names and passwords. Requests Apache
  refuses anyway (403, such as opening the server by its IP address) no longer count, so three visits to the
  server's address no longer ban the whole web, webmail included, for an hour.
- The installer files come from a new public bucket, `flashlight-mail-server` in us-west-2 (was
  `mail-server-bundles` in eu-central-1). Stage 1 of 1.2 and later uses it; it only answers HTTPS.
- Turning a domain off in PostfixAdmin (Active) now also stops its mailboxes from logging in and sending, like
  turning off each mailbox; before, it only refused the domain's incoming mail. Mail and settings stay.
- Install logs, upgrade backups and the trash folders of deleted mailboxes are named with a compact date and
  time, `20261125-230930` (was `2026-11-25-23-09-30`, and `2026-11-25-230930` for the trash). Older ones keep
  their names until they are deleted by age.
- Messages can be up to 25 MB, incoming and outgoing (was 20 MB); a single attachment in webmail up to 18 MB.
  The receiving server may have a lower limit of its own.
- Trash and Junk are emptied of messages older than 30 days, counted from when a message got there (before,
  they kept everything until the user emptied them). The period can be changed per folder in Dovecot's
  `custom.conf` (INSTALL, Customizing the server).

## [1.1] - 2026-11-23

Security updates of the web applications, alert emails, web applications updated at upgrades, costs per server in
the billing, and fixes from running the 1.0 servers. The data on EFS need no changes.

| Program | 1.0 | 1.1 |
|---|---|---|
| AlmaLinux (server base image) | 10.2 | **10.3** |
| Roundcube (webmail) | 1.7.6 | **1.7.7** |
| Roundcube skin Larry | 03ccd35 | 03ccd35 |
| PostfixAdmin | 4.0.6 | **4.0.7** |
| phpMyAdmin | 5.2.3 | 5.2.3 |
| Rspamd (spam filter) | 4.3.0 | **4.3.1** |
| oletools (macro check in attachments) | 0.60.2 | 0.60.2 |
| olefy (connects oletools to Rspamd) | 9c01c57 | 9c01c57 |
| amazon-efs-utils (EFS client) | 3.3.5 | **3.4.0** |

### Upgrading from 1.0

Follow [docs/UPGRADING.md](docs/UPGRADING.md). The data need no changes. Most stacks keep all their parameters;
three settings that 1.0 allowed must change, already in step 1 (the maintenance template has the same
parameters):

| Your 1.0 stack | The update stops with | Choose instead |
|---|---|---|
| InstanceType `t3.large` | `Parameter 'InstanceType' must be one of AllowedValues` | `t3.medium` with `t3a.medium`; for 8 GB of memory `m7i.large` with `m6a.large`, or `t3.xlarge` with `t3a.xlarge`, both with DiskVolumeSize 12 or more |
| Swap `DISABLED` with DiskVolumeSize `8` | `Parameter 'DiskVolumeSize' must be one of AllowedValues` | DiskVolumeSize `10` (`12` on types with 8 GB of memory or more) |
| `t3.xlarge`, Swap `DISABLED`, DiskVolumeSize `10` | `Parameter validation failed: ... need a disk (DiskVolumeSize) of at least 12 GiB` | DiskVolumeSize `12` |

The Swap parameter is gone: the console no longer shows it, and a command line update must not pass it
(`Parameters: [Swap] do not exist in the template`). The new AlertEmail parameter is optional and empty by
default.

### Added

- A license: Flashlight is under the PolyForm Shield License 1.0.0 ([LICENSE](LICENSE)), free to use, including
  by companies for their own mail, except for offering a competing product or service. Components from other
  projects keep their own licenses ([THIRD-PARTY.md](THIRD-PARTY.md)). Bug reports and feature requests:
  [CONTRIBUTING.md](CONTRIBUTING.md).
- Alert emails (new optional stage 2 parameter AlertEmail, up to 3 outside addresses): an email when the server
  can't come back after an instance replacement (the install on the new instance failed, is retried or given up,
  or worked again after failures; or the install can't even start), and when AWS can't start any instance for
  15 minutes (no free capacity of the instance types), with a second email once an instance runs again. Each
  address is confirmed once with the link in an email from AWS Notifications; the server reports addresses that
  aren't confirmed in its event log.
- Web applications are updated at upgrades: when a release brings a newer PostfixAdmin or Roundcube (later also
  phpMyAdmin), the server installs it with the application's own upgrade steps, after a backup of its database and
  files, and puts the old version back if anything fails.
- The costs of each server in the billing: every resource of both stacks has the tag `flashlight:installation`
  with the stage 1 stack name, the server image copy too (it counts for the server that copied it). The
  `Name` tag (`<stack name>-Flashlight`) is now also on the instance's disk and network interface, the launch
  template, the log groups, the alert topic and alarm, and on the image copy (its image name, `Flashlight AlmaLinux …`).
  INSTALL: naming the stacks after the main domain (`example-com`, `example-com-server`), turning the tag on in
  the billing and seeing each server's costs in Cost Explorer. At the upgrade from 1.0 the resources get the
  tags; an image copy made by 1.0 stays untagged until the next image.
- A start page in the admin site: `https://admin.<main domain>/` now opens links to PostfixAdmin, phpMyAdmin
  and the spam filter instead of Apache's test page.

### Security

- PostfixAdmin 4.0.7: fixes a cross-site scripting hole in the alias lists (CVE-2026-127178), and a domain admin
  can no longer list the logins of all admins. A server installed with 1.0 gets it at the upgrade.
- Roundcube 1.7.7 (webmail), a security update: fixes ways around the blocking of remote content in messages,
  script injection into mail filters, a fallback to an unencrypted connection to the mail server, a denial of
  service with TNEF attachments and other holes. A server installed with 1.0 gets it at the upgrade (the webmail's
  folder and database are backed up first).
- amazon-efs-utils 3.4.0 (mounts the mail storage): the local end of the encrypted connection to EFS accepts only
  the system's own NFS client, no other program on the server.
- The install log no longer contains the generated passwords and the Spamhaus DQS key, and the console output of
  the instance no longer shows the key. Install logs written by 1.0 still contain them: on the server
  (`/var/log/flashlight-install.log`, and `/mnt/mailserver/log/`) and, for failed installs, in `install-logs/` of
  the config bucket (90 days). Delete them if that matters to you.

### Fixed

- A new server's install failed about one time in four, at creating the PostfixAdmin administrator: its generated
  password sometimes had fewer than the 2 digits PostfixAdmin requires.
- A failed first creation of stage 1 no longer deletes the domain's own DNS records on its rollback. The rollback
  cleaned up every record whose value matched Flashlight's, so an existing MX to `mail.<domain>` and a DKIM key at
  `mail._domainkey` were deleted although stage 1 had never written them.
- With three Availability Zones, the first server no longer starts before the mail storage can be mounted in the
  third zone. Stage 2 waited only for the first two zones, so an instance placed in the third one could fail to
  install while its EFS mount target was still being created.
- A stack update that changes only InstanceType, InstanceType2 or InstanceLifecycle now replaces the server, as
  the documentation says. Before, the Auto Scaling group applied the new type or Spot setting only to the next
  instance it started (after a Spot interruption or the scheduled rebuild).
- After a server start, mail is taken only once the spam filter (and the virus scanner, with Antivirus) answer.
  Before, Postfix could take mail while they were still starting, and with Antivirus the mail of the first
  half-minute or so passed without the virus scan. A crashed virus scanner now restarts by itself.
- After a server start, the spam filter's first DNS lookups no longer fail now and then. With an empty cache,
  the burst of lookups for the mail queued during a replacement raced to fetch the DNSSEC keys, and some of them
  (blocklists, SPF of other domains) failed for the first messages. Unbound now fetches the keys of the root and
  of net, com and org first.
- The database (MariaDB) restarts by itself after it stops on an error, like the mail services. Before, it came
  back only after a crash, and an exit on an error (a short outage of the mail storage, for example) left the
  server without logins until someone started it.
- During a server replacement the old and the new server no longer disturb each other's connection to the mail
  storage. Both introduced themselves to EFS by the same hostname, so EFS took them for one client, and the new
  server could lose its file locks when the old one shut down.
- Around 1000 connected mail programs no longer slow every login down: Dovecot's internal services were limited
  to 1000 connections, and mail programs waiting for new mail (IDLE) ran out of the kernel's notification
  instances after 128.

### Changed

- Rspamd 4.3.1, the exact package that comes with the release: Rspamd's own repository is no longer used, so a
  new Rspamd comes only with a Flashlight release, after testing (its bug-fix releases had changed what the server
  relies on). The settings changed in the Rspamd web interface move to its new format at the upgrade and stay on
  the mail storage.
- What the spam filter learns no longer piles up without end: a learned word that doesn't turn out to mark spam
  or normal mail clearly is deleted after 180 days (words that do are kept), so its memory (256 MB) doesn't fill
  up over the years and push out the sending limit counters. While it is over 85% full, a daily `WARN` line in
  `instance.log` says so.
- The warning about a mailbox that may have been taken over comes for going over the sending limits, as before,
  but for mail refused as spam, a virus or a blocked attachment only from 5 such messages in 6 hours (one is
  usually the user's own mistake). Its subject and text say what happened and link to the spam filter's history.
- The server image is on AlmaLinux 10.3 (it was 10.2), so an install has less to update. Updating stage 1 to a new
  release now also takes the newest server image; before, only the Updater switch did.
- An install that hangs (a download that never finishes, for example) is stopped after 60 minutes and counts as a
  failed install: after an instance replacement it is retried on a new instance, with the alert emails. Before, the
  server stayed down until someone noticed.
- Stage 2 waits up to 30 minutes for the install instead of 20: an install can take 12 minutes on a slower
  instance type or region.
- When a new instance can't even begin the install (the AWS CLI can't be installed or the config bucket can't be
  read), it now waits 30 minutes instead of 5 before it turns itself off and the next instance tries.
- The mail storage (EFS) is named `<stage 2 stack name>-Flashlight` in the EFS console, also after the stack
  is deleted, so it is clear whose file system it is.
- Switching Antivirus off removes the virus signature database (about 110 MB) from the mail storage at the next
  install; switching it on again downloads it again.
- INSTALL: deleting the server step by step, including emptying the config bucket before deleting stage 1, and
  what to do when AWS keeps the Elastic IP locked to the account.
- INSTALL: asking AWS to allow outgoing mail on port 25 step by step, with a ready request text; the limit is
  lifted per region.
- INSTALL: turning on termination protection for both stacks after the install, so they can't be deleted by
  mistake (updates and upgrades are not affected).
- INSTALL: setting up mail programs step by step: where to add the account in the common programs, why every
  domain uses `mail.<main domain>`, what is supported and what isn't, and the usual cause when sending fails.
- INSTALL: choosing the instance type, from load tests: how many webmail users and mail program connections each
  type carries, why mailboxes are not active users, and how the t3 CPU credits work.
- INSTALL: deleting old server images safely, and what to keep in mind with several servers in one region.
- Instance types: c7i (with c6a as its pair) and m7i (with m6a) in large and xlarge, which have the whole CPU at all
  times with no credits; t3.large is gone (no more CPU than t3.medium, at about the price of m6a.large). InstanceType2
  must be the pair of InstanceType: t3a for t3, c6a for c7i, m6a for m7i. A stack on t3.large chooses another type
  at the upgrade (see Upgrading from 1.0).
- The swap file is always made; the Swap parameter is gone and DiskVolumeSize starts at 10 GiB (12 for 8 GB of
  memory and more). A stack with Swap = DISABLED and a smaller disk sets a bigger one at the upgrade (see
  Upgrading from 1.0).
- The database log no longer fills with "Aborted connection" notes (dozens an hour under load): Postfix ends its
  lookup connections without a goodbye, which is harmless. MariaDB logs at level 1 instead of 2; errors and real
  warnings are still logged.
- The network helper nm-cloud-setup is off: the server has one network interface and nothing for it to set up.
  It polled the instance metadata every 5 minutes and logged "code=killed, status=15/TERM" at every boot.
- Valkey and Unbound use IPv4 only (IPv6 is off): no more warnings at every start, and no DNS queries wasted on
  IPv6 servers; ManageSieve (webmail filters) listens only on 127.0.0.1. Services the server doesn't use are off:
  fwupd (firmware updates, of which an EC2 instance has none), the dnf metadata refresh, SSSD and gssproxy;
  tuned applies its profile at boot and exits instead of staying in memory. EC2 Instance Connect's SSH key lookup
  is off: it can't reach the instance metadata (root only) and only logged "failed to get IMDS token" at SSH logins.
- The number of mail program connections grows with the server's memory: about 2350 on 8 GB with the antivirus,
  6350 on 16 GB (1024, Dovecot's default, on 2-4 GB servers).

## [1.0] - 2026-11-14

A rewrite of the installer on current software, with a spam filter, automatic recovery and upgrades between
releases.

| Program | Version |
|---|---|
| AlmaLinux (server base image) | 10.2 |
| Roundcube (webmail) | 1.7.6 |
| Roundcube skin Larry | 03ccd35 |
| PostfixAdmin | 4.0.6 |
| phpMyAdmin | 5.2.3 |
| Rspamd (spam filter) | 4.3.0 |
| oletools (macro check in attachments) | 0.60.2 |
| olefy (connects oletools to Rspamd) | 9c01c57 |
| amazon-efs-utils (EFS client) | 3.3.5 |

### Upgrading from 0.5

There is no automatic upgrade from 0.5. Install 1.0 as a new server and move the mailboxes to it: the PostfixAdmin
and Roundcube databases (PostfixAdmin and Roundcube upgrade their own schema) and the Maildirs. Users keep their
passwords. From 1.0 on, upgrades between releases are automatic ([docs/UPGRADING.md](docs/UPGRADING.md)).

### Added

- **Spam filter** (Rspamd 4.3, stack parameter Antispam, on by default): sender checks (SPF, DKIM, DMARC, ARC),
  blocklists, Bayes learning, spam to the Junk folder, obvious spam refused. Optional Spamhaus DQS with a free key
  (SpamhausDQSKey).
- Learning from users: moving a message into or out of Junk, or the Spam / Not spam buttons in webmail.
- Rspamd web interface on the admin site, with a whitelist of partner domains.
- Office documents with suspicious macros go to Junk (oletools).
- Risky attachments: refused like Gmail does, or stricter (stack parameter AttachmentPolicy).
- Optional virus scanning with ClamAV (stack parameter Antivirus, medium instance types and larger).
- **Outgoing mail guarded against stolen passwords:** users send only as their own addresses, at most 30 messages
  an hour, 300 a day and 20 recipients per message; the admin gets an e-mail about a mailbox that may be
  compromised.
- **Automatic recovery:** a failed install is retried on a new instance; a failed stack update rolls back while
  the running server keeps working; only one instance ever uses the data.
- Scheduled rebuild on current packages (stack parameter RebuildAfterDays, default 30 days).
- **Upgrades between releases:** the data on EFS know their release, a new release upgrades them with a backup
  and restores everything if anything fails.
- The admin's own settings files for every program, kept apart from Flashlight's and never touched by upgrades.
- Event log of the server (`/mnt/mailserver/log/instance.log`); install logs kept on EFS and, for failed
  installs, in the config bucket.
- Reverse DNS of the Elastic IP is set automatically.
- Swap file sized automatically (stack parameter Swap).
- Deleted mailboxes: their mail goes to a 30-day trash.
- Full mailboxes are refused during the SMTP session instead of bouncing later.
- Documentation: README, installation guide, description of the server, upgrading and releasing.

### Changed

- AlmaLinux 10 instead of AlmaLinux 8; Postfix 3.8, Dovecot 2.3, MariaDB 10.11, PHP 8.3, Roundcube 1.7.6,
  PostfixAdmin 4.0.6, phpMyAdmin 5.2.3.
- Let's Encrypt certificates validated through DNS (Route 53): renewals no longer stop the web server. Staging
  certificates for test installs (stack parameter CertificateMode).
- DKIM keys of 2048 bits; SPF `-all` and DMARC `p=reject` written by the server. An SPF record that already allows
  the server's address and an existing DMARC record are left as the admin set them.
- Spot: the instance is replaced through the Auto Scaling group; a weekly price check moves it to a cheaper pool.
- Two interchangeable instance types of the same size (InstanceType, InstanceType2); t3 and t3a.
- fail2ban on nftables, on by default; it also protects webmail and the admin site.
- Stage 1 Lambdas rewritten in Python 3.14 inside the template. Stage 1 copies the server image into the region
  and waits until it can be used, and removes Flashlight's DNS records when the stack is deleted.
- The maintenance template is generated from the stage 2 template.

### Security

- The server's disk is encrypted; EFS is mounted over TLS.
- The instance's rights in AWS narrowed: TXT records of its own zones only, read-only installer files.
- Instance metadata (AWS credentials of the instance) reachable by root only.
- The mail storage outlives the stack (`DeletionPolicy: RetainExceptOnCreate`).
- Login for sending mail only on ports 587 and 465, with TLS 1.2 or newer.

### Removed

- The iptables service, Remi PHP, building packages on the server, the AWS CloudFormation helper scripts.

## [0.5] - 2025-11-07

The original version, on AlmaLinux 8 (tags `v0.5`–`v0.5.2`). Not maintained any more.
