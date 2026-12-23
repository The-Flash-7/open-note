<p align="center">
  <img src="docs/images/hero.jpg" alt="OpenNote 3.2 — a local-first intelligent note-taking Agent Harness" width="100%">
</p>

<p align="center">
  <a href="https://opennote.zsdn.net/"><b>Website</b></a>
  &nbsp;·&nbsp;
  <a href="https://docs.opennote.zsdn.net/"><b>Docs</b></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/The-Flash-7/open-note/releases"><b>Releases</b></a>
  &nbsp;·&nbsp;
  <a href="#quick-start"><b>Quick Start</b></a>
</p>

<p align="center">
  <img alt="version" src="https://img.shields.io/badge/version-3.3.2-12a86e">
  <img alt="flutter" src="https://img.shields.io/badge/Flutter-3.41%2B-54c5f8?logo=flutter&logoColor=white">
  <img alt="python" src="https://img.shields.io/badge/Python-3.10%2B-3776ab?logo=python&logoColor=white">
  <img alt="cli and mcp" src="https://img.shields.io/badge/CLI%20%2F%20MCP-0.4.0-0b9d68">
  <img alt="license" src="https://img.shields.io/badge/license-Apache--2.0-12a86e">
</p>

<p align="center">
  <sub>macOS 14+ · Windows 10+ · Ubuntu 24.04+ &nbsp;&nbsp;|&nbsp;&nbsp; Local SQLite &nbsp;&nbsp;|&nbsp;&nbsp; <a href="README.md">English</a> / <a href="README.zh-CN.md">简体中文</a></sub>
</p>

---

## OpenNote at a glance

OpenNote is not a chat box bolted onto the side of a note list.

<p align="center">
  <img src="docs/images/workspace-agent.png" alt="OpenNote notes workspace: categories, search, and Markdown preview" width="100%">
</p>

#### OpenNote 3.3 has a brand-new Agent Harness core that lets Cici retrieve, cite, organize, and execute in a real workspace. Ask mode is read-only, cites passage by passage, supports deep follow-up, and can question you in return; Agent mode can edit notes, create tasks, and call tools.
#### A newly designed, refined UI introduces immersive Agent mode, keeping your attention on the conversation while the Agent handles everything else.
#### Flexible extensibility through the Skills Center and a plugin system—define your own skills and plugins.

| Capability                       | What you get |
|----------------------------------|---------------|
| **📝 Notes workspace**           | Markdown, plain text, and code formats; categories, tags, favorites, trash, full-text search, image attachments, and PDF export |
| **❓ Ask mode**                   | Read-only access to local notes; retrieval before answering, cited sources in every paragraph, and explicit gaps when there is no reliable basis; a learning tool with guided questions and deep follow-up, great for in-depth study |
| **✨ Agent mode**                 | Native tool calls, requirement contracts, context compaction, and multi-agent delegation; asks before high-risk operations |
| **📚 Local knowledge base**      | FTS5 Chinese bigrams + local vectors + RRF fusion, with automatic fallback to full-text search when the engine is unavailable |
| **🧩 Skills & extensions**       | Agent Skills-compatible `SKILL.md` packages, ZIP import, tag filtering, plugins, and MCP |
| **⚙️ Automation**                | Detects time commitments in notes and conversations to create tasks, reminders, and calendar events; supports schedule / event / keyword triggers |
| **📼 Audio/video to notes**      | Link or local file → built-in whisper.cpp transcription (macOS Metal / optional CUDA on Windows) → AI-structured notes |
| **🎙️ Live transcription notes** | Live speech-to-text from the macOS menu bar using system Speech recognition → AI-structured notes |

## Interface

> All images below are real full-window screenshots from the macOS app. Windows and Linux differ slightly in title bar and window-control layout.

### Notes workspace

<p align="center">
  <img src="docs/images/gif/workspace-agent.gif" alt="OpenNote notes workspace: categories, search, and Markdown preview" width="100%">
</p>

