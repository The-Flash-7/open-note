#!/usr/bin/env python3
# Copyright (c) 2026 litongshuai
# SPDX-License-Identifier: MIT OR Apache-2.0
"""OpenNote local engine.

The engine only does ML and document parsing. All orchestration, prompts,
memory, retrieval fusion and tool execution live in the Dart Agent Harness.
"""
from __future__ import annotations

import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from opennote_engine.app import create_app  # noqa: E402


def _parent_alive(parent: int) -> bool:
    try:
        if os.name == "nt":
            import ctypes
            handle = ctypes.windll.kernel32.OpenProcess(0x1000, False, parent)
            if not handle:
                return False
            ctypes.windll.kernel32.CloseHandle(handle)
            return True
        os.kill(parent, 0)
        return True
    except Exception:
        return False


def main() -> None:
    parser = argparse.ArgumentParser(description="OpenNote local engine")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--token", default=os.environ.get("OPENNOTE_ENGINE_TOKEN", ""))
    parser.add_argument("--data-dir", default=None)
    parser.add_argument("--model-dir", default=None)
    parser.add_argument("--log-level", default="info")
    parser.add_argument("--parent-pid", type=int, default=0)
    args = parser.parse_args()

    if args.parent_pid:
        import threading, time

        def monitor_parent():
            parent = args.parent_pid
            while True:
                if not _parent_alive(parent):
                    os._exit(0)
                time.sleep(3)

        threading.Thread(target=monitor_parent, daemon=True).start()

    app = create_app(
        token=args.token,
        data_dir=args.data_dir,
        model_dir=args.model_dir,
    )
    import uvicorn

    uvicorn.run(app, host=args.host, port=args.port, log_level=args.log_level)


if __name__ == "__main__":
    main()
