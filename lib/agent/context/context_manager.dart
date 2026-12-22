// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import '../../ai/models.dart';
import '../../core/cancellation.dart';
import '../../core/json.dart';
import '../../core/text_tools.dart';
import '../../data/database/conversation_dao.dart';
import '../../domain/app_settings.dart';
import '../../domain/conversation.dart';
import '../harness/agent_types.dart';
import 'budget.dart';
import 'compactor.dart';

/// What a manual "/compact" actually did, so the UI can say so truthfully.
class CompactionReport {
  const CompactionReport({
    required this.messagesBefore,
    required this.messagesSummarized,
    required this.messagesKept,
    required this.summaryChars,
    required this.coveredUpToSeq,
    this.tokensBefore = 0,
    this.tokensAfter = 0,
  });

  final int messagesBefore;
  final int messagesSummarized;
  final int messagesKept;
  final int summaryChars;
  final int coveredUpToSeq;

  /// Estimated request size before and after, so the report can answer "how
  /// much did this actually save" instead of only counting messages.
  final int tokensBefore;
  final int tokensAfter;

  static const empty = CompactionReport(
    messagesBefore: 0,
    messagesSummarized: 0,
    messagesKept: 0,
    summaryChars: 0,
    coveredUpToSeq: 0,
  );

  bool get changed => messagesSummarized > 0;

  /// Share of the request removed by the compaction, 0-1.
  double get savedRatio => tokensBefore <= 0
      ? 0
      : ((tokensBefore - tokensAfter) / tokensBefore).clamp(0.0, 1.0);
}

class ContextBuildResult {
  const ContextBuildResult({
    required this.messages,
    required this.estimatedTokens,
    this.compacted = false,
    this.summary,
  });

  final List<AiMessage> messages;
  final int estimatedTokens;
  final bool compacted;
  final String? summary;
}

/// Assembles the working context within a token budget. It keeps a persisted
/// rolling summary, preserves tool-call/result pairs and never drops the pinned
/// requirement contract (which lives in the system message).
class ContextManager {
  ContextManager({
    required this.conversations,
    required this.compactor,
    required this.settings,
    this.estimator = const TokenEstimator(),
  });

  final ConversationDao conversations;
  final ContextCompactor compactor;
  final AppSettings Function() settings;
  final TokenEstimator estimator;

  /// How full the window may get before anything is summarised.
  ///
  /// A transcript that only ever grows at the end keeps its prefix — and
  /// therefore its cache — intact between messages. Dropping or rewriting the
  /// middle costs the whole prefix, so it is only worth it near the limit.
  static const double fillFactor = 0.8;

  /// After a compaction the transcript is cut back to this share of the body,
  /// so the next one is roughly [fillFactor] - [postCompactionFactor] of the
  /// window away instead of happening again on the very next message.
  static const double postCompactionFactor = 0.5;

  /// Segments kept before they are condensed into one.
  static const int maxSummarySegments = 4;

