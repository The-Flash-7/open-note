// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import '../../domain/tool_call.dart';

/// One citation in the turn-wide source ledger, with the retriever's weak flag.
class AskSource {
  const AskSource({required this.citation, required this.weak});

  final Citation citation;
  final bool weak;

  Map<String, Object?> toJson() => {
    'noteId': citation.noteId,
    'title': citation.title,
    'weak': weak,
  };
}

/// The `[S#]` namespace for one 问答 turn.
///
/// Automatic retrieval and tool calls both contribute citations. Numbering
/// each of them independently makes `[S1]` ambiguous: a `note_search` result
/// can call its first hit S1 while the automatic evidence already used S1 for
/// another note. The ledger assigns one global, stable number to every unique
/// citation and is the only source of labels the model is allowed to cite.
class AskSourceLedger {
  final List<AskSource> _sources = [];
  final Map<String, int> _indexes = {};

  int get length => _sources.length;
  bool get isEmpty => _sources.isEmpty;

  List<Citation> get citations => [
    for (final source in _sources) source.citation,
  ];

  List<AskSource> get sources => List.unmodifiable(_sources);

  static String _key(Citation citation) =>
      '${citation.noteId}:${citation.chunkId ?? citation.snippet.hashCode}';

  /// Adds [citation] unless it is already present; returns its 1-based label.
  int add(Citation citation, {bool weak = false}) {
    final existing = _indexes[_key(citation)];
    if (existing != null) return existing;
    _sources.add(AskSource(citation: citation, weak: weak));
    final index = _sources.length;
    _indexes[_key(citation)] = index;
    return index;
  }

  /// Adds a tool result's citations and returns only the newly assigned ones.
  List<(int, AskSource)> addAll(Iterable<Citation> citations) {
    final added = <(int, AskSource)>[];
    for (final citation in citations) {
      final before = _sources.length;
      final index = add(citation);
      if (_sources.length > before) added.add((index, _sources.last));
    }
    return added;
  }

  AskSource? source(int index) =>
      index >= 1 && index <= _sources.length ? _sources[index - 1] : null;

  /// The system message shown to the model after a tool added new sources.
  ///
  /// Tool outputs in 问答 deliberately use "片段 N" rather than "[S#]" so they
  /// cannot be mistaken for the global labels. This block is the bridge.
  String sourceIndexBlock(Iterable<(int, AskSource)> added) {
    final buffer = StringBuffer('<source_index>\n');
    buffer.writeln(
      '以下是本轮新加入的全局引用编号。回答里的 [S#] 只能引用 <evidence> 或 <source_index> 里的编号。',
    );
    for (final (index, source) in added) {
      buffer.writeln(
        '[S$index] 《${source.citation.title}》'
        '${source.weak ? '（弱相关）' : ''}',
      );
    }
    buffer.writeln('</source_index>');
    return buffer.toString();
  }

  /// Parses the citation markers a model wrote and checks them against the
  /// ledger. Also returns a sanitized copy with unknown markers removed, so a
  /// fabricated `[S9]` cannot survive into the transcript.
  AskCitationAudit audit(String text, {bool allowUncited = false}) {
    final prose = _withoutCode(text);
    final valid = <int>[];
    final invalid = <int>[];
    for (final match in _refPattern.allMatches(prose)) {
      for (final number in _numbers(match.group(1)!)) {
        if (number >= 1 && number <= _sources.length) {
          if (!valid.contains(number)) valid.add(number);
        } else if (!invalid.contains(number)) {
          invalid.add(number);
        }
      }
    }
    valid.sort();
    invalid.sort();
    final citedSources = [for (final index in valid) _sources[index - 1]];
    final strongCount = citedSources.where((source) => !source.weak).length;
    final isGapLike = _looksLikeGap(prose);
    final isClarification = _looksLikeClarification(prose);
    final isFeedback = _looksLikeFeedback(prose);
    final paragraphs = _factualParagraphs(prose);
    final coveredParagraphs = paragraphs.where(_hasStrongRef).length;
    // A long, multi-paragraph answer is the case where one citation at the very
    // end is not enough: the reader cannot tell which paragraph it supports.
    // Short answers, quizzes, gap reports and deliberate uncited turns are not
    // nagged about paragraph coverage.
    final longEnough =
        prose.trim().length >= _coverageMinChars ||
        paragraphs.length >= _coverageMinParagraphs;
    final coverageLow =
        !allowUncited &&
        !isGapLike &&
        !isClarification &&
        !isFeedback &&
        longEnough &&
        paragraphs.length >= 2 &&
        coveredParagraphs < paragraphs.length;
    return AskCitationAudit(
      validIndexes: valid,
      invalidIndexes: invalid,
      cited: [for (final source in citedSources) source.citation],
      strongCount: strongCount,
      weakOnly: citedSources.isNotEmpty && strongCount == 0,
      sanitized: _sanitize(text),
      isGapLike: isGapLike,
      isClarification: isClarification,
      isFeedback: isFeedback,
      mentionsGeneralKnowledge: _generalPhrases.any(prose.contains),
      allowUncited: allowUncited,
      paragraphCount: paragraphs.length,
      coveredParagraphs: coveredParagraphs,
      coverageLow: coverageLow,
    );
  }

