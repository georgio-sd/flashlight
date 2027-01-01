# Copyright 2020-2026 Samson (https://github.com/georgio-sd)
# SPDX-License-Identifier: LicenseRef-PolyForm-Shield-1.0.0 (see LICENSE)
"""Tests of the telemetry (s3bucket/system/telemetry.py): main() with fake instance metadata, database and AWS, against a
collector on this computer. Needs only Python 3 (no server, no AWS access):

    python -B build/test_telemetry.py
"""
import contextlib
import http.server
import io
import json
import os
import sqlite3
import subprocess
import sys
import threading
import unittest
from unittest import mock

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), os.pardir, "s3bucket", "system"))
import telemetry  # noqa: E402

# as base.sh writes them into the crontab
ARGUMENTS = ['--id', '1a2b3c4d', '--version', '1.8', '--domains', '3', '--storage', 'fs-0123', '--region', 'us-east-2',
             '--lifecycle', 'Spot', '--timezone', 'America/Chicago', '--certificate', 'production']


SILENCE, BREAK, TRICKLE = 'silence', 'break', 'trickle'


class Collector(http.server.ThreadingHTTPServer):
    """Answers each request with the next of the statuses and keeps what came in. SILENCE: never answers it; BREAK: ends the
    connection without an answer; TRICKLE: accepts it, but takes 2 seconds for the answer, a byte at a time."""

    def __init__(self, statuses):
        super().__init__(('127.0.0.1', 0), CollectorRequest)
        self.statuses = list(statuses)
        self.requests = []
        self.closing = threading.Event()


class CollectorRequest(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers['Content-Length']))
        self.server.requests.append((self.path, self.headers['Content-Type'], body))
        status = self.server.statuses.pop(0)
        if status == SILENCE:
            self.server.closing.wait(10)
        if status == TRICKLE:
            for byte in b'HTTP/1.0 204 Accepted':
                self.server.closing.wait(0.1)
                with contextlib.suppress(OSError):
                    self.wfile.write(bytes([byte]))
            with contextlib.suppress(OSError):
                self.wfile.write(b'\r\n\r\n')
        if status not in (SILENCE, BREAK, TRICKLE):
            self.send_response(status)
            self.end_headers()

    def log_message(self, *args):
        pass


class Server:
    """The commands of a Flashlight server that the telemetry asks. The databases are real tables in SQLite."""

    def __init__(self):
        self.instance_type = 't3a.small'
        self.aws_bytes = 9000000000
        self.broken = set()
        self.asked = []
        self.databases = {'postfix': sqlite3.connect(':memory:'), 'flashlight': sqlite3.connect(':memory:')}
        self.databases['postfix'].executescript('''
            CREATE TABLE domain (domain TEXT, active INT);
            CREATE TABLE mailbox (username TEXT, domain TEXT, active INT);
            INSERT INTO domain VALUES ('ALL', 1), ('example.com', 1), ('example.org', 1);
            INSERT INTO mailbox VALUES ('a@example.com', 'example.com', 1), ('b@example.com', 'example.com', 1),
                                       ('a@example.org', 'example.org', 1);''')
        self.databases['flashlight'].executescript('''
            CREATE TABLE storage_day (snapshot TEXT, efs_bytes INT);
            INSERT INTO storage_day VALUES ('2026-12-30', 7000000000), ('2026-12-31', 7516192768),
                                           ('2026-12-29', 6000000000);''')

    def run(self, command, **options):
        self.asked.append(command[0])
        if command[0] in self.broken:
            raise subprocess.CalledProcessError(1, command)
        if list(command) == ['imds', 'instance-type']:
            answer = self.instance_type
        elif command[0] == 'mariadb':
            rows = self.databases[command[-3]].execute(command[-1]).fetchall()
            answer = '\n'.join('\t'.join('NULL' if v is None else str(v) for v in row) for row in rows)
        elif list(command[:3]) == ['aws', 'efs', 'describe-file-systems']:
            answer = str(self.aws_bytes)
        else:
            raise FileNotFoundError(command[0])
        return subprocess.CompletedProcess(command, 0, stdout=answer + '\n')


