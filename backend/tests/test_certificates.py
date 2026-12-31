import socket
import ssl
import threading

import pytest

from config.certificates import make_certificate


def _call(server_file, trusted, address):
    """Ouvre une vraie liaison chiffrée, et rend ce que le serveur a envoyé."""
    server = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    server.load_cert_chain(server_file)
    ours, theirs = socket.socketpair()

    def answer():
        try:
            with server.wrap_socket(theirs, server_side=True) as line:
                line.sendall(b"bonjour")
        except OSError:
            pass  # refusé par le client

    worker = threading.Thread(target=answer)
    worker.start()
    try:
        client = ssl.create_default_context(cafile=trusted)
        with client.wrap_socket(ours, server_hostname=address) as line:
            return line.recv(20)
    finally:
        ours.close()
        worker.join(5)


def test_only_our_server_is_accepted(tmp_path):
    ours = make_certificate(tmp_path / "a", "10.0.0.5")
    other = make_certificate(tmp_path / "b", "10.0.0.5")
    trusted = tmp_path / "a" / "authority.pem"
    assert _call(ours, trusted, "10.0.0.5") == b"bonjour"
    with pytest.raises(ssl.SSLCertVerificationError):  # une autre autorité
        _call(other, trusted, "10.0.0.5")
    with pytest.raises(ssl.SSLCertVerificationError):  # une autre adresse
        _call(ours, trusted, "10.0.0.6")


def test_one_certificate_serves_several_networks(tmp_path):
    file = make_certificate(tmp_path, "10.0.0.5", "192.168.1.2")
    assert file.name == "10.0.0.5.pem"
    for address in ("10.0.0.5", "192.168.1.2"):
        assert _call(file, tmp_path / "authority.pem", address) == b"bonjour"


def test_the_authority_stays_when_the_address_changes(tmp_path):
    make_certificate(tmp_path, "10.0.0.5")
    before = (tmp_path / "authority.pem").read_bytes()
    moved = make_certificate(tmp_path, "10.0.0.9")
    assert (tmp_path / "authority.pem").read_bytes() == before
    assert _call(moved, tmp_path / "authority.pem", "10.0.0.9") == b"bonjour"
