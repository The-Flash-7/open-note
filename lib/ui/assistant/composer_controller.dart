// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/material.dart';

import '../theme/app_palette.dart';

/// One skill mentioned in the composer, as a character range.
class ComposerToken {
  const ComposerToken({
    required this.start,
    required this.end,
    required this.name,
  });

  /// Inclusive start index in [TextEditingController.text].
  final int start;

  /// Exclusive end index.
  final int end;
  final String name;

  int get length => end - start;

  bool contains(int offset) => offset > start && offset < end;
}

/// Text controller that treats known skill names as inline tokens.
///
/// A [TextField] cannot host widget children in its text, so the token look is
/// done with spans: the name is tinted and given a soft background, which reads
/// as one unit while the underlying text stays a plain string. The panel owns
/// the editing rules that need to know about the tokens (atomic delete, caret
/// skipping, spacing); this class only reports the ranges and paints them.
class ComposerController extends TextEditingController {
  ComposerController({super.text});

  /// Names that should be rendered as tokens. Read lazily so a skill the agent
  /// just created is recognised without rebuilding the panel.
  Set<String> Function()? tokenNames;

  /// Style of a token, derived from the field style so font and size match.
  TextStyle Function(BuildContext context, TextStyle? base)? tokenStyle;

  String _namesKey = '';
  RegExp? _pattern;
  int _lastCaret = 0;

  int get lastCaret => _lastCaret;
  set lastCaret(int value) => _lastCaret = value;

  RegExp? _patternFor(Set<String> names) {
    final ordered = names.where((name) => name.trim().isNotEmpty).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final key = ordered.join('\u0000');
    if (key == _namesKey) return _pattern;
    _namesKey = key;
    _pattern = ordered.isEmpty
        ? null
        : RegExp(ordered.map(RegExp.escape).join('|'));
    return _pattern;
  }

  static bool isWordChar(String char) {
    final code = char.codeUnitAt(0);
    return (code >= 0x30 && code <= 0x39) ||
        (code >= 0x41 && code <= 0x5A) ||
        (code >= 0x61 && code <= 0x7A) ||
        code == 0x5F ||
        code == 0x2D;
  }

  /// All token ranges in [text], left to right.
  List<ComposerToken> tokensIn(String text) {
    final names = tokenNames?.call() ?? const <String>{};
    if (names.isEmpty || text.isEmpty) return const [];
    final pattern = _patternFor(names);
    if (pattern == null) return const [];
    final tokens = <ComposerToken>[];
    for (final match in pattern.allMatches(text)) {
      final start = match.start;
      final end = match.end;
      if (start > 0 && isWordChar(text[start - 1])) continue;
      if (end < text.length && isWordChar(text[end])) continue;
      tokens.add(
        ComposerToken(start: start, end: end, name: match.group(0) ?? ''),
      );
    }
    return tokens;
  }

  List<ComposerToken> get tokens => tokensIn(text);

  /// A caret strictly inside a token is snapped to the nearer edge; when the
  /// movement comes from [previous] the direction wins, so arrowing through a
  /// token never leaves the caret in its middle.
  int snapCaret(int offset, {int? previous, List<ComposerToken>? known}) {
    final list = known ?? tokens;
    for (final token in list) {
      if (!token.contains(offset)) continue;
      final from = previous ?? offset;
      if (from != offset) {
        return offset > from ? token.end : token.start;
      }
      final middle = token.start + token.length ~/ 2;
      return offset >= middle ? token.end : token.start;
    }
    return offset;
  }

  ComposerToken? tokenEndingAt(int offset, List<ComposerToken> known) {
    for (final token in known) {
      if (token.end == offset) return token;
    }
    return null;
  }

  ComposerToken? tokenStartingAt(int offset, List<ComposerToken> known) {
    for (final token in known) {
      if (token.start == offset) return token;
    }
    return null;
  }

