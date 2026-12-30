<!-- Copyright 2020-2026 Samson (https://github.com/georgio-sd). SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE) -->
# Installing Flashlight

This guide is for the person who installs a Flashlight mail server and looks after it. It assumes you know your
way around the AWS console and CloudFormation, DNS, and a Linux server over SSH. How the server works inside is
described in [How the server works](ARCHITECTURE.md).

The whole installation takes about half an hour, most of it waiting for AWS.

## What you need before you start

1. **An AWS account and a region.** Any region with at least two Availability Zones works; three are
   recommended. Create both stacks in the same region: stage 2 reads the outputs of stage 1, and CloudFormation
   shares them only within a region. Route 53 is global, so your hosted zones work with any region; Flashlight
   copies its server image into the region you pick.
2. **Your mail domains in Route 53.** Each domain must be a public hosted zone in the same AWS account, and
   the domain's registrar must point to the Route 53 name servers. One of them is the **main domain**: the
   server's own names are made from it (`mail.<main domain>` and `admin.<main domain>` by default).
   Flashlight creates the MX, SPF, DKIM and DMARC records itself. If the domain already receives mail
   elsewhere, its MX record moves to Flashlight as soon as stage 1 is created (so create stage 2 right after
   it), and its SPF record is replaced by Flashlight's.
   If you have just created the hosted zone or changed the domain's name servers at the registrar, wait until
   the change is visible before installing (`dig NS <domain>` shows the Route 53 servers); it can take up to
   48 hours. Until then Let's Encrypt can't validate the domain and the certificate isn't issued.
3. **Outgoing mail allowed.** AWS blocks port 25 on new accounts. Ask AWS Support to lift it ("Request to
   remove email sending limitations", see [Asking AWS to allow outgoing mail](#asking-aws-to-allow-outgoing-mail))
   and wait for the answer: without it the server receives mail but can't send any to other servers. Reverse
   DNS of the server's address is set up by Flashlight.
4. **An EC2 key pair** in the region, for SSH access to the server (EC2 console, Key Pairs).
5. **Recommended: a Spamhaus key.** Spamhaus Blocklists via DNS Query are free for small businesses
   ([sign up](https://www.spamhaus.com/data-access/free-data-query-service/)). Spamhaus answers queries from
   AWS only with a key. The spam filter works without it, but noticeably better with it.
6. **The templates** of the Flashlight release: `1-dns-preset.yaml`, `2-deployment.yaml` and
   `x-maintenance.yaml`, attached to the release on [GitHub](https://github.com/georgio-sd/flashlight/releases).

### Asking AWS to allow outgoing mail

AWS lets a server send mail on port 25 only after a request, and it lifts the limit for one region at a time:
a server in another region of the same account needs a request of its own. The request costs nothing and works
with the free Basic support plan. Send it before you install: AWS usually comes back with questions, and the
exchange takes two or three days.

1. Sign in to the AWS account where the server will run and open the form **Request to remove email sending
   limitations**: <https://console.aws.amazon.com/support/contacts#/rdns-limits>.
2. **Email address**: where AWS should answer.
3. **Use case description**: copy the text below, written for a Flashlight server; replace every part in
   [CAPITALS] and remove what isn't true for you. Keep the region in it: the form has no field for the
   region, and AWS lifts the limit only where you ask.
4. **Elastic IPs information** is optional: leave it empty. Before stage 1 the address doesn't exist yet, and
   Flashlight sets its reverse DNS itself.
5. Submit the form.

Replace every part in [CAPITALS] with your own data before you send it:

```text
Please remove the email sending limitations for our account [YOUR ACCOUNT ID] in the region [REGION].

We plan to run our self-managed mail server for our organization on Amazon EC2: Postfix and Dovecot with
Roundcube webmail on AlmaLinux 10, installed with CloudFormation. We prefer it to a hosted mail service
because we want to keep our mail data and the mail server's logs under our own control, and by our estimate
it costs us less. The server will send and receive the everyday email of our users at [YOUR DOMAINS]:
person-to-person correspondence with customers, partners and suppliers. We will send no newsletters,
marketing or other bulk mail, and will use no purchased or collected address lists.

The server will not be an open relay. Mail from other servers will be accepted only for our own domains, and
mail to other domains will be relayed only for our own users after they log in; the server will not forward
mail it receives from one outside server to another.

Sending will be limited and protected: users will have to log in (ports 587 and 465, TLS only) and will be
able to send only as their own addresses, at most 30 messages an hour and 300 a day to other domains, and 20
recipients per message; a mailbox over the limits will be reported to the administrator as possibly compromised. All
outgoing mail will be signed with DKIM, our domains will publish SPF (-all) and DMARC (p=reject) records, and
a spam filter (Rspamd) will check incoming and outgoing mail. We will set the reverse DNS of the server's
Elastic IP ourselves, to mail.[MAIN DOMAIN], the name the server uses in SMTP and which resolves back to the
same address.

Undeliverable mail will return to its sender. Complaints and abuse reports will reach the administrator at
[ADMIN EMAIL].
```

AWS answers by email, at the address you gave in the form. Keep an eye on that mailbox, its spam folder
included, until the request is approved: AWS may ask for more details about how you will use mail, and the
request waits until you answer. Be aware that AWS may turn the request down for an account that was created
only recently.

## Stage 1: address and DNS

In the CloudFormation console, **Create stack** with `1-dns-preset.yaml`. We recommend naming the stack after
your main domain, with dashes for the dots (a stack name can't have dots): `example-com`. Such a name tells at
once which server the resources belong to, and it is also the name the billing shows for the whole server
(see [What the server costs](#what-the-server-costs)). Stage 2 refers to it in its DnsPreset parameter.
CloudFormation can't rename a stack later.

| Parameter | What to enter |
|---|---|
| MainZoneID | The hosted zone of your main domain |
| ZoneIDs | All your mail domains, the main one included |
| AdminSubDomain | Name of the admin site, `admin` by default: `admin.<main domain>` |
| MailSubDomain | Name of the mail server and webmail, `mail` by default: `mail.<main domain>` |
| Updater | Leave as it is. Switching it between Even and Odd re-runs the stack's setup without changing anything else |

The stack takes a few minutes; the first time in an account up to 15, while the server image is copied. It
creates:

- the Elastic IP, the server's permanent address, with reverse DNS pointing to `mail.<main domain>`;
- the A records of `mail.` and `admin.`, and an MX record in every mail domain;
- the config bucket with the installer files of the release, copied from the public Flashlight bucket;
- the server image (AMI) for your region.

If the output `ImageStatus` says the image is still being copied, wait until it is available (EC2 console,
AMIs) before you create stage 2.

Its **Outputs** tab shows what it did: the address (`Eip`), the config bucket (`S3Bucket`), the image
(`ImageId`), the DNS records, and links to the logs of its two Lambda functions.

## Stage 2: the server

**Create stack** with `2-deployment.yaml`. We recommend naming it like the stage 1 stack, with the suffix
`-server`: if stage 1 is `example-com`, stage 2 is `example-com-server`.

The first parameter below, DnsPreset, is the name of the stage 1 stack: `example-com`.

If you have several Flashlight servers in one account, name all of them this way. Then each server's
resources and costs are easy to tell apart:

| Server | Stage 1 stack name | Stage 2 stack name |
|---|---|---|
| A | `example-com` | `example-com-server` |
| B | `example-org` | `example-org-server` |

### Basic settings

| Parameter | Default | What it does |
|---|---|---|
| DnsPreset | | The name of your stage 1 stack (`example-com` in the example above) |
| AdminEmail | | Your e-mail address. It becomes the PostfixAdmin login and receives the mail to `postmaster@` and `abuse@` of your domains, and, with Antispam, a warning about a mailbox that may have been taken over (one that hits the sending limits or sends spam). It is also the contact address of the Let's Encrypt certificate, though Let's Encrypt rarely writes any more. Use an address outside the new server, so this mail reaches you when the server has problems |
| AlertEmail | empty | Optional, but recommended if you want to react quickly when the server breaks. Up to 3 addresses, separated by commas without spaces (`me@example.org,team@example.net`). They get an email when a new server can't take over: its install failed, or AWS can't start an instance at all. A service that hangs on a running server sends no email. Each address is confirmed once, with the link in an email from AWS Notifications. Use addresses on another mail service, never on this server. See [Alert emails](#alert-emails) |
| TimeZone | America/Chicago | The server's time zone ([list](https://www.php.net/manual/en/timezones.php)). Choose the one where most of your users live: the server does its maintenance at night by this clock, and its planned restarts, which leave mail down for 6 to 10 minutes, happen early on Sunday morning (the weekly Spot price check and the scheduled rebuild). Its logs show times in this zone too, and an all-day event makes a person busy for colleagues by this clock |
| CertificateMode | production | `production`: a trusted Let's Encrypt certificate. `staging`: an untrusted test certificate, for test installs; Let's Encrypt allows only a few production certificates for the same names per week. A test install can be switched to production later with a stack update |
| KeyName | | Your EC2 key pair |

### Mail protection

| Parameter | Default | What it does |
|---|---|---|
| Fail2ban | ENABLED | Bans IP addresses for a while after repeated failed logins (SSH, mail, webmail). If several people connect from one internet address (an office behind one router), one wrong password can get the whole office banned: add that address to fail2ban's exceptions, see [fail2ban](#fail2ban). With DISABLED, Dovecot's own slow-down after failed logins stays on instead |
| Antispam | ENABLED | The spam filter (Rspamd). Spam goes to the Junk folder, obvious spam is refused. Also turns on the limits for outgoing mail and the warnings about compromised mailboxes |
| SpamhausDQSKey | empty | Your Spamhaus DQS key (hidden in the console). With it, the spam filter checks each message's sending server, domains and links against the Spamhaus blocklists, the most widely used lists of known spam sources. Spamhaus answers servers in AWS only with a key; without one these checks are skipped. Needs Antispam |
| AttachmentPolicy | Score | Attachments of risky file types. `Score`: they only add to the spam score. `Gmail`: mail with a file type Gmail blocks (exe, js, bat, iso, lnk...) is refused, also inside archives; archives that can't be checked, as they are encrypted or damaged, go to Junk. `Strict`: Gmail plus more Windows file types from Outlook's blocked list (reg, url, inf, vhdx, PowerShell...) |
| Antivirus | DISABLED | Virus scanning (ClamAV): mail with a virus is refused. Needs Antispam and a medium or larger instance type (4 GB of memory or more): the virus scanner needs about 1 GB of memory on top of what the other services use |

### Network

| Parameter | Default | What it does |
|---|---|---|
| VpcCidr | 10.0.0.0/16 | Address range of the server's VPC: `10.0.0.0/16`, `172.16.0.0/16` or `192.168.0.0/16`. Change it only if you plan to connect this VPC to another one (VPC peering or a VPN) that already uses the same range: connected VPCs must not overlap |
| SubnetMask | 8 | Size of each subnet: `8` = /24 (256 addresses), `10` = /22, `12` = /20, `14` = /18. The server needs only a few addresses, so the default is enough |
| AZoneNames | | Three Availability Zones of the region (two with TwoAZoneConf) |
| TwoAZoneConf | DISABLED | ENABLED only in regions with two zones |

Don't change the network settings after the install.

### Server

| Parameter | Default | What it does |
|---|---|---|
| InstanceType | t3.small | Main instance type: t3.small, t3.medium, t3.xlarge, c7i.large, c7i.xlarge, m7i.large or m7i.xlarge. t3.small (2 GB) is enough for a small company with the spam filter; t3.medium (4 GB) or larger for the antivirus. See [Choosing the instance type](#choosing-the-instance-type) |
| InstanceType2 | t3a.small | The pair of InstanceType, of the same size and memory: t3a for t3, c6a for c7i, m6a for m7i (t3.medium with t3a.medium; the template checks it). With Spot it gives the Auto Scaling group more capacity pools to choose from: a single type is sometimes unavailable on Spot for a while. With On-Demand the server runs on InstanceType, and on this one only when AWS has no capacity of the first. `None`: only InstanceType; when AWS has no capacity of it, the server waits without an instance until capacity returns |
| InstanceLifecycle | On-Demand | `On-Demand`: the regular price, and the instance is never taken back. `Spot` costs much less, if you accept a short break in mail now and then: AWS may take the instance back when it needs the capacity, with a two-minute notice. The server watches for that notice: it stops its services cleanly and asks for a new instance, which installs itself and continues with the same mail storage (EFS). Mail is down for about 6 to 10 minutes; other mail servers deliver what they couldn't meanwhile, and no mail or data are lost. A weekly price check also moves the server to a cheaper Spot pool when its own has become expensive, with about half a minute without mail |
| RebuildAfterDays | 30 | The server is rebuilt from scratch on current packages once it is this old, on the next Saturday-to-Sunday night at 03:15 (about half a minute without mail: the old server works until the new one is ready to take over, and goes on if it fails). This is how it gets security fixes and updates: the operating system, and the programs installed from its repositories (Postfix, Dovecot, Rspamd, ClamAV and others). The web applications (Roundcube, PostfixAdmin, phpMyAdmin) come with the Flashlight release and are updated by [upgrades](UPGRADING.md). Every new server starts from Flashlight's base image (its AlmaLinux version is in the [CHANGELOG](../CHANGELOG.md) of each release) and updates it to the current packages at the install. 0 turns it off |
| DiskVolumeSize | 10 | The server's disk in GiB: the system plus a swap file for short memory peaks, sized automatically (half the memory, at most 4 GB). 10 for types with 2-4 GB of memory, at least 12 for 8 GB and more |

**Lower prices without Spot.** A 1- or 3-year Reserved Instance or Savings Plan, bought in the AWS console,
lowers the On-Demand price close to the Spot level. Set InstanceLifecycle to On-Demand and keep InstanceType2:
in the rare hours when AWS has no capacity of the reserved type, the server runs on the second one at its
On-Demand price instead of waiting without an instance. A Compute Savings Plan covers both types.

### Mail storage (EFS)

| Parameter | Default | What it does |
|---|---|---|
| MailStorageThroughputMode | bursting | `bursting` costs nothing extra and suits a mail server. `elastic` only if constant heavy traffic uses up the burst credits |
| MailStorageLifecyclePolicy | AFTER_30_DAYS | Files not opened for this long move to the cheaper Infrequent Access class, and come back on first access |
| MailStorageBackupPolicy | DISABLED | ENABLED: daily backups of the whole storage with AWS Backup (billed by AWS) |

The template checks the combinations before it creates anything: a Spamhaus key or the antivirus without the
spam filter, the antivirus on a small instance type, a second instance type that isn't the pair of the first,
or a disk too small for the swap file are refused with an explanation.

### What happens next

CloudFormation creates the network and the storage, then the server. The server updates its operating system,
installs its programs, restarts, sets up the data and gets its certificate. When its services are up, it reports
to CloudFormation and the stack becomes **CREATE_COMPLETE**, usually 10 to 15 minutes after you started.

If the installation fails, the stack rolls back, usually within a quarter of an hour of its start. Each
step of the install has a time limit, 30 minutes for the longest one, so if one hangs, it can take up to an hour. The
install log is then in the config bucket, in `install-logs/` (see [Troubleshooting](#troubleshooting)).

With AlertEmail, each address gets an email from **AWS Notifications** ("Subscription Confirmation") a minute
after the stack starts. Click its link within 48 hours; look in the spam folder if it isn't there.

**Protect both stacks from deletion.** Once stage 2 is CREATE_COMPLETE, turn on termination protection for the
stage 1 and the stage 2 stack: CloudFormation console, the stack, **Stack actions**, **Edit termination
protection**, **Activated**. A stack can then be deleted only after the switch is turned off again, so a click on
**Delete** by mistake does nothing. It doesn't affect updates: upgrades, maintenance mode and settings changes
work as before. A template can't set it; it is a setting of the stack.

### Alert emails

The server runs unattended: AWS replaces its instance after a Spot interruption, for the scheduled rebuild or
after a failure, and the new instance installs itself. With AlertEmail you get an email when that doesn't work:

| Email | When |
|---|---|
| server install failed on a new instance, retrying | The install on a new instance failed; another one tries in 5 minutes (while a stack update runs, 5 minutes after its end) |
| server is DOWN, install failed 3 times | Three installs in a row failed; no more attempts. The last instance stays up so you can look at it. Once the cause is fixed, terminate it (its Auto Scaling group starts a new one) or update the stack |
| server install failed, no retry | The install on a new instance failed, and AWS CloudFormation didn't answer or the stack's last operation broke off, so no other attempt is made. The email says which of the two it is and what to do. If mail is down and no stack update runs, terminate the instance: its Auto Scaling group starts a new one |
| server is up again | An install worked after failed ones |
| the stack update didn't learn that the new server works | The new server is ready, but AWS CloudFormation didn't take its signal, and rolls the update back. Run the same update again |
| one command is needed on the server | The new server works, but the end of the data's upgrade couldn't be recorded. Run the command in the email soon: otherwise the next install brings back the data from before the upgrade |
| check the server's public address | The new server works, but taking the public address once more, to be sure, failed. The email says how to check it |
| server is DOWN, its data belong to a newer release | A stack update to a newer release failed, and the data couldn't be brought back, so the previous server can't use them. See [UPGRADING](UPGRADING.md#if-the-upgrade-fails) |
| server is DOWN, it can't reach its mail storage | A new server is installed, but after its restart it couldn't reach the mail storage (Amazon EFS) for 5 to 10 minutes. It goes on trying every minute, and works once the storage is there; in some cases "the server restarted itself after a long break of its storage" follows then. The email says what to look at meanwhile |
| server is DOWN, its mail storage doesn't answer | The mail storage (Amazon EFS) hasn't answered the server for 10 minutes. Nothing on the server can work without it. Once it answers, the server restarts itself, and "the server restarted itself after a long break of its storage" follows. The email says what to look at meanwhile |
| a planned replacement failed, the server goes on | The scheduled rebuild or the price check wanted a new server, and it couldn't be installed. The server works as before, and the next weekly check tries it again. If the email comes every week, look for the cause in the install log it names |
| a server that isn't needed any more may still run | The new server works after a planned replacement, but the previous one couldn't be terminated. It is idle and goes by itself within a quarter of an hour. The email says where to look if it doesn't |
| server is down, installing it on a new instance | A newer server was gone before it was finished, and left the data in a state only a new install can put right. The previous server asked for one; nothing to do unless its install fails |
| server is down, the state of its data can't be read | After a failed stack update the previous server would take over again, but can't read which release the data belong to. It looks again every minute; "server is up again" follows when it worked |
| the previous server can't take over again | After a failed stack update the previous server is taking over again, but its services or the public address aren't back after 6 minutes. It goes on trying; "server is up again" follows when it worked |
| the server restarted itself after a long break of its storage | The connection to the mail storage (Amazon EFS) was gone for 5 minutes or more, or it couldn't be reached when the server started. Once it was back, the server restarted itself. Nothing to do if mail works |
| the DNS records weren't checked | The install of the new server went on, but Amazon Route 53 didn't answer when it checked the SPF, DKIM and DMARC records of your domains, or refused. Records that were there stay as they are. Run the command in the email, soon if you have just added a domain: other servers may refuse its mail until its records are there |
| the new server couldn't be checked | The instance metadata of AWS didn't answer for 3 minutes at the end of the install. The email has the command that makes the check later |
| the install can't start on a new instance | The new instance can't even begin the install; the email says why (the AWS CLI or the config bucket isn't available, or stage 2 was updated to a new release before stage 1). It repeats about every 35 minutes until an install works; a stack create or update fails at once instead. No "up again" email follows here: the instance can't record the failure anywhere, so when these emails stop, check that mail works |
| ALARM: "...-no-mail-server-instance" | For 15 minutes AWS couldn't start any instance: no free capacity of the instance types. AWS keeps trying; for a server sooner, update the stack with On-Demand or a second instance type |
| OK: "...-no-mail-server-instance" | An instance runs again (the install itself is reported by the emails above). One OK email also comes right after the alarm is made: when you first set AlertEmail on a running server and when you switch maintenance off. It only shows the emails arrive |

A failed stack create or update sends no email: the stack rolls back, and you see it in the console. Only the
emails about a server that works but needs your help, or a previous server that can't take over again, come during a
stack operation too.

**What sends no email:** a server that runs, but whose mail doesn't work, unless its mail storage is the cause. AWS
checks only that the instance runs. Let a monitoring service outside check it every few minutes: ports 25 and 587 (the
answer starts with `220`) and 993. A check that also signs in to a mailbox sees more: a port can answer while the
database behind it doesn't work. What to do then: [Troubleshooting](#troubleshooting).

- **Use outside addresses.** When the server is down, it can't receive mail, so an address on one of its own
  domains would never get the alert. AdminEmail stays as it is; AlertEmail can be the same outside address or
  others.
- **Confirm each address.** Every address gets its own confirmation email; until its link is clicked, it gets
  no alerts. AWS drops an address that isn't confirmed within 48 hours. After each install the server checks
  the addresses and writes a `WARN` line to `instance.log` for every address that isn't confirmed or subscribed.
- **Changing the addresses.** Update the stack with the new AlertEmail; this doesn't touch the server. The
  subscriptions follow the order of the list: a changed address gets a new confirmation email, and so do the
  addresses after one you remove; click its link like the first time. Adding the first address or clearing
  the field replaces the server like any other change of its settings.
- **Getting an address back.** If an address was dropped (not confirmed in time) or someone clicked
  "Unsubscribe" in an alert, the stack doesn't know: update it once without that address and once with it
  again, and a new confirmation email comes.

The emails cost nothing in practice (AWS SNS: the first 1000 emails a month are free; the alarm is within
CloudWatch's 10 free alarms).

## What the server costs

AWS bills all the services of an account together. Flashlight tags its resources so that you can pick the mail
server's own costs out of that bill, and, with several servers, see each one apart.

Every resource of the server that AWS can tag has two tags:

| Tag | Value | Use |
|---|---|---|
| `Name` | `<stack name>-Flashlight` | Which stack made it, in the AWS consoles |
| `flashlight:installation` | The stage 1 stack name, on the resources of both stacks | The whole server, in the billing |

The mail storage backups (MailStorageBackupPolicy) get the tags of the file system, so their cost counts for the
server too.

The server image copy in your region (its `Name` starts with `Flashlight AlmaLinux`) counts for the server whose
stage 1 copied it; it costs a few cents a month. See [Old server images](#old-server-images).

**Turn the tag on for the billing, once per account.** AWS shows costs by a tag only after it is activated. Do it
as the root user or an IAM user with access to the billing; in an AWS Organization, in its management account.

1. Billing and Cost Management console, **Cost allocation tags** (under Cost Organization). One table lists all
   tags of the account, AWS's own (`aws:...`) and yours.
2. Type `flashlight:installation` in **Find cost allocation tags**. The tag shows up in the table only up to a
   day after the first install; until then it isn't there, come back later.
3. Tick it and click **Activate**. Its status turns from Inactive to Active.

Costs are split by the tag from then on; it takes up to a day before Cost Explorer shows them. **Backfill tags**
(top right) applies it to the costs of earlier months too.

**See the costs.** Billing and Cost Management console, **Cost Explorer**: **Group by** Tag
`flashlight:installation` shows each server side by side; **Filter** Tag `flashlight:installation` with one
server's value shows that server alone.

Not in the server's costs: the Route 53 hosted zones (they belong to your domains, and Flashlight doesn't tag
them) and the AWS Support plan.

## Choosing the instance type

The server's load comes from three things, and each needs something different:

| What people do | What it uses | Measured cost |
|---|---|---|
| **Webmail** (Roundcube in a browser) | CPU | about 0.3% of a t3 server per active user |
| **Mail programs and phones** (Outlook, Thunderbird, Apple Mail, phone mail apps) | Memory | about 1.5 MB per open connection; a desktop program keeps 1-3 connections, a phone 1-2 |
| **Incoming mail, spam and virus checks** | Little CPU; the antivirus takes about 1 GB of memory | about 1000 messages an hour add 3% CPU |

**Mailboxes are not active users.** The numbers below are about what the server does **at the same moment**, not about
how many mailboxes it holds:

- **Active users** are the people working in webmail at the same time, each with an action every 15-45 seconds
  all day long. Real users are much less busy: they read a message, then write a document or go to a meeting.
- **Connections** are the mail programs and phones connected right now.

A mailbox that nobody is using at the moment costs the server nothing but its space on the mail storage. So one
server holds **many more mailboxes than the numbers below**. An office with 500 mailboxes may have 50 people in
webmail at the same moment and a few hundred programs and phones connected: a t3.medium or a c7i.large handles
that easily. Size the server by your **busiest hour**, not by the number of mailboxes.

| Instance type (pair) | vCPU / memory | Active webmail users | Mail program connections | Antivirus |
|---|---|---|---|---|
| t3.small (t3a.small) | 2 / 2 GB | 150 (workday) | about 300 | no |
| t3.medium (t3a.medium) | 2 / 4 GB | 150 (workday) | about 600 | yes |
| c7i.large (c6a.large) | 2 / 4 GB | 300 (any time) | about 600 | yes |
| m7i.large (m6a.large) | 2 / 8 GB | 300 (any time) | about 2000 | yes |
| t3.xlarge (t3a.xlarge) | 4 / 16 GB | 450 (workday) | several thousand | yes |
| c7i.xlarge (c6a.xlarge) | 4 / 8 GB | about 600 (any time) | about 2000 | yes |
| m7i.xlarge (m6a.xlarge) | 4 / 16 GB | about 600 (any time) | several thousand | yes |

- **Workday (t3):** the number holds for a 10-hour workday within the t3 CPU credits (see below). Around the
  clock, a t3 carries about 60 (small, medium) or 230 (xlarge) active users at no extra cost. More users still
  get fast answers, but the extra CPU is billed. If you are often above the number, move to a bigger type. For
  t3.xlarge the limit is response time, not credits.
- **Any time (c, m):** these types have no credits. The number keeps the CPU near 75% at any hour, with the same
  response times as a t3 at its workday number: half of the answers in about 0.2 s, 95% within 0.8 s. The two
  types of a pair (c7i and c6a, m7i and m6a) carry the same load.
- **Connections:** the server sizes its limit by memory. Above it, a new connection is refused politely and the
  connected ones keep working. To estimate your office, count each person's devices: a desktop program plus a
  phone is usually 2-4 connections.

**Which one to pick:**

- **t3.small:** a small office without antivirus, the cheapest option.
- **t3.medium:** a small or medium office with antivirus. It has the same CPU as t3.small; the extra memory is for
  the antivirus and for mail programs.
- **c7i.large:** many people in webmail for most of the day. The whole CPU is always yours at a fixed price.
- **m7i.large:** many mail programs and phones, or large mailboxes. Same CPU as c7i.large, twice the memory.
- **xlarge types:** for larger offices. Choose t3, c or m by the same rules.

**The second type** (InstanceType2) should normally be the pair. With Spot, AWS sometimes has no capacity of one
type for a while, and the Auto Scaling group then starts the other one.

**After a server replacement** (a Spot interruption, the scheduled rebuild, a type change), all mail programs
reconnect within a minute or two. With a couple of thousand connections, logins are slow for those first
minutes, then back to normal.

### t3 CPU credits

A t3 server is guaranteed only part of its CPU (the **baseline**). It earns credits while it runs below the
baseline and spends them above it. Flashlight runs t3 in **Unlimited** mode (the AWS default): the server
**never slows down**, and CPU used beyond the earned credits is **billed** at $0.05 per vCPU-hour (on Spot too).

| Type | Baseline | Active webmail users within the baseline: around the clock / 10-hour workday |
|---|---|---|
| t3.small, t3.medium | 20% | about 60 / about 150 |
| t3.xlarge | 40% | about 230 / about 450 (limited by response time) |

- **A quiet night pays for a busy day:** the credits earned overnight cover the workday. A shorter workday allows
  a little more, an evening load a little less.
- **Credits belong to the running instance.** A new one (after a Spot interruption, a scheduled rebuild or a type
  change) starts with none, so the first busy day may be billed.
- **Going over is cheap:** a t3.small kept at about 150 active users around the clock adds roughly $18 a month. If
  that happens every day, a c or m type is the better deal.

## First login

Log in to the server over SSH with your key:

```
ssh -i your-key.pem ec2-user@mail.<main domain>
```

The generated passwords are in `/root/credentials`:

```
sudo cat /root/credentials
```

| Entry | Where it is used |
|---|---|
| Admin web access | The admin site `https://admin.<main domain>/`: user `admin` and its password. The browser asks for it before any of the admin tools; the site then opens a page with links to them |
| PostfixAdmin superadmin | `https://admin.<main domain>/padmin/`: login is your AdminEmail. Here you manage domains, mailboxes, aliases and their passwords |
| PostfixAdmin setup password | PostfixAdmin's setup page, rarely needed |
| MariaDB | phpMyAdmin, `https://admin.<main domain>/myadmin/` |
| Rspamd web interface | The spam filter, `https://admin.<main domain>/rspamd/` (with the spam filter) |

The file lives on the mail storage, so it stays the same when the server is replaced. Keep a copy of it in
your password manager.

### Mailboxes

All your mail domains are already in PostfixAdmin, each with the `abuse@` and `postmaster@` aliases. Create
the mailboxes in PostfixAdmin (**Virtual List**, **Add Mailbox**), and set their quotas there.

**Fill in the Name of every mailbox** (first and last name, "John Smith"). The address book "Colleagues" of
webmail, phones and computers takes the names from there, and so do the calendars: people then find each other by
name when they write a letter, invite someone to a meeting or look for a colleague's busy times, and a calendar
shown to a colleague is named after its owner. A mailbox without a name shows only its address (see
[Calendars and contacts](CALENDAR.md#fill-in-the-names-of-the-mailboxes)).

**Mailbox passwords.**

- **Requirements.** At least 12 characters, with at least one digit, one upper case and one lower case letter.
  A password that doesn't meet them is refused, and the form says what is needed.
- **A random password for a new mailbox.** Leave both password fields empty in **Add Mailbox**. PostfixAdmin
  makes up a random 12-character password and shows it once, at the top of the page after the mailbox is created.
  Copy it then: it can't be seen later and isn't in the welcome mail. It is built from digits and letters of
  both cases, but isn't checked against the requirements, so now and then it lacks one kind (a digit, most
  often). It is just as safe: what makes a password strong is its length and randomness.
- **Changing a mailbox's password.** Type a new one. PostfixAdmin makes one up only for new mailboxes; on edit,
  empty password fields keep the password as it is. On the server, `pwgen -csn 12 1` gives a random one.
- **Passwords set before** keep working: the requirements apply only when a password is set.
- **Your own rules** go to `/mnt/mailserver/etc/postfixadmin/custom.php` (see
  [Customizing the server](#customizing-the-server)).

PostfixAdmin's own mail (the welcome mail of a new mailbox, **Send Email**, **Broadcast message**) comes from
`postmaster@` of your main domain and reaches your own mailboxes only: the server doesn't pass mail on to outside
addresses without a login. To write to an outside address, use webmail.

Quotas are in MB, and 0 means no limit (the default for new domains and mailboxes):

- **Mailbox quota** (set on the mailbox): the server enforces it. Mail for a full mailbox is refused while the
  sender's server is still connected ("552 Mailbox is full"), so the sender is told, and the user can't save
  more until they delete some mail. Roundcube shows how full the mailbox is.
- **Domain limits** (Domain List, edit the domain): **Mailbox Quota** is the largest quota you can give one
  mailbox of the domain, **Domain Quota** the most its mailboxes' quotas may add up to. PostfixAdmin checks
  them when you create or change a mailbox; the mail itself is limited only by each mailbox's quota.

A mailbox can be turned off without deleting it: clear **Active** in its settings. Its mail is then refused
("User unknown"), and it can't log in or send, but its mail, filters and webmail settings stay as they are;
turn it on again and everything is back. **Active** of a domain does the same for all its mailboxes at once.

A deleted mailbox's mail goes to `/mnt/mailserver/mail/.deleted/` within 10 minutes and is kept there for 30
days. Its calendars are deleted at the same time, and other people lose their access to them; each calendar
with events is kept in the same trash folder as an `.ics` file (`calendar/<calendar name>.ics`).
Before you create a mailbox with the same address again, wait for the move (a `MAILBOX` line in
`/mnt/mailserver/log/instance.log`): a mailbox created sooner gets the old one's mail.

**Restoring a deleted mailbox** (within the 30 days):

1. Create the mailbox again in PostfixAdmin (**Add Mailbox**) with the same address and a new password: the
   commands below need it to exist.
2. Log in to the server over SSH (see [First login](#first-login)) and bring back the mail and filters as
   root. The name of the mailbox's trash folder (such as `20261125-230930-user@example.com`) is in the
   `MAILBOX` line of `/mnt/mailserver/log/instance.log`:

   ```
   sudo -i
   cd /mnt/mailserver/mail
   mv .deleted/<trash folder> restore
   doveadm import -u <address> maildir:/mnt/mailserver/mail/restore/mail "" all
   [ -d restore/sieve ] && mkdir -p sieve/<domain>/<address> && cp -a restore/sieve/. sieve/<domain>/<address>/
   [ -d restore/calendar ] && cp -r restore/calendar /home/ec2-user/calendar && chown -R ec2-user: /home/ec2-user/calendar
   rm -rf restore
   ```
3. If the mailbox had calendars, download them to your computer (for example
   `scp -r ec2-user@<server>:calendar .`), then delete the copy on the server (`rm -rf ~/calendar`). Log in to
   webmail as the mailbox, open **Calendar**, click **Import** and import each file. Events of the main calendar
   go into the mailbox's own calendar; for any other, first create a calendar with that name and import into it.

Folders, read flags and filters come back, merged with any mail that arrived since. Webmail settings and
contacts are not restored: they are only in the nightly database dumps in `/mnt/mailserver/backup/`. Access to
the calendars given to other people is not restored either: give it again.

### Webmail

Webmail (Roundcube) is at `https://mail.<main domain>/`: users log in with their full e-mail address and
password. Messages can be up to 25 MB, both those sent and those received (a bigger message from outside is
refused). Attachments are encoded for sending, which makes them about a third bigger, so the files of one
message can add up to about 18 MB; webmail shows this limit when a file is attached.
Filters and the out-of-office reply run on the server when a message arrives, so they work whatever mail program
the user reads with; spam goes to Junk before them and gets no reply. Messages in Trash and Junk are deleted
30 days after they got there.

**Example: an out-of-office reply.** Settings → **Out of Office**: write the **Subject** and the **Body** (for
example "I am away until 15 August"), enter the dates in **Start time** and **End time** (the time next to
them is optional), set **Status** to **On**, and **Save**. The reply goes out only between those dates, once
per sender every 7 days (**Advanced settings** → **Reply interval** changes that), and never to mailing lists
or automatic messages. If mail also comes to the user through aliases, click **Fill with all my addresses**
under **My e-mail addresses**: only mail sent to those addresses gets the reply.

**Example: mail from one company into a subfolder of the Inbox.**

1. Settings → **Folders** → **Create**: **Folder name** `Partners`, **Parent folder** Inbox, **Save**.
2. Settings → **Filters** → **Create**: **Filter name** `Partners`; **Scope**: matching all of the following
   rules; **Rules**: change **Subject** to **From**, keep **contains**, enter `@partner.com`; **Actions**:
   **Move message to** → `Partners` (under Inbox); **Save**.

Also worth knowing:

- **Junk** in the toolbar above a message (**Not junk** in the Junk folder) moves it and teaches the spam
  filter, when it is on; see [The spam filter](#the-spam-filter);
- **Larry**, an older and more compact look: Settings → **Preferences** → **User Interface** → **Interface skin**;
- **Calendar** and **Contacts**: meetings with colleagues and people outside, calendars shown to
  colleagues, colleagues' busy times, and the "Colleagues" address book of everyone in the domain, with the phone
  numbers people add themselves, also on phones and computers. The guide for users:
  [Calendars and contacts](CALENDAR.md).

Roundcube's own help for users: https://docs.roundcube.net/doc/help/1.1/en_US/

### Mail programs

Add the account in the mail program as an **IMAP** account. Most programs ask for the e-mail address and the
password first; if they then show server settings, or offer "manual setup", "advanced" or "other", enter the
server name yourself:

| | Server | Port | Security | Login |
|---|---|---|---|---|
| Incoming (IMAP) | `mail.<main domain>` | 993 | SSL/TLS | the full e-mail address and its password |
| Outgoing (SMTP) | `mail.<main domain>` | 587 | STARTTLS | the same; authentication "normal password" |

| Program | Where to add the account |
|---|---|
| Outlook | File → Add Account; then Advanced options → Let me set up my account manually → IMAP |
| Thunderbird | Account Settings → Account Actions → Add Mail Account; then Configure manually |
| Apple Mail (Mac) | Mail → Add Account → Other Mail Account |
| iPhone, iPad | Settings → Apps → Mail → Mail Accounts → Add Account → Other → Add Mail Account |
| Android (Gmail app) | Settings → Add account → Other → Personal (IMAP) |

Calendars and contacts are set up apart, as their own accounts: see
[Phones and computers](CALENDAR.md#part-3-phones-and-computers).

**One server, several domains.** One Flashlight server can hold mailboxes of several domains, for example
`john@example.com` and `sam@domain.net`. The first domain of the server is its **main domain**, and the server
has one name for all of them: `mail.<main domain>`. If `example.com` is the main domain here, both John and Sam
enter `mail.example.com` as the server, never `mail.domain.net`:

- the server's certificate is issued for `mail.<main domain>` only, so any other name gives a certificate warning;
- a program that finds the settings itself reads them from the DNS of the address's domain: Flashlight writes
  there, for every domain of the server, records that point to `mail.<main domain>` (SRV records for IMAP,
  sending, calendars and contacts). Programs that don't read them guess the server from the address instead, and
  for `sam@domain.net` guess wrong. Even when the automatic setup works, check that the server name is
  `mail.<main domain>`.

**Also supported:**

- incoming on port 143 with STARTTLS;
- outgoing on port 465 with SSL/TLS.

If a network blocks one port, try the other.

**Not supported:**

- POP3 (use IMAP: mail stays on the server and every device sees the same folders);
- sending through port 25 (it receives mail from other servers and accepts no logins);
- connections without encryption (TLS 1.2 or newer is required).

**If sending fails** while receiving works, check the outgoing settings first: an outgoing server on port 25, or
with the automatic setup still on, is the usual cause. In Apple Mail, turn off "Automatically manage connection
settings" and enter port 587 with TLS.

One mailbox may have up to 30 connections from one address, so a computer and a phone behind the same office
router both fit.

**Message size and old mail in Trash and Junk** work as in webmail. A message can be up to 25 MB, both sent and
received; attached files grow by about a third when a message is sent, so they can add up to about 18 MB. A
bigger message is refused, and the program says so when it sends. Messages in Trash and Junk are deleted on the
server 30 days after they got there, whichever program put them there; the program then removes them at its next
sync.

**Classic Outlook for Windows** may make its own Deleted Items, Junk Email and Sent Items folders next to the
server's Trash, Junk and Sent, so webmail and other programs then show two of each. Flashlight empties the trash
and spam folders of both kinds after 30 days and learns from both, but a program that uses the server's folders
(Thunderbird or Apple Mail, for example) keeps one set and is the better choice.

### Checking that it works

1. Send a message from a new mailbox to an outside address (Gmail, for example) and back. Gmail often puts the
   first messages from a newly installed server into Spam, short test messages especially, even when the
   server is set up correctly: its address has no reputation with Gmail yet. That is normal: mark them **Not
   spam**, and after a while Gmail stops doing it.
2. In Gmail, **Show original** of the received message should show SPF, DKIM and DMARC as PASS.
3. Check the server's setup at [mail-tester.com](https://www.mail-tester.com/): send a message from one of the
   server's mailboxes to the address the page shows, then open the result. It rates the message out of 10 and
   explains each point: DNS records, signatures, blocklists, content. Write a few real sentences: an empty or
   one-word message costs points by itself.
4. `sudo tail /mnt/mailserver/log/instance.log` shows the server's events; the last one after the install is
   `READY`.

## Everyday tasks

### Changing the install settings

Most stage 2 parameters can be changed with a stack update (**Use current template**): the instance type,
Spot or On-Demand, the spam filter, the antivirus and the others. The update replaces the server with a new
one that has the same data; mail is down for about half a minute, with the antivirus for about a minute. The old
server works until the new one has all its packages and files and has restarted. If the new one fails to install, the stack rolls back and
the old one goes on working, without any break if the new one hadn't taken over yet. In one case it needs your help:
[If the previous server didn't stop](UPGRADING.md#if-the-previous-server-didnt-stop).

### Replacing the server now

The server is rebuilt on schedule (RebuildAfterDays). You can have a new one at once too, for an urgent security fix or a new
`user-script.sh`, for example. The data stay in both ways below.

**The server works: the new one first.** Run on the server:

```
sudo /mnt/mailserver/automation/replace-instance --planned "a security fix"
```

The text goes to the event log (`/mnt/mailserver/log/instance.log`). A new server is installed while this one works, takes
over after 5 to 8 minutes, and this one is deleted. Mail is down for about half a minute. If the new server fails to install, this one
goes on working, and with AlertEmail you get an email. If the command can't begin now, while a stack update runs for example,
the event log has a line `REPLACE ... not now` with the reason. In the CloudFormation console an update that changes only
RebuildAfterDays by one day does the same.

**The server is broken: at once.** The same command without `--planned`:

```
sudo /mnt/mailserver/automation/replace-instance "the server is broken"
```

Mail is down for 6 to 10 minutes: this server is deleted first, then the new one is
installed. So there is no way back to it if that install fails.

The command first stops the services, usually within seconds. If it hangs for more than 5 minutes, or you can't log in,
terminate the instance in the EC2 console: its Auto Scaling group starts a new one.

### What can't be changed after the install

- **The main domain** (MainZoneID). The server's names, its certificate and its reverse DNS are made from it. Other
  mail domains can be added and removed at any time (below), the main one stays.
- **The names of the server** (MailSubDomain, AdminSubDomain). The certificate is issued once for these names, and
  mail programs and DNS records point to them.
- **The network settings** of stage 2 (VpcCidr, SubnetMask, AZoneNames, TwoAZoneConf).

To change any of these, install a new server and move the data to it (the mail, the PostfixAdmin and Roundcube
databases). This guide doesn't cover such a move.

### Adding or removing a mail domain

The domain list belongs to stage 1, and stage 1 can't change it while stage 2 uses it. So the server goes into
maintenance mode for a moment (about 15 minutes without mail service; other servers retry their deliveries):

1. Create the new domain's hosted zone in Route 53, if it isn't there yet. If the domain is registered
   elsewhere (not in Route 53), go to the registrar's site and replace the domain's name servers with the
   four listed in the zone's NS record, then wait until `dig NS <domain>` shows them (up to 48 hours).
2. Update the stage 2 stack with `x-maintenance.yaml` (**Replace current template**), keeping the parameters.
   The server is shut down; all data stay.
3. Update the stage 1 stack with the same `1-dns-preset.yaml`, adding the zone to **ZoneIDs** (or removing it).
4. Update the stage 2 stack with `2-deployment.yaml`, keeping the parameters.

Stage 1 creates the domain's MX record and the records that let mail programs and phones set themselves up; the
new server adds the domain to PostfixAdmin, creates its DKIM key and its SPF, DKIM and DMARC records.
A removed domain loses Flashlight's DNS records and its DKIM key, but stays in PostfixAdmin with its mailboxes:
delete it there if you no longer need them. Deleting the domain in PostfixAdmin deletes its mailboxes and aliases
too; their mail and calendars go to `/mnt/mailserver/mail/.deleted/` within 10 minutes and are kept there for 30
days. A domain deleted in PostfixAdmin but still in the stack's list comes back, empty, at the next instance
install.

### Upgrades

See [Upgrading Flashlight](UPGRADING.md).

### Mail storage statistics

`https://admin.<main domain>/storage_stats/` (the **Mail storage statistics** tile on the admin site's start page)
shows who uses the mail storage. The server takes a snapshot every night at 04:15 (server time), so the page shows
the state of that morning; a new server shows it from its first night on.

- **Storage (EFS):** how much the server stores, as AWS bills it, and how that grew over 7 and 30 days, 3, 6 and 12
  months; how much of it is in the cheaper Infrequent Access class; what it costs a month by AWS's list prices, and what it
  would cost without Infrequent Access; and what it holds: mail, deleted mailboxes,
  the web applications, the database, upgrade backups and dumps, and file overhead. A (?) next to each part
  explains it.
- **Domains:** each domain's size, messages and mailboxes, its share and growth over 30 days, its deleted
  mailboxes.
- **Mailboxes:** each mailbox's size, messages, unread mail in the Inbox and how that changed over 30 days, its
  Trash, Junk and Sent, its quota. Click a column title to sort; find a mailbox by address or name, or show one
  domain. Amber marks what is worth a look: over 400 unread in the Inbox or 200 more in 30 days (possibly a
  mailbox nobody reads any more), or over 90% of the quota used. Your own thresholds go into
  `/mnt/mailserver/etc/storage-stats/custom.ini`, which explains itself. Grey rows are mailboxes that don't
  work: turned off, or their domain is.
- **Deleted mailboxes:** the mail kept for 30 days after a mailbox was deleted (see [Mailboxes](#mailboxes)),
  with the days left.

**Why the storage holds more than the mail.** On a small server the mail may be the smaller part:

- **Web applications** (Roundcube, PostfixAdmin, phpMyAdmin), about 230 MB, and **the database**, about 200 MB
  (MariaDB's own files of about 180 MB plus the data), are the same on every server.
- **Upgrade backups**: each upgrade of Flashlight or of a web application keeps a copy of what it changed for 90
  days, tens of MB each. The nightly database dumps are kept 28 days.
- **File overhead**: EFS stores every file in 4 KB blocks and adds metadata for each file and folder. Each
  message is a file, so a message of 1 KB takes over 4 KB. With ordinary mail (tens of KB per message) this adds
  about 5 to 10% to the mail; with many small messages (notifications, short replies) far more.
- **Infrequent Access minimum**: AWS counts every file in Infrequent Access as at least 128 KB. When mail nobody
  opened moves there (MailStorageLifecyclePolicy, 30 days by default), the storage grows by up to 128 KB per
  message in the statistics, at once: a mailbox of 5,000 small messages can count over 600 MB instead of 100 MB.
  The bill still gets smaller, as a GB there costs about a twelfth of a GB in Standard: 100 GB of old mail with
  messages of 33 KB on average count as about 410 GB, but cost about $12 a month instead of $34 (US West (Oregon)).
  The larger the messages, the more you save; only messages up to 8 KB cost more there than in Standard.

The first two stay the same as the mail grows, so their share shrinks: on a server with tens of GB of mail they
are a few percent.

Growth figures and charts build up: each appears once the server has that much history. **Download CSV** gives
the mailbox or domain table as a file, sizes in bytes. A problem with the nightly snapshot shows at the top of
the page and as a `WARN` line in `/mnt/mailserver/log/instance.log`.

### Customizing the server

Flashlight rebuilds its configuration files on every new instance, so a change made directly in them is lost
at the next replacement, whether or not you upgrade. Your own settings go to the files below, on the mail
storage. Flashlight creates each file once with an explanation and an example, and never changes it afterwards:
upgrades and replacements keep it as it is.

| Program | Your settings file |
|---|---|
| Postfix | `/mnt/mailserver/etc/postfix/main.local.cf` |
| Dovecot | `/mnt/mailserver/etc/dovecot/custom.conf` (global Sieve scripts of yours: from `sieve_before11`; the slots before it are Flashlight's) |
| Apache | `/mnt/mailserver/etc/httpd/custom.conf`, `custom-mail.conf`, `custom-admin.conf` |
| MariaDB | `/mnt/mailserver/etc/mariadb/custom.cnf` |
| fail2ban | `/mnt/mailserver/etc/fail2ban/custom.local` |
| Calendar | `/mnt/mailserver/etc/calendar/custom.ini` (letters about meetings from people outside, see [Calendars and contacts](CALENDAR.md#switching-letters-into-the-calendar-off)) |
| Mail storage statistics (admin site) | `/mnt/mailserver/etc/storage-stats/custom.ini` (thresholds of the amber marks) |
| Roundcube | `/mnt/mailserver/etc/roundcube/custom.inc.php` |
| PostfixAdmin | `/mnt/mailserver/etc/postfixadmin/custom.php` |
| phpMyAdmin | `/mnt/mailserver/etc/phpmyadmin/custom.php` |
| Rspamd (spam filter) | files in `/mnt/mailserver/etc/rspamd/override.d/` (see the README there) |
| Refusing Junk to addresses that forward outside | `/mnt/mailserver/etc/rspamd/forwarding.conf` (see [The spam filter](#the-spam-filter)) |
| Webmail's network access | `/mnt/mailserver/etc/nftables/webmail.nft` (see the example below) |

Your own lookup tables for Postfix (for `header_checks`, for example) go next to `main.local.cf`, into
`/mnt/mailserver/etc/postfix/`, and stay there. Use the types `regexp:` or `texthash:`, which are plain text files: the
databases of `lmdb:` may not be on a network file system. After changing one, run `sudo systemctl reload postfix`.

In Postfix, a setting of yours replaces Flashlight's as a whole. If you set `transport_maps`, for a mail relay for
example, keep Flashlight's part in it: `inline:{answers@calendar.invalid=flashlight-calendar:}`. It marks the answers
to invitations that users give in Outlook in their own calendar. Without it only that stops working; mail doesn't.

OpenDKIM has no settings file of its own. In Rspamd, a file of yours replaces the whole section of that name,
Flashlight's settings included, so start from a copy of Flashlight's in `/etc/rspamd/local.d/`.

**Example: Roundcube plugins and network access.** Roundcube runs apart from the admin site, as its own user
`webmail`, and can't reach the database of all mailboxes. Its `password` plugin with the `sql` driver would need
that database's password and so undo the separation; mailbox passwords are changed in PostfixAdmin instead.

Roundcube may connect only to IMAP (143), sending (587), ManageSieve (4190) and the calendar server (8008) on the
server itself, which is all it needs; everything else is refused, the internet included (a firewall rule for the
`webmail` user). A plugin of yours that calls a web service or a local service needs an exception. Add a line per
rule to `/mnt/mailserver/etc/nftables/webmail.nft`, with your ports and addresses:

```
# HTTPS to anywhere
meta skuid webmail tcp dport 443 accept
# several ports
meta skuid webmail tcp dport { 80, 443 } accept
# one port of one server only
meta skuid webmail ip daddr 203.0.113.10 tcp dport 8080 accept
# a service of yours on the server itself, port 9000
meta skuid webmail ip daddr 127.0.0.1 tcp dport 9000 accept
```

Then apply it:

```
sudo /usr/local/sbin/webmail-firewall
```

It checks the file first: on an error it shows the line and changes nothing. Every new instance loads the file
by itself (an error there is a `WARN` line in the event log, and the server runs without your exceptions).

**Example: keep Junk longer.** Trash and Junk are emptied of messages older than 30 days (counted from when a
message got there). To keep spam for 60 days, add to `/mnt/mailserver/etc/dovecot/custom.conf` and run
`sudo systemctl reload dovecot` (`autoexpunge = 0` turns the clean-up off for that folder):

```
namespace inbox {
  mailbox Junk {
    autoexpunge = 60d
  }
}
```

**Example: trash and spam folders in another language.** Flashlight knows the folder names that most mail
programs use in English: Trash, Deleted Messages and Deleted Items for the trash; Junk, Spam, Junk E-mail and
Junk Email for spam. Other names come from older programs, programs in another language (classic Outlook, for
example, makes «Удаленные» and «Нежелательная почта» in Russian, «Gelöschte Elemente» and «Junk-E-Mail» in
German), or mail moved over from another server with its folders. Such folders are not emptied after 30 days,
spam moved into them doesn't teach the spam filter, and, worse, spam deleted from Junk into such a trash folder
teaches it that the message isn't spam.

To see which folders your users have, count them over all mailboxes (about a minute for 2,500 mailboxes):

```
sudo doveadm mailbox list -A | sed 's/^[^ ]* //' | grep -v '^(null)$' | sort | uniq -c | sort -rn
```

Every trash or spam folder in the list with a name other than those above goes to
`/mnt/mailserver/etc/dovecot/custom.conf`; then run `sudo systemctl reload dovecot`. For the Russian and German
folders of the example:

```
namespace inbox {
  mailbox "Удаленные" {
    special_use = \Trash
    autoexpunge = 30d
  }
  mailbox "Нежелательная почта" {
    special_use = \Junk
    autoexpunge = 30d
  }
  mailbox "Gelöschte Elemente" {
    special_use = \Trash
    autoexpunge = 30d
  }
  mailbox "Junk-E-Mail" {
    special_use = \Junk
    autoexpunge = 30d
  }
}
plugin {
  # Two rules per spam folder, numbered from 21 on without gaps (1 to 20 are Flashlight's)

  # --- 21: moved into «Нежелательная почта»: spam ---
  imapsieve_mailbox21_name = Нежелательная почта
  imapsieve_mailbox21_causes = COPY APPEND
  imapsieve_mailbox21_before = file:/etc/dovecot/sieve/learn-spam.sieve

  # --- 22: moved out of «Нежелательная почта»: not spam ---
  imapsieve_mailbox22_name = *
  imapsieve_mailbox22_from = Нежелательная почта
  imapsieve_mailbox22_causes = COPY
  imapsieve_mailbox22_before = file:/etc/dovecot/sieve/learn-ham.sieve

  # --- 23: moved into «Junk-E-Mail»: spam ---
  imapsieve_mailbox23_name = Junk-E-Mail
  imapsieve_mailbox23_causes = COPY APPEND
  imapsieve_mailbox23_before = file:/etc/dovecot/sieve/learn-spam.sieve

  # --- 24: moved out of «Junk-E-Mail»: not spam ---
  imapsieve_mailbox24_name = *
  imapsieve_mailbox24_from = Junk-E-Mail
  imapsieve_mailbox24_causes = COPY
  imapsieve_mailbox24_before = file:/etc/dovecot/sieve/learn-ham.sieve

  # --- all your trash and spam folders: moving out of a spam folder into one of these doesn't teach "not spam" ---
  sieve_env_custom_no_ham = Удаленные|Нежелательная почта|Gelöschte Elemente|Junk-E-Mail
}
```

Each spam folder takes two rules (21 and 22 for the Russian one, 23 and 24 for the German one); a next one would
take 25 and 26. Dovecot stops at the first missing number, so leave no gaps. `sieve_env_custom_no_ham` lists all
your trash and spam folders, separated by `|`. On a new server, `custom.conf` already holds this example,
commented out.

**Example: your own mailbox password rules.** Set `$CONF['password_validation']` in
`/mnt/mailserver/etc/postfixadmin/custom.php`: it replaces Flashlight's rules as a whole. These are
Flashlight's rules as they are; copy them and change what you need:

```php
// Mailbox passwords: at least 12 characters, with a digit, an upper case and a lower case letter.
// One check with one message, so the form names all the requirements at once.
$CONF['password_validation'] = array(
    'flashlight' => function ($password) {
        return mb_strlen($password) >= 12 && preg_match('/[0-9]/', $password)
            && preg_match('/[A-Z]/', $password) && preg_match('/[a-z]/', $password) ? ''
            : 'Password needs at least 12 characters, with at least one digit, one upper case and one lower case letter. For a new mailbox, leave it empty to get a random one.';
    },
);
// A random password for a new mailbox: always 12 characters, digits and letters only. If your rules ask for
// more (a longer password, special characters), turn it off: 'NO'
$CONF['generate_password'] = 'YES';
```

The function returns an empty string for a good password, or the message the form shows. An empty array
(`array()`) turns all the checks off. The changes work at once; check them:

1. The file has no errors (an error stops PostfixAdmin as a whole):
   ```
   sudo php -l /mnt/mailserver/etc/postfixadmin/custom.php
   ```
2. A password passes or not: the command prints `OK` or the form's message. Try made-up passwords, not real
   ones (the command line is kept in the shell history):
   ```
   cd /var/www/admin/padmin && sudo -u apache php -r 'require "common.php"; echo implode("\n", validate_password($argv[1])) ?: "OK", "\n";' 'Abcdefghijk1'
   ```

**Your own install script.** For changes that aren't settings (extra packages, for example), upload your own
`user-script.sh` to the config bucket: every new server runs it once after a good install. It has 10 minutes, then it
is stopped and the server goes on without the rest of it; put longer work in a cron job. If it fails or is stopped,
the event log has a `USER` line. To run a new one now, [replace the server](#replacing-the-server-now). The template with
instructions is `s3bucket/system/user-script.sh` in the repository. The server isn't restarted after it: the services start
then, and so does what the script has enabled (`systemctl enable`). So mail stands still while it runs: keep it short. If
something takes effect only with a restart, a kernel parameter for example, make `reboot` the last command of the script: the
install goes on after it, and the script isn't run again.

### fail2ban

fail2ban bans an address after repeated failed logins from it. The ban covers only the service where the
logins failed: mail programs (IMAP), sending (ports 587 and 465), the web (webmail, calendars and contacts of
phones and programs, and the administration site) or SSH. Flashlight's limits:

- 5 failed logins within 10 minutes: banned for 1 hour;
- an address banned again before fail2ban forgets its previous ban (a day plus three times that ban's length)
  is banned twice as long, up to a week, and with fewer failures: after its third ban one failure is enough.
  SSH bans don't grow.

When sending mail, some mail programs try a wrong password twice, by two login methods, so one mistake
counts as two failures. A phone that keeps trying one wrong password for its calendar or contacts counts once in
10 minutes, not at every sync. Webmail and calendar sign-ins are counted for the person's own address, never for
the server's, so one user's wrong password never bans the others; and they count only for the web: a failed
webmail or calendar sign-in can get an address banned from the web (webmail, calendars, the administration site),
not from mail programs.

**Dovecot's own slow-down is off while fail2ban is on.** Without fail2ban, Dovecot makes every login from an
address wait a few seconds after a failed one (up to 15), and that hits everybody behind the same address, an
office in fail2ban's exceptions too. fail2ban does that job here, so Flashlight turns Dovecot's slow-down off; a
failed login is still answered after 2 seconds. With `Fail2ban=DISABLED` the slow-down stays on: it is then the
only brake on password guessing.

**Right after the install, add the addresses that must never be banned:**

- **your office**, or any place where several people share one internet address: one mail program with an
  old password (often a phone, which retries on its own) bans everybody there, for longer each time;
- **your own static address** as the administrator, so a mistyped password never locks you out of SSH or
  the administration site.

Your fail2ban settings go into `/mnt/mailserver/etc/fail2ban/custom.local`. It is on the mail storage, so
upgrades and server replacements keep it, and its values win over Flashlight's. Addresses and networks are
separated by spaces:

```
[DEFAULT]
ignoreip = 198.51.100.7 203.0.113.0/28
```

The file also has several examples of settings that may be useful to you, commented out with `#`:
milder limits, shorter or no repeat bans, limits for one service, and rules against slow password guessing
(a few tries per hour from each address, which the 10-minute limit never catches). To use one, remove the
`#` in front of its lines.

Check the file and restart fail2ban after each change. With an error in the file fail2ban doesn't start and
nothing is banned.

```
sudo fail2ban-client -t
sudo systemctl restart fail2ban
```

Who is banned, and unbanning:

```
sudo fail2ban-client status dovecot          # jails: dovecot, postfix-sasl, roundcube-auth, dav-auth, apache-auth, sshd
sudo fail2ban-client unban 203.0.113.5     # one address (several: separated by spaces)
sudo fail2ban-client unban --all           # every banned address
```

### The spam filter

- **Users teach it.** Moving a message into Junk teaches the filter that it is spam; moving it out of Junk teaches it
  that it isn't, except into Trash. Outlook's own Junk Email and Deleted Items folders count the same. In webmail, the
  **Junk** and **Not junk** buttons above a message do the same. This works from any mail program.
- **Why did a message get its verdict?** The **History** tab of the Rspamd web interface
  (`https://admin.<main domain>/rspamd/`) shows each message with the checks that fired and their points.
  A message with 6 points or more goes to Junk; from 15 points it is refused.
- **Partner whitelist.** Mail of a partner domain that keeps landing in Junk: add the domain, one per line,
  on the **Configuration** tab of the web interface, list **whitelist-domains.map**. The mail must really come
  from that domain (its SPF or DKIM must pass), so a forged sender doesn't get through. Mail with a virus or a
  blocked attachment is still refused.
- **Junk and addresses that forward outside** (off by default). An alias in PostfixAdmin can forward mail to an
  outside mailbox, Gmail for example; `abuse@` and `postmaster@` of every domain forward to AdminEmail. Mail from
  15 points is refused and never forwarded, and users' own redirect filters never get Junk, but mail that goes to
  Junk (6 to 15 points) is forwarded by such an alias as it is, and the outside service counts it against your
  server. To refuse it instead (the sender gets "Looks like spam, and this address forwards mail elsewhere, so it
  is not accepted"), add this line to `/mnt/mailserver/etc/crontab`, outside the Flashlight block:

  ```
  */15 * * * * root /mnt/mailserver/automation/forwarding-list
  ```

  Every 15 minutes it lists the addresses whose aliases forward outside (also "forward and keep a copy", and
  through alias domains; catch-all aliases `@domain` are not covered), and Rspamd refuses mail to them that would
  go to Junk, also when you change the Junk threshold. Addresses that should keep forwarding everything go into
  `/mnt/mailserver/etc/rspamd/forwarding.conf`, one `exclude = PATTERN` line each, for example `exclude = abuse@*`
  (spam complaints often look like spam themselves) or `exclude = *@example.com`. Good to know: SMTP refuses a
  message as a whole, so a message to such an address and to an ordinary mailbox is refused for both; and a new
  forwarding alias is on the list within 15 minutes. To turn it off, remove the line and run
  `sudo /mnt/mailserver/automation/forwarding-list --clear` (a new instance also empties the list when the line
  is gone).

### Limits on outgoing mail

With the spam filter on, Flashlight limits what each user may send, so a stolen password can't be used to send
spam in bulk before you notice:

| Limit | Default | Over the limit |
|---|---|---|
| Messages per user to the outside, hourly | 30 in a row, then 30 an hour | The message is refused for now ("try again later") |
| Messages per user to the outside, daily | 300 in a row, then 300 a day | The same |
| Messages per user to colleagues, hourly | 200 in a row, then 200 an hour | The same |
| Messages per user to colleagues, daily | 1000 in a row, then 1000 a day | The same |
| Recipients of one message | 20 | The extra recipients are refused |

Each limit is an allowance that refills at a steady pace: a user who hasn't sent anything for a while can send
30 messages in a row, and after that one more every two minutes (30 an hour). So the most a mailbox can send to the
outside is about 60 messages in its first hour and 600 in its first day, then 30 an hour and 300 a day.

**Mail to colleagues is counted apart,** with larger limits: a message whose recipients are all in the sender's own
mail domain. It doesn't use up the allowance for the outside, nor the other way round. A message with even one
recipient elsewhere counts as mail to the outside, also when that is another domain of the same server. The webmail
sends the invitations to a meeting as a letter to each participant, so a meeting with 40 colleagues is 40 messages to
colleagues.

A user also can send only as their own address or as an alias that delivers to their mailbox.

When a user runs into these limits, or 5 of their messages in 6 hours are refused as spam, for a virus or for
a blocked attachment, you get an e-mail at the AdminEmail address, at most every 6 hours per user, and an
`ALERT` line appears in `/mnt/mailserver/log/instance.log`. One or two refused messages are usually the
user's own mistake and don't count. If the user didn't send that much mail, change their password in
PostfixAdmin right away. The e-mail comes from `postmaster@<main domain>`; while your domain is new, your mail
service may put it in spam, so mark it as not spam or add the sender to your contacts.

**Changing the number of messages.** Your own Rspamd settings go to `/mnt/mailserver/etc/rspamd/override.d/`.
A file there replaces the whole section of the same name, so start from a copy of Flashlight's:

```
sudo cp /etc/rspamd/local.d/ratelimit.conf /mnt/mailserver/etc/rspamd/override.d/ratelimit.conf
sudo nano /mnt/mailserver/etc/rspamd/override.d/ratelimit.conf
```

The file has four limits: `user_hour` and `user_day` for mail to the outside, `inside_hour` and `inside_day` for mail
to colleagues. Change the numbers in both places of a line: `burst` is how many messages can go at once, `rate` how
fast the allowance comes back. For 60 an hour and 600 a day to the outside, and 500 an hour and 2000 a day to
colleagues:

```
rates {
  # to people outside the user's mail domain
  user_hour {
    selector = "user_outside";
    bucket = { burst = 60; rate = "60 / 1h"; skip_recipients = true; }
  }
  user_day {
    selector = "user_outside";
    bucket = { burst = 600; rate = "600 / 1d"; skip_recipients = true; }
  }
  # to colleagues only (the user's own mail domain)
  inside_hour {
    selector = "user_inside";
    bucket = { burst = 500; rate = "500 / 1h"; skip_recipients = true; }
  }
  inside_day {
    selector = "user_inside";
    bucket = { burst = 2000; rate = "2000 / 1d"; skip_recipients = true; }
  }
}
```

Keep all four: the file replaces Flashlight's, so a limit you leave out is no limit at all. A file of your own from
before Flashlight 1.5, with `selector = "user.lower"`, keeps working: it counts all mail together. For the separate
limits, start again from a copy.

Then check and apply it:

```
sudo rspamadm configtest && sudo systemctl reload rspamd
```

**Changing the number of recipients.** Your own Postfix settings go to
`/mnt/mailserver/etc/postfix/main.local.cf`. Add the line

```
flashlight_submission_recipient_limit = 50
```

and apply it now (the file itself is applied on every new instance):

```
sudo postconf -e flashlight_submission_recipient_limit=50 && sudo systemctl reload postfix
```

Both files survive server replacements and Flashlight upgrades. If you raise the limits a lot, check
that your users really need it: these limits are what stops a stolen mailbox from getting your server's
address onto blocklists.

### Files to keep

To keep a file outside the server, or to pass it on elsewhere, copy it to `upload/` in the config bucket (stage 1's
output `S3Bucket`): the server has full access to that folder just for this, and you take the file from there in
the S3 console. It works the other way too: a file you put there, the server can fetch.

```
sudo aws s3 cp /mnt/mailserver/backup/some-file s3://<config bucket>/upload/     # from the server to the bucket
sudo aws s3 cp s3://<config bucket>/upload/some-file /root/                       # from the bucket to the server
```

`/root/` is on the server's own disk, lost when the server is replaced; a file that must stay goes to the mail
storage, for example `/mnt/mailserver/root/`.

### Restoring from a backup

| Lost | Where it still is |
|---|---|
| A mailbox deleted in the last 30 days | The trash folder on the server: [Mailboxes](#mailboxes) |
| Messages or folders of a mailbox | A copy of the mail storage (AWS Backup) |
| Mailboxes and aliases, contacts and webmail settings, calendars: deleted or changed by mistake | The nightly dumps of the databases in `/mnt/mailserver/backup/`, of the last 28 days |
| The whole mail storage | A copy of it (AWS Backup), and a new server |

Copies of the mail storage exist only with MailStorageBackupPolicy = ENABLED: one a day, kept for 35 days. You can also make
one by hand, before a risky change for example (AWS Backup console, **Create on-demand backup**, resource type EFS).

The daily copies are in the vault `aws/efs/automatic-backup-vault`, whose access policy forbids restores, so allow them once:
AWS Backup console, **Backup vaults**, this vault, **Access policy**, **Edit**, remove the line `backup:StartRestoreJob`, **Save
policy**. The other lines protect the copies from being deleted: leave them.

The commands below are run on the server as root (`sudo -i`).

#### Messages of a mailbox

1. In the AWS Backup console open **Protected resources**, the file system of the server, choose the copy and **Restore**:
   **Item-level restore**, item path `/mail/example.com/user@example.com`, **Restore to directory in source file system**. The
   job takes some minutes. It changes nothing that is there: the files come into a new folder
   `/mnt/mailserver/aws-backup-restore_<date>`.
2. Put them into a folder `Restored` of the mailbox, with all folders the mailbox had on that day, and show these folders in
   the mail programs:

   ```
   u=user@example.com
   cd /mnt/mailserver; r=$(ls -d aws-backup-restore_* | tail -1); echo $r
   doveadm import -u $u maildir:/mnt/mailserver/$r/mail/${u#*@}/$u Restored all
   doveadm mailbox list -u $u 'Restored*' | xargs -d '\n' doveadm mailbox subscribe -u $u
   ```

   The user moves what is missing back to its place and deletes the rest. For a mailbox that is gone altogether, create it
   in PostfixAdmin first and write `""` instead of `Restored`: everything goes to its old place.
3. Delete the restored files: `rm -rf /mnt/mailserver/$r`

#### A database

| Database | What is in it |
|---|---|
| `postfix` | Domains, mailboxes with their passwords, aliases, admins (PostfixAdmin) |
| `roundcube` | Contacts, identities and settings of the webmail |
| `caldav` | Calendars and events |
| `phpmyadmin`, `flashlight` | phpMyAdmin's settings, the mail storage statistics |

To look something up or copy a few things over, load the dump next to the present database, and drop it afterwards:

```
cd /mnt/mailserver/backup; ls *.sql.gz
db=roundcube night=2027-02-28
mariadb -e "CREATE DATABASE old_$db"; gunzip -c $db.$night.sql.gz | mariadb old_$db
mariadb -e "DROP DATABASE old_$db"          # when you have what you need
```

To go back to that night with the whole database (everything changed in it since is lost), without mail for the moment:

```
umask 077; cd /mnt/mailserver/backup
db=roundcube night=2027-02-28
systemctl stop crond postfix dovecot httpd php-fpm
mariadb-dump --single-transaction $db | gzip > before-$db.sql.gz      # the present state, to be safe
gunzip -c $db.$night.sql.gz | mariadb $db
```

After `postfix`, before you go on: mailboxes made since that night aren't in it any more, and 10 minutes after the start of
`crond` their mail would go to the trash. This lists them; create each one again
(`/mnt/mailserver/www/admin/padmin/scripts/postfixadmin-cli mailbox add`, or start only `httpd` and `php-fpm` and use
PostfixAdmin):

```
comm -13 <(mariadb -N postfix -e 'SELECT username FROM mailbox' | sort) \
  <(cd /mnt/mailserver/mail; ls -d *.*/*@* | sed 's|.*/||' | sort)
```

Then start the services again: `systemctl start php-fpm httpd dovecot postfix crond`

After `caldav`, calendar programs and phones may go on showing what was made since: set up the account there again.

#### The whole mail storage

For the case that the file system is gone or its content is destroyed. You need a copy of it in AWS Backup (copies outlive the
file system) and the stage 1 stack, which keeps the public address, the DNS records and the config bucket. The new server
must have the release the data had: use the templates of that release.

1. Delete the stage 2 stack, if it is still there, and create it again with the same parameters
   ([Stage 2](#stage-2-the-server)). It makes a new, empty file system.
2. As soon as the server is ready, log in and stop Postfix: `systemctl stop postfix`. The server doesn't know your mailboxes
   yet and would refuse mail for them for good. Without an answer other servers keep it and try again for some days.
3. Restore the copy into the new file system. The AWS Backup console offers only the old one, so use AWS CloudShell (the
   terminal icon in the bar of the AWS console) in the region of the server. The first two commands make a role that may
   restore. The ARN of the copy is in the vault, the ID of the new file system in the EFS console:

   ```
   aws iam create-role --role-name mail-storage-restore --query Role.Arn --assume-role-policy-document \
     '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"backup.amazonaws.com"},"Action":"sts:AssumeRole"}]}'
   aws iam attach-role-policy --role-name mail-storage-restore \
     --policy-arn arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForRestores
   aws backup start-restore-job --recovery-point-arn <ARN of the copy> --iam-role-arn <ARN of the role> \
     --metadata '{"file-system-id":"<ID of the new file system>","Encrypted":"true","newFileSystem":"false"}'
   ```

   The job is under **Jobs**, **Restore jobs**, in the AWS Backup console. Half a gigabyte took two minutes in a test.
4. On the server, when the job is completed: do both lines name the same release?

   ```
   cd /mnt/mailserver; r=$(ls -d aws-backup-restore_* | tail -1); grep flashlight= versions $r/versions
   ```

   If so, put the data in place. The databases come from the last nightly dump in the copy, as the files of a running
   database aren't a reliable copy. The last command replaces the server once more, so that it is set up for these data:

   ```
   . /usr/local/etc/flashlight-services; systemctl stop double-inst-prot $services_efs
   mkdir before-restore
   for d in mail etc rspamd valkey; do
     [ -d $r/$d ] || continue
     [ ! -d $d ] || mv $d before-restore/
     mv $r/$d .
   done
   mv $r/backup/*.sql.gz backup/
   systemctl start mariadb; cd backup; night=$(ls postfix.*.sql.gz | tail -1 | cut -d. -f2); echo $night
   for db in postfix roundcube phpmyadmin flashlight caldav; do gunzip -c $db.$night.sql.gz | mariadb $db; done
   /mnt/mailserver/automation/replace-instance "restored from a copy"
   ```
5. After 6 to 10 minutes the server is ready with your domains, mailboxes and their passwords, aliases, mail, filters,
   contacts, calendars, DKIM keys and your own settings files. PostfixAdmin's admins have their old passwords again (the one
   from the first install is in `root/credentials` of the restored folder); the other passwords in `/root/credentials` are
   those of the new server.
6. Check the mail, then delete what is left over, and the role in the IAM console:
   `cd /mnt/mailserver && rm -rf before-restore aws-backup-restore_* aws-backup-lost+found_*`

What doesn't come back: mail that arrived after the copy was made, changes in the databases after its last nightly dump
(22:55 in the server's time zone), and databases of your own, which aren't in the dumps. The mail queue is left out on
purpose: its messages have been delivered since.

### Your own SPF, DKIM and DMARC records

Flashlight writes `v=spf1 ip4:<server address> -all`, a DKIM key and a DMARC record with `p=reject` for every
mail domain. If your company also sends mail through another service, or you want DMARC reports, edit the
records in Route 53:

- **SPF** lists the servers that may send mail from the domain; Flashlight's record allows only this server.
  If something else also sends mail from your domain (a newsletter service such as Mailchimp or SendGrid, a
  CRM or help desk, your website or online shop, Google Workspace or Microsoft 365 while you move from it),
  add it to the same record as its instructions say, for example
  `v=spf1 ip4:203.0.113.10 include:_spf.example.net -all`. Without that, its mail fails SPF and, with
  Flashlight's DMARC `p=reject`, is refused or goes to spam.
  - Edit Flashlight's record, don't create a second one: a domain with two SPF records fails every SPF check, this
    server's mail included. If there are two, the next new server (a replacement, a rebuild or a stack update; a reboot
    isn't enough) keeps the one with its address and deletes the other, with a WARN line in
    `/mnt/mailserver/log/instance.log` that shows it: add what it allowed to the remaining record. In Route 53 the SPF
    record is one of the values of the domain's TXT record; leave the other values (site verifications and the like) as
    they are.
  - Keep `ip4:<server address>` exactly so. The server checks the record on every new instance: it leaves a record
    that has it and replaces any other with its own, dropping your additions (`mx` or `a` in its place don't
    count).
  - SPF allows at most 10 `include:` and similar lookups in one record.
- **DKIM** signs every message the server sends, so the receiving server can check that it really comes from
  your domain and wasn't changed on the way. The server keeps the private key (RSA 2048, one per domain, on the
  mail storage, so it survives server replacements) and publishes the public one at `mail._domainkey.<domain>`.
  This record is always Flashlight's: the server writes it again at every new instance, so don't edit it.
  A service you use to send mail from your domain (newsletters, a CRM) signs with its own key under another
  name (such as `k1._domainkey` or `google._domainkey`): add its record as its instructions say, next to
  Flashlight's DKIM record, which it doesn't affect. A message passes DMARC if SPF or DKIM passes for your
  domain, so such a service works even without being in SPF.
- **DMARC** protects your domain from forged mail: it tells other servers what to do with a message that uses
  your domain as the sender but fails SPF and DKIM, which is usually someone else sending in your name (spam,
  phishing). Flashlight's record says reject it (`p=reject`). Change it as you need, for example add
  `rua=mailto:dmarc@example.com` to get reports, or use `p=quarantine` while you move: the server never changes
  an existing `_dmarc` record. It creates one only for a domain that has none, at every new instance, so a
  deleted record comes back (to turn DMARC off, set `p=none` instead), and a record left by a previous mail
  service stays as it was; check it after the install.
- **BIMI (brand logo)** shows your company's logo next to your messages in the inbox of mail services that
  support it (Gmail, Apple Mail, Yahoo and others; Outlook doesn't). Checkers such as MXToolbox report its absence
  as "Brand Logo not appearing in inboxes", a supplemental note, not an error. The server's side is done: every
  message is signed with your domain's DKIM key and passes SPF, and DMARC is enforced (`p=reject; sp=reject`),
  which BIMI requires; a logo is shown only on mail that passes DMARC. The rest is yours, as it depends on your
  brand:
  1. The logo as an SVG file in the SVG Tiny PS profile (square, no scripts or external links), on a web
     address with HTTPS.
  2. For Gmail and Apple Mail, a certificate for the logo from a certification authority that issues them
     (DigiCert or Sectigo, for example), paid yearly: a VMC (Verified Mark Certificate) for a registered
     trademark, or a CMC (Common Mark Certificate) for a logo your company has used publicly for at least a
     year. Its `.pem` file also goes on an HTTPS address. Without one, Gmail and Apple Mail show no logo; some
     other services show it to senders with enough mail and a good reputation.
  3. A TXT record in Route 53: name `default._bimi.<domain>`, value
     `v=BIMI1; l=https://example.com/logo.svg; a=https://example.com/logo.pem` (leave `a=` empty without a
     certificate).

  Keep DMARC at `p=quarantine` or `p=reject` (and without `pct=` below 100): with `p=none` the logo is not shown.
  Flashlight never creates or changes the BIMI record.

### Old server images

Stage 1 copies the Flashlight server image into your region when it is created, and again when it is updated
to a release with a newer image (EC2 console, AMIs: `Flashlight AlmaLinux …`). If the region already has a copy
of that image, stage 1 uses it instead of copying again. The server starts its instances from the image in the
`ImageId` output of its stage 1. That output is set when stage 1 is created or updated and doesn't change on its
own. Old copies stay: Flashlight never deletes them, and each costs a few cents a month.

#### One server

After an upgrade the server uses the new copy, and the old one is no longer needed. Check that the `ImageId`
output of stage 1 shows the new copy's ID, then delete the old one: EC2 console, AMIs, the old copy,
**Deregister AMI**, and tick **Delete associated snapshots** (without it the copy's disk snapshot stays and is
still billed).

Don't delete the copy in `ImageId`. The server keeps running without it, but it can't start a new instance at
its next replacement (a Spot interruption, the weekly price check, the scheduled rebuild). It then stays without
mail until stage 1 is updated again.

#### Several servers in one region

Servers in one region share the image copy: the stage 1 that comes later finds the copy already there and
uses it. Each server is upgraded on its own, so after an upgrade of one server the others still use the old copy
until they are upgraded too. Delete an old copy only when no stage 1 stack in the region has its ID in
`ImageId`. The steps are the same as for one server.

For the billing, a copy counts for the server whose stage 1 copied it, even while other servers use it. It stays
after that stack is deleted.

Two more things to keep in mind:

- Each server needs its own main domain: two stage 1 stacks on the same hosted zone overwrite each other's
  records.
- AWS limits each region to 5 VPCs and 5 Elastic IPs by default, so about 5 servers per region; for more, ask
  for a higher quota (Service Quotas console).

### Deleting the server

1. **Delete the stage 2 stack.** Turn off its termination protection first (**Stack actions**, **Edit termination
   protection**, **Deactivated**), and the same for stage 1 before step 3. The server and its network are deleted;
   the mail storage stays (below).
2. **Empty the config bucket** of stage 1: S3 console, the bucket from stage 1's output `S3Bucket`, **Empty**.
   CloudFormation can't delete a bucket that has files in it, so without this the deletion of stage 1 fails.
   Empty it only after step 1: a server that is being installed writes there (the log of a failed install, an empty
   marker file in `upload/`). (If the first creation of stage 1 fails, its rollback empties and deletes the bucket by
   itself.)
3. **Delete the stage 1 stack.** It removes Flashlight's DNS records, resets the reverse DNS and releases the
   Elastic IP address. (Stage 1 can't be deleted while stage 2 exists: stage 2 uses its outputs.)
   If AWS Support once lifted the email sending limit or set the reverse DNS for this address, AWS may keep the
   address locked to your account: the deletion then fails on `IPAddressMS` with "locked to your account". Open a
   case in the AWS Support Center (Account and billing, free) asking to unlock the address so you can release it.
   Meanwhile you can delete the stack without it: delete again and tick `IPAddressMS` under the resources to keep;
   after the unlock, release the address in the EC2 console (**Elastic IPs**). Until then it is billed like any
   unused Elastic IP.

**The mail storage is not deleted with the stack.** The EFS file system with all mail and databases stays in
your account, so a stack deleted by mistake doesn't take the mail with it. It has no deletion protection
switch to turn off: the stack simply leaves it behind. It keeps costing its storage price until you delete it
yourself: EFS console, the file system named `<stage 2 stack name>-Flashlight`, **Delete**. Do that only when
you are sure you no longer need the data, or have copied them; there is no way back. With
MailStorageBackupPolicy, its daily AWS Backup copies stay after that until they expire (35 days). If the very
first creation of the stack fails, its empty file system is cleaned up automatically.

## Troubleshooting

| Where | What is there |
|---|---|
| `/mnt/mailserver/log/instance.log` | The server's events, one line each: `BOOT`, `READY`, `REPLACE`, `SHUTDOWN`, `ALERT`, `WARN`, `FAILED` and others. Kept across replacements |
| `/mnt/mailserver/log/install/` | The install log of every server, kept 90 days (root only) |
| `install-logs/` in the config bucket | The install log of a failed install, also when the stack rolled back and the storage is gone |
| `/var/log/flashlight-install.log` | The install log of the running server |
| `/var/log/maillog` | Postfix and Dovecot |
| `/var/log/rspamd/rspamd.log` | The spam filter |
| EC2 console: the instance, **Actions**, **Monitor and troubleshoot**, **Get system log** | The steps of the install and, if it failed, the reason, without SSH |
| The stage 1 Outputs | Links to the logs of its Lambda functions (DNS records, file copy) |

**The stack failed.** Open the install log from `install-logs/`; the last commands before the end show where
it stopped. The `FAILED` line in `instance.log` also names the command.

**Mail doesn't go out.** Check that AWS lifted the port 25 block for the account. Then
`sudo tail -50 /var/log/maillog` shows what the receiving servers answered.

**The server runs, but mail doesn't work.** After a failed stack update, see
[If the previous server didn't stop](UPGRADING.md#if-the-previous-server-didnt-stop) first. Otherwise log in to the
server and look at its last lines in the event log (without those of other servers):

```
sudo awk -v id="$(sudo /usr/local/sbin/imds instance-id)" '$3 == id' /mnt/mailserver/log/instance.log | tail
```

- The command hangs: the mail storage (EFS) doesn't answer. Wait, and look at Amazon EFS in the AWS Health Dashboard.
  When it answers again and mail still doesn't work, go on below.
- The last `STOP` line has no `RESUME` after it: the services are stopped on purpose, as another server has the data or
  a new one is on its way. **Don't start them:** two servers on the same data would destroy them. If a `FAILED` or
  `WARN` line follows, it says what to do. More: [Only one instance](ARCHITECTURE.md#only-one-instance).

In all other cases:

```
sudo grep "InnoDB: IO Error" /var/log/mariadb/mariadb.log | tail -3
systemctl is-active mariadb postfix dovecot httpd php-fpm
df -h /
```

- The first command shows lines of the last minutes: the server had no connection to its mail storage for a long time,
  and MariaDB hangs since then, although it is shown as `active`; its log can fill the disk. The server restarts itself
  as soon as the storage answers again ([After a long break](ARCHITECTURE.md#after-a-long-break)). If it didn't, run
  `sudo systemctl restart mariadb`: after about a minute MariaDB runs again, with all of its data.
- A service isn't `active`: `sudo systemctl status <service>` says why, `sudo systemctl restart <service>` starts it.
- Nothing helps: [replace the server](#replacing-the-server-now).

**The kernel's log says `NFS: ... lost N locks`.** While mail works, there is nothing to do: the connection to the mail
storage broke for a moment, and usually no lock was lost. Why the kernel says so:
[What "NFS: lost N locks" means](ARCHITECTURE.md#what-nfs-lost-n-locks-means).

**The server was replaced unexpectedly.** `instance.log` says why: a Spot interruption, the weekly Spot price
check, the scheduled rebuild, or a failed health check.