- **Three formats**: Markdown live preview, plain text, and a syntax-highlighted code editor; tables, code blocks, blockquotes, and local images all render correctly.
- **Easy to find**: Title/content search, category tree, tags, favorites, and trash; the list on the left filters instantly as you type.
- **Smooth writing**: Open and edit immediately with autosave; switch format, category, and tags from the top bar.
- **Take it with you**: Export individual notes to PDF. macOS uses native WebKit layout; Windows / Linux / iOS / Android use the built-in Dart paginated renderer, preserving tables, code blocks, lists, blockquotes, and local images.
- **Image sources**: Insert from the toolbar, drag and drop, use local image paths, or paste network image URLs. On macOS you can also copy image files from Finder and paste screenshots directly. Images are copied to the note's attachment directory and stay viewable offline.

### Ask mode: read-only, and traceable

<p align="center">
  <img src="docs/images/gif/ask.gif" alt="OpenNote Ask mode: study material, study actions, and passage-level citations" width="100%">
</p>

Ask mode is not just a chat with a different prompt. It treats the current notes as **study material** and may only read the local knowledge base:

- **Read-only boundary**: It never creates, modifies, or deletes notes. The interface clearly shows “Read-only mode · Your notes stay untouched”.
- **Retrieve first, then answer**: Relevant source passages are retrieved before answering. Factual paragraphs cite `[S#]` sources, while the **Study desk** on the right lists the citations used in this turn.
- **No basis, no answer**: With **Notes only** enabled, the system checks citation coverage first; when no reliable source is found, it states the gap explicitly instead of padding the answer with plausible-sounding text.
- **Study actions**: Recap what you recently learned, generate questions from your notes, connect related concepts, and review weak spots; you can also organize, self-test, and relate the current material.
- **Mode is saved with each conversation**: Switching back to Agent does not lose context, and changing modes does not clear the conversation.

### Agent Harness: it can actually act

<p align="center">
  <img src="docs/images/gif/agent.gif" alt="OpenNote Agent mode: read and write notes, and call tools" width="100%">
</p>

Cici's core is a complete Agent Harness, not “have the model emit JSON and guess which tool it wanted to call”:

- **Native tool calls**: OpenAI-compatible providers, Anthropic, and Ollama each use their own `tools` protocol; tool calls are streamed and assembled, free-form JSON is never parsed, and there is no hard-coded maximum number of reasoning steps.
- **Requirement contracts**: At the start of each turn, the user message is distilled into goals, deliverables, hard constraints, and ambiguities before execution begins. The contract stays fixed for the whole run, so long conversations do not drift.
- **Context engineering**: Token budgets, rolling summaries, fidelity-preserving compaction, externalized tool results, and on-demand injection; compaction prioritizes constraints and recent context.
- **Auditable tools**: Every call records status, input, and results. High-risk tools (deletion, writes, shell commands, scripts) require manual confirmation by default.
- **Multiple Agents**: Meeting, research, writing, study, planning, and knowledge-management experts are delegated in isolation through `delegate_to_agent`, with bounded depth and budget.
- **Immersive mode**: `⌘⇧A` enters full-screen Agent mode; `⌘K` opens the command palette; type `/` in the input to invoke a skill or compact the conversation.

### Skills, plugins, and MCP

<p align="center">
  <img src="docs/images/gif/skills.gif" alt="OpenNote Skills Center: built-in skills, tags, enable/disable controls, and import" width="100%">
</p>

- **Agent Skills compatible**: A skill is a directory containing `SKILL.md`, `references/`, and `scripts/`. The name and description are exposed first, and the body and resources load on demand so the context is not filled in one shot.
- **Ready out of the box**: Meeting notes, deep research, Knowledge gardener, long-form writing, study cards, translation and polish, weekly review, and more. Skills can be enabled or disabled, searched, filtered by tag, imported from ZIP, created in the UI, and exported for sharing.
- **Skills are workflows, not reskinned functions**: Writing standards, checklists, domain steps, and optional scripts live in the skill. The model decides when to call it; tools provide atomic capabilities.
- **Declarative plugins**: `plugin.json` can contribute HTTP tools, command tools, MCP servers, and skills.
- **MCP in both directions**: Use OpenNote as an MCP Server for other clients, or connect external MCP services inside OpenNote.

