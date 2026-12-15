#!/usr/bin/env python3
"""Build the standalone OpenNote engine with PyInstaller.

This is the Windows-friendly entry point (Miniforge Prompt / conda / PowerShell):
it uses the Python that runs the script, installs PyInstaller, builds
`opennote-engine[.exe]`, copies it to `assets/engine/`, and refreshes
`assets/engine.zip`.

Usage:
    python scripts/build_engine.py
    python scripts/build_engine.py --skip-install
"""

from __future__ import annotations

import argparse
import os
import shutil
import signal
import socket
import subprocess
import sys
import time
import urllib.request
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ENGINE = ROOT / "engine"
ASSETS = ROOT / "assets"
OUTPUT = ASSETS / "engine"
ZIP_PATH = ASSETS / "engine.zip"
DIST = ROOT / "dist"
PYINSTALLER_WORK = ROOT / ".pyinstaller" / "engine"
PYINSTALLER_SPEC = ROOT / ".pyinstaller"


def run(args: list[str], cwd: Path) -> None:
    print("+", " ".join(str(part) for part in args))
    completed = subprocess.run(args, cwd=cwd)
    if completed.returncode != 0:
        raise SystemExit(completed.returncode)


def refresh_zip() -> None:
    with zipfile.ZipFile(ZIP_PATH, "w", zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(ENGINE.rglob("*")):
            if not path.is_file():
                continue
            if "__pycache__" in path.parts or path.suffix == ".pyc":
                continue
            relative = path.relative_to(ENGINE)
            if relative.parts and relative.parts[0] == "tests":
                continue
            archive.write(path, relative.as_posix())
    print(f"Refreshed {ZIP_PATH} ({ZIP_PATH.stat().st_size} bytes)")



def smoke_test(binary: Path) -> None:
    """Start the built engine once and wait for /health.

    PyInstaller can finish with warnings yet produce a binary that crashes on
    an import at runtime. Catching that here is much cheaper than shipping an
    installer whose engine never starts.
    """
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as probe:
        probe.bind(("127.0.0.1", 0))
        port = probe.getsockname()[1]

    data_dir = PYINSTALLER_WORK / "smoke-data"
    shutil.rmtree(data_dir, ignore_errors=True)
    data_dir.mkdir(parents=True, exist_ok=True)
    process = subprocess.Popen(
        [
            str(binary),
            "--host",
            "127.0.0.1",
            "--port",
            str(port),
            "--token",
            "smoke-test",
            "--data-dir",
            str(data_dir),
        ],
        cwd=str(ROOT),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        start_new_session=os.name != "nt",
    )
    url = f"http://127.0.0.1:{port}/health"
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    healthy = False
    try:
        for _ in range(60):
            if process.poll() is not None:
                break
            try:
                with opener.open(url, timeout=1) as response:
                    healthy = response.status == 200
                if healthy:
                    break
            except Exception:
                time.sleep(0.5)
    finally:
        if process.poll() is None:
            if os.name == "nt":
                subprocess.run(
                    ["taskkill", "/PID", str(process.pid), "/T", "/F"],
                    capture_output=True,
                )
            else:
                try:
                    os.killpg(os.getpgid(process.pid), signal.SIGTERM)
                except ProcessLookupError:
                    pass
        try:
            _stdout, stderr = process.communicate(timeout=5)
        except subprocess.TimeoutExpired:
            process.kill()
            _stdout, stderr = process.communicate()

    if not healthy:
        detail = (stderr or "").strip()
        if detail:
            print(detail, file=sys.stderr)
        raise SystemExit(f"Engine smoke test failed: {binary} did not become healthy")

    print(f"Engine smoke test passed ({url})")


def main() -> None:
    parser = argparse.ArgumentParser(description="Build the OpenNote engine")
    parser.add_argument(
        "--skip-install",
        action="store_true",
        help="skip pip install and use the packages already in this environment",
    )
    args = parser.parse_args()

    if not (ENGINE / "main.py").exists():
        raise SystemExit(f"engine/main.py not found under {ROOT}")

    if not args.skip_install:
        run(
            [
                sys.executable,
                "-m",
                "pip",
                "install",
                "-r",
                str(ENGINE / "requirements.txt"),
                "pyinstaller",
            ],
            ROOT,
        )

    if PYINSTALLER_WORK.exists():
        shutil.rmtree(PYINSTALLER_WORK)
    PYINSTALLER_WORK.mkdir(parents=True, exist_ok=True)
    PYINSTALLER_SPEC.mkdir(parents=True, exist_ok=True)
    OUTPUT.mkdir(parents=True, exist_ok=True)

    run(
        [
            sys.executable,
            "-m",
            "PyInstaller",
            "--noconfirm",
            "--clean",
            "--onefile",
            "--name",
            "opennote-engine",
            "--distpath",
            str(DIST),
            "--workpath",
            str(PYINSTALLER_WORK),
            "--specpath",
            str(PYINSTALLER_SPEC),
            "--collect-all",
            "onnxruntime",
            "--collect-all",
            "tokenizers",
            "--collect-data",
            "pdfminer",
            "--collect-data",
            "pdfplumber",
            # OpenNote does not quantize models at runtime; pulling in the
            # quantization helper only drags the optional `onnx` package into
            # PyInstaller's analysis and produces a misleading warning.
            "--exclude-module",
            "onnxruntime.quantization",
            "--exclude-module",
            "onnx",
            str(ENGINE / "main.py"),
        ],
        ROOT,
    )

    binary_name = "opennote-engine.exe" if sys.platform == "win32" else "opennote-engine"
    built = DIST / binary_name
    if not built.exists():
        raise SystemExit(f"PyInstaller finished but {built} is missing")

    smoke_test(built)

    destination = OUTPUT / binary_name
    shutil.copy2(built, destination)
    if sys.platform != "win32":
        destination.chmod(0o755)

    refresh_zip()
    print(f"Built {destination}")
    print(f"Built {ZIP_PATH}")


if __name__ == "__main__":
    main()
