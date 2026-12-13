"""Local stand-in for Supabase: serves the page and turns POST /rest/v1/rpc/<fn> into a psql call
against a throwaway Postgres. Only for testing on this Mac."""
import json, os, re, subprocess, sys
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PSQL = sys.argv[1:]  # psql command + connection args
PORT = int(os.environ.get('PORT', '8765'))

class H(SimpleHTTPRequestHandler):
    def __init__(self, *a, **k): super().__init__(*a, directory=ROOT, **k)
    def log_message(self, *a): pass
    def do_GET(self):
        if self.path.split('?')[0] == '/config.js':
            body = f"window.ONSKE_CONFIG = {{ url: 'http://localhost:{PORT}', anonKey: 'test' }};".encode()
            self.send_response(200); self.send_header('Content-Type', 'text/javascript'); self.end_headers(); self.wfile.write(body); return
        super().do_GET()
    def do_POST(self):
        m = re.fullmatch(r'/rest/v1/rpc/(wish_[a-z_]+)', self.path)
        if not m: self.send_error(404); return
        args = json.loads(self.rfile.read(int(self.headers['Content-Length'])) or b'{}')
        sets, parts = [], []
        for i, (k, v) in enumerate(args.items()):
            if not re.fullmatch(r'p_[a-z_]+', k): self.send_error(400); return
            if v is None: parts.append(f'{k} => NULL'); continue
            sets.append((f'v{i}', str(v).lower() if isinstance(v, bool) else str(v)))
            parts.append(f"{k} => :'v{i}'")
        script = '\\set VERBOSITY verbose\nset role anon;\n' + f"select {m.group(1)}({', '.join(parts)})::text;\n"
        cmd = PSQL + ['-At', '-v', 'ON_ERROR_STOP=1'] + [x for n, val in sets for x in ('-v', f'{n}={val}')] + ['-f', '-']
        r = subprocess.run(cmd, input=script, capture_output=True, text=True)
        if r.returncode == 0:
            out = r.stdout.strip().splitlines()[-1]; code = 200
        else:
            msg = re.search(r'ERROR:\s+(?:([0-9A-Z]{5}):\s+)?(.*)', r.stderr)
            code = 403 if msg and msg.group(1) == '28000' else 400
            out = json.dumps({'code': (msg.group(1) if msg else None) or 'P0001', 'message': msg.group(2) if msg else r.stderr})
        b = out.encode()
        self.send_response(code); self.send_header('Content-Type', 'application/json'); self.end_headers(); self.wfile.write(b)

ThreadingHTTPServer(('127.0.0.1', PORT), H).serve_forever()
