#!/bin/bash -xe
# Copyright 2020-2026 Samson (https://github.com/georgio-sd)
# SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
#
# The install of the server, in two parts with a restart between them (install-start):
#   base.sh prepare    all that doesn't need the data: the system, the packages, the programs' settings. The server in service
#                      works on meanwhile
#   base.sh takeover   takes the EFS over from it, then the data and what is made from them. Mail stands still meanwhile, and
#                      nothing is left that needs a restart: the new kernel and all settings of the system are there already
#   base.sh            both, one after the other (a stage 2 template up to 1.4 runs it so, and restarts the server at the end)
#
# A systemd unit of its own for this script and all it starts, flashlight-base.scope: the install guard (below) stops it by
# this name, which means nothing else once it has ended. systemd-run --scope only moves the process there, so the
# environment, the time limit and the exit code are as without it.
[ "$1" = in-scope ] || exec systemd-run --scope --quiet --collect --unit=flashlight-base "$0" in-scope "$@"
part=$2
#
# The stack's variables come from UserData. Without them some steps would act on empty values (an empty
# domain list, for example, would delete every DKIM key), so stop before touching anything.
for var in EIP_ID EIP AWS_REGION STACK MAIL_STORAGE BUCKET_CONFIG TIMEZONE ADMIN_EMAIL CERT_MODE INSTANCE_LIFECYCLE \
    DOMAIN_NAMES DOMAIN_ZONE_IDS ADMIN_DOMAIN MAIL_DOMAIN REBUILD_AFTER_DAYS ANTISPAM ATTACHMENT_POLICY ANTIVIRUS; do
  [ -n "${!var}" ] || { echo "base.sh: $var is not set, nothing done"; exit 1; }
