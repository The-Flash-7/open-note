// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../agent/ask/ask_policy.dart';
import '../../agent/context/budget.dart';
import '../../agent/context/context_manager.dart';
import '../../agent/harness/agent_types.dart';
import '../../agent/harness/conversation_titles.dart';
import '../../ai/models.dart';
import '../../app/app_services.dart';
import '../../core/cancellation.dart';
import '../../core/logger.dart';
import '../../data/database/event_dao.dart';
import '../../domain/conversation.dart';
import '../../domain/memory.dart';
import '../../domain/tool_call.dart';
import '../../services/task_service.dart';
import '../common/formats.dart';

class LiveToolCall {
  LiveToolCall({
    required this.id,
    required this.name,
    required this.label,
    this.status = 'running',
    this.summary,
  });

  final String id;
  final String name;
  final String label;
  String status;
  String? summary;

  bool get isRunning => status == 'running';
  bool get isError => status == 'error';
}

/// What the composer's status strip should say.
///
/// Only a tool that is actually executing earns its own label; everything else
/// is the generic "正在处理…", so the strip never guesses at a phase.
String runStatusLabelFor(Iterable<LiveToolCall> tools) {
  final list = tools.toList();
  for (var i = list.length - 1; i >= 0; i--) {
    final tool = list[i];
    if (!tool.isRunning) continue;
    final label = tool.label.trim();
    if (label.isNotEmpty) return '正在$label…';
    break;
  }
  return '正在处理…';
}

/// Whether the answer tail should show its three-dot waiting indicator.
///
/// Live tool calls stay in the list after they finish so their cards remain
/// visible. Only a tool that is still running shows its own progress, so a
/// completed tool must not hide the dots while the model prepares its next
/// turn or final answer.
bool shouldShowTypingDots({
  required bool streaming,
  required String streamingText,
  required Iterable<LiveToolCall> liveTools,
}) {
  if (!streaming || streamingText.isNotEmpty) return false;
  return !liveTools.any((tool) => tool.isRunning);
}

class PendingApproval {
  PendingApproval({required this.request, required this.completer});

  final ApprovalRequest request;
  final Completer<ApprovalDecision> completer;
}

class ChatController extends ChangeNotifier {
  ChatController(this.services) {
    // The active provider/model and its context window live in settings. The
    // header and the token meter read them through this controller, so it has
    // to repaint when the user switches a model in either place.
    services.settings.addListener(_onSettingsChanged);
  }

  final AppServices services;

  void _onSettingsChanged() {
    if (!_disposed) notifyListeners();
  }

  List<Conversation> _conversations = [];
  Conversation? _current;
  List<ChatMessage> _messages = [];
  List<LiveToolCall> _liveTools = [];
  List<String> _notices = [];
  List<Citation> _liveEvidence = const [];
  int _liveWeakEvidence = 0;
  List<DetectedEvent> _detected = [];
  List<Memory> _newMemories = [];
  List<MemoryCandidate> _pendingMemories = [];
  PendingApproval? _pendingApproval;
  AgentRunResult? _lastResult;
  RequirementSpec? _requirement;
  AiUsage _usage = const AiUsage();

  /// Recorded totals of the open conversation, plus the tokens the current run
  /// has reported so far. The meter shows the sum: a per-run number reset on
  /// every switch, which is what it used to be.
  ConversationUsage _conversationUsage = ConversationUsage.empty;
  int _liveRunTokens = 0;
  AgentMode _mode = AgentMode.agent;
  AskGrounding _grounding = AskGrounding.notesFirst;
  String? _profileId;
  bool _loading = false;
  bool _streaming = false;
  bool _compacting = false;
  String _compactPhase = '';
  DateTime? _compactStartedAt;
  int? _overheadTokens;
  int? _defaultOverhead;
  int _measuredPromptTokens = 0;

  /// Memoised body estimate: `notifyListeners` fires every ~32 ms while a
  /// token streams, and re-walking 500 messages each time would be wasteful.
  List<ChatMessage>? _bodyMessages;
  int _bodyCovered = -1;
  int _bodySummaryLength = -1;
  int _bodyValue = 0;
  String _streamingText = '';
  String _thinkingText = '';
  String? _queuedPrompt;
  String? _error;
  CancellationToken? _token;

