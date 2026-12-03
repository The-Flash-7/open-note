// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:io';

import '../../ai/ai_client.dart';
import '../../core/event_bus.dart';
import '../../data/database/app_database.dart';
import '../../data/database/attachment_dao.dart';
import '../../data/database/automation_dao.dart';
import '../../data/database/chunk_dao.dart';
import '../../data/database/conversation_dao.dart';
import '../../data/database/event_dao.dart';
import '../../data/database/memory_dao.dart';
import '../../data/database/note_dao.dart';
import '../../data/database/task_dao.dart';
import '../../services/attachment_store.dart';
import '../../services/embedding_client.dart';
import '../../services/note_service.dart';
import '../../services/settings_store.dart';
import '../../services/system_bridge.dart';
import '../../services/task_service.dart';
import '../../services/web_service.dart';
import '../../domain/app_settings.dart';
import '../memory/memory_service.dart';
import '../multiagent/types.dart';
import '../rag/indexer.dart';
import '../rag/retriever.dart';
import '../skills/skill_registry.dart';

/// Explicit dependency container for tools. Keeping it concrete makes tools
/// testable and avoids a global service locator.
class ToolDependencies {
  ToolDependencies({
    required this.database,
    required this.settings,
    required this.events,
    required this.notes,
    required this.noteService,
    required this.attachments,
    required this.attachmentStore,
    required this.conversations,
    required this.memories,
    required this.memoryService,
    required this.tasks,
    required this.taskService,
    required this.automations,
    required this.chunks,
    required this.indexer,
    required this.retriever,
    required this.embeddings,
    required this.skills,
    required this.system,
    required this.web,
    required this.usage,
    required this.aiClient,
  });

  final AppDatabase database;
  final SettingsStore settings;
  final EventBus events;
  final NoteDao notes;
  final NoteService noteService;
  final AttachmentDao attachments;
  final AttachmentStore attachmentStore;
  final ConversationDao conversations;
  final MemoryDao memories;
  final MemoryService memoryService;
  final TaskDao tasks;
  final TaskService taskService;
  final AutomationDao automations;
  final ChunkDao chunks;
  final NoteIndexer indexer;
  final RagRetriever retriever;
  final EmbeddingClient embeddings;
  final SkillRegistry skills;
  final SystemBridge system;
  final WebService web;
  final UsageDao usage;
  final AiClient? Function() aiClient;

  SubAgentRunner? subAgentRunner;

  AppSettings get appSettings => settings.settings;

  Directory get workspaceDirectory => database.rootDirectory;
}
