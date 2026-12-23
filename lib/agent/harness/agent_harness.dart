// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';

import 'package:uuid/uuid.dart';

import '../../ai/ai_client.dart';
import '../../ai/models.dart';
import '../../ai/provider.dart';
import '../../ai/tool_call_accumulator.dart';
import '../../core/cancellation.dart';
import '../../core/event_bus.dart';
import '../../core/logger.dart';
import '../../core/text_tools.dart';
import '../../data/database/conversation_dao.dart';
import '../../data/database/event_dao.dart';
import '../../data/database/note_dao.dart';
import '../../domain/attachment.dart';
import '../../domain/conversation.dart';
import '../../domain/memory.dart';
import '../../domain/note.dart';
import '../../domain/tool_call.dart';
import '../../services/settings_store.dart';
import '../context/budget.dart';
import '../context/context_manager.dart';
import '../context/prompt_reuse.dart';
import '../ask/ask_grounding.dart';
import '../ask/ask_policy.dart';
import '../context/requirement_rewriter.dart';
import '../events/commitment_extractor.dart';
import '../memory/memory_curator.dart';
import '../memory/memory_service.dart';
import '../multiagent/profiles.dart';
import '../prompts/agent_prompts.dart';
import '../rag/retriever.dart';
import '../skills/skill_registry.dart';
import '../tools/tool.dart';
import '../tools/tool_deps.dart';
import '../tools/tool_registry.dart';
import 'agent_types.dart';
import 'conversation_titles.dart';

/// The Agent Harness.
///
/// The loop is model-driven: every turn asks the provider for native tool
/// calls, executes them under policy, feeds the results back, and stops when
/// the model answers or the run budget is exhausted. There is no prompt-level
/// JSON protocol and no hard-coded "ReAct step" parsing.
class AgentHarness {
  AgentHarness({
    required this.settings,
    required this.conversations,
    required this.notes,
    required this.contextManager,
    required this.requirementRewriter,
    required this.tools,
    required this.toolDependencies,
    required this.skills,
    required this.memory,
    required this.retriever,
    required this.usage,
    required this.events,
    required this.aiClient,
    this.memoryCurator,
    this.reflection,
    this.commitments,
    PromptReuseTracker? promptReuse,
  }) : _promptReuse = promptReuse ?? PromptReuseTracker();

  final SettingsStore settings;
  final ConversationDao conversations;
  final NoteDao notes;
  final ContextManager contextManager;
  final RequirementRewriter requirementRewriter;
  final ToolRegistry tools;
  final ToolDependencies toolDependencies;
  final SkillRegistry skills;
  final MemoryService memory;
  final RagRetriever retriever;
  final UsageDao usage;
  final EventBus events;
  final AiClient? Function() aiClient;
  final MemoryCurator? memoryCurator;
  final ReflectionService? reflection;
  final CommitmentExtractor? commitments;
  final PromptReuseTracker _promptReuse;

  final Uuid _uuid = const Uuid();

