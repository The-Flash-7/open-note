// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:charset/charset.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import '../core/logger.dart';
import '../domain/app_settings.dart';
import '../domain/note.dart';
import 'attachment_store.dart';
import 'note_service.dart';
import 'python_gateway.dart';

/// Extensions the note importer accepts. Keep this list in sync with the
/// picker in the import dialog and the docs.
const documentImportExtensions = <String>[
  'pdf',
  'docx',
  'doc',
  'txt',
  'md',
  'markdown',
  'html',
  'htm',
  'rtf',
  'pptx',
  'csv',
  'tsv',
  'json',
  'yaml',
  'yml',
  'xml',
  'log',
];

const maxDocumentImportBytes = 80 * 1024 * 1024;

class DocumentImportException implements Exception {
  DocumentImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

class DocumentImportResult {
  const DocumentImportResult({
    required this.sourcePath,
    required this.fileName,
    this.noteId,
    this.title,
    this.error,
  });

  final String sourcePath;
  final String fileName;
  final String? noteId;
  final String? title;
  final String? error;

  bool get ok => noteId != null;
}

/// Turns external text documents into notes, keeping the original file as an
/// attachment and leaving a traceable source title.
///
/// The parser is intentionally local-only. PDF/PPTX use the bundled Python
/// engine (pypdf/python-pptx); DOCX is parsed directly from its XML package so
/// it works even before the engine is ready; TXT/Markdown/HTML are decoded in
/// Dart. Legacy `.doc`/`.rtf` use the tools already present on each platform
/// (TextEdit's textutil on macOS, Word on Windows, LibreOffice on Linux).
class DocumentImportService {
  DocumentImportService({
    required this.notes,
    required this.attachments,
    required this.python,
    required this.settings,
    required this.rootDirectory,
  });

  final NoteService notes;
  final AttachmentStore attachments;
  final PythonGateway python;
  final AppSettings Function() settings;
  final Directory rootDirectory;

  Future<List<DocumentImportResult>> importPaths(
    Iterable<String> paths, {
    void Function(int completed, int total, String fileName)? onProgress,
  }) async {
    final values = paths.toList(growable: false);
    final results = <DocumentImportResult>[];
    for (var i = 0; i < values.length; i++) {
      final path = values[i];
      final name = p.basename(path);
      onProgress?.call(i, values.length, name);
      results.add(await importFile(path));
      onProgress?.call(i + 1, values.length, name);
    }
    return results;
  }

  Future<DocumentImportResult> importFile(String path) async {
    final fileName = p.basename(path);
    try {
      final file = File(path);
      if (!await file.exists()) {
        throw DocumentImportException('文件不存在');
      }
      final size = await file.length();
      if (size == 0) {
        throw DocumentImportException('文件是空的');
      }
      if (size > maxDocumentImportBytes) {
        throw DocumentImportException(
          '文件超过 ${maxDocumentImportBytes ~/ (1024 * 1024)} MB，无法导入',
        );
      }
      final ext = p.extension(fileName).replaceFirst('.', '').toLowerCase();
      if (!documentImportExtensions.contains(ext)) {
        throw DocumentImportException('不支持的文件类型：.${ext.isEmpty ? '?' : ext}');
      }
      final extracted = _finalize(await _extractText(file, ext), ext);
      if (extracted.isEmpty) {
        throw DocumentImportException('没有提取到文字，扫描版 PDF 需要先做 OCR');
      }
      final note = await notes.create(
        title: _titleFor(fileName),
        content: extracted,
        format: formatForImportedContent(ext, extracted),
        sourceType: NoteSourceType.import,
        sourceTitle: fileName,
      );
      try {
        await attachments.saveFile(
          noteId: note.id,
          sourcePath: path,
          fileName: fileName,
        );
      } catch (error, stack) {
        // The extracted text is already safely in the note; the original is a
        // convenience copy, so its failure must not fail the import.
        AppLogger.instance.warn(
          'import',
          'Failed to attach source document',
          error: error,
          stackTrace: stack,
        );
      }
      return DocumentImportResult(
        sourcePath: path,
        fileName: fileName,
        noteId: note.id,
        title: note.title,
      );
    } catch (error, stack) {
      AppLogger.instance.warn(
        'import',
        'Failed to import $fileName',
        error: error,
        stackTrace: stack,
      );
      return DocumentImportResult(
        sourcePath: path,
        fileName: fileName,
        error: _describe(error),
      );
    }
  }

