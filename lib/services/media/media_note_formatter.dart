// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

/// Builds the visible Markdown for a media/recording note. The raw transcript
/// is kept only as an attachment; putting it in the note made every generated
/// note end with a large "转录全文" area and pushed the useful summary away.
String buildMediaNoteContent({
  required String title,
  required String source,
  required String durationLabel,
  required String engineLabel,
  String? languageLabel,
  required String summary,
  required String body,
}) {
  final buffer = StringBuffer()
    ..writeln('# $title')
    ..writeln()
    ..writeln('> 来源：$source')
    ..writeln('> 时长：$durationLabel')
    ..writeln('> 转录：$engineLabel');
  if (languageLabel != null && languageLabel.isNotEmpty) {
    buffer.writeln('> 识别语言：$languageLabel');
  }
  buffer
    ..writeln()
    ..writeln('## 摘要')
    ..writeln(summary.trim().isEmpty ? '未生成摘要。' : summary.trim())
    ..writeln()
    ..writeln('## 正文')
    ..writeln(body.trim().isEmpty ? '未生成正文。' : body.trim())
    ..writeln();
  return buffer.toString();
}

/// True when the transcript contains something besides silence/music markers.
/// Whisper often emits only "[Music]" or "(无法听到)" for a quiet recording;
/// sending that to the summary model produces a summary full of those markers.
bool hasMeaningfulSpeech(String transcript) {
  var text = transcript.toLowerCase();
  text = text.replaceAll(RegExp(r'\[\d{2}:\d{2}(?::\d{2})?\]'), ' ');
  text = text.replaceAll(RegExp(r'[(（]\s*(无法听到|無法聽到|听不清|聽不清)\s*[)）]'), ' ');
  text = text.replaceAll(
    RegExp(r'\[(music|blank_audio|silence|音乐|靜音|静音)\]'),
    ' ',
  );
  text = text.replaceAll(RegExp(r'[\s.,;:!?，。！？、；：\-—…（）()\[\]【】]'), '');
  return text.isNotEmpty;
}

/// A deterministic fallback when the AI service is unavailable or returns an
/// empty summary. Keeps the note useful instead of leaving an empty heading.
String localTranscriptSummary(String transcript, {int maxChars = 140}) {
  if (!hasMeaningfulSpeech(transcript)) return '未识别到有效语音。';
  var text = transcript
      .replaceAll(RegExp(r'\[\d{2}:\d{2}(?::\d{2})?\]\s*'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (text.isEmpty) return '未识别到有效语音。';
  if (text.length <= maxChars) return text;
  text = text.substring(0, maxChars);
  final end = text.lastIndexOf(RegExp(r'[。！？.!?]'));
  if (end >= maxChars ~/ 2) return text.substring(0, end + 1);
  return '${text.trimRight()}…';
}

/// Local fallback for 平衡: insert paragraph breaks only.
///
/// 平衡 normally goes through the punctuation-only AI prompt. This deterministic
/// pass is used only when no provider is configured or a chunk call fails, and
/// it never changes a character of the transcript.
String balanceTranscriptParagraphs(
  String raw, {
  int linesPerParagraph = 4,
  int charsPerParagraph = 160,
}) {
  final text = raw.trim();
  if (text.isEmpty) return text;

  final lines = text
      .split('\n')
      .map((line) => line.trimRight())
      .where((line) => line.trim().isNotEmpty)
      .toList();
  if (lines.length > 1) {
    final paragraphs = <String>[];
    for (var i = 0; i < lines.length; i += linesPerParagraph) {
      paragraphs.add(lines.skip(i).take(linesPerParagraph).join('\n'));
    }
    return paragraphs.join('\n\n');
  }

  // A one-line transcript (timestamps off) is split after sentence
  // punctuation. Whitespace is the only thing added.
  final sentences = <String>[];
  var start = 0;
  for (var i = 0; i < text.length; i++) {
    if ('。！？!?；;'.contains(text[i])) {
      sentences.add(text.substring(start, i + 1));
      start = i + 1;
    }
  }
  if (start < text.length) sentences.add(text.substring(start));
  if (sentences.length <= 1) return text;

  final paragraphs = <String>[];
  final current = StringBuffer();
  var length = 0;
  for (final sentence in sentences) {
    final piece = sentence.trim();
    if (piece.isEmpty) continue;
    if (length > 0 && length + piece.length > charsPerParagraph) {
      paragraphs.add(current.toString().trim());
      current.clear();
      length = 0;
    }
    if (length > 0) current.write(' ');
    current.write(piece);
    length += piece.length;
  }
  if (current.isNotEmpty) paragraphs.add(current.toString().trim());
  return paragraphs.join('\n\n');
}

/// The body sits under `## 正文`, so AI section headings must be one level
/// deeper. Without this, every `## 要点` visually ended the 正文 section and
/// made it look empty.
String demoteMarkdownHeadings(String text) {
  return text.replaceAllMapped(
    RegExp(r'^(#{1,2})\s+(.+)$', multiLine: true),
    (match) => '### ${match.group(2)!.trim()}',
  );
}
