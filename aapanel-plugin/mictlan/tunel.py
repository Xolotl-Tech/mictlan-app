# coding: utf-8
"""Encuentra el túnel de Cloudflare de este servidor y su ruta a Mictlan.

Le pregunta a cloudflared qué configuración está usando, que es lo único que
sirve igual si el túnel se administra con un archivo o desde Cloudflare. Solo
lee, salvo add_route, que la persona confirma antes en la pantalla.
"""
import json
import os
import re
import shutil
import subprocess
import time
from urllib.request import ProxyHandler, build_opener

try:
    import yaml
except ImportError:
    yaml = None  # sin él no se ofrece agregar la ruta

PATH = '/_mictlan/tunnel'
PATTERN = '^/_mictlan/tunnel$'
FOLDERS = ('~/.cloudflared', '~/.cloudflare-warp', '~/cloudflare-warp', '/etc/cloudflared', '/usr/local/etc/cloudflared')
NAME = re.compile(r'^(?=.{4,253}$)([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]*[a-z0-9]$')


class RouteError(Exception):
    pass


def read(path):
    try:
        with open(path, 'rb') as f:
            return f.read().decode('utf-8', 'replace')
    except (IOError, OSError):
        return ''


def processes():
    """Los cloudflared que corren aquí. inside: en la red de un contenedor."""
    found = []
    for pid in os.listdir('/proc'):
        if not pid.isdigit() or read('/proc/%s/comm' % pid).strip() != 'cloudflared':
            continue
        try:
            inside = os.readlink('/proc/%s/ns/net' % pid) != os.readlink('/proc/self/ns/net')
        except OSError:
            inside = True
        found.append({'pid': pid, 'inside': inside})
    return found


def own_unit(pid):
    """El servicio de systemd al que pertenece, o ''."""
    for line in read('/proc/%s/cgroup' % pid).splitlines():
        last = line.rpartition('/')[2]
        if '/system.slice/' in line and re.match(r'^[A-Za-z0-9_.@-]+\.service$', last):
            return last
    return ''


def ports(pid):
    """Puertos en que escucha; uno de ellos es el de sus métricas."""
    inodes = set()
    try:
        for fd in os.listdir('/proc/%s/fd' % pid):
            try:
                link = os.readlink('/proc/%s/fd/%s' % (pid, fd))
            except OSError:
                continue
            if link.startswith('socket:['):
                inodes.add(link[8:-1])
    except OSError:
        return []
    found = []
    for table in ('tcp', 'tcp6'):
        for line in read('/proc/%s/net/%s' % (pid, table)).splitlines()[1:]:
            word = line.split()
            if len(word) > 9 and word[3] == '0A' and word[9] in inodes:
                found.append(int(word[1].rpartition(':')[2], 16))
    return found


def running_config(pid):
    """La configuración en uso, o None si no se puede saber."""
    opener = build_opener(ProxyHandler({}))
    for port in ports(pid):
        try:
            answer = opener.open('http://127.0.0.1:%d/config' % port, timeout=3)
            data = json.loads(answer.read(1 << 20).decode('utf-8'))
            if isinstance(data['config']['ingress'], list):
                return data
        except Exception:  # otro puerto suyo, o una versión sin /config
            continue
    return None


def matches(rule, host, path):
    name = rule.get('hostname') or '*'
    if name != '*' and name != host and not (name.startswith('*.') and host.endswith(name[1:])):
        return False
    try:
        return not rule.get('path') or re.search(rule['path'], path) is not None
    except re.error:
        return False


def service_for(rules, host):
    """A dónde manda cloudflared la entrada de Mictlan en ese nombre."""
    for rule in rules:
        if matches(rule, host, PATH):
            return str(rule.get('service') or '')
    return ''


def is_ours(service, tunnel):
    return service.rstrip('/').replace('//localhost:', '//127.0.0.1:') == 'http://' + tunnel