  /// Identifies the run that owns the visible turn.
  ///
  /// The answer is handed over to the persisted transcript as soon as
  /// [RunFinished] arrives, while memory extraction and title generation keep
  /// running in the background. If the user sends the next message in that
  /// window, both event streams are alive; the counter lets the older one stop
  /// touching the visible state.
  int _runSeq = 0;
  Timer? _notifyTimer;
  bool _disposed = false;
  final Map<String, ({double offset, bool atBottom, int windowStart})>
  _scrollPositions = {};

  List<Conversation> get conversations => _conversations;
  Conversation? get current => _current;
  List<ChatMessage> get messages => _messages;
  List<LiveToolCall> get liveTools => _liveTools;
  List<String> get notices => _notices;
  List<DetectedEvent> get detected => _detected;
  List<Memory> get newMemories => _newMemories;
  List<MemoryCandidate> get pendingMemories => _pendingMemories;
  PendingApproval? get pendingApproval => _pendingApproval;
  AgentRunResult? get lastResult => _lastResult;
  RequirementSpec? get requirement => _requirement;
  AiUsage get usage => _usage;

  /// Lifetime tokens of the open conversation (already recorded + in flight).
  int get conversationTokens => _conversationUsage.tokens + _liveRunTokens;

  /// Lifetime usage of the open conversation, including cache reuse.
  ConversationUsage get conversationUsage => _conversationUsage;

  /// Label for the strip pinned above the composer while a run is active.
  String get runStatusLabel => runStatusLabelFor(_liveTools);

  /// The context window the active model advertises; the token meter divides
  /// the last prompt by it. Falls back to 128k when the provider is unset.
  int get contextWindow {
    final provider = services.settings.settings.activeProvider;
    return provider?.effectiveContextWindow ?? 128000;
  }

  String get activeModel {
    final provider = services.settings.settings.activeProvider;
    return provider?.defaultModel ?? '';
  }

  AgentMode get mode => _mode;
  AskGrounding get grounding => _grounding;
  String? get profileId => _profileId;

  /// What the current 问答 turn retrieved, before the answer has finished.
  /// 问答 shows this as a source shelf; Agent ignores it.
  List<Citation> get liveEvidence => _liveEvidence;
  int get liveWeakEvidence => _liveWeakEvidence;
  bool get loading => _loading;
  bool get streaming => _streaming;

  /// True while a manual `/compact` is running. The composer queues messages
  /// instead of sending them into a conversation that is being rewritten.
  bool get compacting => _compacting;
  String get compactPhase => _compactPhase;
  DateTime? get compactStartedAt => _compactStartedAt;

  /// Size of the context the next request would send, estimated.
  ///
  /// It starts from the visible transcript (or the rolling summary once older
  /// messages have been compacted away) and adds the measured overhead of the
  /// system prompt and tool definitions, so a compaction is visible in the
  /// ring immediately instead of waiting for the next answer to be measured.
  int get contextTokens {
    final body = _bodyTokens();
    final overhead = _overheadTokens ?? _baseOverhead();
    return math.max(body + overhead, 1);
  }

  String get streamingText => _streamingText;
  String get thinkingText => _thinkingText;
  String? get error => _error;
  String? get queuedPrompt => _queuedPrompt;

  /// Where the user was reading in a conversation.
  ///
  /// The docked and immersive views lay the same conversation out at very
  /// different widths, so a pixel offset does not mean the same thing in both.
  /// Each view remembers its own position and restores it when it is mounted
  /// again (switching to immersive mode and back used to restart at the top and
  /// then jump to the bottom). [windowStart] is the first message the panel had
  /// rendered, so the offset can be restored against the same history window.
  ({double offset, bool atBottom, int windowStart})? scrollPositionFor(
    String? conversationId, {
    bool immersive = false,
  }) {
    if (conversationId == null) return null;
    return _scrollPositions[_scrollKey(conversationId, immersive)];
  }

  void rememberScrollPosition(
    String? conversationId,
    double offset, {
    bool atBottom = false,
    bool immersive = false,
    int windowStart = 0,
  }) {
    if (conversationId == null || !offset.isFinite) return;
    _scrollPositions[_scrollKey(conversationId, immersive)] = (
      offset: offset,
      atBottom: atBottom,
      windowStart: math.max(0, windowStart),
    );
  }

