"""Verify Android VPN traffic on a disposable emulator using loopback-only VLESS/Naive fixtures."""
import argparse
import base64
from contextlib import ExitStack
import http.server
import json
from pathlib import Path
import secrets
import socket
import subprocess
import tempfile
import threading
import time


def serve(stack, port, handler):
    server = http.server.ThreadingHTTPServer(('127.0.0.1', port), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    stack.callback(server.server_close)
    stack.callback(server.shutdown)
    return server.server_port


def verify(args):
    if not args.device.startswith('emulator-'):
        raise ValueError('Use a disposable Android emulator with VPN consent for this test.')
    adb = [args.adb, '-s', args.device]
    marker = secrets.token_hex(32).encode()
    class Origin(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            self.send_response(200)
            self.send_header('Content-Length', str(len(marker)))
            self.end_headers()
            self.wfile.write(marker)

    class Control(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path != '/verify':
                self.send_error(404)
                return
            # Keep stdin open until the HTTP/2 proxy has returned the response.
            cmd = adb + ['shell', '-T', 'toybox', 'nc', '-w', '5', '203.0.113.42', '80']
            with subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as probe:
                try:
                    probe.stdin.write(b'GET / HTTP/1.0\r\nHost: fixture\r\n\r\n')
                    probe.stdin.flush()
                    time.sleep(1)
                    response, _ = probe.communicate(timeout=8)
                finally:
                    if probe.poll() is None:
                        probe.kill()
            if marker not in response:
                self.send_error(502)
                return
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b'EXTERNAL_TRAFFIC_OK')

    with ExitStack() as stack:
        root = Path(stack.enter_context(tempfile.TemporaryDirectory()))
        cert, key = root / 'cert.pem', root / 'key.pem'
        subprocess.run([args.openssl, 'req', '-new', '-x509', '-newkey', 'rsa:2048', '-nodes',
                        '-days', '2', '-keyout', str(key), '-out', str(cert), '-subj', '/CN=relink.test',
                        '-addext', 'subjectAltName=DNS:relink.test'], check=True, capture_output=True)
        port = serve(stack, 0, Origin)
        serve(stack, 43483, Control)
        config = {
            'inbounds': [
                {'type':'vless', 'listen':'127.0.0.1', 'listen_port':43481,
                 'users':[{'uuid':'aaaa1111-1234-4321-8123-001122334455'}]},
                {'type':'naive', 'listen':'127.0.0.1', 'listen_port':43482,
                 'users':[{'username':'fixture', 'password':'fixture-pass'}],
                 'tls':{'enabled':True, 'certificate_path':str(cert), 'key_path':str(key)}},
            ],
            'outbounds':[{'type':'direct','tag':'local'}],
            'route':{'rules':[{'ip_cidr':['203.0.113.42/32'], 'action':'route','outbound':'local',
                               'override_address':'127.0.0.1','override_port':port}, {'action':'reject'}]},
        }
        cfg = root / 'server.json'
        cfg.write_text(json.dumps(config))
        with subprocess.Popen([args.sing_box, 'run', '-c', str(cfg)], stdout=subprocess.DEVNULL) as server:
            try:
                for _ in range(60):
                    if server.poll() is not None:
                        raise RuntimeError('Test server failed to start')
                    try:
                        with socket.create_connection(('127.0.0.1',43481),timeout=.2):
                            break
                    except OSError:
                        time.sleep(.1)
                token=base64.b64encode(cert.read_bytes()).decode()
                subprocess.run([args.flutter, 'test', 'integration_test/android_vpn_test.dart', '-d', args.device,
                                '--reporter', 'expanded', '--dart-define=RELINK_VPN_TEST_CERT='+token],
                               cwd=Path(__file__).resolve().parents[1],check=True)
            finally:
                server.terminate()


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('device')
    parser.add_argument('--adb', default='adb')
    parser.add_argument('--sing-box', default='sing-box')
    parser.add_argument('--openssl', default='openssl')
    parser.add_argument('--flutter', default='flutter')
    verify(parser.parse_args())
