// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/agent/ask/ask_policy.dart';
import 'package:open_note/agent/prompts/agent_prompts.dart';
import 'package:open_note/agent/tools/tool.dart';

ToolDefinition _tool(String name, {bool readOnly = true}) => ToolDefinition(
  name: name,
  description: name,
  readOnly: readOnly,
  inputSchema: const {'type': 'object', 'properties': {}},
  handler: (_, __) async => ToolResult.ok(content: 'ok'),
);

void main() {
  group('问答 tool policy', () {
    final tools = [
      _tool('note_search'),
      _tool('note_read'),
      _tool('note_list'),
      _tool('current_time'),
      _tool('web_search'),
      _tool('task_create'),
      _tool('note_create', readOnly: false),
    ];

    test('only local knowledge tools remain', () {
      final visible = AskPolicy.visibleTools(tools);
      expect(
        visible.map((tool) => tool.name),
        unorderedEquals([
          'note_search',
          'note_read',
          'note_list',
          'current_time',
        ]),
      );
      expect(visible.map((tool) => tool.name), isNot(contains('web_search')));
      expect(visible.map((tool) => tool.name), isNot(contains('task_create')));
      expect(visible.map((tool) => tool.name), isNot(contains('note_create')));
    });
  });

  group('问答 system prompt', () {
    SystemPrompt build({
      String mode = 'ask',
      AskGrounding grounding = AskGrounding.notesFirst,
      String evidence = '',
      String directive = '',
    }) => AgentPrompts.buildSystem(
      profilePrompt: '你是学习搭档。',
      languageInstruction: '始终使用简体中文回答。',
      now: DateTime(2026, 12, 2, 10),
      mode: mode,
      grounding: grounding,
      directive: directive,
      evidence: evidence,
      requirementBlock: '## 需求契约\n- 目标：解释概念',
    );

    const evidence =
        '<evidence source="local_notes">\n'
        '[S1] 《Switch双系统联网防ban指南》\n'
        '飞行模式下不会主动联网。\n'
        '</evidence>';

    test('ask mode carries the study contract', () {
      final prompt = build();
      expect(prompt.stable, contains('问答模式'));
      expect(prompt.stable, contains('一次只问一个问题'));
      expect(prompt.stable, contains('不能修改笔记'));
      expect(prompt.stable, contains('全局编号'));
      expect(prompt.context, contains('没有自动检索到直接证据'));
      // Default is notes-first: general knowledge is allowed only when labeled.
      expect(prompt.context, isNot(contains('仅依据笔记')));
    });

    test('ask mode reports what it is reading', () {
      final prompt = build(evidence: evidence);
      expect(prompt.context, contains('已自动检索到 1 个笔记片段'));
      expect(prompt.context, contains('不要重复检索'));
    });

    test('strict grounding is a per-turn constraint, not a cached head', () {
      final prompt = build(
        evidence: evidence,
        grounding: AskGrounding.notesOnly,
      );
      expect(prompt.stable, isNot(contains('不得用模型自身知识')));
      expect(prompt.context, contains('本轮约束：仅依据笔记'));
      expect(prompt.context, contains('不得用模型自身知识'));
      expect(prompt.context, contains('非弱相关'));
      expect(prompt.context, contains('每个事实段落'));
      expect(prompt.context, contains('不要只在全文末尾统一标一次'));
    });

    test('a learning action travels as a hidden directive', () {
      final prompt = build(directive: '用户点击了「考考我」。');
      expect(prompt.context, contains('本轮操作指令'));
      expect(prompt.context, contains('用户点击了「考考我」'));
    });

    test('agent mode is not given the 问答 contract', () {
      final prompt = build(mode: 'agent', evidence: evidence);
      expect(prompt.stable, isNot(contains('问答模式')));
      expect(prompt.context, isNot(contains('检索状态')));
    });
  });
}