  String _scrollKey(String conversationId, bool immersive) =>
      '${immersive ? 'immersive' : 'dock'}:$conversationId';

  /// Queues a prompt submitted outside the assistant panel (for example from
  /// the command palette). The panel drains it as soon as it is mounted and the
  /// current run is no longer streaming.
  void queuePrompt(String text) {
    final value = text.trim();
    if (value.isEmpty) return;
    _queuedPrompt = value;
    _notifyNow();
  }

  String? takeQueuedPrompt() {
    final value = _queuedPrompt;
    _queuedPrompt = null;
    return value;
  }

  Future<void> init() async {
    _loading = true;
    _notifyNow();
    try {
      _conversations = await services.conversations.list();
      if (_conversations.isEmpty) {
        _current = await services.conversations.create(
          title: ConversationTitles.placeholder,
        );
        _conversations = [_current!];
      } else {
        _current = _conversations.first;
        _mode = _modeFromName(_current!.mode);
        _messages = await services.conversations.messages(
          _current!.id,
          limit: 500,
        );
        await _refreshConversationUsage();
        await _backfillTitles();
      }
    } catch (error, stack) {
      _error = '$error';
      AppLogger.instance.warn(
        'chat',
        'Init failed',
        error: error,
        stackTrace: stack,
      );
    } finally {
      _loading = false;
      _notifyNow();
    }
  }

  /// Gives conversations created before automatic titles worked a real name.
  ///
  /// Only the placeholder is touched, and only from the first user message, so
  /// a title the user picked is never rewritten.
  Future<void> _backfillTitles() async {
    var changed = false;
    for (final conversation in List<Conversation>.of(_conversations)) {
      if (conversation.title.trim() != ConversationTitles.placeholder) continue;
      try {
        final messages = await services.conversations.messages(
          conversation.id,
          limit: 6,
        );
        String? firstUser;
        for (final message in messages) {
          if (message.role == MessageRole.user &&
              message.content.trim().isNotEmpty) {
            firstUser = message.content;
            break;
          }
        }
        if (firstUser == null) continue;
        final title = ConversationTitles.fallback(firstUser);
        if (title.isEmpty || title == ConversationTitles.placeholder) continue;
        await services.conversations.update(conversation.id, title: title);
        changed = true;
      } catch (error) {
        AppLogger.instance.warn(
          'chat',
          'Backfilling the conversation title failed',
          error: error,
        );
      }
    }
    if (changed) {
      _conversations = await services.conversations.list();
      _current = await services.conversations.get(_current!.id) ?? _current;
    }
  }

  Future<void> refreshConversations() async {
    _conversations = await services.conversations.list();
    if (_current != null) {
      _current = await services.conversations.get(_current!.id) ?? _current;
    }
    _notifyNow();
  }

  Future<void> newConversation() async {
    final conversation = await services.conversations.create(
      title: ConversationTitles.placeholder,
      mode: _mode.name,
      specialistId: _profileId,
    );
    _current = conversation;
    _messages = [];
    _streamingText = '';
    _thinkingText = '';
    _liveTools = [];
    _notices = [];
    _liveEvidence = const [];
    _liveWeakEvidence = 0;
    _detected = [];
    _newMemories = [];
    _pendingMemories = [];
    _lastResult = null;
    _usage = const AiUsage();
    _conversationUsage = ConversationUsage.empty;
    _liveRunTokens = 0;
    _requirement = null;
    _measuredPromptTokens = 0;
    _overheadTokens = null;
    await refreshConversations();
    _notifyNow();
  }

  Future<void> selectConversation(String id) async {
    if (_streaming) return;
    final conversation = await services.conversations.get(id);
    if (conversation == null) return;
    _current = conversation;
    _mode = _modeFromName(conversation.mode);
    _messages = await services.conversations.messages(id, limit: 500);
    _streamingText = '';
    _thinkingText = '';
    _liveTools = [];
    _notices = [];
    _liveEvidence = const [];
    _liveWeakEvidence = 0;
    _detected = [];
    _newMemories = [];
    _pendingMemories = [];
    _lastResult = null;
    _requirement = null;
    _measuredPromptTokens = 0;
    _overheadTokens = null;
    // Per-conversation numbers, not the previous conversation's leftovers.
    _usage = const AiUsage();
    _liveRunTokens = 0;
    await _refreshConversationUsage();
    _notifyNow();
  }

