// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/ui/shell/command_palette.dart';

void main() {
  test('a leading slash is not forwarded to the agent', () {
    expect(agentPromptFromPaletteInput('/你好呀'), '你好呀');
    expect(agentPromptFromPaletteInput('  / 你好呀  '), '你好呀');
    expect(agentPromptFromPaletteInput('／你好呀'), '你好呀');
    expect(agentPromptFromPaletteInput('// 整理今天的录音'), '整理今天的录音');
  });

  test('plain prompts are preserved', () {
    expect(agentPromptFromPaletteInput('你好呀'), '你好呀');
    expect(agentPromptFromPaletteInput('总结 3 篇笔记'), '总结 3 篇笔记');
  });

  test('a lone slash leaves no prompt to dispatch', () {
    expect(agentPromptFromPaletteInput('/'), '');
    expect(agentPromptFromPaletteInput('   '), '');
  });
}
