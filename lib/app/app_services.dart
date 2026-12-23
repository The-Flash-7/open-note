// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';

import '../ai/models.dart';
import '../domain/tool_call.dart';

import '../agent/automation/automation_engine.dart';
import '../agent/context/compactor.dart';
import '../agent/context/context_manager.dart';
import '../agent/context/requirement_rewriter.dart';
import '../agent/events/commitment_extractor.dart';
import '../agent/harness/agent_harness.dart';
import '../agent/memory/memory_curator.dart';
import '../agent/memory/memory_dedupe.dart';
import '../agent/memory/memory_service.dart';
import '../agent/multiagent/profiles.dart';
import '../agent/plugins/plugin_manager.dart';
import '../agent/rag/indexer.dart';
import '../agent/rag/retriever.dart';
import '../agent/skills/builtin_skills.dart';
import '../agent/skills/skill_loader.dart';
import '../agent/skills/skill_registry.dart';
import '../agent/tools/builtin/agent_tools.dart';
import '../agent/tools/builtin/category_tools.dart';
import '../agent/tools/builtin/memory_tools.dart';
import '../agent/tools/builtin/notes_tools.dart';
import '../agent/tools/builtin/skill_tools.dart';
import '../agent/tools/builtin/system_tools.dart';
import '../agent/tools/builtin/task_tools.dart';
import '../agent/tools/builtin/web_tools.dart';
import '../agent/harness/agent_types.dart';
import '../agent/multiagent/types.dart';
import '../agent/tools/tool_deps.dart';
import '../agent/tools/tool_registry.dart';
import 'app_commands.dart';
import 'update_controller.dart';
import '../core/event_bus.dart';
import '../core/export_location.dart';
import '../core/security/secret_vault.dart';
import '../core/logger.dart';
import '../data/database/app_database.dart';
import '../data/database/attachment_dao.dart';
import '../data/database/automation_dao.dart';
import '../data/database/chunk_dao.dart';
import '../data/database/conversation_dao.dart';
import '../data/database/event_dao.dart';
import '../data/database/extension_dao.dart';
import '../data/database/memory_dao.dart';
import '../data/database/note_dao.dart';
import '../data/database/settings_dao.dart';
import '../data/database/task_dao.dart';
import '../services/attachment_store.dart';
import '../services/desktop/auto_start_service.dart';
import '../services/document_import_service.dart';
import '../services/embedding_client.dart';
import '../services/engine_installer.dart';
import '../services/local_embedding_model.dart';
import '../services/media/media_import_service.dart';
import '../services/media/media_tool_manager.dart';
import '../services/note_service.dart';
import '../services/python_gateway.dart';
import '../services/settings_store.dart';
import '../services/system_bridge.dart';
import '../services/update_service.dart';
import '../services/task_service.dart';
import '../services/web_service.dart';

/// Composition root. Everything is constructed here once; widgets receive this
/// object through `AppScope`.
class AppServices {
  AppServices._({
    required this.database,
    required this.events,
    required this.commands,
    required this.settings,
    required this.settingsDao,
    required this.notes,
    required this.conversations,
    required this.memories,
    required this.tasks,
    required this.automations,
    required this.chunks,
    required this.attachments,
    required this.extensions,
    required this.eventDao,
    required this.usageDao,
    required this.attachmentStore,
    required this.noteService,
    required this.skillRegistry,
    required this.indexer,
    required this.retriever,
    required this.memoryService,
    required this.taskService,
    required this.system,
    required this.web,
    required this.embeddingClient,
    required this.embeddingModel,
    required this.python,
    required this.toolRegistry,
    required this.toolDependencies,
    required this.contextManager,
    required this.harness,
    required this.automationEngine,
    required this.pluginManager,
    required this.mediaTools,
    required this.mediaImport,
    required this.profiles,
    required this.updateService,
    required this.updates,
    required this.autoStart,
    required this.documentImport,
  });

