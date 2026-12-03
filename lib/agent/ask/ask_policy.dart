// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../tools/tool.dart';

/// How strictly a 问答 turn is tied to the user's own notes.
///
/// [notesFirst] lets the model fall back to general knowledge, but only after
/// saying that the notes do not cover the question. [notesOnly] removes that
/// escape hatch: a gap in the notes is reported as a gap, not filled in.
enum AskGrounding { notesFirst, notesOnly }

/// The tool policy that makes 问答 a *reading* mode rather than a quiet Agent.
///
/// Two things distinguish it:
///
/// 1. Only local-knowledge tools are visible. No web, no tasks, no shell, no
///    skill execution that can produce side effects.
/// 2. The note tools stay available because 问答 also covers enumeration and
///    comparison ("which notes mention this", "what did I write last week").
///    The prompt tells the model not to re-search when the evidence is already
///    enough; keeping the tools here means a listing question still works.
class AskPolicy {
  const AskPolicy._();

  /// Tools that can only read the local knowledge base.
  ///
  /// `current_time` is included because date questions are common in study
  /// sessions and it has no side effect. Everything else (web, tasks, memory
  /// writes, skills, shell) belongs to Agent mode.
  static const Set<String> localKnowledgeTools = {
    'note_search',
    'note_read',
    'note_list',
    'note_list_categories',
    'note_list_tags',
    'note_related_context',
    'current_time',
    // Skills are read-only knowledge too: the user can still attach a study
    // workflow from the composer, but side-effecting skill scripts are not in
    // this set and therefore never reach a 问答 run.
    'skill_list',
    'skill_view',
    'skill_read_resource',
  };

  static List<ToolDefinition> visibleTools(Iterable<ToolDefinition> tools) {
    return [
      for (final tool in tools)
        if (localKnowledgeTools.contains(tool.name)) tool,
    ];
  }
}