  Future<ContextBuildResult> build({
    required String systemPrompt,
    required String conversationId,
    required RequirementSpec requirement,
    required RunBudget budget,
    CancellationToken? cancellationToken,
    bool forceCompact = false,
    String contextBlock = '',
  }) async {
    final conversation = await conversations.get(conversationId);
    final all = await conversations.messages(conversationId, limit: 2000);
    var segments = await conversations.summaries(conversationId);

    final available = budget.availableContext;
    final systemTokens =
        estimator.estimateText(systemPrompt) +
        estimator.estimateText(contextBlock) +
        64;
    final bodyBudget = (available - systemTokens).clamp(2048, available);
    final covered = conversation?.summaryUpToSeq ?? 0;
    final compactionEnabled = settings().contextCompaction;
    final summaryTokens = segments.fold<int>(
      0,
      (sum, segment) => sum + estimator.estimateText(segment.content) + 24,
    );

    // Only messages the summaries do not cover are sent verbatim.
    final live = all.where((m) => m.seq > covered).toList();
    final fits =
        summaryTokens + _tokens(live) <=
        (available * fillFactor) - systemTokens;

    var tail = live;
    var dropped = const <ChatMessage>[];
    var compacted = false;

    if (!fits || forceCompact) {
      // Near (or past) the limit: keep only the recent half verbatim and
      // summarise the rest into a new, appended segment.
      tail = _takeTail(live, (bodyBudget * postCompactionFactor).toInt());
      _trimLeadingTools(tail);
      final tailStart = tail.isEmpty
          ? (live.isEmpty ? 0 : live.last.seq + 1)
          : tail.first.seq;
      final toSummarise = live.where((m) => m.seq < tailStart).toList();
      if (compactionEnabled && toSummarise.isNotEmpty) {
        final text = await compactor.compact(
          messages: toSummarise.map(_toAiMessage).toList(),
          requirement: requirement,
          cancellationToken: cancellationToken,
        );
        final written = await _appendSegment(
          conversationId: conversationId,
          seqStart: toSummarise.first.seq,
          seqEnd: toSummarise.last.seq,
          content: text,
          requirement: requirement,
          cancellationToken: cancellationToken,
        );
        if (written) {
          segments = await conversations.summaries(conversationId);
          compacted = true;
        } else {
          // Nothing was persisted to cover these turns. Saying so beats
          // dropping them without a trace.
          dropped = toSummarise;
        }
      } else if (!compactionEnabled) {
        dropped = toSummarise;
      }
    }

    final summaryText = segments.isEmpty
        ? null
        : segments.map((segment) => segment.content).join('\n\n');

    final tailMessages = [
      for (final message in tail)
        _withProviderContentBlocks(_toAiMessage(message), message),
    ];
    final messages = <AiMessage>[
      AiMessage(role: AiRole.system, content: systemPrompt),
      for (var i = 0; i < segments.length; i++)
        AiMessage(
          role: AiRole.system,
          content: _summaryMessage(i, segments[i]),
        ),
      if (dropped.isNotEmpty)
        AiMessage(
          role: AiRole.system,
          content:
              '<context_summary>早期对话 ${dropped.length} 条已省略（上下文压缩未启用）。</context_summary>',
        ),
      ...tailMessages,
    ];

    // Per-message context (open note, memories, evidence, clock, requirement)
    // rides on the last user message: everything before it — system message,
    // summaries, transcript — is then a valid prefix for the next request.
    if (contextBlock.trim().isNotEmpty) {
      final index = messages.lastIndexWhere((m) => m.role == AiRole.user);
      if (index >= 0) {
        messages[index] = AiMessage(
          role: AiRole.user,
          content: '$contextBlock\n\n${messages[index].content}',
        );
      }
    }

    var tokens = messages.fold<int>(
      0,
      (sum, message) => sum + estimator.estimateText(message.content) + 16,
    );
    // Final guard: drop the oldest non-system turns if the estimate still
    // exceeds the window.
    while (tokens > available && messages.length > 3) {
      final index = messages.indexWhere((m) => m.role != AiRole.system);
      if (index < 0 || index >= messages.length - 2) break;
      final removed = messages.removeAt(index);
      tokens -= estimator.estimateText(removed.content) + 16;
      _trimLeadingToolsOfAi(messages);
    }
    _retainOnlyPendingProviderBlocks(messages);

    return ContextBuildResult(
      messages: messages,
      estimatedTokens: tokens,
      compacted: compacted,
      summary: summaryText,
    );
  }

  /// Appends one summarised range and, once there are too many segments,
  /// condenses them into a single one. The merge is the only step that rewrites
  /// existing bytes, so it is deliberately rare.
  ///
  /// Returns false when the summary carries no content: covering a range of
  /// messages with an empty summary would delete them from every later request.
  Future<bool> _appendSegment({
    required String conversationId,
    required int seqStart,
    required int seqEnd,
    required String content,
    required RequirementSpec requirement,
    CancellationToken? cancellationToken,
  }) async {
    if (!isUsableSummary(content, minChars: 8)) return false;
    await conversations.appendSummary(
      conversationId: conversationId,
      seqStart: seqStart,
      seqEnd: seqEnd,
      content: content,
    );
    final segments = await conversations.summaries(conversationId);
    if (segments.length <= maxSummarySegments) return true;
    final merged = await compactor.compact(
      messages: const [],
      requirement: requirement,
      cancellationToken: cancellationToken,
      previousSummary: segments.map((segment) => segment.content).join('\n\n'),
    );
    if (!isUsableSummary(merged, minChars: 8)) return true;
    await conversations.mergeSummaries(
      conversationId: conversationId,
      content: merged,
    );
    return true;
  }