  /// A long answer needs a marker on every factual paragraph, not one marker
  /// somewhere in the middle. 500 characters or four paragraphs is where an
  /// answer becomes a structured explanation rather than a one-line reply.
  static const int _coverageMinChars = 500;
  static const int _coverageMinParagraphs = 4;

  bool _hasStrongRef(String text) {
    for (final match in _refPattern.allMatches(text)) {
      for (final number in _numbers(match.group(1)!)) {
        if (number >= 1 &&
            number <= _sources.length &&
            !_sources[number - 1].weak) {
          return true;
        }
      }
    }
    return false;
  }

  /// Blocks that carry a claim worth checking. Blank-line separated markdown
  /// blocks are the unit users read as a paragraph; headings, rules, source
  /// lists, bare questions and tiny connective lines are not.
  static List<String> _factualParagraphs(String text) {
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final result = <String>[];
    for (final raw in normalized.split(RegExp(r'\n[ \t]*\n+'))) {
      final block = raw.trim();
      if (block.isEmpty) continue;
      if (_isStructuralOnly(block)) continue;
      if (_isSourceList(block)) continue;
      final withoutRefs = block.replaceAll(_refPattern, ' ').trim();
      if (withoutRefs.length < 12) continue;
      if (_isBareQuestion(block)) continue;
      result.add(block);
    }
    return result;
  }

  static final RegExp _headingLine = RegExp(r'^#{1,6}\s');
  static final RegExp _ruleLine = RegExp(r'^(?:-{3,}|\*{3,}|_{3,})$');
  static final RegExp _boldOnlyLine = RegExp(
    r'^(?:\*\*[^*\n]+\*\*|__[^_\n]+__)$',
  );
  static final RegExp _sentenceEnd = RegExp(r'[。！？!?]');
  static final RegExp _sourceLine = RegExp(
    r'^(?:来源|参考|引用|出处|sources?|references?)\s*[:：]',
    caseSensitive: false,
  );

  static bool _isStructuralOnly(String block) {
    final lines = block
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty);
    if (lines.isEmpty) return true;
    if (lines.length == 1 &&
        lines.first.length <= 40 &&
        _boldOnlyLine.hasMatch(lines.first) &&
        !_sentenceEnd.hasMatch(lines.first)) {
      return true;
    }
    return lines.every(
      (line) => _headingLine.hasMatch(line) || _ruleLine.hasMatch(line),
    );
  }

  static bool _isSourceList(String block) {
    if (block.length > 300) return false;
    final firstLine = block
        .split('\n')
        .first
        .replaceAll(RegExp(r'^[>*\-\s]+'), '')
        .trim();
    return _sourceLine.hasMatch(firstLine);
  }

  static bool _isBareQuestion(String block) {
    if (block.length > 160) return false;
    final flat = block.replaceAll(RegExp(r'\s+'), '');
    if (!flat.endsWith('?') && !flat.endsWith('？')) return false;
    // A paragraph that states facts and then asks a question is still a factual
    // paragraph; only a question-shaped block is exempt.
    return !RegExp(r'[。！!]').hasMatch(flat);
  }

  static final RegExp _refPattern = RegExp(
    r'[\[［【]\s*S\s*(\d+(?:\s*[,，、\-–]\s*(?:S\s*)?\d+)*)\s*[\]］】]',
    caseSensitive: false,
  );

  static Iterable<int> _numbers(String group) => RegExp(
    r'\d+',
  ).allMatches(group).map((match) => int.parse(match.group(0)!));

  /// Code examples often contain literal `[S1]`; they are not claims. Fenced
  /// blocks become blank lines rather than spaces so they do not glue two
  /// prose paragraphs into one coverage unit.
  static String _withoutCode(String text) => text
      .replaceAll(RegExp(r'```[\s\S]*?```'), '\n\n')
      .replaceAll(RegExp(r'`[^`\n]*`'), ' ');

  String _sanitize(String text) {
    final parts = text.split('```');
    for (var i = 0; i < parts.length; i += 2) {
      parts[i] = parts[i].replaceAllMapped(_refPattern, (match) {
        final numbers =
            _numbers(match.group(1)!)
                .where((number) => number >= 1 && number <= _sources.length)
                .toSet()
                .toList()
              ..sort();
        if (numbers.isEmpty) return '';
        return numbers.map((number) => '[S$number]').join();
      });
    }
    return parts.join('```');
  }

  static const List<String> _gapPhrases = [
    '没有找到',
    '没有覆盖',
    '未覆盖',
    '没有提到',
    '未提及',
    '没有相关笔记',
    '笔记里没有',
    '笔记中没有',
    '无法从笔记',
    '没有足够',
    '找不到',
  ];

  static const List<String> _generalPhrases = [
    '通用知识',
    '通用',
    '家常',
    '一般来说',
    '通常来说',
    '模型补充',
    '以下不在你的笔记',
    '常识',
    '一般',
    '通常',
  ];

  static const List<String> _feedbackPhrases = [
    '答对',
    '回答正确',
    '不对',
    '再想想',
    '很接近',
    '接近了',
    '你的答案',
    '这道题',
  ];

  static bool _looksLikeGap(String text) {
    final trimmed = text.trim();
    // A short "the notes do not cover this" explanation is a gap. A 4000-char
    // recipe that opens with that sentence is not.
    if (trimmed.length > 700) return false;
    final flat = trimmed.replaceAll(RegExp(r'\s+'), '');
    if (!_gapPhrases.any(flat.contains)) return false;
    // "笔记里没有……但一般来说……" is not a gap answer; it is the model
    // filling the gap with its own knowledge.
    if (_generalPhrases.any(flat.contains)) return false;
    // A gap explanation is a few sentences. A recipe with headings or numbered
    // steps is not, even when its first sentence says the notes are empty.
    final lines = trimmed
        .split('\n')
        .where((line) => line.trim().isNotEmpty)
        .length;
    if (lines > 6) return false;
    final structured = RegExp(
      r'^\s*(?:#{1,6}\s|[-*]\s|\d+[.)]\s)',
      multiLine: true,
    ).allMatches(trimmed).length;
    if (structured > 2) return false;
    final sentences = trimmed
        .split(RegExp(r'[。！？!?]'))
        .where((sentence) => sentence.trim().isNotEmpty)
        .length;
    return sentences <= 6;
  }

  static bool _looksLikeClarification(String text) {
    final trimmed = text.trim();
    if (trimmed.length > 180) return false;
    return trimmed.endsWith('?') || trimmed.endsWith('？');
  }

  static bool _looksLikeFeedback(String text) {
    final trimmed = text.trim();
    if (trimmed.length > 240) return false;
    return _feedbackPhrases.any(trimmed.contains);
  }

  /// A directory-style answer ("- 《A》", "- 《B》") is grounded by the
  /// `note_list` call even when the model does not repeat a marker on every
  /// line. This is deliberately narrow: prose, recipes and explanations still
  /// need a citation.
  static bool looksLikeEnumeration(String text) {
    final bullet = RegExp(r'^\s*(?:[-*]|\d+[.)])\s+');
    final lines = text.split('\n').where(bullet.hasMatch).length;
    if (lines < 2) return false;
    return text.contains('《') || text.contains('分类') || text.contains('标签');
  }
}