def names(rules):
    out = []
    for rule in rules:
        name = str(rule.get('hostname') or '').lower()
        if NAME.match(name) and name not in out:
            out.append(name)
    return out


def find(tunnel):
    """Qué hay en este servidor.

    kind: 'none' sin cloudflared, 'stopped' instalado y apagado, 'unknown' no
    deja ver su configuración, 'remote' se administra desde Cloudflare y
    'local' con un archivo en este servidor.
    """
    result = {'kind': 'none', 'hosts': [], 'options': [], 'rule': ''}
    running = processes()
    if not running:
        if shutil.which('cloudflared') or any(os.path.exists(p) for p in ('/usr/local/bin/cloudflared', '/usr/bin/cloudflared')):
            result['kind'] = 'stopped'
        return result
    result['kind'] = 'unknown'
    for process in running:
        data = None if process['inside'] else running_config(process['pid'])
        if data is None:
            continue
        rules = data['config']['ingress']
        local = data.get('version', -1) < 0 and not uses_token(process['pid'])
        if result['kind'] == 'unknown' or local:
            result['kind'] = 'local' if local else 'remote'
        for name in names(rules):
            if is_ours(service_for(rules, name), tunnel) and name not in result['hosts']:
                result['hosts'].append(name)
    if result['kind'] == 'local' and not result['hosts']:
        try:
            result['options'] = editable()['names']
        except RouteError:
            pass
        result['rule'] = '\n'.join(rule_lines('panel.tudominio.com', tunnel, '  '))
    return result


def uses_token(pid):
    words = read('/proc/%s/cmdline' % pid).split('\0')
    return (any(re.match(r'^--?token(-file)?(=|$)', w) for w in words)
            or any(v.startswith('TUNNEL_TOKEN') for v in read('/proc/%s/environ' % pid).split('\0')))


def config_path(pid):
    words = read('/proc/%s/cmdline' % pid).split('\0')
    for i, word in enumerate(words):
        name, equals, value = word.partition('=')
        if name in ('--config', '-config'):
            value = value if equals else ''.join(words[i + 1:i + 2])
            return os.path.realpath(value) if value.startswith('/') else ''
    home = '/root'
    for value in read('/proc/%s/environ' % pid).split('\0'):
        if value.startswith('TUNNEL_CONFIG='):
            return ''
        if value.startswith('HOME='):
            home = value[5:]
    for folder in FOLDERS:
        for name in ('config.yml', 'config.yaml'):
            path = folder.replace('~', home) + '/' + name
            if os.path.isfile(path):
                return os.path.realpath(path)
    return ''


def shape(rules):
    return [((r.get('hostname') or ''), (r.get('path') or ''), str(r.get('service') or '').rstrip('/')) for r in rules]


def editable():
    """Lo necesario para agregar la ruta, solo si todo es inequívoco."""
    running = processes()
    if yaml is None or len(running) != 1 or running[0]['inside']:
        raise RouteError('No se puede agregar sola en este servidor.')
    pid = running[0]['pid']
    unit, path, data = own_unit(pid), config_path(pid), running_config(pid)
    if not unit or not path or data is None or data.get('version', -1) >= 0 or uses_token(pid):
        raise RouteError('No se puede agregar sola en este servidor.')
    # Sin conexión con Cloudflare no se podría comprobar la ruta nueva.
    if not run(['systemctl', 'is-active', '--quiet', unit]):
        raise RouteError('cloudflared no está conectado. Revísalo primero.')
    text = read(path)
    try:
        rules = yaml.safe_load(text)['ingress']
        same = shape(rules) == shape(data['config']['ingress'])
    except Exception:
        same = False
    # Si alguien cambió el archivo sin reiniciar cloudflared, reiniciarlo aquí
    # estrenaría también esos cambios.
    if not same:
        raise RouteError('El archivo de cloudflared tiene cambios que todavía no se aplican. Revísalos primero.')
    return {'pid': pid, 'unit': unit, 'path': path, 'text': text, 'rules': rules,
            'names': names(rules), 'program': os.path.realpath('/proc/%s/exe' % pid)}