  List<ChatMessage> _takeTail(List<ChatMessage> all, int budget) {
    final tail = <ChatMessage>[];
    var tokens = 0;
    for (var i = all.length - 1; i >= 0; i--) {
      final message = all[i];
      final cost = estimator.estimateText(message.content) + 24;
      if (tail.isNotEmpty && tokens + cost > budget) break;
      tail.insert(0, message);
      tokens += cost;
    }
    return tail;
  }

  int _tokens(Iterable<ChatMessage> messages) => messages.fold<int>(
    0,
    (sum, message) => sum + estimator.estimateText(message.content) + 24,
  );

  String _summaryMessage(int index, ConversationSummary segment) {
    final header = index == 0
        ? '以下是本会话早前内容的保真摘要（第 1 段，覆盖到第 '
              '${segment.seqEnd} 条消息），继续任务时必须遵守其中的约束：'
        : '以下是本会话更早内容的保真摘要（第 ${index + 1} 段，覆盖到第 '
              '${segment.seqEnd} 条消息），与上一段合起来使用：';
    return '$header\n${segment.content.trim()}';
  }

  /// Compacts the conversation right now, without waiting for a run to hit
  /// the budget.
  ///
  /// Fidelity over ratio: the transcript is handed to the summariser with a
  /// much larger per-message cap than the automatic path. The new summary is
  /// appended as its own segment (so the segments already in the prompt keep
  /// their bytes) and the last [keepRecent] messages stay verbatim.
  Future<CompactionReport> compactNow({
    required String conversationId,
    int keepRecent = 6,
    CancellationToken? cancellationToken,
    void Function(String phase)? onPhase,
  }) async {
    onPhase?.call('读取对话');
    final conversation = await conversations.get(conversationId);
    final all = await conversations.messages(conversationId, limit: 2000);
    if (all.length <= keepRecent) return CompactionReport.empty;

    final cutoff = all.length - keepRecent;
    final older = all.sublist(0, cutoff);
    final covered = conversation?.summaryUpToSeq ?? 0;
    final uncovered = older.where((m) => m.seq > covered).toList();
    if (uncovered.isEmpty) return CompactionReport.empty;

    String? firstUser;
    for (final message in all) {
      if (message.role == MessageRole.user &&
          message.content.trim().isNotEmpty) {
        firstUser = message.content.trim();
        break;
      }
    }
    final goal = TextTools.truncate(
      firstUser ?? conversation?.title ?? '继续此前的对话',
      160,
    );
    final requirement = RequirementSpec(goal: goal, rewrittenQuery: goal);

    onPhase?.call('生成保真摘要');
    final summary = await compactor.compact(
      messages: uncovered.map(_toAiMessage).toList(),
      requirement: requirement,
      cancellationToken: cancellationToken,
      perMessageChars: 1600,
      maxTranscriptTokens: 60000,
    );
    if (!isUsableSummary(summary)) return CompactionReport.empty;
    // What the prompt cost before this pass, so the report compares like with
    // like: previous summaries + the full transcript, then the new summary +
    // the kept tail. Reading the segments after the append would count the new
    // summary on both sides and inflate the "before" number.
    final beforeSegments = await conversations.summaries(conversationId);
    final beforeSummaryTokens = beforeSegments.fold<int>(
      0,
      (sum, segment) => sum + estimator.estimateText(segment.content) + 24,
    );
    onPhase?.call('写入摘要');
    final written = await _appendSegment(
      conversationId: conversationId,
      seqStart: uncovered.first.seq,
      seqEnd: uncovered.last.seq,
      content: summary,
      requirement: requirement,
      cancellationToken: cancellationToken,
    );
    if (!written) return CompactionReport.empty;

    final segments = await conversations.summaries(conversationId);
    final kept = all.sublist(cutoff);
    // Only the part that was still sent verbatim counts as "before": messages
    // already covered by an older summary were not in the prompt.
    final live = all.where((m) => m.seq > covered).toList();
    final summaryTokens = segments.fold<int>(
      0,
      (sum, segment) => sum + estimator.estimateText(segment.content) + 24,
    );
    return CompactionReport(
      messagesBefore: all.length,
      messagesSummarized: uncovered.length,
      messagesKept: kept.length,
      summaryChars: summary.length,
      coveredUpToSeq: uncovered.last.seq,
      tokensBefore: beforeSummaryTokens + _tokens(live),
      tokensAfter: summaryTokens + _tokens(kept),
    );
  }

