// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:charset/charset.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:open_note/agent/rag/indexer.dart';
import 'package:open_note/core/event_bus.dart';
import 'package:open_note/data/database/app_database.dart';
import 'package:open_note/data/database/attachment_dao.dart';
import 'package:open_note/data/database/chunk_dao.dart';
import 'package:open_note/data/database/note_dao.dart';
import 'package:open_note/domain/app_settings.dart';
import 'package:open_note/domain/note.dart';
import 'package:open_note/services/attachment_store.dart';
import 'package:open_note/services/document_import_service.dart';
import 'package:open_note/services/embedding_client.dart';
import 'package:open_note/services/note_service.dart';
import 'package:open_note/services/python_gateway.dart';

void main() {
  group('text decoding', () {
    test('UTF-8, BOM and GBK all decode to the same Chinese text', () {
      const source = '会议纪要\n第一条：确认发布时间';
      expect(decodeDocumentText(utf8.encode(source)), source);
      expect(
        decodeDocumentText([0xEF, 0xBB, 0xBF, ...utf8.encode(source)]),
        source,
      );
      expect(decodeDocumentText(gbk.encode(source)), source);
    });

    test('UTF-16 from Windows Notepad decodes with and without a BOM', () {
      const source = '周会记录 abc';
      final le = <int>[0xFF, 0xFE];
      final be = <int>[0xFE, 0xFF];
      for (final unit in source.codeUnits) {
        le.addAll([unit & 0xFF, (unit >> 8) & 0xFF]);
        be.addAll([(unit >> 8) & 0xFF, unit & 0xFF]);
      }
      expect(decodeDocumentText(le), source);
      expect(decodeDocumentText(be), source);
      expect(decodeDocumentText(le.sublist(2)), source);
      expect(decodeDocumentText(be.sublist(2)), source);
    });
  });

  test('DOCX headings, runs and list items become readable Markdown', () {
    const xml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>
  <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>周会纪要</w:t></w:r></w:p>
  <w:p><w:r><w:t>第一段</w:t></w:r><w:r><w:t>内容</w:t></w:r></w:p>
  <w:p><w:pPr><w:numPr><w:ilvl w:val="0"/></w:numPr></w:pPr><w:r><w:t>待办事项</w:t></w:r></w:p>
</w:body></w:document>''';
    final bytes = utf8.encode(xml);
    final archive = Archive()
      ..addFile(ArchiveFile('word/document.xml', bytes.length, bytes));
    final docx = ZipEncoder().encode(archive);
    expect(extractDocxText(docx), '# 周会纪要\n\n第一段内容\n\n- 待办事项');
  });

  test('DOCX inline bold and italic runs keep their emphasis', () {
    const xml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>
  <w:p><w:r><w:rPr><w:b/></w:rPr><w:t>粗体</w:t></w:r><w:r><w:t>与</w:t></w:r><w:r><w:rPr><w:i/></w:rPr><w:t>斜体</w:t></w:r></w:p>
</w:body></w:document>''';
    expect(extractDocxText(_docxArchive(xml)), '**粗体**与*斜体*');
  });

  test('DOCX data tables become Markdown tables', () {
    const xml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>
  <w:p><w:r><w:t>清单</w:t></w:r></w:p>
  <w:tbl>
    <w:tblGrid><w:gridCol/><w:gridCol/></w:tblGrid>
    <w:tr>
      <w:tc><w:p><w:r><w:t>名称</w:t></w:r></w:p></w:tc>
      <w:tc><w:p><w:r><w:t>数量</w:t></w:r></w:p></w:tc>
    </w:tr>
    <w:tr>
      <w:tc><w:p><w:r><w:t>苹果</w:t></w:r></w:p></w:tc>
      <w:tc><w:p><w:r><w:t>2</w:t></w:r></w:p></w:tc>
    </w:tr>
  </w:tbl>
</w:body></w:document>''';
    expect(
      extractDocxText(_docxArchive(xml)),
      '清单\n\n| 名称 | 数量 |\n| --- | --- |\n| 苹果 | 2 |',
    );
  });

  test('DOCX layout tables move section labels after the row content', () {
    const xml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>
  <w:tbl>
    <w:tblPr><w:tblBorders><w:top w:val="none"/><w:left w:val="none"/><w:bottom w:val="none"/><w:right w:val="none"/><w:insideH w:val="none"/><w:insideV w:val="none"/></w:tblBorders></w:tblPr>
    <w:tblGrid><w:gridCol/><w:gridCol/></w:tblGrid>
    <w:tr>
      <w:tc><w:tcPr><w:gridSpan w:val="2"/></w:tcPr>
        <w:p><w:r><w:t>姓名 张三</w:t></w:r></w:p>
        <w:p><w:r><w:rPr><w:b/></w:rPr><w:t>求职意向</w:t></w:r></w:p>
      </w:tc>
    </w:tr>
    <w:tr>
      <w:tc><w:p><w:r><w:t>职位 后端</w:t></w:r></w:p></w:tc>
      <w:tc><w:p><w:r><w:t>期望薪资 20k</w:t></w:r></w:p></w:tc>
    </w:tr>
  </w:tbl>
</w:body></w:document>''';
    expect(
      extractDocxText(_docxArchive(xml)),
      '姓名 张三\n\n## 求职意向\n\n职位 后端\n\n期望薪资 20k',
    );
  });

  test('DOCX styles and numbered lists are resolved', () {
    const xml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>
  <w:p><w:pPr><w:pStyle w:val="CustomHeading"/></w:pPr><w:r><w:t>自定义标题</w:t></w:r></w:p>
  <w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr><w:r><w:t>第一项</w:t></w:r></w:p>
  <w:p><w:pPr><w:numPr><w:ilvl w:val="1"/><w:numId w:val="1"/></w:numPr></w:pPr><w:r><w:t>子项</w:t></w:r></w:p>
</w:body></w:document>''';
    const styles = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:style w:type="paragraph" w:styleId="CustomHeading"><w:name w:val="heading 2"/></w:style>
</w:styles>''';
    const numbering = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:abstractNum w:abstractNumId="0"><w:lvl w:ilvl="0"><w:numFmt w:val="decimal"/></w:lvl><w:lvl w:ilvl="1"><w:numFmt w:val="decimal"/></w:lvl></w:abstractNum>
  <w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>
</w:numbering>''';
    expect(
      extractDocxText(
        _docxArchive(xml, stylesXml: styles, numberingXml: numbering),
      ),
      '## 自定义标题\n\n1. 第一项\n    1. 子项',
    );
  });

  test('note format follows generated Markdown structure', () {
    expect(looksLikeMarkdown('# 标题\n\n正文'), isTrue);
    expect(looksLikeMarkdown('| A | B |\n| --- | --- |'), isTrue);
    expect(looksLikeMarkdown('**加粗**'), isTrue);
    expect(looksLikeMarkdown('第一段\n\n第二段'), isFalse);
    expect(formatForImportedContent('pdf', '第一段\n\n第二段'), NoteFormat.plainText);
    expect(formatForImportedContent('pdf', '# 标题\n\n正文'), NoteFormat.markdown);
    expect(formatForImportedContent('docx', '普通段落'), NoteFormat.plainText);
    expect(formatForImportedContent('md', '普通段落'), NoteFormat.markdown);
    expect(formatForImportedContent('txt', '# 标题'), NoteFormat.plainText);
  });

  test('HTML keeps block boundaries and drops script/style text', () {
    const html = '''
<html><head><style>body{color:red}</style></head>
<body><h1>标题</h1><p>第一段</p><script>alert(1)</script><p>第二段</p></body></html>''';
    final text = extractHtmlText(html);
    expect(text, contains('标题'));
    expect(text, contains('第一段'));
    expect(text, contains('第二段'));
    expect(text, isNot(contains('alert')));
    expect(text, isNot(contains('color')));
  });

  group('note import', () {
    late Directory directory;
    late AppDatabase database;
    late NoteDao notes;
    late AttachmentDao attachments;
    late DocumentImportService service;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('opennote_import_');
      database = await AppDatabase.open(overridePath: directory.path);
      notes = NoteDao(database);
      attachments = AttachmentDao(database);
      final events = EventBus();
      final chunks = ChunkDao(database);
      final store = AttachmentStore(db: database, dao: attachments);
      final python = PythonGateway();
      final embedding = EmbeddingClient(
        gateway: python,
        settings: () => const AppSettings(),
        provider: () => null,
      );
      final indexer = NoteIndexer(
        chunks: chunks,
        notes: notes,
        embeddings: embedding,
        events: events,
      );
      final noteService = NoteService(
        notes: notes,
        attachments: attachments,
        attachmentStore: store,
        indexer: indexer,
        events: events,
      );
      service = DocumentImportService(
        notes: noteService,
        attachments: store,
        python: python,
        settings: () => const AppSettings(),
        rootDirectory: database.rootDirectory,
      );
    });

    tearDown(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await database.close();
      await directory.delete(recursive: true);
    });

    test(
      'a text file becomes a searchable note with its source attached',
      () async {
        final source = File(p.join(directory.path, '周会记录.txt'));
        await source.writeAsString('决定下周上线检索功能。\n负责人：小王');

        final result = await service.importFile(source.path);

        expect(result.ok, isTrue, reason: result.error);
        expect(result.title, '周会记录');
        final note = await notes.get(result.noteId!);
        expect(note, isNotNull);
        expect(note!.title, '周会记录');
        expect(note.content, contains('决定下周上线检索功能'));
        expect(note.format, NoteFormat.plainText);
        expect(note.sourceType, NoteSourceType.import);
        expect(note.sourceTitle, '周会记录.txt');
        final saved = await attachments.forNote(note.id);
        expect(saved, hasLength(1));
        expect(saved.single.fileName, '周会记录.txt');
        expect(await File(saved.single.path).exists(), isTrue);
      },
    );

    test('a failure is reported without creating a note', () async {
      final source = File(p.join(directory.path, '空的.docx'));
      await source.writeAsBytes(const []);

      final result = await service.importFile(source.path);

      expect(result.ok, isFalse);
      expect(result.error, contains('空'));
      expect(await notes.list(), isEmpty);
    });
  });
}

List<int> _docxArchive(
  String documentXml, {
  String? stylesXml,
  String? numberingXml,
}) {
  final archive = Archive();
  final documentBytes = utf8.encode(documentXml);
  archive.addFile(
    ArchiveFile('word/document.xml', documentBytes.length, documentBytes),
  );
  if (stylesXml != null) {
    final bytes = utf8.encode(stylesXml);
    archive.addFile(ArchiveFile('word/styles.xml', bytes.length, bytes));
  }
  if (numberingXml != null) {
    final bytes = utf8.encode(numberingXml);
    archive.addFile(ArchiveFile('word/numbering.xml', bytes.length, bytes));
  }
  return ZipEncoder().encode(archive);
}