  Stream<AgentEvent> run(AgentRunRequest request) async* {
    final startedAt = DateTime.now();
    final runId = _uuid.v4();
    final userMessage = request.userMessage.trim();
    final client = aiClient();

    var conversation = await conversations.get(request.conversationId);
    conversation ??= await conversations.create(
      title: TextTools.truncate(userMessage, 30),
      mode: request.mode.name,
      specialistId: request.profileId,
    );
    final conversationId = conversation.id;
    // Name the conversation from its first message right away. The model gets
    // a chance to improve the title after the answer, but the history list must
    // never keep showing "新的对话" when that call fails or is skipped.
    await _ensureFallbackTitle(conversation, userMessage);
    final profile = AgentProfiles.byId(
      request.profileId ?? settings.settings.defaultAgentId,
    );

    yield RunStarted(
      runId: runId,
      conversationId: conversationId,
      userMessage: userMessage,
      mode: request.mode,
      profileId: profile.id,
    );

    if (client == null) {
      final userRecord = await conversations.append(
        ChatMessage(
          id: _uuid.v4(),
          conversationId: conversationId,
          role: MessageRole.user,
          content: userMessage,
          createdAt: DateTime.now(),
        ),
      );
      final message = await _persistAssistant(
        conversationId,
        'AI 服务尚未配置。请在「设置 → AI 服务」中填写提供商、模型与 API Key。',
        status: MessageStatus.error,
      );
      yield RunFinished(
        AgentRunResult(
          runId: runId,
          conversationId: conversationId,
          userMessageId: userRecord.id,
          assistantMessageId: message.id,
          text: message.content,
          stopReason: AgentStopReason.error,
          error: 'AI 服务未配置',
          duration: DateTime.now().difference(startedAt),
        ),
      );
      return;
    }

    final prior = await conversations.messages(conversationId, limit: 400);
    final currentNote = request.noteId == null
        ? null
        : await notes.get(request.noteId!);

    // Recall before rewriting: the requirement contract decides whether to
    // stop and ask a question, and a memory like "call me 哥哥" already
    // answers "叫我什么". Without this the harness asked the user something
    // it had been told in another conversation.
    final memories = settings.settings.memoryEnabled
        ? await memory.recall(
            userMessage,
            limit: settings.settings.memoryRecallLimit,
            includePinned: true,
          )
        : <Memory>[];
    final memoryBlock = memory.formatForPrompt(memories);

    // Only the first turn of a brand-new Agent conversation gets the smaller
    // route. Follow-up turns keep the full context, and Ask/plan keep their
    // own policies. Attachments, explicit skills and UI directives are always
    // tasks even on a first turn.
    FirstTurnDecision? firstTurn;
    final useFirstTurnRouter =
        prior.isEmpty &&
        !request.isSubAgent &&
        request.mode == AgentMode.agent &&
        request.skills.isEmpty &&
        request.attachments.isEmpty &&
        (request.directive == null || request.directive!.trim().isEmpty);
    if (useFirstTurnRouter) {
      final routeStarted = Stopwatch()..start();
      firstTurn = await requirementRewriter.rewriteFirstTurn(
        userMessage: userMessage,
        profilePrompt: profile.systemPrompt,
        customInstructions: settings.settings.customInstructions ?? '',
        memoryBlock: memoryBlock,
      );
      final route = firstTurn == null
          ? 'fallback'
          : firstTurn.isChat
          ? 'chat'
          : 'task';
      AppLogger.instance.debug(
        'agent',
        'first-turn route=$route (${routeStarted.elapsedMilliseconds}ms)',
        data: {'runId': runId, 'conversationId': conversationId},
      );
      final reply = firstTurn?.reply;
      if (reply != null) {
        final userRecord = await _appendUserMessage(
          conversationId: conversationId,
          content: userMessage,
        );
        final replyMessage = await conversations.append(
          ChatMessage(
            id: _uuid.v4(),
            conversationId: conversationId,
            role: MessageRole.assistant,
            content: reply,
            createdAt: DateTime.now(),
            meta: {'turn': 1, 'finishReason': 'stop', 'firstTurnRoute': 'chat'},
          ),
        );
        yield AssistantTurnStarted(messageId: replyMessage.id, turn: 1);
        yield TextDelta(reply);
        final result = AgentRunResult(
          runId: runId,
          conversationId: conversationId,
          userMessageId: userRecord.id,
          assistantMessageId: replyMessage.id,
          text: reply,
          turns: 1,
          stopReason: AgentStopReason.complete,
          duration: DateTime.now().difference(startedAt),
        );
        events.publish(
          DomainEvent(
            type: 'agent.run.completed',
            payload: {
              'runId': runId,
              'conversationId': conversationId,
              'turns': 1,
              'stopReason': AgentStopReason.complete.name,
            },
          ),
        );
        yield RunFinished(result);
        return;
      }
    }

    final requirement =
        firstTurn?.requirement ??
        await requirementRewriter.rewrite(
          userMessage: userMessage,
          history: prior,
          currentNote: currentNote,
          profilePrompt: profile.systemPrompt,
          memoryBlock: memoryBlock,
        );
    yield RequirementReady(requirement);

    final userRecord = await _appendUserMessage(
      conversationId: conversationId,
      content: userMessage,
    );

    if (requirement.needsClarification &&
        requirement.clarifyingQuestions.isNotEmpty) {
      final questions = requirement.clarifyingQuestions.take(3).toList();
      final text =
          '在开始之前，我需要确认 ${questions.length} 件事：\n\n'
          '${questions.asMap().entries.map((e) => '${e.key + 1}. ${e.value}').join('\n')}';
      final message = await conversations.append(
        ChatMessage(
          id: _uuid.v4(),
          conversationId: conversationId,
          role: MessageRole.assistant,
          content: text,
          createdAt: DateTime.now(),
          meta: {'clarification': questions},
        ),
      );
      yield RunFinished(
        AgentRunResult(
          runId: runId,
          conversationId: conversationId,
          userMessageId: userRecord.id,
          assistantMessageId: message.id,
          text: text,
          stopReason: AgentStopReason.clarification,
          requirement: requirement,
          duration: DateTime.now().difference(startedAt),
        ),
      );
      return;
    }

    final provider = client.config;
    final budget = RunBudget(
      maxTurns: request.maxTurns ?? settings.settings.agentMaxTurns,
      tokenBudget: request.tokenBudget ?? settings.settings.agentTokenBudget,
      deadline: DateTime.now().add(const Duration(minutes: 15)),
      contextWindow: provider.effectiveContextWindow,
      maxOutputTokens: provider.effectiveMaxOutput,
    );

    final skillCatalog = skills.catalogPrompt();

    final sourceLedger = AskSourceLedger();
    var citations = <Citation>[];
    var evidenceBlock = '';
    var weakEvidence = 0;
    // Note recall is not a 问答-only affordance. An Agent-mode turn that never
    // called `note_search` used to answer from the model's own knowledge even
    // when a strongly matching note existed, with no citation to show for it.
    // Strong evidence is now injected in every mode; the weaker fallback stays
    // limited to 问答 so it does not clutter tool-driven runs.
    try {
      final evidence = await retriever.retrieve(
        requirement.rewrittenQuery,
        topK: settings.settings.ragTopK,
      );
      final usable = request.mode == AgentMode.ask
          ? evidence
          : evidence.where((item) => !item.weak).toList();
      weakEvidence = usable.where((item) => item.weak).length;
      if (usable.isNotEmpty) {
        final buffer = StringBuffer('<evidence source="local_notes">\n');
        for (final item in usable) {
          final index = sourceLedger.add(item.citation, weak: item.weak);
          buffer.writeln(
            '[S$index] 《${item.noteTitle}》'
            '${item.chunk.heading == null || item.chunk.heading!.isEmpty ? '' : ' · ${item.chunk.heading}'}'
            '${item.weak ? '（弱相关，仅供参考）' : ''}',
          );
          // Small-to-big: the matched chunk is the pointer, the surrounding
          // section is what the model actually reads.
          buffer.writeln(TextTools.truncate(item.context, 1600));
          buffer.writeln();
        }
        buffer.writeln('</evidence>');
        evidenceBlock = buffer.toString();
        citations = sourceLedger.citations;
      }
      if (request.mode == AgentMode.ask) {
        yield EvidenceRetrieved(
          citations: citations,
          weakCount: weakEvidence,
          noteCount: citations.map((item) => item.noteId).toSet().length,
        );
      }
    } catch (_) {}

    final strictNotes =
        request.mode == AgentMode.ask &&
        request.grounding == AskGrounding.notesOnly;
    // In strict mode the model may still call note tools, but it must not
    // answer from its own knowledge. The prose is held back until the turn is
    // audited: streaming text cannot be un-said once the user has read it.

    final systemParts = _buildSystemPrompt(
      profile: profile,
      requirement: requirement,
      currentNote: currentNote,
      memoryBlock: memoryBlock,
      skillCatalog: skillCatalog,
      skillRequest: _skillRequestBlock(request.skills),
      evidence: evidenceBlock,
      language: _languageInstruction(requirement.language),
      mode: request.mode.name,
      grounding: request.grounding,
      directive: request.directive ?? '',
    );
    final systemPrompt = systemParts.stable;

    ContextBuildResult context;
    try {
      context = await contextManager.build(
        systemPrompt: systemPrompt,
        conversationId: conversationId,
        requirement: requirement,
        budget: budget,
        cancellationToken: request.cancellationToken,
        contextBlock: systemParts.context,
      );
    } catch (error, stack) {
      AppLogger.instance.error(
        'agent',
        'Context build failed',
        error: error,
        stackTrace: stack,
      );
      final message = await _persistAssistant(
        conversationId,
        '构建上下文失败：$error',
        status: MessageStatus.error,
      );
      yield RunFinished(
        AgentRunResult(
          runId: runId,
          conversationId: conversationId,
          userMessageId: userRecord.id,
          assistantMessageId: message.id,
          text: message.content,
          stopReason: AgentStopReason.error,
          error: '$error',
          requirement: requirement,
          duration: DateTime.now().difference(startedAt),
        ),
      );
      return;
    }

    var messages = context.messages;
    var estimatedTokens = context.estimatedTokens;
    var compacted = context.compacted;

    final disabledTools = <String>{};
    if (!settings.settings.networkToolsEnabled) {
      disabledTools.addAll(['web_fetch', 'web_search']);
    }
    if (!settings.settings.shellEnabled) {
      disabledTools.addAll(['shell_run', 'skill_run_script']);
    }
    var toolDefs = tools.resolve(
      mode: request.mode,
      allowedTools: profile.allowedTools,
      disabledTools: disabledTools,
      includeDestructive: request.mode != AgentMode.ask,
    );
    if (request.mode == AgentMode.ask) {
      // 问答 is a reading mode: only local-knowledge tools. No web, no tasks,
      // no shell, no skills that can produce side effects. The note tools stay
      // available for enumeration even when automatic retrieval found a match.
      toolDefs = AskPolicy.visibleTools(toolDefs);
    }
    final aiTools = toolDefs
        .map(
          (tool) => AiToolDefinition(
            name: tool.name,
            description: tool.description,
            inputSchema: tool.inputSchema,
          ),
        )
        .toList();

    final alwaysAllowed = <String>{};
    final allCalls = <ToolCall>[];
    final artifacts = <Object?>[];
    final callSignatures = <String, int>{};
    var hadError = false;
    var enumerated = false;
    var usedCurrentTime = false;
    var turn = 0;
    PromptReuse? firstReuse;
    String? finalText;
    String? finalMessageId;
    var finalCitations = const <Citation>[];
    var stopReason = AgentStopReason.complete;

    try {
      while (true) {
        request.cancellationToken?.throwIfCancelled();
        if (budget.isExhausted || turn >= budget.maxTurns) {
          stopReason = budget.isTurnExhausted
              ? AgentStopReason.maxTurns
              : AgentStopReason.tokenBudget;
          break;
        }

        if (turn > 0 &&
            settings.settings.contextCompaction &&
            estimatedTokens >
                budget.availableContext * ContextManager.fillFactor) {
          final rebuilt = await contextManager.build(
            systemPrompt: systemPrompt,
            conversationId: conversationId,
            requirement: requirement,
            budget: budget,
            cancellationToken: request.cancellationToken,
            forceCompact: true,
            contextBlock: systemParts.context,
          );
          if (rebuilt.estimatedTokens < estimatedTokens) {
            messages = rebuilt.messages;
            estimatedTokens = rebuilt.estimatedTokens;
            compacted = true;
            yield ContextCompacted(
              summary: rebuilt.summary ?? '已压缩较早对话',
              messagesBefore: context.messages.length,
              messagesAfter: rebuilt.messages.length,
            );
          }
        }

        budget.nextTurn();
        turn++;
        final turnMessageId = _uuid.v4();
        final reuse = _promptReuse.measure(
          conversationId: conversationId,
          tools: aiTools,
          systemPrompt: systemPrompt,
          stablePrompt: systemParts.stable,
          messages: messages,
        );
        firstReuse ??= reuse;
        AppLogger.instance.debug(
          'agent',
          'prompt≈${reuse.promptTokens} reuse≈${reuse.reusedTokens} '
              '(${(reuse.ratio * 100).toStringAsFixed(1)}%) '
              'stable≈${reuse.stableTokens} '
              '(tools≈${reuse.toolTokens} head≈${reuse.headTokens})',
          data: {'runId': runId, 'turn': turn, 'cache': reuse.toJson()},
        );
        yield AssistantTurnStarted(messageId: turnMessageId, turn: turn);

        final textBuffer = StringBuffer();
        final thinkingBuffer = StringBuffer();
        final accumulator = ToolCallAccumulator();
        var finishReason = AiFinishReason.stop;
        var contentBlocks = const <Map<String, Object?>>[];
        var emittedText = false;
        AiError? streamError;
        var attempts = 0;
        var rebuiltForOverflow = false;

        while (true) {
          attempts++;
          textBuffer.clear();
          thinkingBuffer.clear();
          accumulator.clear();
          emittedText = false;
          streamError = null;
          finishReason = AiFinishReason.stop;
          contentBlocks = const [];

          try {
            await for (final event in client.stream(
              AiRequest(
                model: request.model ?? provider.defaultModel,
                messages: messages,
                tools: aiTools,
                toolChoice: AiToolChoice.auto,
                temperature: profile.temperature,
                maxOutputTokens: provider.effectiveMaxOutput,
              ),
              cancellationToken: request.cancellationToken,
            )) {
              request.cancellationToken?.throwIfCancelled();
              switch (event) {
                case AiTextDelta():
                  emittedText = true;
                  textBuffer.write(event.text);
                  // Strict 问答 is audited as a whole answer; showing the
                  // stream would leak model knowledge before the citation
                  // check. The answer appears in one piece on RunFinished.
                  if (!strictNotes) yield TextDelta(event.text);
                  break;
                case AiThinkingDelta():
                  thinkingBuffer.write(event.text);
                  yield ThinkingDelta(event.text);
                  break;
                case AiToolCallDelta():
                  accumulator.add(event);
                  break;
                case AiUsageEvent():
                  budget.recordUsage(event.usage);
                  yield UsageUpdated(
                    usage: event.usage,
                    promptTokens: budget.usedPromptTokens,
                    remainingTokens: budget.remainingTokens,
                    turn: turn,
                  );
                  break;
                case AiDone():
                  finishReason = event.finishReason;
                  if (event.contentBlocks.isNotEmpty) {
                    contentBlocks = event.contentBlocks;
                  }
                  if (event.usage != null) budget.recordUsage(event.usage!);
                  break;
                case AiError():
                  streamError = event;
                  break;
              }
              if (streamError != null) break;
            }
          } on OperationCancelledException {
            rethrow;
          } on AiProviderException catch (error) {
            streamError = AiError(
              message: error.message,
              code: error.code ?? 'provider_error',
              statusCode: error.statusCode,
              retryable: (error.statusCode ?? 500) >= 500,
            );
          } catch (error) {
            streamError = AiError(
              message: '模型调用失败：$error',
              code: 'provider_exception',
              retryable: false,
            );
          }

          if (streamError == null) break;

          if (_isContextOverflow(streamError) && attempts <= 2) {
            yield const NoticeEvent('上下文超出模型限制，正在压缩后重试…', level: 'warn');
            final rebuilt = await contextManager.build(
              systemPrompt: systemPrompt,
              conversationId: conversationId,
              requirement: requirement,
              budget: budget,
              cancellationToken: request.cancellationToken,
              forceCompact: true,
              contextBlock: systemParts.context,
            );
            messages = rebuilt.messages;
            estimatedTokens = rebuilt.estimatedTokens;
            compacted = true;
            rebuiltForOverflow = true;
            continue;
          }
          if (streamError.retryable && !emittedText && attempts <= 3) {
            yield NoticeEvent('模型服务暂时不可用，正在重试（$attempts/3）…', level: 'warn');
            await Future<void>.delayed(Duration(milliseconds: 700 * attempts));
            continue;
          }
          break;
        }

        if (streamError != null) {
          throw AiProviderException(
            streamError.message,
            statusCode: streamError.statusCode,
            code: streamError.code,
          );
        }
        if (rebuiltForOverflow) {
          // The turn was empty; try once more if budget allows.
          if (turn < budget.maxTurns) continue;
        }

        final calls = accumulator.build();
        var assistantText = textBuffer.toString();
        final thinking = thinkingBuffer.toString();

        // 问答 is the only mode where the prose is checked against the
        // citation namespace. Strict mode goes one step further: a factual
        // answer with no non-weak note source is not allowed to stand, even
        // when the model wrote a confident one. The stream was withheld, so
        // only the audited text ever reaches the user.
        AskCitationAudit? audit;
        var strictReplaced = false;
        if (calls.isEmpty && request.mode == AgentMode.ask) {
          final allowUncited =
              _allowsUncitedDirective(request.directive) ||
              usedCurrentTime ||
              (enumerated &&
                  AskSourceLedger.looksLikeEnumeration(assistantText));
          audit = sourceLedger.audit(assistantText, allowUncited: allowUncited);
          if (strictNotes && !audit.strictAllows()) {
            assistantText = _strictGapMessage(userMessage);
            strictReplaced = true;
            audit = sourceLedger.audit(assistantText);
          } else {
            assistantText = audit.sanitized;
          }
        } else if (strictNotes) {
          // A preamble before tool calls is not the answer. Drop it so it
          // cannot leak into the replayed transcript.
          assistantText = '';
        }

        var answerCitations = citations;
        if (calls.isEmpty && request.mode == AgentMode.ask) {
          final checked = audit;
          if (strictNotes) {
            answerCitations = checked != null && checked.hasStrongRefs
                ? checked.cited
                : const [];
          } else {
            answerCitations = checked != null && checked.hasRefs
                ? checked.cited
                : citations;
          }
        }

        final assistantMessage = await conversations.append(
          ChatMessage(
            id: turnMessageId,
            conversationId: conversationId,
            role: MessageRole.assistant,
            content: assistantText,
            thinking: thinking.isEmpty ? null : thinking,
            toolCalls: calls,
            citations: calls.isEmpty ? answerCitations : const [],
            artifacts: calls.isEmpty
                ? artifacts.whereType<Artifact>().toList()
                : const [],
            status: MessageStatus.complete,
            createdAt: DateTime.now(),
            meta: {
              'turn': turn,
              'finishReason': finishReason.name,
              if (request.mode == AgentMode.ask)
                'grounding': request.grounding.name,
              if (audit != null)
                'citationAudit': audit.toJson(
                  strict: strictNotes,
                  replaced: strictReplaced,
                ),
              if (contentBlocks.isNotEmpty)
                'providerContentBlocks': contentBlocks,
            },
          ),
        );
        estimatedTokens += TextTools.estimateTokens(assistantText) + 24;
        final assistantTurnMessage = AiMessage(
          role: AiRole.assistant,
          content: assistantText,
          toolCalls: calls,
          providerContentBlocks: contentBlocks,
        );

        if (calls.isEmpty) {
          messages.add(assistantTurnMessage);
          finalText = assistantText.trim();
          finalMessageId = assistantMessage.id;
          finalCitations = answerCitations;
          if (finalText.isEmpty) {
            finalText = '模型没有返回内容，请重试或更换模型。';
            finalMessageId = (await _persistAssistant(
              conversationId,
              finalText,
            )).id;
          }
          stopReason = AgentStopReason.complete;
          break;
        }

        final toolResultMessages = <AiMessage>[];
        final addedSourcesThisTurn = <(int, AskSource)>[];
        for (final call in calls) {
          request.cancellationToken?.throwIfCancelled();
          allCalls.add(call);
          final signature = '${call.name}:${call.argumentsJson}';
          callSignatures[signature] = (callSignatures[signature] ?? 0) + 1;

          final tool = tools.get(call.name);
          ToolResult? result;

          if (tool == null) {
            result = ToolResult.error(
              tools.unknownToolMessage(call.name),
              code: 'unknown_tool',
            );
            yield NoticeEvent(
              '模型调用了不存在的工具：${call.name}，已让它改用相近的工具',
              level: 'warn',
            );
          } else {
            final approvalMode =
                request.approvalMode ?? settings.settings.approvalMode;
            if (_needsApproval(tool, approvalMode, alwaysAllowed)) {
              final approvalRequest = ApprovalRequest(
                id: _uuid.v4(),
                call: call,
                tool: tool,
                reason: '工具「${tool.label}」属于 ${tool.risk.name} 风险操作，需要你的确认。',
                argumentsPreview: TextTools.truncate(call.argumentsJson, 400),
              );
              yield ApprovalRequested(approvalRequest);
              final handler = request.approvalHandler;
              final decision = handler == null
                  ? const ApprovalDecision(
                      approved: false,
                      reason: '没有可用的确认处理器',
                    )
                  : await handler(approvalRequest);
              yield ApprovalResolved(
                requestId: approvalRequest.id,
                approved: decision.approved,
              );
              if (decision.alwaysAllow) alwaysAllowed.add(tool.name);
              if (!decision.approved) {
                result = ToolResult.error(
                  decision.reason ?? '用户拒绝了该操作',
                  code: 'denied',
                );
              }
            }

            if (result == null) {
              yield ToolCallStarted(call: call, tool: tool, turn: turn);
              final callStarted = DateTime.now();
              final notices = <(String, String)>[];
              result = await tools.executeCall(
                call,
                ToolContext(
                  dependencies: toolDependencies,
                  runId: runId,
                  conversationId: conversationId,
                  userMessage: userMessage,
                  currentNote: currentNote,
                  mode: request.mode.name,
                  subagentDepth:
                      (request.metadata['depth'] as num?)?.toInt() ?? 0,
                  cancellationToken: request.cancellationToken,
                  onNotice: (message, {level = 'info'}) {
                    notices.add((message, level));
                  },
                ),
              );
              for (final notice in notices) {
                yield NoticeEvent(notice.$1, level: notice.$2);
              }
              yield ToolCallFinished(
                call: call,
                tool: tool,
                result: result,
                approved: true,
                duration: DateTime.now().difference(callStarted),
              );
            }
          }

          final toolResult = result;
          if (!toolResult.ok) hadError = true;
          final addedSources = sourceLedger.addAll(toolResult.citations);
          citations = sourceLedger.citations;
          artifacts.addAll(toolResult.artifacts);
          if (request.mode == AgentMode.ask && addedSources.isNotEmpty) {
            // Tool results use local labels ("片段 N") in 问答. The [S#]
            // mapping is emitted once after the whole tool group below, so it
            // can never split a tool_calls message from its tool results.
            addedSourcesThisTurn.addAll(addedSources);
          }
          if (toolResult.ok) {
            if (call.name == 'current_time') usedCurrentTime = true;
            if (call.name == 'note_list' ||
                call.name == 'note_list_categories' ||
                call.name == 'note_list_tags') {
              enumerated = true;
            }
          }

          await conversations.append(
            ChatMessage(
              id: _uuid.v4(),
              conversationId: conversationId,
              role: MessageRole.tool,
              content: toolResult.content,
              toolCallId: call.id,
              toolName: call.name,
              citations: toolResult.citations,
              artifacts: toolResult.artifacts,
              status: toolResult.ok
                  ? MessageStatus.complete
                  : MessageStatus.error,
              createdAt: DateTime.now(),
              meta: {
                'risk': tool?.risk.name ?? 'unknown',
                'durationMs': toolResult.duration.inMilliseconds,
              },
            ),
          );
          estimatedTokens += TextTools.estimateTokens(toolResult.content) + 24;
          toolResultMessages.add(
            AiMessage(
              role: AiRole.tool,
              content: toolResult.content,
              toolCallId: call.id,
              toolName: call.name,
            ),
          );
        }

        final sourceIndex =
            request.mode == AgentMode.ask && addedSourcesThisTurn.isNotEmpty
            ? sourceLedger.sourceIndexBlock(addedSourcesThisTurn)
            : null;
        messages.addAll(
          assistantToolTurnMessages(
            assistant: assistantTurnMessage,
            toolResults: toolResultMessages,
            sourceIndex: sourceIndex,
          ),
        );
        if (sourceIndex != null) {
          estimatedTokens += TextTools.estimateTokens(sourceIndex);
        }

        final repeated = callSignatures.entries
            .where((entry) => entry.value >= 3)
            .toList();
        if (repeated.isNotEmpty) {
          final toolName = repeated.first.key.split(':').first;
          final nudge =
              '<system_note>检测到重复调用工具 $toolName。'
              '如果缺少信息，请改用其他方法或直接向用户说明；不要重复同样的调用。</system_note>';
          messages.add(AiMessage(role: AiRole.system, content: nudge));
          estimatedTokens += TextTools.estimateTokens(nudge);
          if (callSignatures.values.any((value) => value >= 5)) {
            stopReason = AgentStopReason.maxTurns;
            break;
          }
        }
      }

      if (finalText == null) {
        if (strictNotes) {
          // A strict turn that ran out of budget must not be rescued by an
          // un-audited wrap-up: that is exactly the model-knowledge path the
          // switch promises to close.
          finalText = _strictGapMessage(userMessage);
          finalCitations = const [];
          finalMessageId = (await _persistAssistant(
            conversationId,
            finalText,
          )).id;
        } else {
          final wrap = await _wrapUp(
            conversationId: conversationId,
            client: client,
            messages: messages,
            budget: budget,
            request: request,
          );
          finalCitations = citations;
          if (wrap != null) {
            finalText = wrap.text;
            finalMessageId = wrap.messageId;
          } else {
            finalText = '已达到本次运行预算，请缩小任务范围，或继续对话以完成剩余部分。';
            finalMessageId = (await _persistAssistant(
              conversationId,
              finalText,
            )).id;
          }
        }
      }

      String resolvedMessageId;
      if (finalMessageId != null) {
        resolvedMessageId = finalMessageId;
      } else {
        resolvedMessageId = (await _persistAssistant(
          conversationId,
          finalText,
        )).id;
      }

      final result = AgentRunResult(
        runId: runId,
        conversationId: conversationId,
        userMessageId: userRecord.id,
        assistantMessageId: resolvedMessageId,
        text: finalText,
        citations: finalCitations,
        toolCalls: allCalls,
        usage: AiUsage(
          promptTokens: budget.usedPromptTokens,
          completionTokens: budget.usedCompletionTokens,
          totalTokens: budget.usedTokens,
        ),
        turns: turn,
        stopReason: stopReason,
        requirement: requirement,
        artifacts: artifacts,
        duration: DateTime.now().difference(startedAt),
      );

      await usage.record(
        runId: runId,
        provider: provider.name,
        model: request.model ?? provider.defaultModel,
        promptTokens: result.usage.promptTokens,
        completionTokens: result.usage.completionTokens,
        totalTokens: result.usage.totalTokens,
        meta: {
          'turns': turn,
          'compacted': compacted,
          'tools': allCalls.length,
          'cached': result.usage.cachedTokens,
          'cache': (firstReuse ?? PromptReuse.none).toJson(),
        },
      );
      events.publish(
        DomainEvent(
          type: 'agent.run.completed',
          payload: {
            'runId': runId,
            'conversationId': conversationId,
            'turns': turn,
            'stopReason': stopReason.name,
          },
        ),
      );
      yield RunFinished(result);

      // Post-processing follows the final answer so the UI is not blocked by
      // memory extraction or commitment detection.
      final followUps = request.isSubAgent
          ? const <AgentEvent>[]
          : await _postProcess(
              client: client,
              request: request,
              conversationId: conversationId,
              userMessage: userMessage,
              assistantText: result.text,
              hadError: hadError,
              toolCalls: allCalls,
              requirement: requirement,
            );
      for (final event in followUps) {
        yield event;
      }
    } on OperationCancelledException {
      final message = await _persistAssistant(
        conversationId,
        '操作已取消。',
        status: MessageStatus.cancelled,
      );
      yield RunFinished(
        AgentRunResult(
          runId: runId,
          conversationId: conversationId,
          userMessageId: userRecord.id,
          assistantMessageId: message.id,
          text: '操作已取消。',
          stopReason: AgentStopReason.cancelled,
          requirement: requirement,
          duration: DateTime.now().difference(startedAt),
        ),
      );
    } catch (error, stack) {
      AppLogger.instance.error(
        'agent',
        'Run failed',
        error: error,
        stackTrace: stack,
      );
      final message = await _persistAssistant(
        conversationId,
        '抱歉，本次运行失败：${_friendlyError(error)}',
        status: MessageStatus.error,
      );
      yield RunFailed(message: _friendlyError(error));
      yield RunFinished(
        AgentRunResult(
          runId: runId,
          conversationId: conversationId,
          userMessageId: userRecord.id,
          assistantMessageId: message.id,
          text: message.content,
          stopReason: AgentStopReason.error,
          error: _friendlyError(error),
          requirement: requirement,
          duration: DateTime.now().difference(startedAt),
        ),
      );
    }
  }

