# coding: utf-8
"""python3 -m unittest test_plugin   (necesita PyYAML)

Con CLOUDFLARED=/ruta/al/binario prueba además contra un cloudflared real, que
no necesita cuenta ni internet.
"""
import base64
import hashlib
import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import time
import types
import unittest

sys.modules.setdefault('public', types.ModuleType('public'))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), 'mictlan'))
import mictlan_main as plugin  # noqa: E402

tunel = plugin.tunel
TUNNEL = '127.0.0.1:7445'
OURS = '''  - hostname: sitio.com
    path: ^/_(tezca|mictlan)/tunnel$
    service: http://localhost:7445
'''
CONFIG = '''# mi túnel
tunnel: 11111111-2222-3333-4444-555555555555
credentials-file: %s

ingress:
  # sitios
%s  - hostname: sitio.com
    service: http://localhost:3000
  - hostname: "*.otro.com"
    service: https://localhost:8443
    originRequest:
      noTLSVerify: true
  - hostname: tienda.com # la tienda
    service: http://localhost:4000
  - service: http_status:404
'''


class Api(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.dir)
        plugin.API = self.dir + '/api.json'

    def saved(self, config):
        with open(plugin.API, 'w') as f:
            f.write(config if isinstance(config, str) else json.dumps(config))

    def test_new(self):
        plugin.open_api()
        c = plugin.read_json(plugin.API)
        self.assertEqual(c['token'], hashlib.md5(c['token_crypt'].encode()).hexdigest())
        self.assertEqual((c['open'], c['limit_addr'], len(c['token_crypt'])), (True, ['127.0.0.1'], 32))
        self.assertEqual(stat.S_IMODE(os.stat(plugin.API).st_mode), 0o600)
        self.assertEqual(plugin.api_state(), 'on')

    def test_keeps_key_ips_and_the_rest(self):
        self.saved({'open': True, 'token': 't', 'token_crypt': 'k', 'limit_addr': ['*', '203.0.113.7', ''], 'apps': [1], 'key': 'x'})
        plugin.open_api()
        self.assertEqual(plugin.read_json(plugin.API), {
            'open': True, 'token': 't', 'token_crypt': 'k',
            'limit_addr': ['*', '203.0.113.7', '127.0.0.1'], 'apps': [1], 'key': 'x'})
        before = plugin.read(plugin.API)
        plugin.open_api()
        self.assertEqual(plugin.read(plugin.API), before)

    def test_was_off_gets_a_new_key(self):
        self.saved({'open': False, 'token': 't', 'token_crypt': 'k', 'limit_addr': ['203.0.113.7']})
        plugin.open_api()
        c = plugin.read_json(plugin.API)
        self.assertNotEqual(c['token_crypt'], 'k')
        self.assertEqual(c['token'], hashlib.md5(c['token_crypt'].encode()).hexdigest())
        self.assertEqual((c['open'], c['limit_addr']), (True, ['203.0.113.7', '127.0.0.1']))

    def test_unreadable_is_not_replaced(self):
        self.saved('{"open": tr')
        with self.assertRaises(plugin.Problem):
            plugin.open_api()
        self.assertEqual(plugin.read(plugin.API), '{"open": tr')


    def test_own_address(self):
        state = self.dir

        def choose(ip):
            with open(state + '/source', 'w') as f:
                f.write(ip)

        choose('127.9.8.7')
        # Sin permiso previo no se agrega nada.
        for config in ({'open': False, 'token': 't', 'limit_addr': ['127.0.0.1']},
                       {'open': True, 'token': 't', 'limit_addr': ['203.0.113.7']}):
            self.saved(config)
            plugin.api.allow_source(plugin.API, state)
            self.assertEqual(plugin.read_json(plugin.API), config)
        before = {'open': True, 'token': 't', 'limit_addr': ['127.0.0.1', '203.0.113.7'], 'binds': [1]}
        self.saved(before)
        for _ in range(2):
            plugin.api.allow_source(plugin.API, state)
            self.assertEqual(plugin.read_json(plugin.API), dict(before, limit_addr=before['limit_addr'] + ['127.9.8.7']))
        plugin.api.drop_source(plugin.API, state)
        self.assertEqual(plugin.read_json(plugin.API), before)
        choose('8.8.8.8')
        plugin.api.allow_source(plugin.API, state)
        self.assertEqual(plugin.read_json(plugin.API), before)


