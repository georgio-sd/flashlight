<!-- Copyright 2020-2026 Samson (https://github.com/georgio-sd). SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE) -->
# How the Flashlight server works

This document describes how a Flashlight mail server is built and how it behaves: what the stacks create, how an
instance installs itself, where the data are, how mail flows through the server, how calendars work, and what
protects it. It is for administrators who want to understand the server in depth, and for developers of Flashlight.
The day-to-day tasks are in the [installation guide](INSTALL.md).

## The main idea

The data and the server are kept apart. Everything that must survive (mail, databases, certificates, keys,
passwords, the admin's settings) lives on Amazon EFS. The EC2 instance holds only the operating system and the
programs, and is disposable: any instance can be replaced at any time by a new one that installs itself from
scratch, mounts the same EFS, takes the same Elastic IP and carries on.

So there is one way the server comes into being, and it is used for everything: the first install, a Spot
interruption, a failed instance, a scheduled rebuild, a change of the instance type, an upgrade. Each of these
is "a new instance installs itself over the existing data".

## Stacks and resources

### Stage 1: `1-dns-preset.yaml`

| Resource | Purpose |
|---|---|
| Elastic IP | The server's permanent address |
| S3 config bucket | The installer files of the release; `install-logs/` (logs of failed installs, 90 days); `upload/` (the admin's folder) |
| Lambda DownloadBundles | Copies the release's installer files from the public Flashlight bucket into the config bucket. Runs when the stack is created, and on an update that changes what it is given: the mail domains, the release (its folder or its list of files) or the `Updater` switch. On the rollback of a failed first creation it empties the bucket, so CloudFormation can delete it (it tells such a rollback by the stack's status); a normal delete leaves the bucket to the admin |
| Lambda DnsPreset | Finds the newest Flashlight image (AMI) and copies it into the account's region if needed, waiting until the copy can be used; creates the A records of `mail.` and `admin.` in the main zone, and an MX record and the records that let mail programs and phones set themselves up (SRV, TXT) in every mail zone; sets reverse DNS of the Elastic IP to `mail.<main domain>`. On deletion, or when a domain leaves the list, it removes Flashlight's values from these records and from DKIM, SPF and DMARC, leaving other values of the same records alone. On the rollback of a failed first creation (its own failure, or the stack's status `ROLLBACK_IN_PROGRESS`) it removes only the A records with the stack's address, which is released next; the MX, DKIM, SPF and DMARC records stay, as the domain may have had them before the install |
| Server image (AMI), not a stack resource | DnsPreset's copy of the Flashlight image in the account's region, with its snapshot; stage 2's instances start from it. One copy serves every Flashlight stack in the region. CloudFormation doesn't know about it: it stays when the stack is deleted, and an older copy stays when a newer image comes, until you deregister it (see [Old server images](INSTALL.md#old-server-images)). Its tags: see [Tags](#tags) |
| Log groups | The logs of the two functions |

The stage 2 stack reads stage 1's outputs (the address, the bucket, the image, the domains) through
CloudFormation exports. That's why stage 1 can't change its domain list or the image while stage 2 uses them.

### Stage 2: `2-deployment.yaml`

| Resource | Purpose |
|---|---|
| VPC, Internet gateway, 3 public subnets, route table | The network, one subnet per Availability Zone (2 with TwoAZoneConf) |
| Instance security group | Inbound 22, 25, 80, 143, 443, 465, 587, 993 from anywhere |
| EFS file system, 3 mount targets, security group | The mail storage, reachable from the instance only (NFS) |
| IAM role and instance profile | What the instance may do in AWS (see [Security](#security)) |
| Launch template | Image, type, encrypted root disk, UserData |
| Auto Scaling group | Exactly one instance (min = max = 1) in any of the zones, Spot or On-Demand |
| SNS topic, up to 3 email subscriptions, CloudWatch alarm | Alert emails, only with AlertEmail (see [Alert emails](#alert-emails)) |

The Auto Scaling group uses a mixed instances policy with up to two interchangeable types (InstanceType and
InstanceType2) and, for Spot, the `price-capacity-optimized` allocation strategy. It waits up to 105 minutes for
the instance's signal (CreationPolicy); a good or a failed install ends that wait at once (see
[When an install fails](#when-an-install-fails)). A stack update that changes the launch template creates a new
Auto Scaling group (AutoScalingReplacingUpdate): the old instance runs until the new one has signalled success,
and if the new one fails, the update rolls back and the old one stays.

The template's Rules refuse combinations that can't work: a Spamhaus key or the antivirus without the spam
filter, the antivirus on small instance types, a second instance type that isn't the pair of the first (t3a for
t3, c6a for c7i, m6a for m7i: the same size and memory), a disk too small for the swap file.

### Maintenance mode: `x-maintenance.yaml`

The same template as stage 2 without the launch template, the Auto Scaling group and the alarm that watches the
group, generated from it by `build/make-maintenance.py`. Updating stage 2 to it removes the instance and keeps
everything else: the network, EFS, the IAM role, the alert topic with its confirmed subscriptions. It's used for
upgrades and for changing the domain list.

### Tags

Every resource of both stacks that can be tagged has `Name` = `<stack name>-Flashlight` and
`flashlight:installation` = the stage 1 stack name (stage 2 takes it from its DnsPreset parameter), so the two
stacks of one server have one value for the billing. The instance gets both from the Auto Scaling group
(PropagateAtLaunch); its disk and network interface get them from the launch template (TagSpecifications), as
does the launch template itself. The EFS backups (AWS Backup recovery points) get the file system's tags from
AWS Backup. The instance also has `flashlight:instance-types` and `flashlight:lifecycle`
(see above). DnsPreset tags the image copy it makes and its snapshot with `Name` = the image name
(`Flashlight AlmaLinux …`) and
`flashlight:installation` = its own stack's name: the copy counts for the server that copied it, though other
stacks in the region may use it too. Its role may tag only as it
copies (`ec2:CreateAction` = `CopyImage`), so a copy made before tags existed stays untagged until the next
image. Not tagged: what can't carry tags (the instance profile, the EFS mount targets, routes and
associations, SNS subscriptions), short-lived Spot requests, and the network objects the VPC makes by itself
(main route table, default network ACL and security group).

## The life of an instance

### Install

1. **UserData** (in the launch template) holds the stack's parameters and starts the install: it makes the AWS CLI retry
   temporary errors and `dnf` leave slow mirrors (`minrate=100k`; with its own limit of 1 KB/s a download at 6 KB/s once
   made an install take 40 minutes), installs the AWS CLI with a wrapper, `/usr/sbin/aws` (without it `aws` hangs
   while the EFS doesn't answer: at its start it looks at every entry of `/etc`, and `crontab` and `letsencrypt` there are
   links to the EFS), downloads `install-start` from
   the config bucket to `/root`, runs it and deletes it. It also reports the failure when nothing else can (see
   [When an install fails](#when-an-install-fails)).
2. **`install-start`** is the course of the install, in two parts with a restart between them. So the server in service works
   while the new one prepares itself and restarts, and nothing but the takeover happens while mail stands still:
   - the first part, from UserData: it turns SELinux off, downloads `install-finish` and `base.sh` (a missing one stops the
     install in the first minute), updates the operating system (`dnf upgrade`) and runs the first part of `base.sh`. Then
     the instance restarts, into the new kernel if the update brought one;
   - the second part, by the service `flashlight-install`: the second part of `base.sh`, `user-script.sh` and
     `install-finish result` (below).

   Each step has a time limit. How far the install is stays on the instance's disk (`/usr/local/etc/install-state`). If the
   instance restarts at any other moment than the one meant for it, or the second part ends in any way without a result,
   systemd runs what reports the install as failed (see [When an install fails](#when-an-install-fails)). A failed
   `dnf upgrade` doesn't stop the install, `base.sh` writes a `WARN` line. One that was cut off, by its limit or because
   the memory was full, may leave packages installed in part, so `base.sh` isn't run and the install fails.
   A line at the start and the end of each step (`flashlight 12:00:05 dnf upgrade: started, at most 20 minutes`) goes to
   the system log, and so do the `FAILED` lines of `install-finish`. The EC2 console shows it without SSH (the
   instance, Actions, Monitor and troubleshoot, Get system log): the last line is where the install stopped. What the
   steps print goes only to the root-only `/var/log/flashlight-install.log`. It traces every command of `base.sh`,
   except the steps that handle passwords and keys: those show only a `+ secret_step <what it does>` line, so the log,
   also its copy in the config bucket, holds no passwords.
3. **`base.sh`** does the rest, in this order.

   *First part (`base.sh prepare`), before the restart.* A server that is in service doesn't notice any of this, so if a package can't be
   installed, a file is missing or a step hangs, the install ends and mail goes on:
   - turns off what the image runs but the server doesn't need: IPv6 (the VPC has none), amazon-ssm-agent, EC2
     Instance Connect (the package is removed: its SSH key lookup needs the instance metadata, which only root may
     reach), nm-cloud-setup (it sets
     up extra IPs and network interfaces from the instance metadata, while the server has one interface with one
     IP), fwupd, the dnf cache refresh, SSSD and gssproxy;
   - downloads all of the installer's files that it needs from the config bucket, at once, and stops if one is missing;
   - mounts EFS (TLS) at `/mnt/mailserver`, with an NFS client identity of its own, and installs the helper
     scripts;
   - stops if the data on EFS belong to a newer Flashlight release or to 1.0, or if an upgrade was left open that this
     release can't undo: one from 1.0, for example, or one whose backup isn't whole;
   - makes the users that own files on the EFS, and installs the packages, those of the stack's options too (EPEL from
     the branch of this AlmaLinux minor release, a `WARN` if the pin fails; ClamAV also from the next branch, see
     [What it checks](#what-it-checks));
   - quiets known harmless warnings, rebuilds the boot image, closes the instance metadata to everyone but root and
     limits webmail's network access (nftables), creates swap and raises the inotify limit for IMAP IDLE;
   - with the antivirus, downloads the virus signatures if the EFS has none yet (it has just been switched on);
   - writes the programs' settings from the release, as far as they lie on the instance's own disk: MariaDB, Postfix,
     Dovecot, PHP, Apache, the stack's options (the spam filter: Rspamd with Valkey, Unbound and olefy; the antivirus;
     fail2ban) and Flashlight's own services. It also puts the calendar's programs together there, to compare them with
     those on EFS later. The services that keep data on EFS start only after it is mounted, and again
     by themselves 30 seconds after a crash. All of them are off until the end of the install, also those that are on with
     their package or in the image (cron, the timers): the restart that follows must not start a second MariaDB on the data
     of the server in service.

     What needs the EFS waits for the takeover, even if it looks like a setting: the passwords, the admin's own settings
     files, and whatever is made from them. The admin may still change them, and a first install has none yet.

   *Second part (`base.sh takeover`): taking the EFS over.* First `install-finish efs` waits until the EFS is mounted (see
   [below](#when-a-new-server-cant-reach-the-efs)), and doesn't let the takeover begin if AWS is just taking this Spot
   instance back. From here on mail stands still until `READY`:
   - looks at the release of the data once more, and asks EC2 whether it may take the Elastic IP (a dry run, the address
     stays where it is);
   - writes its own flag `flag-ec2id-<instance id>` on EFS, which makes any other running instance stop its
     services, and starts the install guard, which stops this install if another instance takes the EFS over
     (see [Only one instance](#only-one-instance));
   - writes the `BOOT` line, and the `WARN` lines from before the takeover; warns (`WARN`) if the stage 2 template is of
     another release than the installer files (`FLASHLIGHT_TEMPLATE` in UserData; a new release changes it, so
     a stage 2 update to it always replaces the instance);
   - waits until the previous server has stopped its services (its `STOP` line). If it still runs without that line after 3
     minutes, or is still shutting down after 10, the install ends here (see [Only one instance](#only-one-instance));
   - makes sure that no other MariaDB has the databases open and starts MariaDB;
   - takes the Elastic IP. Whatever ends the install before this leaves the address with the previous server.

   *The data, and the settings that need them.* Nothing is downloaded or installed any more. Three things still need an
   answer from outside, each with a time limit. On data that exist the install goes on without the last two:
   - EC2: whether the previous server is gone (15 seconds each time, within the 3 minutes above), and the Elastic IP (3
     minutes, then the install ends);
   - Let's Encrypt: a trusted certificate in place of the test one when CertificateMode is switched to production (5
     minutes; if it fails, the test one stays, with a `CERT` line). The certificate of a first install has only the
     limit of `base.sh` itself, and the install ends without it;
   - Route 53: the SPF, DKIM and DMARC records (2 minutes; if they can't be checked, a `WARN` line and an alert email
     with the command for later). A first install ends without them.

   The rest is done on the instance and the EFS:
   - if the data are from an older release, backs them up and upgrades them (see [UPGRADING](UPGRADING.md)); the upgrade
     stays open until READY. From its start the data are recorded as this release's, so an older instance doesn't take
     them back in the middle of it. An upgrade that another install left open (its instance was gone before READY: a Spot
     interruption, or another instance took the EFS over), to this release or an older one, may have stopped halfway, so
     the data first go back to its backup, then are upgraded afresh;
   - creates the database of the storage statistics where it is missing;
   - on existing data, updates a web application whose installed package (in `versions`) is older than the
     release's, with its own upgrade steps, a backup, and a restore on a failure;
   - on the first install only: creates the databases, the passwords, the certificates (a later install
     replaces a test certificate when CertificateMode is switched to production);
   - adds new domains of the stack to PostfixAdmin, creates DKIM keys and DNS records;
   - writes Flashlight's scripts and its block of cron jobs;
   - brings the calendar's programs on EFS up to date (only the files that differ), rebuilds the web applications' settings
     from the release, puts the passwords into the programs' settings, and applies
     the admin's own settings files;
   - at the end enables all services, records the versions of the packages that work with the data, and writes the list of
     its services for the helper scripts.
4. **`user-script.sh`**, if the admin put one into the config bucket, runs next, but not after a failed `base.sh`. It is
   stopped after 10 minutes. Its failure is reported (`USER` line) but doesn't fail the install, and so is one that is
   there but can't be downloaded.
5. **`install-finish result`** decides: on success it writes the EFS `flag` (the first install is done) and starts all
   services, in one request to systemd, so in the same order as at a boot, together with whatever `user-script.sh` has
   enabled; on failure, see below. After a failed install the services never start on a half-configured server: they are
   enabled at the very end of `base.sh` only. Nor do they on one whose EFS another instance has taken over.
6. **`install-finish ready`** follows, by a service of its own that needs neither the EFS nor cron (`flashlight-ready`, until
   the check is done; if the server restarts before that, it begins anew at the boot). When all services of the list are up and the EFS is still this
   instance's, it writes `READY` to the event log and signals SUCCESS to CloudFormation. It waits up to 6 minutes for the
   services (they start one after another, see [Services](#services)), during a stack operation not beyond the 93rd minute
   of the group's 105, which leaves time to bring the data back. Before `READY` it takes the Elastic IP once more, as an
   older instance that was just coming back may have taken it, if the install didn't learn from EC2 whether that one had
   stopped. If this fails, there is a `WARN` line and an email, and the install goes on. If CloudFormation doesn't take
   the signal, it is repeated as long as the operation runs; if the operation then fails all the same, there is a `WARN`
   line and an alert email. It needs the instance's ID from the instance metadata and waits up to 3 minutes for it;
   without it there is no check, only a `FAILED` line with the command that makes the check later.
7. **The report** of the [telemetry](#telemetry) follows, one after each install that has become `READY`, whether a first
   install, an upgrade, a rebuild or any other replacement. `install-finish ready` starts `agent.py` with the command of its
   daily job, after it has taken the Elastic IP, by which the receiving side checks the report, and after the signal. The
   script runs in a systemd unit of its own, `flashlight-agent`, and nothing waits for it: a receiving side that is down, slow
   or refuses the report can't delay `READY`, fail the install or make it bring the data back. An install that fails sends no
   report.

An install takes 6 to 10 minutes from the instance's start to READY, depending on the instance type and on
whether the antivirus database must be downloaded.

### When an install fails

`install-finish` keeps the install log in the config bucket (`install-logs/`), which survives even when the stack
rolls back and deletes the EFS, and writes a `FAILED` line naming the command that failed. A `base.sh` still
running after 30 minutes (hung on a download, for example) is stopped and fails the same way. If the install
upgraded the data from an older release, it first brings them back from the upgrade backup (`upgrade-data
rollback`, with the services that write to EFS stopped), so a failed upgrade leaves the data at the old release. If it
can't (another instance has the EFS, or the install failed before `/var/lib/mysql` was linked to the EFS), the
upgrade stays open, and the next install brings the data back first.
Then:

- **during a stack create or update:** it signals FAILURE at once, so the rollback starts in a minute instead of
  after the timeout. No retry: the person running the update takes over.
- **the new server of a planned replacement** (price check, rebuild), while the previous one is still there: it goes, and
  the previous one goes on, or comes back. No retry before the next weekly check, one alert email (see
  [Replacements](#replacements)).
- **during any other replacement by the Auto Scaling group** (Spot, health check): it tries a new
  instance after 5 minutes, up to 3 failed installs in 3 hours. After that the last instance stays up for
  diagnosis. With AlertEmail, the first failure and the last one send an alert email, and so does the first
  working install after failures (see [Alert emails](#alert-emails)). If the group doesn't take the request for a
  new instance, the instance shuts down, which terminates it, and the group starts a new one. If another instance
  took the EFS over during the 5 minutes, nothing is asked for: a new instance would take the EFS from it.

If AWS takes the new Spot instance back in the middle of its install, the install hasn't failed. The data go back as after
a failed one, but nothing is reported, no attempt is counted, and a stack operation goes on: the group starts another
instance by itself, which installs the server. The event log has a `REPLACE` line, and the install log is kept as
`install-logs/spot-...`.

The timeout of the stack (CreationPolicy, 105 minutes from the creation of the group) is only for an instance that is
gone or hangs without a word. It covers all the limits of the install together, so whatever hangs, its own
limit stops it first, and the data go back before CloudFormation deletes the instance:

| Step | Limit, minutes (one of them until KILL) | Usual |
|---|---|---|
| Start of the instance | 2 | 1 |
| AWS CLI | 6 | under 1 |
| `dnf upgrade` | 21 | 1 to 5 |
| Four downloads from the config bucket | 4 | seconds |
| `base.sh`, both parts together (the first one alone at most 18) | 31 | 3 to 10; 14 when it first undoes an unfinished upgrade |
| The restart between them | 6 | under 1 |
| Waiting for the EFS after it | 5 | seconds |
| `user-script.sh` | 11 | the admin's |
| `READY` and the Elastic IP; after a restart without the EFS 10 minutes, but never beyond the 93rd | 7 | under 1, up to 4 |
| Bringing the data back, the log, the signal | 12 | 4 to 7 |
| All | 105 | |

It also leaves room for a second instance, when AWS takes the new Spot instance back during an update: the count goes on
from the creation of the group. UserData passes the number to `install-finish` (`STACK_TIMEOUT`); without it (a stage 2
template up to 1.4) `install-finish` counts with that template's 30 minutes.

`install-finish` tells the two apart by the age of the instance's group, as the old group can replace its instance
during a stack update too (a Spot interruption at that moment, or while the update rolls back). A group older than
the operation (its `CreatedTime` against the stack's `LastUpdatedTime`) means a replacement: the instance sends no
signal to CloudFormation, which waits for the new group's instance. If its install fails, the email goes out at once,
but the next try waits until the operation has ended: a new instance of the old group would take the EFS from the one
the update installs, and make the update fail.

`install-start` ends with code 0 when its part is done and with 10 after a failure that `install-finish` has
reported. After any other code (3: it stopped with a reason; or bash's own codes, when the script broke off or was
killed) nobody has reported the failure yet, and UserData does. It stops `base.sh` and `user-script.sh`, should they
still run, and calls `install-finish result`, which brings the data back like after any failed install. A `result` that
is still at work isn't disturbed: the second call waits for it and takes its answer.

After the restart UserData isn't there any more. `flashlight-install` takes its place: whatever ends the second part, systemd
then runs `install-start ended` (`ExecStopPost`), which does the same if there is no result yet. And if the instance itself
restarts in the middle of either part, the service starts at that boot, finds the wrong word in the state file, and reports
the install as failed. Only a restart while `user-script.sh` runs does no harm, also one that the script makes itself
(`reboot`): `base.sh` has ended by then, so the install goes on at the boot, with a `USER` line, and the script isn't run
again.

If `install-finish` can't report the failure (the AWS CLI can't be installed, the config bucket can't be read, or a
`dnf upgrade` that was cut off has broken the AWS CLI), UserData does it with `curl`, which signs the requests with the
instance role's keys: FAILURE, so a stack create or update fails at once, and the alert email with the reason. Before
that it sets a shutdown in 30 minutes, which terminates the instance, and the Auto Scaling group starts a new one. Until
an install works, this repeats about every 35 minutes, with one alert email each time. In these three cases `base.sh`
hasn't run, so a server that is in service keeps the EFS.

A signal outside a stack operation does no harm: CloudFormation takes it without an error, and nothing happens (seen with
the SUCCESS after every replacement). An instance that the old group started during an update may send FAILURE this way too;
the one time that happened, CloudFormation ignored it. A SUCCESS sent again with the same instance ID while the update
still waits is taken without an error too. Only while the stack deletes the old group at the end of an update
(`UPDATE_COMPLETE_CLEANUP_IN_PROGRESS`) the answer is a `ValidationError` ("cannot be signaled"): the update has ended well
by then, so `install-finish` doesn't take it for a failure.

This also catches a stage 2 that was updated to a new release before stage 1: the config bucket has no `install-start` (up
to 1.4), nothing is installed, and the email asks about stage 1.

### When a new server can't reach the EFS

The EFS was there during the first part of the install, but after the restart its mount can fail. The mount is asked for every
minute, by `install-finish efs` in the middle of the install, and by `efs-recover` if the server restarts between the end of
the install and `READY`. If the EFS isn't there after 5 minutes (10 before `READY`):

- **During a stack create or update** the install has failed: FAILURE, and the stack is rolled back. In the middle of the
  install the previous server hasn't noticed anything, as nothing has been taken over yet. Later it has stopped its services
  but not lost its EFS, and comes back. Only after an update to a newer release it can't use the data any more: run the update
  again, the new install brings them back first.
- **In a planned replacement** the new server goes, and the previous one goes on.
- **After any other replacement by the Auto Scaling group** the previous server is gone. The new one stays and goes on trying,
  for as long as it takes, with an alert email. Another instance would need the same EFS, and after three failed installs
  nobody would try any more. When the EFS is back, the install goes on (before `READY`: the server restarts, and the email of
  `efs-recover` follows).

The `FAILED` line goes to the system log (EC2 console, Actions > Monitor and troubleshoot > Get system log), and the install
log, whose last lines say why, to the config bucket (`install-logs/`).

The connection can also break between the end of the install and `READY`. After 5 minutes or more `efs-recover` restarts the
server, and the check is made again; if `READY` had just been written, it is in the event log twice. An EFS that is mounted
but doesn't answer has no line in the event log before it answers again: the log is on it. After 10 minutes there is an email
(see [After a long break](#after-a-long-break)).

### Alert emails

Only with the AlertEmail parameter (up to 3 addresses); without it, none of this is created. Stage 2 creates an
SNS topic with an email subscription per address; AWS sends each address a confirmation email, and an address
that doesn't confirm within 48 hours is dropped by AWS. Subscriptions follow the position in the list: removing
an address subscribes the ones after it again, and each gets a new confirmation email (in a test SNS kept the
address's confirmed subscription, which AWS doesn't document, so INSTALL asks to click the link).
CloudFormation doesn't notice an address that unsubscribed or was dropped; updating the stack without it and then
with it subscribes it again. The server never subscribes anyone itself.

| Event | Sent by | Emails |
|---|---|---|
| An install after a replacement failed | `install-finish` | The first failure ("retrying"; a new instance tries 5 minutes later), the last of 3 failures within 3 hours ("server is DOWN"; that instance stays up for diagnosis), and the first working install after failures ("up again"; the newest failure log it reported is kept in `log/alert-last-failure` on EFS, so each run of failures gets one). If the stack's status can't be read, or its last operation broke off, one email ("no retry") with what to do, and no further attempt. Stack creates and updates send none: the person running them watches |
| CloudFormation didn't take the SUCCESS signal of a server that works | `install-finish` | One, also during a stack create or update: the stack rolls back and deletes this server, so the update must be run again |
| The server is READY, but its upgrade of the data couldn't be closed, or its ID couldn't be read for the check | `install-finish` | One, also during a stack create or update, with the command to run |
| A new server can't mount the EFS after a restart for 5 minutes in the middle of its install, or for 10 before `READY`, after a replacement that wasn't a planned one (see [above](#when-a-new-server-cant-reach-the-efs)) | `install-finish` | One, and that of `efs-recover` once it works |
| The Elastic IP couldn't be taken once more before `READY` | `install-finish` | One |
| The DNS records of the mail domains couldn't all be checked during an install on existing data | `base.sh` | One, also during a stack create or update, with the command to run |
| The newer instance is gone, but the older one can't read which release the data belong to for 6 minutes | `services-shutdown` | One, and one more ("up again") when it is back |
| The newer instance is gone, but the older one can't use the data | `services-shutdown` | One, when no stack operation runs any more: "its data belong to a newer release" (the admin acts), or "installing it on a new instance" (it asked for one) |
| An older instance is taking over again after a newer one is gone, but its services or the Elastic IP aren't back after 6 minutes | `services-shutdown` | One, and one more ("up again") when everything is back |
| The EFS hasn't answered the server in service for 10 minutes, or couldn't be mounted for so long after a boot | `efs-recover` | One for each break, while it lasts |
| The server restarted itself after a long break of the connection to EFS, or once the EFS could be mounted after a boot without it | `efs-recover` | One, after the restart |
| The install can't start | UserData | One per attempt, about every 35 minutes, also during a stack create or update (which then fails). No "up again" afterwards: without the bucket and EFS the instance has nowhere to record the failure |
| No instance for 15 minutes | CloudWatch alarm `<stack>-no-mail-server-instance` on the group's `GroupInServiceInstances` metric (collected only with AlertEmail, at no cost) | ALARM once, OK when an instance runs again. AWS has no capacity for the instance types (Spot or On-Demand); a normal replacement leaves the group empty for a few minutes only. A new alarm goes from INSUFFICIENT_DATA to OK and sends one OK email: when AlertEmail is set on an existing stack and when maintenance ends (the alarm is made again). A stack update keeps the alarm and its state |

At `READY`, `install-finish` also compares AlertEmail (read from the stack's parameters) with the topic's
subscriptions and writes a `WARN` line for each address that isn't confirmed yet or has no subscription. The
instance role may publish to the topic and list its subscriptions, nothing else in SNS.

The warnings about mailboxes that may have been taken over are not alert emails: `outbound-alert` sends them as
ordinary mail to AdminEmail (see [Outgoing mail and compromised
mailboxes](#outgoing-mail-and-compromised-mailboxes)).

### Replacements

| Cause | What happens |
|---|---|
| Spot interruption | `spot-instance-shutdown` (the `autoshutdown` service) watches the instance metadata for the 2-minute notice. On it, `replace-instance` stops the services cleanly and asks the Auto Scaling group for a new instance |
| Weekly Spot price check (Spot only) | `spotprices.py`, Saturday-to-Sunday night 01:15: compares the current price of this instance's pool (type and zone) with every pool the group may use (InstanceType and InstanceType2 in each zone). If it is 25% or more above the second cheapest pool, a planned replacement follows (below); the group picks the new pool by its own strategy, which may pass over the cheapest one, so at least two pools must be well below. An instance younger than 14 days and a group of only two pools are left alone. Current prices, not averages: they move a few percent a day, while a week can shift them by 40% |
| Scheduled rebuild | `rebuild-check`, Sundays 03:15: once the current instance is older than RebuildAfterDays (counted from the last replacement, or from the first install if there was none; reboots don't reset it), a planned replacement follows (below), so the server runs on current packages |
| Failed instance | The Auto Scaling group's EC2 health check replaces it |
| Failed install after a replacement | `install-finish` terminates the instance and the group starts a new one, up to 3 installs in 3 hours (see [When an install fails](#when-an-install-fails)) |
| Stack update that changes the launch template (image, instance type, a parameter the install uses) | A new Auto Scaling group with a new instance; the old one is removed after the new one's success |

The times are in the server's time zone (TimeZone). In each case the new instance goes through the same install.
How long mail is down, from the stop of the old server's services until those of the new one run:

- In a stack update and a planned replacement about half a minute: 24 to 40 seconds on t3.small. With the antivirus 30 to 45
  seconds for reading, and 50 to 70 for sending, as Postfix waits for the scanner.
- When the old server is gone before the new one is installed (a Spot interruption, a failed instance), for the whole
  install, 6 to 10 minutes. Less if a stack update or a planned replacement was under way already.

**A planned replacement** (`replace-instance --planned`) installs the new server first:

1. The server in service writes down on its own disk that a replacement has begun, and asks its group for a second instance.
   It doesn't begin while a stack operation runs, if the group has another instance already, or if the installer in the config
   bucket is of another release than the server (between the two stack updates of an upgrade). The event log says `not now`,
   and the next weekly check tries again.
2. The new instance installs itself like every other one, and the server in service works until the takeover.
3. At its `READY` the new server makes the group have itself only: the previous one is terminated.

Whatever goes wrong, one server is left, the one that works, and nobody has to do anything:

| What goes wrong | What is left |
|---|---|
| The install fails before the takeover, or hangs until its limit | The new instance goes. Mail wasn't down |
| It fails after the takeover | The new instance brings the data back and goes, the previous server takes its services, the EFS and the address back (`RESUME`) |
| The new instance is gone without a word (Spot, a hardware failure) | Before the takeover: the group starts another one, which goes on. After it: the previous server comes back, and sends the other one away |
| There is no capacity for a second instance | The attempt ends after an hour. Mail wasn't down |
| AWS takes the previous server back meanwhile (Spot) | It stops its services and goes. The new one is on its way already, and no third one is asked for |
| The previous server restarts, or loses its connection to the EFS | It goes on, and so does the attempt, which is on its disk |
| A stack update begins | Its own new server is installed. The one of the planned replacement goes |
| The new server can't have the previous one terminated | A `WARN` line and an email. The previous one is idle, and goes by itself 10 minutes after the new one's `READY` |

And if AWS takes the previous server back during a **stack update**, its group starts another instance in its place, beside the
one of the update. Whichever is ready first takes over, as nobody works then. But if the update's server works already, the
other one doesn't take over from it: it waits before its takeover (`install-finish efs`) until it goes with its group, or
goes on if the update fails after all and its server is gone.

A failed attempt has one alert email. The end is always made by the same command, `install-finish alone`: it asks the group,
until the group says so itself, to have this instance only. The template of stage 2 allows the group two instances and the
instance to ask for the second one (`autoscaling:SetDesiredCapacity`, its own group only). With a template up to 1.6 there is
no room for a second one, and `--planned` replaces the server at once.

### Only one instance

Two instances must never write to the same data. A stack update makes a new group while the old one still runs, and in a
planned replacement the group has two instances for a while. The `double-inst-prot` service runs `services-shutdown`, which checks the EFS flags every 15 seconds: when
a newer instance writes its flag (its packages are installed by then), this one
stops every service that writes to EFS (MariaDB, Postfix, Dovecot, Apache and PHP-FPM, OpenDKIM, Rspamd, Valkey,
the antivirus updater, cron with Flashlight's jobs, the log rotation and certificate renewal timers) and the
Spot watcher, so it can't ask for yet another instance, and waits. What keeps running only reads EFS or works
locally (fail2ban, the virus scanner, Unbound); the event log gets this instance's `STOP` line. Usually it's
terminated soon after. If instead the newer instance is terminated first (its install failed and the update
rolled back), this one takes over again: its flag, its services, the Elastic IP. It asks EC2 about the newer one right
after it has stopped, as that one may be gone already, and then every 15 seconds. The failed instance has brought
an upgrade of the data back before that. If it couldn't, this one looks at what it finds (`upgrade-data
may-resume`, every minute) and stays stopped, with a `STOP` line, when it can't use the data:

- They belong to a newer release: it waits for a new install of that release, or for the upgrade backup restored by
  hand. Once no stack operation runs any more, a `FAILED` line and an alert email say so.
- They may be changed in part (the other instance was gone in the middle of an upgrade, or of undoing this one's), or
  were brought back to an older release: only a new install can put that right. Once no stack operation runs any
  more (until then a new instance may be on its way), it sends an alert email and asks its group for a new instance.
- The file `versions` can't be read, so it isn't known: it goes on looking, after 6 minutes with a `WARN` line and an
  alert email.

Before its services start, it puts its own block of cron jobs back into the crontab: the failed install, with other
parameters, may have written another one (without the price check when changing from Spot to On-Demand, for example).
If this instance's own upgrade is still open, because it lost the EFS just before its `READY`, it closes the upgrade as
soon as the services that use the EFS run. The `RESUME` line comes only when all services are up and the address is
back. Until then it goes on trying: every minute it starts the services that aren't up, every 15 seconds it takes the
address, and after 6 minutes there is a `WARN` line and an alert email. A restart of the server in the middle changes
nothing: a mark on its disk (`/usr/local/etc/coming-back`) makes it go on where it was. If yet another instance writes
its flag meanwhile, this one stops again and leaves the address alone.

The newer instance waits until the previous server has stopped before it uses the data. It looks for the `STOP` line with
its own ID, from each server whose flag it found, and asks EC2 about those that haven't written one:

| EC2 says | What the install does |
|---|---|
| terminated, stopped, or doesn't know it | Goes on: it needs no line |
| running | Waits 3 minutes for the line, then ends |
| shutting down, stopping | May have the databases open: waits up to 10 minutes, then ends |
| nothing (no answer in all that time) | After 3 minutes a `WARN` line, and the lock of the databases decides |
| an instance of another stack (its tag `aws:cloudformation:stack-name`) | Goes on: its flag came with data restored from a copy of that server's EFS |

An install that ends there hasn't touched the databases, nor the public address, so a previous server that never stopped
goes on receiving mail. It writes the flags of the servers it asked about again: the next attempt finds them and asks once
more. Its own flag stays too, so a previous server that had no connection to the EFS sees it when the connection is back,
stops, and takes over again once the new one is gone (after a long break with the help of `efs-recover`, see [After a long
break](#after-a-long-break)). One whose `services-shutdown` doesn't run doesn't see any flag: its mail works on, but every
update ends the same way until the admin starts the service. What to do:
[UPGRADING](UPGRADING.md#if-the-previous-server-didnt-stop).

Before it starts MariaDB, `base.sh` also tries the lock that a running one holds on `mysql/aria_log_control` (it holds
another on `mysql/ibdata1`, and a second MariaDB doesn't start while they are taken). If it is still taken after 3
minutes, the install ends. It stays for up to 90 seconds after a server that was gone without a shutdown. A free lock
isn't proof, though (see [Data on EFS](#data-on-efs)), so EC2 is asked first.

An instance that is still installing is guarded the same way: from its flag on, the install guard
(`flashlight-guard.service`, `install-finish guard`) checks it every 5 seconds. Two installs can meet when the old
instance is replaced by its own group while a stack update installs the new one (a Spot interruption at that moment).
The newer flag wins: the older install is stopped at once (`base.sh` or `user-script.sh` with the command it runs, then
the services that write to EFS; `STOP ... took over the EFS before this one was READY`), and `install-finish` changes
nothing more on EFS: no rollback, no retry, `FAILED another instance took over the EFS before this install was READY`,
FAILURE to a stack operation. The instance's services aren't started, and it stays idle until it
is terminated. The same happens if the EFS is taken over at the end, just before `READY`. The newer install goes
on alone; if it finds an upgrade left open by the stopped one, it undoes it first (above).

The guard lives until `READY`, so also on an instance whose install failed and that stays up for diagnosis. MariaDB may
still run there, on the EFS, when a stack update installs the next instance. That may be days later, so the guard
stops the steps by the names of their systemd units (`flashlight-base.scope`, `flashlight-user-script.scope`), which
exist only while the step runs, and not by process numbers.

### The event log

`/mnt/mailserver/log/instance.log` has one line per event, with the time, instance ID, type and zone:

| Event | Meaning |
|---|---|
| BOOT | A new instance has taken the EFS over and starts to work on the data. Its packages are installed by then, so an install that fails earlier has no `BOOT` line |
| READY | Installed, services up |
| FAILED | An install, a data upgrade or a web application update failed, with the reason and where the log is |
| REPLACE | The instance asks for a replacement, and why |
| SHUTDOWN, REBOOT | The instance goes down or reboots; also, after the boot, that it had restarted itself after a long break of the connection to EFS |
| STOP, RESUME | The instance stops its services (before its own replacement, or for another instance that took over the EFS), or takes over again |
| UPGRADE | Data upgrades between releases, and web application updates |
| CERT | The switch from the test certificate to a trusted one (CertificateMode), or why it didn't work |
| MAILBOX | Deleted mailboxes: mail moved to the trash, a Roundcube user removed, calendars deleted (a copy kept in the trash), trash deleted for good after 30 days |
| BACKUP | The daily database dump |
| ALERT | A mailbox that may be compromised |
| CHECK, ERROR | The weekly Spot price check: its decision with the prices, or why it couldn't compare |
| WARN | Something works with less than planned or needs a look; the line says what, and often what to do. For example: the operating system wasn't updated at the install, stage 1 and stage 2 are of different releases, an alert email wasn't sent, the public address or the DNS records couldn't be checked, the spam filter's data are over 85% of Valkey's memory cap, the previous server isn't back in service after 6 minutes |
| USER | The admin's user-script.sh failed, was stopped after 10 minutes, or couldn't be downloaded |

The file isn't rotated: a server in normal use adds about 30 KB a month.

## Data on EFS

| Path | Contents |
|---|---|
| `mail/<domain>/<address>/` | Mailboxes (Maildir), owned by the `vmail` user (5000) |
| `mail/sieve/`, `mail/shared-folders/` | Users' Sieve filters, shared folders |
| `mail/.deleted/` | Mail of deleted mailboxes and their calendars as `.ics` files, kept 30 days |
| `mysql/` | MariaDB data |
| `spool/postfix/` | The Postfix queue, but for its lock files (`pid/`, see below) |
| `etc/letsencrypt/` | Certificates |
| `etc/postfix/dkim/` | DKIM keys and OpenDKIM's config |
| `etc/crontab` | The system crontab: Flashlight's block and the admin's own lines |
| `etc/<program>/` | The admin's own settings files |
| `www/admin/` | PostfixAdmin and phpMyAdmin (updated only when a release brings a newer version; their configs are rewritten at every install), the admin site's password file (`.htpasswd`, made at the first install), its start page (`index.html`), the Mail storage statistics page (`storage_stats/index.php`) and the site's icon (`favicon.svg`), the last three rewritten at every install from `apache/` |
| `www/webmail/` | Roundcube: the application (updated like the admin applications), its config (rewritten at every install), the calendar's plugins (of the release, see [Calendars and contacts](#calendars-and-contacts)), `temp/` and `logs/` (rotated weekly, kept 13 weeks) |
| `www/dav/` | The CalDAV and CardDAV server (`/var/www/dav`): its program (of the release) and its config, rewritten at every install, and `logs/` (rotated weekly, kept 13 weeks). The events are in the `caldav` database |
| `rspamd/` | The spam filter's web interface settings, statistics, graphs, whitelist |
| `valkey/` | What the spam filter has learned |
| `clamav/` | The antivirus signatures (only while Antivirus is enabled; without it a new server deletes them at `READY`) |
| `root/` | `credentials`, `secrets` (generated passwords and keys), `unbanip` (how to lift a fail2ban ban) |
| `automation/` | Flashlight's scripts: the cron jobs, the Spot watcher, `replace-instance` |
| `backup/` | Database dumps (28 days) and upgrade backups (90 days, each with its `HISTORY`; see [UPGRADING](UPGRADING.md#whats-in-backup)) |
| `log/` | `instance.log`, the log of every install (`install/`, 90 days), and the state files of the alert emails (`alert-last-failure`) and of `outbound-alert` |
| `versions` | The Flashlight release of the data, and what the last instance ran: its image and OS, the web applications, and the packages that work with the data (MariaDB, Dovecot, Rspamd, Valkey) |
| `flag`, `flag-ec2id-<id>` | The first install is done; the instance that owns the EFS now |

EFS keeps file owners as numbers, so every user that owns files on it has the same ID on every instance of every
release: Flashlight makes these users with fixed IDs before installing any package, and the packages keep them.

| User | ID | Owns on EFS |
|---|---|---|
| `vmail` | 5000 | `mail/` |
| `webmail` | 5001 | Roundcube's `temp/` and `logs/`, the group of its config |
| `dav` | 5002 | `www/dav/logs/`, the group of `etc/calendar/custom.ini` |
| `opendkim` | 5003 | the group of `etc/postfix/dkim/` |
| `valkey` | 5004 | `valkey/` |
| `_rspamd` | 5005 | `rspamd/` |
| `clamupdate` | 5006 | `clamav/` |
| `mysql`, `postfix`, `apache` | 27, 89, 48 | `mysql/`; `spool/postfix/`; PostfixAdmin's and phpMyAdmin's cache folders (AlmaLinux's own fixed IDs) |

The file system outlives the stack (`DeletionPolicy: RetainExceptOnCreate`): deleting the stage 2 stack leaves it
in the account, to be deleted by hand; its name (`<stack>-Flashlight`) tells whose it is. EFS is encrypted at
rest, and the instance mounts it over TLS. With MailStorageLifecyclePolicy, files not read for a while move to
the Infrequent Access class.

Each instance introduces itself to EFS with its own NFS client identity, the instance ID (`nfs4_unique_id`,
set in `/etc/modprobe.d/flashlight-nfs.conf`). By default Linux uses the hostname, which the old and the new
instance share during a replacement: EFS would take them for one client, and when one of them reconnected or
unmounted, it would wipe the other's state, so the new server could lose its file locks.

The connection to EFS breaks now and then and is made anew, usually at once, a few times a day (`RECLAIM_COMPLETE` in
`/proc/self/mountstats` counts it). A file lock of the old connection can stay taken on the EFS for up to 90 seconds
after that. Postfix's processes take turns at a port with such a lock, in `pid/` of the queue, and a stuck one means no
greeting on that port. So `pid/` is a small RAM disk on the instance (`/etc/fstab`); the messages in the queue stay on
the EFS.

A short break takes no lock away from the server that holds it. After more than 90 seconds without a connection the EFS
gives its locks up as soon as **another client asks for them**, so nothing may ask while the server may be alive. After a
long break they are gone without anyone asking: measured, a server still had them after 8 minutes, but not after 20.

The programs aren't told that their locks are gone. MariaDB looks alive, but every write to `ibdata1` fails, it doesn't
end any more when it is asked to, and its log grows by hundreds of MB a minute until the disk is full. You recognize this
by the lines `InnoDB: IO Error: 5 during write` in `/var/log/mariadb/mariadb.log`, not by the kernel's `NFS: ... lost N
locks` (see [below](#what-nfs-lost-n-locks-means)). The server gets out of it by itself, as the next section says. By
hand, `sudo systemctl restart mariadb` does it on that server, within about a minute, with all of the data. Before each
start a `mariadb.log` over 500 MB is cut to its last megabyte (`mariadb-log-trim`), so the disk has room again.

Whatever stops MariaDB waits a minute at most: a replacement, `services-shutdown`, the end of a failed install, a restart
of the server. After that `mariadb-stop`, which systemd runs for every stop of a MariaDB that is up, ends it by force, with a
`WARN` line. Nothing is lost by that: MariaDB recovers at its next start as after a power failure. An ordinary stop takes
less than a second. The limit that comes with MariaDB's package doesn't work here: in a test such a MariaDB was still
"stopping" after 65 minutes. While the EFS doesn't answer, not even force ends MariaDB: the stop then takes until the
connection is back, about 7 minutes at most.

### After a long break

The `efs-recover` service brings such a server back. The kernel tells it how long the EFS hasn't answered: `lease_expired`
of the mount in `/proc/self/mountstats` counts the seconds since the lease of the NFS client ran out, 90 seconds
(`lease_time`) after the last answer, and is 0 as long as the EFS answers. The service reads it every 15 seconds and touches
nothing on the EFS, or it would hang with the others. During the break it does nothing to the server. After 10 minutes it
sends an alert email, one for each break, as nothing else says that mail is down: AWS sees an instance that runs. An
instance whose services are stopped, as another one has the EFS, sends none. Once the EFS answers again:

| The break | What it does |
|---|---|
| Under 5 minutes | Nothing: the programs go on |
| 5 minutes or more | Restarts the server by force, at once. After the boot there is a `REBOOT` line with the length of the break, and an alert email |
| 5 minutes or more, and another instance has written its flag meanwhile (a stack update) | Kills MariaDB, which may hang and couldn't stop. `services-shutdown` does the rest: `STOP`, and `RESUME` once the other instance is gone. No restart: it would start the services before the flag is looked at |
| 5 minutes or more, on an instance whose services are stopped, as another one has the EFS | Nothing |

An ordinary restart can't work here, as it waits for services that don't stop. `systemctl reboot --force --force` skips
them, but writes all disks first and hangs when the EFS doesn't answer again. So the kernel is told directly (`b` in
`/proc/sysrq-trigger`). MariaDB recovers at the start as after a power failure.

Just before the restart the service kills MariaDB and waits for its end, up to 5 seconds. That is possible only now, with the
connection back: during the break nothing can end it. When it ends, its locks go back to the EFS. Without that the EFS
would keep them for the old boot for up to 90 seconds more, and logins and incoming mail would wait for MariaDB. Measured:
after 6 minutes without the EFS it was ready 45 seconds after the connection instead of 93.

The connection can be gone again, or still, when the server starts. Then the mount of the EFS fails at the boot
(`systemd` gives up after 90 seconds and doesn't try again), and none of the services that need it start. The service
then asks for the mount every minute, and after 10 minutes it sends the same email. (Before `READY` that is left to
`install-finish`.) Once the mount works, the server restarts again in the ordinary way, so that all services start as at
any boot, with a `REBOOT` line and an email after it. If another instance has taken the EFS over meanwhile, there is no
restart: `services-shutdown` sees its flag and waits. An EFS that was mounted since the boot and isn't any more is left
alone, as somebody has unmounted it.

`install-finish` enables the service after a good install, so it is there from the end of the install on, also for a new
server whose EFS can't be mounted then (see
[When a new server can't reach the EFS](#when-a-new-server-cant-reach-the-efs)). If it can't see the mount any more, or its
lease, for 5 minutes, there is one `WARN` line. It acts only if `/usr/local/etc/efs-recover-mode` says `restart`, as
`base.sh` writes it. With anything else, or without the file, it only watches: a `WARN` line says what it would have done,
and the email asks for a reboot by hand. The file is made anew on every new instance, so to keep it from acting put the
line `echo watch > /usr/local/etc/efs-recover-mode` into `user-script.sh`.

### What "NFS: lost N locks" means

After a break of the connection to EFS the kernel's log often has a line like this:

```
NFS: 127.0.0.1: lost 4 locks
```

After a short break it usually means nothing: no lock is lost, and there is nothing to do.

We studied this in December 2026. Two test servers in one region worked for 20 hours with six file systems. They did
the usual work of a mail server, and test programs held locks and wrote under them. Nobody touched the network: only
the breaks that came by themselves count here.

- **EFS closes the connection itself.** It does so in an orderly way, on busy and on idle connections, with TLS and
  without, sometimes for both servers at the same moment. 75 of the 77 breaks came in the first 10 minutes after the
  server had connected, the other two within 15 minutes. Connections older than half an hour had none in 88 hours,
  though one of another server broke after 23 hours. So a break is most likely soon after a new server has started or
  after a reboot. Why EFS does this, we don't know.
- **No lock was lost.** Once connected again, the kernel gets its locks back within a fraction of a second. It wrote 62
  such lines in this time, with 283 "lost" locks in all. The test programs still had every lock, and none of their
  writes failed.
- **The kernel counts wrong.** It also counts the processes that only wait for a lock. If one process holds a lock and
  three wait for it, the line says `lost 3 locks`. In some cases it also leaves out a lock that really is lost. This
  isn't special to EFS: it happens on a single machine with an NFS server of its own and the unchanged Linux kernel
  7.4. We sent [a patch](https://lore.kernel.org/linux-nfs/?q=s%3A%22count+only+lost+locks%22) to the Linux NFS
  developers on 2026-12-27. Until such a fix is in the server's kernel, the line will keep appearing.
- **Locks are really lost after a long break**, one of many minutes (see above). MariaDB then writes its lines with
  `InnoDB: IO Error`, and that is the sign to look for. `efs-recover` doesn't go by the kernel's line either: it only looks
  at how long the EFS didn't answer.

At times EFS closes several connections in a row. `efs-proxy`, the part of amazon-efs-utils that encrypts the
connection, counts a connection closed within 10 seconds as a failure and waits longer before every new try. In the
longest series, right after a reboot, the waits added up to 27 seconds, and all programs waited with it. The server's
amazon-efs-utils has a patch of ours for this (`build/efs-utils.md`): it connects again at once, and after a quarter of a
second when that happens again. We [sent it to AWS](https://github.com/aws/efs-utils/issues/396) too.

## Configuration: Flashlight's and the admin's

Flashlight's configuration files are rewritten from the release at every install, that is on every new instance (a
reboot of the same instance doesn't rewrite them), so they always match the installed programs and the release. Most
live on the instance (in `/etc`); the configs of the web applications, OpenDKIM's config and Flashlight's block of the
crontab live on EFS next to what they configure, and are rewritten all the same. They carry a "DON'T EDIT" header. A
handful of values in them come from the stack's parameters and from `root/secrets`.

The admin's settings live in separate files on EFS, created once with an explanation and never changed by
Flashlight. Each program reads them after Flashlight's, so they win:

| Program | The admin's file | How it is applied |
|---|---|---|
| Postfix | `etc/postfix/main.local.cf` | Each setting applied with `postconf -e` at every install; a rejected one is reported and skipped. Tables of the admin next to it stay as they are |
| Dovecot | `etc/dovecot/custom.conf` | Included at the end of `dovecot.conf`; global Sieve scripts of the admin's own from `sieve_before11` (`sieve_before` to `sieve_before10` are Flashlight's) |
| Apache | `etc/httpd/custom.conf`, `custom-mail.conf`, `custom-admin.conf` | Global, inside the webmail site, inside the admin site |
| MariaDB | `etc/mariadb/custom.cnf` | Read after `flashlight.cnf` |
| Rspamd | `etc/rspamd/override.d/` | Linked as `/etc/rspamd/override.d`; a file replaces the whole section of that name |
| Rspamd (Junk to forwarding addresses) | `etc/rspamd/forwarding.conf` | Addresses `forwarding-list` leaves off its list (`exclude = PATTERN`) |
| fail2ban | `etc/fail2ban/custom.local` | Read after `jail.local`; starts as commented examples from the release |
| Calendar | `etc/calendar/custom.ini` | Invitations and answers of people outside taken into the calendar (see [Calendars and contacts](#calendars-and-contacts)), read at every delivery |
| Mail storage statistics | `etc/storage-stats/custom.ini` | The thresholds of the page's amber marks, read at every visit |
| Roundcube, PostfixAdmin, phpMyAdmin | `etc/roundcube/custom.inc.php`, `etc/postfixadmin/custom.php`, `etc/phpmyadmin/custom.php` | Included at the end of Flashlight's config |
| nftables (webmail's network access) | `etc/nftables/webmail.nft` | Checked and copied to the instance by `webmail-firewall` on every new instance (nftables loads at boot, before EFS), included before the rule's final reject |

OpenDKIM has no file of the admin's. For changes that aren't settings (extra packages, for example), the admin's
`user-script.sh` in the config bucket runs after every install (see [Install](#install)).

The crontab is shared: Flashlight's jobs are between `# Flashlight begin` and `# Flashlight end`, rewritten at
every install; lines outside belong to the admin.

## Services

| Service | Role | Listens on |
|---|---|---|
| Postfix | SMTP: receives and sends mail | 25 (other servers), 587 and 465 (users) |
| Dovecot | IMAP, login checks for Postfix, delivery (LMTP, a Unix socket for Postfix only), the quota check before Postfix takes a message (a full mailbox is refused at once, not bounced later), ManageSieve | 143, 993; 4190 (closed from outside) |
| OpenDKIM | Signs outgoing mail | 127.0.0.1:8891 |
| MariaDB | The PostfixAdmin, Roundcube and phpMyAdmin databases, `flashlight` (the storage statistics) and `caldav` (calendars) | 127.0.0.1:3306 (Flashlight's clients use the unix socket) |
| Apache + PHP-FPM | Webmail (its own pool, the `webmail` user), the CalDAV and CardDAV server (its own pool, the `dav` user), the admin site (the `apache` user); only PHP files that exist go to PHP-FPM, and requests by IP address or for unknown names are refused without an error log line | 80 (redirects), 443; 127.0.0.1:8008 (the CalDAV server for the webmail) |
| Rspamd | The spam filter (milter, workers, web interface) | 127.0.0.1:11332-11334 |
| Valkey | Rspamd's learned data | 127.0.0.1:6379 |
| Unbound | Rspamd's DNS resolver | 127.0.0.1:53 |
| olefy | Macros in Office documents (oletools) for Rspamd | 127.0.0.1:10050 |
| clamd, freshclam | Virus scanning, signature updates (Antivirus) | 127.0.0.1:3310 |
| fail2ban | Bans after failed logins | |
| cron, timers | Scheduled jobs, log rotation, certificate renewal | |
| double-inst-prot | Only one instance at a time | |
| efs-recover | An email during a long break of the connection to EFS, and a restart after it | |
| flashlight-install | The second part of an install, after the restart in the middle of it; off once it is done | |
| flashlight-ready | The check of a new server when its services have started, then `READY`; off once it is done | |
| autoshutdown | Spot interruption watcher (Spot) | |
| nftables | The instance metadata for root only; webmail's network access; fail2ban's bans | |
| shutdown-log | `SHUTDOWN` and `REBOOT` lines in the event log | |

Services that use EFS start only when it is mounted (`RequiresMountsFor`) and not at all if it isn't, so MariaDB
can't start on an empty local folder. A service starts after the services it uses: Postfix, Dovecot and
PHP-FPM after MariaDB, Apache after PHP-FPM, Rspamd after Valkey, Unbound, olefy and clamd, fail2ban after the
services whose logs it reads. These are ordering dependencies only: restarting MariaDB doesn't restart Postfix.

Mail comes in only once it can be checked: with the spam filter, Postfix starts after Rspamd, and Rspamd counts
as started only when it answers (up to a minute); with the antivirus, Rspamd starts after clamd, which counts as
started when it answers, after loading its database (up to 2 minutes). Neither wait ever fails or stops a
service: if one is slow or down, the others start after the wait and mail flows unchecked meanwhile; Rspamd
connects to clamd for every message, so the virus scan resumes by itself once clamd answers. A crashed clamd is
restarted after 30 seconds, at most 5 times in 10 minutes (each start loads its database: about 1 GB).

MariaDB, Postfix, Dovecot, Valkey, Rspamd, PHP-FPM and Apache start again 30 seconds after they ended on an error, with
no limit: after a crash, for example, or when MariaDB didn't get the lock of its files, as the EFS still held it for the
server's previous boot. That doesn't help a service that hangs, like a MariaDB that has lost its locks (see [Data on
EFS](#data-on-efs)): for systemd it runs. olefy restarts after 3 seconds, also with no limit; OpenDKIM, Unbound,
fail2ban and crond keep their packages' own restart settings. A service stopped with `systemctl stop` (also when another
instance takes over or this one is replaced) stays stopped. The Auto Scaling group's health check sees only the
instance, not its services, so these restarts are what brings a crashed service back.

`/usr/local/etc/flashlight-services` lists the services of this instance (they depend on the stack's
parameters): `services_running` must be up after an install, `services_efs` write to EFS and are stopped
together when another instance takes over or this one is replaced.

MariaDB is the last process the kernel stops when memory runs out (`OOMScoreAdjust=-500`): without it, logins and
mail lookups fail, while Rspamd and the PHP workers come back by themselves. A swap file of half the memory (at
most 4 GB) absorbs short peaks, such as ClamAV holding two copies of its database while it loads new signatures.
The template's rules make the disk big enough for it; only if it is still short of space (a much bigger operating
system image, for example) the swap file is made smaller, or not at all, with a `WARN` line. PHP-FPM's webmail pool
and the CalDAV server's are sized by memory, about 10 processes per 2 GB each; the admin site's pool has 3.
Processes start on demand and exit when idle, so no pool reserves memory. Roundcube's scripts, styles, images and
fonts, which it links as `/static.php/<file>`, come from Apache itself (only the file types and folders static.php
serves, cached for a week): through PHP, each page load took some twenty webmail processes at once.

MariaDB logs with `log_warnings = 1` instead of its default 2: Postfix's lookups go through proxymap, which ends
its database connections without a goodbye when it exits (after 100 clients, like every Postfix process), and
level 2 would log each as "Aborted connection", dozens an hour under load. Errors and real warnings are still
logged; `log_warnings = 2` in the admin's `custom.cnf` shows these again.

Dovecot's connection limits are sized by memory too, at every install: an always-connected mail program costs
about 1.6 MB (measured), so IMAP gets about one connection per 2 MB of what is left after the services (1.5 GB,
2.5 GB with ClamAV) and 512 MB for the page cache, never fewer than Dovecot's default 1024: 2-4 GB servers keep
1024, 8 GB with ClamAV gets about 2350, 16 GB about 6350. The stats, anvil and auth services, which every
IMAP and LMTP process connects to, take that limit plus 1000. One mailbox may have up to 30 IMAP connections
from one address, so a desktop program, a second computer and a phone behind an office's NAT address all fit.
The kernel allows 8192 inotify instances per user (the default of 128 is used up by ~128 mail programs waiting
in IDLE).

## Mail flow

### Incoming mail (port 25)

```mermaid
flowchart LR
    sender["Other mail server"] --> postfix["Postfix<br/>HELO, sender, recipient,<br/>size (25 MB), quota"]
    postfix --> rspamd["Rspamd milter<br/>spam score"]
    rspamd --> dkim["OpenDKIM milter"]
    dkim --> lmtp["Dovecot LMTP"]
    lmtp --> sieve["Sieve: spam -> Junk,<br/>other mail -><br/>the user's filters"]
    sieve --> box[("Mailbox<br/>on EFS")]
    rspamd -- "15+ points, virus,<br/>blocked attachment" --> reject["refused<br/>(sender gets the reason)"]
    rspamd <-. "sender, links" .-> rbl["Blocklists over DNS<br/>(Spamhaus, others)"]
    rspamd <-. "attachments" .-> clamav["ClamAV: viruses<br/>(Antivirus)"]
    rspamd <-. "Office files" .-> olefy["olefy: macros"]
```

1. **Postfix** accepts the connection. Limits per client address: 20 connections at once, 30 connections and 30
   messages a minute. It refuses invalid HELO names, unknown sender domains, recipients it doesn't host, and
   relaying for anyone not logged in. Domains, mailboxes and aliases come from the PostfixAdmin database; only
   active ones count, and a mailbox of a turned-off domain can't log in either (Dovecot checks both Active flags).
   Messages are limited to 25 MB, incoming and outgoing (a receiving server may have a lower limit).
2. **Rspamd** (first milter) scores the message (see [Spam filter](#spam-filter)). ClamAV, olefy and the
   blocklists (Spamhaus and others, asked over DNS) only report to Rspamd what they found; Rspamd alone decides
   and answers Postfix. From 15 points, or for a virus or a blocked attachment, the message is refused during the
   SMTP session, so the sender learns about it. From 6 points it gets an `X-Spam: Yes` header, or, when the
   admin has turned it on, it is refused if it goes to an address that forwards outside (see
   [What it checks](#what-it-checks)). There is no greylisting: it would delay legitimate mail by minutes or hours.
3. **OpenDKIM** (second milter) only signs; with the spam filter, Rspamd has already checked SPF, DKIM and
   DMARC and written the Authentication-Results header. Without the spam filter OpenDKIM verifies too.
4. **Dovecot** delivers through LMTP. A global Sieve script (`sieve_before`) puts mail with `X-Spam: Yes` into Junk
   and stops there, so the user's own filters and vacation replies never answer spam. Other mail goes through the
   user's filters. Mailbox quotas from PostfixAdmin apply: Postfix asks Dovecot (its `quota-status` service) before
   it accepts a message, and refuses mail for a full mailbox during the SMTP session, so no bounce goes out later
   to a forged sender address. Trash and Junk keep a message for 30 days from when it got there (`autoexpunge`,
   also on their other names: Deleted Messages, Deleted Items, Spam, Junk E-mail, Junk Email); Dovecot deletes
   older ones when a session of the user ends.
5. A letter about a meeting (with a `text/calendar` part) that isn't spam is also handed to the CalDAV server
   (`sieve_before2`), which may put it into the user's calendar (see
   [Calendars and contacts](#calendars-and-contacts)). The letter is delivered as always, whatever the server does
   with it.

If a milter is down, mail still flows, unchecked or unsigned (`milter_default_action = accept`).

### Outgoing mail (ports 587 and 465)

1. The user logs in (Postfix asks Dovecot). Login is only possible on 587 (after STARTTLS) and 465, with TLS
   1.2 or newer; port 25 has no login, so passwords can't be guessed through it.
2. Postfix checks that the user sends as their own address or an alias that delivers to their mailbox
   (`reject_authenticated_sender_login_mismatch`), and allows at most 20 recipients per message (the admin can
   change it: [Limits on outgoing mail](INSTALL.md#limits-on-outgoing-mail)).
3. Rspamd counts the user's messages: each user has an allowance of 30 messages that refills at 30 an hour, and
   one of 300 that refills at 300 a day (so at most about 60 in the first hour and 600 in the first day); over
   either, the message is refused for now. Mail to the user's own mail domain only is counted apart, with 200 an
   hour and 1000 a day (the webmail sends the letters about a meeting one per participant); Flashlight's own Rspamd
   selectors tell the two apart (`rspamd/flashlight.lua`). Messages it scores at 15 points or more, or with a virus
   or a blocked attachment, are refused. Outgoing mail never gets a spam header.
4. OpenDKIM signs it with the domain's key. Postfix delivers it, with TLS when the receiving server offers it.
5. An answer to an invitation (a calendar part with `method=REPLY`, found by the header check of a Postfix `cleanup`
   that only ports 587 and 465 use) gets a hidden second recipient, `answers@calendar.invalid`, whose transport is a
   pipe to the calendar server ("Letters about meetings" in [Calendars and contacts](#calendars-and-contacts)). The pipe
   always succeeds: a calendar that is down costs the mark in the calendar, not the letter. The address can't be reached
   from outside.

Webmail sends the same way, logging in to Postfix on the server itself. Mail generated on the server (cron,
PostfixAdmin, the alerts) is only signed. Undeliverable mail is retried for five days, then returned to the sender.

## Spam filter

With Antispam (the default), the spam filter is Rspamd 4.3 with its own helpers:

- **Rspamd** is the exact package that comes with the release (4.3.5), installed after a check of its signature
  with the Rspamd signing key of the release; its dependencies come from AlmaLinux and EPEL. Rspamd's own
  repository isn't used: it keeps only its newest package, and its bug-fix releases have changed what Flashlight
  relies on. A newer Rspamd comes with a Flashlight release, after testing.
- **Valkey** (a Redis fork) keeps the Bayes statistics, fuzzy hashes and rate limit counters, on EFS, written
  at most 5 minutes after a change. Memory is capped at 256 MB. Bayes words get 180 days (Rspamd's
  bayes_expiry): the ones that by then clearly mark spam or ham are kept, the others are deleted; words common
  to spam and ham go after 10 days. At the cap Valkey drops the data that expire soonest first (rate limit
  counters, caches), so `valkey-check` writes a `WARN` line to `instance.log` while it is over 85% full.
- **Unbound** is Rspamd's own DNS resolver: blocklists refuse queries that come through big shared resolvers,
  AWS's included.

### What it checks

Rspamd's standard modules: SPF, DKIM and DMARC, blocklists of sending addresses and of links in the
message, the Bayes filter, fuzzy hashes, the message's structure and headers, phishing, MIME types of
attachments. Added by Flashlight:

| Check | Setting | Effect |
|---|---|---|
| Spamhaus via DQS | SpamhausDQSKey | Spamhaus's address, domain and hash lists, queried with the key (Spamhaus refuses AWS without one) |
| Risky attachments | AttachmentPolicy | `Score` (the default): Rspamd's own rules only add points for risky file types. `Gmail`: the file types Gmail blocks (`attachments-gmail.map`), also inside archives: the message is refused with an explanation for the sender; encrypted archives, archives inside archives and archives whose list of files can't be read (crafted to hide it, or damaged) go at least to Junk. `Strict`: the same with Gmail's list plus more Windows code types from Outlook's list (`attachments-strict.map`) |
| Macros in Office documents | always | olefy passes Office files to oletools; a macro that runs by itself and does suspicious things adds 7 points (Junk). If pip can't install oletools, the server works without the check (`WARN` line) |
| Viruses | Antivirus | ClamAV scans every part of the message; a virus is refused. The signature database is on EFS, so a new instance only updates it. ClamAV's security fixes reach EPEL's branches at different times, so every new instance takes ClamAV from the branch of the next AlmaLinux minor release when its packages install as they are (only ClamAV's own packages upgraded, nothing else); otherwise, or with no such branch, it keeps the one of its own branch (a `WARN` when the next branch needs other packages) |
| Partner whitelist | `rspamd/whitelist-domains.map` | −6 points if a listed domain's SPF passes, −6 more if its DKIM passes (−12 when both pass) |
| Junk to addresses that forward outside | off; on while the admin's crontab runs `forwarding-list` | Mail that would go to Junk is refused instead when a recipient is on `rspamd/forwarding.map` (FORWARDING_RCPT): the addresses whose aliases forward outside, written by `forwarding-list` every 15 minutes, without the admin's exclusions (`etc/rspamd/forwarding.conf`). It follows the Junk threshold (`require_action`). An empty list changes nothing; a new instance empties it when no crontab line runs the script |

Thresholds: 6 points add the spam header (Junk), 15 refuse the message (see
[Incoming mail](#incoming-mail-port-25)).

### Learning

Rspamd's Bayes filter learns by itself from mail that scores very high or very low, and from the users:
Dovecot's imapsieve runs a script when a message is moved into a spam folder (learn as spam) or out of one to any
folder but a trash or spam folder (learn as not spam), and passes the message to Rspamd. The folders go by name:
Junk, and the names other programs use (Spam, Junk E-mail, Outlook's Junk Email); Trash, Deleted Messages and
Outlook's Deleted Items. This works from any mail program. The admin can add folders of other names in Dovecot's
`custom.conf`: rules from 21 (1 to 8 are Flashlight's, 9 to 20 hold the place for its future rules) and a list of
their trash and spam folders (`custom_no_ham`). Roundcube
adds Junk and Not junk buttons (the `markasjunk` plugin), which move the message the same way.

### Web interface

`https://admin.<main domain>/rspamd/`, behind the admin site's password and Rspamd's own password (in
`/root/credentials`). It shows the history of checked messages with the checks that fired, statistics and graphs,
and edits the whitelist. Apache drops the browser's own `X-Forwarded-For` header and passes the real address,
so Rspamd always asks for its password; only requests from the server itself (the learning) don't need it.
Settings changed in the web interface, statistics and graphs are on EFS.

### Outgoing mail and compromised mailboxes

A stolen password is the most common way a small mail server ends up on blocklists. Besides the limits above,
`outbound-alert` runs every 10 minutes: it counts the refused messages of logged-in users in the last 6 hours of
Rspamd's log and e-mails the admin about a user who went over the limits even once, or had 5 messages refused as
spam, a virus or a blocked attachment (fewer are usually the user's own mistake), at most every 6 hours per user,
with an `ALERT` line in the event log. The limits can be changed by the admin
([how](INSTALL.md#limits-on-outgoing-mail)).

## Calendars and contacts

Calendars and contacts are always on in the server; the admin can hide the webmail's calendar
([how](CALENDAR.md#turning-the-calendar-off)), and phones and programs keep using the server. How people use them:
[CALENDAR](CALENDAR.md).

```mermaid
flowchart LR
    phone["Mail programs<br/>and phones"] -- "CalDAV: calendars<br/>HTTPS, /dav/" --> dav["CalDAV and CardDAV server<br/>(SabreDAV, the dav user)"]
    phone -- "CardDAV: Colleagues book<br/>HTTPS, /dav/ (read only)" --> dav
    webmail["Webmail calendar<br/>(Kolab plugins)"] -- "CalDAV, 127.0.0.1:8008" --> dav
    db[("caldav database")] <-- "events, sharing" --> dav
    rcdb[("Roundcube database:<br/>directory_mailbox")] -- "people, names, phones" --> dav
    rcdb -- "Colleagues book" --> book["Webmail address book<br/>(domain_directory)"]
    dav -- "sign-in check (IMAP)" --> dovecot["Dovecot"]
    dav -- "letters to people outside<br/>(587, the user's sign-in)" --> postfix["Postfix"]
    dovecot -- "letters about meetings<br/>(Sieve, /dav/imip)" --> dav
    postfix -- "users' own answers<br/>(pipe, /dav/imip-sent)" --> dav
```

- **Two parts.** The calendar in the webmail is Kolab's calendar plugins for Roundcube (with Flashlight's
  patches: [build/calendar.md](../build/calendar.md)), with their CalDAV driver. They keep their events on
  Flashlight's own CalDAV and CardDAV server, built on SabreDAV (`/var/www/dav/caldav-server.php`), as mail
  programs and phones do: everyone sees the same calendars. Programs reach the server at
  `https://mail.<main domain>/dav/` (also from `/.well-known/caldav` and `carddav`, and from the DNS records of
  [DNS and certificates](#dns-and-certificates)); the webmail reaches it on the server itself, at
  `http://127.0.0.1:8008/dav`. The server runs in its own PHP-FPM pool as the `dav` user.
- **Data.** Calendars, events and sharing are in the `caldav` database; the plugins' own tables (their cache of
  the events, for example) in Roundcube's. The programs come from the release and hold no user data.
  Every install compares them with the release, by the checksums of all files, and writes only what differs: about two
  seconds for 1800 files, while unpacking them all on EFS took 38. A file changed by hand is put right by that, too.
  A user's calendar is made at their first sign-in, or when they are first invited or shown a calendar.
- **Names.** A calendar without a name of its own (the user's first one, `calendars/<address>/default`, and a
  shared calendar the user didn't rename) is named when it is shown, from PostfixAdmin's name of its owner, so a
  changed name shows at once: the owner's first calendar is "Name", in the owner's own list; a calendar shared
  with the user is "Name (address): calendar" in the webmail ("Name (address)" for the owner's first one) and
  "Name (user@): calendar" on phones. The webmail lists the user's main calendar first
  (`kolab_dav_default_folder_regex`), then their other ones, then other people's by owner.
- **Sign-in.** The mail address and mail password, checked by Dovecot (an IMAP login on 127.0.0.1, with the
  client's real address, see [Security](#security)). A good check is remembered for 10 minutes (as an HMAC, never
  the password), so phones that sync often don't log in to Dovecot every time. A failed one is written to
  `logs/auth.log` for fail2ban (jail `dav-auth`), once in 10 minutes for the same address, user and password: a
  phone that keeps trying one wrong password counts once, not at every sync.
- **Who sees what.** A calendar is shown to people of the same mail domain, to read or to read and change; the
  server checks it on every request, and calendars and events someone may not see aren't even listed to them.
  Events marked private, or confidential to those who may only read, are given to the others as a copy that
  says "Busy" with the time only, so their programs never receive the details; a program's "Busy" copy can't go
  over the real event, and an event someone sees as "Busy" can't be changed or deleted by them (the webmail
  offers neither).
- **Meetings.** The server schedules them (RFC 6638): colleagues find a meeting in their calendar at once, and
  their answers update the organizer's meeting. Work in a calendar someone may change is done for its owner (an
  assistant's work): the owner is the organizer, the user is `SENT-BY`, and the answers come back to the owner.
  People outside get letters (iMIP): the webmail sends its own, and the server sends those of changes made in
  programs and phones, through port 587 with the user's own sign-in, as any letter of the user
  (`logs/imip.log`). For a meeting made in Outlook (its UID is Outlook's meeting ID) the server also sends a
  colleague organizer the answers given in other programs as letters (besides putting them into the meeting):
  Outlook shows the attendees' answers only from letters, CalDav Synchronizer doesn't bring them, and phones
  answer without letters (the webmail and Outlook send their own). Outlook with CalDav Synchronizer sends its own
  letters and marks the people of its meetings `SCHEDULE-AGENT=CLIENT`; for requests with its User-Agent the
  server drops the mark for the people of the owner's domain, so colleagues are scheduled by the server and people
  outside get only Outlook's letters. For a change made in another program the mark counts only if that program sends
  letters itself: never for phones and Macs, for others (Thunderbird) if the organizer carries the mark too. So a
  meeting made in Outlook and moved or cancelled on a phone reaches people outside through the server. An invitation
  Outlook saves from its letter comes with Outlook's own UID, which has the organizer's inside: the server keeps it
  under the organizer's, so that later changes find it. In a manager's calendar Outlook also lists the manager, the
  organizer, among the attendees, waiting for an answer: the server leaves that entry out (or keeps the manager's
  answer it has).
  A program saves a meeting only over the version it has (`If-Match`), and every answer makes a new version of
  the organizer's meeting and (Sabre passes the answer on) of the other attendees' copies. When only answers came
  in since the program's version, the server takes its change or answer anyway, with those answers kept (the
  versions answers made: table `flashlight_answer_versions`; each case in `logs/meetings.log`); after any other
  change it refuses (412), and DAVx5 then drops the program's change. An answer for a single occurrence of a
  repeating meeting is an answer too: Sabre gives that occurrence an entry of its own in the organizer's meeting
  and in the other attendees' copies, which differs from the series only in the answers (the people compared by
  address: programs write them with other parameters). A new time or repetition sets the attendees' answers back
  to "waiting" (the webmail and Apple's programs do it themselves, Android's calendar doesn't); occurrences taken
  out (`EXDATE`) don't, nor does a series that only ends earlier ("this and all later ones" moved or deleted, fewer
  times): the ones left are as they were. When a series moves to another time, the server moves its `EXDATE`s along:
  the webmail and Google Calendar leave them at the old time, where they match nothing, and most programs would show
  the deleted occurrences again (iOS and Outlook drop them themselves: there they do come back). Otherwise an
  organizer's save keeps the attendees' answers on the server where the program has none: Outlook knows only the
  answers that came by letter, saves the others as "waiting" and counts the `SEQUENCE` up; when nothing
  but answers changed, the `SEQUENCE` stays, so the attendees' copies differ only in answers and a phone's answer to
  the version before is still taken.
  An attendee's copy of a meeting stays the organizer's version: from a program that saves it, the server takes
  only the attendee's own part (RFC 6638 3.2.2.1: their answer, alarms, free/busy, declined occurrences, a
  delegation, the programs' `X-` properties) and keeps the rest (the time, the other attendees and their answers,
  a cancellation). Outlook's CalDav Synchronizer saves the whole meeting as Outlook keeps it (a Windows time zone,
  only the organizer and the user as attendees, no cancellation). Where RFC 6638 refuses other changes (403), the
  server takes the allowed part instead: programs drop a refused change whole, the answer with it.
  `logs/meetings.log` names what it left out. A program whose save the server changed gets no ETag and
  downloads the meeting again; CalDav Synchronizer keeps what it downloads then as the version Outlook has, so it
  gets the ETag of what it sent instead: the event's own differs, and at its next sync the add-in brings the
  server's version into Outlook (a save it makes with that ETag before, when Outlook changed again, counts as made
  over the server's version). Outlook marks a repeating meeting "tentative" as soon as one occurrence is answered
  (its letter to the organizer has only that occurrence), and the add-in saves it as the answer for the series:
  while the series waits for an answer and the attendee has answers for occurrences, it stays "waiting" (a real
  answer for the series comes as Outlook's letter, see below).
  A UID is one event in a calendar (RFC 4791 `no-uid-conflict`, which Sabre doesn't check): a second event with
  the UID of one already there is refused (403, with the address of the first). Outlook can keep a second copy of
  a meeting, made from the invitation letter without seeing the synced one; CalDav Synchronizer saves it under
  Outlook's meeting ID (`040000008200E000…`, over 200 characters, with the meeting's UID inside: hence the
  1024-byte file names and UIDs in `caldav.sql`) and would try again every minute after a refusal. So the server
  answers "created" without keeping it: an answer in it that the server copy hasn't goes into that copy (as a
  change of it, with the protection above), the calendar's list of changes says the second copy's address was
  deleted, and the add-in deletes the copy in Outlook at its next sync. A delete or change of that address the
  add-in sends meanwhile is taken without an error. The same for Outlook's copy of a meeting whose organizer, a
  user of this server, has deleted it: when the server copy went (deleted on a phone or in the webmail) while
  Outlook changed its own, the add-in saves Outlook's as new, and keeping it would bring the meeting back.
- **Busy times.** `/dav/freebusy/<address>.ifb` gives a person's busy times, without titles, to people of the same
  domain: from their own calendars whose `schedule-calendar-transp` is `opaque` (the webmail's "Count in my busy
  time", on by default), not from calendars shared with them; events marked free and cancelled ones don't count.
  Sabre's scheduling uses the same rule. An all-day event is only a date, and some events have no time zone: both
  count in the time zone of the person's main calendar (`calendar-timezone`), if a program has set one, else in the
  server's (TimeZone); Sabre alone would take UTC. The webmail shows the busy times in the attendees' availability
  and as a colleague's busy-time calendar (the calendar list's search finds people in "Colleagues"; the added ones
  are kept in the user's Roundcube preferences, `calendar_colleagues`).
- **Letters about meetings.** Dovecot hands every letter about a meeting that isn't spam to the server (a global
  Sieve script, `sieve_before2`, with a key of its own, `imip_key`). The server takes it into the calendar only if
  it is genuine: received by this server's Postfix from another server (not sent by a user of the server), with
  Rspamd's (or, without the spam filter, OpenDKIM's) DMARC or DKIM check passed for the sender's domain. What
  it takes is the admin's choice (`etc/calendar/custom.ini`): answers to the user's meetings
  (`answers_from_outside`, `yes` by default) and invitations (`invitations_from_outside`: `all`, `known` by
  default, or `no`; `known` is from people the user wrote to, has in contacts or has a meeting with). The letter
  is always delivered too. A colleague's answer by letter is taken as well: Outlook with CalDav Synchronizer
  answers by letter at once, and the add-in brings the answer only at a later sync, or never (an answer given
  before the add-in linked Outlook's copy of the invitation to the server's). It counts when it came in through
  this server's Postfix with a sign-in (ESMTPSA) and the envelope sender, which Postfix lets a user give only as
  one of their own addresses, is its `From` and the answering attendee (Dovecot's LMTP `Received` header, written
  above Postfix's). It goes into the organizer's meeting and into the attendees' copies here, the answering one's
  own among them; an answer already there changes nothing. A user's own answer to an organizer outside doesn't
  come back to this server, so Postfix hands it over on its way out (`/dav/imip-sent`), ten seconds later: it goes into
  the user's own copy, if the sender answers for themselves and the answer isn't there already (the webmail and phones
  have put it there by then). Colleagues' other letters about meetings aren't needed: the server delivers those
  meetings itself.
- **Colleagues.** The webmail's address book "Colleagues" and the programs' read-only CardDAV book
  "Colleagues (*domain*)" list the active mailboxes of the user's own domain, with the names from PostfixAdmin
  and the phone numbers users give themselves (webmail: Settings → Preferences → Phone numbers; table
  `directory_phone` in Roundcube's database, its rows deleted with their Roundcube user). The webmail checks a
  number with libphonenumber and keeps it in the international form (E.164), a work extension apart; it shows
  numbers of the country `directory_phone_region` (`US` by default) in their national form. Phones get E.164, an
  extension after a pause (`,`).
- **Logs** in `/var/www/dav/logs/`: `auth.log` (failed sign-ins), `imip.log` (letters sent and taken),
  `meetings.log` (meetings the server corrected), `errors.log` (PHP errors).
- **Deleted mailboxes.** `calendar-cleanup` (run by `mailbox-cleanup`) deletes their calendars, other people's
  access to them and the webmail's cache of them, keeping each calendar with events in the trash as an `.ics`
  file.

## DNS and certificates

The domains' DNS records are in their hosted zones in Amazon Route 53, which the stack is given (their zone
IDs): stage 1 writes the records that depend only on the stack, the server those that depend on its own data.
The reverse DNS of the Elastic IP isn't in Route 53: AWS keeps it with the address. Of the certificates, only the
one for `mail.` and `admin.` is trusted: it comes from Let's Encrypt. The server makes the rest itself: a
self-signed certificate for `localhost` (a new one on every new instance, for the catch-all HTTPS site that
refuses requests to other names) and the DKIM keys (once, kept on EFS).

| Record | Created by | When |
|---|---|---|
| A of `mail.` and `admin.` (in the main domain's zone) | Stage 1 Lambda | Stack create; updates that change the domain list or the release, or switch Updater; removed when the stack is deleted |
| MX of every domain (`10 mail.<main domain>`) | Stage 1 Lambda | The same |
| Reverse DNS of the Elastic IP (`mail.<main domain>`) | Stage 1 Lambda | The same |
| Automatic setup of mail programs and phones (RFC 6186, 6764) in every domain: SRV `_imaps._tcp` (993), `_submission._tcp` (587), `_submissions._tcp` (465), `_caldavs._tcp` and `_carddavs._tcp` (443), all to `mail.<main domain>`, and TXT `path=/dav/` of the last two | Stage 1 Lambda | The same |
| SPF of every domain (`v=spf1 ip4:<EIP> -all`) | `dnsupd.py` on the server | On every new instance, unless the record already allows the address |
| SPF of `mail.<main domain>` (checked for bounces, which have an empty sender) | `dnsupd.py` on the server | The same |
| DKIM (`mail._domainkey`, RSA 2048; the key is made once and kept on EFS) | `dnsupd.py` on the server | On every new instance: the record is brought to the key |
| DMARC (`v=DMARC1; p=reject; sp=reject; adkim=r; aspf=r`) | `dnsupd.py` on the server | Only when the domain has no DMARC record |

`dnsupd.py` keeps other TXT values of the domain (site verifications, for example). It also keeps the admin's
own records: an SPF record that already allows the server's address (with an `include:` of another mail service,
say) and any existing DMARC record. A name may have only one SPF record (with two, every SPF check fails), so
next to the one that allows the server's address `dnsupd.py` deletes any other, with a WARN line in
instance.log that shows it. A domain removed from the stack loses its DKIM key and Flashlight's records.

A domain whose records can't be read or written doesn't keep the others from theirs; without any answer from Route 53
`dnsupd.py` gives up after three short tries. It then ends with an error, and its last line names the domains that weren't
done. A first install stops there. On existing data the install goes on, as the records are there from before; only a
domain added just now has none, so the admin gets an email with the command that writes them.

The records of stage 1 (A, MX, SRV and their TXT) have a TTL of 3 hours (10800 seconds): they change only when
the stack does. SPF, DKIM and DMARC have 1 hour (3600), so a change of them, by the server or the admin, is
seen sooner.

The certificate (Let's Encrypt, RSA) covers `mail.<main domain>` and `admin.<main domain>`; it is used by
Postfix, Dovecot and Apache. Certbot validates through DNS (`_acme-challenge` TXT records in Route 53), so no
port has to be open for it. It is kept on EFS (`etc/letsencrypt`), so a new instance takes it over instead of
asking Let's Encrypt again. It renews twice a day if due (`certbot-renew.timer`) and reloads the services only
when a new certificate was issued. With CertificateMode `staging` the certificate comes from the Let's Encrypt
test CA; switching to `production` with a stack update replaces it on the next new instance.

## Scheduled jobs

| When | Job |
|---|---|
| Every 10 minutes | `mailbox-cleanup`: mail of mailboxes deleted in PostfixAdmin moves to `mail/.deleted/`, their Roundcube data are deleted; `calendar-cleanup` deletes their calendars, other people's access to them and the webmail's cache of them, keeping each calendar with events as an `.ics` file in the same trash folder; trash older than 30 days is deleted for good |
| Every 10 minutes | `outbound-alert` (spam filter): warns the admin about mailboxes that may have been taken over (see [Outgoing mail and compromised mailboxes](#outgoing-mail-and-compromised-mailboxes)) |
| Daily 04:15 | `storage-stats`: the night's snapshot for the Mail storage statistics page (see [Mail storage statistics](#mail-storage-statistics)) |
| Daily, at a time of its own on each server | `agent.py`: a short report to the author of Flashlight (see [Telemetry](#telemetry)) |
| Daily 05:40 | `valkey-check` (spam filter): a `WARN` line while Valkey is over 85% of its memory cap |
| Daily 22:55 | `db-backup`: dumps of Flashlight's databases and MariaDB's users to `backup/`, 28 days; deletes upgrade backups after 90 days (`upgrade-data remove-old`), packs what failed upgrade attempts left once a later upgrade worked (`upgrade-data pack-closed`), and closes this server's upgrade if `READY` couldn't (`upgrade-data commit-again`) |
| Saturday-to-Sunday 01:15 | `spotprices.py` (Spot) |
| Sundays 03:15 | `rebuild-check` (RebuildAfterDays > 0) |
| Twice a day | Certificate renewal |
| Daily | Log rotation: Roundcube's logs on EFS are rotated weekly and kept 13 weeks (`instance.log` isn't rotated) |
| Every 15 minutes, only if the admin adds the line | `forwarding-list` (spam filter): the list of addresses that forward outside, for refusing Junk to them (see [What it checks](#what-it-checks)) |
| No schedule | Trash and Junk: Dovecot deletes messages older than 30 days when a session of the user ends (see [Incoming mail](#incoming-mail-port-25)) |

Times are in the server's time zone (TimeZone).

## Mail storage statistics

`storage-stats` (cron, daily 04:15, `nice 19`, as root) writes one snapshot a night into the MariaDB database
`flashlight`, which every install creates where missing (`mariadb/storage-stats.sql`):

| Table | One row per | Kept |
|---|---|---|
| `mailbox_day` | mailbox and night: name, created, active, quota, size, messages, unread in the Inbox, Trash, Junk and Sent | 13 months |
| `deleted_day` | trash folder of a deleted mailbox and night: size, when it was deleted | 13 months |
| `domain_day` | domain and night: active, mailboxes, size, messages, deleted mailboxes | 5 years |
| `storage_day` | night: the EFS size as AWS bills it (Standard, Infrequent Access, Archive) and how much of it is only the rounding of small files, AWS's list prices, the mail and trash totals, the disk usage of `www/`, `mysql/` and `backup/`, the run's start, length and errors | 5 years |
| `meta` | the schema version (3 since 1.7; `storage-stats.sql` brings an older database up with `ADD COLUMN IF NOT EXISTS`) | |

Sizes are Dovecot's own totals (`doveadm quota get -A`, `doveadm mailbox status -A`), read from its indexes:
nothing is recounted, and a run takes about 5 minutes for 2,500 mailboxes. Trash, Junk and Sent are the folders
of these names; folders that other programs use instead (Outlook's Deleted Items, for example) count in the
mailbox's size only. What Dovecot doesn't serve (inactive mailboxes, mailboxes of an inactive domain) and the
trash folders of deleted mailboxes are counted from the Maildir file names, which carry the sizes; a trash folder
only once in its life, with a 10-minute limit and three nights at most. The EFS size comes from AWS. The web
applications (`www/`), the database (`mysql/`) and the backups (`backup/`) are measured with `du` (whole blocks,
as EFS stores them): about 25,000 files and 7 to 17 seconds, the same every night, since their number follows
upgrades, not mail. What is left of the EFS size is the per-file overhead of EFS (4 KB blocks, metadata of every
file and folder; a file in Infrequent Access counts as at least 128 KB, so old small messages count up to 128 KB
each once they move there), Dovecot's indexes, logs and the spam filter's data. A source that fails leaves its fields
empty; its error goes to `storage_day` and to a `WARN` line. A snapshot without the folder sizes (from before
1.3) shows them as one "Other".

The price on the page is the size of each class by AWS's list prices of the region: Standard + Infrequent Access. "Without
Infrequent Access" is the same files, all at the price of Standard, without the rounding to 128 KB that only Infrequent
Access has (`IASizeOverhead` of the CloudWatch metric `StorageBytes`; for this the instance role may read CloudWatch's
metrics). The prices come every night from AWS's public price list
(`https://pricing.us-east-1.amazonaws.com/offers/v1.0/aws/AmazonEFS/current/<region>/index.json`, about 20 KB, no keys needed).
If it can't be read, the last known prices stay, with their date; without any, the page shows no price. Neither is an error of
the snapshot. The `elastic` throughput mode has other prices and bills every read and write: no price is shown there.

The page (`www/admin/storage_stats/index.php`, rewritten at every install) only reads. The thresholds of its
amber marks come from the admin's `etc/storage-stats/custom.ini`, read at every visit. It connects as the `apache`
user through the unix socket (MariaDB's `unix_socket` authentication, `SELECT` on `flashlight` only, no
password), loads nothing from outside, and sends a strict Content-Security-Policy with a nonce and
`Cache-Control: no-store`. `flashlight` is in the nightly database dump.

## Telemetry

Once a day, and after each install, the server sends the author a short report: the installation's ID, the number of
domains, the number of active mailboxes, the size of the mail storage, the EC2 instance type and whether it is Spot or
On-Demand, the AWS region, the time zone, the certificate mode and the Flashlight version. The author uses it to follow how
the project grows and to understand better who uses it. The report never contains mail, domain names, mailbox addresses,
names or passwords. One report a day is kept for 3 years; the latest one and the times of the first and the last report are
kept for good. To check that a report comes from a Flashlight server, the receiving side looks up the DNS records of the
address it came from. It never stores the domain. Of the address it keeps only a keyed hash, against forged reports; the hash
counts for 48 hours and is deleted within a few days after that. If a report is refused, its address stays in a log for 90
days, with the installation's ID and the reason, and the author may block it. The telemetry is part of the server and has no
setting to turn it off.

The report is made and sent by `automation/agent.py` (cron, as root), a short script that can be read there. Its line in
the crontab has the values that come from the stack, and a time of day worked out from the installation's ID (the end of the
config bucket's name), so each server has its own. The mailboxes are counted in PostfixAdmin's database, without those that
are switched off or belong to a domain that is. The size of the storage is that of the newest night of the
[Mail storage statistics](#mail-storage-statistics), or comes from AWS if there is none. What can't be found out is sent as
not known. Run by hand, with the arguments of its line, the script prints the report that it sends. The report after an
install comes from the same command, run by `install-finish` after `READY` (see [Install](#install)).

The telemetry doesn't disturb the server. A report that the author's side can't take (an error there, too many reports at
once, no answer within 30 seconds) is sent again at most twice: after 30 to 90 seconds, then after 5 to 15 minutes. Then the
server waits for its next daily report. A failed report is no event and sends no email.

## Security

- **Instance metadata for root only.** The metadata service (169.254.169.254) hands the instance role's AWS
  credentials to any local process. A firewall rule (nftables, `flashlight_imds`) lets only root reach it, so
  a broken-into web application, which runs as `apache` or `webmail`, doesn't get the server's rights in AWS.
  All of Flashlight's AWS calls run as root; a non-root program of your own that needs AWS access is refused
  there.
- **Webmail apart from the admin site.** Roundcube, the one web application open to everyone, runs in its own
  PHP-FPM pool as the `webmail` user. It reads only its own config; the admin site's configs (PostfixAdmin's
  holds the password of the database of all mailboxes) and its pool's socket are closed to it. The two pools
  share one opcache, which checks the file's rights on every use (`opcache.validate_permission`): without that,
  a script the pool can't read could still be run from the cache. A firewall rule (nftables,
  `flashlight_webmail`) lets the `webmail` user connect only to IMAP (143), sending (587) and ManageSieve (4190)
  on the server itself: not to port 25, nor to the Rspamd controller or Valkey, which have no password from there,
  nor to the internet. The admin's exceptions are in
  `etc/nftables/webmail.nft`. Postfix's `sendmail` command, which queues mail without the network, refuses the
  `webmail` user (`authorized_submit_users`). The CalDAV server runs apart the same way, in its own pool as the
  `dav` user, which may connect only to IMAP (143, the sign-in checks) and sending (587, letters about meetings)
  on the server itself (nftables, `flashlight_dav`); the webmail may also reach the CalDAV server's port 8008.
- **The real address of each sign-in.** The webmail and the CalDAV server log in to Dovecot from 127.0.0.1 for
  everyone. So both tell Dovecot the person's own address (IMAP ID `x-originating-ip`, the Roundcube plugin
  `client_address`), which Dovecot takes only from the server itself (`login_trusted_networks = 127.0.0.1/8`).
  Its log names that address, and its slow-down after failed logins (on only without fail2ban) hits that address
  alone, not every user of the webmail.
- **Network.** Only the mail, web and SSH ports are open; everything else listens on 127.0.0.1 only (MariaDB,
  Rspamd, Valkey, Unbound, OpenDKIM, ClamAV, olefy, ManageSieve). EFS accepts connections from the instance's
  security group only. IPv6 is off. SSH accepts keys only (password logins are off in the image).
- **Encryption.** EFS is encrypted at rest and in transit (TLS mount). The instance's root disk is encrypted with
  the AWS-managed key, so swap is too. Users connect with TLS 1.2 or newer; port 25 offers TLS to other servers.
  The config bucket answers only HTTPS: its bucket policy refuses every request without TLS, whoever makes it.
- **The instance's rights in AWS** (IAM role): associate the stack's own Elastic IP only (named in the role, so a
  compromised server can't take another address of the account); change TXT records only, in the stack's zones
  only; replace only its own stack's instances; signal its own stack and read its status; read its own mail
  storage's size; read the config bucket, write `install-logs/`, and full access to `upload/`; with AlertEmail,
  publish to the stack's alert topic and list its subscriptions; besides, read-only lookups (its instances, Spot
  prices, its Auto Scaling group, the Route 53 zones). It can't change the installer files, so a compromised server
  can't plant a modified installer for the next instances.
- **Passwords.** Generated on the first install, kept in `root/secrets` and `root/credentials` (root only). The
  admin tools are behind the admin site's password (basic auth over HTTPS) and their own logins. Mailbox
  passwords set in PostfixAdmin need at least 12 characters, with a digit, an upper case and a lower case letter;
  a new mailbox can get a random one (PostfixAdmin's password generator, `config.local.php`).
- **fail2ban** bans addresses after repeated failed logins to SSH, mail, webmail, calendars (`dav-auth`) and the
  admin site (nftables). Each jail counts only its own door: the IMAP jails skip the webmail's and the CalDAV
  server's password checks (made to 127.0.0.1, `lip=127.0.0.1` in Dovecot's log), which `roundcube-auth` and
  `dav-auth` count. With fail2ban, Dovecot's own slow-down after failed logins is off
  (`/etc/dovecot/flashlight-penalty.conf`: no socket for its penalty counter), as it counts per address and would
  slow down an office that fail2ban lets through; without fail2ban it stays on.
- **SELinux is off**, for ease of developing the server; a later release may turn it on.
- **The server's reputation.** No open relay, not even for the server itself: port 25 takes mail for its own
  domains only, also from the server (PostfixAdmin's welcome mail); mail out needs a login on 587 or 465, or the
  `sendmail` command (Flashlight's alerts, autoreplies, Sieve forwards); users send only as their own addresses,
  with limits; the admin is warned about compromised mailboxes; DMARC `p=reject` stops others from forging your
  domains.

## Logs

| Log | Contents | Kept |
|---|---|---|
| `/mnt/mailserver/log/instance.log` | The server's events, also those of the cron scripts (see [The event log](#the-event-log)) | Not rotated (about 30 KB a month) |
| `/mnt/mailserver/log/install/` | Install logs of all instances | 90 days |
| `install-logs/` in the config bucket | Logs of failed installs, also after a stack rollback | 90 days |
| `/mnt/mailserver/www/webmail/logs/` | Roundcube, also the PHP errors of the webmail | Weekly, 13 weeks |
| `/mnt/mailserver/www/dav/logs/` | The CalDAV server (see [Calendars and contacts](#calendars-and-contacts)) | Weekly, 13 weeks |
| `/var/log/flashlight-install.log` | This instance's install (root only) | Written once |
| `/var/log/maillog` | Postfix and Dovecot | Weekly, 4 weeks |
| `/var/log/rspamd/rspamd.log` | Rspamd, one line per checked message | Daily, 10 days |
| `/var/log/httpd/` | Apache | Weekly, 4 weeks |
| `/var/log/php-fpm/` | PHP-FPM (`error.log`), PHP errors of the admin site (`www-error.log`) | Weekly, 4 weeks |
| `/var/log/mariadb/mariadb.log` | MariaDB | By size (its package's rule: from 50 MB monthly, 500 MB at once), 6 kept. Over 500 MB at a start of MariaDB: only the last megabyte is kept |
| `/var/log/secure` | SSH logins, sudo | Weekly, 4 weeks |
| `/var/log/fail2ban.log` | Bans and unbans | Weekly, 4 weeks |
| `/var/log/messages`, `journalctl` | The system and all services | Weekly, 4 weeks; the journal by size |

Logs on the instance's own disk are lost when the instance is replaced; the ones on EFS and in the config
bucket stay. Other logs in `/var/log` (package installs, cloud-init, the EFS mount helper, auditd) rotate by
themselves and are rarely needed.

## Backups

- **Databases:** dumped every night at 22:55 to `backup/` on EFS (root only): MariaDB's users and the postfix,
  roundcube, phpmyadmin, flashlight and caldav databases, as consistent snapshots taken without locking, so mail
  keeps flowing. Kept 28 days; old dumps are deleted only after a good run, so a run of failures never eats the
  last good copies. A dump gets its name only when it is whole: one that was cut off leaves no file. Each night writes a
  `BACKUP` line to the event log: the size, or which dumps failed.
- **Mail and everything else:** only with MailStorageBackupPolicy. AWS then backs up the whole EFS once a day
  (its plan `aws/efs/automatic-backup-plan`, vault `aws/efs/automatic-backup-vault`) and keeps each copy 35
  days, billed separately by AWS. A copy restores in the AWS Backup console, to the same file system or a new
  one, whole or chosen folders ([how](INSTALL.md#restoring-from-a-backup)). Without it, mail has no copy besides EFS's own redundancy across Availability
  Zones: messages are files on EFS, and the nightly dumps hold only the databases (mailboxes, aliases,
  settings), not the messages.
- **Deleted mailboxes:** their mail and calendars are kept 30 days in `mail/.deleted/` and can be restored
  ([how](INSTALL.md#mailboxes)).
- **Upgrades:** before a data upgrade, the new instance backs up the databases and the `etc`, `www`, `root`,
  `automation` and `rspamd` folders, and restores them if the upgrade or the rest of the install fails before READY
  ([UPGRADING](UPGRADING.md)). The backup is checked first; if a file of it is missing or damaged, nothing is changed.
  Before a web application update, the same for the application's database and folder. Kept 90 days: `db-backup`
  deletes older ones after a good night, never the one of an upgrade that is still open.

## Releases and upgrades

A release is the three templates, attached to its page on GitHub
([releases](https://github.com/georgio-sd/flashlight/releases)), plus the installer files, published in the
public bucket under its version (`flashlight-mail-server/vX.Y/`). A published release never changes; a fix is a
new release. Stage 1 copies the installer files into the config bucket, and every instance installs from there.
The server image isn't part of a release: stage 1 takes the newest one. Data changes between releases are
migrations, run in order by the new instance; the web applications are updated by their version instead,
whenever the release brings a newer one. How to upgrade: [UPGRADING](UPGRADING.md). How a release is made:
[RELEASING](RELEASING.md).

## Software

| Component | Version | Source |
|---|---|---|
| AlmaLinux | 10 | Flashlight's image, updated at every install |
| amazon-efs-utils (the EFS client) | 4.0 | The release (a prebuilt RPM, see `build/efs-utils.md`) |
| Postfix | 3.8 | AlmaLinux |
| Dovecot (with Pigeonhole) | 2.3 | AlmaLinux |
| OpenDKIM | 2.11 | EPEL |
| MariaDB | 10.11 | AlmaLinux |
| Apache, PHP-FPM | 2.4, PHP 8.3 | AlmaLinux |
| Roundcube, its skin Larry | 1.7, 03ccd35 | The release (pinned) |
| PostfixAdmin | 4.0 | The release (pinned) |
| Kolab calendar plugins | 3.6 | The release: Flashlight's build, with its fixes and additions (`build/calendar.md`) |
| SabreDAV (the CalDAV and CardDAV server) | 4.7 | The release (pinned, with `build/calendar.md`) |
| libphonenumber (phone numbers of the Colleagues book) | 9.0 | The release (in the calendar package, `build/calendar.md`) |
| phpMyAdmin | 5.2 | The release (pinned) |
| Mail storage statistics (`storage-stats` and the admin page) | Flashlight's own | The release: its version is Flashlight's |
| Certbot with the Route 53 plugin | 5 | EPEL |
| Rspamd | 4.3 | The release (pinned) |
| Valkey | 8.1 | AlmaLinux (follows it, see RELEASING) |
| Unbound | 1.26 | AlmaLinux |
| oletools, olefy (connects it to Rspamd) | 0.60, 9c01c57 | oletools: PyPI with pinned hashes; olefy: the release (`olefy.py`) |
| ClamAV | 1.4 | EPEL (its branch, or the next one when it installs as it is) |
| fail2ban | 1.1 | EPEL |