/// The result of checking one answer's `[S#]` markers.
class AskCitationAudit {
  const AskCitationAudit({
    required this.validIndexes,
    required this.invalidIndexes,
    required this.cited,
    required this.strongCount,
    required this.weakOnly,
    required this.sanitized,
    required this.isGapLike,
    required this.isClarification,
    required this.isFeedback,
    required this.mentionsGeneralKnowledge,
    required this.allowUncited,
    required this.paragraphCount,
    required this.coveredParagraphs,
    required this.coverageLow,
  });

  final List<int> validIndexes;
  final List<int> invalidIndexes;
  final List<Citation> cited;
  final int strongCount;
  final bool weakOnly;
  final String sanitized;
  final bool isGapLike;
  final bool isClarification;
  final bool isFeedback;
  final bool mentionsGeneralKnowledge;
  final bool allowUncited;
  final int paragraphCount;
  final int coveredParagraphs;
  final bool coverageLow;

  bool get hasRefs => validIndexes.isNotEmpty;
  bool get hasStrongRefs => strongCount > 0;
  bool get hasInvalidRefs => invalidIndexes.isNotEmpty;
  int get uncoveredParagraphs => paragraphCount - coveredParagraphs;

  /// Whether a strict 问答 answer may stand.
  ///
  /// Factual answers need a non-weak source. Questions, quiz feedback,
  /// explicit gap reports and pure enumerations are allowed without a marker:
  /// forcing a citation onto "你指的是哪一篇？" would only teach the model to
  /// decorate every sentence with fake sources.
  bool strictAllows() {
    // Strict mode is not "cite a note somewhere"; a single general-knowledge
    // section means the answer left the notes, even if another sentence cites
    // one.
    if (mentionsGeneralKnowledge) return false;
    return hasStrongRefs ||
        isGapLike ||
        isClarification ||
        isFeedback ||
        allowUncited;
  }

  Map<String, Object?> toJson({required bool strict, required bool replaced}) =>
      {
        'valid': validIndexes.length,
        'invalid': invalidIndexes.length,
        'strong': strongCount,
        'weakOnly': weakOnly,
        'strict': strict,
        'replaced': replaced,
        'allowUncited': allowUncited,
        'paragraphs': paragraphCount,
        'coveredParagraphs': coveredParagraphs,
        'coverageLow': coverageLow,
      };
}