  /// The deterministic answer for a strict 问答 turn that found no note
  /// evidence. It must never contain model knowledge: that is the promise the
  ///「仅依据笔记」switch makes.
  /// A quiz may ask a question without decorating it with a citation. The
  /// answer is judged by the same strict rule as any other factual turn.
  bool _allowsUncitedDirective(String? directive) {
    if (directive == null || directive.trim().isEmpty) return false;
    return directive.contains('考考我') ||
        directive.contains('自测') ||
        directive.contains('出题');
  }

  String _strictGapMessage(String question) {
    final topic = TextTools.truncate(
      question.replaceAll(RegExp(r'\s+'), ' ').trim(),
      80,
    );
    return '你的笔记里没有找到能回答「$topic」的内容。\n\n'
        '「仅依据笔记」已开启，所以我不会用模型自己的知识补答。\n'
        '可以补充一篇相关笔记、关闭「仅依据笔记」再问，或者切到 Agent 模式。';
  }

  /// The composer attaches skills by name; the directive makes the model load
  /// the body first without ever putting that sentence into the user's bubble.
  String _skillRequestBlock(List<String> skills) {
    final names = <String>{
      for (final name in skills)
        if (name.trim().isNotEmpty) name.trim(),
    }.toList();
    if (names.isEmpty) return '';
    final listed = names.map((name) => '`$name`').join('、');
    return '用户在本轮消息里指定了技能：$listed。\n'
        '- 回答前必须先调用 `skill_view` 读取该技能的正文，再严格按正文里的步骤执行；'
        '不要只凭技能名猜测流程。\n'
        '- 用户消息里的 `/技能名` 只是引用写法，不是要执行的命令。\n'
        '- 如果消息里只有技能名、没有具体任务，读取正文后说明它能做什么、'
        '开始前还需要用户补充什么。';
  }

