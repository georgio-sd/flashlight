#!/usr/bin/env python3
# Copyright 2020-2026 Samson (https://github.com/georgio-sd)
# SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
"""
Writes the server's mail DNS records to Route 53 (run by base.sh at every install, and by hand if that failed).

usage: dnsupd.py DOMAINS ZONE_IDS EIP MAIL_HOST
  DOMAINS   comma-separated mail domains; ZONE_IDS their Route 53 zones in the same order
  MAIL_HOST the mail server's host name, in the zone of the first domain

The records:
  mail._domainkey.<domain>  DKIM public key of /mnt/mailserver/etc/postfix/dkim/<domain>/mail.private,
                            always brought to this value
  <domain>                  SPF "v=spf1 ip4:<EIP> -all". An SPF record that already allows our address
                            (ip4:<EIP>) is the admin's own, e.g. with an include: of another mail service, and
                            stays as it is; any other one is replaced. Other TXT strings of the domain (site
                            verifications and the like) are always kept. A name may have only one SPF record
                            (with two, every SPF check fails, ours included): next to the one that allows our
                            address, any other SPF record is deleted, with a WARN line in instance.log
  _dmarc.<domain>           "v=DMARC1; p=reject; sp=reject; adkim=r; aspf=r", only if the domain has no DMARC
                            record yet (the admin may have changed the policy or added a report address)
  <MAIL_HOST>               SPF of the host name itself (checked for bounces, which have an empty sender),
                            by the same rule as the domain's

A domain whose records can't be read or written (its zone is gone, say) doesn't keep the others from theirs. The exit
code is 1 then, and the last line names the domains that weren't done.
"""
import base64
import subprocess
import sys

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError

TTL = 3600
# The server doesn't take mail while it waits for this: seconds for an answer, not boto3's minute, and three tries
route53 = boto3.client('route53', config=Config(connect_timeout=5, read_timeout=10,
                                                retries={'mode': 'standard', 'total_max_attempts': 3}))


def txt(*strings):
    """Route 53 TXT value: each string quoted, at most 255 characters per string"""
    return ' '.join('"%s"' % s for s in strings)


def dkim_value(domain):
    # public key straight from the private key (base64 of the DER SubjectPublicKeyInfo)
    der = subprocess.run(['openssl', 'pkey', '-in', '/mnt/mailserver/etc/postfix/dkim/%s/mail.private' % domain,
                          '-pubout', '-outform', 'DER'], check=True, capture_output=True).stdout
    record = 'v=DKIM1; k=rsa; p=' + base64.b64encode(der).decode()
    return txt(*[record[i:i + 255] for i in range(0, len(record), 255)])


def txt_values(zone_id, name):
    """the TXT values of a name as Route 53 holds them (quoted strings), or an empty list"""
    name = name.rstrip('.').lower() + '.'
    found = route53.list_resource_record_sets(HostedZoneId=zone_id, StartRecordName=name,
                                              StartRecordType='TXT', MaxItems='1')['ResourceRecordSets']
    if found and found[0]['Name'].lower() == name and found[0]['Type'] == 'TXT':
        return [r['Value'] for r in found[0].get('ResourceRecords', [])]
    return []


def plain(value):
    """a TXT value without its quotes (a long value is several quoted strings)"""
    return value.replace('" "', '').strip('"')


def is_spf(value):
    return plain(value).lower().split()[:1] == ['v=spf1']


def txt_with_spf(zone_id, name, eip):
    """the name's TXT values with our SPF, and what happened to the SPF (for the log); an SPF that already allows
    our address stays as it is, and any other SPF record next to it is deleted (two fail every SPF check)"""
    values = txt_values(zone_id, name)
    ours = 'v=spf1 ip4:%s -all' % eip
    for value in values:
        words = plain(value).lower().split()
        if words[:1] == ['v=spf1'] and ('ip4:' + eip in words or 'ip4:' + eip + '/32' in words):
            status = 'unchanged' if plain(value) == ours else 'kept (the admin\'s own, allows our address)'
            extra = [v for v in values if is_spf(v) and v != value]
            for v in extra:
                subprocess.run(['/usr/local/sbin/instance-log', 'WARN', 'SPF: a second SPF record at %s deleted (a '
                                'name may have only one, or every SPF check fails); add what it allowed to the '
                                'remaining one: %s' % (name, plain(v))])
            if extra:
                status += ', %d other SPF record(s) deleted' % len(extra)
            return [v for v in values if v not in extra], status
    others = [v for v in values if not is_spf(v)]
    replaced = len(others) < len(values)
    return others + [txt(ours)], 'replaced (did not allow our address)' if replaced else 'created'


def upsert(name, values):
    return {'Action': 'UPSERT', 'ResourceRecordSet': {
        'Name': name, 'Type': 'TXT', 'TTL': TTL, 'ResourceRecords': [{'Value': v} for v in values]}}


def update(domain, zone_id, eip, mail_host):
    """the records of one domain, and of the mail host if it is in this zone (else None)"""
    dkim_name = 'mail._domainkey.' + domain
    dkim = dkim_value(domain)
    dkim_now = txt_values(zone_id, dkim_name)
    spf, spf_status = txt_with_spf(zone_id, domain, eip)
    changes = [upsert(dkim_name, [dkim]), upsert(domain, spf)]
    status = ['DKIM ' + ('unchanged' if [plain(v) for v in dkim_now] == [plain(dkim)]
                         else 'replaced' if dkim_now else 'created'),
              'SPF ' + spf_status]
    dmarc = [v for v in txt_values(zone_id, '_dmarc.' + domain) if plain(v).lower().startswith('v=dmarc1')]
    if dmarc:
        status.append('DMARC kept (' + plain(dmarc[0]) + ')')
    else:
        changes.append(upsert('_dmarc.' + domain, [txt('v=DMARC1; p=reject; sp=reject; adkim=r; aspf=r')]))
        status.append('DMARC created (p=reject)')
    if mail_host:
        host_spf, host_status = txt_with_spf(zone_id, mail_host, eip)
        changes.append(upsert(mail_host, host_spf))
        status.append('SPF of ' + mail_host + ' ' + host_status)
    route53.change_resource_record_sets(HostedZoneId=zone_id, ChangeBatch={'Changes': changes})
    print('dnsupd: %s: %s' % (domain, '; '.join(status)))


def main():
    domains = sys.argv[1].split(',')
    zone_ids = sys.argv[2].split(',')
    eip, mail_host = sys.argv[3], sys.argv[4]

    failed = []
    for i, (domain, zone_id) in enumerate(zip(domains, zone_ids)):
        try:
            update(domain, zone_id, eip, mail_host if i == 0 else None)
        except (BotoCoreError, ClientError, subprocess.CalledProcessError) as error:
            print('dnsupd: %s: %s' % (domain, error))
            failed.append(domain)
            # no answer at all (no connection, a timeout): the other zones wouldn't get one either
            if isinstance(error, BotoCoreError):
                failed += domains[i + 1:]
                break
    if failed:
        print('dnsupd: not done: ' + ', '.join(failed))
        sys.exit(1)


if __name__ == '__main__':
    main()
