# Copyright 2020-2026 Samson (https://github.com/georgio-sd)
# SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
"""Unit tests of the weekly Spot price check (s3bucket/system/spotprices.py): its rules on made-up prices, and
main() with fake IMDS, AWS, event log and replace-instance. Needs only Python 3 (no boto3, no AWS access):

    python -B build/test_spotprices.py
"""
import datetime
import os
import sys
import tempfile
import types
import unittest
from unittest import mock

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), os.pardir, "s3bucket", "system"))
import spotprices as sp  # noqa: E402

T0 = datetime.datetime(2026, 11, 29, 6, 0, tzinfo=datetime.timezone.utc)
CUR = 't3.small/us-east-2c'
# awebsystems, 2026-11-29, current prices (the week of the useless replacement)
WEEK_NOW = {'t3a.small/us-east-2c': 0.0041, 't3a.small/us-east-2a': 0.0050, 't3a.small/us-east-2b': 0.0053,
            't3.small/us-east-2c': 0.0057, 't3.small/us-east-2b': 0.0060, 't3.small/us-east-2a': 0.0063}
# the same week by the old 7-day averages
WEEK_AVG = {'t3a.small/us-east-2c': 0.0035, 't3a.small/us-east-2a': 0.0045, 't3a.small/us-east-2b': 0.0047,
            't3.small/us-east-2c': 0.0051, 't3.small/us-east-2a': 0.0053, 't3.small/us-east-2b': 0.0057}


def rec(itype, zone, price, minutes_ago):
    return {'InstanceType': itype, 'AvailabilityZone': zone, 'SpotPrice': f'{price:.6f}',
            'Timestamp': T0 - datetime.timedelta(minutes=minutes_ago)}


class Decide(unittest.TestCase):
    # rule 1: age
    def test_young_instance_left_alone_even_if_very_expensive(self):
        prices = {'a/z1': 0.001, 'b/z1': 0.001, CUR: 0.010}
        event, replace, msg, _ = sp.decide(prices, CUR, 5)
        self.assertEqual((event, replace), ('CHECK', False))
        self.assertIn('5 days old', msg)

    def test_age_boundary_13_skipped_14_checked(self):
        prices = {'a/z1': 0.001, 'b/z1': 0.001, CUR: 0.010}
        self.assertFalse(sp.decide(prices, CUR, 13)[1])
        self.assertTrue(sp.decide(prices, CUR, 14)[1])

    def test_age_not_checked_in_test_mode(self):
        prices = {'a/z1': 0.001, 'b/z1': 0.001, CUR: 0.010}
        self.assertTrue(sp.decide(prices, CUR, 0, check_age=False)[1])

    # rule: more than two pools
    def test_two_pools_never_replaced(self):
        event, replace, msg, _ = sp.decide({'a/z1': 0.001, CUR: 0.010}, CUR, 30)
        self.assertFalse(replace)
        self.assertIn('only 2 pools', msg)

    def test_one_pool_never_replaced(self):
        self.assertFalse(sp.decide({CUR: 0.010}, CUR, 30)[1])

    def test_three_pools_checked(self):
        self.assertTrue(sp.decide({'a/z1': 0.004, 'b/z1': 0.004, CUR: 0.006}, CUR, 30)[1])

    # rule: the second cheapest, 25%
    def test_this_week_current_prices_no_replacement(self):
        event, replace, msg, _ = sp.decide(WEEK_NOW, CUR, 30)
        self.assertFalse(replace)
        self.assertIn('14% above the second cheapest', msg)

    def test_this_week_averages_no_replacement_either(self):
        event, replace, msg, _ = sp.decide(WEEK_AVG, CUR, 30)
        self.assertFalse(replace)
        self.assertIn('13% above', msg)

    def test_one_outlier_cheap_pool_does_not_trigger(self):
        # current is 3x the cheapest, but only 10% above the second: the cheapest alone isn't enough
        prices = {'cheap/z1': 0.0020, 'b/z1': 0.0055, CUR: 0.0060, 'd/z2': 0.0070}
        self.assertFalse(sp.decide(prices, CUR, 30)[1])

    def test_two_pools_well_below_trigger(self):
        prices = {'a/z1': 0.0040, 'b/z1': 0.0044, CUR: 0.0060}
        event, replace, msg, reason = sp.decide(prices, CUR, 20)
        self.assertTrue(replace)
        self.assertIn('36% above the second cheapest b/z1 0.0044', reason)
        self.assertIn('instance 20 days old', reason)
        self.assertIn('replacing', msg)

    def test_threshold_boundary_exactly_25_replaces(self):
        prices = {'a/z1': 0.0030, 'b/z1': 0.0040, CUR: 0.0050}
        self.assertTrue(sp.decide(prices, CUR, 30)[1], (0.0050 / 0.0040 - 1) * 100)

    def test_threshold_just_below_25_does_not(self):
        prices = {'a/z1': 0.0030, 'b/z1': 0.0040, CUR: 0.004996}
        self.assertFalse(sp.decide(prices, CUR, 30)[1])

    def test_current_is_cheapest(self):
        self.assertFalse(sp.decide({CUR: 0.003, 'b/z1': 0.004, 'c/z1': 0.005}, CUR, 30)[1])

    def test_current_is_second_cheapest(self):
        event, replace, msg, _ = sp.decide({'a/z1': 0.001, CUR: 0.004, 'c/z1': 0.005}, CUR, 30)
        self.assertFalse(replace)
        self.assertIn('0% above the second cheapest', msg)

    def test_tie_for_second_place(self):
        # current costs the same as the second cheapest: 0%, no replacement
        self.assertFalse(sp.decide({'a/z1': 0.003, 'b/z1': 0.005, CUR: 0.005}, CUR, 30)[1])

    def test_no_price_for_current_pool_is_error(self):
        event, replace, msg, _ = sp.decide({'a/z1': 0.003, 'b/z1': 0.004, 'c/z1': 0.005}, CUR, 30)
        self.assertEqual((event, replace), ('ERROR', False))
        self.assertIn('no current spot price', msg)

    def test_table_marks_current_and_second(self):
        msg = sp.decide({'a/z1': 0.003, 'b/z1': 0.004, CUR: 0.006}, CUR, 30)[2]
        lines = msg.split('\n')[1:]
        self.assertTrue(lines[0].strip().startswith('a/z1'))
        self.assertIn('b/z1', lines[1]); self.assertIn('<- second cheapest', lines[1])
        self.assertIn(CUR, lines[2]); self.assertIn('<- current', lines[2])


