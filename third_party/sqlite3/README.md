# SQLite amalgamation

This directory vendors the upstream SQLite amalgamation used by
`package:sqlite3`. Building from this source avoids the package's default
GitHub release download, which is unreliable on some networks (notably when
building the Windows desktop app).

- Version: SQLite 3.49.1
- Source: https://sqlite.org/amalgamation.html
- File: `sqlite3.c`
- SHA-256: `ff80c36ef1bb44eb357c7ff1d15be77540d41c28fb671088215a6cd12785c5d3`
- License: public domain (https://sqlite.org/copyright.html)

The build is wired through `hooks.user_defines.sqlite3` in `pubspec.yaml`.