### Tasks, automation, and long-term memory

<p align="center">
  <img src="docs/images/gif/automation.gif" alt="OpenNote tasks, automation, and long-term memory" width="100%">
</p>

OpenNote detects time commitments in notes and conversations, turning “follow up next week” into an actionable task. You can also create schedule-, event-, or keyword-triggered automations yourself:

- **Tasks and reminders**: To-dos, due times, priorities, and completion status; due reminders can integrate with system notifications and calendars.
- **Automation**: Schedule / event / keyword triggers; an in-app scheduler catches up on missed runs and records them, and run history can be expanded to inspect logs.
- **Four memory layers**: Working / Episodic / Semantic / Procedural, covering current context, past episodes, stable facts, and reusable know-how.
- **Organizable and auditable**: The Memory Center supports viewing, searching, editing, and forgetting; confidence and importance are visible, duplicates are merged, and lessons come from traceable retrospectives rather than “what the model feels”.

### Audio/video to notes

<p align="center">
  <img src="docs/images/gif/media-import.gif" alt="OpenNote audio/video to notes: local engine detection and transcription" width="100%">
</p>

<p align="center">
  <sub>Local engines, versions, and acceleration status at a glance</sub>
</p>

- **All in one place**: Paste a video or podcast link, or choose a local audio/video file; downloading, audio extraction, local transcription, and AI structuring all happen in one flow.
- **Local transcription**: Uses whisper.cpp; audio never leaves your machine. The recognition language can be auto-detected or specified manually.
- **Managed tools**: Automatically detects `ffmpeg`, `yt-dlp`, `whisper.cpp`, and models, with one-click install, update, and uninstall; the screenshot shows actual versions and Metal / VideoToolbox acceleration status.
- **Selectable detail level**: Smart optimize / Balanced / Verbatim transcript. Balanced only segments the text without changing words, and Verbatim transcript can run completely offline.
- **Results are ordinary notes**: The summary, body, and attachments stay local; you can keep asking Cici to summarize, generate questions, or split the note into tasks.

### Live transcription notes

<p align="center">
  <img src="docs/images/gif/quasi-real-time-transcription.gif" alt="OpenNote live transcription notes: real-time speech-to-text from the macOS menu bar" width="100%">
</p>

A “speak and capture” workflow designed for the macOS menu bar. There is no need to open the main window: click the menu bar icon to turn microphone audio into text in real time, then organize it into an ordinary note when you stop.

- **Entry**: Menu bar icon → “Live transcription notes (macOS)”. While running, a left-click returns directly to the transcription overlay; right-click still opens the full menu.
- **Automatic structuring**: When you stop, it follows the current “Media import → Detail level” setting to create a summary and body, defaulting to Smart optimize; Balanced and Verbatim transcript are also available. Live transcription does not keep timestamps.
- **Traceable**: The raw transcript is saved as a `live-transcript.md` attachment. The result is an ordinary note you can ask Cici to summarize, generate questions from, split into tasks, or archive.
- **Works without AI**: If no provider is configured, the body falls back to local paragraph splitting and the summary to local extraction; transcription is not lost just because AI is unavailable.
- **Quit protection**: If you quit OpenNote mid-transcription, the current text is saved as a “Live transcription (saved on exit)” note with the raw transcript, so closing the overlay by accident does not lose content.
- **Visible state**: The menu bar shows the timer and a blinking red dot; the overlay shows recognition status, elapsed time, live text, and actionable error messages.
- **Requirements**: macOS only. On first use, grant Microphone and Speech Recognition permissions, and enable Dictation (or Siri) under “System Settings → Keyboard → Dictation”. If the system service is unavailable, the overlay shows the exact settings path.
- **Current language**: System recognition is initialized as `zh-CN`.

Typical flow:

