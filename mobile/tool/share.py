"""Relie les téléphones du même réseau à Django, qui reste fermé sur le PC.

    python tool/share.py 10.176.12.116

L'adresse donne le nom du certificat ; le PC répond sur tous ses réseaux.
Tout passe chiffré sur le port 8090. Le certificat vient de `manage.py make_certificate`.
Une version de l'application d'avant le chiffrement n'a droit, en clair, qu'à sa mise à
jour ; `--old` lui laisse tout, le temps que chacun l'installe.
"""

import http.server
import shutil
import socket
import ssl
import sys
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
DJANGO = "http://127.0.0.1:8000"
PORT = 8090
SENT = {"content-type", "authorization", "accept", "idempotency-key", "range", "if-range"}
RETURNED = (
    "Content-Type",
    "Content-Length",
    "Content-Range",
    "Accept-Ranges",
    "ETag",
    "Cache-Control",
)
APP = "/api/v1/app/file/"
IN_CLEAR = {"/api/v1/app/latest/", APP}
# Ce qu'on tape sur un nouveau téléphone : http://10.176.12.116:8090
PAGE = f"""<!doctype html><html lang="fr"><meta charset="utf-8">
<meta name="viewport" content="width=device-width"><title>Authentic Sounds</title>
<style>body{{background:#17110e;color:#fbf1e6;font:18px system-ui;text-align:center;padding:18vh 24px}}
a{{display:block;max-width:320px;margin:32px auto;padding:18px;border-radius:14px;
background:#f39a32;color:#17110e;font-weight:700;text-decoration:none}}p{{color:#cdb6a3}}</style>
<h1>Authentic Sounds</h1><a href="{APP}">Télécharger l’application</a>
<p>Pour Android. Ouvre ensuite le fichier, puis touche Installer.</p></html>"""


class Relay(http.server.BaseHTTPRequestHandler):
    timeout = 60
    tls: ssl.SSLContext
    old_allowed = False

    def setup(self):
        # Une liaison chiffrée commence toujours par l'octet 22.
        self.request.settimeout(self.timeout)
        self.secure = self.request.recv(1, socket.MSG_PEEK) == b"\x16"
        if self.secure:
            self.request = self.tls.wrap_socket(self.request, server_side=True)
        super().setup()

    def finish(self):
        super().finish()
        if self.secure:
            self.request.close()  # la bibliothèque ne ferme que la liaison d'origine

    def answer(self, status, text, kind="application/json"):
        data = text.encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def relay(self):
        path = self.path.split("?")[0]
        if self.command == "GET" and path.rstrip("/") in ("", APP.rstrip("/")) and path != APP:
            return self.answer(200, PAGE, "text/html; charset=utf-8")
        if not path.startswith("/api/v1/"):
            return self.answer(404, "{}")
        if not self.secure and not self.old_allowed and path not in IN_CLEAR:
            return self.answer(426, '{"detail": "Mets l’application à jour pour continuer."}')
        size = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(size) if size else None
        headers = {k: v for k, v in self.headers.items() if k.lower() in SENT}
        request = urllib.request.Request(DJANGO + self.path, body, headers, method=self.command)
        try:
            reply = urllib.request.urlopen(request, timeout=20)
        except urllib.error.HTTPError as error:
            reply = error
        except OSError:
            return self.answer(503, '{"detail": "Service momentanément indisponible."}')
        with reply:
            self.send_response(reply.status)
            for name in RETURNED:
                if reply.headers.get(name):
                    self.send_header(name, reply.headers[name])
            if path == APP:
                self.send_header(
                    "Content-Disposition", 'attachment; filename="authentic-sounds.apk"'
                )
            self.end_headers()
            shutil.copyfileobj(reply, self.wfile, 1 << 16)

    do_GET = do_POST = do_PATCH = do_PUT = do_DELETE = relay

    def log_message(self, _, *values):
        line = "chiffré" if self.secure else "EN CLAIR"
        status = values[1] if len(values) > 1 else ""
        print(self.client_address[0], line, self.command, self.path.split("?")[0], status, flush=True)


class Server(http.server.ThreadingHTTPServer):
    def handle_error(self, request, client_address):
        error = sys.exc_info()[1]
        # Le téléphone a coupé, ou n'a pas accepté la liaison : rien de grave ici.
        if not isinstance(error, OSError):
            super().handle_error(request, client_address)


def serve(certificate_name, port=PORT, old_allowed=False, certificate=None):
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.minimum_version = ssl.TLSVersion.TLSv1_2
    tls.load_cert_chain(certificate or ROOT / "backend/.secrets/tls" / f"{certificate_name}.pem")
    handler = type("Handler", (Relay,), {"tls": tls, "old_allowed": old_allowed})
    return Server(("", port), handler)


if __name__ == "__main__":
    serve(sys.argv[1], old_allowed="--old" in sys.argv).serve_forever()
