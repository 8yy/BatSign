#!/usr/bin/env python3
"""Loopback-only synthetic refresh fixture; --self-test needs no simulator."""
import argparse
import http.server
import json
import math
from pathlib import Path
import struct
import threading
import time
import uuid
import zlib


def chunk(kind, body):
    return (struct.pack('!I', len(body)) + kind + body
            + struct.pack('!I', zlib.crc32(kind + body) & 0xffffffff))


raw = b''.join(b'\x00' + bytes((10, 230, 50, 255)) * 64 for _ in range(64))
ICON = (b'\x89PNG\r\n\x1a\n'
        + chunk(b'IHDR', struct.pack('!2I5B', 64, 64, 8, 6, 0, 0, 0))
        + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))


class FixtureServer(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, run_id, stats_file=None):
        super().__init__(('127.0.0.1', 0), Handler)
        self.run_id = run_id
        self.stats_file = stats_file
        self.controls = []
        self.lock = threading.Lock()
        self.generation = 0
        self.artwork = False
        self.delay = 0
        self.case = 'initial'
        self.requests = []

    def snapshot(self):
        return {'runID': self.run_id, 'generation': self.generation,
                'controls': [dict(item) for item in self.controls],
                'requests': [dict(item) for item in self.requests]}

    def persist(self):
        # Called with lock held; atomic snapshots survive runner teardown/failures.
        if self.stats_file:
            pending = self.stats_file.with_suffix('.pending')
            pending.write_text(json.dumps(self.snapshot(), indent=2))
            pending.replace(self.stats_file)

    @property
    def base_url(self):
        return 'http://127.0.0.1:%d' % self.server_port


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_args):
        pass

    def reply(self, body, content_type='application/json', status=200):
        if not isinstance(body, bytes):
            body = json.dumps(body).encode()
        try:
            self.send_response(status)
            self.send_header('Content-Type', content_type)
            self.send_header('Content-Length', str(len(body)))
            self.send_header('Cache-Control', 'no-store')
            self.end_headers()
            self.wfile.write(body)
            return True
        except (BrokenPipeError, ConnectionResetError):
            return False

    def do_POST(self):
        if self.path != '/control':
            self.reply({'error': 'unknown endpoint'}, status=404)
            return
        try:
            length = int(self.headers.get('Content-Length', '0'))
            if not 0 < length <= 4096:
                raise ValueError('invalid body size')
            change = json.loads(self.rfile.read(length))
            artwork, delay, case = change['artwork'], change['delay'], change['case']
            if (type(artwork) is not bool or type(delay) not in (int, float)
                    or not math.isfinite(delay) or not 0 <= delay <= 15
                    or case not in ('artwork', 'slow', 'activity', 'selftest')):
                raise ValueError('invalid configuration')
        except (KeyError, ValueError, TypeError):
            self.reply({'error': 'invalid configuration'}, status=400)
            return
        with self.server.lock:
            self.server.generation += 1
            self.server.artwork, self.server.delay, self.server.case = artwork, delay, case
            result = {'runID': self.server.run_id, 'generation': self.server.generation}
            self.server.controls.append(dict(change, generation=self.server.generation, changedAt=time.time()))
            self.server.persist()
        self.reply(result)

    def do_GET(self):
        server = self.server
        if self.path == '/health':
            self.reply({'runID': server.run_id, 'baseURL': server.base_url})
            return
        if self.path == '/stats':
            with server.lock:
                result = server.snapshot()
            self.reply(result)
            return
        with server.lock:
            generation, artwork, delay, case = server.generation, server.artwork, server.delay, server.case
        source_path = '/source-%s-%s.json' % (server.run_id, case)
        icon_path = '/icon-%s-%d.png' % (server.run_id, generation)
        if self.path not in (source_path, icon_path):
            self.reply({'error': 'unknown endpoint'}, status=404)
            return
        record = {'id': 0, 'path': self.path, 'generation': generation,
                  'startedAt': time.time(), 'delay': delay if self.path == source_path else 0,
                  'completedAt': None, 'delivered': False}
        with server.lock:
            record['id'] = len(server.requests) + 1
            server.requests.append(record)
            server.persist()
        if self.path == source_path:
            time.sleep(delay)
            body = {
                'name': 'Refresh Acceptance Source %s %s' % (server.run_id, case),
                'identifier': 'app.batsign.refreshacceptance.%s.%s' % (server.run_id, case),
                'apps': [
                    {'name': 'Refresh %s %s App %04d' % (server.run_id[:8], case, i),
                     'bundleIdentifier': 'app.batsign.refreshfixture.%s.%s.%d' % (server.run_id, case, i),
                     'developerName': 'Local Fixture', 'version': '1.0',
                     'downloadURL': server.base_url + '/not-downloaded.ipa',
                     'localizedDescription': 'Synthetic refresh acceptance entry',
                     'versionDate': '2026-12-26T00:00:00Z'} for i in range(2500)
                ], 'news': []
            }
            if artwork:
                body['iconURL'] = server.base_url + icon_path
            delivered = self.reply(body)
        else:
            delivered = self.reply(ICON, 'image/png')
        with server.lock:
            record['completedAt'] = time.time()
            record['delivered'] = delivered
            server.persist()


