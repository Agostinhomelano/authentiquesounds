"""Vrais petits fichiers, fabriqués à la demande."""

import io
import struct
import wave

from django.core.files.uploadedfile import SimpleUploadedFile
from PIL import Image
from pypdf import PdfWriter


def pdf(pages=1, width=200, password=None):
    writer, out = PdfWriter(), io.BytesIO()
    for _ in range(pages):
        writer.add_blank_page(width, 300)
    if password:
        writer.encrypt(password, algorithm="RC4-128")
    writer.write(out)
    return out.getvalue()


def image(fmt="PNG", color="white", size=(40, 60)):
    out = io.BytesIO()
    Image.new("RGB", size, color).save(out, fmt)
    return out.getvalue()


def wav(seconds=1, level=0):
    out = io.BytesIO()
    with wave.open(out, "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(8000)
        f.writeframes(struct.pack("<h", level) * 8000 * seconds)
    return out.getvalue()


def mp3(frames=80):
    # Trames MPEG-1 couche III, 128 kbit/s, 44,1 kHz : 417 octets et 26 ms chacune.
    return (b"\xff\xfb\x90\x00" + bytes(413)) * frames


def m4a(seconds=2):
    def atom(name, *content):
        data = b"".join(content)
        return struct.pack(">I4s", len(data) + 8, name) + data

    header = atom(b"mdhd", bytes(12), struct.pack(">II", 1000, seconds * 1000), bytes(4))
    handler = atom(b"hdlr", bytes(8), b"soun", bytes(13))
    track = atom(b"trak", atom(b"mdia", header, handler))
    return atom(b"ftyp", b"M4A ", bytes(4), b"M4A ") + atom(b"moov", track)


def upload(content, name="fichier.bin"):
    return SimpleUploadedFile(name, content, "application/octet-stream")