  /// The range a backspace/delete should remove, expanded so a token is never
  /// split, plus where the caret lands afterwards.
  ({int start, int end, int caret})? deletionRange(
    TextSelection selection, {
    required bool backspace,
    List<ComposerToken>? known,
  }) {
    final text = value.text;
    final tokens = known ?? tokensIn(text);
    if (!selection.isValid) return null;
    if (!selection.isCollapsed) {
      var start = selection.start;
      var end = selection.end;
      for (final token in tokens) {
        if (token.end <= start || token.start >= end) continue;
        if (token.start < start) start = token.start;
        if (token.end > end) end = token.end;
      }
      return (start: start, end: end, caret: start);
    }
    final offset = selection.baseOffset;
    final inside = tokenAt(offset, tokens);
    if (inside != null) {
      return (
        start: inside.start,
        end: _consumeFollowingSpace(text, inside.end),
        caret: inside.start,
      );
    }
    if (backspace) {
      final token = tokenEndingAt(offset, tokens);
      if (token != null) {
        return (
          start: token.start,
          end: _consumeFollowingSpace(text, token.end),
          caret: token.start,
        );
      }
      // The caret can sit on the space the composer inserts after a token.
      if (offset > 0 && offset <= text.length && text[offset - 1] == ' ') {
        final before = tokenEndingAt(offset - 1, tokens);
        if (before != null) {
          return (start: before.start, end: offset, caret: before.start);
        }
      }
      return null;
    }
    final token = tokenStartingAt(offset, tokens);
    if (token != null) {
      return (
        start: offset,
        end: _consumeFollowingSpace(text, token.end),
        caret: offset,
      );
    }
    if (offset < text.length && text[offset] == ' ') {
      final next = tokenStartingAt(offset + 1, tokens);
      if (next != null) {
        return (start: offset, end: next.end, caret: offset);
      }
    }
    return null;
  }

  int _consumeFollowingSpace(String text, int end) =>
      end < text.length && text[end] == ' ' ? end + 1 : end;

  ComposerToken? tokenAt(int offset, List<ComposerToken> known) {
    for (final token in known) {
      if (token.contains(offset)) return token;
    }
    return null;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final text = value.text;
    final tokens = tokensIn(text);
    final composing = withComposing && value.composing.isValid
        ? value.composing
        : TextRange.empty;
    final hasComposing =
        !composing.isCollapsed && composing.end <= text.length;
    if (tokens.isEmpty && !hasComposing) {
      return TextSpan(style: style, text: text);
    }
    final base = style ?? DefaultTextStyle.of(context).style;
    final tokenStyle = this.tokenStyle?.call(context, base) ??
        base.copyWith(
          color: context.palette.brandStrong,
          backgroundColor: context.palette.brandSoft,
          fontWeight: FontWeight.w600,
        );
    final composingStyle = base.copyWith(
      decoration: TextDecoration.underline,
      decorationColor: base.color,
    );

    // Split the text at every token and composing boundary so one segment can
    // be a token, underlined composition, or both.
    final bounds = <int>{0, text.length};
    for (final token in tokens) {
      bounds.add(token.start);
      bounds.add(token.end);
    }
    if (hasComposing) {
      bounds.add(composing.start);
      bounds.add(composing.end);
    }
    final ordered = bounds.where((o) => o >= 0 && o <= text.length).toList()
      ..sort();
    final children = <InlineSpan>[];
    for (var i = 0; i < ordered.length - 1; i++) {
      final start = ordered[i];
      final end = ordered[i + 1];
      if (end <= start) continue;
      final inToken = tokens.any(
        (token) => start >= token.start && end <= token.end,
      );
      final inComposing = hasComposing &&
          start >= composing.start &&
          end <= composing.end;
      if (!inToken && !inComposing) {
        children.add(TextSpan(text: text.substring(start, end)));
        continue;
      }
      var segment = inToken ? tokenStyle : base;
      if (inComposing) {
        segment = segment.merge(composingStyle);
      }
      children.add(
        TextSpan(text: text.substring(start, end), style: segment),
      );
    }
    return TextSpan(style: style, children: children);
  }
}