  final AppDatabase database;
  final EventBus events;
  final AppCommands commands;
  final SettingsStore settings;
  final SettingsDao settingsDao;
  final NoteDao notes;
  final ConversationDao conversations;
  final MemoryDao memories;
  final TaskDao tasks;
  final AutomationDao automations;
  final ChunkDao chunks;
  final AttachmentDao attachments;
  final ExtensionDao extensions;
  final EventDao eventDao;
  final UsageDao usageDao;
  final AttachmentStore attachmentStore;
  final NoteService noteService;
  final SkillRegistry skillRegistry;
  final NoteIndexer indexer;
  final RagRetriever retriever;
  final MemoryService memoryService;
  final TaskService taskService;
  final SystemBridge system;
  final WebService web;
  final EmbeddingClient embeddingClient;
  final LocalEmbeddingModel embeddingModel;
  final PythonGateway python;
  final ToolRegistry toolRegistry;
  final ToolDependencies toolDependencies;
  final ContextManager contextManager;
  final AgentHarness harness;
  final AutomationEngine automationEngine;
  final PluginManager pluginManager;
  final MediaToolManager mediaTools;
  final MediaImportService mediaImport;
  final List<AgentProfile> profiles;
  final UpdateService updateService;
  final UpdateController updates;
  final AutoStartService autoStart;
  final DocumentImportService documentImport;

