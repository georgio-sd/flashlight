#!/usr/bin/python3
# Copyright 2020-2026 Samson (https://github.com/georgio-sd)
# SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
"""The agent of the telemetry: a short report about this server to the author of Flashlight, once a day and after
each install.

usage: agent.py --id ID --version RELEASE --domains NUMBER --storage FILE_SYSTEM_ID --region REGION
                --lifecycle Spot|On-Demand --timezone ZONE --certificate production|staging
(cron, every day; runs as root. base.sh writes the line, with the values of the stack and a time worked out from the ID.
install-finish runs the same command once an install is READY)

"report" in main() is all that is sent: numbers and settings, no mail, domain names, mailbox addresses, names or passwords.
What the author does with it: https://github.com/georgio-sd/flashlight/blob/main/docs/ARCHITECTURE.md#telemetry
Run by hand, with the arguments of its line in the crontab, it sends the report too, and prints it.

It never disturbs the server. A source that fails (the database, AWS...) leaves its field null, and the rest is still sent.
A report that can't be sent is no event and no alert: after three attempts the agent gives up, and the next report is the
daily one.
"""
import argparse
import http.client
import json
import os
import queue
import random
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request

# Released servers keep this address for good
COLLECTOR = 'https://analytics.flashlightmail.com/v1/report'
REQUEST_SECONDS = 30     # a request without an answer after this long has failed
COMMAND_SECONDS = 60     # a command that a value comes from stops after this long
# Before the second and the third attempt, in seconds: from, to. Picked at random, so that servers refused together don't
# come back together
PAUSES = ((30, 90), (5 * 60, 15 * 60))


def run(*command):
    """what a command answers"""
    answer = subprocess.run(command, stdout=subprocess.PIPE, text=True, check=True, timeout=COMMAND_SECONDS).stdout.strip()
    if not answer:
        raise ValueError(f'{command[0]}: an empty answer')
    return answer


def query(database, sql):
    """the whole number that a query finds"""
    return int(run('mariadb', '-N', '-B', database, '-e', sql))


def active_mailboxes():
    """as on the Mail storage statistics page: a domain that is switched off switches off all its mailboxes"""
    return query('postfix', 'SELECT COUNT(*) FROM mailbox JOIN domain USING (domain) '
                 'WHERE mailbox.active = 1 AND domain.active = 1')


def storage_in_statistics():
    """the size of the EFS as AWS bills it, as storage-stats wrote it down in the newest night"""
    return query('flashlight', 'SELECT efs_bytes FROM storage_day ORDER BY snapshot DESC LIMIT 1')


def storage_in_aws(file_system, region):
    """the same, as AWS says it now"""
    return int(run('aws', 'efs', 'describe-file-systems', '--file-system-id', file_system, '--region', region,
                   '--query', 'FileSystems[0].SizeInBytes.Value', '--output', 'text'))


def instance_type():
    return run('imds', 'instance-type')


def known(source, *args):
    """what a source says, or None if it fails, whatever the reason"""
    try:
        return source(*args)
    except Exception as e:
        print(f'agent: {source.__name__}: {e}', file=sys.stderr)
        return None


def ask(body):
    """the status that the collector answers to a report, or None without an answer"""
    request = urllib.request.Request(COLLECTOR, data=body, headers={'Content-Type': 'application/json'})
    try:
        with urllib.request.urlopen(request, timeout=REQUEST_SECONDS) as answer:
            return answer.status
    except urllib.error.HTTPError as error:
        error.close()
        return error.code
    except (OSError, http.client.HTTPException) as e:
        print(f'agent: {e}', file=sys.stderr)
        return None


def send(body):
    """one attempt: the same, but after REQUEST_SECONDS in any case. (urlopen's own limit counts anew for each address it
    tries and for each part of the answer)"""
    statuses = queue.SimpleQueue()
    threading.Thread(target=lambda: statuses.put(ask(body)), daemon=True).start()
    try:
        status = statuses.get(timeout=REQUEST_SECONDS)
    except queue.Empty:
        status = None
    print(f'agent: {"no answer" if status is None else f"answer {status}"}')
    return status


def main():
    parser = argparse.ArgumentParser()
    for name in ('id', 'version', 'storage', 'region', 'lifecycle', 'timezone', 'certificate'):
        parser.add_argument('--' + name, required=True)
    parser.add_argument('--domains', type=int, required=True)
    stack = parser.parse_args()
    # (imds is in /usr/local/sbin, which is not in cron's PATH)
    os.environ['PATH'] = '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'

    storage_bytes = known(storage_in_statistics)
    if storage_bytes is None:
        storage_bytes = known(storage_in_aws, stack.storage, stack.region)
    report = {
        'id': stack.id,
        'version': stack.version,
        'domains': stack.domains,
        'mailboxes': known(active_mailboxes),
        'storage_bytes': storage_bytes,
        'instance_type': known(instance_type),
        'lifecycle': stack.lifecycle.lower(),
        'region': stack.region,
        'timezone': stack.timezone,
        'certificate': stack.certificate,
    }
    print(json.dumps(report, indent=2))

    # Again only if the collector couldn't take it now (429, 5xx) or didn't answer: a report that it refuses stays refused
    body = json.dumps(report).encode()
    status = send(body)
    for shortest, longest in PAUSES:
        if status is not None and status != 429 and status < 500:
            break
        time.sleep(random.uniform(shortest, longest))
        status = send(body)


if __name__ == '__main__':
    main()