  Future<String> _extractText(File file, String ext) async {
    switch (ext) {
      case 'pdf':
      case 'pptx':
        return _extractWithEngine(file, ext);
      case 'docx':
        return extractDocxText(await file.readAsBytes());
      case 'html':
      case 'htm':
        return extractHtmlText(decodeDocumentText(await file.readAsBytes()));
      case 'doc':
      case 'rtf':
        return _extractLegacy(file);
      case 'txt':
      case 'md':
      case 'markdown':
      case 'csv':
      case 'tsv':
      case 'json':
      case 'yaml':
      case 'yml':
      case 'xml':
      case 'log':
        return decodeDocumentText(await file.readAsBytes());
      default:
        throw DocumentImportException('不支持的文件类型：.$ext');
    }
  }

  Future<String> _extractWithEngine(File file, String ext) async {
    final started = await python.ensureStarted(
      supportDirectory: rootDirectory,
      settings: settings(),
    );
    if (!started) {
      throw DocumentImportException('本地解析引擎不可用，无法读取 PDF/PPTX 文件');
    }
    final ingest = Directory(
      p.join(rootDirectory.path, 'engine_data', 'imports'),
    );
    await ingest.create(recursive: true);
    final temp = File(
      p.join(
        ingest.path,
        'import_${DateTime.now().microsecondsSinceEpoch}.$ext',
      ),
    );
    try {
      await file.copy(temp.path);
      final text = await python.parseDocument(temp.path);
      if (text == null) {
        throw DocumentImportException('未能读取 .$ext 文件，文件可能已加密或损坏');
      }
      return text;
    } finally {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {}
    }
  }

  Future<String> _extractLegacy(File file) async {
    if (Platform.isMacOS) return _extractWithTextutil(file);
    if (Platform.isWindows) return _extractWithWordCom(file);
    return _extractWithLibreOffice(file);
  }

  Future<String> _extractWithTextutil(File file) async {
    final result = await Process.run(
      'textutil',
      ['-convert', 'txt', '-stdout', file.path],
      stdoutEncoding: null,
      stderrEncoding: null,
    );
    if (result.exitCode != 0) {
      throw DocumentImportException(
        '无法读取该文档：${_processError(result, 'textutil 转换失败')}',
      );
    }
    return decodeDocumentText(result.stdout as List<int>);
  }