  AiMessage _toAiMessage(ChatMessage message) {
    switch (message.role) {
      case MessageRole.system:
        return AiMessage(role: AiRole.system, content: message.content);
      case MessageRole.user:
        return AiMessage(role: AiRole.user, content: message.content);
      case MessageRole.assistant:
        return AiMessage(
          role: AiRole.assistant,
          content: message.content,
          toolCalls: message.toolCalls,
        );
      case MessageRole.tool:
        return AiMessage(
          role: AiRole.tool,
          content: message.content,
          toolCallId: message.toolCallId,
          toolName: message.toolName,
        );
    }
  }

  AiMessage _withProviderContentBlocks(AiMessage target, ChatMessage source) {
    if (target.role != AiRole.assistant) return target;
    // Older builds stored the same field under an Anthropic-specific key.
    // Keep reading it so conversations created before the generic name are
    // still resumable.
    final raw =
        source.meta['providerContentBlocks'] ??
        source.meta['anthropicContentBlocks'];
    final blocks = Json.asList(raw).whereType<Map>().map(Json.asMap).toList();
    if (blocks.isEmpty) return target;
    return AiMessage(
      role: target.role,
      content: target.content,
      toolCalls: target.toolCalls,
      providerContentBlocks: blocks,
    );
  }

  /// Only the latest assistant turn can still have pending tool results. Its
  /// provider-native blocks must be replayed; older turns may omit them.
  /// Anthropic thinking blocks can be invalidated by a rewritten conversation
  /// prefix, so leave the historical ones out.
  void _retainOnlyPendingProviderBlocks(List<AiMessage> messages) {
    var lastAssistant = -1;
    for (var i = messages.length - 1; i >= 0; i--) {
      if (messages[i].role == AiRole.assistant) {
        lastAssistant = i;
        break;
      }
    }

    var hasToolResult = false;
    if (lastAssistant >= 0) {
      for (var i = lastAssistant + 1; i < messages.length; i++) {
        final role = messages[i].role;
        if (role == AiRole.tool) {
          hasToolResult = true;
        } else if (role == AiRole.user || role == AiRole.assistant) {
          hasToolResult = false;
          break;
        }
      }
    }

    for (var i = 0; i < messages.length; i++) {
      if (i == lastAssistant && hasToolResult) continue;
      final message = messages[i];
      if (message.providerContentBlocks.isEmpty) continue;
      messages[i] = AiMessage(
        role: message.role,
        content: message.content,
        toolCalls: message.toolCalls,
        toolCallId: message.toolCallId,
        toolName: message.toolName,
        images: message.images,
      );
    }
  }

  void _trimLeadingTools(List<ChatMessage> messages) {
    while (messages.isNotEmpty && messages.first.role == MessageRole.tool) {
      messages.removeAt(0);
    }
  }

  void _trimLeadingToolsOfAi(List<AiMessage> messages) {
    while (messages.isNotEmpty && messages.first.role == AiRole.tool) {
      messages.removeAt(0);
    }
  }
}