class Insert(unittest.TestCase):
    def test_only_adds_the_rule(self):
        for text in (CONFIG % ('x', ''), (CONFIG % ('x', '')).replace('\n', '\r\n'),
                     'ingress:\n- hostname: sitio.com\n  service: http://localhost:1\n- service: http_status:404'):
            after = tunel.insert(text, 'sitio.com', TUNNEL)
            self.assertTrue(set(text.splitlines(True)) <= set(after.splitlines(True)))
            self.assertEqual(len(after.splitlines()), len(text.splitlines()) + 4)
            self.assertEqual(tunel.service_for(tunel.yaml.safe_load(after)['ingress'], 'sitio.com'), 'http://' + TUNNEL)
            self.assertEqual(tunel.yaml.safe_load(after)['ingress'][1:], tunel.yaml.safe_load(text)['ingress'])

    def test_refuses_other_formats(self):
        with self.assertRaises(tunel.RouteError):
            tunel.insert('ingress: [{service: "http_status:404"}]\n', 'sitio.com', TUNNEL)


@unittest.skipUnless(os.environ.get('CLOUDFLARED'), 'Define CLOUDFLARED')
class Real(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.program = shutil.copy(os.environ['CLOUDFLARED'], self.dir + '/cloudflared')
        self.path, self.process, self.starts = self.dir + '/config.yml', None, 0
        with open(self.dir + '/cred.json', 'w') as f:
            json.dump({'AccountTag': 'a', 'TunnelSecret': base64.b64encode(b'0' * 32).decode(),
                       'TunnelID': '11111111-2222-3333-4444-555555555555'}, f)
        real = tunel.run, tunel.own_unit
        tunel.own_unit = lambda pid: 'cloudflared.service'
        tunel.run = self.run_command
        self.real_run, self.active = real[0], True

        def restore():
            tunel.run, tunel.own_unit = real
            self.stop()
            shutil.rmtree(self.dir)
        self.addCleanup(restore)

    def run_command(self, command, timeout=60):
        if command[:2] == ['systemctl', 'is-active']:
            return self.active
        return self.start() if command[0] == 'systemctl' else self.real_run(command, timeout)

    def stop(self):
        if self.process:
            self.process.terminate()
            self.process.wait()

    def start(self, *arguments):
        self.stop()
        self.starts += 1
        self.process = subprocess.Popen(
            [self.program, '--no-autoupdate'] + (list(arguments) or ['--config', self.path, 'tunnel', '--edge', '127.0.0.1:1', 'run']),
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(50):
            time.sleep(.2)
            if tunel.running_config(self.process.pid):
                return True
        return False

    def config(self, rule=''):
        self.text = CONFIG % (self.dir + '/cred.json', rule)
        with open(self.path, 'w') as f:
            f.write(self.text)
        os.chmod(self.path, 0o640)
        self.assertTrue(self.start())

    def test_finds_the_address(self):
        self.config(OURS)
        found = tunel.find(TUNNEL)
        self.assertEqual((found['kind'], found['hosts'], found['options']), ('local', ['sitio.com'], []))

    def test_adds_the_route(self):
        self.config()
        self.assertEqual(tunel.find(TUNNEL)['options'], ['sitio.com', 'tienda.com'])
        self.active = False
        self.assertEqual(tunel.find(TUNNEL)['options'], [])
        self.active = True
        copy = tunel.add_route('tienda.com', TUNNEL, lambda: tunel.find(TUNNEL)['hosts'] == ['tienda.com'])
        self.assertEqual((tunel.read(copy), self.starts), (self.text, 2))
        self.assertEqual(stat.S_IMODE(os.stat(self.path).st_mode), 0o640)
        self.assertEqual(sorted(os.listdir(self.dir)), sorted(['cloudflared', 'config.yml', 'cred.json', os.path.basename(copy)]))

    def test_undoes_a_route_that_fails(self):
        self.config()
        with self.assertRaisesRegex(tunel.RouteError, 'como estaba'):
            tunel.add_route('sitio.com', TUNNEL, lambda: False, wait=1)
        self.assertEqual((tunel.read(self.path), self.starts), (self.text, 3))
        self.assertEqual(sorted(os.listdir(self.dir)), ['cloudflared', 'config.yml', 'cred.json'])

    def test_does_not_apply_pending_changes(self):
        self.config()
        with open(self.path, 'w') as f:
            f.write(self.text.replace('4000', '4001'))
        self.assertEqual(tunel.find(TUNNEL)['options'], [])
        with self.assertRaisesRegex(tunel.RouteError, 'todavía no se aplican'):
            tunel.add_route('sitio.com', TUNNEL, lambda: True)
        self.assertEqual(self.starts, 1)

    def test_managed_in_cloudflare(self):
        token = base64.b64encode(json.dumps({'a': 'a', 't': '11111111-2222-3333-4444-555555555555',
                                             's': base64.b64encode(b'0' * 32).decode()}).encode()).decode()
        self.assertTrue(self.start('tunnel', '--edge', '127.0.0.1:1', 'run', '--token', token))
        found = tunel.find(TUNNEL)
        self.assertEqual((found['kind'], found['options']), ('remote', []))
        self.assertNotIn(token, json.dumps(found))


if __name__ == '__main__':
    unittest.main()
