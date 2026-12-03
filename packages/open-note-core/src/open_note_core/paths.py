# Copyright (c) 2026 litongshuai
# SPDX-License-Identifier: MIT OR Apache-2.0
from __future__ import annotations

import os
import platform
from pathlib import Path
from typing import List


def candidate_db_paths() -> List[Path]:
    """Return likely database locations in priority order.

    The desktop app stores its database under the bundle identifier. Older
    CLI builds used `open_note`, so both are checked before creating a new file.
    """
    system = platform.system()
    home = Path.home()
    paths: List[Path] = []
    if system == "Darwin":
        base = home / "Library" / "Application Support"
        paths.extend([
            base / "net.zsdn.opennote" / "opennote.db",
            base / "open_note" / "opennote.db",
        ])
    elif system == "Windows":
        appdata = Path(os.environ.get("APPDATA", home / "AppData" / "Roaming"))
        paths.extend([
            appdata / "net.zsdn.opennote" / "opennote.db",
            appdata / "open_note" / "opennote.db",
        ])
    else:
        data = Path(os.environ.get("XDG_DATA_HOME", home / ".local" / "share"))
        paths.extend([
            data / "net.zsdn.opennote" / "opennote.db",
            data / "open_note" / "opennote.db",
            data / "opennote" / "opennote.db",
        ])
    env = os.environ.get("OPENNOTE_DB")
    if env:
        paths.insert(0, Path(env))
    return paths


def default_db_path() -> Path:
    env = os.environ.get("OPENNOTE_DB")
    if env:
        return Path(env)
    for path in candidate_db_paths():
        if path.exists():
            return path
    path = candidate_db_paths()[0]
    path.parent.mkdir(parents=True, exist_ok=True)
    return path