  Future<String> _extractWithWordCom(File file) async {
    final workspace = await Directory.systemTemp.createTemp('opennote_doc_');
    final script = File(p.join(workspace.path, 'convert.ps1'));
    final output = File(p.join(workspace.path, 'output.txt'));
    try {
      const source = r'''
param(
  [Parameter(Mandatory = $true)][string]$Source,
  [Parameter(Mandatory = $true)][string]$Target
)
$ErrorActionPreference = 'Stop'
$word = $null
$doc = $null
try {
  $word = New-Object -ComObject Word.Application
  $word.Visible = $false
  $word.DisplayAlerts = 0
  $doc = $word.Documents.Open($Source, $false, $true)
  $text = $doc.Content.Text
  [System.IO.File]::WriteAllText($Target, $text, (New-Object System.Text.UTF8Encoding($false)))
  exit 0
} catch {
  [Console]::Error.WriteLine($_.Exception.Message)
  exit 1
} finally {
  if ($doc -ne $null) { try { $doc.Close($false) } catch {} }
  if ($word -ne $null) { try { $word.Quit() } catch {} }
}
''';
      // Windows PowerShell 5.1 reads a BOM-less script as the ANSI codepage.
      await script.writeAsBytes([
        0xEF,
        0xBB,
        0xBF,
        ...utf8.encode(source),
      ], flush: true);
      final result = await Process.run(
        'powershell',
        [
          '-NoProfile',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          script.path,
          '-Source',
          file.path,
          '-Target',
          output.path,
        ],
        stdoutEncoding: null,
        stderrEncoding: null,
      );
      if (result.exitCode != 0 || !await output.exists()) {
        throw DocumentImportException(
          '旧版 .doc/RTF 需要安装 Microsoft Word，或先在 Word 中另存为 .docx 再导入'
          '（${_processError(result, 'Word 转换失败')}）',
        );
      }
      return decodeDocumentText(await output.readAsBytes());
    } finally {
      try {
        await workspace.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<String> _extractWithLibreOffice(File file) async {
    final workspace = await Directory.systemTemp.createTemp('opennote_doc_');
    try {
      for (final binary in ['libreoffice', 'soffice']) {
        ProcessResult result;
        try {
          result = await Process.run(
            binary,
            [
              '--headless',
              '--convert-to',
              'txt:Text',
              '--outdir',
              workspace.path,
              file.path,
            ],
            stdoutEncoding: null,
            stderrEncoding: null,
          );
        } on ProcessException {
          continue;
        }
        final output = File(
          p.join(
            workspace.path,
            '${p.basenameWithoutExtension(file.path)}.txt',
          ),
        );
        if (result.exitCode == 0 && await output.exists()) {
          return decodeDocumentText(await output.readAsBytes());
        }
      }
      throw DocumentImportException(
        '旧版 .doc/RTF 需要安装 LibreOffice，或先另存为 .docx 再导入',
      );
    } finally {
      try {
        await workspace.delete(recursive: true);
      } catch (_) {}
    }
  }

  static String _describe(Object error) =>
      error is DocumentImportException ? error.message : '导入失败：$error';

  static String _processError(ProcessResult result, String fallback) {
    final raw = result.stderr;
    final text = raw is List<int>
        ? utf8.decode(raw, allowMalformed: true).trim()
        : raw.toString().trim();
    if (text.isNotEmpty) return text.split('\n').first;
    return fallback;
  }

  static String _titleFor(String fileName) {
    final title = p.basenameWithoutExtension(fileName).trim();
    return title.isEmpty ? '未命名文档' : title;
  }

  static String _finalize(String text, String ext) {
    var value = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (ext == 'pdf' || ext == 'pptx') {
      // Structured PDF output already contains Markdown list/table indentation;
      // only trim trailing whitespace and repeated blank lines. Older plain
      // PDF/PPTX extraction still had padded trailing spaces.
      value = value
          .split('\n')
          .map((line) => line.trimRight())
          .join('\n')
          .replaceAll(RegExp(r'\n{3,}'), '\n\n');
    }
    return value.trim();
  }
}

/// Picks the note format from the generated content, not just the source
/// extension. A PDF whose extraction is ordinary paragraphs should open as
/// plain text; generated headings/tables/lists open as Markdown.
NoteFormat formatForImportedContent(String ext, String content) {
  if (ext == 'md' || ext == 'markdown') return NoteFormat.markdown;
  if (const {
    'pdf',
    'docx',
    'doc',
    'pptx',
    'rtf',
    'html',
    'htm',
  }.contains(ext)) {
    return looksLikeMarkdown(content)
        ? NoteFormat.markdown
        : NoteFormat.plainText;
  }
  return NoteFormat.plainText;
}

/// Whether imported text contains real Markdown structure rather than plain
/// paragraphs. The note editor's format label should follow the generated
/// content, not the source extension.
bool looksLikeMarkdown(String text) {
  final lines = text.split('\n');
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index];
    if (RegExp(r'^\s*(?:```|~~~)').hasMatch(line)) return true;
    if (RegExp(r'^\s{0,3}#{1,6}\s+\S').hasMatch(line)) return true;
    if (RegExp(r'^\s{0,3}(?:[-*+]|\d+[.)])\s+\S').hasMatch(line)) return true;
    if (RegExp(r'^\s{0,3}>\s').hasMatch(line)) return true;
    if (RegExp(r'^\s*\|?\s*:?-{3,}:?\s*\|').hasMatch(line)) return true;
    if (RegExp(r'\*\*[^*\n]+\*\*').hasMatch(line)) return true;
    if (RegExp(r'\[[^\]\n]+\]\([^)\n]+\)').hasMatch(line)) return true;
    if (RegExp(r'`[^`\n]+`').hasMatch(line)) return true;
  }
  return false;
}

/// Decodes a text document, covering the encodings Chinese users actually hit:
/// UTF-8 (with or without BOM), UTF-16 LE/BE from Windows Notepad, and GBK.
String decodeDocumentText(List<int> bytes) {
  if (bytes.isEmpty) return '';
  if (_startsWith(bytes, const [0xEF, 0xBB, 0xBF])) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }
  if (_startsWith(bytes, const [0xFF, 0xFE])) {
    return _decodeUtf16(bytes, littleEndian: true, start: 2);
  }
  if (_startsWith(bytes, const [0xFE, 0xFF])) {
    return _decodeUtf16(bytes, littleEndian: false, start: 2);
  }
  final sample = bytes.take(256).toList(growable: false);
  if (sample.contains(0)) {
    var evenZero = 0;
    var oddZero = 0;
    for (var i = 0; i < sample.length; i++) {
      if (sample[i] == 0) {
        if (i.isEven) {
          evenZero++;
        } else {
          oddZero++;
        }
      }
    }
    if (evenZero > sample.length ~/ 8) {
      return _decodeUtf16(bytes, littleEndian: false);
    }
    if (oddZero > sample.length ~/ 8) {
      return _decodeUtf16(bytes, littleEndian: true);
    }
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    // Chinese plain-text files downloaded from older Windows tools are often
    // GBK. Decoding malformed sequences as replacement characters is better
    // than rejecting the whole import.
    return gbk.decode(bytes, allowMalformed: true);
  }
}

bool _startsWith(List<int> bytes, List<int> prefix) {
  if (bytes.length < prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (bytes[i] != prefix[i]) return false;
  }
  return true;
}

String _decodeUtf16(
  List<int> bytes, {
  required bool littleEndian,
  int start = 0,
}) {
  final units = <int>[];
  for (var i = start; i + 1 < bytes.length; i += 2) {
    final low = bytes[i];
    final high = bytes[i + 1];
    units.add(littleEndian ? low | (high << 8) : (low << 8) | high);
  }
  return String.fromCharCodes(units);
}

/// Extracts readable text from an HTML document while keeping block
/// boundaries as line breaks.
String extractHtmlText(String html) {
  final document = html_parser.parse(html);
  final buffer = StringBuffer();
  void visit(dom.Node node) {
    if (node is dom.Text) {
      buffer.write(node.text);
      return;
    }
    if (node is! dom.Element) {
      for (final child in node.nodes) {
        visit(child);
      }
      return;
    }
    final tag = node.localName ?? '';
    if (tag == 'script' || tag == 'style' || tag == 'noscript') return;
    if (tag == 'br') {
      buffer.write('\n');
      return;
    }
    final block = const {
      'p',
      'div',
      'li',
      'h1',
      'h2',
      'h3',
      'h4',
      'h5',
      'h6',
      'section',
      'article',
      'blockquote',
      'tr',
      'td',
      'th',
      'pre',
    }.contains(tag);
    if (block) buffer.write('\n');
    for (final child in node.nodes) {
      visit(child);
    }
    if (block) buffer.write('\n');
  }

  visit(document.body ?? document.documentElement ?? document);
  return _normalizeBlockText(buffer.toString());
}

String _normalizeBlockText(String text) {
  final lines = text
      .split('\n')
      .map((line) => line.replaceAll(RegExp(r'[ \t]+'), ' ').trim());
  final kept = <String>[];
  for (final line in lines) {
    if (line.isEmpty && (kept.isEmpty || kept.last.isEmpty)) continue;
    kept.add(line);
  }
  return kept.join('\n').trim();
}

/// Reads the body of a `.docx` package as Markdown. Word stores text in
/// `word/document.xml`; headings, lists and tables are preserved, and common
/// layout tables are expanded into sectioned text instead of being flattened
/// cell-by-cell in arbitrary order.
String extractDocxText(List<int> bytes) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw DocumentImportException('无法读取 Word 文档');
  }
  final entry = archive.findFile('word/document.xml');
  if (entry == null) {
    throw DocumentImportException('Word 文档结构异常：缺少正文');
  }
  final XmlDocument document;
  try {
    document = XmlDocument.parse(
      utf8.decode(entry.content, allowMalformed: true),
    );
  } catch (_) {
    throw DocumentImportException('Word 文档正文无法解析');
  }
  final body = _docxFirstChild(document.rootElement, 'body');
  if (body == null) {
    throw DocumentImportException('Word 文档结构异常：缺少正文');
  }

  final context = _DocxContext(
    styleLevels: _docxStyleLevels(_parseDocxXml(archive, 'word/styles.xml')),
    numbering: _docxNumbering(_parseDocxXml(archive, 'word/numbering.xml')),
  );
  final output = <String>[];
  for (final block in _docxBlockElements(body)) {
    if (block.name.local == 'p') {
      final paragraph = _readDocxParagraph(block, context);
      final markdown = _docxParagraphMarkdown(paragraph);
      if (markdown.isNotEmpty) output.add(markdown);
    } else if (block.name.local == 'tbl') {
      final table = _readDocxTable(block, context);
      if (table.rows.isEmpty) continue;
      if (table.layout) {
        output.addAll(_docxLayoutTableBlocks(table));
      } else {
        final markdown = _docxDataTableMarkdown(table);
        if (markdown.isNotEmpty) output.add(markdown);
      }
    }
  }
  final result = _joinDocxBlocks(output);
  if (result.isEmpty) {
    throw DocumentImportException('Word 文档中没有可提取的文字');
  }
  return result;
}