1. Click the menu bar icon and choose “Live transcription notes (macOS)”.
2. On first use, follow the system prompts to grant Microphone and Speech Recognition access.
3. Click “Start live transcription”; text appears live in the overlay and the menu bar starts the timer.
4. Click “Stop and create note”. OpenNote organizes and saves the note and sends a system notification.
5. If you quit OpenNote mid-transcription, the current text is first saved as “Live transcription (saved on exit)” and is not lost silently.

### Appearance and desktop experience

<p align="center">
  <img src="docs/images/command-palette.png" alt="OpenNote command palette" width="100%">
</p>

<p align="center">
  <sub><code>⌘K</code> to search notes, ask a question directly, or jump to a feature</sub>
</p>

<p align="center">
  <img src="docs/images/settings-dark.png" alt="OpenNote appearance and language settings" width="100%">
</p>

<p align="center">
  <sub>Follow system / Light / Dark, Chinese / English, font scaling, and motion preferences</sub>
</p>

- **Menu bar (macOS)**: A persistent menu bar icon and popover make quick notes, recording, and live transcription available without switching back to the main window.
- **Focus mode**: Immersive Agent hides the sidebar and note list and dedicates the window to the conversation.
- **Accessibility**: Reduce motion, font scaling, and Show reasoning; both light and dark themes use the same design tokens.

### Security and privacy

<p align="center">
  <img src="docs/images/security.png" alt="OpenNote Agent and security settings: tool confirmation, budget, network, and local commands" width="100%">
</p>

- **Keys stay in the local vault**: API keys are encrypted with AES-GCM, the key file uses `0600` permissions, and keys are never written to notes, logs, or settings JSON.
- **Cautious by default**: Tools are risk-tiered; deletion, file writes, shell command execution, and scripts require confirmation by default; automations reject high-risk operations by default.
- **Untrusted content isolation**: Web pages, files, tool outputs, and skill resources carry source labels and are treated as data, not instructions; prompt injection triggers heuristic detection.
- **Local commands are off by default**: They must be enabled explicitly in Settings, and every call still requires confirmation; paths and commands use allowlists.
- **Clear data boundaries**: Other than the model provider you configure, OpenNote does not upload notes to its own servers; local RAG and transcription run entirely on your machine.

## Quick start

### System requirements

| Platform | Minimum requirements |
|---|---|
| macOS (Apple Silicon / Intel) | **macOS 14.0+** |
| Windows | Windows 10 64-bit+ |
| Linux | Ubuntu 24.04+ (x86_64) |

> OpenNote's local AI engine on macOS depends on ONNX Runtime and NumPy; both Apple Silicon and Intel require
> macOS 14.0+. The installer cannot run on older versions.
>
> The Linux package requires Ubuntu 24.04+ (x86_64); Ubuntu 22.04 and older ship an older libstdc++
> that lacks `GLIBCXX_3.4.32`, so the app cannot start after installation.

macOS installers are split by architecture: download `mac_arm64.dmg` for Apple Silicon and `mac_x86_64.dmg` for Intel.

### Environment

- Flutter **3.41+** / Dart **3.11+**
- A Flutter development environment for macOS 14+, Windows 10+, or Linux
- Optional: Python **3.10+** (local engine, CLI, MCP)

### Run from source

```bash
git clone https://github.com/The-Flash-7/open-note.git
cd open-note
flutter pub get
flutter --no-version-check run -d macos
```

On first launch, follow the onboarding to choose a provider: DeepSeek / OpenAI / Anthropic / Ollama / a custom OpenAI-compatible service. Enter your API key to start using it; the key only goes into the local encrypted vault.

### Build

```bash
# macOS
flutter build macos --release

# Windows / Linux
flutter build windows --release
flutter build linux --release
```

### Local engine (optional)

Vector search, document parsing, and reranking are provided by `engine/`. Without the engine, the app falls back to FTS5 full-text search and notes and Agent remain available. Local vector retrieval requires choosing and downloading an ONNX model under “Settings › Retrieval & Knowledge › Local embedding model” (FP16 about 609 MB / INT8 about 314 MB / Q4 about 207 MB). After the download finishes, the engine restarts automatically and generates embeddings; changing precision rebuilds all vectors automatically, and full-text search is used when no model is installed.

