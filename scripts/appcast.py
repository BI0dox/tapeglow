#!/usr/bin/env python3
"""Signs a zipped app and writes the update feed that Sparkle reads.

appcast.py public-key                       prints the public key for Info.plist
appcast.py feed <zip> <download URL> <out>  signs the zip and writes the feed

The private key is read from SPARKLE_PRIVATE_KEY: 32 random bytes in Base64. It is never written to disk or printed.
Needs OpenSSL 3; set OPENSSL to choose the program.
"""
import base64
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import zipfile
from email.utils import formatdate
from pathlib import Path
from xml.sax.saxutils import escape, quoteattr


def openssl(*arguments, key=None):
    program = os.environ.get("OPENSSL", "openssl")
    result = subprocess.run([program, *arguments], input=key, capture_output=True)
    if result.returncode:
        sys.exit(f"openssl {arguments[0]} failed")  # no details, they could contain the key
    return result.stdout


def private_key():
    try:
        seed = base64.b64decode("".join(os.environ.get("SPARKLE_PRIVATE_KEY", "").split()), validate=True)
    except ValueError:
        seed = b""
    if len(seed) != 32:
        sys.exit("SPARKLE_PRIVATE_KEY is missing or is not 32 bytes in Base64")
    return bytes.fromhex("302e020100300506032b657004220420") + seed  # PKCS #8 header for Ed25519


def public_key(key):
    return base64.b64encode(openssl("pkey", "-inform", "DER", "-pubout", "-outform", "DER", key=key)[-32:]).decode()


def app_info(archive):
    with zipfile.ZipFile(archive) as file:
        [name] = [n for n in file.namelist() if re.fullmatch(r"[^/]+\.app/Contents/Info\.plist", n)]
        return plistlib.loads(file.read(name))


def feed(archive, url, output):
    key, info = private_key(), app_info(archive)
    if info.get("SUPublicEDKey") != public_key(key):
        sys.exit("The private key does not belong to SUPublicEDKey in the app. Nobody could install this update.")
    with tempfile.TemporaryDirectory() as folder:
        signature = Path(folder, "signature")
        openssl("pkeyutl", "-sign", "-rawin", "-in", archive, "-inkey", "/dev/stdin", "-keyform", "DER",
                "-out", str(signature), key=key)
        signed = base64.b64encode(signature.read_bytes()).decode()
    version = info["CFBundleShortVersionString"]
    Path(output).write_text(f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Tapeglow</title>
    <item>
      <title>Tapeglow {escape(version)}</title>
      <pubDate>{formatdate()}</pubDate>
      <sparkle:version>{escape(info["CFBundleVersion"])}</sparkle:version>
      <sparkle:shortVersionString>{escape(version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{escape(info["LSMinimumSystemVersion"])}</sparkle:minimumSystemVersion>
      <enclosure url={quoteattr(url)} length="{Path(archive).stat().st_size}" type="application/octet-stream"
                 sparkle:edSignature="{signed}"/>
    </item>
  </channel>
</rss>
""")


if sys.argv[1:] == ["public-key"]:
    print(public_key(private_key()))
elif len(sys.argv) == 5 and sys.argv[1] == "feed":
    feed(*sys.argv[2:])
else:
    sys.exit(__doc__)