XmlDocument? _parseDocxXml(Archive archive, String path) {
  final entry = archive.findFile(path);
  if (entry == null) return null;
  try {
    return XmlDocument.parse(utf8.decode(entry.content, allowMalformed: true));
  } catch (_) {
    return null;
  }
}

class _DocxContext {
  const _DocxContext({required this.styleLevels, required this.numbering});

  final Map<String, int> styleLevels;
  final Map<String, Map<int, String>> numbering;
}

class _DocxRun {
  const _DocxRun(this.text, {required this.bold, required this.italic});

  final String text;
  final bool bold;
  final bool italic;
}

class _DocxParagraph {
  const _DocxParagraph({
    required this.plain,
    required this.inline,
    required this.headingLevel,
    required this.listPrefix,
    required this.allBold,
  });

  final String plain;
  final String inline;
  final int? headingLevel;
  final String? listPrefix;
  final bool allBold;
}

class _DocxTableCell {
  const _DocxTableCell({
    required this.paragraphs,
    required this.span,
    required this.vMergeContinue,
  });

  final List<_DocxParagraph> paragraphs;
  final int span;
  final bool vMergeContinue;
}

class _DocxTable {
  const _DocxTable({
    required this.rows,
    required this.columns,
    required this.layout,
  });

  final List<List<_DocxTableCell>> rows;
  final int columns;
  final bool layout;
}

