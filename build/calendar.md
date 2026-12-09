<!-- Copyright 2020-2026 Samson (https://github.com/georgio-sd). SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE) -->
# Building the calendar packages

The webmail calendar is Kolab's Roundcube calendar plugin with a CalDAV server of Flashlight's own on SabreDAV.
The mail server installs both from two prebuilt packages in the public bucket. Nothing in this file runs on the
mail server. The build host only needs PHP, so use a temporary EC2 instance, or a stand's server as a normal user:
the script writes only to the folder it is given (the build changes nothing else there, except git, which is
installed for it and removed after).

Current build `fl6`, built 2026-12-08 on AlmaLinux 10.3 with PHP 8.3.37 and Composer 2.11.3:

| Package | Contents | SHA-256 |
|---|---|---|
| `roundcube-kolab-calendar-3.6.1-fl6.tar.gz` | Kolab's plugins calendar, libcalendaring and libkolab at release 3.6.1 (commit `ca804db0`) with our patches; their libraries in `libkolab/vendor/`; the compiled Elastic styles | `bc2d1ee9b5e514aee0fe884d6e896a015b1130c73c66f33d23cbba7285734f15` |
| `sabredav-4.7.1-fl6.tar.gz` | `vendor/` of the CalDAV server: SabreDAV 4.7.1 and its libraries | `630689d3ced3b578a07c56c3151ae0703f5438815f3f737757255af01689b5c8` |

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
    an answer letter: the plugins read fields an event or participant may not have. Now a missing field counts as
    empty, as before but without the warning; an answer request without its list of participants no longer stops
    with a fatal error.
- `kolab/`: the plugins' libraries: sabre/vobject 4.5.9 and PEAR HTTP_Request2 2.7.0 (with their dependencies).
  Left out on purpose: caxy/php-htmldiff (GPL 2.0) and lolli42/finediff, which only the event history needs, and
  the CalDAV driver has no history.
- `dav/`: SabreDAV 4.7.1 for the CalDAV server.
- `less/`: less.php 5.5.2, used only to compile the styles (Kolab's own build uses lessc, which needs Node.js).

All three pin PHP 8.3 (`config.platform`), the server's PHP.

## Build (as a normal user)

```bash
sudo dnf install -y git php-cli          # git only for the build: sudo dnf remove -y git after it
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
  lock (`php composer.phar update --working-dir=build/calendar/dav`, on the build host).
- **Roundcube**: when the release takes a newer Roundcube package, set `RC_TAR`, `RC_URL` and `RC_SHA256` in
  `build.sh` and rebuild: the styles are compiled against Roundcube's own sources.

Raise `BUILD` (`fl7`, ...) for a rebuild of the same versions with other patches or libraries. Test a fresh
install and an instance replacement with the new packages: webmail calendar, a phone or Thunderbird over CalDAV,
an invitation, sharing a calendar.