  SystemPrompt _buildSystemPrompt({
    required AgentProfile profile,
    required RequirementSpec requirement,
    required Note? currentNote,
    required String memoryBlock,
    required String skillCatalog,
    required String skillRequest,
    required String evidence,
    required String language,
    required String mode,
    required AskGrounding grounding,
    required String directive,
  }) {
    final noteContext = currentNote == null
        ? null
        : TextTools.truncate(currentNote.plainText, 2600);
    return AgentPrompts.buildSystem(
      profilePrompt: profile.systemPrompt,
      languageInstruction: language,
      now: DateTime.now(),
      mode: mode,
      grounding: grounding,
      directive: directive,
      currentNote: currentNote,
      noteContext: noteContext,
      memoryBlock: memoryBlock,
      skillCatalog: skillCatalog,
      skillRequest: skillRequest,
      evidence: evidence,
      requirementBlock: requirement.toPromptBlock(),
      customInstructions: settings.settings.customInstructions ?? '',
    );
  }

  String _languageInstruction(String language) => switch (language) {
    'en' => 'Always answer in English.',
    'zh-TW' => '請始終使用繁體中文回答。',
    'ru' => 'Всегда отвечайте на русском языке.',
    _ => '始终使用简体中文回答。',
  };

  bool _needsApproval(
    ToolDefinition tool,
    String approvalMode,
    Set<String> alwaysAllowed,
  ) {
    if (alwaysAllowed.contains(tool.name)) return false;
    if (approvalMode == 'never') return false;
    if (tool.requiresApproval || tool.risk == ToolRisk.high) return true;
    if (approvalMode == 'all' && tool.risk == ToolRisk.medium) return true;
    return false;
  }