Iterable<XmlElement> _docxBlockElements(XmlElement parent) sync* {
  for (final child in parent.children.whereType<XmlElement>()) {
    final local = child.name.local;
    if (local == 'p' || local == 'tbl') {
      yield child;
    } else if (local == 'sdt') {
      final content = _docxFirstChild(child, 'sdtContent');
      if (content != null) yield* _docxBlockElements(content);
    } else if (local == 'customXml') {
      yield* _docxBlockElements(child);
    }
  }
}

_DocxParagraph _readDocxParagraph(XmlElement paragraph, _DocxContext context) {
  final runs = _mergeDocxRuns(_docxRuns(paragraph));
  final plain = _collapseWhitespace(runs.map((run) => run.text).join());
  final inline = _collapseWhitespace(_docxInlineRuns(runs));
  final meaningful = runs.where((run) => run.text.trim().isNotEmpty).toList();
  return _DocxParagraph(
    plain: plain,
    inline: inline,
    headingLevel: _docxHeadingLevel(paragraph, context.styleLevels),
    listPrefix: _docxListPrefix(paragraph, context.numbering),
    allBold: meaningful.isNotEmpty && meaningful.every((run) => run.bold),
  );
}

List<_DocxRun> _docxRuns(XmlElement paragraph) {
  final result = <_DocxRun>[];
  for (final run in paragraph.descendants.whereType<XmlElement>()) {
    if (run.name.local != 'r') continue;
    if (!_docxRunBelongsToParagraph(run, paragraph)) continue;
    if (_docxHasAncestor(run, 'del', stopAt: paragraph)) continue;
    final buffer = StringBuffer();
    for (final element in run.descendants.whereType<XmlElement>()) {
      if (element.name.prefix != null && element.name.prefix != 'w') continue;
      switch (element.name.local) {
        case 't':
          buffer.write(element.innerText);
        case 'tab':
          buffer.write(' ');
        case 'br':
        case 'cr':
          buffer.write('\n');
        case 'noBreakHyphen':
          buffer.write('-');
      }
    }
    final text = buffer.toString();
    if (text.isEmpty) continue;
    result.add(
      _DocxRun(
        text.replaceAll(RegExp(r'[\r\n\t]+'), ' '),
        bold: _docxRunToggle(run, 'b'),
        italic: _docxRunToggle(run, 'i'),
      ),
    );
  }
  return result;
}

List<_DocxRun> _mergeDocxRuns(List<_DocxRun> runs) {
  final merged = <_DocxRun>[];
  for (final run in runs) {
    if (run.text.isEmpty) continue;
    if (merged.isNotEmpty &&
        merged.last.bold == run.bold &&
        merged.last.italic == run.italic) {
      final previous = merged.removeLast();
      merged.add(
        _DocxRun(
          previous.text + run.text,
          bold: previous.bold,
          italic: previous.italic,
        ),
      );
    } else {
      merged.add(run);
    }
  }
  return merged;
}

String _docxInlineRuns(List<_DocxRun> runs) {
  final buffer = StringBuffer();
  for (final run in runs) {
    final text = run.text;
    if (text.isEmpty) continue;
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      buffer.write(text);
      continue;
    }
    final start = text.indexOf(trimmed);
    final end = start + trimmed.length;
    buffer.write(text.substring(0, start));
    final marker = run.bold && run.italic
        ? '***'
        : run.bold
        ? '**'
        : run.italic
        ? '*'
        : '';
    if (marker.isEmpty) {
      buffer.write(trimmed);
    } else {
      buffer.write('$marker$trimmed$marker');
    }
    buffer.write(text.substring(end));
  }
  return buffer.toString();
}

bool _docxRunToggle(XmlElement run, String localName) {
  final properties = _docxFirstChild(run, 'rPr');
  if (properties == null) return false;
  for (final name in [localName, '${localName}Cs']) {
    for (final element in properties.children.whereType<XmlElement>()) {
      if (element.name.local != name) continue;
      final value = (_xmlAttribute(element, 'val') ?? '').toLowerCase();
      if (value == '0' ||
          value == 'false' ||
          value == 'off' ||
          value == 'none') {
        continue;
      }
      return true;
    }
  }
  return false;
}

