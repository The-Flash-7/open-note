// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/agent/harness/agent_harness.dart';
import 'package:open_note/agent/context/prompt_reuse.dart';
import 'package:open_note/agent/harness/agent_types.dart';
import 'package:open_note/agent/prompts/agent_prompts.dart';
import 'package:open_note/agent/rag/chunker.dart';
import 'package:open_note/agent/tools/tool.dart';
import 'package:open_note/agent/tools/tool_registry.dart';
import 'package:open_note/ai/models.dart';
import 'package:open_note/core/text_tools.dart';
import 'package:open_note/domain/memory.dart';
import 'package:open_note/domain/note.dart';
import 'package:open_note/domain/tool_call.dart';

void main() {
  group('TextTools', () {
    test('CJK bigrams for FTS', () {
      expect(TextTools.toSearchText('会议纪要'), contains('议纪'));
      expect(TextTools.toSearchText('OpenNote 会议'), contains('opennote'));
    });

    test('topic terms keep the subject and drop function words', () {
      final terms = TextTools.topicTerms('周报怎么写');
      expect(terms, contains('周报'));
      expect(terms, isNot(contains('怎么')));
      expect(TextTools.topicTerms('会议纪要'), contains('议纪'));
    });

    test('token estimate is non-trivial', () {
      expect(TextTools.estimateTokens('hello world'), greaterThan(1));
      expect(TextTools.estimateTokens('你好，世界'), greaterThan(2));
    });
  });

  group('MarkdownChunker', () {
    test('keeps heading path and respects size', () {
      final markdown = [
        '# Project',
        '## Decisions',
        for (var i = 0; i < 30; i++) '决定 $i：这是一段用于测试分块的内容。' * 3,
        '## Tasks',
        '- 跟进 A\n- 跟进 B',
      ].join('\n\n');
      final chunks = const MarkdownChunker(
        maxTokens: 200,
        overlapTokens: 20,
      ).chunk(markdown);
      expect(chunks.length, greaterThan(1));
      expect(chunks.any((c) => c.heading.contains('Project')), isTrue);
      for (final chunk in chunks) {
        expect(chunk.content.trim(), isNotEmpty);
      }
    });
  });

  test('sections stay whole and every chunk fits the embed window', () {
    final markdown = [
      '# Top',
      '## Alpha',
      for (var i = 0; i < 24; i++) '段落$i：这是用于测试分块的内容。' * 2,
      '## Beta',
      for (var i = 0; i < 24; i++) '另一段$i：这是另一个章节的内容。' * 2,
    ].join('\n\n');
    final chunks = const MarkdownChunker().chunk(markdown);
    expect(chunks.length, greaterThan(2));
    expect(chunks.every((c) => c.heading.startsWith('Top')), isTrue);
    expect(chunks.any((c) => c.content.contains('## Beta')), isTrue);
    // The embedding engine truncates at 512 tokens; 420 is the safe budget.
    for (final chunk in chunks) {
      expect(chunk.tokenCount, lessThanOrEqualTo(420));
    }
  });

  group('Memory', () {
    test('recent high-confidence memory scores higher', () {
      final now = DateTime(2026, 11, 30);
      final fresh = Memory(
        id: 'a',
        layer: MemoryLayer.semantic,
        kind: MemoryKind.preference,
        title: '偏好',
        content: '结论先行',
        confidence: 0.9,
        importance: 0.8,
        lastAccessedAt: now,
      );
      final old = Memory(
        id: 'b',
        layer: MemoryLayer.semantic,
        kind: MemoryKind.fact,
        title: '旧事实',
        content: '很久以前',
        confidence: 0.4,
        importance: 0.3,
        lastAccessedAt: now.subtract(const Duration(days: 300)),
      );
      expect(
        fresh.relevanceScore(now: now),
        greaterThan(old.relevanceScore(now: now)),
      );
    });
  });

  group('ToolRegistry', () {
    ToolDefinition makeTool() => ToolDefinition(
      name: 'demo_echo',
      description: 'echo',
      readOnly: true,
      inputSchema: const {
        'type': 'object',
        'properties': {
          'text': {'type': 'string'},
          'count': {'type': 'integer'},
        },
        'required': ['text'],
      },
      handler: (context, args) async =>
          ToolResult.ok(content: '${args['text']} x${args['count'] ?? 1}'),
    );

    test('validates required parameters and coerces integers', () {
      final registry = ToolRegistry();
      final tool = makeTool();
      expect(registry.validate(tool, {}), isNotNull);
      final args = <String, dynamic>{'text': 'hi', 'count': '3'};
      expect(registry.validate(tool, args), isNull);
      expect(args['count'], 3);
    });

    test('accepts the natural name a model reaches for', () {
      final registry = ToolRegistry()
        ..register(
          ToolDefinition(
            name: 'note_search',
            description: 'search notes',
            readOnly: true,
            inputSchema: const {'type': 'object', 'properties': {}},
            handler: (_, __) async => ToolResult.ok(content: 'ok'),
          ),
        );
      expect(registry.get('search_notes')?.name, 'note_search');
      expect(registry.get('Search-Notes')?.name, 'note_search');
      expect(registry.get('note_search')?.name, 'note_search');
      expect(registry.get('definitely_not_a_tool'), isNull);
      expect(
        registry.unknownToolMessage('note_serch'),
        contains('note_search'),
      );
    });

    test('resolves ask mode to read-only tools', () {
      final registry = ToolRegistry()
        ..register(makeTool())
        ..register(
          ToolDefinition(
            name: 'demo_delete',
            description: 'delete',
            risk: ToolRisk.high,
            readOnly: false,
            inputSchema: const {'type': 'object', 'properties': {}},
            handler: (_, __) async => ToolResult.ok(content: 'ok'),
          ),
        );
      final ask = registry.resolve(mode: AgentMode.ask);
      expect(ask.map((t) => t.name), contains('demo_echo'));
      expect(ask.map((t) => t.name), isNot(contains('demo_delete')));
    });
  });

  group('tool turn transcript', () {
    const calls = [
      ToolCall(id: 'call-1', name: 'note_search', argumentsJson: '{}'),
      ToolCall(id: 'call-2', name: 'note_read', argumentsJson: '{}'),
    ];
    const assistant = AiMessage(role: AiRole.assistant, toolCalls: calls);
    const toolResults = [
      AiMessage(
        role: AiRole.tool,
        toolCallId: 'call-1',
        toolName: 'note_search',
        content: '片段 1',
      ),
      AiMessage(
        role: AiRole.tool,
        toolCallId: 'call-2',
        toolName: 'note_read',
        content: '片段 2',
      ),
    ];

    test('source index follows every tool result', () {
      final messages = assistantToolTurnMessages(
        assistant: assistant,
        toolResults: toolResults,
        sourceIndex: '<source_index>\n[S1] 《笔记》\n</source_index>',
      );

      expect(messages.map((m) => m.role), [
        AiRole.assistant,
        AiRole.tool,
        AiRole.tool,
        AiRole.system,
      ]);
      expect(messages.first.toolCalls.map((c) => c.id), ['call-1', 'call-2']);
      expect(
        messages.where((m) => m.role == AiRole.tool).map((m) => m.toolCallId),
        ['call-1', 'call-2'],
      );
      expect(messages.last.content, contains('[S1]'));
    });

    test('no new sources means no extra system message', () {
      final messages = assistantToolTurnMessages(
        assistant: assistant,
        toolResults: toolResults,
      );

      expect(messages, hasLength(3));
      expect(messages.every((m) => m.role != AiRole.system), isTrue);
    });
  });

  group('commitment suggestions', () {
    ToolCall call(String name) =>
        ToolCall(id: 'c', name: name, argumentsJson: '{}');

    test('a run that already created a task offers no suggestion', () {
      expect(runCreatedTask([call('task_create')]), isTrue);
      expect(runCreatedTask([call('calendar_create')]), isTrue);
      expect(runCreatedTask([call('note_search'), call('task_list')]), isFalse);
      expect(runCreatedTask(const []), isFalse);
    });
  });

  group('system prompt layout', () {
    SystemPrompt build({String requirement = '', String evidence = ''}) =>
        AgentPrompts.buildSystem(
          profilePrompt: '你是严谨的研究助手。',
          languageInstruction: '始终使用简体中文回答。',
          now: DateTime(2026, 12, 1, 9, 41),
          mode: 'agent',
          currentNote: const Note(
            id: 'n1',
            title: '赠汪伦',
            content: '李白乘舟将欲行',
            tags: ['古诗'],
          ),
          noteContext: '李白乘舟将欲行',
          memoryBlock: '- 用户偏好简体中文（置信度 0.9）',
          skillCatalog: '- weekly-review：每周复盘流程',
          evidence: evidence,
          requirementBlock: requirement,
          customInstructions: '回答尽量简短。',
        );

    test('only invariants live in the stable head', () {
      final prompt = build(requirement: '## 需求契约\n- 目标：总结');
      expect(prompt.stable, contains('OpenNote 的智能笔记助手'));
      expect(prompt.stable, contains('## 专家角色'));
      expect(prompt.stable, contains('## 用户自定义指令'));
      expect(prompt.stable, contains('weekly-review'));
      for (final volatile in [
        '赠汪伦',
        // The memory block itself, not the section name the stable head uses
        // to tell the model how to read it.
        '用户偏好简体中文',
        '需求契约',
        '## 当前运行',
      ]) {
        expect(
          prompt.stable,
          isNot(contains(volatile)),
          reason: '$volatile 每轮都变，不能出现在稳定头里',
        );
      }
    });

    test('the per-message context keeps the contract last', () {
      final prompt = build(requirement: '## 需求契约\n- 目标：总结这篇笔记');
      expect(prompt.context, startsWith('## 用户当前打开的笔记'));
      expect(prompt.context.indexOf('长期记忆'), greaterThan(0));
      expect(
        prompt.context.indexOf('## 需求契约'),
        greaterThan(prompt.context.indexOf('## 当前运行')),
      );
      expect(prompt.context.trimRight(), endsWith('- 目标：总结这篇笔记'));
      expect(prompt.stable, isNot(contains(prompt.context)));
    });

    test('date precision is a day, not a minute', () {
      final prompt = build();
      expect(prompt.context, contains('2026年12月1日 星期二'));
      expect(prompt.context, isNot(contains('09:41')));
      expect(prompt.context, contains('current_time'));
    });

    test('two runs with a different question share the whole stable head', () {
      final first = build(requirement: '## 需求契约\n- 目标：A');
      final second = build(requirement: '## 需求契约\n- 目标：B');
      expect(second.stable, first.stable);
      expect(second.context, isNot(first.context));
    });

    test('evidence lands in the per-message context, before the contract', () {
      final prompt = build(
        requirement: '## 需求契约\n- 目标：总结',
        evidence: '<evidence source="local_notes">\n[S1] 《赠汪伦》\n</evidence>',
      );
      expect(prompt.stable, isNot(contains('<evidence')));
      expect(prompt.context, contains('已检索到的本地证据'));
      expect(
        prompt.context.indexOf('已检索到的本地证据'),
        lessThan(prompt.context.indexOf('## 需求契约')),
      );
    });
  });

  group('prompt reuse', () {
    const tools = [
      AiToolDefinition(
        name: 'note_search',
        description: '检索笔记',
        inputSchema: {'type': 'object', 'properties': {}},
      ),
    ];

    PromptReuse measure(
      PromptReuseTracker tracker,
      String conversationId,
      String system,
      String stable,
      List<AiMessage> messages,
    ) => tracker.measure(
      conversationId: conversationId,
      tools: tools,
      systemPrompt: system,
      stablePrompt: stable,
      messages: messages,
    );

    test('an identical follow-up request is a full hit', () {
      final tracker = PromptReuseTracker();
      const stable = 'stable head';
      final messages = [const AiMessage(role: AiRole.user, content: '你好')];
      final first = measure(tracker, 'c1', '$stable\n\ntail', stable, messages);
      expect(first.reusedTokens, 0);
      // No earlier request, so there is no hit rate to report at all.
      expect(first.measured, isFalse);
      final second = measure(
        tracker,
        'c1',
        '$stable\n\ntail',
        stable,
        messages,
      );
      expect(second.ratio, closeTo(1, 0.001));
      expect(second.reusedTokens, second.promptTokens);
      expect(second.measured, isTrue);
      expect(second.toJson()['measured'], isTrue);
      expect(second.toJson()['reuse'], second.reusedTokens);
    });

    test(
      'a changed question reuses the head and the history, not the tail',
      () {
        final tracker = PromptReuseTracker();
        const stable = 'stable head';
        final history = [
          const AiMessage(role: AiRole.user, content: '总结一下赠汪伦'),
          const AiMessage(role: AiRole.assistant, content: '这是一首送别诗。'),
        ];
        measure(tracker, 'c1', '$stable\n\n契约A', stable, history);
        final next = measure(tracker, 'c1', '$stable\n\n契约B', stable, [
          ...history,
          const AiMessage(role: AiRole.user, content: '它写于哪一年？'),
        ]);
        // Reuse runs up to the contract, i.e. the stable head plus the history.
        expect(next.reusedTokens, closeTo(next.stableTokens, 10));
        expect(next.reusedTokens, lessThan(next.promptTokens));
        expect(next.ratio, greaterThan(0.5));
      },
    );

    test('different conversations never share a prefix', () {
      final tracker = PromptReuseTracker();
      const stable = 'stable head';
      final messages = [const AiMessage(role: AiRole.user, content: '你好')];
      measure(tracker, 'c1', '$stable\n\ntail', stable, messages);
      final other = measure(tracker, 'c2', '$stable\n\ntail', stable, messages);
      expect(other.reusedTokens, 0);
    });

    test('stableTokens counts the tool definitions too', () {
      final tracker = PromptReuseTracker();
      final reuse = measure(
        tracker,
        'c1',
        'stable head',
        'stable head',
        const [],
      );
      expect(
        reuse.stableTokens,
        greaterThan(TextTools.estimateTokens('stable head')),
      );
      expect(reuse.toolTokens, greaterThan(0));
      expect(reuse.headTokens, TextTools.estimateTokens('stable head'));
      expect(reuse.stableTokens, reuse.toolTokens + reuse.headTokens);
      final json = reuse.toJson();
      expect(json['tools'], reuse.toolTokens);
      expect(json['head'], reuse.headTokens);
    });

    test('a per-message system tail still costs the whole history', () {
      // This is the reason phase 1 alone buys little: everything after the
      // volatile system tail — including the transcript — is billed again.
      final tracker = PromptReuseTracker();
      const stable = 'stable head';
      final history = [
        for (var i = 0; i < 40; i++)
          AiMessage(role: AiRole.user, content: '第 $i 条历史消息，内容足够长。' * 4),
      ];
      measure(tracker, 'c1', '$stable\n\ntail A', stable, history);
      final next = measure(tracker, 'c1', '$stable\n\ntail B', stable, [
        ...history,
        const AiMessage(role: AiRole.user, content: '新问题'),
      ]);
      // Only the stable head survives, even though the history did not change.
      expect(next.reusedTokens, closeTo(next.stableTokens, 10));
      expect(next.ratio, lessThan(0.2));
    });

    test(
      'a tool turn appends the source index without breaking the prefix',
      () {
        final tracker = PromptReuseTracker();
        const stable = 'stable head';
        const system = '$stable\n\ntail';
        const question = AiMessage(role: AiRole.user, content: '为什么说笔记里没有？');
        final first = measure(tracker, 'c1', system, stable, const [question]);
        final turn = assistantToolTurnMessages(
          assistant: const AiMessage(
            role: AiRole.assistant,
            toolCalls: [
              ToolCall(id: 'call-1', name: 'note_search', argumentsJson: '{}'),
            ],
          ),
          toolResults: const [
            AiMessage(
              role: AiRole.tool,
              toolCallId: 'call-1',
              toolName: 'note_search',
              content: '片段 1',
            ),
          ],
          sourceIndex: '<source_index>\n[S1] 《笔记》\n</source_index>',
        );
        final afterTool = measure(tracker, 'c1', system, stable, [
          question,
          ...turn,
        ]);
        // The source index is at the tail: it never rewrites the prefix.
        expect(afterTool.reusedTokens, closeTo(first.promptTokens, 1));

        final afterAnswer = measure(tracker, 'c1', system, stable, [
          question,
          ...turn,
          const AiMessage(role: AiRole.assistant, content: '回答 [S1]。'),
        ]);
        // The next request can reuse the tool turn request in full.
        expect(afterAnswer.reusedTokens, closeTo(afterTool.promptTokens, 1));
      },
    );
  });
}