  Future<void> deleteConversation(String id) async {
    await services.conversations.delete(id);
    if (_current?.id == id) {
      _current = null;
      _messages = [];
    }
    await refreshConversations();
    if (_current == null && _conversations.isNotEmpty) {
      await selectConversation(_conversations.first.id);
    }
    _notifyNow();
  }

  Future<void> renameConversation(String title) async {
    final current = _current;
    if (current == null) return;
    await services.conversations.update(current.id, title: title);
    await refreshConversations();
    _notifyNow();
  }

  void setMode(AgentMode mode) {
    if (_mode == mode) return;
    _mode = mode;
    _notifyNow();
  }

  void setGrounding(AskGrounding value) {
    if (_grounding == value) return;
    _grounding = value;
    _notifyNow();
  }

  AgentMode _modeFromName(String name) {
    for (final value in AgentMode.values) {
      if (value.name == name) return value;
    }
    return AgentMode.agent;
  }

  void setProfile(String? profileId) {
    _profileId = profileId;
    _notifyNow();
  }

  Future<void> send({
    required String text,
    String? noteId,
    AgentMode? mode,
    String? profileId,
    List<String> skills = const [],
    String? directive,
  }) async {
    if (_streaming) return;
    final message = text.trim();
    if (message.isEmpty) return;
    if (_compacting) {
      // The context is being rewritten; hold the prompt until it is done.
      queuePrompt(message);
      return;
    }
    if (_current == null) {
      await newConversation();
    }
    final conversation = _current!;
    final effectiveMode = mode ?? _mode;
    // The mode is a property of the conversation. It is written when a turn
    // actually starts, so merely peeking at the other mode (or dispatching one
    // command from the palette) does not rewrite an existing study session.
    if (conversation.mode != effectiveMode.name) {
      _current = conversation.copyWith(mode: effectiveMode.name);
      final index = _conversations.indexWhere(
        (item) => item.id == conversation.id,
      );
      if (index >= 0) _conversations[index] = _current!;
      await services.conversations.update(
        conversation.id,
        mode: effectiveMode.name,
      );
    }

    _error = null;
    _streaming = true;
    _streamingText = '';
    _thinkingText = '';
    _liveTools = [];
    _notices = [];
    _liveEvidence = const [];
    _liveWeakEvidence = 0;
    _detected = [];
    _newMemories = [];
    _pendingMemories = [];
    _lastResult = null;
    _usage = const AiUsage();
    _liveRunTokens = 0;
    _requirement = null;

    // Optimistic user bubble; replaced by the persisted message on completion.
    _messages = [
      ..._messages,
      ChatMessage(
        id: 'local_${DateTime.now().microsecondsSinceEpoch}',
        conversationId: conversation.id,
        role: MessageRole.user,
        content: message,
        createdAt: DateTime.now(),
      ),
    ];
    _notifyNow();

    final run = ++_runSeq;
    var finished = false;
    _token = CancellationToken();
    try {
      await for (final event in services.harness.run(
        AgentRunRequest(
          conversationId: conversation.id,
          userMessage: message,
          noteId: noteId,
          mode: effectiveMode,
          profileId: profileId ?? _profileId,
          skills: skills,
          grounding: _grounding,
          directive: directive,
          cancellationToken: _token,
          approvalHandler: _handleApproval,
        ),
      )) {
        switch (event) {
          case RunStarted():
            break;
          case RequirementReady():
            _requirement = event.requirement;
            break;
          case EvidenceRetrieved():
            _liveEvidence = event.citations;
            _liveWeakEvidence = event.weakCount;
            _notifyNow();
            break;
          case AssistantTurnStarted():
            // The previous turn's reasoning belongs to that turn. Clear it as
            // soon as a new turn starts so the tail cannot keep showing
            // "已思考" while the model is actually working again.
            if (_thinkingText.isNotEmpty) {
              _thinkingText = '';
              _notifyNow();
            }
            break;
          case TextDelta():
            _streamingText += event.text;
            _notifySoon();
            break;
          case ThinkingDelta():
            _thinkingText += event.text;
            _notifySoon();
            break;
          case ToolCallStarted():
            _liveTools.add(
              LiveToolCall(
                id: event.call.id,
                name: event.call.name,
                label: event.tool.label,
              ),
            );
            _notifyNow();
            break;
          case ToolCallFinished():
            final index = _liveTools.indexWhere(
              (tool) => tool.id == event.call.id,
            );
            final summary = event.result.content.replaceAll('\n', ' ').trim();
            if (index >= 0) {
              _liveTools[index]
                ..status = event.result.ok ? 'ok' : 'error'
                ..summary = summary.length > 160
                    ? '${summary.substring(0, 160)}…'
                    : summary;
            }
            _notifyNow();
            break;
          case ApprovalRequested():
            _pendingApproval = PendingApproval(
              request: event.request,
              completer: Completer<ApprovalDecision>(),
            );
            _notifyNow();
            break;
          case ApprovalResolved():
            _pendingApproval = null;
            _notifyNow();
            break;
          case UsageUpdated():
            _usage = event.usage;
            _liveRunTokens += event.usage.totalTokens;
            // Remember the real prompt size of the last request; after the
            // transcript has been reloaded this calibrates the estimate.
            _measuredPromptTokens = event.usage.promptTokens;
            _notifySoon();
            break;
          case ContextCompacted():
            _notices.add('已压缩较早的历史对话，摘要已保存');
            _notifyNow();
            break;
          case MemoriesUpdated():
            _newMemories.addAll(event.memories);
            _notifyNow();
            break;
          case DetectedEvent():
            _detected.add(event);
            _notifyNow();
            break;
          case NoticeEvent():
            _notices.add(event.message);
            _notifyNow();
            break;
          case RunFinished():
            _lastResult = event.result;
            // The assistant message is already persisted at this point, so the
            // visible turn can end here. Waiting for the stream to close (it
            // stays alive while memories are extracted and the title is
            // regenerated) kept "正在生成…" on a finished answer for seconds.
            // Streamed text is kept until the reload swaps in the transcript in
            // one synchronous step, so the answer never blinks out.
            _streamingText = event.result.text;
            finished = true;
            _notifyNow();
            if (run == _runSeq) await _finishVisibleRun();
            break;
          case MemoryProposed():
            _pendingMemories = [..._pendingMemories, ...event.candidates];
            _notifyNow();
            break;
          case RunFailed():
            _error = event.message;
            _notifyNow();
            break;
        }
      }
    } catch (error, stack) {
      _error = '$error';
      AppLogger.instance.warn(
        'chat',
        'Run failed',
        error: error,
        stackTrace: stack,
      );
    } finally {
      if (run != _runSeq) {
        // A newer run owns the visible turn now; leave its state alone and
        // only keep the sidebar honest about the title this run may have
        // generated.
        try {
          await refreshConversations();
        } catch (_) {}
      } else {
        _token = null;
        _pendingApproval = null;
        if (finished) {
          // Progress and title may have changed after the answer was shown.
          try {
            await refreshConversations();
          } catch (error, stack) {
            AppLogger.instance.warn(
              'chat',
              'Refreshing conversations failed',
              error: error,
              stackTrace: stack,
            );
          }
        } else {
          try {
            await _reloadCurrent();
          } catch (error, stack) {
            // Keep the answer on screen even if the conversation cannot be
            // reloaded: dropping the streamed text here would make a completed
            // run look like it never produced anything.
            AppLogger.instance.warn(
              'chat',
              'Reload failed',
              error: error,
              stackTrace: stack,
            );
          }
          // Covers a reload that could not run at all (for example the open
          // conversation was deleted mid-run); the successful path has already
          // cleared the streaming flag with the messages swap.
          if (_streaming) _adoptStreamedAnswer();
        }
        _notifyNow();
      }
    }
  }

