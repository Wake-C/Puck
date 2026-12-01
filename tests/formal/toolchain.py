"""Resolve CBMC 6.11.0 without changing the system toolchain."""

import hashlib
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile
import urllib.request


VERSION = "6.11.0"
URL = "https://github.com/diffblue/cbmc/releases/download/cbmc-6.11.0/ubuntu-22.04-cbmc-6.11.0-Linux.deb"
SHA256 = "de9fa1cc4cf51c493e708a1c7608b192ad4956717b684d9c4501e22fd22d88a0"


def version_matches(binary):
    return subprocess.check_output([str(binary), "--version"], text=True).split()[0] == VERSION


def resolve_cbmc(requested, root):
    if requested:
        binary = shutil.which(requested)
        if not binary or not version_matches(binary):
            raise RuntimeError(f"CBMC must name a CBMC {VERSION} executable: {requested}")
        return binary
    binary = shutil.which("cbmc")
    if binary and version_matches(binary):
        return binary
    if platform.system() != "Linux" or platform.machine() not in ("x86_64", "amd64"):
        raise RuntimeError(f"Install CBMC {VERSION}, then run CBMC=/path/to/cbmc make verify-gesture")
    cache = root / "build/tools" / f"cbmc-{VERSION}"
    binary = cache / "usr/bin/cbmc"
    if not binary.exists():
        cache.parent.mkdir(parents=True, exist_ok=True)
        print(f"Fetching pinned CBMC {VERSION} into build/tools", flush=True)
        with tempfile.TemporaryDirectory(prefix="cbmc-", dir=cache.parent) as directory:
            temporary = Path(directory)
            archive = temporary / "cbmc.deb"
            checksum = hashlib.sha256()
            with urllib.request.urlopen(URL, timeout=30) as source, archive.open("wb") as target:
                while chunk := source.read(1024 * 1024):
                    checksum.update(chunk)
                    target.write(chunk)
            if checksum.hexdigest() != SHA256:
                raise RuntimeError("CBMC download checksum differs from the pinned release")
            extracted = temporary / "extracted"
            subprocess.run(["dpkg-deb", "-x", str(archive), str(extracted)], check=True)
            extracted.rename(cache)
    if not version_matches(binary):
        raise RuntimeError(f"Cached CBMC has the wrong version: {binary}")
    return str(binary)
