// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../domain/conversation.dart';

/// Turns one conversation into a portable zip.
///
/// The archive holds a human-readable `conversation.md` (what the user saw,
/// including tool calls and citations) plus `conversation.json` (the full
/// transcript, including thinking and the persisted context summary) so an
/// export can be re-imported or audited later.
class ConversationExporter {
  const ConversationExporter();

  static const formatVersion = 1;

  String suggestFileName(Conversation conversation) {
    final base = _sanitize(conversation.title.trim());
    final name = base.isEmpty ? '对话' : base;
    return '$name-${_stamp(DateTime.now())}.zip';
  }

  Uint8List build({
    required Conversation conversation,
    required List<ChatMessage> messages,
    DateTime? now,
  }) {
    final at = now ?? DateTime.now();
    final archive = Archive();
    final markdown = _markdown(conversation, messages, at);
    final json = const JsonEncoder.withIndent('  ').convert(
      _json(conversation, messages, at),
    );

    void add(String name, String content) {
      final bytes = utf8.encode(content);
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    add('conversation.md', markdown);
    add('conversation.json', json);
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  Map<String, Object?> _json(
    Conversation conversation,
    List<ChatMessage> messages,
    DateTime at,
  ) {
    return {
      'format': 'opennote.conversation',
      'formatVersion': formatVersion,
      'exportedAt': at.toIso8601String(),
      'conversation': {
        'id': conversation.id,
        'title': conversation.title,
        'mode': conversation.mode,
        'specialistId': conversation.specialistId,
        'pinned': conversation.pinned,
        'createdAt': conversation.createdAt?.toIso8601String(),
        'updatedAt': conversation.updatedAt?.toIso8601String(),
        if (conversation.summary != null)
          'contextSummary': conversation.summary,
        if (conversation.summaryUpToSeq > 0)
          'summaryUpToSeq': conversation.summaryUpToSeq,
      },
      'messages': [
        for (final message in messages)
          {
            'id': message.id,
            'role': message.role.name,
            'status': message.status.name,
            'createdAt': message.createdAt?.toIso8601String(),
            'content': message.content,
            if (message.thinking != null) 'thinking': message.thinking,
            if (message.toolName != null) 'toolName': message.toolName,
            if (message.toolCallId != null) 'toolCallId': message.toolCallId,
            if (message.toolCalls.isNotEmpty)
              'toolCalls': [
                for (final call in message.toolCalls)
                  {'name': call.name, 'arguments': call.arguments},
              ],
            if (message.citations.isNotEmpty)
              'citations': [
                for (final citation in message.citations)
                  {
                    'title': citation.title,
                    'noteId': citation.noteId,
                    if (citation.snippet.isNotEmpty)
                      'snippet': citation.snippet,
                  },
              ],
            if (message.artifacts.isNotEmpty)
              'artifacts': [
                for (final artifact in message.artifacts)
                  {
                    'title': artifact.title,
                    'kind': artifact.kind,
                    if (artifact.path != null) 'path': artifact.path,
                  },
              ],
            if (message.meta.isNotEmpty) 'meta': message.meta,
          },
      ],
    };
  }

  String _markdown(
    Conversation conversation,
    List<ChatMessage> messages,
    DateTime at,
  ) {
    final buffer = StringBuffer()
      ..writeln('# ${conversation.title}')
      ..writeln()
      ..writeln('- 导出时间：${_full(at)}')
      ..writeln('- 会话模式：${conversation.mode == 'ask' ? '问答' : 'Agent'}')
      ..writeln('- 消息数：${messages.length}')
      ..writeln('- 会话 ID：`${conversation.id}`')
      ..writeln()
      ..writeln('---')
      ..writeln();

    for (final message in messages) {
      switch (message.role) {
        case MessageRole.system:
          buffer
            ..writeln('> 系统：${message.content}')
            ..writeln();
        case MessageRole.user:
          buffer
            ..writeln('## 你 · ${_time(message.createdAt)}')
            ..writeln()
            ..writeln(message.content.trim())
            ..writeln();
        case MessageRole.assistant:
          buffer
            ..writeln('## Cici · ${_time(message.createdAt)}')
            ..writeln();
          if (message.thinking != null &&
              message.thinking!.trim().isNotEmpty) {
            buffer
              ..writeln('<details><summary>思考过程</summary>')
              ..writeln()
              ..writeln(message.thinking!.trim())
              ..writeln()
              ..writeln('</details>')
              ..writeln();
          }
          if (message.content.trim().isNotEmpty) {
            buffer
              ..writeln(message.content.trim())
              ..writeln();
          }
          if (message.toolCalls.isNotEmpty) {
            buffer.writeln('调用工具：');
            for (final call in message.toolCalls) {
              buffer.writeln('- `${call.name}` ${_compact(call.arguments)}');
            }
            buffer.writeln();
          }
          if (message.citations.isNotEmpty) {
            buffer.writeln('引用：');
            for (final citation in message.citations) {
              buffer.writeln('- 《${citation.title}》');
            }
            buffer.writeln();
          }
        case MessageRole.tool:
          buffer
            ..writeln('### 工具结果 · `${message.toolName ?? '工具'}`')
            ..writeln()
            ..writeln('```')
            ..writeln(message.content.trim())
            ..writeln('```')
            ..writeln();
      }
    }
    return buffer.toString();
  }

  String _compact(Map<String, Object?> arguments) {
    if (arguments.isEmpty) return '';
    final text = jsonEncode(arguments);
    return text.length > 300 ? '${text.substring(0, 300)}…' : text;
  }

  String _sanitize(String value) => value
      .replaceAll(RegExp(r'[\\/:*?"<>|\n\r\t]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  String _stamp(DateTime value) =>
      '${value.year}${_two(value.month)}${_two(value.day)}-'
      '${_two(value.hour)}${_two(value.minute)}';

  String _full(DateTime value) =>
      '${value.year}-${_two(value.month)}-${_two(value.day)} '
      '${_two(value.hour)}:${_two(value.minute)}';

  String _time(DateTime? value) =>
      value == null ? '' : '${_two(value.hour)}:${_two(value.minute)}';

  String _two(int value) => value.toString().padLeft(2, '0');
}