  bool _isContextOverflow(AiError error) {
    final text = error.message.toLowerCase();
    return text.contains('context') ||
        text.contains('too long') ||
        text.contains('maximum context') ||
        text.contains('上下文') ||
        (text.contains('token') && text.contains('limit'));
  }

  Future<ChatMessage> _persistAssistant(
    String conversationId,
    String content, {
    MessageStatus status = MessageStatus.complete,
  }) {
    return conversations.append(
      ChatMessage(
        id: _uuid.v4(),
        conversationId: conversationId,
        role: MessageRole.assistant,
        content: content,
        status: status,
        createdAt: DateTime.now(),
      ),
    );
  }

  Future<({String text, String messageId})?> _wrapUp({
    required String conversationId,
    required AiClient client,
    required List<AiMessage> messages,
    required RunBudget budget,
    required AgentRunRequest request,
  }) async {
    final nudge = const AiMessage(
      role: AiRole.system,
      content:
          '本次运行已接近预算上限。请停止调用工具，基于已有信息直接给出最终答案。'
          '如果仍有未完成部分，明确说明未完成内容与下一步建议。',
    );
    final buffer = StringBuffer();
    try {
      await for (final event in client.stream(
        AiRequest(
          model: request.model ?? client.config.defaultModel,
          messages: [...messages, nudge],
          tools: const [],
          toolChoice: AiToolChoice.none,
          temperature: 0.4,
          maxOutputTokens: 2000,
        ),
        cancellationToken: request.cancellationToken,
      )) {
        switch (event) {
          case AiTextDelta():
            buffer.write(event.text);
            break;
          case AiUsageEvent():
            budget.recordUsage(event.usage);
            break;
          case AiDone():
            if (event.usage != null) budget.recordUsage(event.usage!);
            break;
          case AiError():
            return null;
          default:
            break;
        }
      }
      final text = buffer.toString().trim();
      if (text.isEmpty) return null;
      final message = await _persistAssistant(conversationId, text);
      return (text: text, messageId: message.id);
    } catch (_) {
      return null;
    }
  }

