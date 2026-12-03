// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/agent/ask/ask_grounding.dart';
import 'package:open_note/domain/tool_call.dart';

Citation _citation(String id, {String? title}) =>
    Citation(noteId: id, title: title ?? '笔记 $id', snippet: '片段 $id');

void main() {
  group('AskSourceLedger', () {
    test('deduplicates sources and keeps one global numbering', () {
      final ledger = AskSourceLedger();
      final first = _citation('a');
      final second = _citation('b');

      expect(ledger.add(first), 1);
      expect(ledger.add(first), 1);
      expect(ledger.add(second), 2);
      expect(ledger.length, 2);
      expect(ledger.citations.map((c) => c.noteId), ['a', 'b']);

      final added = ledger.addAll([first, _citation('c')]);
      expect(added.length, 1);
      expect(added.single.$1, 3);
    });

    test('keeps the weak flag and builds a source index for new hits', () {
      final ledger = AskSourceLedger();
      ledger.add(_citation('a'), weak: true);
      final added = ledger.addAll([_citation('b')]);

      expect(ledger.source(1)?.weak, isTrue);
      expect(ledger.source(2)?.weak, isFalse);
      final block = ledger.sourceIndexBlock(added);
      expect(block, contains('[S2] 《笔记 b》'));
      expect(block, contains('只能引用'));
    });
  });

  group('citation audit', () {
    late AskSourceLedger ledger;

    setUp(() {
      ledger = AskSourceLedger();
      ledger.add(_citation('a', title: '甲'));
      ledger.add(_citation('b', title: '乙'));
    });

    test('accepts valid markers in several common shapes', () {
      final audit = ledger.audit('结论[S1]，补充［S1，S2］，再确认【S2】。');
      expect(audit.validIndexes, [1, 2]);
      expect(audit.cited.map((c) => c.noteId), ['a', 'b']);
      expect(audit.sanitized, '结论[S1]，补充[S1][S2]，再确认[S2]。');
      expect(audit.hasStrongRefs, isTrue);
    });

    test('rejects and strips a fabricated marker', () {
      final audit = ledger.audit('结论[S9]。');
      expect(audit.validIndexes, isEmpty);
      expect(audit.invalidIndexes, [9]);
      expect(audit.sanitized, '结论。');
      expect(audit.strictAllows(), isFalse);
    });

    test('code examples do not count as citations', () {
      final audit = ledger.audit('示例：`[S1]` 只是代码。\n\n```\n[S2]\n```\n');
      expect(audit.validIndexes, isEmpty);
      expect(audit.strictAllows(), isFalse);
      // The fenced block is preserved verbatim; only prose is sanitized.
      expect(audit.sanitized, contains('```\n[S2]\n```'));
    });

    test('a weak-only answer does not satisfy strict mode', () {
      final weak = AskSourceLedger();
      weak.add(_citation('a'), weak: true);
      final audit = weak.audit('结论[S1]。');
      expect(audit.weakOnly, isTrue);
      expect(audit.strictAllows(), isFalse);
    });

    test('strong plus weak is acceptable', () {
      final weak = AskSourceLedger();
      weak.add(_citation('a'), weak: true);
      weak.add(_citation('b'));
      final audit = weak.audit('结论[S1]，依据[S2]。');
      expect(audit.weakOnly, isFalse);
      expect(audit.strictAllows(), isTrue);
    });

    test('a general-knowledge section fails even with a citation', () {
      final audit = ledger.audit('笔记里写了飞行模式[S1]。以下是不在你的笔记里的通用知识：还可以这样做。');
      expect(audit.hasStrongRefs, isTrue);
      expect(audit.mentionsGeneralKnowledge, isTrue);
      expect(audit.strictAllows(), isFalse);
    });

    test('an honest gap is allowed without a marker', () {
      final audit = ledger.audit('你的笔记里没有覆盖这个问题，可以补充一篇相关笔记。');
      expect(audit.isGapLike, isTrue);
      expect(audit.strictAllows(), isTrue);
    });

    test('a gap followed by general knowledge is not a gap', () {
      final audit = ledger.audit('笔记里没有找到，但一般来说可以这样做。');
      expect(audit.isGapLike, isFalse);
      expect(audit.strictAllows(), isFalse);
    });

    test('a long recipe with a gap preamble is not a gap', () {
      final recipe =
          '你的笔记里没有红烧肉，所以下面这份是通用家常做法。\n\n'
          '${'步骤：焯水、炒糖色、炖煮、收汁。\n' * 80}';
      final audit = ledger.audit(recipe);
      expect(audit.isGapLike, isFalse);
      expect(audit.strictAllows(), isFalse);
    });

    test('a short gap preamble with steps is still not a gap', () {
      final recipe =
          '你的笔记里没有红烧肉，下面是做法：\n'
          '1. 焯水\n2. 炒糖色\n3. 炖煮';
      final audit = ledger.audit(recipe);
      expect(audit.isGapLike, isFalse);
      expect(audit.strictAllows(), isFalse);
    });

    test('clarifying questions and quiz feedback stay possible', () {
      expect(ledger.audit('你指的是哪一篇笔记？').strictAllows(), isTrue);
      expect(ledger.audit('答对了，关键在飞行模式。').strictAllows(), isTrue);
    });

    test('an explicit quiz directive can ask without a citation', () {
      final audit = ledger.audit(
        '场景：你在飞机上打开 Switch，应该先做什么？',
        allowUncited: true,
      );
      expect(audit.strictAllows(), isTrue);
      expect(audit.hasRefs, isFalse);
    });

    test('enumeration is only bullet-shaped note listings', () {
      expect(AskSourceLedger.looksLikeEnumeration('- 《甲》\n- 《乙》'), isTrue);
      expect(AskSourceLedger.looksLikeEnumeration('先放糖，再放肉。\n然后收汁。'), isFalse);
    });

    test('a long answer flags paragraphs without a strong source', () {
      final audit = ledger.audit(
        '## 一、结论\n\n'
        '第一段说明离线不会清除本机记录，联网仍可能补传。[S1]\n\n'
        '第二段说明序列号屏蔽只降低识别概率，不等于风险消失。\n\n'
        '第三段说明更新包应离线获取，不该让破解系统连官方 CDN。[S2]\n\n'
        '第四段总结两个系统要严格分工，不能混用。',
      );
      expect(audit.paragraphCount, 4);
      expect(audit.coveredParagraphs, 2);
      expect(audit.uncoveredParagraphs, 2);
      expect(audit.coverageLow, isTrue);
      // The answer is preserved; coverage is a warning, not a replacement.
      expect(audit.strictAllows(), isTrue);
    });

    test('full paragraph coverage clears the warning', () {
      final audit = ledger.audit(
        '## 一、结论\n\n'
        '第一段说明离线不会清除本机记录，联网仍可能补传。[S1]\n\n'
        '第二段说明序列号屏蔽只降低识别概率，不等于风险消失。[S2]\n\n'
        '第三段说明更新包应离线获取，不该让破解系统连官方 CDN。[S1]\n\n'
        '第四段总结两个系统要严格分工，不能混用。[S2]',
      );
      expect(audit.paragraphCount, 4);
      expect(audit.coveredParagraphs, 4);
      expect(audit.coverageLow, isFalse);
    });

    test('short answers are not nagged about paragraph coverage', () {
      final audit = ledger.audit(
        '第一段说明离线不会清除本机记录，联网仍可能补传。[S1]\n\n'
        '第二段补充一个没有标来源的短结论。',
      );
      expect(audit.paragraphCount, 2);
      expect(audit.coveredParagraphs, 1);
      expect(audit.coverageLow, isFalse);
    });

    test('weak citations do not count as paragraph coverage', () {
      final weak = AskSourceLedger();
      weak.add(_citation('a'), weak: true);
      weak.add(_citation('b'));
      final audit = weak.audit(
        '第一段说明离线不会清除本机记录，联网仍可能补传。[S1]\n\n'
        '第二段说明序列号屏蔽只降低识别概率，不等于风险消失。\n\n'
        '第三段说明更新包应离线获取，不该让破解系统连官方 CDN。\n\n'
        '第四段总结两个系统要严格分工，不能混用。[S2]',
      );
      expect(audit.coveredParagraphs, 1);
      expect(audit.coverageLow, isTrue);
    });

    test(
      'headings, code, source lists and bare questions are not paragraphs',
      () {
        final audit = ledger.audit(
          '## 标题\n\n'
          '代码示例：\n\n'
          '```dart\nfinal answer = 42;\n```\n\n'
          '来源：[S1]\n\n'
          '要不要继续？\n\n'
          '真正的事实段落在这里，说明离线不等于清除记录。[S1]',
        );
        expect(audit.paragraphCount, 1);
        expect(audit.coveredParagraphs, 1);
        expect(audit.coverageLow, isFalse);
      },
    );

    test('bold-only labels are not factual paragraphs', () {
      final audit = ledger.audit(
        '**一、先给结论**\n\n'
        '第一段说明离线不会清除本机记录，联网仍可能补传。[S1]\n\n'
        '**二、两处原因**\n\n'
        '第二段说明序列号屏蔽只降低识别概率，不等于风险消失。[S2]\n\n'
        '**三、怎么避免**\n\n'
        '第三段说明更新包应离线获取，不该让破解系统连官方 CDN。[S1]\n\n'
        '**四、复盘**\n\n'
        '第四段总结两个系统要严格分工，不能混用。[S2]',
      );
      expect(audit.paragraphCount, 4);
      expect(audit.coveredParagraphs, 4);
      expect(audit.coverageLow, isFalse);
    });

    test('a factual paragraph ending in a question still needs a source', () {
      final audit = ledger.audit(
        '第一段说明离线不会清除本机记录，联网仍可能补传。[S1]\n\n'
        '第二段说明序列号屏蔽只降低识别概率，不等于风险消失。你明白了吗？\n\n'
        '第三段说明更新包应离线获取，不该让破解系统连官方 CDN。[S2]\n\n'
        '第四段总结两个系统要严格分工，不能混用。[S1]',
      );
      expect(audit.paragraphCount, 4);
      expect(audit.coveredParagraphs, 3);
      expect(audit.coverageLow, isTrue);
    });

    test('gap reports and quiz feedback never get coverage warnings', () {
      expect(
        ledger.audit('你的笔记里没有覆盖这个问题。\n\n可以补充一篇相关笔记再问。').coverageLow,
        isFalse,
      );
      expect(ledger.audit('答对了，关键在飞行模式。\n\n下一题再考序列号屏蔽。').coverageLow, isFalse);
    });

    test('audit JSON carries paragraph coverage for the UI', () {
      final json = ledger
          .audit(
            '第一段说明离线不会清除本机记录，联网仍可能补传。[S1]\n\n'
            '第二段说明序列号屏蔽只降低识别概率，不等于风险消失。\n\n'
            '第三段说明更新包应离线获取，不该让破解系统连官方 CDN。[S2]\n\n'
            '第四段总结两个系统要严格分工，不能混用。',
          )
          .toJson(strict: true, replaced: false);
      expect(json['paragraphs'], 4);
      expect(json['coveredParagraphs'], 2);
      expect(json['coverageLow'], isTrue);
    });
  });
}
