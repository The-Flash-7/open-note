// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../../../core/text_tools.dart';
import '../../multiagent/profiles.dart';
import '../../multiagent/types.dart';
import '../tool.dart';
import '../tool_deps.dart';
import '../tool_schema.dart';

List<ToolDefinition> buildAgentTools(ToolDependencies deps) {
  return [
    ToolDefinition(
      name: 'delegate_to_agent',
      displayName: '委派给专家',
      description:
          '把一个自包含的子任务交给专业 Agent（会议/研究/写作/学习/计划/知识管家）。子 Agent 有独立上下文，返回摘要与引用。适合需要专门流程、或需要隔离大量检索内容的任务。不要用它代替你自己就能完成的简单步骤。',
      category: 'agent',
      risk: ToolRisk.medium,
      timeout: const Duration(minutes: 5),
      concurrencySafe: false,
      inputSchema: ToolSchema.object(
        {
          'agent_id': ToolSchema.string(
            '专家 ID',
            enumValues: [
              'meeting',
              'research',
              'writing',
              'study',
              'planner',
              'librarian',
            ],
          ),
          'task': ToolSchema.string('一个自包含的任务描述，包含目标、约束与期望交付物'),
          'context': ToolSchema.string('必要背景（可选）；子 Agent 看不到当前完整对话'),
        },
        required: ['agent_id', 'task'],
      ),
      handler: (context, args) async {
        final runner = deps.subAgentRunner;
        if (runner == null) {
          return ToolResult.error('子 Agent 运行器未配置');
        }
        final agentId = (args['agent_id'] ?? '').toString();
        final profile = AgentProfiles.byId(agentId);
        if (profile.id != agentId) {
          return ToolResult.error('未知专家：$agentId');
        }
        final task = (args['task'] ?? '').toString().trim();
        if (task.isEmpty) return ToolResult.error('子任务不能为空');
        final contextText = (args['context'] ?? '').toString().trim();
        final depth = context.subagentDepth;
        if (depth >= 2) {
          return ToolResult.error('子 Agent 嵌套层数已达上限');
        }
        context.progress('正在委派给${profile.name}…');
        final result = await runner(
          SubAgentRequest(
            agentId: profile.id,
            task: task,
            context: contextText.isEmpty ? null : contextText,
            depth: depth + 1,
          ),
        );
        if (result.error != null && result.text.trim().isEmpty) {
          return ToolResult.error('${profile.name}执行失败：${result.error}');
        }
        final buffer = StringBuffer()
          ..writeln('${profile.name}的交付：')
          ..writeln(result.text.trim());
        if (result.citations.isNotEmpty) {
          buffer.writeln('\n引用来源：');
          final seen = <String>{};
          for (var i = 0; i < result.citations.length && i < 6; i++) {
            final citation = result.citations[i];
            if (!seen.add(citation.noteId)) continue;
            buffer.writeln(
              '- 《${citation.title}》 ${TextTools.truncate(citation.snippet, 120)}',
            );
          }
        }
        return ToolResult.ok(
          content: buffer.toString().trim(),
          data: result.toJson(),
          citations: result.citations,
          meta: {
            'agentId': profile.id,
            'turns': result.turns,
            'usage': result.usage.toJson(),
          },
        );
      },
    ),
  ];
}