def rule_lines(host, tunnel, indent):
    return [indent + '# Mictlan: entrada de la app',
            indent + '- hostname: ' + host,
            indent + '  path: ' + PATTERN,
            indent + '  service: http://' + tunnel]


def insert(text, host, tunnel):
    """El archivo con la ruta primero, sin tocar nada más.

    Se inserta como texto para conservar comentarios y formato, y se comprueba
    que al leerlo solo haya cambiado eso.
    """
    before = yaml.safe_load(text)
    node = yaml.compose(text, Loader=yaml.SafeLoader)
    ingress = [value for key, value in node.value if key.value == 'ingress'][0]
    if not isinstance(ingress, yaml.SequenceNode) or ingress.flow_style:
        raise RouteError('El archivo de cloudflared tiene un formato que no sé cambiar.')
    lines = text.splitlines(True)
    at, indent = ingress.start_mark.line, ingress.start_mark.column
    end = '\r\n' if lines[at].endswith('\r\n') else '\n'
    lines[at:at] = [line + end for line in rule_lines(host, tunnel, ' ' * indent)]
    after = ''.join(lines)
    expected = dict(before)
    expected['ingress'] = [{'hostname': host, 'path': PATTERN, 'service': 'http://' + tunnel}] + before['ingress']
    if yaml.safe_load(after) != expected:
        raise RouteError('El archivo de cloudflared tiene un formato que no sé cambiar.')
    return after


def run(command, timeout=60):
    try:
        p = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           stdin=subprocess.DEVNULL, timeout=timeout)
    except (OSError, subprocess.TimeoutExpired):
        return False
    return p.returncode == 0


def write(path, text, like):
    """De una sola vez y con el dueño y los permisos que ya tenía."""
    info = os.stat(like)
    temporary = path + '.mictlan-nuevo'
    fd = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, 'wb') as f:
        f.write(text.encode('utf-8'))
        f.flush()
        os.fsync(f.fileno())
    os.chown(temporary, info.st_uid, info.st_gid)
    os.chmod(temporary, info.st_mode & 0o7777)
    os.replace(temporary, path)


def add_route(host, tunnel, works, wait=45):
    """Agrega la ruta y reinicia cloudflared. Si no funciona, deja todo igual.

    works() dice si la dirección ya llega a este servidor.
    """
    plan = editable()
    if host not in plan['names']:
        raise RouteError('Esa dirección no está en tu túnel.')
    path, text = plan['path'], insert(plan['text'], host, tunnel)
    if '\ufffd' in text:
        raise RouteError('El archivo de cloudflared tiene un formato que no sé cambiar.')

    trial = path + '.mictlan-prueba'
    write(trial, text, path)
    try:
        if not run([plan['program'], 'tunnel', '--config', trial, 'ingress', 'validate']):
            raise RouteError('cloudflared no aceptó la ruta nueva. No se cambió nada.')
    finally:
        os.remove(trial)

    copy = '%s.mictlan-%s' % (path, time.strftime('%Y%m%d-%H%M%S'))
    write(copy, plan['text'], path)
    write(path, text, copy)
    ok = run(['systemctl', 'restart', plan['unit']])
    end = time.time() + wait
    while ok and not works():
        if time.time() > end:
            ok = False
        time.sleep(2)
    if ok:
        return copy
    write(path, plan['text'], copy)
    if not run(['systemctl', 'restart', plan['unit']]):
        raise RouteError('Se quitó la ruta, pero %s no volvió a arrancar. Revísalo ya: tus sitios dependen de él. '
                         'La copia de tu archivo está en %s.' % (plan['unit'], copy))
    os.remove(copy)
    raise RouteError('La ruta no funcionó con %s, así que se quitó y tu túnel quedó como estaba. '
                     'Puede que esa dirección tenga Cloudflare Access o verificación de bots.' % host)
