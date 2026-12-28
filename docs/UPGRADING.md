<!-- Copyright 2020-2026 Samson (https://github.com/georgio-sd). SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE) -->
# Upgrading Flashlight

This guide is for the person who runs a Flashlight mail server and wants to move it to a newer Flashlight
release. It applies to servers at Flashlight 1.1 or later. From 1.0, upgrade to 1.4 first (its installer files stay
published), then to the newer release: since 1.5 a new server refuses the data of 1.0, before it takes the running
server's place. Servers installed with 0.5 or older can't be upgraded this way; they are moved by hand.

## What an upgrade changes

A Flashlight release is a set of CloudFormation templates plus the installer files they point to. An upgrade
replaces the server instance with a new one built from the new release. Everything that matters lives on EFS
and stays:

| Kept as it is | Replaced by the new release |
|---|---|
| Mail, mailboxes, aliases, domains | The instance itself: OS, packages, programs |
| MariaDB databases (PostfixAdmin, Roundcube, phpMyAdmin, the calendars: `caldav`, the mail storage statistics: `flashlight`) | Flashlight's own config files (Postfix, Dovecot, Apache, OpenDKIM, Rspamd, fail2ban, the web applications) |
| Certificates, DKIM keys, passwords (`/mnt/mailserver/root`) | The web applications (Roundcube, PostfixAdmin, phpMyAdmin), when the release brings newer versions: updated by their own upgrade steps, after a backup |
| **Your own settings files for every program**, which upgrades never change (`/mnt/mailserver/etc`, listed in [Customizing the server](INSTALL.md#customizing-the-server)) | Flashlight's scripts (`/mnt/mailserver/automation`) and its block in the same crontab (`# Flashlight begin` ... `# Flashlight end`) |
| Your own lines in the crontab (`/mnt/mailserver/etc/crontab`, outside Flashlight's block) | The admin site's start page and its Mail storage statistics page |
| The spam filter's learning, its web interface settings, statistics and the whitelist of partner domains (`/mnt/mailserver/valkey`, `/mnt/mailserver/rspamd`) | |
| The event log, install logs, database dumps and upgrade backups (`/mnt/mailserver/log`, `/mnt/mailserver/backup`) | |
| The mail and calendars of deleted mailboxes, for their 30 days (`/mnt/mailserver/mail/.deleted`) | The calendar's programs (Kolab's plugins for the webmail, the CalDAV and CardDAV server): at every install, they hold no data |

Everything in the left column is what this guide calls **the data**: it lives on EFS and outlives every
instance. The `flashlight=` line of `/mnt/mailserver/versions` records which release the data belong to. Some
upgrades from one release to the next also need a one-off change to the data, for example a new database
column or a file moved to another folder; mail itself is never changed. The new instance makes these changes
itself during the upgrade and then records its own release for the data (see [What happens on the server](#what-happens-on-the-server)).

## Before you start

1. Read the release notes of every release between yours and the new one. You can skip releases: the new
   instance applies all the data changes in between, one after another.
2. Check which release your data are at:

   ```
   sudo cat /mnt/mailserver/versions
   ```

   The `flashlight=` line is the release.

   On a server in service the file must have no `upgrade_pending=` line: with it, the new server would first bring
   back the data from before that earlier upgrade, over all the work done since. If it has one, look in the event log
   (`/mnt/mailserver/log/instance.log`) for a `READY` line of the instance that wrote the `UPGRADE` lines of that
   upgrade:

   - **There is one:** the upgrade was finished and only its mark has stayed. Remove it:
     `sudo sed -i '/^upgrade_pending=/d' /mnt/mailserver/versions`
   - **There is none:** see [If an old upgrade was left open](#if-an-old-upgrade-was-left-open) first.
3. Download the templates of the new release from its page on
   [GitHub](https://github.com/georgio-sd/flashlight/releases): `1-dns-preset.yaml`, `2-deployment.yaml` and
   `x-maintenance.yaml`.
4. Plan for about 30 minutes without mail service, from the start of step 1; an upgrade without trouble takes 12 to
   16. When the new install fails, step 3 has to be run again. If it hangs, that is known after 45 minutes, so about an
   hour in all; if the new instance is gone without a word, after up to 100 minutes, about two hours in all (you can
   [cancel the update](#cancelling-an-update) earlier). Other mail servers keep the messages they couldn't deliver
   and retry for several days, so incoming mail arrives after the upgrade. Webmail and IMAP are unavailable
   during this time.

   (A stage 2 update that only changes settings, without maintenance mode, is much shorter: one and a half to two
   minutes without mail. The new server gets its packages and files while the old one works, so a failure or a hang
   there doesn't stop mail at all. If it fails after it has taken over, the old one is back after up to 40 minutes.)

## Upgrade steps

Run the three stack updates in this order, in the CloudFormation console, choosing **Replace current
template** each time. Wait for each update to finish before starting the next one.

**Step 1. Stage 2 into maintenance mode.** Update the stage 2 stack with `x-maintenance.yaml` of the new
release. Keep the parameters as they are, except those that the section "Upgrading from \<your release>" of
the new release in [CHANGELOG.md](../CHANGELOG.md) asks to change: the maintenance template already has the new
release's parameters. The server instance is shut down; EFS with all the data stays.

**Step 2. Stage 1 update.** Update the stage 1 stack with the new `1-dns-preset.yaml`. Keep the parameters as
they are; the `Updater` switch isn't needed, a new release runs the stack's setup by itself. This copies the new
release's installer files into your config bucket, takes the newest server image and writes the DNS records
again.

**Step 3. Stage 2 back to service.** Update the stage 2 stack with the new `2-deployment.yaml`. Keep the
parameters as they are after step 1; new parameters, if the release adds any, come with sensible defaults. A
new instance is installed from the new release. The update finishes when the server reports that it is ready,
usually after 6 to 10 minutes.

Why maintenance mode first: in step 2 (the stage 1 update) the installer files in the config bucket are
already the new ones. A running instance that got replaced at that moment (a spot interruption, for example)
would be installed from the new files by the old stage 2 template (its install commands and parameters); the
event log then shows `WARN the stage 2 template is of Flashlight ...`. In maintenance mode no instance runs. Also, the stage 1 update takes the newest server image, and CloudFormation
doesn't let it change the image while stage 2 is in service: when a newer image exists, the update is rolled
back.

## Checking the result

Log in to the server and look at the event log:

```
sudo tail /mnt/mailserver/log/instance.log
```

A successful upgrade shows lines like these:

```
BOOT     new Spot instance, installing
UPGRADE  data 1.4 -> 1.5, backup in backup/upgrade-1.4-1.5-20270301-021044
UPGRADE  data now at 1.5
REBOOT   rebooting
READY    installed and rebooted, services up
```

The `UPGRADE data` lines are about [the data](#what-an-upgrade-changes): the release they belong to, each
release's change to them (`step`), and the release they are at now. A release that doesn't change the data has
no `step` line. `/mnt/mailserver/versions` now shows the new release. Then send a test message, log in to
webmail and open the calendar.

## What happens on the server

The new instance mounts EFS and compares the release of the data with its own release:

- **Same release:** a normal install. Only the configs and the instance are new.
- **Older data:** it starts MariaDB and backs up everything an upgrade may touch: the databases and the `etc`,
  `www`, `root`, `automation` and `rspamd` folders on EFS (not the temporary files and logs of the web
  applications). Mail itself is never changed by an upgrade and is not in this backup. The instance records its own
  release for the data at once, so that no older release touches them from now on, and runs the data changes of the
  releases in between, one release after another (a `step` line each; most releases have none). If any of them fails, it restores the
  whole backup, writes a `FAILED` line to the event log and stops. The backup stays in
  `/mnt/mailserver/backup/upgrade-<from>-<to>-<date>` for 90 days.
- **Newer data** (an older release installed over data of a newer one), or data of 1.0: it stops before changing
  anything and writes a `FAILED` line. So it does with an unfinished upgrade that it can't undo (see
  [below](#if-an-old-upgrade-was-left-open)).

The upgrade is finished only when the new instance is ready (`READY`). If the install fails at any later step,
or the services don't come up after its reboot, the instance restores the same backup before it reports the
failure, and the event log shows:

```
UPGRADE  the install failed: the data go back to Flashlight 1.4 from backup/upgrade-1.4-1.5-20270301-021044
UPGRADE  data back at Flashlight 1.4, as before the upgrade, in 290 s (this install's state kept in backup/upgrade-1.4-1.5-20270301-021044/failed)
FAILED   base.sh exit 1 at command '...'; install log: ...
```

In the rare case that the server is ready, but the end of the upgrade can't be recorded on the EFS, the event log shows
`FAILED the upgrade of the data ... couldn't be closed`, and with AlertEmail you get an email. The server works, but
close the upgrade by hand on it, before it is replaced the next time (also by a Spot interruption or the scheduled
rebuild): `sudo /usr/local/sbin/upgrade-data commit`. The next install would otherwise take the upgrade for an
unfinished one and bring back the data from before it. The nightly backup tries to close it too.

Bringing the data back takes 4 to 7 minutes on a small server, longer with large databases.

A failed upgrade leaves your data exactly as before it, at the previous release. Mail that arrived in the
minutes the new instance ran stays, since mail isn't in the backup, and so does what the spam filter learned.

A `WARN database ... couldn't be saved` line means that the copy of this database as the failed install left it
couldn't be made. The data are brought back all the same. If the line says that the database isn't in the backup, it
was made after the upgrade started and stays on the server: repair it or drop it before the next upgrade, which
otherwise may stop because it can't back it up.

Then it compares the web applications on EFS (PostfixAdmin, phpMyAdmin, Roundcube) with the release's versions.
An older one is updated: its database and folder go to `/mnt/mailserver/backup/upgrade-<application>-<date>`
(kept 90 days; the folder is packed into `old.tar.gz` once the update worked), the new version is installed with the
application's own upgrade steps, and the event log shows `UPGRADE postfixadmin ... now at ...`. If that fails, the old
version and its database are put back, a `FAILED` line is written and the install stops. Your settings files for the
applications are not touched.

If the `FAILED` line says that the old version `couldn't be put back whole`, look for `data back at Flashlight ...` after
it: during an upgrade the failed install then brings back everything from the upgrade backup, the application too.
Without that line, put back by hand what the message names, from the application's backup folder: the folder `old/`
to its place (`/mnt/mailserver/www/webmail` for Roundcube, `/mnt/mailserver/www/admin/padmin` for PostfixAdmin), the
database with `gunzip -c db-<database>.sql.gz | mariadb` as root.

## If the upgrade fails

**A parameter value is no longer allowed.** CloudFormation refuses the update at once with
`Parameter '...' must be one of AllowedValues`, or starts it and rolls it back within a minute with
`Parameter validation failed: assertion error: ...`, which says what to choose. Nothing changed: choose the value
(see "Upgrading from \<your release>" in the CHANGELOG) and run the same step again.

When the new instance fails to install, step 3 fails, usually after 10 to 25 minutes, and CloudFormation rolls the
stage 2 stack back to maintenance mode. The server stays down until you act. To find the cause:

- `/mnt/mailserver/log/instance.log` shows how far it got.
- The folder of the upgrade backup (see [What's in backup/](#whats-in-backup)) has the story of the attempt in
  `HISTORY`, the install log of the failed instance in `install.log`, and what the install left in `failed/`.
- The install log is also kept in your config bucket, in `install-logs/`, for 90 days.

Then either:

- **Fix the cause and run step 3 again.** This is the usual way: the failed install has brought the data back,
  so the next attempt starts from the old data again.
- **Go back to your previous release.** Update stage 1 with the previous release's `1-dns-preset.yaml` (this
  puts the previous installer files back into the config bucket), then stage 2 with the previous
  `2-deployment.yaml`.

Only if the data couldn't be brought back do they still belong to the new release, and the previous release
refuses to touch them: the event log shows `FAILED the data couldn't be brought back`, or no `data back at`
line at all (the instance was gone before it could, for example because the update was cancelled), and
`/mnt/mailserver/versions` still has `flashlight=` of the new release and an `upgrade_pending=` line with the
backup. Then run step 3 again, after fixing the cause if you know it. The new install finds the unfinished
upgrade, brings the data back from its backup first (`UPGRADE an unfinished upgrade to X.Y ...: the data go back
to its backup first`), and then upgrades them afresh.

If that fails too, restore the backup by hand. As root:

    /usr/local/sbin/upgrade-data rollback

It works only on an instance that

- was installed from **the release the upgrade goes to** (the second number in the name of the backup). On another
  release it says so and changes nothing;
- **has the EFS:** `ls /mnt/mailserver/flag-ec2id-*` shows this instance's own ID. Otherwise the event log says
  `instance i-... has the EFS, not this one`, or `this instance never took the EFS over` (its install failed before
  that);
- **has its databases on the EFS:** `readlink /var/lib/mysql` shows `/mnt/mailserver/mysql`. An install that failed
  early hasn't linked them yet (`/var/lib/mysql isn't on the EFS`): a restore would put them on the instance's own
  disk.

Usually that is a replacement that gave up after three attempts: it stays up for diagnosis. On an instance it
doesn't work on, `rollback` changes nothing and the upgrade stays open. Then run step 3 again (if the stack is in
service already, terminate the instance instead: the Auto Scaling group starts a new one). The new install takes the
EFS over and brings the data back first.

`rollback` does what a failed install does. It stops the services that write to EFS and puts back the databases,
MariaDB's users, the `etc`, `www`, `root`, `automation` and `rspamd` folders and `versions` from the backup named in
`upgrade_pending=`. Then it writes `data back at Flashlight <old release>` to the event log. An instance of the
previous release that waits for the data then resumes by itself (`RESUME`); otherwise go back to your previous
release, or run step 3 again.

### Cancelling an update

A new instance that is gone or hangs without a word is given up after 100 minutes. You can end the update earlier in the
CloudFormation console (the stage 2 stack, Stack actions, Cancel update stack). CloudFormation then deletes the new
instance at once, and the data are **not** brought back. What that means depends on how far it got:

- **It hadn't taken the EFS over yet** (the event log has no `BOOT` line from it; that line comes only when all its
  packages are installed, after 4 to 8 minutes): nothing has changed, cancelling is safe. A server that was in service
  goes on as before.
- **It had taken the EFS over:** the upgrade of the data may be left open. Run step 3 again: the new install brings the
  data back first and upgrades them afresh.

Without maintenance mode (a stage 2 update to a newer release while the server is in service), the previous server may
not come back by itself after that: the data belong to the new release already, and it can't use them. The event log
then has a `STOP` line that ends with `services stay stopped`, and a previous server of 1.5 or later also sends an email
(AlertEmail). Run the stage 2 update again too. After an update that only changes settings, without a new release, the
previous server comes back by itself (`RESUME`).

Don't cancel an update that only takes long: a failed install reports itself, after it has brought the data back.

### If the previous server didn't stop

```
FAILED   base.sh stopped: the previous server (i-0123456789abcdef0) still runs, and didn't say within 3 minutes that it has stopped its services: the databases weren't touched, and it still has the server's address. ...
```

This can happen in an update without maintenance mode. The new server had asked the previous one to stop and got no
answer. Two servers on the same databases would destroy them, so the new one gave up. Nothing was changed, and the public
address is still with the previous server. Another try ends the same way as long as that one runs and doesn't stop.

If mail works, the previous server only didn't hear the question: its `double-inst-prot` service doesn't run. Log in to it,
the instance named in the message, and run `sudo systemctl start double-inst-prot`. Mail stops for about a minute and a
half, until the event log shows `RESUME`. Then run the update again.

If mail doesn't work, first wait a few minutes. If the previous server had no connection to the mail storage, it comes back
by itself once it has one again: the event log gets its `STOP` and `RESUME` lines, and mail works. Then run the update again.

If it doesn't come back, take one of the two ways (a previous server of 1.5 or earlier needs them after a break of more than
about 10 minutes):

- **Let it take over again.** Log in to the previous server, the instance named in the message, and run:

  ```
  sudo pkill -9 mariadbd
  sudo systemctl start double-inst-prot
  ```

  The first command ends a MariaDB that hangs (on a server of 1.5 or earlier `systemctl stop` can't). It starts again by
  itself and has all of its data; for one that doesn't hang the command is harmless. After about a minute and a half the
  event log shows `RESUME`, and mail works. Then run the update again. If the commands don't help, take the second way.
- **Terminate it** in the EC2 console. Its Auto Scaling group starts a new one, which installs itself with your data in
  6 to 10 minutes. Then run the update again.

If the message says that the previous server is `still shutting down after 10 minutes`, wait until the EC2 console shows it
as terminated. Terminating it once more can help.

### If an old upgrade was left open

```
FAILED   an upgrade to Flashlight 1.4 was left open (backup/upgrade-1.1-1.4-20270301-021044), but the data are at 1.1: an older server may have worked on them since, so nothing was changed. What to do: ...
```

A failed upgrade was never undone, and the data were used by the older release afterwards. That could happen with an
installer up to 1.4. Bringing the old backup back now would lose everything done since: new mailboxes, passwords,
calendar events. So the install stops and leaves the choice to you. As root, on an instance that has the EFS (see
[below](#if-the-upgrade-backup-isnt-whole) how to get one):

- **Keep the data as they are now**, if the server has worked since that upgrade. Remove the mark of the open upgrade:
  `sed -i '/^upgrade_pending=/d' /mnt/mailserver/versions`
- **Go back to the backup**, if nobody has used the server since. Set the release named in the message:
  `sed -i 's/^flashlight=.*/flashlight=1.4/' /mnt/mailserver/versions`

Then run step 3 again. The new install makes a new backup of the data (after bringing the old one back, in the second
case) and upgrades them.

An unfinished upgrade from 1.0 is a case of its own. The data would go back to 1.0 first, and since 1.5 a release can't
upgrade those:

```
FAILED   the upgrade from Flashlight 1.0 to 1.4 isn't finished (backup/upgrade-1.0-1.4-20270301-021044), and this release can't upgrade the data of 1.0 any more: finish it with 1.4 first (both stacks, with the templates of 1.4), then update to 1.5. Nothing changed. What to do: ...
```

First look in the event log for a `READY` line of the instance that wrote the `UPGRADE` lines of that upgrade.

- **There is one:** the upgrade was finished, only its mark stayed, and the server has worked on the data since. Remove
  the mark as above and run step 3 again. Don't go back to 1.4: that would bring back the data of 1.0.
- **There is none:** 1.4 has to finish the upgrade. Step 3 alone isn't enough for that: step 2 has put the installer of
  the newer release into the config bucket, and the template of 1.4 would run it and stop at the same message. Repeat
  steps 2 and 3 with the templates of 1.4. If a server is in service, repeat all three steps with them, beginning with
  maintenance mode. The install of 1.4 brings the data back to 1.0 and upgrades them afresh. After its `READY`, do the
  usual upgrade to the newer release, all three steps.

### If the upgrade backup isn't whole

Before anything is moved or dropped, the backup is checked. If a file of it is missing or damaged, the event log
says which one, and nothing is restored or changed:

```
FAILED   backup/upgrade-1.4-1.5-20270301-021044 isn't whole (missing or damaged: db-caldav.sql.gz), so nothing was restored or changed. What to do: ...
```

The upgrade stays open, so every next install stops at the same place until you complete the backup or give it up.
Do either on an instance that has the EFS: the server in service, if there is one, or a replacement that gave up after
three attempts and stays up. Or start a temporary instance of your own in one of the server's subnets, with the
server's security group, and mount the EFS on it at `/mnt/mailserver`. Work as root.

**Complete the backup.** In order:

- **From a copy of the EFS**, if you have one (MailStorageBackupPolicy, or an on-demand AWS Backup job) made after the
  upgrade started. Restore the folder `/backup/upgrade-<from>-<to>-<date>` from it in the AWS Backup console to the same
  file system. AWS puts it into a new folder `aws-backup-restore_<date>` on the EFS; copy the missing files from there
  into the upgrade backup. `files.tar.gz` and `versions` can come only from such a copy.
- **From the nightly dumps**, for a missing or damaged `db-<database>.sql.gz` or `users.sql.gz`. Take the newest night
  before the upgrade: what changed between that night and the upgrade (new mailboxes, passwords, calendar events) is
  lost for this database. The nightly dumps don't name their database, so it is added:

  ```
  cd /mnt/mailserver/backup/upgrade-1.4-1.5-20270301-021044
  db=caldav night=2027-02-28
  { echo "CREATE DATABASE \`$db\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci; USE \`$db\`;"
    gunzip -c ../$db.$night.sql.gz; } | gzip > db-$db.sql.gz

  cp ../users.$night.sql.gz users.sql.gz        # only if users.sql.gz is the missing one
  ```

Then run step 3 again: the new install finds the backup whole, brings the data back and upgrades them afresh.

**Give the backup up.** Only if it can't be completed. Make a copy of the whole EFS first (an on-demand job in AWS
Backup). Then remove the mark of the open upgrade and run step 3 again:

```
sed -i '/^upgrade_pending=/d' /mnt/mailserver/versions
```

What that means:

- The data stay as the failed attempt left them, and there is no way back to the previous release any more: it
  refuses them, as they belong to the new one.
- The next install makes no new backup (if it fails too, nothing is brought back) and doesn't repeat the data changes of the release: if the event log shows no
  `step ... done` line for one of them, that change may be only half done.
- A web application whose update was cut off may be incomplete. Its folder and database from before that update are
  in `backup/upgrade-<application>-<date>/`.

## What's in backup/

`/mnt/mailserver/backup` (root only) holds the nightly database dumps and the upgrade backups:

| Folder or file | What it is | Kept |
|---|---|---|
| `<database>.<date>.sql.gz`, `users.<date>.sql.gz` | Nightly dumps of the databases and of MariaDB's users | 28 days |
| `upgrade-<from>-<to>-<date>/` | Backup made before a data upgrade from release `<from>` to `<to>` | 90 days |
| `upgrade-<application>-<date>/` | Backup made before an update of a web application (`roundcube`, `postfixadmin`) | 90 days |

The nightly `db-backup` deletes what is older, only after a night when every dump worked; for an upgrade backup it
writes a `BACKUP ... older than 90 days, deleted` line to the event log. The 90 days count from the last change in the
folder (when `failed/` was packed, for example). The backup of an upgrade that is still open (`upgrade_pending=` in
`versions`) is never deleted.

Every upgrade backup folder has a `HISTORY` file, one line per event: what the backup holds, how the upgrade
ended (finished, or failed and rolled back), and what was packed later. Read it first. The other files:

| File | What it is |
|---|---|
| `files.tar.gz`, `db-*.sql.gz`, `users.sql.gz`, `versions` | The data before the upgrade: the `etc`, `www`, `root`, `automation` and (from 1.5) `rspamd` folders, the databases, MariaDB's users and the release of the data |
| `databases` | The list of the databases in the backup, to notice a missing one (from 1.5) |
| `owners` | The owners of the spam filter's and antivirus's folders (`valkey/`, `rspamd/`, `clamav/`) before the upgrade, given back if it fails |
| `db-<database>.sql.gz`, `old.tar.gz` | The web application before its update: its database and its folder |
| `upgrade-<from>-<to>.sh` | The data change of a release, kept where it ran |
| `install.log` | The install log of an attempt that failed |
| `failed/` | What a failed attempt left (its folders and, from 1.5, dumps of its databases), for finding the cause. If the backup had to be restored again, what was there before the second restore is in `failed/attempt-2/`, and so on |
| `failed.tar.gz` | The same, packed: once a later upgrade to that release (or a newer one) worked, the nightly `db-backup` packs it, as the cause no longer needs looking into. Going back to the previous release packs nothing |

Backups made by releases before 1.3 have no `HISTORY`, and their dumps are not compressed (`.sql`).

## Things to avoid

- **Updating stage 2 straight to the new release without maintenance mode** (see why in
  [Upgrade steps](#upgrade-steps)). If such an update fails, the new instance brings the data back and the stack
  rolls back to the old instance, which resumes service by itself (a `RESUME` line). Only if the data couldn't
  be brought back (see [If the upgrade fails](#if-the-upgrade-fails)) does the old instance keep its services
  stopped, as it can't run data of a newer release: it writes a `STOP ... the data belong to Flashlight ... now` line to
  the event log (up to 1.4: `STOP ... upgraded the data`) and waits until you run the update to the new release
  again, or restore the upgrade backup by hand (it then resumes by itself within a minute). With AlertEmail you also
  get an email (from 1.5).

  After such a failure, put stage 1 back to your previous release at once (update it with the previous
  release's `1-dns-preset.yaml`), even though mail works again. Stage 1 still holds the new release's installer
  files, and the next replacement of the instance (a Spot interruption, a scheduled rebuild) would install them
  with the old stage 2 template: the event log shows `WARN the stage 2 template is of Flashlight ...`, and the
  install will likely fail the same way. Each failed attempt brings the data back, but the old instance is gone by
  then, so mail stays down after 3 failed attempts until you act. Then fix the cause and upgrade again, the usual
  way.
- **Editing Flashlight's own config files.** Use your own settings files instead (see
  [Customizing the server](INSTALL.md#customizing-the-server)).
- **Deleting `/mnt/mailserver/versions` or `/mnt/mailserver/root/secrets`.** The first tells the installer
  which release your data belong to; the second holds the generated passwords and keys that Flashlight's
  configs are rebuilt from.