  static Future<AppServices> bootstrap() async {
    final database = await AppDatabase.open();
    await EngineInstaller.ensure(database.rootDirectory);
    final events = EventBus();
    final commands = AppCommands();
    final settingsDao = SettingsDao(database);
    final vault = SecretVault(database.rootDirectory);
    await vault.init();
    final settings = SettingsStore(dao: settingsDao, vault: vault);
    await settings.load();
    final autoStart = AutoStartService();
    // The setting defaults to on. Reconcile the OS entry once per launch so a
    // moved app or a restored profile gets the login item back; this is
    // fire-and-forget because it only writes a small file/registry value and
    // must not delay the first frame.
    unawaited(autoStart.apply(settings.settings.autoStart));

    final notes = NoteDao(database);
    final conversations = ConversationDao(database);
    final memories = MemoryDao(database);
    final tasks = TaskDao(database);
    final automations = AutomationDao(database);
    final chunks = ChunkDao(database);
    final attachments = AttachmentDao(database);
    final extensions = ExtensionDao(database);
    final eventDao = EventDao(database);
    final usageDao = UsageDao(database);

    final python = PythonGateway();
    final embeddingModel = LocalEmbeddingModel(
      database.rootDirectory,
      preferredVariantId: settings.settings.localEmbeddingVariant,
      onVariantSelected: (variant) {
        unawaited(
          settings.patch(
            (current) => current.copyWith(localEmbeddingVariant: variant),
          ),
        );
      },
    );
    final embeddingClient = EmbeddingClient(
      gateway: python,
      settings: () => settings.settings,
      provider: () => settings.settings.activeProvider,
    );

    final attachmentStore = AttachmentStore(db: database, dao: attachments);
    final indexer = NoteIndexer(
      chunks: chunks,
      notes: notes,
      embeddings: embeddingClient,
      events: events,
    );
    final retriever = RagRetriever(
      chunks: chunks,
      notes: notes,
      embeddings: embeddingClient,
      hybridSearch: () => settings.settings.hybridSearch,
    );
    final noteService = NoteService(
      notes: notes,
      attachments: attachments,
      attachmentStore: attachmentStore,
      indexer: indexer,
      events: events,
    );
    final memoryService = MemoryService(
      dao: memories,
      events: events,
      embedder: ClientMemoryEmbedder(embeddingClient),
      aiClient: () => settings.client(fast: true),
    );
    final system = SystemBridge(
      exportDirectory: database.exportsDirectory,
      exportDirectoryOf: () => ExportLocation.resolve(
        settings.settings.exportDirectory,
        fallback: database.exportsDirectory,
      ),
    );
    final taskService = TaskService(
      dao: tasks,
      system: system,
      events: events,
      settings: () => settings.settings,
    );
    final web = WebService();
    final mediaTools = MediaToolManager(
      rootDirectory: database.rootDirectory,
      settings: () => settings.settings,
    );
    final mediaImport = MediaImportService(
      rootDirectory: database.rootDirectory,
      tools: mediaTools,
      settings: () => settings.settings,
      noteService: noteService,
      attachmentStore: attachmentStore,
      events: events,
      aiClient: () => settings.client(fast: true),
      web: web,
    );

    final documentImport = DocumentImportService(
      notes: noteService,
      attachments: attachmentStore,
      python: python,
      settings: () => settings.settings,
      rootDirectory: database.rootDirectory,
    );

    final skillRegistry = SkillRegistry(dao: extensions, loader: SkillLoader());
    await skillRegistry.init(database.skillsDirectory);
    await skillRegistry.ensureBuiltIns(BuiltinSkills.all);

    final toolDependencies = ToolDependencies(
      database: database,
      settings: settings,
      events: events,
      notes: notes,
      noteService: noteService,
      attachments: attachments,
      attachmentStore: attachmentStore,
      conversations: conversations,
      memories: memories,
      memoryService: memoryService,
      tasks: tasks,
      taskService: taskService,
      automations: automations,
      chunks: chunks,
      indexer: indexer,
      retriever: retriever,
      embeddings: embeddingClient,
      skills: skillRegistry,
      system: system,
      web: web,
      usage: usageDao,
      aiClient: () => settings.client(),
    );

    final toolRegistry = ToolRegistry()
      ..registerAll(buildNoteTools(toolDependencies))
      ..registerAll(buildCategoryTools(toolDependencies))
      ..registerAll(buildMemoryTools(toolDependencies))
      ..registerAll(buildTaskTools(toolDependencies))
      ..registerAll(buildSystemTools(toolDependencies))
      ..registerAll(buildWebTools(toolDependencies))
      ..registerAll(buildSkillTools(toolDependencies));

    // Registered after the runner is installed below; handlers resolve the
    // runner lazily at call time.

    final compactor = ContextCompactor(
      client: () => settings.client(fast: true),
    );
    final contextManager = ContextManager(
      conversations: conversations,
      compactor: compactor,
      settings: () => settings.settings,
    );
    final rewriter = RequirementRewriter(
      client: () => settings.client(fast: true),
    );
    final memoryCurator = MemoryCurator(
      client: () => settings.client(fast: true),
      memory: memoryService,
      settings: () => settings.settings,
    );
    final reflection = ReflectionService(
      client: () => settings.client(fast: true),
      memory: memoryService,
      settings: () => settings.settings,
    );
    final commitments = CommitmentExtractor(
      client: () => settings.client(fast: true),
      settings: () => settings.settings,
    );

    final harness = AgentHarness(
      settings: settings,
      conversations: conversations,
      notes: notes,
      contextManager: contextManager,
      requirementRewriter: rewriter,
      tools: toolRegistry,
      toolDependencies: toolDependencies,
      skills: skillRegistry,
      memory: memoryService,
      retriever: retriever,
      usage: usageDao,
      events: events,
      aiClient: () => settings.client(),
      memoryCurator: memoryCurator,
      reflection: reflection,
      commitments: commitments,
    );

    toolDependencies.subAgentRunner = (request) async {
      final profile = AgentProfiles.byId(request.agentId);
      final conversation = await conversations.create(
        title: '子 Agent · ${profile.name}',
        mode: 'agent',
        specialistId: profile.id,
      );
      final prompt = [
        request.task,
        if (request.context != null && request.context!.trim().isNotEmpty)
          '\n\n背景资料：\n${request.context}',
        '\n\n请独立完成上述任务，输出可直接交给主 Agent 使用的结论与引用。',
      ].join();
      var text = '';
      var citations = <Citation>[];
      var toolCalls = <ToolCall>[];
      var turns = 0;
      var stopReason = 'complete';
      String? error;
      AiUsage usage = const AiUsage();
      await for (final event in harness.run(
        AgentRunRequest(
          conversationId: conversation.id,
          userMessage: prompt,
          mode: AgentMode.agent,
          profileId: profile.id,
          maxTurns: 14,
          tokenBudget: 40000,
          isSubAgent: true,
          metadata: {'depth': request.depth},
          approvalHandler: (approval) async {
            if (approval.tool.risk.name == 'high') {
              return const ApprovalDecision(
                approved: false,
                reason: '子 Agent 不允许高风险操作',
              );
            }
            return const ApprovalDecision(approved: true);
          },
        ),
      )) {
        if (event is RunFinished) {
          text = event.result.text;
          citations = event.result.citations;
          toolCalls = event.result.toolCalls;
          turns = event.result.turns;
          usage = event.result.usage;
          stopReason = event.result.stopReason.name;
          error = event.result.error;
        } else if (event is RunFailed) {
          error = event.message;
        }
      }
      return SubAgentResult(
        agentId: profile.id,
        text: text,
        citations: citations,
        toolCalls: toolCalls,
        usage: usage,
        turns: turns,
        stopReason: stopReason,
        error: error,
      );
    };

    toolRegistry.registerAll(buildAgentTools(toolDependencies));

    final pluginManager = PluginManager(
      database: database,
      dao: extensions,
      skills: skillRegistry,
      tools: toolRegistry,
      events: events,
      settings: settings,
    );
    await pluginManager.init();

    final updateService = UpdateService();
    final updates = UpdateController(
      service: updateService,
      settings: settings,
    );

    final automationEngine = AutomationEngine(
      automations: automations,
      conversations: conversations,
      noteService: noteService,
      taskService: taskService,
      system: system,
      harness: harness,
      tools: toolRegistry,
      toolDependencies: toolDependencies,
      events: events,
      settings: settings,
    )..start();

    return AppServices._(
      database: database,
      events: events,
      commands: commands,
      settings: settings,
      settingsDao: settingsDao,
      notes: notes,
      conversations: conversations,
      memories: memories,
      tasks: tasks,
      automations: automations,
      chunks: chunks,
      attachments: attachments,
      extensions: extensions,
      eventDao: eventDao,
      usageDao: usageDao,
      attachmentStore: attachmentStore,
      noteService: noteService,
      skillRegistry: skillRegistry,
      indexer: indexer,
      retriever: retriever,
      memoryService: memoryService,
      taskService: taskService,
      system: system,
      web: web,
      embeddingClient: embeddingClient,
      embeddingModel: embeddingModel,
      python: python,
      toolRegistry: toolRegistry,
      toolDependencies: toolDependencies,
      contextManager: contextManager,
      harness: harness,
      automationEngine: automationEngine,
      pluginManager: pluginManager,
      mediaTools: mediaTools,
      mediaImport: mediaImport,
      profiles: AgentProfiles.all,
      updateService: updateService,
      updates: updates,
      autoStart: autoStart,
      documentImport: documentImport,
    );
  }

