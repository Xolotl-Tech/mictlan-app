# coding: utf-8
"""Plugin Mictlan para aaPanel: instala y administra mictlan.

aaPanel deja llamar por HTTP a cualquier método de la clase, así que la clase
solo tiene los métodos públicos, todos con @admin_only. Lo demás son funciones
del módulo.
"""
import functools
import hashlib
import importlib.util
import json
import os
import re
import secrets
import shlex
import string
import subprocess

import public

PANEL = '/www/server/panel'
HERE = os.path.dirname(os.path.abspath(__file__))
BIN = '/usr/local/bin/mictlan'
SERVICE = 'mictlan'
UNIT = '/etc/systemd/system/%s.service' % SERVICE
CONFIG = HERE + '/config.json'
HOST = re.compile(r'^(?=.{4,253}$)([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]*[a-z0-9]$')
API = PANEL + '/config/api.json'


def load(name):
    # Por ruta: "import tunel" podría traer el de otro plugin.
    spec = importlib.util.spec_from_file_location('mictlan_' + name, '%s/%s.py' % (HERE, name))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


tunel = load('tunel')


class Problem(Exception):
    """Error que se le muestra tal cual a la persona."""


def check_access():
    """Solo un administrador con sesión en el navegador.

    El código de enlace abre la puerta a un teléfono de forma permanente: no
    puede obtenerlo quien solo tiene la clave de API, un usuario limitado ni
    una entrada temporal al panel.
    """
    from flask import g, request, session
    # Por /mictlan/<método> aaPanel también llega aquí, pero sin revisar CSRF.
    # La cabecera propia no se puede enviar desde otro sitio.
    if (request.method != 'POST' or request.path not in ('/plugin', '/v2/plugin')
            or request.headers.get('X-Mictlan') != '1'):
        raise Problem('Abre Mictlan desde la tienda de aplicaciones del panel.')
    if not session.get('login') or getattr(g, 'api_request', False):
        raise Problem('Inicia sesión en el panel para usar Mictlan.')
    if session.get('tmp_login') or 'tmp_login_expire' in session or not is_admin(session.get('uid')):
        raise Problem('Solo el administrador del panel puede usar Mictlan.')


def is_admin(uid):
    if uid == 1:
        return True
    lookup = getattr(public, 'get_user_authority_info', None)
    if not uid or lookup is None:
        return False
    info = lookup(uid)
    return info.get('state') == 1 and info.get('role') == 'administrator'


def admin_only(method):
    @functools.wraps(method)
    def wrapper(self, args):
        try:
            check_access()
            return {'status': True, 'data': method(self, args)}
        except Problem as e:
            return {'status': False, 'msg': str(e)}
    return wrapper


def run(command, timeout=60):
    """Sin shell: ningún dato de la página se interpreta como comando."""
    try:
        p = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           stdin=subprocess.DEVNULL, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired):
        return 1, '', 'No se pudo ejecutar %s.' % os.path.basename(command[0])
    return p.returncode, p.stdout.decode('utf-8', 'replace'), p.stderr.decode('utf-8', 'replace').strip()


def program(*arguments):
    if not os.path.exists(BIN):
        raise Problem('Mictlan no está instalado. Usa Reparar.')
    code, out, err = run([BIN] + list(arguments) + ['-json', '-state', unit_options()['state']])
    if code:
        raise Problem(err.split(' ', 2)[-1] or 'Mictlan no respondió.')
    return json.loads(out)


def installer(action):
    code, _, err = run(['bash', HERE + '/install.sh', action])
    if code:
        raise Problem(err or 'La instalación falló.')


def read(path):
    try:
        with open(path, encoding='utf-8') as f:
            return f.read().strip()
    except (IOError, OSError):
        return ''


def read_json(path):
    try:
        data = json.loads(read(path))
    except ValueError:
        return {}
    return data if isinstance(data, dict) else {}


def unit_options():
    """Opciones con que corre el agente; pudo instalarse a mano con otras."""
    options = {'target': 'http://127.0.0.1:8080', 'lan': ':7444',
               'tunnel': '127.0.0.1:7445', 'state': '/var/lib/mictlan'}
    line = re.search(r'^ExecStart=(.*)$', read(UNIT), re.M)
    words = shlex.split(line.group(1)) if line else []
    for i, word in enumerate(words):
        name, equals, value = word.lstrip('-').partition('=')
        if word.startswith('-') and name in options:
            options[name] = value if equals else ''.join(words[i + 1:i + 2])
    return options


def panel_url():
    scheme = 'https' if os.path.exists(PANEL + '/data/ssl.pl') else 'http'
    return '%s://127.0.0.1:%s' % (scheme, read(PANEL + '/data/port.pl') or '7800')


def same_panel(target):
    return target.rstrip('/').replace('//localhost:', '//127.0.0.1:') == panel_url()


