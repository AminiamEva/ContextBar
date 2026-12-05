"""Exercise the packaged native host with the Edge framing protocol."""
import base64
import hashlib
import json
from pathlib import Path
import struct
import subprocess
import sys
import uuid

bundle = Path(sys.argv[1])
manifest = json.loads((bundle / "Contents/Resources/EdgeMedia/manifest.json").read_text())
digest = hashlib.sha256(base64.b64decode(manifest["key"])).hexdigest()[:32]
extension_id = "".join(chr(ord("a") + int(digit, 16)) for digit in digest)
host = bundle / "Contents/MacOS/ContextBar"
origin = f"chrome-extension://{extension_id}/"
cache = Path.home() / "Library/Caches/io.github.aminiameva.contextbar/Browser Media"
playback = cache / "playback.json"
seek = cache / "seek.json"
saved = {path: path.read_bytes() for path in (playback, seek) if path.is_file()}
token = str(uuid.uuid4())
report = {"token": token, "position": 45, "duration": 180, "paused": False}


def request(payload):
    message = json.dumps(payload).encode()
    result = subprocess.run(
        [host, origin],
        input=struct.pack("<I", len(message)) + message,
        capture_output=True,
        check=True,
        timeout=8,
    ).stdout
    size, = struct.unpack("<I", result[:4])
    assert len(result) == size + 4
    return json.loads(result[4:])


try:
    assert not request(report).get("command")
    snapshot = json.loads(playback.read_text())
    assert snapshot["report"] == report
    # The host timestamps both media files with system uptime.
    command = {"id": str(uuid.uuid4()), "token": token, "fraction": 0.75,
               "updated": snapshot["updated"]}
    seek.write_text(json.dumps(command))
    assert request(report)["command"] == command
    assert not request(dict(report, token=str(uuid.uuid4()))).get("command")
    seek.write_text(json.dumps(dict(command, updated=snapshot["updated"] - 6)))
    assert not request(report).get("command")
    print("Edge native host received a playback report and returned a scoped seek.")
finally:
    for path in (playback, seek):
        if path in saved:
            path.write_bytes(saved[path])
        else:
            path.unlink(missing_ok=True)