  /// Non-blocking warm-up: starts the local engine, indexes notes and embeds
  /// what is missing. The UI remains usable throughout.
  Future<void> warmUp() async {
    unawaited(_warmUpIndex());
    unawaited(updates.checkOnLaunch());
    if (!settings.settings.ragEnabled) return;
    final started = await python.ensureStarted(
      supportDirectory: database.rootDirectory,
      settings: settings.settings,
    );
    if (started && embeddingModel.hasAnyInstalled) {
      await indexer.embedMissing();
      if (settings.settings.hybridSearch &&
          settings.settings.embeddingMode == 'local') {
        final warmup = Stopwatch()..start();
        final warmed = await embeddingClient.warmUpLocal();
        AppLogger.instance.debug(
          'bootstrap',
          warmed
              ? 'Local embedding warmed up in ${warmup.elapsedMilliseconds}ms'
              : 'Local embedding warm-up did not complete',
        );
      }
    }
  }

  Future<void> _warmUpIndex() async {
    try {
      // Let the first screen paint and the note list load before indexing a
      // legacy library. The rest can be rebuilt from settings at any time.
      await Future<void>.delayed(const Duration(seconds: 2));
      await indexer.indexAll(limit: 300);
      if (settings.settings.ragEnabled &&
          python.isRunning &&
          embeddingModel.hasAnyInstalled) {
        await indexer.embedMissing();
      }
    } catch (error, stack) {
      AppLogger.instance.warn(
        'bootstrap',
        'Index warm-up failed',
        error: error,
        stackTrace: stack,
      );
    }
  }

  Future<void> dispose() async {
    automationEngine.dispose();
    updates.dispose();
    await pluginManager.dispose();
    embeddingModel.dispose();
    await python.stop();
    events.dispose();
    commands.dispose();
    await database.close();
  }
}