bool _docxRunBelongsToParagraph(XmlElement run, XmlElement paragraph) {
  XmlNode? node = run.parent;
  while (node != null) {
    if (node == paragraph) return true;
    if (node is XmlElement && node.name.local == 'p') return false;
    node = node.parent;
  }
  return false;
}

bool _docxHasAncestor(
  XmlElement element,
  String localName, {
  required XmlElement stopAt,
}) {
  XmlNode? node = element.parent;
  while (node != null && node != stopAt) {
    if (node is XmlElement && node.name.local == localName) return true;
    node = node.parent;
  }
  return false;
}

int? _docxHeadingLevel(XmlElement paragraph, Map<String, int> styleLevels) {
  final properties = _docxFirstChild(paragraph, 'pPr');
  if (properties == null) return null;
  final style = _docxFirstChild(properties, 'pStyle');
  if (style != null) {
    final styleId = _xmlAttribute(style, 'val') ?? '';
    final mapped = styleLevels[styleId] ?? _docxHeadingLevelFromName(styleId);
    if (mapped != null) return mapped;
  }
  final outline = _docxFirstChild(properties, 'outlineLvl');
  if (outline != null) {
    final raw = _xmlAttribute(outline, 'val');
    final level = int.tryParse(raw ?? '');
    if (level != null && level >= 0 && level < 9) {
      return (level + 1).clamp(1, 6);
    }
  }
  return null;
}

Map<String, int> _docxStyleLevels(XmlDocument? styles) {
  if (styles == null) return const {};
  final names = <String, String>{};
  final basedOn = <String, String>{};
  for (final style in styles.descendants.whereType<XmlElement>()) {
    if (style.name.local != 'style') continue;
    final type = _xmlAttribute(style, 'type');
    if (type != null && type != 'paragraph') continue;
    final id = _xmlAttribute(style, 'styleId');
    if (id == null || id.isEmpty) continue;
    final nameElement = _docxFirstChild(style, 'name');
    final name = nameElement == null ? null : _xmlAttribute(nameElement, 'val');
    if (name != null) names[id] = name;
    final baseElement = _docxFirstChild(style, 'basedOn');
    final base = baseElement == null ? null : _xmlAttribute(baseElement, 'val');
    if (base != null && base.isNotEmpty) basedOn[id] = base;
  }
  final result = <String, int>{};
  for (final id in names.keys) {
    var current = id;
    for (var depth = 0; depth < 8; depth++) {
      final level =
          _docxHeadingLevelFromName(names[current]) ??
          _docxHeadingLevelFromName(current);
      if (level != null) {
        result[id] = level;
        break;
      }
      final next = basedOn[current];
      if (next == null || next == current) break;
      current = next;
    }
  }
  return result;
}

int? _docxHeadingLevelFromName(String? raw) {
  final name = raw?.trim();
  if (name == null || name.isEmpty) return null;
  final lower = name.toLowerCase();
  if (lower == 'title') return 1;
  if (lower == 'subtitle') return 2;
  final match = RegExp(
    r'^(?:heading|标题|標題)\s*([1-6])$',
    caseSensitive: false,
  ).firstMatch(name);
  if (match != null) return int.parse(match.group(1)!);
  return null;
}

Map<String, Map<int, String>> _docxNumbering(XmlDocument? numbering) {
  if (numbering == null) return const {};
  final abstracts = <String, Map<int, String>>{};
  for (final abstract in numbering.descendants.whereType<XmlElement>()) {
    if (abstract.name.local != 'abstractNum') continue;
    final id = _xmlAttribute(abstract, 'abstractNumId');
    if (id == null) continue;
    final levels = <int, String>{};
    for (final level in abstract.children.whereType<XmlElement>()) {
      if (level.name.local != 'lvl') continue;
      final ilvl = int.tryParse(_xmlAttribute(level, 'ilvl') ?? '');
      final formatElement = _docxFirstChild(level, 'numFmt');
      if (ilvl == null || formatElement == null) continue;
      levels[ilvl] = _xmlAttribute(formatElement, 'val') ?? 'bullet';
    }
    abstracts[id] = levels;
  }
  final result = <String, Map<int, String>>{};
  for (final num in numbering.descendants.whereType<XmlElement>()) {
    if (num.name.local != 'num') continue;
    final numId = _xmlAttribute(num, 'numId');
    final abstractElement = _docxFirstChild(num, 'abstractNumId');
    final abstractId = abstractElement == null
        ? null
        : _xmlAttribute(abstractElement, 'val');
    if (numId == null || abstractId == null) continue;
    final levels = abstracts[abstractId];
    if (levels != null) result[numId] = levels;
  }
  return result;
}

