# coding: utf-8
"""La API de aaPanel: encenderla y permitirle la entrada a Mictlan.

Sin nada de aaPanel, para que install.sh también lo pueda ejecutar:
    python3 api.py allow /www/server/panel/config/api.json /var/lib/mictlan
"""
import hashlib
import json
import os
import re
import secrets
import string
import sys

LOCAL = '127.0.0.1'


class Unreadable(Exception):
    pass


def read(path):
    try:
        with open(path, encoding='utf-8') as f:
            return f.read().strip()
    except (IOError, OSError):
        return ''


def load(path):
    text = read(path)
    try:
        config = json.loads(text or '{}')
    except ValueError:
        config = None
    if not isinstance(config, dict) or (text and not config):
        raise Unreadable()
    return config


def allowed(config):
    ips = config.get('limit_addr') or []
    ips = ips.split('\n') if isinstance(ips, str) else ips
    return [ip.strip() for ip in ips if ip.strip()]


def source(state):
    """Dirección local que eligió Mictlan al azar. Ver server/source.go."""
    ip = read(state + '/source')
    return ip if re.match(r'^127(\.\d{1,3}){3}$', ip) else ''


def state_of(path):
    try:
        config = load(path)
    except Unreadable:
        return 'off'
    if not config.get('open'):
        return 'off'
    # Literal: aaPanel 6.8 no entiende comodines.
    return 'on' if LOCAL in allowed(config) else 'not-allowed'


def save(path, config, state):
    ips = allowed(config)
    config['limit_addr'] = ips + [ip for ip in (LOCAL, source(state)) if ip and ip not in ips]
    write(path, config)


def write(path, config):
    # De una sola vez: si el panel lo lee a medias, borra el archivo.
    temporary = path + '.mictlan'
    fd = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, 'w') as f:
        json.dump(config, f)
    os.replace(temporary, path)


def turn_on(path, state):
    """Enciende la API y permite a Mictlan, sin quitar las demás IP.

    Si estaba apagada crea una clave: la anterior pudo filtrarse, y quizá por
    eso la apagaron. Si estaba encendida, la conserva.

    Equivale a hacerlo en Settings > API interface, con el mismo formato en
    todas las versiones de aaPanel.
    """
    config = load(path)
    if not config.get('open') or not config.get('token'):
        key = ''.join(secrets.choice(string.ascii_letters + string.digits) for _ in range(32))
        config['token'] = hashlib.md5(key.encode()).hexdigest()
        # aaPanel la guarda así, y de aquí la toma su página de ajustes.
        config['token_crypt'] = key
    config['open'] = True
    save(path, config, state)


def allow_source(path, state):
    """Agrega la dirección de Mictlan solo si ya tenía permiso de entrar."""
    if not source(state) or state_of(path) != 'on':
        return
    config = load(path)
    if source(state) not in allowed(config):
        save(path, config, state)


def drop_source(path, state):
    """Al desinstalar: esa dirección ya no la usa nadie."""
    ip = source(state)
    config = load(path)
    if ip and ip in allowed(config):
        os.remove(state + '/source')
        config['limit_addr'] = [other for other in allowed(config) if other != ip]
        write(path, config)


if __name__ == '__main__':
    {'allow': allow_source, 'drop': drop_source}[sys.argv[1]](sys.argv[2], sys.argv[3])
