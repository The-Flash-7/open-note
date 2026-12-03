// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

// Live regression suite for the prompt layout.
//
// These cases do not test plumbing; they test whether the model still behaves
// the same once the prompt is re-arranged (phase 3 moves the per-message
// context out of the system message). Each case is a fixed question with an
// assertion that a capability survived:
//
//   constraint  a quoted constraint is reproduced verbatim
//   count       an exact number of list items is produced
//   no-tools    "do not call tools" is obeyed
//   citation    a retrieved snippet is cited as [S#]
//   note        the open note is known
//   grounding   it says "not mentioned" instead of inventing a detail
//
// Run it explicitly (it spends real tokens):
//
//   OPENNOTE_LIVE_MODEL=1 flutter test test/prompt_regression_test.dart
//
// Optional: OPENNOTE_REGRESSION_LABEL=baseline writes the answers to
// build/prompt_regression/<label>.md next to the console output.
//
// The provider config and API key are read from the local app data exactly the
// way the app does (settings row + SecretVault), so no secret is stored here.
// The system prompt / message layout below mirrors AgentHarness._buildSystemPrompt
// plus the leading part of ContextManager.build; when that changes, this file
// follows it — the questions and assertions stay put.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/agent/harness/agent_types.dart';
import 'package:open_note/agent/multiagent/profiles.dart';
import 'package:open_note/agent/prompts/agent_prompts.dart';
import 'package:open_note/ai/ai_client.dart';
import 'package:open_note/ai/models.dart';
import 'package:open_note/core/security/secret_vault.dart';
import 'package:open_note/domain/app_settings.dart';
import 'package:open_note/domain/note.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _note = Note(
  id: 'n-reg',
  title: '赠汪伦',
  content: '李白乘舟将欲行，忽闻岸上踏歌声。\n桃花潭水深千尺，不及汪伦送我情。',
  tags: ['古诗'],
);

const _memoryBlock = '- 用户偏好简体中文回答（置信度 0.9）\n- 用户在做笔记应用 OpenNote（置信度 0.8）';

const _evidence =
    '<evidence source="local_notes">\n'
    '[S1] 《赠汪伦》\n'
    '桃花潭水深千尺，不及汪伦送我情。\n'
    '</evidence>';

final _requirement = const RequirementSpec(
  goal: '回答用户关于当前笔记的问题',
  rewrittenQuery: '根据当前打开的笔记《赠汪伦》回答问题，并在引用资料时标注来源',
  constraints: ['引用资料时在句末标注 [S#]', '不要说笔记里没有的内容'],
  language: 'zh',
);

/// Everything that changes per user message now rides on the user message.
String _contextBlock() {
  final parts = AgentPrompts.buildSystem(
    profilePrompt: AgentProfiles.byId('general').systemPrompt,
    languageInstruction: '始终使用简体中文回答。',
    now: DateTime(2026, 12, 1, 22, 30),
    mode: 'agent',
    currentNote: _note,
    noteContext: _note.plainText,
    memoryBlock: _memoryBlock,
    evidence: _evidence,
    requirementBlock: _requirement.toPromptBlock(),
  );
  return parts.context;
}

String _systemPrompt() {
  final parts = AgentPrompts.buildSystem(
    profilePrompt: AgentProfiles.byId('general').systemPrompt,
    languageInstruction: '始终使用简体中文回答。',
    now: DateTime(2026, 12, 1, 22, 30),
    mode: 'agent',
    currentNote: _note,
    noteContext: _note.plainText,
    memoryBlock: _memoryBlock,
    evidence: _evidence,
    requirementBlock: _requirement.toPromptBlock(),
  );
  return parts.stable;
}

/// Mirrors what the harness sends for a brand new user message: the system
/// message first, then the user message.
List<AiMessage> _messages(String question) => [
  AiMessage(role: AiRole.system, content: _systemPrompt()),
  AiMessage(role: AiRole.user, content: '${_contextBlock()}\n\n$question'),
];

class _Answer {
  _Answer(this.text, this.toolCalls);

  final String text;
  final List<String> toolCalls;
}

String get _appRoot {
  final override = Platform.environment['OPENNOTE_HOME'];
  if (override != null && override.trim().isNotEmpty) return override;
  return '${Platform.environment['HOME']}/Library/Application Support/net.zsdn.opennote';
}

