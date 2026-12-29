#!/bin/bash -xe
# Copyright 2020-2026 Samson (https://github.com/georgio-sd)
# SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
#
# Flashlight user script (optional): your own additions to the server, e.g. extra packages or settings.
#
# How it is used:
# - Write your commands below and upload this file as "user-script.sh" to the root of the config bucket
#   (the S3Bucket output of the stage 1 stack): aws s3 cp user-script.sh s3://<config bucket>/
#   It is not in the stage 1 Files list on purpose, so a stage 1 update never overwrites your script.
# - Every new instance runs it once, as root, right after base.sh: after each install, spot replacement, scheduled
#   rebuild and stack update. Write it so it can run again safely. Not after an install that failed.
# - The mail services start when it has ended, and so does what it has enabled (systemctl enable). The server isn't
#   restarted after it: a kernel parameter, for example, has to be set for the running system too (sysctl -w).
#   If you need a restart, the script can do it itself (reboot, as its last command): it isn't run again after that.
# - It has 10 minutes: then it is stopped, wherever it is, and the server goes on without the rest. Work that takes
#   longer belongs in a cron job (/mnt/mailserver/etc/crontab), which runs once the server is in service.
# - The stack's variables are available ($MAIL_DOMAIN, $ADMIN_DOMAIN, $DOMAIN_NAMES, $ADMIN_EMAIL,
#   $BUCKET_CONFIG, $TIMEZONE ...); /mnt/mailserver (EFS) is mounted.
# - Its output goes to the install log: /mnt/mailserver/log/install/<date>-<instance id>.log
# - With -e above, the script stops at the first failing command; the server install itself is not affected.
# - In the config bucket the server can read everything; it has full access to upload/ (your folder) and writes
#   its own install-logs/;
#   anything else in AWS needs a policy of your own on the instance role.
#
# Your commands:

