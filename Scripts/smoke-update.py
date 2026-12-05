"""Verify a staged update replaces a signed app bundle in an isolated directory."""
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import uuid

source = Path(sys.argv[1])
cache = Path.home() / "Library/Caches/io.github.aminiameva.contextbar/Updates"
version = f"98.0.{uuid.uuid4().int % 1000000}"
pending = cache / "pending.json"
archive = cache / f"ContextBar-{version}.zip"
receipt = cache / "failure.txt"
permission_review = cache / "permission-review.json"
paths = (pending, archive, receipt, permission_review)
previous = {path: path.read_bytes() for path in paths if path.exists()}


def bundle_version(app):
    return plistlib.loads((app / "Contents/Info.plist").read_bytes())["CFBundleShortVersionString"]


try:
    cache.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="contextbar-update-test-") as root:
        root = Path(root)
        installed = root / "Installed.app"
        incoming = root / "ContextBar.app"
        shutil.copytree(source, installed, symlinks=True)
        shutil.copytree(source, incoming, symlinks=True)
        original_version = bundle_version(installed)
        subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", installed], check=True)
        permission_review.unlink(missing_ok=True)
        info = incoming / "Contents/Info.plist"
        fields = plistlib.loads(info.read_bytes())
        fields["CFBundleShortVersionString"] = version
        info.write_bytes(plistlib.dumps(fields))
        subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", incoming], check=True)
        subprocess.run(["/usr/bin/ditto", "-c", "-k", "--keepParent", incoming, archive], check=True)
        package = archive.read_bytes()
        selection = {"version": version, "size": len(package),
                     "digest": "sha256:" + hashlib.sha256(package).hexdigest()}
        pending.write_text(json.dumps(selection))

        def run_installer():
            helper = cache / ("installer-" + str(uuid.uuid4())) / "ContextBar.app"
            shutil.copytree(source, helper, symlinks=True)
            with subprocess.Popen(["/bin/sleep", "0.1"]) as old_process:
                old_process.wait()
                return subprocess.run([helper / "Contents/MacOS/ContextBar", "--install-contextbar-update",
                                       installed, str(old_process.pid), "quit", "1", "0"], timeout=20)

        archive.write_bytes(package[:-1] + bytes([package[-1] ^ 1]))
        assert run_installer().returncode != 0
        assert bundle_version(installed) == original_version
        assert not permission_review.exists()

        archive.write_bytes(package)
        assert run_installer().returncode == 0
        assert bundle_version(installed) == version
        assert not pending.exists()
        assert json.loads(permission_review.read_text()) == {"accessibility": True, "inputMonitoring": False}
        subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", installed], check=True)
        print("Updater rejected a corrupt archive and atomically installed the signed update.")
finally:
    for path in paths:
        if path in previous:
            path.write_bytes(previous[path])
        else:
            path.unlink(missing_ok=True)