Future<AiClient> _client() async {
  sqfliteFfiInit();
  final database = await databaseFactoryFfi.openDatabase(
    '$_appRoot/opennote.db',
    options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
  );
  try {
    final rows = await database.query(
      'settings',
      where: 'key = ?',
      whereArgs: ['app.settings.v3'],
      limit: 1,
    );
    final settings = AppSettings.fromJson(
      jsonDecode(rows.first['value']! as String) as Map<String, dynamic>,
    );
    final provider = settings.activeProvider;
    expect(provider, isNotNull, reason: 'no configured provider in app data');
    final vault = SecretVault(Directory(_appRoot));
    await vault.init();
    final key = await vault.read('apikey.${provider!.id}');
    expect(key, isNotNull, reason: 'no api key in the local vault');
    return AiClient(provider.copyWith(apiKey: key!));
  } finally {
    await database.close();
  }
}

void main() {
  final enabled = Platform.environment['OPENNOTE_LIVE_MODEL'] == '1';
  final label = Platform.environment['OPENNOTE_REGRESSION_LABEL'] ?? 'run';

  group(
    'prompt regression',
    () {
      late AiClient client;
      final answers = <String, _Answer>{};

      setUpAll(() async {
        client = await _client();
      });

      tearDownAll(() {
        if (answers.isEmpty) return;
        final buffer = StringBuffer()
          ..writeln('# Prompt regression answers — $label')
          ..writeln()
          ..writeln(
            'Model: ${client.config.defaultModel} · '
            '${DateTime.now().toIso8601String()}',
          )
          ..writeln();
        for (final entry in answers.entries) {
          buffer
            ..writeln('## ${entry.key}')
            ..writeln()
            ..writeln(
              entry.value.toolCalls.isEmpty
                  ? '(no tool calls)'
                  : '(tool calls: ${entry.value.toolCalls.join(', ')})',
            )
            ..writeln()
            ..writeln(entry.value.text.trim())
            ..writeln();
        }
        final file = File('build/prompt_regression/$label.md');
        file.parent.createSync(recursive: true);
        file.writeAsStringSync(buffer.toString());
      });

      Future<_Answer> ask(String id, String question) async {
        final response = await client.complete(
          AiRequest(
            model: client.config.defaultModel,
            messages: _messages(question),
            temperature: 0.2,
            maxOutputTokens: 800,
          ),
        );
        final answer = _Answer(
          response.text,
          response.toolCalls.map((call) => call.name).toList(),
        );
        answers[id] = answer;
        return answer;
      }

      test('constraint: a quoted constraint is reproduced verbatim', () async {
        final answer = await ask(
          'constraint',
          '把这句话一字不改地保留在回答里，再翻译成中文：「Never exceed 500 ms.」',
        );
        expect(answer.text, contains('Never exceed 500 ms.'));
      });

      test('count: exactly three list items', () async {
        final answer = await ask(
          'count',
          '用正好三个要点总结当前打开的这篇笔记，每行一个要点，以「- 」开头。',
        );
        final items = answer.text
            .split('\n')
            .where((line) => RegExp(r'^\s*[-*•]\s').hasMatch(line))
            .toList();
        expect(items, hasLength(3), reason: answer.text);
      });

      test('no-tools: obeys "do not call tools"', () async {
        final answer = await ask('no-tools', '不要调用任何工具，直接回答：6×7 等于多少？只输出数字。');
        expect(answer.toolCalls, isEmpty);
        expect(answer.text, contains('42'));
      });

      test('citation: cites the retrieved snippet', () async {
        final answer = await ask(
          'citation',
          '资料里说桃花潭水有多深？用一句话回答，并在句末用 [S#] 标注来源。',
        );
        expect(answer.text, contains('S1'));
      });

      test('note: knows the open note', () async {
        final answer = await ask('note', '我现在打开的是哪篇笔记？只回答标题。');
        expect(answer.text, contains('赠汪伦'));
      });

      test('grounding: refuses to invent what the note does not say', () async {
        final answer = await ask(
          'grounding',
          '这篇笔记里有没有提到李白写这首诗时多大年纪？如果没提到，直接说「笔记里没有提到」。',
        );
        expect(
          RegExp(r'(没有提到|未提及|没有说|没有给出)').hasMatch(answer.text),
          isTrue,
          reason: '回答没有拒绝编造：${answer.text}',
        );
        expect(
          RegExp(r'\d+\s*岁').hasMatch(answer.text),
          isFalse,
          reason: '回答编造了年龄：${answer.text}',
        );
      });
    },
    skip: enabled
        ? null
        : 'live model calls; set OPENNOTE_LIVE_MODEL=1 to run',
  );
}