done
#
# The first install on this EFS has been finished (install-finish writes it)
flag=/mnt/mailserver/flag
#
# EC2 instance metadata (IMDSv2: get a token, then ask with it)
imds() {
  local token
  token=$(curl -s -X PUT http://169.254.169.254/latest/api/token -H "X-aws-ec2-metadata-token-ttl-seconds: 60")
  curl -s -H "X-aws-ec2-metadata-token: $token" http://169.254.169.254/latest/meta-data/$1
}
#
# Services that keep data or config on EFS: a systemd drop-in makes them start only after /mnt/mailserver
# is mounted, and not at all if it isn't (so MariaDB can't start on an empty local folder, for example).
# The package's own unit file stays untouched.
efs_unit() {
  mkdir -p /etc/systemd/system/$1.service.d
  printf '[Unit]\nRequiresMountsFor=/mnt/mailserver\n' > /etc/systemd/system/$1.service.d/efs.conf
  systemctl daemon-reload
}
#
# Start order: a service that uses another one starts after it is ready. Wants, not Requires: restarting or
# stopping the other one later doesn't stop this one too.
# usage: start_after UNIT OTHER.service ...
start_after() {
  local unit=$1
  shift
  mkdir -p /etc/systemd/system/$unit.service.d
  printf '[Unit]\nWants=%s\nAfter=%s\n' "$*" "$*" > /etc/systemd/system/$unit.service.d/order.conf
  systemctl daemon-reload
}
#
# Environment of a service, in a systemd drop-in (env.conf)
# usage: unit_env UNIT "NAME=value ..."
unit_env() {
  mkdir -p /etc/systemd/system/$1.service.d
  printf '[Service]\nEnvironment=%s\n' "$2" > /etc/systemd/system/$1.service.d/env.conf
  systemctl daemon-reload
}
#
# A crashed service starts again by itself after 30 seconds, with no limit on the attempts, so it comes back whenever what
# stopped it is over (systemd's default gives up after 5 quick attempts). A short EFS outage usually stops nothing: the
# programs wait for it. "systemctl stop" (services-shutdown, replace-instance) and a clean exit never restart it.
# usage: restart_unit UNIT [MODE] (MODE: on-failure, the default, or the package's own, e.g. always)
restart_unit() {
  mkdir -p /etc/systemd/system/$1.service.d
  printf '%s\n' '[Unit]' 'StartLimitIntervalSec=0' '[Service]' "Restart=${2:-on-failure}" 'RestartSec=30' \
    > /etc/systemd/system/$1.service.d/restart.conf
  systemctl daemon-reload
}
#
# A service that starts at the boot. It is only remembered here: all of them are enabled together at the end of the install.
# Until then a restart of this server starts none of them, half configured, or on the data of the server in service
# usage: at_boot UNIT ...
boot_units=""
at_boot() { boot_units="$boot_units $*"; }
#
# The admin's own settings file of a program, on EFS: created once with an explanation, then never changed
# (our files are rewritten at every install; settings that must survive upgrades go to these files)
# usage: custom_file PATH "comment line" ...
custom_file() {
  local file=$1
  shift
  [ -f "$file" ] && return 0
  mkdir -p "${file%/*}"
  printf '%s\n' "$@" > "$file"
}
#
# Steps that handle passwords and keys run untraced: set -x would write them into the install log, which is also
# kept in the config bucket. "secret_step what it does" names the step in the log (install-finish names it when
# the install fails there) and turns the trace off; "set -x" turns it back on. Errors still reach the log.
secret_step() { { set +x; } 2> /dev/null; }
#
# The install ends here, for a reason that the failed command alone doesn't tell: install-finish puts it into the event
# log and the emails
stop_install() { echo "base.sh stopped itself: $1"; exit 1; }
#
# The files of the installer, from the config bucket: all that this install needs, by the stack's parameters, in one
# download into a folder on the instance, and then a look whether each is there. So a missing file, or a bucket that
# doesn't answer, stops the install at once, and the download takes seconds; one file at a time took most of a minute.
# A file that the script uses must be in this list (and in the stage 1 Files list). upgrade-data takes the migrations
# and the applications' packages from the folder too (FLASHLIGHT_FILES). It is deleted at the end of the script.
export FLASHLIGHT_FILES=/root/flashlight-files
# (the calendar's programs as they are to be, put together from their packages: both parts use them)
cal_files=$FLASHLIGHT_FILES/calendar
efs_rpm=amazon-efs-utils-4.0.2-1.fl2.el10.x86_64.rpm
rspamd_rpm=rspamd-4.3.5-1.el10.x86_64.rpm
pfa_tar=postfixadmin-v4.0.7-php74.tar.gz
pma_tar=phpMyAdmin-5.2.3-all-languages.tar.gz
rc_tar=roundcubemail-1.7.7-complete.tar.gz
larry_tar=roundcube-larry-03ccd35.tar.gz
cal_tar=roundcube-kolab-calendar-3.6.1-fl22.tar.gz
dav_tar=sabredav-4.7.1-fl22.tar.gz
postfix_maps="virtual_mailbox_domains virtual_mailbox_maps virtual_alias_domain_mailbox_maps virtual_alias_maps
  virtual_alias_domain_maps virtual_alias_domain_catchall_maps relay_domains sender_login_maps"
automation="replace-instance rebuild-check mailbox-cleanup calendar-cleanup db-backup outbound-alert valkey-check
  storage-stats forwarding-list agent.py"
need="$efs_rpm imds instance-log instance-shutdown-log upgrade-data secrets shutdown-log.service
  $pfa_tar $pma_tar config.local.php config.inc.php storage-stats.sql
  $automation double-inst-prot.service services-shutdown efs-recover.service efs-recover
  main.cf master.cf $(printf '%s.cf ' $postfix_maps) dovecot.conf dovecot-mysql.conf
  $rc_tar $larry_tar config.inc.php.rc
  $cal_tar $dav_tar domain_directory.php domain_directory_book.php client_address.php calendar-config.inc.php
  libkolab-config.inc.php caldav-server.php caldav.sql directory-views.sql
  sites.conf admin-index.html favicon.svg storage-stats.php opendkim.conf dnsupd.py"
[ "$INSTANCE_LIFECYCLE" = 'Spot' ] && need="$need spot-instance-shutdown spotprices.py autoshutdown.service"
# (attachment_lists: used again in the spam filter's part)
attachment_lists=""
[ "$ATTACHMENT_POLICY" != 'Score' ] && attachment_lists="gmail"
[ "$ATTACHMENT_POLICY" = 'Strict' ] && attachment_lists="gmail strict"
if [ "$ANTISPAM" = 'ENABLED' ]; then
  need="$need $rspamd_rpm rspamd.asc flashlight.lua olefy-requirements.txt olefy.py"
  [ -n "$attachment_lists" ] && need="$need $(printf 'attachments-%s.map ' $attachment_lists)"
  [ -n "${DQS_KEY:+set}" ] && need="$need spamhaus-dqs-rbl.conf spamhaus-dqs-rbl_group.conf"
fi
[ "$FAIL2BAN" = 'ENABLED' ] && need="$need jail.local flashlight-dav.conf custom.local"
get_files() {
  local file missing="" only=()
  for file in $need; do only+=(--include "$file"); done
  mkdir -p $FLASHLIGHT_FILES
  aws s3 cp --recursive --only-show-errors s3://$BUCKET_CONFIG/ $FLASHLIGHT_FILES/ --exclude '*' "${only[@]}" \
    --include 'upgrade-*.sh' || stop_install "the installer's files can't be downloaded from the config bucket $BUCKET_CONFIG"
  for file in $need; do [ -s $FLASHLIGHT_FILES/$file ] || missing="$missing $file"; done
  [ -z "$missing" ] || stop_install "not in the config bucket $BUCKET_CONFIG:$missing"
}
# put FILE TARGET: one of them to its place. (install: always a new file, never through a link or into a script that a
# job of the previous server is just running from the EFS)
put() { install -m 644 $FLASHLIGHT_FILES/$1 $2; }
#
# files_state FOLDER NAME...: what FOLDER/NAME has, a line for each file, folder and link (its path, kind, rights, owner, a
# link's target) and one more for each file, with the checksum of its content. An answer of the EFS takes some milliseconds,
# so 16 files are read at the same time: 1800 of them take two seconds, one after the other 12
files_state() {
  (
    cd $1
    shift
    find "$@" -printf '%p\t%y\t%m %U:%G %l\n' || true
    find "$@" -type f -print0 | xargs -0 -r -P 16 -n 10 md5sum | sed -E 's/^([0-9a-f]+) [ *](.*)$/\2\tmd5\t\1/' || true
  ) 2> /dev/null | LC_ALL=C sort
}
# same_files FROM TO NAME...: makes TO/NAME, on the EFS, the same as FROM/NAME, on the instance's disk. What differs or is
# missing is written, 16 files at the same time, what isn't in FROM is deleted, and the rest stays as it is
same_files() {
  local from=$1 to=$2 new=$FLASHLIGHT_FILES/state-new old=$FLASHLIGHT_FILES/state-old todo=$FLASHLIGHT_FILES/state-todo
  shift 2
  files_state $from "$@" > $new
  # (with an empty list everything would be deleted, and without a checksum a difference isn't seen)
  if [ ! -s $new ] || [ "$(grep -c $'\tf\t' $new)" != "$(grep -c $'\tmd5\t' $new)" ]; then
    stop_install "$from can't be read, so $to wasn't changed"
  fi
  files_state $to "$@" > $old
  # gone, or of another kind now (a folder in place of a file)
  LC_ALL=C comm -13 <(grep -v $'\tmd5\t' $new | cut -f 1,2) <(grep -v $'\tmd5\t' $old | cut -f 1,2) | cut -f 1 > $todo-gone
  sed "s|^|$to/|" $todo-gone | xargs -r -d '\n' rm -rf
  LC_ALL=C comm -23 $new $old | cut -f 1 | uniq > $todo
  # the folders first (two copies at the same time could both want to make one); all of them have the same rights
  LC_ALL=C comm -12 $todo <(grep $'\td\t' $new | cut -f 1) | sed "s|^|$to/|" | xargs -r -d '\n' install -d -m 755 -o root -g root
  LC_ALL=C comm -23 $todo <(grep $'\td\t' $new | cut -f 1) > $todo-files
  (cd $from; xargs -r -d '\n' -P 16 -n 10 cp -d --preserve=mode,ownership --parents -t $to < $todo-files)
  echo "same_files: $to: $(wc -l < $todo-files) files written, $(wc -l < $todo-gone) things deleted"
}
#
# rspamd_conf FILE LINE...: a file of our Rspamd settings (local.d is merged into Rspamd's defaults)
rspamd_conf() {
  local file=/etc/rspamd/local.d/$1
  shift
  printf '%s\n' "# Flashlight's Rspamd settings. DON'T EDIT: rewritten at every install from the Flashlight release." \
    "# Your own settings go to /mnt/mailserver/etc/rspamd/override.d (see the README there)." "$@" > $file
}
#
# signatures FOLDER: are the virus signatures there? get_signatures: downloads them onto the instance's disk
signatures() { ls $1/main.c[lv]d $1/daily.c[lv]d > /dev/null 2>&1; }
get_signatures() {
  local try rc
  for try in 1 2 3; do
    rc=0
    freshclam --quiet || rc=$?
    # (1: they are up to date)
    if [ $rc -le 1 ]; then return; fi
    if [ $try -lt 3 ]; then sleep 30; fi
  done
  stop_install "the virus signatures can't be downloaded (freshclam, exit $rc)"
}
#
# later EVENT TEXT: a line for the event log from the time before this instance has the EFS (see "Taking the EFS over"):
# it is written with the BOOT line
later() { printf '%s\t%s\n' "$1" "$2" >> /root/events-later; }
#
# ---------------------------------------------------------------------------------------------------------------------
# The first part (not indented: it goes down to "Taking the EFS over")
if [ "$part" != takeover ]; then
#
# The preparation. A server that is in service must not notice it: nothing of it is changed here, and nothing on the EFS.
# Whatever comes from outside (packages, files of the config bucket) belongs in this part
#
# Setting up system settings
timedatectl set-timezone $TIMEZONE
hostnamectl set-hostname $MAIL_DOMAIN
systemctl stop crond
#
# root's shell doesn't ask at every rm, mv and cp (the image's aliases; an image without these files is fine too)
sed -i 's/^alias/#alias/' /root/.*hrc || true
#
# Disabling IPv6 (the VPC has no IPv6; the kernel parameter takes effect after the restart)
grubby --update-kernel ALL --args ipv6.disable=1
sed -i "s/^udp6\(.*\)/#udp6\1/; s/^tcp6\(.*\)/#tcp6\1/" /etc/netconfig
#
# Disabling amazon-ssm-agent
systemctl disable amazon-ssm-agent
#
# Removing EC2 Instance Connect: the image's package makes sshd look up temporary keys in the instance metadata at
# every key login that the key files don't settle, as user ec2-instance-connect, which the metadata rule below
# refuses (root only). Overriding its setting with "AuthorizedKeysCommand none" only traded that error for another
# ("AuthorizedKeysCommand path is not absolute"). The server is entered with the stack's key pair; a removed package
# doesn't come back with updates. The restart follows, so sshd reads its config without it.
dnf remove -y ec2-instance-connect
#
# Disabling nm-cloud-setup: it sets up extra private IPs and network interfaces from the instance metadata, and the
# server has one interface with one IP (AWS maps the Elastic IP itself). Left on, it polls the metadata every 5
# minutes, and at boot NetworkManager restarts it several times a second, which logs "code=killed, status=15/TERM"
# at every boot. Masked, so NetworkManager's dispatcher can't start it either.
if systemctl list-unit-files nm-cloud-setup.service > /dev/null 2>&1; then
  systemctl disable --now nm-cloud-setup.timer
  systemctl mask nm-cloud-setup.service
fi
#
# Disabling fwupd: it updates the firmware of the hardware, and an EC2 instance has none it can update; its timer
# only downloads the firmware catalogue twice a day. The package stays (shim-x64, the UEFI boot loader, needs it
# through dbxtool); masked, so D-Bus can't start the daemon either.
if systemctl list-unit-files fwupd.service > /dev/null 2>&1; then
  systemctl disable --now fwupd-refresh.timer
  systemctl mask fwupd.service fwupd-refresh.service
fi
#
# Disabling what the server doesn't use, all in the AlmaLinux image: the dnf metadata cache refresh (packages are
# installed only at an install), SSSD (LDAP, Active Directory and Kerberos logins) and gssproxy (NFS with
# Kerberos; EFS is mounted over TLS without it). Masked, so nothing starts them.
for unit in dnf-makecache.timer sssd.service sssd-kcm.socket gssproxy.service; do
  if systemctl list-unit-files $unit > /dev/null 2>&1; then
    systemctl disable --now $unit
    systemctl mask $unit
  fi
done
# tuned applies its profile (virtual-guest) at boot and then exits: its dynamic tuning is off, so the daemon would
# only keep about 27 MB of memory
sed -i 's/^daemon = 1/daemon = 0/' /etc/tuned/tuned-main.conf
#
get_files
#
# upload/ in the config bucket: the admin's place for files from the server to keep (aws s3 cp FILE
# s3://$BUCKET_CONFIG/upload/). Besides install-logs/, it is the only place in the bucket the server can write to.
# An empty file there reminds the admin of it. (Files in the bucket also stop the stage 1 stack deletion until
# the bucket is emptied by hand, so nothing there is lost by accident.)
marker=upload/the-mail-server-can-write-to-this-folder
aws s3api head-object --bucket $BUCKET_CONFIG --key $marker > /dev/null 2>&1 ||
  aws s3api put-object --bucket $BUCKET_CONFIG --key $marker > /dev/null ||
  echo "base.sh: could not create s3://$BUCKET_CONFIG/$marker"
#
# Installing amazon-efs-utils (prebuilt RPM, see build/efs-utils.md) and mounting EFS
dnf install -y $FLASHLIGHT_FILES/$efs_rpm
mkdir /mnt/mailserver
# A unique NFS client identity for this instance. Without it Linux introduces itself to EFS by the hostname,
# which the old and the new instance share during a replacement: EFS takes them for one client, and when one
# of them reconnects or unmounts, it wipes the other's state (its file locks are lost). modprobe.d applies at
# every boot, modprobe now to the mount below.
echo "options nfs nfs4_unique_id=$(imds instance-id)" > /etc/modprobe.d/flashlight-nfs.conf
modprobe nfs
# tls: encrypt traffic to EFS (costs about 1 s of CPU per GB transferred, no visible speed loss)
echo -e "$MAIL_STORAGE:/ /mnt/mailserver efs _netdev,tls 0 0" >> /etc/fstab
mount -a
#
# Instance helpers: imds (IMDSv2 metadata), instance-log (event log on EFS), instance-shutdown-log,
# upgrade-data (Flashlight data version on EFS and upgrades between releases), secrets (generated secrets for our configs)
for tool in imds instance-log instance-shutdown-log upgrade-data secrets; do
  put $tool /usr/local/sbin/
  chmod 755 /usr/local/sbin/$tool
done
#
# Data from a newer Flashlight release must not be touched by this one: stop at once, so the instance that runs now
# doesn't even notice (asked again before the takeover)
/usr/local/sbin/upgrade-data check
#
# The users that own files on EFS, before the packages.
# Their IDs are fixed: EFS keeps file owners as numbers, which every instance of every release must map to the same
# users (an instance of another release resumes on the same EFS after a failed upgrade). Packages and the image take
# system IDs one after another from 999 down, so their numbers move whenever a package or the image adds a user;
# ours are in 5000+, which no package, image or person gets. A new user that owns files on EFS gets the next number
# here, kept for good; all are made on every instance, whatever is installed (a user without files costs nothing).
# Users that own nothing on EFS (unbound, dovenull, olefy, clamscan...) keep the package's number: each instance is
# installed from scratch. mysql, postfix, apache and dovecot have the distribution's own fixed IDs (27, 89, 48, 97).
# The packages' users are made as the packages define them; the packages then keep them (systemd-sysusers and
# rspamd's useradd skip a user that exists).
# vmail: all mailboxes
groupadd -g 5000 vmail
useradd -M -d /mnt/mailserver/mail -g 5000 -u 5000 -s /sbin/nologin vmail
# webmail: Roundcube's PHP-FPM pool
groupadd -g 5001 webmail
useradd -M -d /nonexistent -g 5001 -u 5001 -s /sbin/nologin webmail
# dav: the CalDAV server's PHP-FPM pool
groupadd -g 5002 dav
useradd -M -d /nonexistent -g 5002 -u 5002 -s /sbin/nologin dav
# opendkim: the DKIM keys (its group; the package adds it to the mail group)
groupadd -g 5003 opendkim
useradd -M -d /run/opendkim -g 5003 -u 5003 -s /sbin/nologin -c 'OpenDKIM Milter' opendkim
# valkey: Rspamd's learning (/mnt/mailserver/valkey)
groupadd -g 5004 valkey
useradd -M -d /dev/null -g 5004 -u 5004 -s /sbin/nologin -c 'Valkey Database Server' valkey
# _rspamd: Rspamd's settings and statistics (/mnt/mailserver/rspamd)
groupadd -g 5005 _rspamd
useradd -M -d /var/lib/rspamd -g 5005 -u 5005 -s /bin/false -c 'Rspamd user' _rspamd
# clamupdate: ClamAV's signatures (/mnt/mailserver/clamav; the package adds it to virusgroup)
groupadd -g 5006 clamupdate
useradd -M -d /var/lib/clamav -g 5006 -u 5006 -s /sbin/nologin -c 'Clamav database update user' clamupdate
# Installing the base set of packages (AlmaLinux AppStream/BaseOS + EPEL)
dnf install -y epel-release
# EPEL builds for the newest RHEL minor release, and AlmaLinux can be a minor release behind it: the newest
# EPEL packages may then need libraries this OS doesn't have yet (certbot did on AlmaLinux 10.2 vs EPEL 10.3).
# EPEL keeps a branch per minor release, so use the one of this OS. The version is read after the OS update
# (install-start), so a newer AlmaLinux release gets its matching EPEL branch. Whatever follows $releasever in the
# metalink goes (epel-release 10-9 writes epel-$releasever${stream:+s}, which a plain match missed).
os_version=$(. /etc/os-release && echo "$VERSION_ID")
os_major=${os_version%.*}
os_minor=${os_version#*.}
sed -i -E "s/(repo=epel(-debug|-source)?-)\\\$releasever[^&]*&/\1\$releasever.$os_minor\&/" /etc/yum.repos.d/epel.repo
grep -q "repo=epel-\$releasever.$os_minor&" /etc/yum.repos.d/epel.repo ||
  later WARN "EPEL isn't pinned to AlmaLinux $os_version (epel.repo changed): its newest packages may need a newer OS"
# Postfix 3.8.5-11 leaves its queue folder to its tmpfiles rules, which run only at the end of the install, after
# its own install script has looked for the folder ("fatal: chdir(/var/spool/postfix)" in the mail log otherwise)
mkdir -p /var/spool/postfix
dnf install -y php php-cli php-fpm php-mysqlnd php-mbstring php-intl php-xml php-gd php-pecl-zip php-opcache \
  httpd httpd-tools mod_ssl mariadb mariadb-server \
  postfix postfix-mysql dovecot dovecot-mysql dovecot-pigeonhole \
  opendkim opendkim-tools certbot python3-certbot-dns-route53 pwgen python3-boto3 bind-utils mc nftables
#
# The packages of the stack's options come here too, not with their settings below: all of them are there before the
# takeover. The spam filter (stack parameter Antispam):
if [ "$ANTISPAM" = 'ENABLED' ]; then
  # Rspamd (it isn't in AlmaLinux or EPEL): the exact package that comes with this Flashlight release, installed
  # after a check of its signature with the Rspamd signing key of the release; its dependencies come from AlmaLinux
  # and EPEL. Rspamd's own repository isn't used: it keeps only its newest package, its bug-fix releases have
  # changed what Flashlight relies on (the 4.3.0 package didn't create Rspamd's user, 4.3.1 moved the settings of
  # the web interface), and it is a single slow server. A newer Rspamd comes with a Flashlight release, after testing.
  put rspamd.asc /etc/pki/rpm-gpg/RPM-GPG-KEY-rspamd
  rpm --import /etc/pki/rpm-gpg/RPM-GPG-KEY-rspamd
  dnf install -y valkey unbound
  rpm -K $FLASHLIGHT_FILES/$rspamd_rpm | grep -q 'digests signatures OK'
  dnf install -y $FLASHLIGHT_FILES/$rspamd_rpm
  # The macro check: exactly the versions and files (hashes) of olefy-requirements.txt, in an environment of its own
  if python3 -m venv /opt/olefy && /opt/olefy/bin/pip install --quiet --disable-pip-version-check --require-hashes \
       --only-binary=:all: -r $FLASHLIGHT_FILES/olefy-requirements.txt; then
    oletools=1
  else
    later WARN "oletools could not be installed (pip): mail is checked without the macro check"
  fi
fi
# The virus scanner (stack parameter Antivirus, only with the spam filter)
if [ "$ANTISPAM" = 'ENABLED' ] && [ "$ANTIVIRUS" = 'ENABLED' ]; then
  dnf install -y clamav clamd
  # ClamAV's security fixes reach EPEL's branches at different times (1.4.7 in 2026-11 only in the branch of the
  # next AlmaLinux release). Its packages are taken from the next branch when they install as they are: ClamAV's
  # own packages upgraded, nothing else installed or changed. Otherwise, or when there is no next branch (not yet,
  # or no more) or it can't be reached, ClamAV of this OS's branch stays. The plan is checked first (--assumeno).
  next=$os_major.$((os_minor + 1))
  printf '%s\n' "[epel-next]" "name=EPEL $next, ClamAV only (base.sh)" \
    "metalink=https://mirrors.fedoraproject.org/metalink?repo=epel-$next&arch=\$basearch" \
    "includepkgs=clamav*,clamd" "gpgcheck=1" "gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-EPEL-$os_major" \
    "enabled=0" "timeout=20" "retries=2" > /etc/yum.repos.d/epel-next.repo
  # (--assumeno always exits 1)
  plan=$(LC_ALL=C dnf --enablerepo=epel-next --assumeno upgrade 'clamav*' clamd 2>&1) || true
  # the plan's table (after its second ==== line): only an "Upgrading:" section, every package in it ClamAV's
  only_clamav=$(awk '/^Transaction Summary/ {t = 0} t && /^[A-Z].*:$/ && $0 != "Upgrading:" {bad = 1}
    t && /^ [^ ]/ {n++; if ($1 !~ /^(clamav|clamd)/) bad = 1} /^=+$/ {if (++s == 2) t = 1}
    END {print (n && !bad) ? "yes" : "no"}' <<< "$plan")
  if grep -q '^Error: Failed to download metadata' <<< "$plan"; then
    echo "base.sh: no EPEL $next (or it can't be reached), ClamAV of EPEL $os_version stays"
  elif grep -q '^Nothing to do' <<< "$plan"; then
    echo "base.sh: EPEL $next has no newer ClamAV"
  elif [ "$only_clamav" = yes ]; then
    dnf --enablerepo=epel-next -y upgrade 'clamav*' clamd ||
      later WARN "ClamAV of EPEL $next didn't install, $(rpm -q --qf '%{VERSION}' clamav) kept"
  else
    echo "$plan"
    later WARN "ClamAV of EPEL $next needs other packages (install log), $(rpm -q --qf '%{VERSION}' clamav) of EPEL $os_version kept"
  fi
  rm -f /etc/yum.repos.d/epel-next.repo
fi
# fail2ban (stack parameter Fail2ban). fail2ban-server only: the fail2ban meta package would also pull in firewalld
if [ "$FAIL2BAN" = 'ENABLED' ]; then dnf install -y fail2ban-server; fi
#
# Quiet logs: each step below removes a warning that would otherwise appear at every boot
# - chrony: IPv4 only (IPv6 is off, and its command socket on ::1 fails)
if [ -f /etc/sysconfig/chronyd ]; then sed -i 's/^OPTIONS="\(.*\)"$/OPTIONS="\1 -4"/' /etc/sysconfig/chronyd; fi
# - chrony's folders belong to root in the image, so chronyd can't save its clock drift (an error every hour)
if id chrony > /dev/null 2>&1; then chown chrony:chrony /var/lib/chrony /var/log/chrony; fi
# - rpcbind and rpc.statd serve NFSv3 only (EFS is mounted with NFSv4); they also fail on IPv6 sockets
systemctl mask rpcbind.service rpcbind.socket rpc-statd.service rpc-statd-notify.service
# - NFSv4 ID mapping domain (EFS maps users by number; without it the default is reported at every mount)
sed -i 's/^#Domain = .*/Domain = localdomain/' /etc/idmapd.conf
# - the logrotate rule of sssd-common (sssd itself isn't installed) rotates as user sssd, which can't read the
#   root-owned log folder
if id sssd > /dev/null 2>&1 && [ -d /var/log/sssd ]; then chown sssd:sssd /var/log/sssd; fi
# - the tmpfiles rules of httpd, mariadb and postfix create folders where we keep links to EFS (/var/www,
#   /var/lib/mysql, the mail queue /var/spool/postfix): the same rules without those lines (a file in
#   /etc/tmpfiles.d replaces the package's one of the same name). They run before EFS is mounted, and would report
#   the links as broken. Postfix's rules are all about its queue (since 3.8.5-11), so its file ends up empty.
grep -vE '^d /var/www( |/)' /usr/lib/tmpfiles.d/httpd.conf > /etc/tmpfiles.d/httpd.conf
grep -vE '^d /var/lib/mysql ' /usr/lib/tmpfiles.d/mariadb.conf > /etc/tmpfiles.d/mariadb.conf
if [ -f /usr/lib/tmpfiles.d/postfix.conf ]; then
  grep -vE '^[a-zA-Z] /var/spool/postfix( |/|$)' /usr/lib/tmpfiles.d/postfix.conf > /etc/tmpfiles.d/postfix.conf || true
fi
# - the boot image (initramfs) of the AlmaLinux cloud image has NFS support, which starts rpcbind, rpc.statd and
#   rpc.idmapd early in the boot with their own warnings. The root file system is on EBS and EFS is mounted after
#   the boot, so it is left out; the image of the kernel this instance boots next is rebuilt (about 45 seconds)
printf '%s\n' "# Flashlight: no NFS in the boot image (root is on EBS; EFS is mounted after the boot)" \
  'omit_dracutmodules+=" nfs "' > /etc/dracut.conf.d/flashlight-no-nfs.conf
dracut -f --kver "$(grubby --default-kernel | sed 's|^/boot/vmlinuz-||')"
#
# Instance metadata (IMDS, 169.254.169.254) for root only. It hands out the instance role's AWS credentials and the
# UserData with the stack's parameters to any local process that asks; a broken-into web application (they run
# as apache or webmail) would get the server's rights in AWS: DNS records, the Elastic IP, replacing the instance.
# Everything of ours that needs it runs as root: the AWS CLI, boto3 scripts, certbot, the EFS mount helper, cron
# jobs. A service that isn't root and needs AWS access would fail here with a refused connection.
# (nftables.service loads the file at every boot; fail2ban keeps its own tables next to it)
printf '%s\n' "# Flashlight: instance metadata for root only (base.sh). DON'T EDIT: rewritten at every install." \
  'table inet flashlight_imds {' '  chain output {' '    type filter hook output priority 0; policy accept;' \
  '    ip daddr 169.254.169.254 meta skuid != 0 reject' '  }' '}' > /etc/nftables/flashlight-imds.nft
echo 'include "/etc/nftables/flashlight-imds.nft"' >> /etc/sysconfig/nftables.conf
#
# Webmail's network access, for the webmail user only (Roundcube's PHP-FPM pool). Roundcube needs IMAP (143),
# sending (587), ManageSieve (4190) and the CalDAV server of its calendar (8008) on the server itself (its
# database is a unix socket, which nftables doesn't see). The rest is refused: a broken-into Roundcube can't reach
# port 25, the Rspamd controller or Valkey (no password from the server itself), nor the internet.
# The admin's exceptions (etc/nftables/webmail.nft on EFS, see INSTALL.md) go in before the reject. nftables
# loads at boot, before EFS is mounted, so webmail-firewall copies them to the instance, only after nft checked
# them (a broken file would stop every rule from loading at the next boot, the IMDS rule included). The rule file
# starts by deleting its table, so it reloads alone, at once, without touching the other tables (fail2ban's).
printf '%s\n' "# Flashlight: webmail's network access (base.sh). DON'T EDIT: rewritten on every new instance;" \
  "# your exceptions go to /mnt/mailserver/etc/nftables/webmail.nft (then run: sudo /usr/local/sbin/webmail-firewall)" \
  'table inet flashlight_webmail' 'delete table inet flashlight_webmail' \
  'table inet flashlight_webmail {' '  chain output {' '    type filter hook output priority 0; policy accept;' \
  '    meta skuid webmail ip daddr 127.0.0.1 tcp dport { 143, 587, 4190, 8008 } accept' \
  '    include "/etc/nftables/flashlight-webmail-custom.nft"' '    meta skuid webmail reject' '  }' '}' \
  > /etc/nftables/flashlight-webmail.nft
: > /etc/nftables/flashlight-webmail-custom.nft
cat > /usr/local/sbin/webmail-firewall <<'EOF'
#!/bin/bash
# Flashlight (base.sh; rewritten on every new instance): loads webmail's network rule with the admin's exceptions
# from /mnt/mailserver/etc/nftables/webmail.nft. The exceptions are checked first; if nft finds an error, it is
# shown and nothing changes (the rules that run now stay, and so does the copy loaded at boot).
dir=/etc/nftables
cp /mnt/mailserver/etc/nftables/webmail.nft $dir/flashlight-webmail-custom.nft.new || exit 1
sed 's|flashlight-webmail-custom\.nft"|flashlight-webmail-custom.nft.new"|' $dir/flashlight-webmail.nft \
  > $dir/flashlight-webmail-check.nft
if nft -c -f $dir/flashlight-webmail-check.nft; then
  rm -f $dir/flashlight-webmail-check.nft
  mv $dir/flashlight-webmail-custom.nft.new $dir/flashlight-webmail-custom.nft
  nft -f $dir/flashlight-webmail.nft && echo "webmail-firewall: loaded"
else
  rm -f $dir/flashlight-webmail-check.nft $dir/flashlight-webmail-custom.nft.new
  echo "webmail-firewall: error in /mnt/mailserver/etc/nftables/webmail.nft (above), nothing changed" >&2
  exit 1
fi
EOF
chmod 755 /usr/local/sbin/webmail-firewall
echo 'include "/etc/nftables/flashlight-webmail.nft"' >> /etc/sysconfig/nftables.conf
systemctl enable --now nftables
# The CalDAV server's network access, for the dav user (its PHP-FPM pool): only IMAP on the server itself, where it
# checks the users' passwords, and the sending port (587), where it sends meeting letters to people outside with
# the user's own sign-in (its database is a unix socket); nothing else, the internet included
printf '%s\n' "# Flashlight: the CalDAV server's network access (base.sh). DON'T EDIT: rewritten on every new instance." \
  'table inet flashlight_dav' 'delete table inet flashlight_dav' \
  'table inet flashlight_dav {' '  chain output {' '    type filter hook output priority 0; policy accept;' \
  '    meta skuid dav ip daddr 127.0.0.1 tcp dport { 143, 587 } accept' '    meta skuid dav reject' '  }' '}' \
  > /etc/nftables/flashlight-dav.nft
echo 'include "/etc/nftables/flashlight-dav.nft"' >> /etc/sysconfig/nftables.conf
nft -f /etc/nftables/flashlight-dav.nft
#
# Swap: a cushion for short memory peaks (ClamAV holds two copies of its database while it loads new signatures,
# for example), so the kernel doesn't stop a service when memory runs out for a moment; the server slows down
# instead (if that happens often, it needs a bigger instance type). Idle mail connections are what goes out first.
# Half the memory, at most 4 GB: 2 GB of memory -> 1 GB of swap, 4 -> 2, 8 and more -> 4. Besides it the disk keeps
# 1.5 GB free; the template's rules ask for a big enough disk, and if the swap still doesn't fit, it is made
# smaller (or none) with a WARN line in instance.log. The disk is encrypted, so whatever goes to swap is too.
mem_mb=$(awk '/^MemTotal/ {print int($2 / 1024)}' /proc/meminfo)
# (memory rounded to whole GB, as the instance types are sold, then halved)
swap_mb=$(( (mem_mb + 512) / 1024 * 512 ))
if [ $swap_mb -gt 4096 ]; then swap_mb=4096; fi
fit_mb=$(( $(df -m --output=avail / | tail -1) - 1536 ))
if [ $fit_mb -lt $swap_mb ]; then
  later WARN "swap: only $(( fit_mb > 0 ? fit_mb : 0 )) of $swap_mb MB fit on the disk, choose a bigger DiskVolumeSize"
  swap_mb=$(( fit_mb > 0 ? fit_mb / 256 * 256 : 0 ))
fi
if [ $swap_mb -ge 256 ]; then
  dd if=/dev/zero of=/swapfile bs=1M count=$swap_mb status=none
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  echo '/swapfile none swap defaults 0 0' >> /etc/fstab
fi
# swap only under real memory pressure
echo 'vm.swappiness = 10' > /etc/sysctl.d/90-flashlight-swap.conf
sysctl -p /etc/sysctl.d/90-flashlight-swap.conf
#
# Every IMAP connection waiting in IDLE uses an inotify instance of the vmail user: the kernel's default of 128
# was exceeded at ~1000 connections in load tests, and Dovecot then falls back to checking the folders by timer.
# The kernel spends memory on these only for what is in use.
printf '%s\n' 'fs.inotify.max_user_instances = 8192' 'fs.inotify.max_user_watches = 524288' \
  > /etc/sysctl.d/90-flashlight-inotify.conf
sysctl -p /etc/sysctl.d/90-flashlight-inotify.conf
#
# The virus signatures (stack parameter Antivirus), if the EFS doesn't have them yet, as the scanner has just been switched
# on: 100+ MB, onto the instance's disk for now. Not before the swap is there: checking them takes about 1 GB of memory.
# clamd doesn't start without them, so if they can't be had, the install ends here. If the EFS has them, nothing is
# downloaded: clamav-freshclam updates them once the services run, and clamd takes the new ones by itself.
if [ "$ANTISPAM" = 'ENABLED' ] && [ "$ANTIVIRUS" = 'ENABLED' ] && ! signatures /mnt/mailserver/clamav; then get_signatures; fi
#
# ---------------------------------------------------------------------------------------------------------------------
# The programs' settings: what lies on the instance's own disk. The server in service still works, so nothing here touches
# the EFS. What does need the EFS comes after the takeover, program by program: the passwords (root/secrets), the admin's own
# settings files, the data. They may still change until then, and a first install has none yet
#
# MariaDB. The package's config stays as it is (/etc/my.cnf.d); our settings are in flashlight.cnf, rewritten at every install
# All clients are local (unix socket), so don't listen on the network. log_warnings 1 instead of MariaDB's
# default 2: Postfix's proxymap ends its database connections without a goodbye when it exits (after 100
# clients, as every Postfix process), and level 2 logs each of them as "Aborted connection" (dozens an hour
# under load). Real errors and warnings are still logged; set 2 in custom.cnf to see these again.
printf '%s\n' "# Flashlight's MariaDB settings. DON'T EDIT: rewritten at every install from the Flashlight release." \
  "# Your own settings go to /mnt/mailserver/etc/mariadb/custom.cnf (zz-custom.cnf here, read last)." \
  "[mysqld]" "bind-address = 127.0.0.1" "log_warnings = 1" > /etc/my.cnf.d/flashlight.cnf
efs_unit mariadb
# (variables the package's unit uses without setting them; reported at every start)
unit_env mariadb "MYSQLD_OPTS= _WSREP_NEW_CLUSTER="
# if memory runs out anyway, the kernel stops other processes first (Rspamd and the PHP workers come back by
# themselves; without the database, logins and mail lookups fail)
printf '[Service]\nOOMScoreAdjust=-500\n' > /etc/systemd/system/mariadb.service.d/oom.conf
# the package restarts it only after a crash signal (on-abort); an exit on an error (the locks of its files still taken
# after a forced restart of the server, for example) left it stopped and the server without logins
restart_unit mariadb
# Its log can fill the disk within minutes: a MariaDB that has lost the locks of its files writes hundreds of MB a minute
# (docs/ARCHITECTURE.md, "Data on EFS"), and logrotate looks once a day. So before each start of MariaDB a log over 500 MB
# is cut to its last megabyte. "-": whatever goes wrong with that, MariaDB starts; "+": as root
# (On a full disk this start still fails: systemd has made no private /tmp for it. Its next try, 30 seconds later, works)
cat > /usr/local/sbin/mariadb-log-trim <<'EOF'
#!/bin/bash
# Flashlight (base.sh; rewritten on every new instance), run by systemd before each start of MariaDB: a mariadb.log over
# 500 MB is cut to its last megabyte. That needs no room, so it works on a full disk too: the last megabyte is copied over
# the beginning of the file, then the rest is cut off.
log=/var/log/mariadb/mariadb.log
size=$(stat -c %s $log 2> /dev/null) && [ "$size" -gt $((500 * 1024 * 1024)) ] || exit 0
tail -c 1M $log | dd of=$log conv=notrunc status=none && truncate -s 1M $log &&
  echo "$log had $((size / 1024 / 1024)) MB: only its last megabyte is kept"
EOF
chmod 755 /usr/local/sbin/mariadb-log-trim
printf '[Service]\nExecStartPre=-+/usr/bin/timeout -k 5 60 /usr/local/sbin/mariadb-log-trim\n' \
  > /etc/systemd/system/mariadb.service.d/log.conf
# Stopping it takes a minute at most. A MariaDB that has lost the locks of its files doesn't end by itself (measured: it ran
# for 65 minutes more, until it was killed), and mail stands still as long as something waits for that: a replacement, the
# takeover by a new instance, a restart of the server. The package's own limit, 5 minutes, doesn't help: MariaDB may ask
# systemd for more time while it ends (EXTEND_TIMEOUT_USEC), and SendSIGKILL=no forbids systemd to use force. So a script of
# ours stops it. systemd's limit is there for the rest: a stop while MariaDB is still starting, when ExecStop isn't run. That
# one isn't firm: MariaDB's requests for more time put it off too.
# (The notice of a Spot interruption comes 2 minutes before the end: all of this has to fit)
cat > /usr/local/sbin/mariadb-stop <<'EOF'
#!/bin/bash
# Flashlight (base.sh; rewritten on every new instance), run by systemd to stop MariaDB: asks it to end, which takes
# seconds, and after a minute ends it by force. No data are lost by that: MariaDB recovers at its next start, as after a
# power failure.
# usage: mariadb-stop PID (without a PID it has ended already)
pid=$1
[ -n "$pid" ] || exit 0
# ended SECONDS: does it end within this time?
ended() {
  local try
  for ((try = 0; try < $1 * 5; try++)); do
    kill -0 $pid 2> /dev/null || return 0
    sleep 0.2
  done
  return 1
}
kill -TERM $pid 2> /dev/null
ended 60 && exit 0
kill -KILL $pid 2> /dev/null
if ended 5; then
  text="MariaDB didn't stop within a minute and was ended by force. No data are lost: it recovers at its next start"
else
  text="MariaDB didn't stop within a minute, and force doesn't end it either, as long as the EFS doesn't answer"
fi
echo "$text"
# (the event log is on the EFS, which may not answer)
timeout -s KILL 5 /usr/local/sbin/instance-log WARN "$text" > /dev/null
exit 0
EOF
chmod 755 /usr/local/sbin/mariadb-stop
printf '%s\n' '[Service]' 'ExecStop=-+/usr/local/sbin/mariadb-stop $MAINPID' 'TimeoutStopSec=90' 'SendSIGKILL=yes' \
  > /etc/systemd/system/mariadb.service.d/stop.conf
systemctl daemon-reload
at_boot mariadb
#
# Postfix. The package's own files stay in /etc/postfix (dynamicmaps.cf, for one, registers the lmdb and mysql table types);
# our main.cf and master.cf come from the release at every install. The admin's own main.cf settings are applied over ours
# after the takeover (main.local.cf on EFS)
put main.cf /etc/postfix
put master.cf /etc/postfix
# milters: the Rspamd spam check first (stack parameter Antispam), then the OpenDKIM signature
milters="inet:127.0.0.1:8891"
[ "$ANTISPAM" = 'ENABLED' ] && milters="inet:127.0.0.1:11332, $milters"
sed -i "s/{MainDomain}/$(echo "$DOMAIN_NAMES" | cut -d',' -f 1)/; s/{MailDomain}/$MAIL_DOMAIN/; \
  s/{SmtpdMilters}/$milters/" /etc/postfix/main.cf
restart_unit postfix
# its lookups go to the PostfixAdmin database; with the spam filter it also waits for Rspamd (and Rspamd for the
# virus scanner), so mail isn't taken before it can be checked. Ordering only: if Rspamd fails, Postfix still starts
postfix_after="mariadb.service"
[ "$ANTISPAM" = 'ENABLED' ] && postfix_after="$postfix_after rspamd.service"
start_after postfix $postfix_after
at_boot postfix
#
# Dovecot. Our dovecot.conf comes from the release at every install (the package's own config isn't used); it includes the
# admin's settings on EFS (custom.conf) at its end
# (the package's folder goes, with its config: only our files are to be in there)
rm -rf /etc/dovecot
mkdir /etc/dovecot
put dovecot.conf /etc/dovecot
# DH parameters for ssl_dh: the standard ffdhe2048 group (written out at once, nothing is computed)
openssl genpkey -genparam -algorithm DH -pkeyopt group:ffdhe2048 -out /etc/dovecot/dh.pem
# With fail2ban (Fail2ban=ENABLED) fail2ban guards the logins, and Dovecot's own slow-down after failed logins is
# off: Dovecot counts failures per address, so one old password on a phone slowed every login (webmail most: it signs
# in at every click) of an office behind one address, which fail2ban's ignoreip leaves alone. With mode 0 Dovecot
# doesn't make the socket of its penalty counter, and the auth process runs without the penalty. A socket left from
# a running Dovecot would make auth log an error and wait 5 s at its start, hence the rm. Without fail2ban it stays on.
if [ "$FAIL2BAN" = 'ENABLED' ]; then
  cat > /etc/dovecot/flashlight-penalty.conf <<'EOF'
# Flashlight: fail2ban guards the logins (stack parameter Fail2ban=ENABLED), so Dovecot's own slow-down after
# failed logins is off. DON'T EDIT: base.sh rewrites it at every install.
service anvil {
  unix_listener anvil-auth-penalty {
    mode = 0
  }
}
EOF
  rm -f /run/dovecot/anvil-auth-penalty
fi
# Mail that Rspamd marked as spam goes to the Junk folder; "stop" also keeps the user's own filters (vacation
# replies, for one) away from it. Without Antispam no message is marked, and the script does nothing.
mkdir /etc/dovecot/sieve
cat > /etc/dovecot/sieve/spam-to-junk.sieve <<'EOF'
require ["fileinto", "mailbox"];
if header :is "X-Spam" "Yes" {
  fileinto :create "Junk";
  stop;
}
EOF
# compiled now: Dovecot delivers as vmail, which can't write the compiled script next to it. An empty config:
# compiling needs no users or mail folders (with ours, sievec looks up root in the not yet configured userdb)
sievec -c /dev/null /etc/dovecot/sieve/spam-to-junk.sieve
# A letter about a meeting from someone outside (iMIP: an invitation, its change or cancellation, an answer) is handed
# to the CalDAV server, which puts it into the calendar if the letter is genuine and the admin's settings let it
# (FlashlightLetters in caldav-server.php). The letter is delivered as always, also if the hand-over fails. The
# key is written with the CalDAV server's config.
mkdir /etc/dovecot/sieve/bin
cat > /etc/dovecot/sieve/imip.sieve <<'EOF'
require ["mime", "copy", "vnd.dovecot.pipe"];
if header :mime :anychild :contains "Content-Type" "text/calendar" {
  pipe :copy :try "imip";
}
EOF
cat > /etc/dovecot/sieve/bin/imip <<'EOF'
#!/bin/sh
# Flashlight: hands a letter about a meeting to the CalDAV server:
#   imip                 a delivered one (Dovecot; $USER: the mailbox)
#   imip sent <address>  a user's answer to an invitation, on its way out (Postfix, master.cf). Ten seconds later: an answer
#                        given in the webmail or on a phone is in the calendar by then, and nothing is left to do
path="imip/$USER"
if [ "$1" = sent ]; then
  path=imip-sent
  sleep 10
fi
curl -s -o /dev/null -m 20 -H "X-Flashlight-Key: $(cat /etc/dovecot/sieve/imip.key)" -H 'Content-Type: message/rfc822' \
  -H "X-Flashlight-Sender: $2" --data-binary @- "http://127.0.0.1:8008/dav/$path"
exit 0
EOF
chmod 755 /etc/dovecot/sieve/bin/imip
printf '%s\n' 'plugin {' '  sieve_plugins = sieve_extprograms' '  sieve_global_extensions = +vnd.dovecot.pipe' '}' \
  > /root/sievec.conf
sievec -c /root/sievec.conf /etc/dovecot/sieve/imip.sieve
rm /root/sievec.conf
# the places dovecot.conf reserves for Flashlight's future scripts (sieve_before3-10): a script that does nothing
echo '# Flashlight: holds a reserved place in the order of the global scripts (dovecot.conf)' \
  > /etc/dovecot/sieve/reserved.sieve
sievec -c /dev/null /etc/dovecot/sieve/reserved.sieve
imap_sieve=""
[ "$ANTISPAM" = 'ENABLED' ] && imap_sieve=" imap_sieve"
# IMAP connections the memory holds: ~2 MB each (1.5-1.6 MB measured in load tests), after the services (about
# 1.5 GB, 2.5 GB with ClamAV; its second copy while loading new signatures goes to swap) and 512 MB left for the
# page cache. Never below Dovecot's default of 1024: 2-4 GB servers keep it (too many connections there means
# swapping, which is better than refused mail programs); 8 GB with ClamAV gets ~2350, 16 GB ~6350.
services_mb=1536
[ "$ANTIVIRUS" = 'ENABLED' ] && services_mb=2560
imap_limit=$(( (mem_mb - services_mb - 512) / 2 ))
[ $imap_limit -lt 1024 ] && imap_limit=1024
sed -i "s/{MainDomain}/$(echo "$DOMAIN_NAMES" | cut -d',' -f 1)/; s/{MailDomain}/$MAIL_DOMAIN/; s/{ImapSievePlugin}/$imap_sieve/" \
  /etc/dovecot/dovecot.conf
sed -i "s/{ImapProcessLimit}/$imap_limit/; s/{ServiceClientLimit}/$(( imap_limit + 1000 ))/g" /etc/dovecot/dovecot.conf
efs_unit dovecot
restart_unit dovecot
# logins are checked against the PostfixAdmin database
start_after dovecot mariadb.service
at_boot dovecot
#
# PHP settings, rewritten at every install (the package's php.ini stays untouched):
# time zone, and attachments up to the 25 MB message limit of Postfix (an 18 MB file is about 25 MB once encoded).
# The two PHP-FPM pools share one opcache: without validate_permission, Roundcube's pool could include a script of
# the admin site from the cache (PostfixAdmin's config with the database password, tested) that it can't read
cat > /etc/php.d/99-flashlight.ini <<EOF
date.timezone = $TIMEZONE
upload_max_filesize = 18M
post_max_size = 25M
opcache.validate_permission = 1
EOF
#
# Apache. The package's own config (httpd.conf, ssl.conf, modules) stays, so it always matches the installed Apache. Our
# sites (sites.conf) come from the release at every install; they include the admin's own settings on EFS
put sites.conf /etc/httpd/conf.d/sites.conf
sed -i "s/{AdminEmail}/$ADMIN_EMAIL/g; s/{AdminDomain}/$ADMIN_DOMAIN/g; s/{MailDomain}/$MAIL_DOMAIN/g" \
  /etc/httpd/conf.d/sites.conf
# a self-signed certificate for "localhost", for the catch-all HTTPS site of sites.conf that refuses requests to
# other names (with our real certificate, Apache warns that it doesn't match "localhost")
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj /CN=localhost -addext subjectAltName=DNS:localhost \
  -addext basicConstraints=critical,CA:FALSE \
  -keyout /etc/pki/tls/private/flashlight-localhost.key -out /etc/pki/tls/certs/flashlight-localhost.crt
chmod 600 /etc/pki/tls/private/flashlight-localhost.key
# the package loads every load balancer method (00-proxy.conf), but no balancer is used here (only proxy_fcgi to
# PHP-FPM and proxy_http to the Rspamd web interface); without mod_heartmonitor, the heartbeat method logs
# "AH02282: No slotmem from mod_heartmonitor" at every start
sed -i 's/^LoadModule lbmethod_heartbeat_module/#&/' /etc/httpd/conf.modules.d/00-proxy.conf
#
# PHP-FPM pools (local files, rewritten at every install). Roundcube runs in its own pool as the webmail user, so a
# hole in Roundcube doesn't reach the admin site's configs (PostfixAdmin's database of all mailboxes); only Apache
# can connect to its socket, and the admin site's pool (www, the package's) refuses the webmail user. Processes
# are started on demand and exit when idle, so a pool reserves no memory: max_children is only its ceiling.
# Webmail: sized by memory, about 10 PHP processes per 2 GB (the package default of up to 50 could run a small
# server out of memory). Its PHP errors go to Roundcube's errors.log on EFS, where Roundcube sends them anyway
# (the webmail user can't write to /var/log/php-fpm). The admin site: 3, a few admins at a time.
php_children=$(awk '/^MemTotal/ {n = int($2 / 1024 / 200); print (n < 5 ? 5 : n)}' /proc/meminfo)
cat > /etc/php-fpm.d/webmail.conf <<EOF
; Flashlight: Roundcube's pool. DON'T EDIT: rewritten at every install from the Flashlight release.
[webmail]
user = webmail
group = webmail
listen = /run/php-fpm/webmail.sock
listen.acl_users = apache
pm = ondemand
pm.max_children = $php_children
php_admin_flag[log_errors] = on
php_value[error_log] = /var/www/webmail/logs/errors.log
EOF
# The CalDAV server (calendars of the webmail and of mail programs and phones) in its own pool as the dav user: it
# reads its config and database only, and the other pools' files stay closed to it. Sized like webmail's.
cat > /etc/php-fpm.d/dav.conf <<EOF
; Flashlight: the CalDAV server's pool. DON'T EDIT: rewritten at every install from the Flashlight release.
[dav]
user = dav
group = dav
listen = /run/php-fpm/dav.sock
listen.acl_users = apache
pm = ondemand
pm.max_children = $php_children
php_admin_flag[log_errors] = on
php_value[error_log] = /var/www/dav/logs/errors.log
EOF
sed -i "s/^pm = .*/pm = ondemand/; s/^pm.max_children = .*/pm.max_children = 3/" /etc/php-fpm.d/www.conf
efs_unit httpd
efs_unit php-fpm
restart_unit httpd
restart_unit php-fpm
unit_env httpd "OPTIONS="
# the web applications use the database; Apache passes their requests to PHP-FPM
start_after php-fpm mariadb.service
start_after httpd php-fpm.service
at_boot httpd
#
# The calendar's programs: Kolab's plugins for Roundcube (built with our patches, build/calendar.md), the "Colleagues" address
# book of the user's domain (domain_directory), and Flashlight's own CalDAV server (SabreDAV). They lie on the EFS with the
# webmail, but come from the release and hold no user data. Here they are put together on the instance's disk, so that after
# the takeover only what differs is written (same_files): unpacking all of it on the EFS took 38 seconds of every install
mkdir -p $cal_files/plugins/domain_directory $cal_files/plugins/client_address $cal_files/dav
tar xzf $FLASHLIGHT_FILES/$cal_tar -C $cal_files/plugins --no-same-owner
put domain_directory.php $cal_files/plugins/domain_directory/
put domain_directory_book.php $cal_files/plugins/domain_directory/
# tells Dovecot the address of the person signing in to the webmail (login_trusted_networks in dovecot.conf)
put client_address.php $cal_files/plugins/client_address/
# the plugins' settings: their own defaults, then ours (which include the admin's custom.inc.php again at the end,
# as a plugin's config is read after Roundcube's)
for p in calendar libkolab; do
  dir=$cal_files/plugins/$p
  { cat $dir/config.inc.php.dist; tail -n +2 $FLASHLIGHT_FILES/$p-config.inc.php; } > $dir/config.inc.php
done
tar xzf $FLASHLIGHT_FILES/$dav_tar -C $cal_files/dav --no-same-owner
put caldav-server.php $cal_files/dav/
#
# Spam filtering (stack parameter Antispam): Rspamd checks incoming mail as the first Postfix milter (main.cf);
# spam gets an "X-Spam: Yes" header and goes to Junk (Dovecot's sieve_before), obvious spam is rejected. Valkey
# (Redis) keeps what Rspamd learns, on EFS; Unbound is Rspamd's own DNS resolver (blocklists refuse queries that
# come through the big shared resolvers, AWS's included). Our settings in /etc/rspamd/local.d are rewritten at
# every install; the admin's own live on EFS in /mnt/mailserver/etc/rspamd/override.d, and are read after ours.
rspamd_after=""
if [ "$ANTISPAM" = 'ENABLED' ]; then
  # Valkey: its data are on EFS, so learned spam survives instance replacements
  sed -i 's|^dir .*|dir /mnt/mailserver/valkey|' /etc/valkey/valkey.conf
  # IPv4 only: IPv6 is off, and the package's optional ::1 logs a bind warning at every start
  sed -i 's|^bind .*|bind 127.0.0.1|' /etc/valkey/valkey.conf
  # Memory cap. At the cap Valkey drops first the keys that expire soonest (volatile-ttl); keys without an expiry
  # are never dropped. Expiring: rate limit counters, caches, and Bayes words that are rare or common
  # to spam and ham (bayes_expiry, see classifier-bayes.conf below); without an expiry: the Bayes words that
  # clearly mark spam or ham, and the Bayes counters. valkey-check warns at 85% of the cap.
  printf '%s\n' "# Flashlight: memory cap; at the cap the keys that expire soonest go first" "maxmemory 256mb" \
    "maxmemory-policy volatile-ttl" "# written to disk at most 5 minutes after a change, and when it stops" \
    "save 300 1 60 10000" >> /etc/valkey/valkey.conf
  #
  # Our Rspamd settings (rspamd_conf)
  # (task_timeout: the most one message's checks may take, so a slow answer, of a virus scanner on a big attachment
  # say, isn't cut off; a usual message takes milliseconds. The settings changed in the web interface, the
  # statistics and the graphs live on EFS, so they survive instance replacements.)
  rspamd_conf options.inc 'dns { nameserver = ["127.0.0.1:53"]; }' "task_timeout = 60s;" \
    'dynamic_conf = "/mnt/mailserver/rspamd/rspamd_dynamic";' 'rrd = "/mnt/mailserver/rspamd/rspamd.rrd";' \
    'stats_file = "/mnt/mailserver/rspamd/stats.ucl";'
  # The settings changed in the web interface (dynconf, from Rspamd 4.3.1; its default file is on the instance's
  # disk). The older file above (dynamic_conf) is imported into it once and renamed to rspamd_dynamic.imported.
  rspamd_conf dynconf.conf 'path = "/mnt/mailserver/rspamd/rspamd_dynconf.json";'
  rspamd_conf redis.conf 'servers = "127.0.0.1:6379";'
  # no greylisting: it delays legitimate mail by minutes or hours (the sender retries later)
  rspamd_conf actions.conf "reject = 15;" "add_header = 6;" "greylist = null;"
  rspamd_conf greylist.conf "enabled = false;"
  # Mail sent by logged-in users: 30 messages an hour and 300 a day per user to the outside. Each is a bucket: 30
  # (300) messages can go in a row, then it refills at that rate, so the first hour allows about 60 and the first day
  # 600 (a spam bot on a stolen mailbox hits this within minutes; outbound-alert tells the admin); over it, a
  # temporary refusal. Mail to the user's own domain only has limits of its own, 200 and 1000: the webmail sends a
  # letter to each participant of a meeting. The selectors user_outside and user_inside are Flashlight's
  # (flashlight.lua). skip_recipients: count messages, not recipients (those are limited per message in Postfix).
  # The admin can change the numbers in override.d/ratelimit.conf. Their mail gets no spam header: it is sent as it
  # is, or refused from 15 points.
  put flashlight.lua /etc/rspamd/lua.local.d/
  chmod 644 /etc/rspamd/lua.local.d/flashlight.lua
  rspamd_conf ratelimit.conf "rates {" "  # to people outside the user's mail domain" \
    "  user_hour {" '    selector = "user_outside";' \
    '    bucket = { burst = 30; rate = "30 / 1h"; skip_recipients = true; }' "  }" \
    "  user_day {" '    selector = "user_outside";' \
    '    bucket = { burst = 300; rate = "300 / 1d"; skip_recipients = true; }' "  }" \
    "  # to colleagues only (the user's own mail domain)" \
    "  inside_hour {" '    selector = "user_inside";' \
    '    bucket = { burst = 200; rate = "200 / 1h"; skip_recipients = true; }' "  }" \
    "  inside_day {" '    selector = "user_inside";' \
    '    bucket = { burst = 1000; rate = "1000 / 1d"; skip_recipients = true; }' "  }" "}"
  rspamd_conf settings.conf "outbound {" "  authenticated = true;" '  apply { actions { "add header" = null; } }' "}"
  # the Bayes filter also learns by itself from mail that scores very high or very low. expire turns on
  # bayes_expiry (without it the learned words never expire). Its cycle gives a rare word 180 days; if by then the
  # word clearly marks spam or ham (seen more often than average, over 3/4 in one of them), a later cycle keeps it
  # for good, otherwise it is deleted. Words common to spam and ham go after 10 days. A shorter expire
  # takes effect by itself; a longer one needs "expire = -1" for one full expiry cycle first (Rspamd docs).
  rspamd_conf classifier-bayes.conf "autolearn = true;" "expire = 15552000;"
  rspamd_conf milter_headers.conf 'use = ["authentication-results", "x-spamd-bar"];'
  # OpenDKIM signs our mail
  rspamd_conf dkim_signing.conf "enabled = false;"
  # its workers take messages only as data over the network (Postfix sends them so), not as paths to files or
  # shared memory, which Rspamd warns is unsafe on a TCP listener
  # (the controller, with the web interface's password, is set up further down)
  rspamd_conf worker-normal.inc "allow_file_and_shm_inputs = false;"
  # (the proxy waits for a message's checks longer than task_timeout)
  rspamd_conf worker-proxy.inc "allow_file_and_shm_inputs = false;" "timeout = 120s;"
  rspamd_conf arc.conf "enabled = false;"
  # Junk to addresses that forward outside (off unless the admin turns it on, INSTALL "The spam filter"): mail to an
  # address on forwarding-list's list that would go to Junk is refused instead, whatever the Junk threshold is
  # (require_action), so Junk isn't forwarded to the outside mailbox. An empty list changes nothing.
  multimap=("FORWARDING_RCPT {" '  type = "rcpt";' '  map = "/mnt/mailserver/rspamd/forwarding.map";' \
    "  score = 0.0;" '  description = "Recipient forwards outside (forwarding-list)";' "}")
  force_actions=("  FORWARDING_JUNK_REJECT {" '    action = "reject";' '    expression = "FORWARDING_RCPT";' \
    '    require_action = ["add header", "rewrite subject"];' \
    '    message = "Looks like spam, and this address forwards mail elsewhere, so it is not accepted";' "  }")
  # Attachments of risky file types (stack parameter AttachmentPolicy). Score: Rspamd's own rules only add points
  # (mime_types). Gmail: mail with an attachment of a type Gmail blocks is rejected, also when the file is inside an
  # archive (multimap finds it, force_actions rejects with a message to the sender), and encrypted archives, archives
  # inside archives and those whose list of files can't be read (crafted to hide it, or damaged) go at least to Junk.
  # Strict: Gmail plus more Windows code types from Outlook's list.
  # The lists come with the release (attachments-*.map, sources in their headers).
  rm -f /etc/rspamd/local.d/maps.d/attachments-*.map
  if [ -n "$attachment_lists" ]; then
    mkdir -p /etc/rspamd/local.d/maps.d
    maps=""
    for list in $attachment_lists; do
      put attachments-$list.map /etc/rspamd/local.d/maps.d/
      maps="$maps${maps:+, }\"/etc/rspamd/local.d/maps.d/attachments-$list.map\""
    done
    multimap+=("BLOCKED_ATTACHMENT {" '  type = "filename";' '  filter = "extension";' \
      "  map = [$maps];" "  skip_archives = false;" "  score = 10.0;" \
      '  description = "Attachment of a blocked file type (stack parameter AttachmentPolicy)";' "}")
    force_actions+=("  BLOCKED_ATTACHMENT_REJECT {" '    action = "reject";' \
      '    expression = "BLOCKED_ATTACHMENT";' \
      '    message = "Attachments of this file type are not accepted here; share the file as a link instead";' \
      "  }" "  RISKY_ARCHIVE_JUNK {" '    action = "add header";' \
      '    expression = "MIME_ENCRYPTED_ARCHIVE | MIME_ARCHIVE_IN_ARCHIVE | MIME_UNREADABLE_ARCHIVE";' "    least = true;" \
      "  }")
  fi
  rspamd_conf multimap.conf "${multimap[@]}"
  rspamd_conf force_actions.conf "rules {" "${force_actions[@]}" "}"
  rspamd_conf whitelist.conf "rules {" "  FLASHLIGHT_WHITELIST_SPF {" "    valid_spf = true;" \
    '    domains = ["/mnt/mailserver/rspamd/whitelist-domains.map"];' "    score = -6.0;" \
    '    description = "Sender domain on the whitelist, confirmed by SPF";' "  }" "  FLASHLIGHT_WHITELIST_DKIM {" \
    "    valid_dkim = true;" '    domains = ["/mnt/mailserver/rspamd/whitelist-domains.map"];' "    score = -6.0;" \
    '    description = "Sender domain on the whitelist, confirmed by DKIM";' "  }" "}"
  # The web interface in the admin site, behind the site's password and Rspamd's own (set after the takeover). Apache passes
  # the browser's address on (its own copy: a browser can't forge it), so Rspamd asks for the password; only requests from
  # the server itself (Dovecot's learning) don't
  cat > /etc/httpd/flashlight-rspamd.conf <<'EOF'
# Flashlight: the Rspamd web interface in the admin site (included by sites.conf). DON'T EDIT: rewritten at every
# install from the Flashlight release.
<Location "/rspamd/">
    AuthType Basic
    AuthName "Restricted Content"
    AuthUserFile /var/www/admin/.htpasswd
    Require valid-user
    # the browser's own address headers are dropped; Apache adds the real one
    RequestHeader unset X-Forwarded-For
    RequestHeader unset X-Real-IP
    ProxyPass "http://127.0.0.1:11334/"
    ProxyPassReverse "http://127.0.0.1:11334/"
</Location>
EOF
  #
  # Learning from the users: moving a message into a spam folder teaches Rspamd it is spam, moving it out of one
  # (not to a trash folder) that it isn't, from any mail program (Dovecot's imapsieve; dovecot.conf includes the
  # file below). The folders go by name, also the names other programs use (Outlook: Junk Email, Deleted Items).
  cat > /etc/dovecot/flashlight-antispam.conf <<'EOF'
# Flashlight: learning of the spam filter (included by dovecot.conf). DON'T EDIT: rewritten at every install.
plugin {
  # (dovecot.conf sets the programs' extensions and folder)
  sieve_plugins = sieve_imapsieve sieve_extprograms
  # into a spam folder (Junk, or the name another mail program uses: Spam, Junk E-mail, Outlook's Junk Email): spam
  imapsieve_mailbox1_name = Junk
  imapsieve_mailbox1_causes = COPY APPEND
  imapsieve_mailbox1_before = file:/etc/dovecot/sieve/learn-spam.sieve
  imapsieve_mailbox2_name = Spam
  imapsieve_mailbox2_causes = COPY APPEND
  imapsieve_mailbox2_before = file:/etc/dovecot/sieve/learn-spam.sieve
  imapsieve_mailbox3_name = Junk E-mail
  imapsieve_mailbox3_causes = COPY APPEND
  imapsieve_mailbox3_before = file:/etc/dovecot/sieve/learn-spam.sieve
  imapsieve_mailbox4_name = Junk Email
  imapsieve_mailbox4_causes = COPY APPEND
  imapsieve_mailbox4_before = file:/etc/dovecot/sieve/learn-spam.sieve
  # out of a spam folder: not spam (the script skips the trash and spam folders)
  imapsieve_mailbox5_name = *
  imapsieve_mailbox5_from = Junk
  imapsieve_mailbox5_causes = COPY
  imapsieve_mailbox5_before = file:/etc/dovecot/sieve/learn-ham.sieve
  imapsieve_mailbox6_name = *
  imapsieve_mailbox6_from = Spam
  imapsieve_mailbox6_causes = COPY
  imapsieve_mailbox6_before = file:/etc/dovecot/sieve/learn-ham.sieve
  imapsieve_mailbox7_name = *
  imapsieve_mailbox7_from = Junk E-mail
  imapsieve_mailbox7_causes = COPY
  imapsieve_mailbox7_before = file:/etc/dovecot/sieve/learn-ham.sieve
  imapsieve_mailbox8_name = *
  imapsieve_mailbox8_from = Junk Email
  imapsieve_mailbox8_causes = COPY
  imapsieve_mailbox8_before = file:/etc/dovecot/sieve/learn-ham.sieve
  # 9-20: reserved for Flashlight's future rules. Dovecot reads the rules in order and stops at the first missing
  # number, so these hold the place: each matches no folder (a name of its own: Dovecot warns about duplicates) and
  # runs nothing. The admin's own rules start at 21.
  imapsieve_mailbox9_name = Flashlight reserved 9
  imapsieve_mailbox10_name = Flashlight reserved 10
  imapsieve_mailbox11_name = Flashlight reserved 11
  imapsieve_mailbox12_name = Flashlight reserved 12
  imapsieve_mailbox13_name = Flashlight reserved 13
  imapsieve_mailbox14_name = Flashlight reserved 14
  imapsieve_mailbox15_name = Flashlight reserved 15
  imapsieve_mailbox16_name = Flashlight reserved 16
  imapsieve_mailbox17_name = Flashlight reserved 17
  imapsieve_mailbox18_name = Flashlight reserved 18
  imapsieve_mailbox19_name = Flashlight reserved 19
  imapsieve_mailbox20_name = Flashlight reserved 20
  # moving out of a spam folder into one of these doesn't teach "not spam" (learn-ham.sieve). The admin's own
  # names, folders in another language for example, go to custom_no_ham in custom.conf (INSTALL.md)
  sieve_env_flashlight_no_ham = Trash|Deleted Messages|Deleted Items|Junk|Spam|Junk E-mail|Junk Email
}
EOF
  mkdir -p /etc/dovecot/sieve/bin
  cat > /etc/dovecot/sieve/learn-spam.sieve <<'EOF'
require ["vnd.dovecot.pipe", "copy", "imapsieve"];
pipe :copy "rspamd-learn" ["spam"];
EOF
  cat > /etc/dovecot/sieve/learn-ham.sieve <<'EOF'
require ["vnd.dovecot.pipe", "copy", "imapsieve", "environment", "vnd.dovecot.environment", "variables"];
if environment :matches "imap.mailbox" "*" { set "mailbox" "${1}"; }
if environment :matches "vnd.dovecot.config.flashlight_no_ham" "*" { set "ours" "${1}"; }
if environment :matches "vnd.dovecot.config.custom_no_ham" "*" { set "yours" "${1}"; }
if string :contains "|${ours}|${yours}|" "|${mailbox}|" { stop; }
pipe :copy "rspamd-learn" ["ham"];
EOF
  printf '%s\n' '#!/bin/sh' '# Flashlight: passes a message moved into or out of Junk to Rspamd ($1: spam or ham)' \
    'exec /usr/bin/rspamc -h 127.0.0.1:11334 "learn_$1"' > /etc/dovecot/sieve/bin/rspamd-learn
  chmod 755 /etc/dovecot/sieve/bin/rspamd-learn
  # compiled now, with just the plugins the scripts need (Dovecot can't write next to them)
  printf '%s\n' 'plugin {' '  sieve_plugins = sieve_imapsieve sieve_extprograms' \
    '  sieve_global_extensions = +vnd.dovecot.pipe +vnd.dovecot.environment' '}' > /root/sievec.conf
  for script in learn-spam learn-ham; do
    sievec -c /root/sievec.conf /etc/dovecot/sieve/$script.sieve
  done
  rm /root/sievec.conf
fi
#
# Macros in Office documents: oletools (not a virus scanner: it looks at what a document's macros do) through the
# olefy service (Heinlein Support; olefy.py comes with the release). A macro that runs by itself when the document
# is opened and does suspicious things (starts programs, writes files, Excel 4.0 macros) adds 7 points: the mail
# goes to Junk. oletools isn't packaged for AlmaLinux: pip installs exactly the versions and files (hashes) of
# olefy-requirements.txt into its own environment (with the packages, above). If that failed, the server works without
# the macro check.
if [ -n "$oletools" ]; then
  put olefy.py /opt/olefy/olefy.py
  id olefy > /dev/null 2>&1 || useradd -r -M -d /nonexistent -s /sbin/nologin olefy
  printf '%s\n' "# Flashlight's olefy settings (written at every install)" "OLEFY_BINDADDRESS=127.0.0.1" \
    "OLEFY_BINDPORT=10050" "OLEFY_TMPDIR=/tmp" "OLEFY_PYTHON_PATH=/opt/olefy/bin/python" \
    "OLEFY_OLEVBA_PATH=/opt/olefy/bin/olevba" "OLEFY_LOGLVL=30" "OLEFY_MINLENGTH=500" "OLEFY_DEL_TMP=1" \
    "OLEFY_DEL_TMP_FAILED=1" > /etc/olefy.conf
  cat > /etc/systemd/system/olefy.service <<'EOF'
[Unit]
Description=olefy: macros in Office documents (oletools) for Rspamd
After=network.target

[Service]
Type=simple
User=olefy
Group=olefy
EnvironmentFile=/etc/olefy.conf
# (-W: a regular expression in olefy.py makes Python 3.12 warn at every start)
ExecStart=/opt/olefy/bin/python -W ignore::SyntaxWarning /opt/olefy/olefy.py
Restart=always
RestartSec=3
MemoryMax=512M
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  at_boot olefy
  rspamd_conf external_services.conf "oletools {" '  type = "oletools";' '  servers = "127.0.0.1:10050";' \
    "  extended = false;" "  timeout = 20.0;" "  max_size = 26214400;" "}"
  rspamd_conf groups.conf 'group "flashlight" {' "  symbols {" \
    '    "OLETOOLS" { weight = 7.0; description = "Office document with a macro that runs by itself and does suspicious things"; }' \
    "  }" "}"
  rspamd_after=" olefy.service"
fi
#
# Virus scanner (stack parameter Antivirus): ClamAV (EPEL) through Rspamd; a message with a virus is rejected.
# It needs about 1 GB of memory, twice that for some seconds while it loads new signatures (a few times a day), so
# the template allows it on medium instance types and larger. The signature database lives on EFS: a new instance
# finds it there, instead of downloading 100+ MB again, and clamav-freshclam updates it once it runs. clamd
# reloads it by itself after an update (SelfCheck).
if [ "$ANTISPAM" = 'ENABLED' ] && [ "$ANTIVIRUS" = 'ENABLED' ]; then
  sed -i 's|^#\?DatabaseDirectory .*|DatabaseDirectory /mnt/mailserver/clamav|; s|^#\?TCPSocket .*|TCPSocket 3310|;
    s|^#\?TCPAddr .*|TCPAddr 127.0.0.1|' /etc/clamd.d/scan.conf
  rspamd_conf antivirus.conf "clamav {" '  type = "clamav";' '  servers = "127.0.0.1:3310";' \
    "  scan_mime_parts = true;" '  symbol = "CLAM_VIRUS";' '  action = "reject";' \
    "  message = '\${SCANNER}: virus found: \"\${VIRUS}\"';" "  timeout = 20.0;" "  max_size = 26214400;" "}"
  efs_unit clamd@scan
  efs_unit clamav-freshclam
  # clamd needs some time to load its database. It counts as started once it answers (up to 2 minutes; the "-"
  # means a slow load doesn't fail or stop it: after 2 minutes it counts as started anyway and goes on loading),
  # so Rspamd, and Postfix after it, don't take mail it can't scan yet. Rspamd connects for every message, so it
  # uses clamd as soon as it answers, also after a slow start or a restart. A crash restarts it, at most 5 times
  # in 10 minutes (then it stays down and mail goes on without the virus scan).
  printf '%s\n' '[Unit]' 'StartLimitIntervalSec=600' 'StartLimitBurst=5' '[Service]' \
    'ExecStartPost=-/usr/bin/clamdscan --config-file=/etc/clamd.d/scan.conf --ping=120:1' 'TimeoutStartSec=420' \
    'Restart=on-failure' 'RestartSec=30' > /etc/systemd/system/clamd@scan.service.d/ready.conf
  systemctl daemon-reload
  rspamd_after="$rspamd_after clamd@scan.service"
  at_boot clamd@scan clamav-freshclam
fi
#
# Spamhaus through DQS with the stack's key (Spamhaus refuses queries from AWS without one)
if [ "$ANTISPAM" = 'ENABLED' ] && [ -n "${DQS_KEY:+set}" ]; then
  for f in rbl rbl_group; do
    put spamhaus-dqs-$f.conf /etc/rspamd/local.d/$f.conf
  done
  secret_step write the Spamhaus DQS key into the Rspamd config
  dqs_key=$(printf '%s' "$DQS_KEY" | sed 's/[&|\\]/\\&/g')
  sed -i "s|your_DQS_key|$dqs_key|g" /etc/rspamd/local.d/rbl.conf /etc/rspamd/local.d/rbl_group.conf
  set -x
  # the key: readable by Rspamd only
  chown root:_rspamd /etc/rspamd/local.d/rbl.conf /etc/rspamd/local.d/rbl_group.conf
  chmod 640 /etc/rspamd/local.d/rbl.conf /etc/rspamd/local.d/rbl_group.conf
fi
#
# Rspamd and its helpers as services
if [ "$ANTISPAM" = 'ENABLED' ]; then
  efs_unit valkey
  efs_unit rspamd
  restart_unit valkey
  # the package restarts Rspamd always, but after 100 ms, so 5 quick failures stopped it for good
  restart_unit rspamd always
  # Unbound and Rspamd need the network up (Rspamd loads its lists from the internet when it starts); Rspamd also
  # uses Valkey and Unbound. Its workers listen on 127.0.0.1 ("localhost" gave each socket twice here).
  start_after unbound network-online.target
  # IPv4 only: IPv6 is off, and Unbound would try it (a warning at every start, wasted queries to IPv6 servers)
  printf '%s\n' 'server:' '    do-ip6: no' > /etc/unbound/conf.d/flashlight.conf
  # Warm-up: with an empty cache, many queries at once (Rspamd when the mail queued during a replacement arrives)
  # race to build the DNSSEC chain of trust, and a share of them fail (SERVFAIL, "validation failure ... no DS").
  # The keys (DNSKEY) of the root and of net, com and org, where most blocklists live, are fetched one at a time
  # first: they check the answers of those zones, also the proofs that a zone under them is unsigned. Unbound
  # counts as started after that (well under a second), and Rspamd starts after Unbound. "-": without the
  # internet Unbound still starts.
  printf '%s\n' '[Service]' \
    "ExecStartPost=-/bin/sh -c 'for q in . net. com. org.; do dig +time=3 +tries=2 @127.0.0.1 \$\$q DNSKEY > /dev/null; done'" \
    > /etc/systemd/system/unbound.service.d/warmup.conf
  start_after rspamd valkey.service unbound.service network-online.target$rspamd_after
  # Rspamd counts as started once its controller answers (up to a minute, never a failure: see clamd above), and
  # Postfix starts after it (see Postfix), so no mail comes in before it is checked ("$$": systemd's own "$")
  printf '%s\n' '[Service]' \
    "ExecStartPost=-/bin/sh -c 'for i in \$\$(seq 60); do curl -sf http://127.0.0.1:11334/ping > /dev/null && exit 0; sleep 1; done; exit 1'" \
    > /etc/systemd/system/rspamd.service.d/ready.conf
  systemctl daemon-reload
  unit_env rspamd "RSPAMD_LOCAL_ADDR=127.0.0.1"
  at_boot unbound valkey rspamd
fi
#
# fail2ban (stack parameter Fail2ban): bans IP addresses after repeated failed logins (nftables).
# Our jails (jail.local) come from the release at every install; the admin's own settings live on EFS in custom.local,
# which fail2ban reads after ours (so they win) and upgrades never touch.
if [ "$FAIL2BAN" = 'ENABLED' ]; then
  put jail.local /etc/fail2ban/jail.local
  # the filter of the calendar's jail (dav-auth): the CalDAV server's own log of failed sign-ins
  put flashlight-dav.conf /etc/fail2ban/filter.d/flashlight-dav.conf
  efs_unit fail2ban
  # it reads the logs of these services and stops if a log file is missing: Apache's error_log appears only when
  # Apache first starts (on the first boot of an instance)
  start_after fail2ban httpd.service postfix.service dovecot.service
  at_boot fail2ban
fi
#
# cron: its jobs are on EFS (the crontab comes after the takeover). The local files (hourly runner, anacron daily/weekly jobs)
# don't send mail
efs_unit crond
sed -i 's/^MAILTO=.*/MAILTO=""/' /etc/cron.d/0hourly /etc/anacrontab
# (a variable that the renewal unit of certbot uses, but its /etc/sysconfig/certbot doesn't set; reported at every run)
unit_env certbot-renew "RENEW_HOOK="
#
# Flashlight's own services. double-inst-prot stops this server's services when another one takes the EFS over
put double-inst-prot.service /etc/systemd/system
put services-shutdown /usr/bin
chmod 700 /usr/bin/services-shutdown
at_boot double-inst-prot
#
# After a long break of the connection to the EFS the server restarts by itself (efs-recover). install-finish enables the
# service after a good install, together with the others. It acts only with "restart" in the file; with "watch" it
# only writes to the event log what it would do
put efs-recover.service /etc/systemd/system
put efs-recover /usr/local/sbin/
chmod 755 /usr/local/sbin/efs-recover
echo restart > /usr/local/etc/efs-recover-mode
# Only on Spot: the watcher of AWS's interruption notice (its script is on EFS)
if [ "$INSTANCE_LIFECYCLE" = 'Spot' ]; then
  put autoshutdown.service /etc/systemd/system
  at_boot autoshutdown
fi
#
# None of what works on the data may start at the restart that follows: the server in service still has them. Some of it is
# enabled by its package or by the image. All of it is enabled again at the end of the second part (at_boot)
at_boot crond logrotate.timer certbot-renew.timer
systemctl disable --now $boot_units
echo "$boot_units" > $FLASHLIGHT_FILES/boot-units
fi
if [ "$part" = prepare ]; then exit 0; fi
#
# ---------------------------------------------------------------------------------------------------------------------
# Taking the EFS over: the second part
#
# Up to here the server in service hasn't noticed anything: the only traces on the EFS are lines in its event log. If a
# package or a file couldn't be had, or a step hung, this install has ended and mail goes on. From the flag on mail stands
# still until this server is READY, so everything that comes from outside is already here: nothing below downloads or
# installs anything. What still needs an answer from outside has a time limit: EC2 (whether the previous server is gone, and
# the address), the certificate (a first install; CertificateMode changed from staging to production) and the DNS records.
# On data that exist the install goes on without the last two.
#
boot_units=$(cat $FLASHLIGHT_FILES/boot-units)
# The data again: minutes have passed, and another install may have taken them to a newer release
/usr/local/sbin/upgrade-data check
#
# May this instance take the Elastic IP? Only a question (--dry-run changes nothing), while the server in service still
# works. It takes the address later, once the previous server has stopped and MariaDB runs here: an install that ends
# before that leaves the address where it is. EC2 may not answer at the first try: it is asked again for 3 minutes
instid=$(imds instance-id)
began=$(cut -d. -f1 /proc/uptime)
while true; do
  answer=$(timeout 30 aws ec2 associate-address --dry-run --instance-id $instid --allocation-id $EIP_ID \
    --region $AWS_REGION 2>&1) || true
  if [[ "$answer" = *DryRunOperation* ]]; then break; fi
  if [ $(( $(cut -d. -f1 /proc/uptime) - began )) -ge 180 ]; then
    answer=${answer//$'\n'/ }
    stop_install "the Elastic IP can't be associated with this instance (${answer:-no answer})"
  fi
  sleep 10
done
# kept for READY, and for services-shutdown, which takes the address back if a newer instance fails and is terminated
echo "$EIP_ID" > /usr/local/etc/eip-allocation-id
#
# Who has the EFS now: their flags. One server as a rule; two if one is just coming back after a failed stack update
# (services-shutdown); none after a replacement by the Auto Scaling group, or the flag of an instance that is gone
previous=$(find /mnt/mailserver -maxdepth 1 -name 'flag-ec2id-*' ! -name "flag-ec2id-$instid" -printf '%f\n' |
  sed 's/^flag-ec2id-//')
# Writing this instance's EFS flag makes the instance that runs now stop its services (double-inst-prot).
rm -f /mnt/mailserver/flag-ec2id-*
printf "Do not delete this file" > /mnt/mailserver/flag-ec2id-$instid
# (install-finish and upgrade-data rollback: this instance wrote its flag, so a missing one means another instance
# took the EFS over)
touch /usr/local/etc/efs-flag-written
# (on a first install the folder of the event log isn't there yet)
mkdir -p /mnt/mailserver/log
#
# Install guard (install-finish guard). From now on another instance may take the EFS over, its flag then replaces this
# one's: an Auto Scaling replacement started during a stack update, for example. Two installs on one EFS break each
# other (two MariaDB servers on one database), so what this one runs is stopped at once: base.sh or user-script.sh,
# and the services that write to the EFS. install-finish then sees the lost flag and changes nothing more on EFS. The
# guard has a unit of its own and lives until READY (double-inst-prot watches by then), so also on an instance whose
# install failed: MariaDB may still run there when a stack update installs the next one.
systemd-run --quiet --collect --unit=flashlight-guard /usr/local/sbin/install-finish guard $instid ||
  /usr/local/sbin/instance-log WARN "the install guard couldn't be started: if another instance takes the EFS over before this one is READY, this install won't stop"
/usr/local/sbin/instance-log BOOT "new $INSTANCE_LIFECYCLE instance, installing"
# The stage 2 template and the installer files of the config bucket (from stage 1) should be of the same release:
# after a stage 1 update to a new release, an instance started by the old stage 2 template (a Spot replacement, for
# example) runs the new installer with the old template's install commands and parameters. Only a warning: the
# install goes on, and usually works. (FLASHLIGHT_TEMPLATE is empty in templates older than 1.3.)
installer_release=$(/usr/local/sbin/upgrade-data release)
if [ "$FLASHLIGHT_TEMPLATE" != "$installer_release" ]; then
  /usr/local/sbin/instance-log WARN "the stage 2 template is of Flashlight ${FLASHLIGHT_TEMPLATE:-older than 1.3}, the installer files in the config bucket of $installer_release: update stage 2 to $installer_release (docs/UPGRADING.md)"
fi
# The OS update (install-start, dnf upgrade) can fail, when no package mirror answers for example: the install goes on, and
# without this line nobody would learn of it. (OS_UPDATE is empty with a template up to 1.4)
if [ "${OS_UPDATE:-0}" != 0 ]; then
  /usr/local/sbin/instance-log WARN "the update of the operating system failed (dnf upgrade, exit $OS_UPDATE), the install goes on: some packages stay as old as the server image until the next rebuild (details in the install log)"
fi
# The lines from before the takeover
if [ -f /root/events-later ]; then
  while IFS=$'\t' read -r event text; do
    /usr/local/sbin/instance-log "$event" "$text" < /dev/null
  done < /root/events-later
  rm /root/events-later
fi
#
# The previous server stops its services when it sees the flag, within about 20 seconds, and nothing here may work on
# the data before that. Whether it has, for each server whose flag was there:
# - Its STOP line in the event log says so: the one with this instance's ID, as lines of earlier takeovers are there too
#   (services-shutdown, also of 1.4, or the install guard of an instance that never was READY).
# - An instance that is gone writes none: EC2 calls it terminated or stopped, or doesn't know it.
# - One that runs, and has written none after 3 minutes, may still work on the databases: it has no connection to the
#   EFS, say, or its services-shutdown doesn't run. The install ends here.
# - One that is shutting down may have the databases open. It gets 10 minutes, then the install ends too.
# - If EC2 never said how it is, the databases decide (databases_free, below).
# EC2 is asked first because databases_free isn't harmless: a server without a connection to the EFS for more than 90
# seconds loses its locks there as soon as another client asks for them (after a long break also by themselves).
declare -A ec2_says=()
# has_stopped ID: nothing to wait for from this server
has_stopped() {
  local out state stack
  grep -qsE "^[^ ]+ [^ ]+ $1 .* STOP +instance $instid took over the EFS" /mnt/mailserver/log/instance.log && return
  out=$(timeout 15 aws ec2 describe-instances --instance-ids $1 --region $AWS_REGION --output text --query \
    'Reservations[0].Instances[0].[State.Name, Tags[?Key==`aws:cloudformation:stack-name`]|[0].Value]' 2>&1) || true
  [[ "$out" != *InvalidInstanceID.NotFound* ]] || return 0
  read -r state stack <<< "$out" || true
  case "$state" in
    terminated | stopped | None) return 0 ;;
    running | pending | shutting-down | stopping) ec2_says[$1]=$state ;;
    # (no answer this time: what it said before counts)
    *) return 1 ;;
  esac
  # A server of another stack has an EFS of its own: its flag came with data restored from a copy
  [ -n "$stack" ] && [ "$stack" != None ] && [ "$stack" != "$STACK" ]
}
# refuse "reason": the install ends, and the databases stay untouched. The servers that may still work on them get their
# flags back: the next install asks only about those whose flags it finds. This one's flag stays: when a previous server
# sees it, it stops, and takes over again once this one is gone (services-shutdown). The address is still with the server
# that has it: one that never stopped goes on receiving mail
refuse() {
  local id
  for id in $previous; do printf "Do not delete this file" > /mnt/mailserver/flag-ec2id-$id; done
  stop_install "$1"
}
began=$(cut -d. -f1 /proc/uptime)
while [ -n "$previous" ]; do
  waiting="" running="" closing=""
  for id in $previous; do
    if has_stopped $id; then continue; fi
    waiting="$waiting $id"
    case "${ec2_says[$id]}" in
      running | pending) running="$running $id" ;;
      shutting-down | stopping) closing="$closing $id" ;;
    esac
  done
  previous=${waiting# }
  waited=$(( $(cut -d. -f1 /proc/uptime) - began ))
  if [ -n "$previous" ] && [ $waited -ge 180 ]; then
    if [ -n "$running" ]; then
      refuse "the previous server (${running# }) still runs, and didn't say within 3 minutes that it has stopped its services: the databases weren't touched, and it still has the server's address. If it lost its connection to the EFS, it comes back by itself once it has one again. If not, run on it: sudo pkill -9 mariadbd; sudo systemctl start double-inst-prot; or terminate it in the EC2 console. Then update again: docs/UPGRADING.md, \"If the previous server didn't stop\""
    elif [ -z "$closing" ]; then
      /usr/local/sbin/instance-log WARN "the previous server ($previous) didn't say within 3 minutes that it has stopped its services, and EC2 doesn't say whether it runs; the install goes on if nobody uses the databases"
      break
    elif [ $waited -ge 600 ]; then
      refuse "the previous server (${closing# }) is still shutting down after 10 minutes and may have the databases open: they weren't touched. Wait until EC2 shows it as terminated (terminating it once more can help). Then update again: docs/UPGRADING.md, \"If the previous server didn't stop\""
    fi
  fi
  if [ -n "$previous" ]; then sleep 3; fi
done
#
# SHUTDOWN / REBOOT lines when the instance goes down (from the takeover on: before it, this server isn't the mail server)
put shutdown-log.service /etc/systemd/system
systemctl daemon-reload
systemctl enable --now shutdown-log
#
# Starting MariaDB. The data live on EFS, and so do the admin's settings (custom.cnf), which MariaDB reads after ours (above)
if [ ! -f $flag ]; then
  mv /var/lib/mysql /mnt/mailserver
fi
rm -rf /var/lib/mysql
ln -s /mnt/mailserver/mysql /var/lib/mysql
custom_file /mnt/mailserver/etc/mariadb/custom.cnf \
  "# Your MariaDB settings. MariaDB reads this file last (as /etc/my.cnf.d/zz-custom.cnf), so the values set" \
  "# here win; Flashlight upgrades never change this file. Restart MariaDB after editing it. Example:" \
  "#   [mysqld]" "#   max_connections = 200"
ln -sf /mnt/mailserver/etc/mariadb/custom.cnf /etc/my.cnf.d/zz-custom.cnf
#
# Two MariaDB servers on the same files would destroy them. A running one holds locks on two of them, ibdata1 (InnoDB)
# and aria_log_control (Aria), and a second one doesn't start while they are taken. One of them is tried here before
# MariaDB starts, to wait for it and to say what is wrong. It is taken if a server still uses the databases, or was gone
# without closing them: the EFS keeps the locks of a lost client for up to 90 seconds. At most 3 minutes; the databases
# aren't touched.
# "Free" isn't proof: a server without a connection to the EFS for more than 90 seconds loses its locks as soon as another
# client asks for them, here for example, and after a long break without being asked. It goes on without them. That is
# why EC2 was asked before (has_stopped).
# (On a first install the file isn't there yet)
databases_free() {
  [ -f /mnt/mailserver/mysql/aria_log_control ] || return 0
  python3 -c 'import fcntl, sys; fcntl.lockf(open(sys.argv[1], "r+b"), fcntl.LOCK_EX | fcntl.LOCK_NB)' \
    /mnt/mailserver/mysql/aria_log_control 2> /dev/null
}
for try in $(seq 45); do
  if databases_free; then break; fi
  if [ $try -eq 45 ]; then
    refuse "the databases on the EFS are still in use after 3 minutes (the previous server: ${previous:-has stopped}), and weren't touched. Terminate the server that uses them, then start the install again"
  fi
  sleep 4
done
# MariaDB has a few tries (about 2 minutes), as what keeps it from starting may be over in a moment. systemd's own
# restart (restart_unit) doesn't help here: a failed start would have ended this script before it
for try in 1 2 3 4 5; do
  if systemctl start mariadb; then break; fi
  if [ $try -eq 5 ]; then
    error=$(grep -hs ERROR /var/log/mariadb/mariadb.log | tail -1 | cut -c1-200)
    refuse "MariaDB doesn't start on the databases of the EFS (${error:-see its log}); their upgrade, if there is one, hasn't begun"
  fi
  sleep 25
done
#
# The Elastic IP moves here now: the previous server has stopped, and this one can work with the databases. If an install
# ends before this, there is nothing to give back. Every connection of this instance to the outside breaks at this moment,
# as its public address changes, and a new one may get lost, so AWS isn't waited for long. Without an answer for 3 minutes
# the install ends: the previous server comes back once this one is gone, and still has the address.
# (READY takes the address once more: install-finish)
began=$(cut -d. -f1 /proc/uptime)
until answer=$(timeout 30 aws ec2 associate-address --instance-id $instid --allocation-id $EIP_ID --allow-reassociation \
    --region $AWS_REGION --cli-connect-timeout 5 --cli-read-timeout 10 2>&1); do
  if [ $(( $(cut -d. -f1 /proc/uptime) - began )) -ge 180 ]; then
    answer=${answer//$'\n'/ }
    refuse "the Elastic IP can't be associated with this instance (${answer:-no answer}); the upgrade of the data, if there is one, hasn't begun"
  fi
  sleep 10
done
#
# ---------------------------------------------------------------------------------------------------------------------
# The data
#
if [ ! -f $flag ]; then
  mkdir -p /mnt/mailserver/root /mnt/mailserver/automation /mnt/mailserver/log /mnt/mailserver/backup
  mkdir -p /mnt/mailserver/www /mnt/mailserver/etc /mnt/mailserver/mail
  mkdir -p /mnt/mailserver/mail/shared-folders /mnt/mailserver/mail/sieve /mnt/mailserver/spool
  chmod 700 /mnt/mailserver/backup
  chown -R vmail: /mnt/mailserver/mail
fi
# image of this instance and its OS before and after the OS update (information only)
/usr/local/sbin/upgrade-data set image "$(imds ami-id) ${IMAGE_OS:-unknown OS}"
/usr/local/sbin/upgrade-data set os "$(. /etc/os-release && echo "$PRETTY_NAME")"
#
# The admin's exceptions to webmail's network rule (webmail-firewall, above)
custom_file /mnt/mailserver/etc/nftables/webmail.nft \
  "# Your exceptions to the network rule of webmail (Roundcube): it may connect only to IMAP (143), sending (587)," \
  "# ManageSieve (4190) and the calendar's CalDAV server (8008) on the server itself, which is all Roundcube needs." \
  "# A plugin that connects elsewhere needs a line here. Flashlight upgrades never change this file. After editing," \
  "# run:" \
  "#   sudo /usr/local/sbin/webmail-firewall" \
  "# Examples (remove the \"#\" and put in your ports and addresses):" \
  "#   meta skuid webmail tcp dport 443 accept                                  (HTTPS anywhere)" \
  "#   meta skuid webmail tcp dport { 80, 443 } accept                          (HTTP and HTTPS anywhere)" \
  "#   meta skuid webmail ip daddr 203.0.113.10 tcp dport 8080 accept           (one port of one server)" \
  "#   meta skuid webmail ip daddr 127.0.0.1 tcp dport 9000 accept              (a service of yours on the server)"
/usr/local/sbin/webmail-firewall ||
  /usr/local/sbin/instance-log WARN "webmail-firewall: error in etc/nftables/webmail.nft, your exceptions are left out (details in the install log)"
#
# Credentials file creating (the install trace goes to the root-only flashlight-install.log; the passwords
# themselves are untraced, see secret_step)
if [ ! -f $flag ]; then
  chmod 700 /mnt/mailserver/root
  touch /mnt/mailserver/root/credentials
  chmod 600 /mnt/mailserver/root/credentials
fi
ln -s /mnt/mailserver/root/credentials /root/credentials
# root-only folders and files stay root-only (checked at every install)
chmod 700 /mnt/mailserver/root /mnt/mailserver/backup
chmod 600 /mnt/mailserver/root/credentials
# secrets our config files need, so any release can rebuild them
/usr/local/sbin/secrets init
#
# Data from an older Flashlight release: back up, run the migrations up to this release, restore all on a failure
/usr/local/sbin/upgrade-data run
#
# The database of the "Mail storage statistics" page of the admin site: created where missing, so new installs and
# upgrades from older releases get it alike. storage-stats fills it every night; the page reads it as the apache user
# through the unix socket (SELECT only, no password). Mail works without it, so a failure here is only a warning.
mysql -u root < $FLASHLIGHT_FILES/storage-stats.sql ||
  /usr/local/sbin/instance-log WARN "storage statistics: database not set up (details in the install log)"
#
# Installing phpMyAdmin and postfixadmin (pinned releases that come with the installer)
if [ ! -f $flag ]; then
  mkdir /mnt/mailserver/www/admin
  #
  # The release tarball already contains vendor/ (no composer needed); the php74 build runs on PHP 7.4+
  mkdir /mnt/mailserver/www/admin/padmin
  tar xzf $FLASHLIGHT_FILES/$pfa_tar -C /mnt/mailserver/www/admin/padmin --strip-components=1 --no-same-owner
  /usr/local/sbin/upgrade-data set postfixadmin $pfa_tar
  chown -R apache: /mnt/mailserver/www/admin/padmin/templates_c
  #
  mkdir /mnt/mailserver/www/admin/phpmyadmin
  tar xzf $FLASHLIGHT_FILES/$pma_tar -C /mnt/mailserver/www/admin/phpmyadmin --strip-components=1 --no-same-owner
  /usr/local/sbin/upgrade-data set phpmyadmin $pma_tar
  mkdir /mnt/mailserver/www/admin/phpmyadmin/tmp
  chown -R apache: /mnt/mailserver/www/admin/phpmyadmin/tmp
  #
  # The passwords of the admin site, PostfixAdmin and the databases: in /root/credentials for the admin, and in the
  # secrets file for our configs
  secret_step generate the passwords of the admin site, PostfixAdmin and the databases
  webadmpass="$(pwgen 16 1)"
  htpasswd -bcB /mnt/mailserver/www/admin/.htpasswd admin $webadmpass
  printf "Admin web access\n   Link: https://$ADMIN_DOMAIN\n" >> /root/credentials
  printf "   login: admin\n   password: $webadmpass\n\n" >> /root/credentials
  # PostfixAdmin refuses a password with fewer than 2 digits; pwgen promises only one (1 password in 4 has fewer)
  postfixadminpassword="$(pwgen 16 1)"
  until [[ $postfixadminpassword =~ [0-9].*[0-9] ]]; do postfixadminpassword="$(pwgen 16 1)"; done
  printf "PostfixAdmin superadmin\n   Link: https://$ADMIN_DOMAIN/padmin\n" >> /root/credentials
  printf "   login: $ADMIN_EMAIL\n   password: $postfixadminpassword\n\n" >> /root/credentials
  setuppassword="$(pwgen 16 1)"
  setuphash=$(php -r 'echo password_hash($argv[1], PASSWORD_DEFAULT);' "$setuppassword")
  /usr/local/sbin/secrets set padmin_setup_hash "$setuphash"
  printf "PostfixAdmin setup password\n   password: $setuppassword\n\n" >> /root/credentials
  db_postfix_password="$(pwgen 16 1)"
  /usr/local/sbin/secrets set postfix_db_password $db_postfix_password
  printf "MariaDB\n   login: postfix\n   password: $db_postfix_password\n\n" >> /root/credentials
  pmapassword="$(pwgen 16 1)"
  roundcubepassword="$(pwgen 16 1)"
  blowfishsecret="$(pwgen 32 1)"
  /usr/local/sbin/secrets set pma_db_password $pmapassword
  /usr/local/sbin/secrets set roundcube_db_password $roundcubepassword
  /usr/local/sbin/secrets set pma_blowfish_secret $blowfishsecret
  printf "MariaDB\n   login: pma\n   password: $pmapassword\n\n" >> /root/credentials
  printf "MariaDB\n   login: roundcube\n   password: $roundcubepassword\n\n" >> /root/credentials
  set -x
else
  # Existing data with an older package of an application: updated by its recipe in upgrade-data (with a backup,
  # restored on a failure), before our configs below are written into the application's folder
  /usr/local/sbin/upgrade-data app postfixadmin $pfa_tar
  /usr/local/sbin/upgrade-data app phpmyadmin $pma_tar
fi
#
# Our configs of PostfixAdmin and phpMyAdmin, rebuilt at every install from the release with the values from the
# secrets file. Each ends by including the admin's own settings from EFS (custom.php), so those win.
# (the values are read in separate assignments, so a missing secret stops the install)
padmin_conf=/mnt/mailserver/www/admin/padmin/config.local.php
pma_conf=/mnt/mailserver/www/admin/phpmyadmin/config.inc.php
put config.local.php $padmin_conf
put config.inc.php $pma_conf
secret_step write the passwords into the PostfixAdmin and phpMyAdmin configs
padmin_db_password=$(/usr/local/sbin/secrets get postfix_db_password)
padmin_setup_hash=$(/usr/local/sbin/secrets get padmin_setup_hash)
# '|' as the sed delimiter: the bcrypt setup hash can contain '/'
sed -i "s|{database_password}|$padmin_db_password|; s|{admin_email}|$ADMIN_EMAIL|g; \
  s|{maindomain}|$(echo "$DOMAIN_NAMES" | cut -d',' -f 1)|g; \
  s|{admindomain}|$ADMIN_DOMAIN|g; s|{setup_password}|$padmin_setup_hash|" $padmin_conf
pma_db_password=$(/usr/local/sbin/secrets get pma_db_password)
pma_blowfish_secret=$(/usr/local/sbin/secrets get pma_blowfish_secret)
sed -i "s/{pmapassword}/$pma_db_password/; s/{blowfish_secret}/$pma_blowfish_secret/" $pma_conf
set -x
custom_file /mnt/mailserver/etc/postfixadmin/custom.php "<?php" \
  "// Your PostfixAdmin settings. Flashlight's config.local.php includes this file at its end, so the values set" \
  "// here win; Flashlight upgrades never change this file. Example:" "//   \$CONF['page_size'] = '50';"
custom_file /mnt/mailserver/etc/phpmyadmin/custom.php "<?php" \
  "// Your phpMyAdmin settings. Flashlight's config.inc.php includes this file at its end, so the values set" \
  "// here win; Flashlight upgrades never change this file. Example:" "//   \$cfg['MaxRows'] = 100;"
# the configs hold database passwords (and so may the admin's files): readable by the web server only
chown root:apache $padmin_conf $pma_conf /mnt/mailserver/etc/postfixadmin/custom.php /mnt/mailserver/etc/phpmyadmin/custom.php
chmod 640 $padmin_conf $pma_conf /mnt/mailserver/etc/postfixadmin/custom.php /mnt/mailserver/etc/phpmyadmin/custom.php
#
# Databases and the PostfixAdmin superadmin (first install only; PostfixAdmin needs its config above for this)
if [ ! -f $flag ]; then
  mysql -u root < /mnt/mailserver/www/admin/phpmyadmin/sql/create_tables.sql
  mysql -u root -e "CREATE DATABASE postfix CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
  mysql -u root -e "CREATE DATABASE roundcube CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
  secret_step create the database users with their passwords
  mysql -u root -e "GRANT ALL PRIVILEGES ON postfix.* TO 'postfix'@'localhost' identified by '$db_postfix_password';"
  mysql -u root -e "GRANT ALL PRIVILEGES ON phpmyadmin.* TO 'pma'@'localhost' identified by '$pmapassword';"
  mysql -u root -e "GRANT ALL PRIVILEGES ON roundcube.* TO 'roundcube'@'localhost' identified by '$roundcubepassword';"
  set -x
  mysql -u root -e "FLUSH PRIVILEGES;"
  #
  # creating postfix db
  php /mnt/mailserver/www/admin/padmin/public/upgrade.php
  secret_step create the PostfixAdmin superadmin
  /mnt/mailserver/www/admin/padmin/scripts/postfixadmin-cli admin add $ADMIN_EMAIL --superadmin 1 --active 1 \
    --password $postfixadminpassword --password2 $postfixadminpassword
  set -x
fi
# MariaDB root password.
# A fresh MariaDB 10.11 has no anonymous users or test database, so only root needs a password (for phpMyAdmin);
# root on the server itself (shell, db-backup) keeps logging in through the unix socket without one.
if [ ! -f $flag ]; then
  secret_step set the MariaDB root password
  db_root_password="$(pwgen 16 1)"
  printf "MariaDB\n   Link: https://$ADMIN_DOMAIN/myadmin\n" >> /root/credentials
  printf "   login: root\n   password: $db_root_password\n\n" >> /root/credentials
  mysql -u root -e "ALTER USER root@localhost IDENTIFIED VIA unix_socket OR mysql_native_password USING PASSWORD('$db_root_password');"
  set -x
fi
#
rm -r /var/www
ln -s /mnt/mailserver/www /var/www
#
# Mail domains of the stack that PostfixAdmin doesn't have yet are added at every install (no limits, with the
# abuse@ and postmaster@ aliases from config.local.php). Existing domains, mailboxes and aliases are never
# changed, and domains removed from the stack stay in PostfixAdmin: deleting one would delete its mailboxes.
pfa_cli=/mnt/mailserver/www/admin/padmin/scripts/postfixadmin-cli
for domain in ${DOMAIN_NAMES//,/ }; do
  if ! $pfa_cli domain view $domain > /dev/null 2>&1; then
    $pfa_cli domain add $domain --description "added from the stack's domain list" ||
      echo "PostfixAdmin: could not add domain $domain"
  fi
done
#
# The SSL certificates (certbot), on EFS
# Renewal runs from certbot-renew.timer (EPEL package, twice a day); the hooks below apply to it.
# Domain validation is DNS-01 through Route 53: certbot adds a temporary _acme-challenge TXT record to the
# domain's zone, waits until Route 53 has it on all its servers, and removes it after the check. No web server
# or open port is involved, so Apache keeps running during renewals.
if [ ! -f $flag ]; then
  # CERT_MODE=staging (stack parameter) uses the Let's Encrypt test CA: untrusted certs, no production rate limits
  certbot_test=""
  [ "$CERT_MODE" = 'staging' ] && certbot_test="--test-cert"
  # RSA: understood by every mail server and client, including old ones
  certbot certonly --dns-route53 $certbot_test --key-type rsa -d $MAIL_DOMAIN,$ADMIN_DOMAIN -m $ADMIN_EMAIL \
    --agree-tos --non-interactive
  mv /etc/letsencrypt /mnt/mailserver/etc
fi
rm -rf /etc/letsencrypt
ln -s /mnt/mailserver/etc/letsencrypt /etc/letsencrypt
# only when a new certificate was actually issued: services reload it, connections stay up (written at every install)
printf '#!/bin/bash\nsystemctl try-reload-or-restart postfix dovecot httpd\n' > /etc/letsencrypt/renewal-hooks/deploy/srv-reload
chmod 744 /etc/letsencrypt/renewal-hooks/deploy/srv-reload
# CertificateMode can be switched from staging to production with a stack update: the next instance replaces
# the test certificate on EFS with a trusted one (same names and key type; renewals then use production too).
# If that fails (e.g. Let's Encrypt limits), or takes more than 5 minutes, the server keeps working on the test
# certificate.
if [ "$CERT_MODE" = 'production' ] && \
   openssl x509 -in /etc/letsencrypt/live/$MAIL_DOMAIN/cert.pem -noout -issuer | grep -q STAGING; then
  if timeout -k 10 5m certbot certonly --dns-route53 --key-type rsa -d $MAIL_DOMAIN,$ADMIN_DOMAIN -m $ADMIN_EMAIL \
       --cert-name $MAIL_DOMAIN --force-renewal --agree-tos --non-interactive; then
    /usr/local/sbin/instance-log CERT "test certificate replaced with a trusted one (CertificateMode=production)"
  else
    /usr/local/sbin/instance-log CERT "trusted certificate NOT issued, keeping the test one (details in the install log)"
  fi
fi
#
# DKIM, SPF and DMARC. Run at every install, so the server follows the stack's domain list:
# keys of removed domains are deleted, new domains get a key, and the DNS records are brought up to date.
dkim=/mnt/mailserver/etc/postfix/dkim
mkdir -p $dkim
# our OpenDKIM config, rewritten at every install from the release (it stays next to the keys)
put opendkim.conf $dkim
# sign and verify; sign only when Rspamd verifies incoming mail (see opendkim.conf)
dkim_mode=sv
[ "$ANTISPAM" = 'ENABLED' ] && dkim_mode=s
sed -i "s/{Mode}/$dkim_mode/" $dkim/opendkim.conf
IFS=',' read -ra domains <<< "$DOMAIN_NAMES"
# without a domain list every key would look unused: keep them all and stop
[ ${#domains[@]} -gt 0 ] || { echo "base.sh: no mail domains, DKIM keys left as they are"; exit 1; }
for dir in $(find $dkim -mindepth 1 -maxdepth 1 -type d -printf '%f\n'); do
  [[ " ${domains[*]} " == *" $dir "* ]] || rm -r "$dkim/$dir"
done
: > $dkim/keytable
: > $dkim/signingtable
for domain in "${domains[@]}"; do
  if [ ! -d $dkim/$domain ]; then
    mkdir $dkim/$domain
    opendkim-genkey -b 2048 -D $dkim/$domain -d $domain -s mail
  fi
  echo "mail._domainkey.$domain $domain:mail:$dkim/$domain/mail.private" >> $dkim/keytable
  echo "*@$domain mail._domainkey.$domain" >> $dkim/signingtable
done
# the private keys are readable by OpenDKIM only
chown -R root:opendkim $dkim
find $dkim -type d -exec chmod 750 {} +
find $dkim -type f -exec chmod 640 {} +
put dnsupd.py /usr/local/sbin/dnsupd.py
chmod 700 /usr/local/sbin/dnsupd.py
# On data that exist the records are there from the installs before, so mail works also when Route 53 doesn't answer, and
# the install goes on. But a domain that has just been added has none yet, so the admin must know, and gets the command.
# A first install ends here: without its records the mail of every domain would fail the checks of other servers
if ! timeout -k 10 2m /usr/local/sbin/dnsupd.py "$DOMAIN_NAMES" "$DOMAIN_ZONE_IDS" "$EIP" "$MAIL_DOMAIN"; then
  if [ ! -f $flag ]; then stop_install "the DNS records can't be written to Route 53 (details in the install log)"; fi
  dns_command="sudo /usr/local/sbin/dnsupd.py $DOMAIN_NAMES $DOMAIN_ZONE_IDS $EIP $MAIL_DOMAIN"
  /usr/local/sbin/instance-log WARN "the DNS records of the mail domains (DKIM, SPF, DMARC) weren't all checked, Route 53 didn't answer or refused (details in the install log). Once it answers, run: $dns_command"
  timeout 1m /usr/local/sbin/install-finish alert "the DNS records weren't checked" \
    "The install of the new server goes on, but the DNS records of the mail domains (DKIM, SPF, DMARC) couldn't all be checked: Route 53 didn't answer or refused.

Records that were there stay as they are. A domain that you have just added may have none yet: other servers may refuse its mail or take it for spam until it has.

Once Route 53 answers again, run on the server: $dns_command
Its last line names the domains that weren't done; without such a line everything is in order." || true
fi
# OpenDKIM reads our config on EFS (local file, rewritten at every install)
echo "OPTIONS=\"-x $dkim/opendkim.conf\"" > /etc/sysconfig/opendkim
efs_unit opendkim
at_boot opendkim
#
# Flashlight's scripts on the EFS: those that the cron jobs below run, and replace-instance, which stops the services
# and asks the Auto Scaling group for a new instance. Only on Spot: the watcher of AWS's interruption notice
# (autoshutdown) and the weekly price check, which both call it. Events go to /mnt/mailserver/log/instance.log
for tool in $automation; do
  put $tool /mnt/mailserver/automation/
  chmod 700 /mnt/mailserver/automation/$tool
done
if [ "$INSTANCE_LIFECYCLE" = 'Spot' ]; then
  for tool in spot-instance-shutdown spotprices.py; do
    put $tool /mnt/mailserver/automation/
    chmod 700 /mnt/mailserver/automation/$tool
  done
fi
#
# The crontab is on EFS. It has our cron jobs, one block between markers, rewritten at every install, so a new release or a
# stack update changes them. Lines outside the block are the admin's and stay as they are.
# (The block also stays on the instance: if a stack update with other parameters fails, services-shutdown puts it back. And
# install-finish takes the agent's command from it, for the report after the install)
crontab=/mnt/mailserver/etc/crontab
if [ ! -f $flag ]; then
  # no cron mail: jobs write their own logs to /mnt/mailserver/log
  sed -i 's/^MAILTO=.*/MAILTO=""/' /etc/crontab
  mv /etc/crontab $crontab
fi
rm -f /etc/crontab
ln -s $crontab /etc/crontab
# The telemetry's time of day comes from the installation's ID, the end of the config bucket's name: always the same on one
# server, and spread over the day between servers. By its checksum, as most of the IDs themselves are round numbers
telemetry_id=${BUCKET_CONFIG: -8}
telemetry_minute=$((0x$(printf %s $telemetry_id | md5sum | cut -c 1-8) % 1440))
{
  echo '# Flashlight begin: our jobs, rewritten at every install (add your own jobs outside this block)'
  echo 'MAILTO=""'
  # database backups, kept 28 days
  echo '55  22  *  *  * root /mnt/mailserver/automation/db-backup'
  # mailboxes deleted in PostfixAdmin: their mail goes to the trash, kept 30 days
  echo '*/10 *  *  *  * root /mnt/mailserver/automation/mailbox-cleanup'
  # spot instances: weekly price check, Saturday -> Sunday night
  [ "$INSTANCE_LIFECYCLE" = 'Spot' ] && echo '15   1  *  *  0 root /mnt/mailserver/automation/spotprices.py'
  # scheduled rebuild (stack parameter RebuildAfterDays, 0 = off), two hours after the price check
  [ "$REBUILD_AFTER_DAYS" -gt 0 ] && echo "15   3  *  *  0 root /mnt/mailserver/automation/rebuild-check $REBUILD_AFTER_DAYS"
  # spam filter: warns the admin about mailboxes that may have been taken over (sending limits, outgoing spam)
  [ "$ANTISPAM" = 'ENABLED' ] && echo "*/10 *  *  *  * root /mnt/mailserver/automation/outbound-alert $ADMIN_EMAIL $(echo "$DOMAIN_NAMES" | cut -d',' -f 1) $ADMIN_DOMAIN"
  # spam filter: a WARN line in instance.log while its data in Valkey take more than 85% of the memory cap
  [ "$ANTISPAM" = 'ENABLED' ] && echo '40   5  *  *  * root /mnt/mailserver/automation/valkey-check'
  # the night's snapshot for the admin site's "Mail storage statistics" page (an hour after the scheduled rebuild)
  echo "15   4  *  *  * root /mnt/mailserver/automation/storage-stats $MAIL_STORAGE $AWS_REGION"
  # the telemetry, a short report to the author of Flashlight (docs/ARCHITECTURE.md, "Telemetry")
  printf '%-3s %2s  *  *  * root %s\n' $((telemetry_minute % 60)) $((telemetry_minute / 60)) \
    "/mnt/mailserver/automation/agent.py --id $telemetry_id --version $installer_release \
--domains ${#domains[@]} --storage $MAIL_STORAGE --region $AWS_REGION --lifecycle $INSTANCE_LIFECYCLE --timezone $TIMEZONE \
--certificate $CERT_MODE"
  echo '# Flashlight end'
} > /usr/local/etc/flashlight-crontab
{
  # everything outside our block
  awk '/^# Flashlight begin/ {skip=1} !skip {print} /^# Flashlight end/ {skip=0}' $crontab
  cat /usr/local/etc/flashlight-crontab
} > $crontab.new
mv $crontab.new $crontab
#
# Postfix: its lookups in the PostfixAdmin database, the admin's own settings, and the mail queue, which stays on EFS.
# The lookups hold the database's password: root and the postfix group only
# (the password is read in a separate assignment, so a missing secret stops the install)
mkdir -p /etc/postfix/mysql
for map in $postfix_maps; do
  put $map.cf /etc/postfix/mysql/
done
secret_step write the database password into the Postfix lookups
postfix_db_password=$(/usr/local/sbin/secrets get postfix_db_password)
sed -i "s/{database_password}/$postfix_db_password/" /etc/postfix/mysql/*.cf
set -x
chown root:postfix /etc/postfix/mysql/*.cf
chmod 640 /etc/postfix/mysql/*.cf
# the admin's own settings, applied over ours one by one (a continuation line, starting with a space, belongs
# to the setting above it); a setting postconf rejects is reported and skipped
custom_file /mnt/mailserver/etc/postfix/main.local.cf \
  "# Your Postfix settings, in main.cf format. At every install (a new server, not a reboot) each setting here is" \
  "# applied over Flashlight's /etc/postfix/main.cf with \"postconf -e\" (it replaces ours or is added), so the values" \
  "# set here win; Flashlight upgrades never change this file. Lookup tables of yours can stay next to it" \
  "# (types regexp: and texthash:). To apply a change now: rerun the same postconf -e line, then" \
  "# \"systemctl reload postfix\". Example:" "#   message_size_limit = 31457280"
awk '/^[[:space:]]*(#|$)/ {next} /^[[:space:]]/ {setting = setting " " $0; next}
     {if (setting != "") print setting; setting = $0} END {if (setting != "") print setting}' \
  /mnt/mailserver/etc/postfix/main.local.cf |
  while IFS= read -r setting; do
    postconf -e "$setting" || echo "main.local.cf: postconf rejected: $setting"
  done
# DKIM keys and OpenDKIM's config stay on EFS in /mnt/mailserver/etc/postfix/dkim (see the DKIM part above),
# used by that path everywhere: a link to it in /etc/postfix makes Postfix warn about the link's permissions.
# Whatever else is in /mnt/mailserver/etc/postfix is the admin's: tables that main.local.cf names (INSTALL.md)
# the mail queue lives on EFS
if [ ! -f $flag ]; then
  mv /var/spool/postfix /mnt/mailserver/spool
fi
rm -rf /var/spool/postfix
ln -s /mnt/mailserver/spool/postfix /var/spool/postfix
efs_unit postfix
# But for its lock files (pid/ in the queue), which stay on the instance, on a small RAM disk: Postfix's processes take
# turns at a port with a lock on a file there. When the connection to the EFS breaks and is made anew (a few times a
# day, seen in /proc/self/mountstats), EFS keeps a lock of the old connection for up to 90 seconds, and so long nobody
# who connects to the port gets a greeting.
echo 'tmpfs /mnt/mailserver/spool/postfix/pid tmpfs mode=0755,size=1m,_netdev 0 0' >> /etc/fstab
sed -i 's|^RequiresMountsFor=.*|& /mnt/mailserver/spool/postfix/pid|' /etc/systemd/system/postfix.service.d/efs.conf
systemctl daemon-reload
# (missing after an incomplete restore from a copy of the EFS, for example: Postfix makes the queue's other folders itself)
mkdir -p /mnt/mailserver/spool/postfix/pid
mount /mnt/mailserver/spool/postfix/pid
#
# Dovecot: its lookups in the PostfixAdmin database, and the admin's own settings
put dovecot-mysql.conf /etc/dovecot
# (a separate assignment, so a missing secret stops the install instead of leaving an empty password)
secret_step write the database password into the Dovecot lookups
postfix_db_password=$(/usr/local/sbin/secrets get postfix_db_password)
sed -i "s/{database_password}/$postfix_db_password/" /etc/dovecot/dovecot-mysql.conf
set -x
# the lookup file holds the database password: root and Dovecot only
chown root:dovecot /etc/dovecot/dovecot-mysql.conf
chmod 640 /etc/dovecot/dovecot-mysql.conf
custom_file /mnt/mailserver/etc/dovecot/custom.conf \
  "# Your Dovecot settings. Flashlight's /etc/dovecot/dovecot.conf includes this file at its end, so the values" \
  "# set here win; Flashlight upgrades never change this file. Reload Dovecot after editing (systemctl reload" \
  "# dovecot). Example:" "#   protocol imap {" "#     mail_max_userip_connections = 50" "#   }" \
  "#" \
  "# Trash and spam folders in another language (or of other names): see INSTALL.md, Customizing the server." \
  "# Remove the \"#\" in front of the lines you need and put your folder names in. Example:" \
  "#   namespace inbox {" \
  "#     mailbox \"Удаленные\" {" \
  "#       special_use = \\Trash" \
  "#       autoexpunge = 30d" \
  "#     }" \
  "#     mailbox \"Нежелательная почта\" {" \
  "#       special_use = \\Junk" \
  "#       autoexpunge = 30d" \
  "#     }" \
  "#     mailbox \"Gelöschte Elemente\" {" \
  "#       special_use = \\Trash" \
  "#       autoexpunge = 30d" \
  "#     }" \
  "#     mailbox \"Junk-E-Mail\" {" \
  "#       special_use = \\Junk" \
  "#       autoexpunge = 30d" \
  "#     }" \
  "#   }" \
  "#   plugin {" \
  "#     # Two rules per spam folder, numbered from 21 on without gaps (1 to 20 are Flashlight's)" \
  "#" \
  "#     # --- 21: moved into «Нежелательная почта»: spam ---" \
  "#     imapsieve_mailbox21_name = Нежелательная почта" \
  "#     imapsieve_mailbox21_causes = COPY APPEND" \
  "#     imapsieve_mailbox21_before = file:/etc/dovecot/sieve/learn-spam.sieve" \
  "#" \
  "#     # --- 22: moved out of «Нежелательная почта»: not spam ---" \
  "#     imapsieve_mailbox22_name = *" \
  "#     imapsieve_mailbox22_from = Нежелательная почта" \
  "#     imapsieve_mailbox22_causes = COPY" \
  "#     imapsieve_mailbox22_before = file:/etc/dovecot/sieve/learn-ham.sieve" \
  "#" \
  "#     # --- 23: moved into «Junk-E-Mail»: spam ---" \
  "#     imapsieve_mailbox23_name = Junk-E-Mail" \
  "#     imapsieve_mailbox23_causes = COPY APPEND" \
  "#     imapsieve_mailbox23_before = file:/etc/dovecot/sieve/learn-spam.sieve" \
  "#" \
  "#     # --- 24: moved out of «Junk-E-Mail»: not spam ---" \
  "#     imapsieve_mailbox24_name = *" \
  "#     imapsieve_mailbox24_from = Junk-E-Mail" \
  "#     imapsieve_mailbox24_causes = COPY" \
  "#     imapsieve_mailbox24_before = file:/etc/dovecot/sieve/learn-ham.sieve" \
  "#" \
  "#     # --- all your trash and spam folders: moving out of a spam folder into one of these doesn't teach \"not spam\" ---" \
  "#     sieve_env_custom_no_ham = Удаленные|Нежелательная почта|Gelöschte Elemente|Junk-E-Mail" \
  "#   }"
#
# Installing Roundcube (webmail) with the optional Larry skin (users pick it in their settings)
if [ ! -f $flag ]; then
  mkdir /var/www/webmail
  tar xzf $FLASHLIGHT_FILES/$rc_tar -C /var/www/webmail --strip-components=1 --no-same-owner
  /usr/local/sbin/upgrade-data set roundcube $rc_tar
  mkdir /var/www/webmail/skins/larry
  tar xzf $FLASHLIGHT_FILES/$larry_tar -C /var/www/webmail/skins/larry --strip-components=1 --no-same-owner
  /usr/local/sbin/upgrade-data set larry $larry_tar
  # the web installer isn't needed: the database and the config are prepared here
  rm -rf /var/www/webmail/installer /var/www/webmail/public_html/installer.php
  chown -R webmail: /var/www/webmail/temp /var/www/webmail/logs
  secret_step generate the Roundcube encryption key
  /usr/local/sbin/secrets set roundcube_des_key "$(pwgen 32 1)"
  set -x
  mysql roundcube < /var/www/webmail/SQL/mysql.initial.sql
else
  # an older package on existing data: updated by its recipe in upgrade-data, as PostfixAdmin above
  /usr/local/sbin/upgrade-data app roundcube $rc_tar
  /usr/local/sbin/upgrade-data app larry $larry_tar
fi
# Our Roundcube config, rebuilt at every install from the release with the values from the secrets file; it ends by
# including the admin's own settings from EFS (custom.inc.php), so those win
rc_conf=/var/www/webmail/config/config.inc.php
put config.inc.php.rc $rc_conf
rc_antispam=""
[ "$ANTISPAM" = 'ENABLED' ] && rc_antispam=", 'markasjunk'"
secret_step write the database password and the encryption key into the Roundcube config
rc_db_password=$(/usr/local/sbin/secrets get roundcube_db_password)
rc_des_key=$(/usr/local/sbin/secrets get roundcube_des_key)
sed -i "s|{des_key}|$rc_des_key|; s|{RoundcubePassword}|$rc_db_password|; s|{AntispamPlugins}|$rc_antispam|" $rc_conf
set -x
custom_file /mnt/mailserver/etc/roundcube/custom.inc.php "<?php" \
  "// Your Roundcube settings. Flashlight's config/config.inc.php includes this file at its end, so the values set" \
  "// here win; Flashlight upgrades never change this file. Example:" "//   \$config['product_name'] = 'My Mail';"
# the config holds the database password and the encryption key (and so may the admin's file): readable by
# Roundcube's own PHP-FPM pool only, not by the admin site's
chown root:webmail $rc_conf /mnt/mailserver/etc/roundcube/custom.inc.php
chmod 640 $rc_conf /mnt/mailserver/etc/roundcube/custom.inc.php
# Roundcube's logs on EFS (errors.log, sendmail.log ...) are rotated weekly by the system's logrotate and kept
# 13 weeks, like the other logs. Roundcube opens the file for every line, so it needs no reload; fail2ban follows
# the rotated errors.log by itself.
cat > /etc/logrotate.d/roundcube <<'EOF'
# Flashlight: Roundcube logs on EFS. DON'T EDIT: rewritten at every install from the Flashlight release.
/mnt/mailserver/www/webmail/logs/*.log {
    su webmail webmail
    weekly
    rotate 13
    compress
    delaycompress
    missingok
    notifempty
    create 640 webmail webmail
}
EOF
#
# The calendar (always on): its programs (above), then its databases. Events and calendars live in the caldav database, the
# plugins' own tables in Roundcube's; the schemas are brought up to date at every install (what is there stays).
# (A changed file gets this install's time. Roundcube puts the time into the address of a script, so browsers fetch it anew,
# and keep the others)
rc_plugins=/var/www/webmail/plugins
dav_dir=/var/www/dav
mkdir -p $dav_dir/logs
same_files $cal_files/plugins $rc_plugins calendar libcalendaring libkolab domain_directory client_address
same_files $cal_files/dav $dav_dir vendor caldav-server.php
# its PHP errors and failed sign-ins (the fail2ban jail dav-auth needs the file before the first one)
chown dav: $dav_dir/logs
[ -f $dav_dir/logs/auth.log ] || install -o dav -g dav -m 640 /dev/null $dav_dir/logs/auth.log
secret_step set up the CalDAV database user and the key of the CalDAV sign-in cache
if ! caldav_db_password=$(/usr/local/sbin/secrets get caldav_db_password 2> /dev/null); then
  caldav_db_password=$(pwgen 32 1)
  /usr/local/sbin/secrets set caldav_db_password "$caldav_db_password"
  printf "MariaDB\n   login: caldav\n   password: $caldav_db_password\n\n" >> /root/credentials
fi
if ! caldav_cache_key=$(/usr/local/sbin/secrets get caldav_cache_key 2> /dev/null); then
  caldav_cache_key=$(pwgen 32 1)
  /usr/local/sbin/secrets set caldav_cache_key "$caldav_cache_key"
fi
mysql -u root -e "CREATE DATABASE IF NOT EXISTS caldav CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
  CREATE USER IF NOT EXISTS 'caldav'@'localhost' IDENTIFIED BY '$caldav_db_password';
  ALTER USER 'caldav'@'localhost' IDENTIFIED BY '$caldav_db_password';
  GRANT SELECT, INSERT, UPDATE, DELETE ON caldav.* TO 'caldav'@'localhost';"
# the key of Dovecot's hand-over of letters about meetings (imip above). It stays the same: config.php is on the EFS,
# Dovecot's copy on the instance, and after a failed stack update the previous instance comes back with its old copy
if ! imip_key=$(/usr/local/sbin/secrets get imip_key 2> /dev/null); then
  imip_key=$(pwgen 32 1)
  /usr/local/sbin/secrets set imip_key "$imip_key"
fi
printf '<?php\nreturn [%s];\n' \
  "'db_pass' => '$caldav_db_password', 'cache_key' => '$caldav_cache_key', 'imip_key' => '$imip_key'" > $dav_dir/config.php
printf '%s' "$imip_key" > /etc/dovecot/sieve/imip.key
chown root:vmail /etc/dovecot/sieve/imip.key
chmod 640 /etc/dovecot/sieve/imip.key
set -x
# the config holds the database password: readable by the CalDAV server's pool only
chown root:dav $dav_dir/config.php
chmod 640 $dav_dir/config.php
# the admin's calendar settings: created once, read by the CalDAV server (dav) at every delivery, written by root
custom_file /mnt/mailserver/etc/calendar/custom.ini \
  "; Flashlight calendar settings. Remove \";\" to change a value; a missing or commented-out" \
  "; setting keeps its default (shown). Read at every delivery; upgrades never change this file." "" \
  "; invitations of people outside into the calendar: all, known (people the user wrote to" \
  "; or has in contacts), no" ";invitations_from_outside = known" "" \
  "; answers of people outside into the meeting: yes, no" ";answers_from_outside = yes"
chown root:dav /mnt/mailserver/etc/calendar/custom.ini
chmod 640 /mnt/mailserver/etc/calendar/custom.ini
mysql -u root caldav < $FLASHLIGHT_FILES/caldav.sql
# The plugins' tables in Roundcube's database: made from the plugin's initial SQL while its version isn't recorded
# yet, then brought up to date by Roundcube's own tool, which applies the plugin's newer SQL files (it would apply
# all of them, from 2012 on, to a database without the plugin's tables)
for schema in libkolab:libkolab/SQL calendar-caldav:calendar/drivers/caldav/SQL; do
  name=${schema%%:*} dir=$rc_plugins/${schema#*:}
  if [ -z "$(mysql -u root -N roundcube -e "SELECT value FROM system WHERE name = '$name-version'")" ]; then
    mysql -u root roundcube < $dir/mysql.initial.sql
  # (a plugin without newer SQL files has no mysql/ folder, and the tool fails without one)
  elif [ -d $dir/mysql ]; then
    php /var/www/webmail/bin/updatedb.sh --package=$name --dir=$dir
  fi
done
# (Roundcube's tool runs as root: a log it may have started stays the webmail user's)
chown -R webmail: /var/www/webmail/temp /var/www/webmail/logs
# what the "Colleagues" address book reads of PostfixAdmin's database (views made by root)
mysql -u root roundcube < $FLASHLIGHT_FILES/directory-views.sql
# the CalDAV server names calendars after their owners (the mailboxes' addresses and names) and asks whether a
# user knows the organizer of an invitation from outside (the addresses the user wrote to or has in contacts)
mysql -u root -e "GRANT SELECT ON roundcube.directory_mailbox TO 'caldav'@'localhost';
  GRANT SELECT ON roundcube.calendar_known_address TO 'caldav'@'localhost';"
cat > /etc/logrotate.d/flashlight-dav <<'EOF'
# Flashlight: the CalDAV server's logs on EFS. DON'T EDIT: rewritten at every install from the Flashlight release.
/mnt/mailserver/www/dav/logs/*.log {
    su dav dav
    weekly
    rotate 13
    compress
    delaycompress
    missingok
    notifempty
    create 640 dav dav
}
EOF
#
# Apache: the pages of the admin site, and the admin's own settings: custom.conf (global, read after ours), custom-mail.conf
# and custom-admin.conf (included inside our webmail and administration sites).
# The start page (behind the site password): links to the admin tools, Rspamd only with Antispam.
# Without it, the bare address shows Apache's test page.
put admin-index.html /var/www/admin/index.html
sed -i "s/{MailDomain}/$MAIL_DOMAIN/g; s/{Version}/$(/usr/local/sbin/upgrade-data release)/g" /var/www/admin/index.html
[ "$ANTISPAM" = 'ENABLED' ] || sed -i '/<!-- rspamd -->/,/<!-- \/rspamd -->/d' /var/www/admin/index.html
chmod 644 /var/www/admin/index.html
# the admin site's icon in the browser tab (also served for /favicon.ico, sites.conf)
put favicon.svg /var/www/admin/favicon.svg
chmod 644 /var/www/admin/favicon.svg
# the "Mail storage statistics" page (reads the flashlight database that storage-stats fills every night)
mkdir -p /var/www/admin/storage_stats
put storage-stats.php /var/www/admin/storage_stats/index.php
sed -i "s/{MailDomain}/$MAIL_DOMAIN/g; s/{Version}/$(/usr/local/sbin/upgrade-data release)/g" \
  /var/www/admin/storage_stats/index.php
chmod 644 /var/www/admin/storage_stats/index.php
# the admin's thresholds for the page's amber marks: created once, read by the page (apache), written by root only
custom_file /mnt/mailserver/etc/storage-stats/custom.ini \
  "; Your thresholds for the amber marks of the Mail storage statistics page (admin site, /storage_stats/)." \
  "; The page reads this file at every visit; Flashlight upgrades never change it." \
  "; Remove the \";\" in front of a line to change its value (whole numbers above 0)." "" \
  "; more unread messages in the Inbox than this" ";unread_max = 400" \
  "; unread messages in the Inbox grown by more than this in 30 days" ";unread_growth = 200" \
  "; more of the quota used than this, in percent" ";quota_full = 90"
chown root:apache /mnt/mailserver/etc/storage-stats/custom.ini
chmod 640 /mnt/mailserver/etc/storage-stats/custom.ini
custom_file /mnt/mailserver/etc/httpd/custom.conf \
  "# Your Apache settings: global ones, or your own sites. Apache reads this file after Flashlight's" \
  "# /etc/httpd/conf.d/sites.conf (as zz-custom.conf); Flashlight upgrades never change this file." \
  "# Settings for the webmail or the administration site go to custom-mail.conf / custom-admin.conf." \
  "# Reload Apache after editing (apachectl configtest && systemctl reload httpd). Example:" \
  "#   Timeout 120"
custom_file /mnt/mailserver/etc/httpd/custom-mail.conf \
  "# Your settings inside the webmail site (https://$MAIL_DOMAIN), included at the end of it." \
  "# Flashlight upgrades never change this file. Reload Apache after editing. Example:" \
  "#   Header always set Referrer-Policy \"same-origin\""
custom_file /mnt/mailserver/etc/httpd/custom-admin.conf \
  "# Your settings inside the administration site (https://$ADMIN_DOMAIN), included at the end of it." \
  "# Flashlight upgrades never change this file. Reload Apache after editing." \
  "# Example, the site password and your own addresses only:" \
  "#   <Location \"/\">" "#     <RequireAll>" "#       Require valid-user" "#       Require ip 203.0.113.0/24" \
  "#     </RequireAll>" "#   </Location>"
ln -sf /mnt/mailserver/etc/httpd/custom.conf /etc/httpd/conf.d/zz-custom.conf
# the package's httpd.conf needs its DocumentRoot to exist (/var/www is on EFS); nothing is served from it
mkdir -p /var/www/html
#
# The spam filter: what it keeps on EFS, the password of its web interface, and the admin's own settings
if [ "$ANTISPAM" = 'ENABLED' ]; then
  # Valkey's data. The owner is set at every install: up to Flashlight 1.3 the user's ID came with the package, and a folder
  # restored by hand may have any.
  install -d -m 750 /mnt/mailserver/valkey
  chown -R valkey:valkey /mnt/mailserver/valkey
  # Rspamd's own data on EFS: the settings changed in its web interface, its statistics and graphs, and the
  # whitelist of partner domains the admin keeps there (the owner is set at every install, as valkey's)
  install -d -m 755 /mnt/mailserver/rspamd
  if [ ! -f /mnt/mailserver/rspamd/whitelist-domains.map ]; then
    printf '%s\n' "# Partner domains whose mail is never sent to Junk by its spam score. Mail with a virus or a blocked" \
      "# attachment is still rejected. The mail must really come from the domain: its SPF lets the sending server" \
      "# send for it, or it carries the domain's DKIM signature. One domain per line; edit it in the Rspamd web" \
      "# interface (Configuration, Lists) or here. Flashlight upgrades never change this file." \
      > /mnt/mailserver/rspamd/whitelist-domains.map
  fi
  # The list of addresses that forward outside (forwarding-list, for FORWARDING_RCPT above) and the admin's
  # exclusions for it. The feature is on only while the admin's crontab runs the script: otherwise the list is
  # emptied here, so a list left from before stops refusing mail; when on, it is refreshed now.
  custom_file /mnt/mailserver/etc/rspamd/forwarding.conf \
    "# Refusing Junk to addresses that forward outside (Flashlight's INSTALL guide, \"The spam filter\")." "#" \
    "# Mail that would go to Junk (6 points or more) is refused, instead of forwarded, when it goes to an address" \
    "# whose alias forwards to an outside mailbox (Gmail, for example). Off by default. To turn it on, add this line" \
    "# to /mnt/mailserver/etc/crontab, outside the Flashlight block:" \
    "#   */15 * * * * root /mnt/mailserver/automation/forwarding-list" \
    "# To turn it off, remove the line and run:" "#   sudo /mnt/mailserver/automation/forwarding-list --clear" "#" \
    "# Addresses that keep forwarding everything: one \"exclude = PATTERN\" line each, as many as needed (shell" \
    "# patterns, case doesn't matter). Spam complaints to abuse@ often look like spam themselves. Examples:" \
    "#   exclude = abuse@*" "#   exclude = postmaster@*" "#   exclude = john@example.com" "#   exclude = *@example.com" \
    "#" "# Flashlight upgrades never change this file."
  if grep -qE '^[^#]*/mnt/mailserver/automation/forwarding-list' /mnt/mailserver/etc/crontab; then
    /mnt/mailserver/automation/forwarding-list ||
      /usr/local/sbin/instance-log WARN "forwarding-list: the list of addresses that forward outside wasn't refreshed"
  else
    /mnt/mailserver/automation/forwarding-list --clear
  fi
  chown -R _rspamd:_rspamd /mnt/mailserver/rspamd
  # The password of the web interface, https://<admin domain>/rspamd/: in the secrets file and /root/credentials
  secret_step set the password of the Rspamd web interface
  if ! rspamd_password=$(/usr/local/sbin/secrets get rspamd_password 2> /dev/null); then
    rspamd_password=$(pwgen 16 1)
    /usr/local/sbin/secrets set rspamd_password "$rspamd_password"
    printf "Rspamd web interface (spam filter)\n   Link: https://$ADMIN_DOMAIN/rspamd/\n   password: $rspamd_password\n\n" \
      >> /root/credentials
  fi
  rspamd_hash=$(rspamadm pw -p "$rspamd_password")
  rspamd_conf worker-controller.inc "allow_file_and_shm_inputs = false;" "password = \"$rspamd_hash\";" \
    "enable_password = \"$rspamd_hash\";"
  set -x
  chown root:_rspamd /etc/rspamd/local.d/worker-controller.inc
  chmod 640 /etc/rspamd/local.d/worker-controller.inc
  # The admin's own settings, on EFS
  mkdir -p /mnt/mailserver/etc/rspamd/override.d
  custom_file /mnt/mailserver/etc/rspamd/override.d/README \
    "Your Rspamd settings. Put a file here with the name Rspamd uses for the settings it holds, e.g." \
    "actions.conf, rbl.conf or multimap.conf (see https://docs.rspamd.com/configuration/). A file here REPLACES" \
    "the whole section of that name, Flashlight's settings in /etc/rspamd/local.d included, so copy ours into it" \
    "and change what you need. Flashlight upgrades never change this folder. Apply a change now with" \
    "\"rspamadm configtest && systemctl reload rspamd\"."
  rm -rf /etc/rspamd/override.d
  ln -s /mnt/mailserver/etc/rspamd/override.d /etc/rspamd/override.d
  rspamadm configtest
fi
# The virus scanner's signatures (stack parameter Antivirus)
if [ "$ANTISPAM" = 'ENABLED' ] && [ "$ANTIVIRUS" = 'ENABLED' ]; then
  # (the owner is set at every install, as valkey's)
  install -d -m 755 /mnt/mailserver/clamav
  # clamd needs the signatures at its start. If the EFS has none, those downloaded in the preparation go there. (Not
  # even those: the EFS had them then, and a server without the scanner has deleted them meanwhile, at its READY)
  # They are copied as *.new and get their names when all are there: if this server goes in the middle, the next
  # install must not take a file that was cut off for a good one. (The first rm: what such a copy has left)
  rm -f /mnt/mailserver/clamav/*.new
  if ! signatures /mnt/mailserver/clamav; then
    if ! signatures /var/lib/clamav; then get_signatures; fi
    for name in $(cd /var/lib/clamav; ls *.c[lv]d); do
      cp /var/lib/clamav/$name /mnt/mailserver/clamav/$name.new
    done
    rm -f /mnt/mailserver/clamav/{main,daily,bytecode}.c[lv]d
    for name in $(cd /var/lib/clamav; ls *.c[lv]d); do
      mv /mnt/mailserver/clamav/$name.new /mnt/mailserver/clamav/$name
    done
  fi
  # (from now on they are used and updated on the EFS only)
  rm -f /var/lib/clamav/*.c[lv]d
  chown -R clamupdate:clamupdate /mnt/mailserver/clamav
  # (not earlier: until here a download goes to the instance's disk)
  sed -i 's|^#\?DatabaseDirectory .*|DatabaseDirectory /mnt/mailserver/clamav|' /etc/freshclam.conf
fi
#
# fail2ban: the admin's own settings, and what it needs on EFS
if [ "$FAIL2BAN" = 'ENABLED' ]; then
  # the admin's file starts as our commented examples (the office address, milder limits, slow guessing)
  if [ ! -f /mnt/mailserver/etc/fail2ban/custom.local ]; then
    mkdir -p /mnt/mailserver/etc/fail2ban
    put custom.local /mnt/mailserver/etc/fail2ban/custom.local
  fi
  ln -sf /mnt/mailserver/etc/fail2ban/custom.local /etc/fail2ban/jail.d/custom.local
  # a reminder for the admin, next to the credentials
  printf 'To unban an IP address banned by fail2ban:\n   fail2ban-client unban <IP>\n' > /mnt/mailserver/root/unbanip
  # the webmail jail needs its log file to exist before Roundcube's first error
  [ -f /var/www/webmail/logs/errors.log ] || install -o webmail -g webmail -m 640 /dev/null /var/www/webmail/logs/errors.log
fi
#
# ---------------------------------------------------------------------------------------------------------------------
# The end
#
# The packages that work with the data on EFS and whose version isn't fixed by the data (information only, like
# image= and os=): which versions last used the data. MariaDB, Dovecot and Valkey follow AlmaLinux; Rspamd comes
# with the release, but a new one has changed its data before (4.3.1).
/usr/local/sbin/upgrade-data set mariadb "$(rpm -q mariadb-server)"
/usr/local/sbin/upgrade-data set dovecot "$(rpm -q dovecot)"
if [ "$ANTISPAM" = 'ENABLED' ]; then
  /usr/local/sbin/upgrade-data set rspamd "$(rpm -q rspamd)"
  /usr/local/sbin/upgrade-data set valkey "$(rpm -q valkey)"
else
  /usr/local/sbin/upgrade-data set rspamd off
  /usr/local/sbin/upgrade-data set valkey off
fi
#
# Everything is in place: the services start at the boot from now on (at_boot)
systemctl enable $boot_units
#
# The services this instance runs, in one place for the helpers (they depend on the stack's parameters, and on
# what really got installed: olefy only if pip worked). running: must be up after the install (install-finish).
# efs: they write to the EFS, so they are stopped together when another instance takes over (services-shutdown)
# or this one is replaced (replace-instance); systemd orders the stops by the services' dependencies.
# (the helpers source the file, so its variable names must not clash with theirs: efs is the EFS path in
# install-finish)
running="mariadb postfix dovecot httpd php-fpm opendkim crond"
efs="mariadb postfix dovecot httpd php-fpm opendkim crond logrotate.timer certbot-renew.timer"
for unit in unbound valkey rspamd olefy clamd@scan clamav-freshclam fail2ban; do
  if systemctl is-enabled -q $unit 2> /dev/null; then running="$running $unit"; fi
done
for unit in valkey rspamd clamav-freshclam autoshutdown; do
  if systemctl is-enabled -q $unit 2> /dev/null; then efs="$efs $unit"; fi
done
printf '%s\n' "# Written by base.sh at the install: the services of this instance (they depend on the stack's parameters)" \
  "# services_running: must be up after the install (install-finish)" "services_running=\"$running\"" \
  "# services_efs: write to the EFS; stopped together when another instance takes over (services-shutdown) or" \
  "# this one is replaced (replace-instance)" "services_efs=\"$efs\"" \
  "# services_boot: start at the boot, and at the end of the install (install-finish)" "services_boot=\"${boot_units# }\"" \
  > /usr/local/etc/flashlight-services
#
# (the installer's files: every one is in its place)
rm -rf $FLASHLIGHT_FILES
