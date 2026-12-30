<!-- Copyright 2020-2026 Samson (https://github.com/georgio-sd). SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE) -->
# Releasing Flashlight

This guide is for Flashlight developers. It describes how a release is put together and published, and the
rules a change must follow so that existing servers can upgrade to it. The user's side of an upgrade is in
[UPGRADING.md](UPGRADING.md).

## What a release is

A release `X.Y` consists of:

- the templates `1-dns-preset.yaml`, `2-deployment.yaml` and `x-maintenance.yaml` from the repository, attached
  to the release's page on GitHub, where users download them;
- the installer files, published in the public bucket `flashlight-mail-server` (us-west-2) under `vX.Y/`: those
  of `s3bucket/` with the same folder layout (`system/base.sh`, `postfix/main.cf`...), and the binary packages
  in `packages/` (the EFS client, Rspamd, the web applications), which are kept only in the bucket, not in the
  repository: a new release folder starts as a copy of the previous one (Starting a version, step 4);
- the tag `vX.Y` on `main`, its GitHub release with the release notes, and its section in `CHANGELOG.md`.

Stage 1 copies the files listed in its `Files` property from `BaseUrl` into the stack's config bucket. A listed file that
isn't there fails the stage 1 update, so a new file goes into `vX.Y/` before anyone uses the template that lists it.
A file that `base.sh` uses is also in its own list (`need`, by the stack's parameters): it downloads all of them at once
and stops if one isn't there.
Files that are no longer listed stay in a config bucket. The config bucket is flat: each file is stored by its name only,
so file names must be unique across all folders.
Instances read their files from the config bucket only, never from the public bucket.

A published release folder is never changed. Users' stacks point to it, and stage 1 copies it again on later
updates (a changed domain list, the `Updater` switch). A fix is a new release.

### The server image

The instances start from a Flashlight image (AMI) owned by account 112904279782 in us-west-2, with the description
`Mailserver:img_b`. It is not part of a release folder: stage 1 of every release takes the newest image with that
description and copies it into the user's region. It does so when stage 1 is created, updated to a new release, or
updated with the `Updater` switch; CloudFormation doesn't run it on an update that changes nothing it is given.
A new image therefore reaches the users of all releases at their next upgrade or `Updater` switch, so it must work
with all of them. The instance updates its operating system on every new instance anyway, but an image on the
current AlmaLinux minor release (10.3 after 10.2) has less to update and installs faster: a release brings a new
image when AlmaLinux has a newer minor release (checklist, step 10).

Other accounts can copy the image only if both the image and the snapshot of its disk are public. A public image
alone isn't enough: the copy fails with "You do not have permission to access the storage of this ami", and so
does stage 1 in the user's account. The snapshot must not be encrypted (an encrypted snapshot can't be public).

## Rules for changes

### Files Flashlight owns

Config files, scripts and crontab jobs that Flashlight writes are rebuilt on every new instance from the release.
A release can change them freely; no migration is needed. Each config still ends by including the admin's own
settings file (see the table in INSTALL.md, Customizing the server). Keep that include, and keep the
"DON'T EDIT" header that points the admin to it.

The admin's settings files are created once by `custom_file` in `base.sh` and never changed. A release must not
change or delete them. If a release has to change how a setting is applied, it does so in our files, so the
admin's value still wins.

Spam learning rules (`imapsieve_mailboxN` in `base.sh`): 1 to 8 are in use, 9 to 20 hold the place for new ones
(Dovecot reads the rules in order and stops at the first missing number), the admin's start at 21. A new rule
takes the first placeholder; existing numbers never change.

### Data on EFS

Data is what lives on EFS and isn't rewritten on every new instance: the databases (`mysql/`, among them
`flashlight`), the admin's settings files and the certificates and keys (`etc/`, `root/`), the spam filter's
learning (`valkey/`, `rspamd/`), mail and the mail queue (`mail/`, `spool/`). A release that needs a one-off
change to the data ships a migration (below). Before any upgrade, with or without a migration, the databases and
the `etc`, `www`, `root`, `automation` and `rspamd` folders are backed up, and restored if the install fails before
READY. `rspamd/` is among them because a new Rspamd has changed its files before (4.3.1 renamed its settings file,
which an older one then didn't find). `valkey/` isn't backed up: it holds only learning, and losing it costs relearning, not mail.

Mail (`/mnt/mailserver/mail`) and the mail queue are never changed by a migration: they are not in the
upgrade backup.

EFS keeps file owners as numbers, so a user that owns files there has a fixed ID, made by `base.sh` on every
new instance before any package is installed, whatever the stack's parameters: `vmail` 5000, `webmail` 5001,
`dav` 5002, `opendkim` 5003, `valkey` 5004, `_rspamd` 5005, `clamupdate` 5006 (what each owns:
[ARCHITECTURE](ARCHITECTURE.md#data-on-efs)). Packages and the image hand out system IDs one after another from 999
down, so their numbers move whenever a package or the image adds a user, or the install order changes (the
1.4 install gave the OpenDKIM, Valkey, Rspamd and ClamAV users other numbers than 1.3); 5000 and up is never
handed out. **A new user that owns anything on EFS takes the next
number in `base.sh`, made as its package defines it, and keeps it for good**; a number stays taken even if its
program is no longer installed. Users that own nothing on EFS keep the package's number: each instance is
installed from scratch. Up to 1.3 the package users had the packages' numbers; the upgrade backup records the
owners of `valkey/`, `rspamd/` and `clamav/` (`owners`), and a rollback gives them back, so a 1.3 instance can
resume after a failed upgrade to 1.4 or later.

### Time limits of the install

The `CreationPolicy` of the group in `2-deployment.yaml` and `STACK_TIMEOUT` in its UserData are the same number: change
them together. A new step that may hang gets its own limit, and all limits must fit into it (the table in
[ARCHITECTURE](ARCHITECTURE.md#when-an-install-fails)).

### Secrets

`/mnt/mailserver/root/secrets` holds the generated values our configs need (database passwords, keys). `base.sh`
reads them with `secrets get`, which fails if a key is missing, and that stops the install. A release that adds a
new secret must therefore:

1. generate it for new installs in `base.sh` (`secrets set`, in the first-install part);
2. generate it for existing installs in its migration;
3. name the key in the comment `Keys:` at the top of `system/secrets`.

A secret that can simply be made when it is missing, like the Rspamd web interface's password, needs none of
this: `base.sh` reads it with `secrets get ... 2> /dev/null` and makes and stores it on any new instance that
doesn't find it, on the first install and on existing data alike.

### Packages

Web application packages are pinned: the tarball is in `packages/` of the release folder in the public bucket,
named in the `Files` list and in `base.sh` (`pfa_tar`, `pma_tar`, `rc_tar`, `larry_tar`). The installed package
of each application is recorded in `/mnt/mailserver/versions` (`roundcube=`, `larry=`, `postfixadmin=`,
`phpmyadmin=`).

The calendar's two packages (`cal_tar`, `dav_tar` in `base.sh`, built as in
[build/calendar.md](../build/calendar.md)) are different: they hold no user data, so every instance makes the files on
EFS the same as theirs (`same_files` in `base.sh`), and the schemas of their tables are brought up to date at every
install. They need no recipe and no record in `versions`; the upgrade backup has their files and databases anyway
(`www/` and every database).

An application is installed on the first install. On existing data, every new instance runs
`upgrade-data app NAME PACKAGE` for each application. When the recorded package isn't the release's one, it:
1. dumps the application's database (`db-<database>.sql.gz`) and moves its folder into
   `backup/upgrade-NAME-<date>/`;
2. runs the application's recipe `update_NAME` in `upgrade-data`: the new package goes into an empty folder,
   followed by the application's own upgrade steps (database schema, for example);
3. records the new package and packs the old folder into `old.tar.gz` (left unpacked, with a `WARN`, if packing
   fails). If the recipe fails, it puts the old folder and database back, writes `FAILED` and stops the install.

It never installs an older package than the recorded one (`WARN`, kept). An application without a recipe stops
the install with `FAILED ... no update recipe` as soon as its package changes. The recipes exist for:
PostfixAdmin, Roundcube.

To bump an application:
1. Read its release notes and upgrade notes. Compare its default config with the old one: a new setting that
   Flashlight must set goes into our config in `s3bucket/`.
2. Check the download against the checksum of the project (GitHub shows a `sha256:` digest for release files).
3. Upload the tarball to `packages/` in the public bucket, and change its name in the `Files` list and in `base.sh`.
4. Without a recipe yet, write `update_NAME` with `app_dir` and `app_db` in `upgrade-data`, from the
   application's upgrade notes. A one-off step that isn't part of every update goes into a migration instead.
5. On the stand: replace the instance on data with the old package (an `UPGRADE NAME ... now at ...` line, the
   application works), replace it once more (nothing to do), and make the recipe fail once (the old package is
   restored).

Old package files stay in the public bucket folder of the release that used them.

### OS packages

OS packages come from AlmaLinux and EPEL at install time, always the newest ones for the OS release; EPEL is
pinned to the OS minor branch. What doesn't simply follow them is checked at every release (checklist, steps 7
to 10): the pinned Rspamd and EFS client packages, Valkey (AlmaLinux moves it to a newer version now and then)
and the server image. oletools comes from PyPI with pinned hashes (`olefy-requirements.txt`).

## Migrations

A migration is a script `upgrade-<from>-<to>.sh` that brings the data of release `<from>` to release `<to>`,
where `<from>` is the previous release. It is needed only when the data must change; for most releases there is
none.

`upgrade-data run` executes migrations on the new instance:

- after EFS is mounted and MariaDB is running, before any other service is configured;
- with `bash -e`, so the first failing command fails the migration;
- after a backup of all databases and of the `etc`, `www`, `root`, `automation` and `rspamd` folders;
- one after another, from the data's release to the installer's release, so a user can skip releases. A release
  step without a migration does nothing.

The release recorded for the data (`flashlight=` in `versions`) is raised to the installer's release before the first
migration, in one write with `upgrade_pending=`: while a migration runs, and if restoring after a failed one fails
too, an older instance or installer must not take the data for its own. So a migration doesn't find its `<from>`
in `versions`. Only restoring the backup lowers the release again. If `versions` can't be written, the install stops
before the first migration.

If a migration fails, everything is restored from the backup and the install stops. The upgrade stays open
(`upgrade_pending=` in `versions`) until the install is READY (`upgrade-data commit` in `install-finish`): if the
install fails at any later step, `install-finish` restores the same backup before it signals FAILURE
(`upgrade-data rollback`), so the data of a failed upgrade are always back at `<from>`. A migration therefore
doesn't need its own rollback, but it must not change anything outside the backup (mail, the queue, other
AWS resources).

A migration runs once per release step and can rely on the data being exactly at `<from>`. It has
`BUCKET_CONFIG` and the other stack variables from UserData, and the helpers in `/usr/local/sbin` (`secrets`,
`instance-log`, `upgrade-data`).

Migrations live in `s3bucket/migrations/` and go into the stage 1 `Files` list. A migration stays in the list as long as its
`<from>` is in `releases` of `system/upgrade-data`: a server several releases behind needs every step in between. When old
releases are dropped (`releases`, `bridge`), their migrations go too: the script, its step in `migrations` and its line in
`Files`.

To add a migration: put `upgrade-<from>-<to>.sh` into `s3bucket/migrations/`, name the step `<from>-<to>` in
`migrations` in `system/upgrade-data` (a step that isn't listed runs no script), and add the file to the stage 1
`Files` list.

A migration runs before the steps that every new instance does where something is missing (the database of the
storage statistics from `storage-stats.sql`, for example). It may only rely on what the data of `<from>` have; a
change to the `flashlight` database goes into `storage-stats.sql` itself, which keeps its schema version in the
`meta` table.

The backup is `backup/upgrade-<from>-<to>-<date>/` (compressed dumps `db-*.sql.gz` and `users.sql.gz`, `files.tar.gz`,
`versions`, and `databases`, the list of the dumps), kept 90 days. A restore first checks that all of it is there and
readable (`whole` in `upgrade-data`), and changes nothing if not: whatever a release adds to the backup is added to that
check too, for the backups that have it. The folders with temporary files and logs go into the backup empty
(`--exclude='.../*'` in `backup`), since a restored server needs them; a new one is excluded the same way and added to
the list in `restore`. After a failure the failed state is kept in its `failed/` folder (the folders and a dump of each
database; of a repeated restore in `failed/attempt-2/` and so on) and the install log in `install.log`. Its `HISTORY`
file gets a line for each event (`note` in `upgrade-data`): a new event that changes a backup writes one too. When an
upgrade to a release finishes (`commit`), the failed attempts at it or an older release are closed, and the nightly
`db-backup` packs their `failed/` into `failed.tar.gz` (`pack-closed`); a successful application update closes its
earlier failed updates the same way. The event log shows each step (`UPGRADE`) or the failure (`FAILED`). What the
folders hold, for the admin: UPGRADING.md, "What's in backup/". How to test a migration: checklist, step 12.

## Starting a version

Released versions are on `main`; the next version is worked on in the `develop` branch. As soon as work on `X.Y`
starts, the code names `X.Y` everywhere, so a stand installed from `develop` is an `X.Y` server:

1. In `s3bucket/system/upgrade-data`, set `this_release=X.Y` and append `X.Y` to `releases` (oldest first, from the
   oldest one whose data can still be upgraded; older data are refused, with the advice to go through `bridge`). The
   flag file on EFS and the `versions` file take the number from there.
2. In `1-dns-preset.yaml`, point `BaseUrl` under `Mappings` to `.../vX.Y` (the one place it is set; DnsPreset
   gets it too, so an upgrade also takes the newest server image). In `2-deployment.yaml`, set
   `FLASHLIGHT_TEMPLATE=X.Y` in UserData: it makes a stage 2 update to `X.Y` replace the instance even when nothing
   else in UserData changed, and `base.sh` warns when it differs from `this_release`.
3. In `CHANGELOG.md`, open an `[Unreleased]` section for the changes of `X.Y`, with the version table under its
   first paragraph: the previous release's column and an `X.Y` column, same rows in the same order (AlmaLinux,
   Roundcube, Larry, PostfixAdmin, phpMyAdmin, Rspamd, oletools, olefy, amazon-efs-utils, the Kolab calendar plugins,
   SabreDAV, libphonenumber).
4. Create the bucket folder `vX.Y/` as a copy of the previous release's folder, packages included
   (`aws s3 cp --recursive s3://flashlight-mail-server/v<previous>/ s3://flashlight-mail-server/vX.Y/`), then
   upload `s3bucket/` over it. The public bucket's policy already makes every `v*/` folder readable. Until the
   release the folder holds the work in progress and is updated from `develop`; test stands install from it.

A stand installed from `develop` marks its data as `X.Y` at its next install. If a migration to `X.Y` is added
later, the stand's data won't run it. To test it there, set the data back with
`upgrade-data set flashlight <previous>` and replace the instance, or use a stand installed from the previous
release (checklist, step 12).

## Release checklist

The release fixes what was done on `develop` and builds the bridge from the previous release.

1. **Version.** `this_release`, the last entry of `releases`, `BaseUrl` and `FLASHLIGHT_TEMPLATE` name `X.Y` (set
   when the work started, see above).
2. **Migration**, if the data change: write `s3bucket/migrations/upgrade-<previous>-X.Y.sh` and add the step
   `<previous>-X.Y` to `migrations` in `upgrade-data`. A step that isn't listed there runs no script.
   A new MariaDB release series (the first two numbers, e.g. 10.11 to 11.4, usually with a new AlmaLinux) changes
   the format of the data on EFS: the migration then runs `mariadb-upgrade`, tested on a stand with a copy of the
   previous release's data. Updates within a series (10.11.18 to 10.11.19), which every rebuild may bring, need
   nothing: the package's own start check (`mariadb-check-upgrade`) compares only the series.
3. **Files list.** Every file in `s3bucket/` that instances use is in the stage 1 `Files` list, including new
   files and all migrations. A missing file is simply absent from the config bucket and fails the install.
4. **Maintenance template.** If `2-deployment.yaml` changed, regenerate it:

   ```
   python build/make-maintenance.py 2-deployment.yaml x-maintenance.yaml
   ```

5. **Attachment lists.** Compare `s3bucket/rspamd/attachments-gmail.map` with Google's list of blocked file types
   (https://support.google.com/mail/answer/6590) and `attachments-strict.map` with Microsoft's list of attachments
   Outlook blocks; update them and the date in their headers.
6. **Web applications.** Look for newer releases of Roundcube (and its skin Larry), PostfixAdmin and phpMyAdmin,
   above all security fixes. Take a newer one as in [Packages](#packages): its notes, the checksum, the recipe,
   the test on a stand. The same for the calendar: Kolab's Roundcube plugins
   (https://git.kolab.org/diffusion/RPK/, release tags) and SabreDAV (https://github.com/sabre-io/dav/releases);
   both are rebuilt as in [build/calendar.md](../build/calendar.md), which also says what a newer Roundcube means
   for them. So is libphonenumber (in `build/calendar/kolab/composer.json`): take its newest version at every
   release, as countries change their number ranges.
7. **Rspamd package.** Instances install only the Rspamd package that comes with the release (`packages/`), never
   from Rspamd's repository: the repository keeps only its newest package, and bug-fix releases have changed what
   Flashlight relies on (4.3.0 stopped creating Rspamd's user, 4.3.1 moved the web interface settings). Keep the
   package unless a newer one fixes something that matters; to take a newer one, read its release notes
   (https://github.com/rspamd/rspamd/releases), download it from
   `https://rspamd.com/rpm-stable/centos-10/x86_64/` (compare its SHA-256 with the repository's `primary.xml`),
   check it with `rpm -K` (key `rspamd/rspamd.asc`) on an instance, upload it to `packages/`, update its name in
   `base.sh` (`rspamd_rpm`) and in the stage 1 `Files` list, and test a fresh install and an instance replacement
   with it, including the settings changed in the web interface.
   The macro check: compare `s3bucket/rspamd/olefy.py` with the newest olefy
   (https://github.com/HeinleinSupport/olefy), and regenerate `olefy-requirements.txt` from the newest oletools:
   in a Python 3.12 environment, `pip download --only-binary=:all: oletools colorclass python-magic`, then one line
   `name==version --hash=sha256:...` per downloaded file.
8. **efs-utils package.** Look at the efs-utils releases (https://github.com/aws/efs-utils/releases) newer than
   ours (`efs_rpm` in `base.sh`) and read what they change. Ours has a patch: if a newer release fixes the same
   (https://github.com/aws/efs-utils/issues/396), take that release without the patch. Rebuild otherwise only for a
   security fix or a fix that matters to Flashlight (mounting, TLS, efs-proxy, the watchdog), as in
   [build/efs-utils.md](../build/efs-utils.md):
   upload the package to `packages/`, update its name in `base.sh` (`efs_rpm`) and in the stage 1 `Files` list,
   update the version, date and SHA-256 in build/efs-utils.md, and test a fresh install and an instance
   replacement with it.
9. **Valkey.** It comes from AlmaLinux (AppStream), unpinned, and follows it on every new instance; Red Hat moves it
   to a newer version within RHEL 10 now and then (8.0 to 8.1 in 2026). Compare `dnf repoquery valkey` on an
   instance with the version in the table of [ARCHITECTURE](ARCHITECTURE.md). If its minor or major version is
   newer, check on a stand with learned data that a `dump.rdb` written by the older Valkey loads after an
   instance replacement (`/var/log/valkey/valkey.log`: "DB loaded from disk", no RDB version error; the data
   are only Rspamd's learning, so a failure costs relearning, not mail), and update the version in the table.
10. **Server image.** Look up the newest official AlmaLinux image (owner `764336703387`, name
    `AlmaLinux OS 10.* x86_64`). If its minor release is newer than our image's, copy it, unencrypted, with the name
    `Flashlight ` + its full name, taken as it is (`Flashlight AlmaLinux OS 10.3.20261116.0 x86_64`: unique, and it
    tells the build it was made from) and the description `Mailserver:img_b`, and with the tags `Name` = the same name and
    `flashlight:installation` = `release` (the cost of publishing Flashlight, like the public bucket, which has the
    same tag), then make the image and the snapshot of its disk public and check both:

    ```
    aws ec2 describe-images --region us-west-2 --owners 764336703387 \
      --filters "Name=name,Values=AlmaLinux OS 10*x86_64*" --query 'reverse(sort_by(Images,&CreationDate))[:3].[ImageId,Name]'
    SRC=ami-...    # the newest one from the list above
    NAME="Flashlight $(aws ec2 describe-images --region us-west-2 --image-ids $SRC --query 'Images[0].Name' --output text)"
    aws ec2 copy-image --region us-west-2 --source-region us-west-2 --source-image-id $SRC \
      --name "$NAME" --description Mailserver:img_b --tag-specifications \
      "ResourceType=image,Tags=[{Key=Name,Value=$NAME},{Key=flashlight:installation,Value=release}]" \
      "ResourceType=snapshot,Tags=[{Key=Name,Value=$NAME},{Key=flashlight:installation,Value=release}]"
    aws ec2 modify-image-attribute --region us-west-2 --image-id ami-... --launch-permission "Add=[{Group=all}]"
    aws ec2 modify-snapshot-attribute --region us-west-2 --snapshot-id snap-... \
      --attribute createVolumePermission --operation-type add --group-names all
    aws ec2 describe-image-attribute --region us-west-2 --image-id ami-... --attribute launchPermission
    aws ec2 describe-snapshot-attribute --region us-west-2 --snapshot-id snap-... --attribute createVolumePermission
    ```

    The snapshot ID is in the image's block device mapping (`aws ec2 describe-images --image-ids ami-...`). Do this
    before the tests, so they run on the new image. The real test of the sharing is stage 1 in another AWS account:
    it copies the image and waits until the copy is available.
11. **Test a fresh install** on a test stand with `CertificateMode=staging`: install READY, mail between the
    stand's own domains, webmail, admin pages, DKIM, DNS records.
    Once per release, with the options on: Antivirus `ENABLED` (a test virus, EICAR, is refused) and
    AttachmentPolicy `Gmail` (an `.exe` attachment is refused with the explanation).
    **Calendar:** with two temporary mailboxes, a meeting from one to the other in the webmail (it appears in the
    other's calendar, the answer comes back), a calendar shared to read, the other's busy times through the
    calendar list's search, and a phone or Thunderbird over CalDAV and CardDAV (the Colleagues book). The DNS
    records of the automatic setup (SRV `_imaps`, `_submission`, `_submissions`, `_caldavs`, `_carddavs`, TXT
    `path=/dav/`) are in every domain's zone. `cloud-init status` says `done`.
    **Calendar in the programs:** the eight scenarios of the client test bench (S1 to S8: a meeting, a series, meetings
    made in each program, own events, shared calendars, changes of a whole series, groups and the address book, people
    outside) on a server with the release's files. The bench (Outlook, an iPhone simulator, an Android emulator, a free
    Gmail account for S8) is the developer's own and isn't in this repository. Repeat after every fix, until the
    last run of each scenario is clean on the release's final code.
    Once per release with Antispam `DISABLED`: a server without Rspamd and its packages also gets `READY`.
    Once per release with Fail2ban `DISABLED`: `/run/dovecot/anvil-auth-penalty` exists (Dovecot's own slow-down
    is on).
    **ClamAV version:** `journalctl -u clamav-freshclam | grep -A1 OUTDATED` on that install shows nothing. ClamAV
    comes from EPEL, unpinned, and its security fixes reach EPEL's branches at different times: if it reports a
    newer recommended version, look the package up in Bodhi
    (https://bodhi.fedoraproject.org/updates/?packages=clamav) for the EPEL branch of the server's AlmaLinux
    (`EPEL-10.N`) and the leading one, and read the ClamAV release notes for security fixes
    (https://github.com/Cisco-Talos/clamav/releases).
    **Logs:** every log in the Logs table of ARCHITECTURE.md gets fresh lines from its own program after an
    action that should log (a test mail, a failed webmail login, a wrong admin site password): the right owner,
    a recent write time, no "Permission denied". A log nobody writes to fails silently (fail2ban, for one,
    then bans nobody).
12. **Test the upgrade** on a stand installed from the previous release, following UPGRADING.md step by step:
    `UPGRADE` lines in the event log, `flashlight=X.Y` in `versions`, the admin's settings files unchanged, mail
    still there, the calendar working on the old data (its tables made, the `caldav` database there, the webmail's
    calendar opens without errors in `errors.log`), the logs written as in step 11. If the release has a migration,
    also test a release skip (from two releases back) if one exists, and a failing migration. A failing migration
    is tested on the instance with `MIGRATIONS_DIR`, `RELEASES` and `THIS_RELEASE`, which `upgrade-data` reads
    instead of its built-in values. When the rollback code (`upgrade-data rollback`, `install-finish`) changed,
    also make an upgrade fail after the data were upgraded (a failing command added to `base.sh` in the stand's
    config bucket, then a missing service at the end, one right after the other): `data back at` in the event
    log, `versions` as before, the old instance resumes by itself on a stack update without maintenance mode, and
    its services work (each takes its own folder on EFS). Two failures in a row matter: what the first one leaves
    behind (a MariaDB user, for one) goes into the second one's backup. How long bringing the data back took is in
    the event log and in the backup's `HISTORY`.
    When `install-finish` or `services-shutdown` changed: a server that comes back after a failed update runs its own
    version of them, the previous release's. So test the coming back with a second update, from a server that already
    runs the new release. Look also at what only AWS can show:
    - an install that hangs after the data were upgraded (a long `sleep` at the end of `base.sh` in the stand's config
      bucket): it is stopped after 29 minutes less those of the first part, the data go back, FAILURE reaches the stack,
      and CloudFormation hasn't given up before that;
    - the finished server restarted, once with `systemctl reboot` and once by force (`echo b > /proc/sysrq-trigger`): all of
      it comes up by itself, without a second `READY`. An install doesn't show that any more, as it restarts the server
      before the services are there;
    - the new server restarted by force in the first part of its install, after the takeover, and while `user-script.sh` runs
      (a line in the bucket's files): the first two are reported as failed installs at that boot, the last one goes on;
    - an update with `install-start` missing in the stand's config bucket, as if stage 1 had been forgotten, and one with
      `install-finish` missing: the email comes with the reason, the stack fails at once (UserData's own FAILURE), and the
      server in service hasn't noticed anything;
    - an update with a short limit for `dnf upgrade` in the bucket's `install-start`, so that it is cut off while it installs
      packages: does the AWS CLI still work? The last line of the install log in the config bucket names it (the EFS
      isn't mounted yet, so the event log has nothing), or UserData reports it, and `base.sh` wasn't run;
    - the previous release's stage 2 template with the new installer files (a server between the stage 1 and the stage 2
      update that is replaced): READY, with the `WARN` line about the template;
    - the system log of each new instance (EC2 console): it shows how far the install got, and no password or key. And
      `grep permissive=0 /var/log/audit/audit.log` finds no refusals of SELinux from before `install-start` turned it off
      (the journal of the first boot is gone after the restart);
    - an update during which `user-script.sh` of the new instance sleeps for some minutes, and the old instance is
      terminated by hand meanwhile: its group's new instance takes the EFS, the install guard of the first one stops the
      script and MariaDB, that instance's services aren't started, and the stack gets its FAILURE;
    - a replacement whose `base.sh` fails after MariaDB has started: with another instance's flag on the EFS during the
      5-minute pause, the guard stops MariaDB and no new instance is asked for;
    - a change of settings on a server in service, with the ports 587 and 993 asked from outside every second (the
      greeting counts, not the open port): how long mail was down. INSTALL.md, UPGRADING.md and ARCHITECTURE.md say
      about half a minute;
    - a planned replacement (`replace-instance --planned`): the same time without mail, and the group has one instance
      again. Then one that fails in the first part of the install, one that fails after the takeover, one whose new
      instance is terminated without a word at both moments, one in which the old server restarts or loses the EFS for 6
      minutes, and one during which a stack update begins: each time one working server is left, nobody has to do anything,
      and there is one email at most;
    - the same at moments nobody has chosen: 15 to 20 times a planned replacement or a change of settings, and at a random
      second one of the two servers is terminated without a word, restarted (by `reboot`, by force), taken back by Spot (AWS
      Fault Injection Service) or loses the EFS for some minutes. Each time one whole server is left, by itself;
    - `user-script.sh` that fails, one that hangs and ignores `TERM`, and one that restarts the server (`reboot`, as the last
      command and in the middle): the install is good each time, with a `USER` line;
    - real Spot interruptions (AWS Fault Injection Service, `aws:ec2:send-spot-instance-interruptions`): of the new server
      in both parts of its install, in a stack update and in a planned replacement, and of the old one during a planned
      replacement;
    - during that change, once the new server has written its flag and before the old one's `STOP` line: the lock of the
      old MariaDB on `mysql/aria_log_control` is seen from the new server (`base.sh`, `databases_free`);
    - Route 53 refusing (a policy with a `Deny` on `route53:*` put on the stand's instance role for the time of the check) and
      Route 53 not answering (`192.0.2.1 route53.amazonaws.com` in `/etc/hosts`, added in the bucket's `base.sh` before
      `dnsupd.py`), each during a replacement: `WARN`, the email, `READY`, and the command from the email works afterwards;
    - an update on data with the mark of an unfinished upgrade from a release that isn't supported any more (`flashlight=` and
      `upgrade_pending=` in `versions` changed by hand, and put back afterwards): refused before the takeover, mail works
      all the time;
    - stage 1 updated to the previous release and back in maintenance mode, as UPGRADING.md asks for an unfinished upgrade
      from 1.0: the config bucket has the installer of that release each time;
    - a new server that is gone without a word in the middle of an upgrade: terminate it after the line `data now at`, with
      `aws ec2 terminate-instances --skip-os-shutdown`. The upgrade stays open, and the next install brings the data back
      first. (An ordinary termination lets the server send its FAILURE, and before that line the data aren't changed yet);
    - an update whose new server can't install a package (a wrong name in the bucket's `base.sh`): the server in service
      takes mail all the time, and there is no `BOOT` line;
    - an update while the previous server has no connection to the EFS for 20 minutes (nftables: drop port 2049) and writes to
      its databases: the new one ends after 3 minutes, a second update at once ends too, and neither asks for the lock of
      the databases; when the connection is back, the previous server is in service again by itself with the address, it
      didn't restart, and no data are lost;
    - the same break of 20 minutes without an update: the email that the storage doesn't answer is there 10 minutes after its
      beginning, not only once it is over (a newer AWS CLI might look at a file on the EFS, and wait); then the server
      restarts itself once the connection is back, once, with a `REBOOT` line and an email, and no data are lost. A break of
      4 minutes: no restart;
    - the EFS can't be reached when the server starts after that restart (port 2049 closed in the security group), for 15
      minutes: the same email comes while it lasts; once it is open again, the server mounts it, restarts once more and works;
    - the connection to the EFS broken by hand a few times on a server in service (`ss -K dport = 2049`): ports 25, 587
      and 993 go on answering;
    - an instance of the old group replaced during an update (terminate it by hand): CloudTrail has no `SignalResource`
      from it, neither SUCCESS nor FAILURE;
    - the old server rebooted while it is coming back and doesn't have the address yet: it goes on by itself, the address
      is back, `RESUME` is in the event log, and `versions` has no `upgrade_pending=`;
    - the Elastic IP taken away from the new instance before its `READY` (associate it with the old one by hand): it
      is back on the new one at `READY`;
    - an update while `double-inst-prot` is stopped on the old server: the new one gives up after 3 minutes, and mail on the
      old one goes on all the time, with the address;
    - a new server that can't reach the EFS after the restart in its install (port 2049 closed on it, from that boot on):
      - in a stack update: after 5 minutes the update fails, and mail was never down;
      - in a replacement without a previous server: there is an email, the `FAILED` line in the system log, and the install
        goes on by itself once the port is open again.
13. **Publish the files.** Make sure `vX.Y/packages/` holds exactly the release's packages: the ones it updates
    (steps 6 to 8) replaced, the old ones removed. Upload `s3bucket/` to
    `s3://flashlight-mail-server/vX.Y/` once more, keeping the layout, so the folder matches the release, and check
    that every path of the `Files` list is there. From now on the folder is frozen.
14. **Publish the code.** In `CHANGELOG.md`, turn `[Unreleased]` into `[X.Y] - <date>` and check its version table
    against the newest server image (step 10), the `Files` list (`packages/`), `olefy-requirements.txt` and
    `olefy.py`: a version that changed is in bold. Write its "Upgrading from \<previous>" section: whether the
    data change, and every parameter the user must change (UPGRADING.md step 1 points there). Update the
    versions in the Software table of ARCHITECTURE.md. Merge into `main`, tag `vX.Y`, create its GitHub release with
    the three templates attached, and write the release notes: what changed, whether the release changes the
    data, and any action the user must take. Then start the next version on `develop` (see above).

## Testing tips

- The install, the takeover and the upgrade of the data have local scenarios with stubs for AWS, MariaDB and systemd. They
  are the developer's own and not in this repository yet. Run all of them on the last commit before a release.
- Use `CertificateMode=staging` on test stands: Let's Encrypt limits production certificates to a few per week
  for the same names.
- Keep `MailStorageBackupPolicy=DISABLED` on test stands: AWS Backup's recovery points cost money and stay
  until they expire (35 days).
- Test mail only between the stand's own domains, never with outside addresses (except the test account of the
  calendar's scenario S8), and never with a forged sender:
  make temporary mailboxes (`postfixadmin-cli mailbox add`, in `/mnt/mailserver/www/admin/padmin/scripts/`) and
  delete them afterwards (`mailbox delete`; their mail then stays 30 days in `mail/.deleted/`).
- Try a change to `base.sh` on the running instance first: write the file it makes by hand and reload the
  service, and try the variants there. Once the way is chosen, upload `base.sh` to the stand's config bucket and
  replace the instance once (`sudo /mnt/mailserver/automation/replace-instance "reason"`, 6 to 10 minutes), to
  test the real install.
- Dry runs: `DRY_RUN=1` for `install-finish` (its AWS actions), `replace-instance` and `rebuild-check`;
  `spotprices.py --dry-run` (with `--types` and `--zones` also outside an Auto Scaling group); `upgrade-data`
  reads `THIS_RELEASE`, `RELEASES`, `MIGRATIONS` and `MIGRATIONS_DIR` instead of its built-in values. Each
  script's header explains its switches.
