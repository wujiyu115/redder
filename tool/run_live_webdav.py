"""Run from the repo root with Python 3.11+, WsgiDAV 4.4.1 and cheroot 11.1.2."""

import hashlib
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile
import threading

from cheroot.ssl.builtin import BuiltinSSLAdapter
from cheroot.wsgi import Server
from wsgidav.fs_dav_provider import FileResource, FilesystemProvider
from wsgidav.wsgidav_app import WsgiDAVApp


# WsgiDAV's default inode/second/size tag can miss same-size rapid edits.
class ContentFile(FileResource):
    def get_etag(self):
        with self.get_content() as stream:
            return hashlib.file_digest(stream, 'sha256').hexdigest()


class ContentProvider(FilesystemProvider):
    def get_resource_inst(self, path, environ):
        resource = super().get_resource_inst(path, environ)
        if isinstance(resource, FileResource):
            return ContentFile(path, environ, self._loc_to_file_path(path, environ))
        return resource


def run(root):
    cert, key = root / 'cert.pem', root / 'key.pem'
    subprocess.run([
        'openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1',
        '-subj', '/CN=127.0.0.1', '-addext', 'subjectAltName=IP:127.0.0.1',
        '-out', cert, '-keyout', key,
    ], check=True, stderr=subprocess.PIPE)
    providers, users, accounts = {}, {}, []
    for share in ('a', 'b'):
        directory = root / share
        directory.mkdir()
        username, password = secrets.token_hex(12), secrets.token_hex(24)
        providers['/' + share] = ContentProvider(str(directory))
        users['/' + share] = {username: {'password': password}}
        accounts.append(dict(share=share, username=username, password=password))
    app = WsgiDAVApp({
        'provider_mapping': providers,
        'http_authenticator': {'accept_basic': True, 'accept_digest': False,
                               'default_to_digest': False},
        'simple_dc': {'user_mapping': users},
        'verbose': 0,
    })
    server = Server(('127.0.0.1', 0), app)
    server.ssl_adapter = BuiltinSSLAdapter(str(cert), str(key))
    server.prepare()
    thread = threading.Thread(target=server.serve)
    thread.start()
    try:
        (root / 'fixture.json').write_text(json.dumps({
            'port': server.bind_addr[1], 'accounts': accounts,
        }))
        return subprocess.call([
            'flutter', 'test', '--no-pub', '-r', 'expanded',
            'tool/live_webdav_test.dart', *sys.argv[1:],
        ], env={**os.environ, 'REDDER_TEST_DAV': str(root)})
    finally:
        server.stop()
        thread.join()


if __name__ == '__main__':
    with tempfile.TemporaryDirectory(prefix='redder-dav-', dir='/tmp') as tmp:
        sys.exit(run(Path(tmp)))