  void _adoptStreamedAnswer() {
    final text = _streamingText.trim();
    if (text.isNotEmpty && _current != null) {
      _messages = [
        ..._messages,
        ChatMessage(
          id: 'local_final_${DateTime.now().microsecondsSinceEpoch}',
          conversationId: _current!.id,
          role: MessageRole.assistant,
          content: text,
          createdAt: DateTime.now(),
        ),
      ];
    }
    _streaming = false;
    _streamingText = '';
    _thinkingText = '';
    _liveTools = [];
  }

  /// Ends the visible turn: swaps the streamed tail for the persisted
  /// transcript and clears the "streaming" state.
  /// Re-reads the conversation's lifetime token total from the usage log.
  ///
  /// The in-flight counter is cleared only after the new value is in hand, so
  /// the meter never blinks to zero while switching from the live estimate to
  /// the recorded figure.
  Future<void> _refreshConversationUsage() async {
    final id = _current?.id;
    if (id == null) {
      _conversationUsage = ConversationUsage.empty;
      _liveRunTokens = 0;
      return;
    }
    try {
      _conversationUsage = await services.usageDao.forConversation(id);
    } catch (error, stack) {
      AppLogger.instance.warn(
        'chat',
        'Reading conversation usage failed',
        error: error,
        stackTrace: stack,
      );
    }
    _liveRunTokens = 0;
  }