  String _friendlyError(Object error) {
    if (error is AiProviderException) return error.message;
    return '$error';
  }

  Future<ChatMessage> _appendUserMessage({
    required String conversationId,
    required String content,
  }) async {
    final record = await conversations.append(
      ChatMessage(
        id: _uuid.v4(),
        conversationId: conversationId,
        role: MessageRole.user,
        content: content,
        createdAt: DateTime.now(),
      ),
    );
    events.publish(
      DomainEvent(
        type: 'conversation.message',
        payload: {'conversationId': conversationId, 'text': content},
      ),
    );
    return record;
  }

  Future<List<AgentEvent>> _postProcess({
    required AiClient client,
    required AgentRunRequest request,
    required String conversationId,
    required String userMessage,
    required String assistantText,
    required bool hadError,
    required List<ToolCall> toolCalls,
    required RequirementSpec requirement,
  }) async {
    final followUps = <AgentEvent>[];
    // Every step is isolated: a failing memory extraction or commitment
    // detection used to abort the rest of post-processing, which is how the
    // automatic conversation title silently never got written.
    var messages = const <ChatMessage>[];
    try {
      messages = await conversations.messages(conversationId, limit: 40);
    } catch (error, stack) {
      AppLogger.instance.warn(
        'agent',
        'Loading messages for post-processing failed',
        error: error,
        stackTrace: stack,
      );
    }
    final firstUserMessage = _firstUserMessage(messages) ?? userMessage;

    final newMemories = <Memory>[];
    if (memoryCurator != null && !hadError) {
      try {
        if (settings.settings.memoryWriteMode == 'confirm') {
          final candidates = await memoryCurator!.extractCandidates(
            messages: messages,
            userMessage: userMessage,
            assistantText: assistantText,
          );
          if (candidates.isNotEmpty) {
            followUps.add(MemoryProposed(candidates));
          }
        } else {
          newMemories.addAll(
            await memoryCurator!.curate(
              messages: messages,
              userMessage: userMessage,
              assistantText: assistantText,
              conversationId: conversationId,
            ),
          );
        }
      } catch (error, stack) {
        AppLogger.instance.warn(
          'memory',
          'Memory extraction failed',
          error: error,
          stackTrace: stack,
        );
      }
    }
    if (reflection != null && hadError) {
      try {
        newMemories.addAll(
          await reflection!.reflect(
            goal: requirement.goal,
            outcome: assistantText,
            toolSummary: toolCalls.map((c) => c.name).toList(),
            hadError: hadError,
            conversationId: conversationId,
          ),
        );
      } catch (error, stack) {
        AppLogger.instance.warn(
          'memory',
          'Reflection failed',
          error: error,
          stackTrace: stack,
        );
      }
    }
    if (newMemories.isNotEmpty) {
      followUps.add(MemoriesUpdated(newMemories));
    }
    // The agent may have created the reminder itself. Offering the same thing
    // as an "add a todo?" card on top of it made people accept it and end up
    // with two identical rows, so a run that already wrote a task/event does
    // not propose commitments again.
    final wroteTask = runCreatedTask(toolCalls);
    if (commitments != null &&
        !wroteTask &&
        _mayContainCommitment('$userMessage\n$assistantText')) {
      try {
        final suggestions = await commitments!.detect(
          text: '$userMessage\n$assistantText',
          sourceConversationId: conversationId,
        );
        for (final suggestion in suggestions) {
          followUps.add(
            DetectedEvent(
              kind: suggestion.kind,
              title: suggestion.title,
              detail: suggestion.detail,
              at: suggestion.at,
              confidence: suggestion.confidence,
            ),
          );
        }
      } catch (error, stack) {
        AppLogger.instance.warn(
          'agent',
          'Commitment detection failed',
          error: error,
          stackTrace: stack,
        );
      }
    }
    if (settings.settings.autoTitle) {
      await _maybeGenerateTitle(
        client: client,
        conversationId: conversationId,
        firstUserMessage: firstUserMessage,
        userMessage: userMessage,
        assistantText: assistantText,
      );
    }
    try {
      events.publish(
        DomainEvent(
          type: 'conversation.updated',
          payload: {'conversationId': conversationId},
        ),
      );
    } catch (_) {
      // Post-processing must never affect the user-visible result.
    }
    return followUps;
  }

