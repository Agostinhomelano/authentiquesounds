"""Ouvre le site dans le navigateur de ce PC : http://localhost:8080

    python tool/build_web.py
    python tool/web.py

Les appels à /api/ vont à Django, lancé à côté. Rien n'est ouvert aux autres appareils.
"""

import http.server
import shutil
import urllib.error
import urllib.request
from functools import partial
from pathlib import Path

DJANGO = "http://127.0.0.1:8000"
SITE = Path(__file__).resolve().parent.parent / "build/site"
SKIPPED = {"host", "connection", "transfer-encoding", "content-length", "date", "server"}


class Site(http.server.SimpleHTTPRequestHandler):
    extensions_map = {
        **http.server.SimpleHTTPRequestHandler.extensions_map,
        ".js": "text/javascript",
        ".wasm": "application/wasm",
    }

    def end_headers(self):
        if not self.path.startswith("/api/"):
            # Toujours demander s'il y a une version plus récente.
            self.send_header("Cache-Control", "no-cache")
        super().end_headers()

    def do_GET(self):
        if self.path.startswith("/api/"):
            self.relay()
        else:
            super().do_GET()

    def relay(self):
        if not self.path.startswith("/api/"):
            return self.send_error(404)
        size = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(size) if size else None
        headers = {k: v for k, v in self.headers.items() if k.lower() not in SKIPPED}
        # L'adresse commence toujours par http://127.0.0.1:8000.
        request = urllib.request.Request(  # noqa: S310
            DJANGO + self.path, body, headers, method=self.command
        )
        try:
            reply = urllib.request.urlopen(request, timeout=60)  # noqa: S310
        except urllib.error.HTTPError as error:
            reply = error
        except OSError:
            return self.send_error(503)
        with reply:
            self.send_response(reply.status)
            for name, value in reply.headers.items():
                if name.lower() not in SKIPPED - {"content-length"}:
                    self.send_header(name, value)
            self.end_headers()
            try:
                shutil.copyfileobj(reply, self.wfile, 1 << 16)
            except OSError:
                pass  # le navigateur a changé de chant

    do_POST = do_PATCH = do_PUT = do_DELETE = relay

    def log_message(self, *_):
        pass


if __name__ == "__main__":
    handler = partial(Site, directory=str(SITE))
    http.server.ThreadingHTTPServer(("127.0.0.1", 8080), handler).serve_forever()