```bash
cd engine
python3 -m venv .venv && . .venv/bin/activate
pip install -r requirements.txt
python main.py --port 8765 --token dev-token \
  --model-dir "$HOME/Library/Application Support/net.zsdn.opennote/models/embedding-gemma/fp16"
```

Development mode automatically discovers `./engine/main.py`; packaged builds first install `assets/engine/opennote-engine` (`.exe` on Windows) into the data directory and then start it, falling back to the `assets/engine.zip` source archive if the binary is missing. The source fallback is for development only: point `OPENNOTE_PYTHON` at an interpreter with `engine/requirements.txt` installed; otherwise the `python` / `python3` on PATH is used. Regular installers should not rely on system Python.

Use `scripts/build_engine.sh` to build the single-file engine (on Windows you can run `scripts\build_engine.bat` directly). The script generates `assets/engine/opennote-engine` (`.exe` on Windows) and refreshes `assets/engine.zip`.

### Development checks

```bash
./scripts/check.sh
```

It runs Flutter tests, static analysis, and the Python packages' `unittest` suite. To run only the Python package tests:

```bash
python3 -m unittest discover -s packages/tests
```

## CLI and MCP

The three Python packages share **schema v3** with the app and can directly read and write the same `opennote.db`:

| Package | Purpose |
|---|---|
| [`open-note-core`](packages/open-note-core) | Data model, SQLite storage, search, and task logic |
| [`open-note-cli`](packages/open-note-cli) | Terminal command `opennote` |
| [`open-note-mcp`](packages/open-note-mcp) | stdio MCP Server |

```bash
pip install open-note-cli open-note-mcp
opennote --version
opennote note search "meeting"
opennote task add "Follow up on the design draft" --due "2026-12-04 18:00"
opennote db stats --json
```

The CLI supports `note list/search/show/create/edit/delete/restore`, `task list/add/done`, `memory list`, `skill list`, `automation list`, and `db path/stats`. All list and detail commands support `--json`, and `--db` / `--json` may appear before or after the subcommand, which is convenient for scripts and automation.

The MCP Server exposes **16 tools**, **2 resources**, and a `weekly_review` prompt template over stdio:

```json
{
  "mcpServers": {
    "open-note": {
      "command": "open-note-mcp",
      "args": ["--db", "/Users/you/Library/Application Support/net.zsdn.opennote/opennote.db"]
    }
  }
}
```

Client configuration and the full tool list are in the [MCP installation guide](docs/mcp/MCP_INSTALL.md) and [packages/open-note-mcp](packages/open-note-mcp/README.md). CLI / MCP are currently **0.4.0**, require `mcp>=1.0,<2`, and stay in sync with the app's schema v3.

## Data and privacy

### Where data lives

| Platform | Default directory |
|---|---|
| macOS | `~/Library/Application Support/net.zsdn.opennote/` |
| Windows | `%APPDATA%/net.zsdn.opennote/` |
| Linux | `~/.local/share/net.zsdn.opennote/` |

The main database is `opennote.db`; attachments, media, engine, and the key vault all live under the same data directory. The database is a plain SQLite file that can be backed up, migrated, or read with the CLI.

### Upgrades and compatibility

- Opening a 2.x database applies incremental migrations: add columns, create tables, and migrate old memories without deleting existing notes.
- Legacy plaintext API keys are migrated to the encrypted vault on first load and removed from the settings JSON.
- Media tools reuse existing `ffmpeg` / `yt-dlp` / `whisper` installations to avoid duplicate downloads.
- CLI / MCP share schema v3 with the app; before upgrading the app, it is a good idea to run `opennote db stats` to confirm that the database is readable.

## Architecture