  Future<void> _finishVisibleRun() async {
    try {
      await _reloadCurrent();
    } catch (error, stack) {
      AppLogger.instance.warn(
        'chat',
        'Reload after finish failed',
        error: error,
        stackTrace: stack,
      );
      if (_streaming) _adoptStreamedAnswer();
    }
  }

  Future<ApprovalDecision> _handleApproval(ApprovalRequest request) {
    final pending = _pendingApproval;
    // The harness emits ApprovalRequested immediately before awaiting this
    // handler; reuse the completer created for that event.
    if (pending != null && pending.request.id == request.id) {
      return pending.completer.future;
    }
    final completer = Completer<ApprovalDecision>();
    _pendingApproval = PendingApproval(request: request, completer: completer);
    _notifyNow();
    return completer.future;
  }

  void resolveApproval(
    bool approved, {
    bool alwaysAllow = false,
    String? reason,
  }) {
    final pending = _pendingApproval;
    if (pending == null) return;
    if (!pending.completer.isCompleted) {
      pending.completer.complete(
        ApprovalDecision(
          approved: approved,
          alwaysAllow: alwaysAllow,
          reason: reason,
        ),
      );
    }
    _pendingApproval = null;
    _notifyNow();
  }

  /// Compacts the conversation on demand, from the "/" menu.
  ///
  /// Returns null when there was nothing left to summarise (the conversation
  /// is shorter than the verbatim tail), when the run was busy, or when a
  /// compaction is already in flight. While it runs, [compacting] is true so
  /// the composer can show progress and queue anything the user types.
  Future<CompactionReport?> compactConversation() async {
    final current = _current;
    if (current == null || _streaming || _compacting) return null;
    _compacting = true;
    _compactPhase = '读取对话';
    _compactStartedAt = DateTime.now();
    _notifyNow();
    try {
      final report = await services.contextManager.compactNow(
        conversationId: current.id,
        onPhase: (phase) {
          if (_disposed || !_compacting) return;
          _compactPhase = phase;
          _notifyNow();
        },
      );
      if (!report.changed) return null;
      _current = await services.conversations.get(current.id) ?? current;
      // One line, same wording as the automatic path: how much history went
      // away and what the context costs now. The header meter recalculates
      // from the refreshed conversation, so the ring moves with this number.
      _notices.add(
        '已压缩 ${report.messagesSummarized} 条历史对话'
        '（约 ${Formats.tokens(report.tokensAfter)} tokens）',
      );
      _notifyNow();
      return report;
    } catch (error, stack) {
      _error = '压缩失败：$error';
      AppLogger.instance.warn(
        'chat',
        'Compaction failed',
        error: error,
        stackTrace: stack,
      );
      _notifyNow();
      return null;
    } finally {
      _compacting = false;
      _compactPhase = '';
      _compactStartedAt = null;
      _notifyNow();
    }
  }

  Future<void> stop() async {
    _token?.cancel('用户中止');
    _notifyNow();
  }