String? _docxListPrefix(
  XmlElement paragraph,
  Map<String, Map<int, String>> numbering,
) {
  final properties = _docxFirstChild(paragraph, 'pPr');
  if (properties == null) return null;
  final numberingProperties = _docxFirstChild(properties, 'numPr');
  if (numberingProperties == null) return null;
  final ilvlElement = _docxFirstChild(numberingProperties, 'ilvl');
  final numIdElement = _docxFirstChild(numberingProperties, 'numId');
  final level =
      (int.tryParse(
                ilvlElement == null
                    ? ''
                    : _xmlAttribute(ilvlElement, 'val') ?? '',
              ) ??
              0)
          .clamp(0, 8);
  final numId = numIdElement == null
      ? null
      : _xmlAttribute(numIdElement, 'val');
  if (numId == '0') return null;
  final format = numId == null
      ? 'bullet'
      : numbering[numId]?[level] ?? 'bullet';
  final marker = format == 'bullet' ? '-' : '1.';
  return '${'    ' * level}$marker ';
}

String _docxParagraphMarkdown(
  _DocxParagraph paragraph, {
  bool promoteBoldHeading = true,
}) {
  if (paragraph.plain.isEmpty) return '';
  if (paragraph.headingLevel != null) {
    return '${'#' * paragraph.headingLevel!} ${paragraph.plain}';
  }
  if (paragraph.listPrefix != null) {
    return '${paragraph.listPrefix}${paragraph.inline}';
  }
  if (promoteBoldHeading &&
      paragraph.allBold &&
      _docxHeadingLike(paragraph.plain)) {
    return '## ${paragraph.plain}';
  }
  return paragraph.inline;
}

bool _docxHeadingLike(String text) {
  final value = text.trim();
  if (value.isEmpty || value.length > 30) return false;
  if (RegExp(r'[。！？!?；;：:，,]\s*$').hasMatch(value)) return false;
  if (value.startsWith('http://') || value.startsWith('https://')) {
    return false;
  }
  return true;
}

_DocxTable _readDocxTable(XmlElement table, _DocxContext context) {
  final rows = <List<_DocxTableCell>>[];
  for (final row in table.children.whereType<XmlElement>()) {
    if (row.name.local != 'tr') continue;
    final cells = <_DocxTableCell>[];
    for (final cell in row.children.whereType<XmlElement>()) {
      if (cell.name.local != 'tc') continue;
      final properties = _docxFirstChild(cell, 'tcPr');
      final spanElement = properties == null
          ? null
          : _docxFirstChild(properties, 'gridSpan');
      final span =
          (int.tryParse(
                    spanElement == null
                        ? ''
                        : _xmlAttribute(spanElement, 'val') ?? '',
                  ) ??
                  1)
              .clamp(1, 50);
      final mergeElement = properties == null
          ? null
          : _docxFirstChild(properties, 'vMerge');
      final mergeValue = mergeElement == null
          ? null
          : _xmlAttribute(mergeElement, 'val');
      cells.add(
        _DocxTableCell(
          paragraphs: _docxCellParagraphs(cell, context),
          span: span,
          vMergeContinue: mergeElement != null && mergeValue != 'restart',
        ),
      );
    }
    if (cells.isNotEmpty) rows.add(cells);
  }
  if (rows.isEmpty) {
    return const _DocxTable(rows: [], columns: 0, layout: true);
  }

  final gridElement = _docxFirstChild(table, 'tblGrid');
  var columns = gridElement == null
      ? 0
      : gridElement.children
            .whereType<XmlElement>()
            .where((element) => element.name.local == 'gridCol')
            .length;
  var actualCells = 0;
  for (final row in rows) {
    var rowColumns = 0;
    for (final cell in row) {
      rowColumns += cell.span;
      actualCells++;
    }
    if (rowColumns > columns) columns = rowColumns;
  }
  if (columns <= 0) {
    return _DocxTable(rows: rows, columns: 1, layout: true);
  }

  final gridArea = rows.length * columns;
  final mergeRatio = (gridArea - actualCells) / gridArea;
  final borderless = _docxTableIsBorderless(table);
  final hasLongCells = rows.any(
    (row) => row.any(
      (cell) =>
          cell.paragraphs.length > 2 ||
          cell.paragraphs.any((paragraph) => paragraph.plain.length > 100),
    ),
  );
  final layout =
      rows.length < 2 ||
      columns < 2 ||
      mergeRatio >= 0.4 ||
      (mergeRatio >= 0.2 && (borderless || hasLongCells)) ||
      (borderless && hasLongCells);
  return _DocxTable(rows: rows, columns: columns, layout: layout);
}