def api_state():
    config = read_json(API)
    if not config.get('open'):
        return 'off'
    # Literal: aaPanel 6.8 no entiende comodines.
    return 'on' if '127.0.0.1' in allowed_ips(config) else 'not-allowed'


def allowed_ips(config):
    ips = config.get('limit_addr') or []
    ips = ips.split('\n') if isinstance(ips, str) else ips
    return [ip.strip() for ip in ips if ip.strip()]


def open_api():
    """Enciende la API y permite 127.0.0.1, sin quitar las demás IP.

    Si estaba apagada crea una clave: la anterior pudo filtrarse, y quizá por
    eso la apagaron. Si estaba encendida, la conserva.

    Equivale a hacerlo en Settings > API interface, con el mismo formato en
    todas las versiones de aaPanel.
    """
    config = read_json(API)
    if read(API) and not config:
        raise Problem('No se pudo leer la configuración de la API de aaPanel. Enciéndela en Settings > API interface.')
    ips = allowed_ips(config)
    config['limit_addr'] = ips if '127.0.0.1' in ips else ips + ['127.0.0.1']
    if not config.get('open') or not config.get('token'):
        key = ''.join(secrets.choice(string.ascii_letters + string.digits) for _ in range(32))
        config['token'] = hashlib.md5(key.encode()).hexdigest()
        # aaPanel la guarda así, y de aquí la toma su página de ajustes.
        config['token_crypt'] = key
    config['open'] = True
    # De una sola vez: si el panel lo lee a medias, borra el archivo.
    temporary = API + '.mictlan'
    fd = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, 'w') as f:
        json.dump(config, f)
    os.replace(temporary, API)


def saved_host():
    return read_json(CONFIG).get('host', '')


def save_host(host):
    config = read_json(CONFIG)
    config['host'] = host
    with open(CONFIG, 'w') as f:
        json.dump(config, f)


def clean_host(args):
    # Se suele pegar la dirección completa desde Cloudflare.
    host = re.sub(r'^\s*(https?://)?([^/\s]*).*$', r'\2', str(getattr(args, 'host', '')), flags=re.S).lower()
    if not HOST.match(host):
        raise Problem('Escribe el nombre completo, por ejemplo panel.tudominio.com.')
    return host


class mictlan_main:

    @admin_only
    def status(self, args):
        installed = os.path.exists(BIN) and os.path.exists(UNIT)
        options = unit_options()
        found = tunel.find(options['tunnel'])
        if found['hosts'] and not saved_host():
            save_host(found['hosts'][0])
        return {
            'installed': installed,
            'active': installed and run(['systemctl', 'is-active', '--quiet', SERVICE])[0] == 0,
            'version': run([BIN, 'version'])[1].strip() if installed else '',
            'error': read(HERE + '/error.log'),
            'owned': os.path.exists(HERE + '/instalado-por-mictlan'),
            'target': options['target'],
            'target_ok': same_panel(options['target']),
            'panel': panel_url(),
            'tunnel': options['tunnel'],
            'api': api_state(),
            'found': found,
            'host': saved_host(),
            'devices': program('devices') if installed else [],
        }

    @admin_only
    def devices(self, args):
        return program('devices')

    @admin_only
    def repair(self, args):
        installer('install')

    @admin_only
    def retarget(self, args):
        installer('retarget')

    @admin_only
    def set_host(self, args):
        host = clean_host(args)
        save_host(host)
        return host

    @admin_only
    def add_route(self, args):
        host = clean_host(args)
        try:
            copy = tunel.add_route(host, unit_options()['tunnel'],
                                   lambda: program('check', '-host', host)['ok'])
        except tunel.RouteError as e:
            raise Problem(str(e))
        save_host(host)
        public.WriteLog('Mictlan', 'Se agregó la ruta de la app en %s. Copia del archivo anterior: %s' % (host, copy))
        return {'host': host, 'copy': copy}

    @admin_only
    def enable_api(self, args):
        open_api()
        public.WriteLog('Mictlan', 'Se encendió la API de aaPanel para 127.0.0.1')
        return api_state()

    @admin_only
    def check(self, args):
        if not saved_host():
            raise Problem('Primero guarda la dirección del túnel.')
        return program('check', '-host', saved_host())

    @admin_only
    def pair(self, args):
        if not saved_host():
            raise Problem('Primero guarda la dirección del túnel.')
        lan = unit_options()['lan'].rpartition(':')[2]
        code = program('pair', '-host', saved_host(), '-lan-port', lan)
        public.WriteLog('Mictlan', 'Se creó un código para enlazar un teléfono')
        return code

    @admin_only
    def revoke(self, args):
        device = str(getattr(args, 'device', ''))
        if not re.match(r'^[A-Za-z0-9_-]{1,32}$', device):
            raise Problem('Ese teléfono no existe.')
        # Con "=": un id puede empezar con guion.
        left = program('devices', '-revoke=' + device)
        public.WriteLog('Mictlan', 'Se quitó el acceso a un teléfono')
        return left