class Telemetry(unittest.TestCase):
    def setUp(self):
        self.server = Server()

    def report(self, *statuses):
        """Runs main(); returns the requests that the collector got and the pauses between the attempts"""
        collector = Collector(statuses)
        threading.Thread(target=collector.serve_forever, args=(0.01,), daemon=True).start()
        try:
            with mock.patch.object(telemetry, 'COLLECTOR', f'http://127.0.0.1:{collector.server_port}/v1/report'), \
                    mock.patch.object(telemetry, 'REQUEST_SECONDS', 0.3), \
                    mock.patch.object(telemetry.subprocess, 'run', self.server.run), \
                    mock.patch.object(telemetry.time, 'sleep') as sleep, \
                    mock.patch.object(sys, 'argv', ['telemetry.py'] + ARGUMENTS), \
                    mock.patch.dict(os.environ), \
                    contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                telemetry.main()
        finally:
            collector.closing.set()
            collector.shutdown()
            collector.server_close()
        return collector.requests, [call.args[0] for call in sleep.call_args_list]

    def test_the_report_has_exactly_the_fields_of_the_format(self):
        requests, _ = self.report(204)
        self.assertEqual(len(requests), 1)
        path, content_type, body = requests[0]
        self.assertEqual((path, content_type), ('/v1/report', 'application/json'))
        self.assertEqual(json.loads(body), {
            'id': '1a2b3c4d', 'version': '1.8', 'domains': 3, 'mailboxes': 3, 'storage_bytes': 7516192768,
            'instance_type': 't3a.small', 'lifecycle': 'spot', 'region': 'us-east-2', 'timezone': 'America/Chicago',
            'certificate': 'production'})

    def reported(self):
        """The report that an accepting collector gets"""
        requests, _ = self.report(204)
        return json.loads(requests[0][2])

    def test_only_active_mailboxes_of_active_domains_count(self):
        self.server.databases['postfix'].executescript('''
            INSERT INTO domain VALUES ('off.example', 0);
            INSERT INTO mailbox VALUES ('off@example.com', 'example.com', 0), ('a@off.example', 'off.example', 1),
                                       ('left@gone.example', 'gone.example', 1);''')
        self.assertEqual(self.reported()['mailboxes'], 3)

    def test_without_a_night_of_statistics_the_size_comes_from_aws(self):
        statistics = self.server.databases['flashlight']
        for case, change in (('the newest night has no size', "INSERT INTO storage_day VALUES ('2027-01-01', NULL)"),
                             ('a new server', 'DELETE FROM storage_day'),
                             ('no statistics at all', 'DROP TABLE storage_day')):
            with self.subTest(case):
                statistics.execute(change)
                self.assertEqual(self.reported()['storage_bytes'], 9000000000)

    def test_a_source_that_fails_leaves_its_field_null(self):
        for command, unknown in (('imds', {'instance_type'}), ('mariadb', {'mailboxes'}), ('aws', set())):
            with self.subTest(command):
                self.server.broken = {command}
                report = self.reported()
                self.assertEqual({field for field, value in report.items() if value is None}, unknown)
                self.assertEqual(len(report), 10)

    def test_with_every_source_broken_the_rest_is_still_sent(self):
        self.server.broken = {'imds', 'mariadb', 'aws'}
        self.assertEqual(self.reported(), {
            'id': '1a2b3c4d', 'version': '1.8', 'domains': 3, 'mailboxes': None, 'storage_bytes': None,
            'instance_type': None, 'lifecycle': 'spot', 'region': 'us-east-2', 'timezone': 'America/Chicago',
            'certificate': 'production'})

    def test_an_empty_answer_is_not_a_value(self):
        # (the collector would refuse the whole report)
        self.server.instance_type = ''
        self.assertIsNone(self.reported()['instance_type'])

    def test_an_accepted_report_is_sent_once(self):
        requests, pauses = self.report(204)
        self.assertEqual((len(requests), pauses), (1, []))

    def test_it_is_sent_again_until_it_is_accepted(self):
        for statuses in ((429, 204), (500, 204), (503, 429, 204)):
            with self.subTest(statuses):
                requests, _ = self.report(*statuses)
                self.assertEqual(len(requests), len(statuses))
                self.assertEqual(len({body for _, _, body in requests}), 1)

    def test_at_most_three_attempts_with_pauses_picked_at_random(self):
        firsts, seconds = set(), set()
        for _ in range(20):
            requests, (first, second) = self.report(503, 503, 503)
            self.assertEqual(len(requests), 3)
            self.assertTrue(30 <= first <= 90, first)
            self.assertTrue(5 * 60 <= second <= 15 * 60, second)
            firsts.add(first)
            seconds.add(second)
        self.assertGreater(min(len(firsts), len(seconds)), 10)

    def test_a_report_that_is_not_accepted_is_not_sent_again(self):
        for status in (400, 403):
            with self.subTest(status):
                requests, pauses = self.report(status)
                self.assertEqual((len(requests), pauses), (1, []))

    def test_a_collector_that_does_not_answer_counts_as_a_failed_attempt(self):
        for failure in (SILENCE, BREAK, TRICKLE):
            with self.subTest(failure):
                requests, pauses = self.report(failure, 204)
                self.assertEqual((len(requests), len(pauses)), (2, 1))

    def test_it_gives_up_when_the_collector_never_answers(self):
        requests, pauses = self.report(SILENCE, SILENCE, SILENCE)
        self.assertEqual((len(requests), len(pauses)), (3, 2))

    def test_it_gives_up_when_the_collector_cannot_be_reached(self):
        with mock.patch.object(telemetry.urllib.request.socket, 'create_connection', side_effect=ConnectionRefusedError):
            requests, pauses = self.report()
        self.assertEqual((len(requests), len(pauses)), (0, 2))

    def test_a_failed_report_is_no_event_and_no_alert(self):
        # (an event is written with instance-log, an email sent with aws sns or sendmail)
        self.server.broken = {'imds', 'mariadb', 'aws'}
        self.report(503, 503, 503)
        self.assertEqual(set(self.server.asked), {'imds', 'mariadb', 'aws'})


if __name__ == '__main__':
    unittest.main(verbosity=2)