List<_DocxParagraph> _docxCellParagraphs(
  XmlElement cell,
  _DocxContext context,
) {
  final result = <_DocxParagraph>[];
  for (final block in _docxBlockElements(cell)) {
    if (block.name.local != 'p') continue;
    final paragraph = _readDocxParagraph(block, context);
    if (paragraph.plain.isNotEmpty) result.add(paragraph);
  }
  return result;
}

bool _docxTableIsBorderless(XmlElement table) {
  final properties = _docxFirstChild(table, 'tblPr');
  if (properties == null) return false;
  final borders = _docxFirstChild(properties, 'tblBorders');
  if (borders == null) return false;
  const edges = ['top', 'left', 'bottom', 'right', 'insideH', 'insideV'];
  for (final edge in edges) {
    final border = _docxFirstChild(borders, edge);
    if (border == null) return false;
    final value = (_xmlAttribute(border, 'val') ?? '').toLowerCase();
    if (value != 'none' && value != 'nil') return false;
  }
  return true;
}

String _docxCellInline(List<_DocxParagraph> paragraphs) {
  final parts = <String>[];
  for (final paragraph in paragraphs) {
    if (paragraph.plain.isEmpty) continue;
    if (paragraph.listPrefix != null) {
      final marker = paragraph.listPrefix!.trim();
      parts.add('$marker ${paragraph.inline}');
    } else {
      parts.add(paragraph.inline);
    }
  }
  return parts.join(' / ');
}

String _docxDataTableMarkdown(_DocxTable table) {
  final rows = <List<String>>[];
  for (final row in table.rows) {
    final cells = List<String>.filled(table.columns, '');
    var column = 0;
    for (final cell in row) {
      final content = cell.vMergeContinue
          ? ''
          : _docxCellInline(cell.paragraphs);
      if (column < table.columns) cells[column] = content;
      column += cell.span;
    }
    if (cells.any((cell) => cell.isNotEmpty)) rows.add(cells);
  }
  if (rows.length < 2) return '';
  final header = rows.first;
  final body = rows.skip(1).toList();
  if (body.isEmpty) return '';
  final lines = <String>[
    '| ${header.map(_escapeDocxTableText).join(' | ')} |',
    '| ${List.filled(table.columns, '---').join(' | ')} |',
    ...body.map((row) => '| ${row.map(_escapeDocxTableText).join(' | ')} |'),
  ];
  return lines.join('\n');
}

String _escapeDocxTableText(String text) => text
    .replaceAll('\\', '\\\\')
    .replaceAll('|', '\\|')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

List<String> _docxLayoutTableBlocks(_DocxTable table) {
  final blocks = <String>[];
  for (final row in table.rows) {
    _DocxTableCell? headingCell;
    _DocxParagraph? headingParagraph;
    for (final cell in row) {
      if (cell.vMergeContinue) continue;
      final content = cell.paragraphs
          .where((paragraph) => paragraph.plain.isNotEmpty)
          .toList();
      if (content.isEmpty) continue;
      if (content.length > 1) {
        final last = content.last;
        if (last.headingLevel == null &&
            last.listPrefix == null &&
            last.allBold &&
            _docxHeadingLike(last.plain)) {
          headingCell = cell;
          headingParagraph = last;
        }
      }
      break;
    }
    for (final cell in row) {
      if (cell.vMergeContinue) continue;
      for (final paragraph in cell.paragraphs) {
        if (identical(cell, headingCell) &&
            identical(paragraph, headingParagraph)) {
          continue;
        }
        final markdown = _docxParagraphMarkdown(
          paragraph,
          promoteBoldHeading: false,
        );
        if (markdown.isNotEmpty) blocks.add(markdown);
      }
    }
    if (headingParagraph != null) {
      blocks.add('## ${headingParagraph.plain}');
    }
  }
  return blocks;
}

String _joinDocxBlocks(List<String> blocks) {
  final result = <String>[];
  for (final block in blocks) {
    final value = block.trimRight();
    if (value.trim().isEmpty) continue;
    if (result.isNotEmpty &&
        _docxListBlock(result.last) &&
        _docxListBlock(value)) {
      result[result.length - 1] = '${result.last}\n$value';
    } else {
      result.add(value);
    }
  }
  return result.join('\n\n').trim();
}

bool _docxListBlock(String block) =>
    RegExp(r'^\s*(?:[-*+]|\d+[.)])\s+\S').hasMatch(block);

String _collapseWhitespace(String value) =>
    value.replaceAll(RegExp(r'\s+'), ' ').trim();

XmlElement? _docxFirstChild(XmlElement parent, String localName) {
  for (final child in parent.children.whereType<XmlElement>()) {
    if (child.name.local == localName) return child;
  }
  return null;
}

String? _xmlAttribute(XmlElement element, String localName) {
  for (final attribute in element.attributes) {
    if (attribute.name.local == localName) return attribute.value;
  }
  return null;
}