  String? _firstUserMessage(List<ChatMessage> messages) {
    for (final message in messages) {
      if (message.role == MessageRole.user &&
          message.content.trim().isNotEmpty) {
        return message.content;
      }
    }
    return null;
  }

  Future<void> _ensureFallbackTitle(
    Conversation conversation,
    String userMessage,
  ) async {
    if (!ConversationTitles.isAutomatic(conversation.title, userMessage)) {
      return;
    }
    final fallback = ConversationTitles.fallback(userMessage);
    if (fallback.isEmpty || fallback == ConversationTitles.placeholder) return;
    try {
      await conversations.update(conversation.id, title: fallback);
    } catch (error, stack) {
      AppLogger.instance.warn(
        'agent',
        'Writing the fallback title failed',
        error: error,
        stackTrace: stack,
      );
    }
  }

  bool _mayContainCommitment(String text) {
    return RegExp(
      r'明天|今天|后天|下周|周[一二三四五六日]|月\d{1,2}[日号]|\d{1,2}[点时]|会议|截止|提醒|ddl|deadline|tomorrow|next week',
      caseSensitive: false,
    ).hasMatch(text);
  }

  Future<void> _maybeGenerateTitle({
    required AiClient client,
    required String conversationId,
    required String firstUserMessage,
    required String userMessage,
    required String assistantText,
  }) async {
    final conversation = await conversations.get(conversationId);
    if (conversation == null) return;
    // Only replace a title this app produced: either the placeholder, the
    // truncated first message the harness writes, or the deterministic
    // fallback. A title the user renamed stays untouched.
    if (!ConversationTitles.isAutomatic(conversation.title, firstUserMessage)) {
      return;
    }
    try {
      final response = await client.complete(
        AiRequest(
          model: client.config.fastModel ?? client.config.defaultModel,
          messages: [
            AiMessage(
              role: AiRole.user,
              content: AgentPrompts.titlePrompt(userMessage, assistantText),
            ),
          ],
          temperature: 0.3,
          // Reasoning models spend the whole budget on thinking before they
          // emit a single title character; 64 tokens made every title request
          // come back empty (finish reason: length) and left the history list
          // on the placeholder.
          maxOutputTokens: 512,
        ),
        cancellationToken: null,
      );
      final title = response.text.trim().replaceAll(RegExp(r'["“”\n]'), '');
      if (title.isEmpty) {
        AppLogger.instance.warn(
          'title',
          'The model returned an empty title',
          data: {
            'finish': response.finishReason.name,
            'thinking': response.thinking.length,
            'reasoningTokens': response.usage.reasoningTokens,
          },
        );
        return;
      }
      if (title.length > 60) return;
      await conversations.update(conversationId, title: title);
    } catch (error, stack) {
      AppLogger.instance.warn(
        'title',
        'Generating the conversation title failed',
        error: error,
        stackTrace: stack,
      );
    }
  }
}

/// The messages that complete one assistant tool-calling turn.
///
/// OpenAI-compatible providers require every `tool` message that answers a
/// `tool_calls` assistant message to follow it immediately. 问答's source
/// index is a system note, not a tool result, so it is appended after the
/// whole tool group. That keeps the request protocol-valid and append-only:
/// the next request still starts with this request's exact prefix, so the
/// provider's prefix cache can keep reusing it.
List<AiMessage> assistantToolTurnMessages({
  required AiMessage assistant,
  required List<AiMessage> toolResults,
  String? sourceIndex,
}) => [
  assistant,
  ...toolResults,
  if (sourceIndex != null && sourceIndex.isNotEmpty)
    AiMessage(role: AiRole.system, content: sourceIndex),
];

/// Tools that write a reminder/event; a run using one of them has already done
/// what a commitment suggestion would offer to do.
const Set<String> taskWritingTools = {'task_create', 'calendar_create'};

/// Whether a finished run created a task or calendar event itself.
bool runCreatedTask(Iterable<ToolCall> calls) =>
    calls.any((call) => taskWritingTools.contains(call.name));
