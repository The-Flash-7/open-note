// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/services/media/media_prompt.dart';

void main() {
  group('media prompt language', () {
    test('follows the interface language', () {
      expect(mediaPromptLanguage('zh'), '中文');
      expect(mediaPromptLanguage('en'), '英文（English）');
      expect(mediaPromptLanguage('en-US'), '英文（English）');
    });
  });

  group('smart body prompt', () {
    test('uses the requested rewrite rules and dynamic language', () {
      final zh = smartMediaBodyPrompt(
        title: '标题',
        language: mediaPromptLanguage('zh'),
        chunk: '转录',
        index: 1,
        total: 2,
      );
      expect(zh, startsWith('你是笔记整理小助手，你能在保证含义不变的前提下，整理内容。'));
      expect(zh, contains('整理强度：智能优化（最强档）。'));
      expect(zh, contains('整理成中文 Markdown 正文。'));
      expect(zh, contains('- 在正文最后按「要点」「决议/结论」「待办」的顺序输出'));
      expect(zh, contains('标题：标题\n转录片段（1/2）：\n转录'));

      final en = smartMediaBodyPrompt(
        title: 'Title',
        language: mediaPromptLanguage('en'),
        chunk: 'chunk',
        index: 2,
        total: 3,
      );
      expect(en, contains('整理成英文（English） Markdown 正文。'));
      expect(en, isNot(contains('整理成中文')));
    });
  });

  group('balanced body prompt', () {
    test('only permits punctuation and paragraph changes', () {
      final zh = balancedMediaBodyPrompt(
        title: '标题',
        language: mediaPromptLanguage('zh'),
        chunk: '转录',
        index: 1,
        total: 1,
      );
      expect(zh, startsWith('你是文章批改小助手，你不改文章内容'));
      expect(zh, contains('不修改文字内容只帮忙添加合适的标点符号和新起段落'));
      expect(zh, contains('在每个段落开头保留一个，不要在段落里重复'));
      expect(zh, contains('写成中文 Markdown 正文。'));

      final en = balancedMediaBodyPrompt(
        title: 'Title',
        language: mediaPromptLanguage('en'),
        chunk: 'chunk',
        index: 1,
        total: 1,
      );
      expect(en, contains('写成英文（English） Markdown 正文。'));
    });
  });

  test('summary prompt is shared and limits only the character count', () {
    final zh = mediaSummaryPrompt(
      title: '标题',
      language: mediaPromptLanguage('zh'),
      transcript: '转录',
    );
    expect(zh, startsWith('用中文为下面的音视频转录写一段摘要，句数不限，严格控制在 260 字以内。'));
    expect(zh, isNot(contains('2-3 句')));
    expect(zh, isNot(contains('120 字')));

    final en = mediaSummaryPrompt(
      title: 'Title',
      language: mediaPromptLanguage('en'),
      transcript: 'transcript',
    );
    expect(en, startsWith('用英文（English）为下面的音视频转录写一段摘要，句数不限，严格控制在 260 字以内。'));
  });
}