class CurrentPrices(unittest.TestCase):
    def test_newest_record_wins_in_any_order(self):
        recs = [rec('t3.small', 'z1', 0.0050, 5), rec('t3.small', 'z1', 0.0090, 300), rec('t3.small', 'z1', 0.0040, 1)]
        self.assertEqual(sp.current_prices(recs, ['z1']), {'t3.small/z1': 0.0040})
        self.assertEqual(sp.current_prices(list(reversed(recs)), ['z1']), {'t3.small/z1': 0.0040})

    def test_zones_outside_the_group_ignored(self):
        recs = [rec('t3.small', 'us-west-2a', 0.005, 1), rec('t3.small', 'us-west-2d', 0.001, 1)]
        self.assertEqual(sp.current_prices(recs, ['us-west-2a', 'us-west-2b']), {'t3.small/us-west-2a': 0.005})

    def test_every_type_and_zone_is_its_own_pool(self):
        recs = [rec(t, z, 0.005, 1) for t in ('t3.small', 't3a.small') for z in ('a', 'b', 'c')]
        self.assertEqual(len(sp.current_prices(recs, ['a', 'b', 'c'])), 6)

    def test_no_records(self):
        self.assertEqual(sp.current_prices([], ['a']), {})


class Main(unittest.TestCase):
    """main() with fake IMDS, boto3, cron log and replace-instance."""

    def run_main(self, argv, records, launched_days_ago, asg_types=('t3.small', 't3a.small'),
                 asg_zones=('us-east-2a', 'us-east-2b', 'us-east-2c'), in_asg=True):
        meta = {'instance-id': 'i-0test', 'placement/region': 'us-east-2', 'instance-type': 't3.small',
                'placement/availability-zone': 'us-east-2c'}
        asg = mock.Mock()
        asg.describe_auto_scaling_instances.return_value = {
            'AutoScalingInstances': [{'AutoScalingGroupName': 'g'}] if in_asg else []}
        asg.describe_auto_scaling_groups.return_value = {'AutoScalingGroups': [{
            'AvailabilityZones': list(asg_zones),
            'MixedInstancesPolicy': {'LaunchTemplate': {'Overrides': [{'InstanceType': t} for t in asg_types]}}}]}
        ec2 = mock.Mock()
        ec2.describe_instances.return_value = {'Reservations': [{'Instances': [{
            'LaunchTime': datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=launched_days_ago)}]}]}
        ec2.get_paginator.return_value.paginate.return_value = [{'SpotPriceHistory': records}]
        fake_boto3 = types.SimpleNamespace(client=lambda name, region_name: asg if name == 'autoscaling' else ec2)
        log = tempfile.NamedTemporaryFile(delete=False, suffix='.log'); log.close()
        with mock.patch.dict(sys.modules, {'boto3': fake_boto3}), \
                mock.patch.object(sp, 'imds', side_effect=meta.get), \
                mock.patch.object(sp, 'LOG', log.name), \
                mock.patch.object(sys, 'argv', ['spotprices.py'] + argv), \
                mock.patch.object(sp.subprocess, 'run') as run, \
                mock.patch('builtins.print'):
            code = 0
            try:
                sp.main()
            except SystemExit as e:
                code = e.code
        with open(log.name) as f:
            text = f.read()
        os.unlink(log.name)
        return code, run, text, ec2

    def week_records(self, prices):
        return [rec(*pool.split('/'), price, 3) for pool, price in prices.items()]

    def test_expensive_pool_replaced(self):
        prices = dict(WEEK_NOW, **{CUR: 0.0070})
        code, run, text, _ = self.run_main([], self.week_records(prices), 20)
        run.assert_called_once()
        self.assertEqual(run.call_args[0][0][0], sp.REPLACE)
        self.assertEqual(run.call_args[0][0][1], '--planned')
        self.assertIn('above the second cheapest t3a.small/us-east-2a', run.call_args[0][0][2])
        self.assertIn('replacing', text)

    def test_dry_run_never_replaces(self):
        prices = dict(WEEK_NOW, **{CUR: 0.0070})
        code, run, text, _ = self.run_main(['--dry-run'], self.week_records(prices), 20)
        run.assert_not_called()
        self.assertIn('dry run: would replace', text)

    def test_this_week_no_replacement(self):
        code, run, text, _ = self.run_main([], self.week_records(WEEK_NOW), 20)
        run.assert_not_called()
        self.assertIn('no action', text)

    def test_young_instance_not_replaced(self):
        prices = dict(WEEK_NOW, **{CUR: 0.0070})
        code, run, text, ec2 = self.run_main([], self.week_records(prices), 3)
        run.assert_not_called()
        self.assertIn('3 days old', text)

    def test_two_pools_group(self):
        prices = {'t3.small/us-east-2a': 0.001, CUR: 0.0070}
        code, run, text, _ = self.run_main([], self.week_records(prices), 30, asg_types=('t3.small',),
                                           asg_zones=('us-east-2a', 'us-east-2c'))
        run.assert_not_called()
        self.assertIn('only 2 pools', text)

    def test_missing_price_exits_1(self):
        prices = {p: v for p, v in WEEK_NOW.items() if p != CUR}
        code, run, text, _ = self.run_main([], self.week_records(prices), 30)
        self.assertEqual(code, 1)
        run.assert_not_called()
        self.assertIn('ERROR', text)

    def test_not_in_asg_exits_1(self):
        code, run, text, _ = self.run_main([], [], 30, in_asg=False)
        self.assertEqual(code, 1)
        self.assertIn('not in an Auto Scaling group', text)

    def test_types_and_zones_test_mode_skips_age(self):
        prices = dict(WEEK_NOW, **{CUR: 0.0070})
        code, run, text, _ = self.run_main(
            ['--dry-run', '--types', 't3.small,t3a.small', '--zones', 'us-east-2a,us-east-2b,us-east-2c'],
            self.week_records(prices), 0)
        run.assert_not_called()
        self.assertIn('dry run: would replace', text)

    def test_log_line_format(self):
        code, run, text, _ = self.run_main([], self.week_records(WEEK_NOW), 20)
        first = text.split('\n')[0]
        self.assertRegex(first, r'^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d i-0test t3\.small/us-east-2c +CHECK +no action')


if __name__ == '__main__':
    unittest.main(verbosity=2)