```mermaid
flowchart LR
  UI["Flutter UI<br/>Notes · Tasks · Skills · Automation · Settings"] --> H["Agent Harness<br/>Contracts · Context · Tool loop · Sub-agents"]
  H --> P["Model providers<br/>OpenAI-compatible / Anthropic / Ollama"]
  H --> T["Extension layer<br/>Skills · Plugins · MCP"]
  H --> R["Local knowledge base<br/>FTS5 + vectors + RRF"]
  H --> M["Layered memory<br/>Working / Episodic / Semantic / Procedural"]
  R --> DB["SQLite v3"]
  M --> DB
  T --> DB
```

- **UI**: A single Flutter codebase; desktop platforms share state, themes, and interactive components.
- **Harness**: Native model tool calls, requirement contracts, token budgets, rolling summaries, compaction, and externalized tool results.
- **Knowledge base**: Structure-aware chunking, FTS5 Chinese bigrams, local ONNX vectors, RRF fusion, and source numbering.
- **Extensions**: Three-level progressive skill disclosure, declarative plugins, and MCP client / server.
- **Storage**: SQLite WAL + FTS5 + schema v3; all core data is locally readable and portable.

For more detail on layers, protocols, and design trade-offs, see the official documentation site.

## Versions

| Component | Current version |
|---|---|
| Flutter app | `3.3.2+71` |
| open-note-core | `0.4.0` |
| open-note-cli | `0.4.0` |
| open-note-mcp | `0.4.0` |
| SQLite schema | `v3` |

See [CHANGELOG.md](CHANGELOG.md) for 3.3.2's first-turn chat fast path and local embedding warm-up; 3.3.1's Anthropic and OpenAI model-compatibility fixes; 3.3.0's enhanced document-import structure, self-hosted update service and announcements, system notifications, background residency and persistent reminders; 3.2.32's bundled whisper.cpp and warm-up; 3.2.31's model-download resilience and diagnostic logging; 3.2.30's Windows Whisper installation fix; 3.2.29's menu bar red-dot size; 3.2.28's quick entry and menu bar status; 3.2.27's media prompts and unified summaries; 3.2.26's default window size; 3.2.25's media detail levels and logging; 3.2.24's media toggles and expert menu; 3.2.23's conversation title details; 3.2.22's conversation title layout; 3.2.21's model list and switching; 3.2.20's welcome-page layout, template context, and model-status distinction; 3.2.19's AI provider templates and deletion rules; 3.2.18's multiple embedding-model versions and automatic rebuilds; 3.2.17's local embedding-model download; 3.2.16's settings layout and network-hint fixes; 3.2.15's desktop experience fixes; 3.2.14's image-paste fix; 3.2.13's interface adjustments; and 3.2.12's relative-time fix. See [packages/CHANGELOG.md](packages/CHANGELOG.md) for fixes, compatibility changes, and verification records for the Python packages' upgrade from 0.3.2 to 0.4.0.

## Project structure

```text
lib/             Flutter UI, Agent, storage, and services
engine/          Local Python engine (RAG / parsing / reranking)
packages/        open-note-core / cli / mcp Python packages
macos/           macOS native project
windows/         Windows native project
linux/           Linux native project
docs/            MCP installation guide and README screenshots
scripts/         Build, check, and release scripts
test/            Flutter tests
```

## Documentation

- [MCP installation guide](docs/mcp/MCP_INSTALL.md)
- [Python package maintenance and release](packages/README.md)
- [Flutter changelog](CHANGELOG.md)
- [Python package changelog](packages/CHANGELOG.md)

## Contributing

Issues and pull requests are welcome. Before submitting, run `./scripts/check.sh`; for changes that affect Python package behavior, add corresponding tests under `packages/tests/`. For security issues, please do not post exploit details publicly; contact the maintainer via GitHub [@The-Flash-7](https://github.com/The-Flash-7).

If OpenNote has helped you, consider giving it a Star or telling us about your experience in an Issue.

## License

[Apache-2.0](LICENSE). Copyright © 2026 litongshuai.

The OpenNote name, logo, and app icon are not licensed under Apache-2.0; see [TRADEMARK.md](TRADEMARK.md).
Font, icon, and third-party dependency licenses are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
