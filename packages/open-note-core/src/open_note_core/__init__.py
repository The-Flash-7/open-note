# Copyright (c) 2026 litongshuai
# SPDX-License-Identifier: MIT OR Apache-2.0
"""OpenNote core: one schema, shared by the Flutter app, CLI and MCP."""
from .paths import default_db_path, candidate_db_paths
from .storage import OpenNoteStore, SCHEMA_VERSION

__version__ = "0.4.0"
__all__ = [
    "OpenNoteStore",
    "SCHEMA_VERSION",
    "default_db_path",
    "candidate_db_paths",
    "__version__",
]
