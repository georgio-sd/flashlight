#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# Copyright 2020-2026 Samson (https://github.com/georgio-sd)
# SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
################################################################################################
# Weekly spot price check (cron, Saturday->Sunday night, a quiet time for a replacement).
# Compares the current price of this instance's pool (instance type + zone) with the pools the Auto
# Scaling group may use, and has the instance replaced (replace-instance --planned) only if:
# - the instance is at least MIN_AGE_DAYS old (a new one is left alone: the last replacement of any
#   kind already chose its pool);
# - the group has more than two pools (an admin who narrowed it to two chose them on purpose);
# - this pool is THRESHOLD% or more above the SECOND cheapest pool. The ASG picks the new pool by its own
#   strategy (price-capacity-optimized), which may skip the cheapest pool when it has little capacity;
#   with at least two pools well below this one, it lands in a cheaper one.
# Current prices, not averages: spot prices move slowly (in 30 days of our pools at most ~4% per
# change and ~9% per day), while a week can shift them by 40%, so an average shows prices that are gone.
#
# usage: spotprices.py                     normal run (from cron)
#        spotprices.py --dry-run           log the decision, don't replace
#        spotprices.py --dry-run --types t3a.small,t3.small --zones us-west-2a,us-west-2b
#                                          test on an instance that isn't in an ASG (no age check)
################################################################################################
import argparse
import datetime
import subprocess
import urllib.request

THRESHOLD = 25      # percent above the second cheapest pool that triggers a replacement
MIN_AGE_DAYS = 14   # a younger instance is never replaced for its price
LOG = '/mnt/mailserver/log/instance.log'
REPLACE = '/mnt/mailserver/automation/replace-instance'


def current_prices(records, zones):
    """The price in effect of every pool, from describe_spot_price_history records: per pool the newest
    record (AWS doesn't promise an order), only in the zones the group uses."""
    newest = {}
    for r in records:
        if r['AvailabilityZone'] not in zones:
            continue
        pool = f"{r['InstanceType']}/{r['AvailabilityZone']}"
        if pool not in newest or r['Timestamp'] > newest[pool][0]:
            newest[pool] = (r['Timestamp'], float(r['SpotPrice']))
    return {pool: price for pool, (_, price) in newest.items()}


def decide(prices, current, age_days, check_age=True):
    """Returns (event, replace, message, reason): the log event, whether to replace, the log text and
    the reason passed to replace-instance."""
    if check_age and age_days < MIN_AGE_DAYS:
        return 'CHECK', False, (f'no action: the instance is {age_days} days old, its price is checked '
                                f'from day {MIN_AGE_DAYS}'), None
    if current not in prices:
        return 'ERROR', False, (f'no current spot price for this pool; pools found: '
                                f'{", ".join(sorted(prices)) or "none"}'), None
    ranked = sorted(prices, key=lambda pool: (prices[pool], pool))
    table = '\n'.join(f'{"":>30}{pool:<24}{prices[pool]:.4f}'
                      f'{"  <- current" if pool == current else ""}{"  <- second cheapest" if i == 1 else ""}'
                      for i, pool in enumerate(ranked))
    if len(ranked) <= 2:
        return 'CHECK', False, (f'no action: the group has only {len(ranked)} pools, chosen by the admin; '
                                f'current USD/hour:\n{table}'), None
    second = ranked[1]
    difference = (prices[current] / prices[second] - 1) * 100
    if difference >= THRESHOLD:
        reason = (f'price: current pool {prices[current]:.4f} is {difference:.0f}% above the second cheapest '
                  f'{second} {prices[second]:.4f} (threshold {THRESHOLD}%, instance {age_days} days old)')
        return 'CHECK', True, f'current USD/hour, replacing:\n{table}', reason
    return 'CHECK', False, (f'no action: current pool is {difference:.0f}% above the second cheapest '
                            f'(threshold {THRESHOLD}%), current USD/hour:\n{table}'), None


def imds(path):
    req = urllib.request.Request('http://169.254.169.254/latest/api/token', method='PUT',
                                 headers={'X-aws-ec2-metadata-token-ttl-seconds': '60'})
    token = urllib.request.urlopen(req, timeout=5).read().decode()
    req = urllib.request.Request('http://169.254.169.254/latest/meta-data/' + path,
                                 headers={'X-aws-ec2-metadata-token': token})
    return urllib.request.urlopen(req, timeout=5).read().decode()


def main():
    import boto3

    parser = argparse.ArgumentParser()
    parser.add_argument('--dry-run', action='store_true')
    parser.add_argument('--types')
    parser.add_argument('--zones')
    args = parser.parse_args()

    instance_id = imds('instance-id')
    region = imds('placement/region')
    current = imds('instance-type') + '/' + imds('placement/availability-zone')

    def log(event, message):
        line = f'{datetime.datetime.now():%Y-%m-%d %H:%M:%S} {instance_id} {current:<22} {event:<8} {message}'
        print(line)
        with open(LOG, 'a') as f:
            f.write(line + '\n')

    # Instance types and zones the ASG can use
    if args.types and args.zones:
        types, zones = args.types.split(','), args.zones.split(',')
    else:
        asg = boto3.client('autoscaling', region_name=region)
        found = asg.describe_auto_scaling_instances(InstanceIds=[instance_id])['AutoScalingInstances']
        if not found:
            log('ERROR', 'this instance is not in an Auto Scaling group, nothing to compare')
            raise SystemExit(1)
        group = asg.describe_auto_scaling_groups(
            AutoScalingGroupNames=[found[0]['AutoScalingGroupName']])['AutoScalingGroups'][0]
        zones = group['AvailabilityZones']
        overrides = group.get('MixedInstancesPolicy', {}).get('LaunchTemplate', {}).get('Overrides', [])
        types = [o['InstanceType'] for o in overrides if 'InstanceType' in o]

    ec2 = boto3.client('ec2', region_name=region)
    now = datetime.datetime.now(datetime.timezone.utc)
    # age from the EC2 launch time (uptime restarts at the install's reboot and at any manual reboot)
    launched = ec2.describe_instances(InstanceIds=[instance_id])['Reservations'][0]['Instances'][0]['LaunchTime']
    # with StartTime = now, AWS returns the price in effect now of every pool
    records = []
    for page in ec2.get_paginator('describe_spot_price_history').paginate(
            InstanceTypes=types, ProductDescriptions=['Linux/UNIX'], StartTime=now):
        records += page['SpotPriceHistory']

    event, replace, message, reason = decide(current_prices(records, zones), current, (now - launched).days,
                                             check_age=not (args.types and args.zones))
    log(event, message)
    if replace:
        if args.dry_run:
            log('CHECK', 'dry run: would replace this instance, reason=' + reason)
        else:
            subprocess.run([REPLACE, '--planned', reason])
    if event == 'ERROR':
        raise SystemExit(1)


if __name__ == '__main__':
    main()