  Future<void> _reloadCurrent() async {
    final current = _current;
    if (current == null) return;
    final conversation =
        await services.conversations.get(current.id) ?? current;
    final messages = await services.conversations.messages(
      current.id,
      limit: 500,
    );
    _current = conversation;
    _messages = messages;
    _calibrateEstimate();
    _liveTools = [];
    // Swap the streamed tail for the persisted messages in one synchronous
    // step. If the state is notified between the two, the answer is neither in
    // the tail (no longer streaming) nor in the list (not loaded yet), which is
    // the visible collapse reported after an agent run.
    _streaming = false;
    _streamingText = '';
    _thinkingText = '';
    await _refreshConversationUsage();
    await refreshConversations();
  }

  Future<TaskCreation?> acceptDetected(DetectedEvent event) async {
    final creation = await services.taskService.createFromCommitment(
      kind: event.kind,
      title: event.title,
      detail: event.detail,
      at: event.at,
      sourceNoteId: event.sourceNoteId,
    );
    _detected.remove(event);
    _notifyNow();
    return creation;
  }

  void dismissDetected(DetectedEvent event) {
    _detected.remove(event);
    _notifyNow();
  }

  void clearNewMemories() {
    _newMemories = [];
    _notifyNow();
  }

  Future<void> acceptMemories() async {
    if (_pendingMemories.isEmpty) return;
    final saved = await services.memoryService.remember(
      _pendingMemories,
      sourceConversationId: _current?.id,
    );
    _newMemories.addAll(saved);
    _pendingMemories = [];
    _notifyNow();
  }

  void dismissMemories() {
    _pendingMemories = [];
    _notifyNow();
  }

  /// Estimated size of the conversation body that will be sent next.
  ///
  /// The rolling summary replaces every message it covers, which is what makes
  /// the ring drop right after a compaction.
  int _bodyTokens() {
    final current = _current;
    final covered = current?.summaryUpToSeq ?? 0;
    final summaryLength = current?.summary?.length ?? 0;
    if (identical(_bodyMessages, _messages) &&
        _bodyCovered == covered &&
        _bodySummaryLength == summaryLength) {
      return _bodyValue;
    }
    const estimator = TokenEstimator();
    var total = 0;
    final summary = current?.summary?.trim();
    if (summary != null && summary.isNotEmpty) {
      total += estimator.estimateText(summary) + 16;
    }
    for (final message in _messages) {
      if (message.seq > 0 && message.seq <= covered) continue;
      total += estimator.estimateText(message.content) + 24;
    }
    _bodyMessages = _messages;
    _bodyCovered = covered;
    _bodySummaryLength = summaryLength;
    _bodyValue = total;
    return total;
  }

  /// System prompt and tool definitions, which every request pays for but the
  /// transcript does not show. Before the first measurement of this session
  /// they are estimated from the registered tools; after it, the measured
  /// overhead wins.
  int _baseOverhead() {
    final cached = _defaultOverhead;
    if (cached != null) return cached;
    const estimator = TokenEstimator();
    // Identity, safety, runtime and requirement scaffolding.
    var total = 900;
    for (final tool in services.toolRegistry.all) {
      total += 30 + estimator.estimateText(tool.description);
      try {
        total += estimator.estimateText(jsonEncode(tool.inputSchema));
      } catch (_) {
        // A third-party tool may carry a schema that is not plain JSON; the
        // description alone is still a usable estimate.
        total += 120;
      }
    }
    _defaultOverhead = total;
    return total;
  }

  /// Learned offset between the measured prompt and the estimated body: system
  /// prompt, tool definitions and the tool-call scaffolding we do not model.
  void _calibrateEstimate() {
    if (_measuredPromptTokens <= 0) return;
    final body = _bodyTokens();
    _overheadTokens = math.max(0, _measuredPromptTokens - body);
  }

  void _notifyNow() {
    if (_disposed) return;
    notifyListeners();
  }

  void _notifySoon() {
    if (_disposed) return;
    if (_notifyTimer?.isActive ?? false) return;
    _notifyTimer = Timer(const Duration(milliseconds: 32), () {
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    services.settings.removeListener(_onSettingsChanged);
    _notifyTimer?.cancel();
    _token?.cancel('disposed');
    super.dispose();
  }
}
