// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/domain/transcription_language.dart';
import 'package:open_note/services/media/media_note_formatter.dart';

void main() {
  test('note has a summary and a body but no transcript section', () {
    final content = buildMediaNoteContent(
      title: '测试笔记',
      source: '本地文件',
      durationLabel: '0 分 35 秒',
      engineLabel: 'whisper.cpp',
      languageLabel: '中文',
      summary: '这是一段摘要。',
      body: '### 要点\n- 正文内容。',
    );
    expect(content, contains('## 摘要\n这是一段摘要。'));
    expect(content, contains('## 正文\n### 要点'));
    expect(content, contains('> 识别语言：中文'));
    expect(content, isNot(contains('转录全文')));
  });

  test('empty summary and body still produce useful sections', () {
    final content = buildMediaNoteContent(
      title: '空笔记',
      source: '本地文件',
      durationLabel: '未知',
      engineLabel: 'whisper.cpp',
      summary: ' ',
      body: '',
    );
    expect(content, contains('## 摘要\n未生成摘要。'));
    expect(content, contains('## 正文\n未生成正文。'));
  });

  test('balanced only inserts paragraph breaks', () {
    const raw = '第一句话。第二句话。第三句话。第四句话。';
    final result = balanceTranscriptParagraphs(raw, charsPerParagraph: 6);
    expect(
      result.replaceAll(RegExp(r'\s+'), ''),
      raw.replaceAll(RegExp(r'\s+'), ''),
    );
    expect(result, contains('\n\n'));
  });

  test('balanced groups timestamped lines without rewriting them', () {
    const raw =
        '[00:00] 一\n[00:01] 二\n[00:02] 三\n[00:03] 四\n'
        '[00:04] 五\n[00:05] 六';
    final result = balanceTranscriptParagraphs(raw, linesPerParagraph: 3);
    expect(result, contains('[00:00] 一\n[00:01] 二\n[00:02] 三'));
    expect(result, contains('\n\n[00:03] 四'));
    expect(
      result.replaceAll(RegExp(r'\s+'), ''),
      raw.replaceAll(RegExp(r'\s+'), ''),
    );
  });

  test('AI section headings are demoted under 正文', () {
    expect(
      demoteMarkdownHeadings('## 要点\n内容\n### 已有小节'),
      '### 要点\n内容\n### 已有小节',
    );
  });

  test('local summary removes timestamps and is never empty', () {
    expect(localTranscriptSummary('[00:00] 第一句。\n[00:05] 第二句。'), '第一句。 第二句。');
    expect(localTranscriptSummary('   '), '未识别到有效语音。');
  });

  test('silence and music markers do not count as speech', () {
    expect(hasMeaningfulSpeech('[00:00] (无法听到)'), isFalse);
    expect(hasMeaningfulSpeech('[00:00] [Music]'), isFalse);
    expect(hasMeaningfulSpeech('[00:00] 今天天气很好'), isTrue);
    expect(localTranscriptSummary('[00:00] (无法听到)'), '未识别到有效语音。');
  });

  test('language list covers whisper languages and defaults to Chinese', () {
    expect(transcriptionLanguages.length, greaterThanOrEqualTo(99));
    expect(normalizeTranscriptionLanguage(null), 'zh');
    expect(normalizeTranscriptionLanguage('not-a-language'), 'zh');
    expect(normalizeTranscriptionLanguage('en'), 'en');
    expect(transcriptionLanguageLabel('zh'), '中文');
    expect(
      transcriptionLanguages.map((language) => language.code).toSet().length,
      transcriptionLanguages.length,
    );
  });
}