def self_test():
    import urllib.error
    import urllib.request
    server = FixtureServer('selftest')
    worker = threading.Thread(target=server.serve_forever, daemon=True)
    worker.start()

    def get(path):
        with urllib.request.urlopen(server.base_url + path, timeout=3) as response:
            return response.read()

    def configure(value):
        request = urllib.request.Request(server.base_url + '/control',
                                         data=json.dumps(value).encode(), method='POST')
        with urllib.request.urlopen(request, timeout=3) as response:
            return json.load(response)

    try:
        assert json.loads(get('/health'))['runID'] == 'selftest'
        config = configure({'artwork': False, 'delay': 0, 'case': 'selftest'})
        assert config['generation'] == 1
        first = json.loads(get('/source-selftest-selftest.json'))
        assert len(first['apps']) == 2500 and 'iconURL' not in first
        configure({'artwork': True, 'delay': 0.15, 'case': 'selftest'})
        started = time.monotonic()
        second = json.loads(get('/source-selftest-selftest.json'))
        assert time.monotonic() - started >= 0.15
        assert second['iconURL'] == server.base_url + '/icon-selftest-2.png'
        assert get('/icon-selftest-2.png') == ICON
        deadline = time.monotonic() + 2
        while True:
            records = json.loads(get('/stats'))['requests']
            if len(records) == 3 and all(item['completedAt'] is not None for item in records):
                break
            assert time.monotonic() < deadline, 'request completion stats timed out'
            time.sleep(0.01)
        assert len(records) == 3 and records[1]['generation'] == 2
        assert records[1]['completedAt'] - records[1]['startedAt'] >= 0.15
        assert records[2]['path'] == '/icon-selftest-2.png'
        assert all(item['delivered'] for item in records)
        assert all(app['downloadURL'].startswith(server.base_url + '/') for app in second['apps'])
        try:
            configure({'artwork': True, 'delay': 20, 'case': 'selftest'})
            raise AssertionError('out-of-bounds delay accepted')
        except urllib.error.HTTPError as error:
            assert error.code == 400
        print('PASS: local fixture metadata, 2500 entries, delayed GET stats, image bytes, validation')
    finally:
        server.shutdown()
        server.server_close()
        worker.join(timeout=3)
        assert not worker.is_alive()


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--ready-file', type=Path)
    parser.add_argument('--run-id')
    parser.add_argument('--stats-file', type=Path)
    parser.add_argument('--self-test', action='store_true')
    args = parser.parse_args()
    if args.self_test:
        self_test()
    else:
        if args.ready_file is None:
            parser.error('--ready-file is required')
        run_id = str(uuid.UUID(args.run_id)) if args.run_id else str(uuid.uuid4())
        server = FixtureServer(run_id, stats_file=args.stats_file)
        with server.lock:
            server.persist()
        ready = args.ready_file.with_suffix('.pending')
        ready.write_text(json.dumps({'runID': run_id, 'baseURL': server.base_url}))
        ready.replace(args.ready_file)
        try:
            server.serve_forever()
        finally:
            server.server_close()
