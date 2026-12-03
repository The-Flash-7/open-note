// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

const _pdfInk = PdfColor.fromInt(0xFF263244);
const _pdfHeading = PdfColor.fromInt(0xFF111827);
const _pdfMuted = PdfColor.fromInt(0xFF7A8796);
const _pdfBorder = PdfColor.fromInt(0xFFDCE3EA);
const _pdfCodeBackground = PdfColor.fromInt(0xFFF7F9FB);
const _pdfCodeInk = PdfColor.fromInt(0xFF334155);
const _pdfBrand = PdfColor.fromInt(0xFF10B981);
const _pdfLink = PdfColor.fromInt(0xFF0F766E);

/// Cross-platform PDF renderer used on Windows, Linux, iOS and Android.
///
/// macOS keeps the WebKit bridge because it matches the in-app preview exactly.
/// Everywhere else this renderer turns the same, already sanitised HTML into a
/// paginated A4 document without a Python/LaTeX/Chromium dependency.
class PdfHtmlExporter {
  PdfHtmlExporter._();

  static Future<_PdfFonts>? _fonts;

  static Future<Uint8List> render(String html) async {
    final document = html_parser.parse(html);
    final body = document.body;
    if (body == null) {
      throw const FormatException('PDF HTML 缺少 body');
    }
    final fonts = await (_fonts ??= _loadFonts());
    final title =
        document.querySelector('.note-title')?.text.trim() ?? 'OpenNote';
    final theme = pw.ThemeData.withFont(
      base: fonts.regular,
      bold: fonts.bold,
      italic: fonts.regular,
      boldItalic: fonts.bold,
      fontFallback: [fonts.emoji],
    );

    final pdf = pw.Document(
      title: title.isEmpty ? 'OpenNote' : title,
      author: 'OpenNote',
      creator: 'OpenNote',
      producer: 'OpenNote',
      theme: theme,
    );

    final builder = _HtmlPdfBuilder(
      fonts: fonts,
      bodyStyle: const pw.TextStyle(
        font: null,
        fontSize: 11.5,
        lineSpacing: 6,
        color: _pdfInk,
      ),
      smallStyle: const pw.TextStyle(
        fontSize: 8.5,
        lineSpacing: 2,
        color: _pdfMuted,
      ),
      codeStyle: pw.TextStyle(
        font: fonts.mono,
        fontFallback: [fonts.regular],
        fontSize: 9.6,
        lineSpacing: 2,
        color: _pdfCodeInk,
      ),
    );

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(54, 46, 54, 48),
        maxPages: 300,
        theme: theme,
        footer: (context) => pw.Container(
          padding: const pw.EdgeInsets.only(top: 7),
          decoration: const pw.BoxDecoration(
            border: pw.Border(
              top: pw.BorderSide(color: _pdfBorder, width: 0.5),
            ),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text('OpenNote', style: builder.smallStyle),
              pw.Text(
                '${context.pageNumber} / ${context.pagesCount}',
                style: builder.smallStyle,
              ),
            ],
          ),
        ),
        build: (context) => builder.build(body),
      ),
    );
    return pdf.save();
  }

  static Future<_PdfFonts> _loadFonts() async {
    Future<pw.Font> load(String path) async {
      final data = await rootBundle.load(path);
      return pw.Font.ttf(data);
    }

    return _PdfFonts(
      regular: await load('assets/fonts/NotoSansSC-Regular.ttf'),
      bold: await load('assets/fonts/NotoSansSC-Bold.ttf'),
      mono: await load('assets/fonts/JetBrainsMono-Regular.ttf'),
      emoji: await load('assets/fonts/NotoEmoji-Regular.ttf'),
    );
  }
}

class _PdfFonts {
  const _PdfFonts({
    required this.regular,
    required this.bold,
    required this.mono,
    required this.emoji,
  });

  final pw.Font regular;
  final pw.Font bold;
  final pw.Font mono;
  final pw.Font emoji;
}

class _HtmlPdfBuilder {
  _HtmlPdfBuilder({
    required this.fonts,
    required this.bodyStyle,
    required this.smallStyle,
    required this.codeStyle,
  });

  final _PdfFonts fonts;
  final pw.TextStyle bodyStyle;
  final pw.TextStyle smallStyle;
  final pw.TextStyle codeStyle;

  List<pw.Widget> build(dom.Element root) {
    final result = <pw.Widget>[];
    for (final node in root.nodes) {
      if (node is dom.Text) {
        final text = node.text;
        if (text.trim().isNotEmpty) {
          result.add(_richText(text, bodyStyle));
        }
        continue;
      }
      if (node is dom.Element) {
        result.addAll(_block(node));
      }
    }
    return result;
  }

  List<pw.Widget> _block(dom.Element element) {
    switch (element.localName) {
      case 'div':
        final classes = element.className.split(' ');
        if (classes.contains('note-title')) {
          return [
            pw.Text(
              element.text.trim(),
              style: pw.TextStyle(
                fontSize: 23,
                lineSpacing: 3,
                fontWeight: pw.FontWeight.bold,
                color: _pdfHeading,
              ),
            ),
            pw.SizedBox(height: 3),
          ];
        }
        if (classes.contains('note-meta')) {
          return [
            pw.Container(
              margin: const pw.EdgeInsets.only(bottom: 16),
              padding: const pw.EdgeInsets.only(bottom: 9),
              decoration: const pw.BoxDecoration(
                border: pw.Border(
                  bottom: pw.BorderSide(
                    color: PdfColor.fromInt(0xFFDCE3EA),
                    width: 0.6,
                  ),
                ),
              ),
              child: pw.Text(
                element.text.trim(),
                style: const pw.TextStyle(
                  fontSize: 9.5,
                  lineSpacing: 2,
                  color: PdfColor.fromInt(0xFF7A8796),
                ),
              ),
            ),
          ];
        }
        return build(element);
      case 'h1':
        return [_heading(element, 19, 20, 7)];
      case 'h2':
        return [_heading(element, 16, 17, 6)];
      case 'h3':
        return [_heading(element, 13.5, 14, 5)];
      case 'h4':
      case 'h5':
      case 'h6':
        return [_heading(element, 12, 12, 4)];
      case 'p':
        return _paragraph(element);
      case 'ul':
        return _list(element, ordered: false);
      case 'ol':
        return _list(element, ordered: true);
      case 'blockquote':
        return [
          pw.Container(
            margin: const pw.EdgeInsets.symmetric(vertical: 8),
            padding: const pw.EdgeInsets.fromLTRB(11, 8, 11, 8),
            decoration: const pw.BoxDecoration(
              color: PdfColor.fromInt(0xFFF3F7F5),
              border: pw.Border(
                left: pw.BorderSide(
                  color: PdfColor.fromInt(0xFF10B981),
                  width: 2.4,
                ),
              ),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: build(element),
            ),
          ),
        ];
      case 'pre':
        return [_codeBlock(element)];
      case 'table':
        final table = _table(element);
        return table == null ? const [] : [table];
      case 'hr':
        return [
          pw.Container(
            margin: const pw.EdgeInsets.symmetric(vertical: 13),
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                top: pw.BorderSide(color: _pdfBorder, width: 0.6),
              ),
            ),
          ),
        ];
      case 'img':
        final image = _image(element);
        return image == null ? const [] : [image];
      case 'br':
        return [pw.SizedBox(height: 4)];
      default:
        if (element.children.isEmpty) {
          final text = element.text.trim();
          return text.isEmpty ? const [] : [_richText(text, bodyStyle)];
        }
        return build(element);
    }
  }

  pw.Widget _heading(
    dom.Element element,
    double size,
    double top,
    double bottom,
  ) {
    return pw.Padding(
      padding: pw.EdgeInsets.only(top: top, bottom: bottom),
      child: pw.RichText(
        text: pw.TextSpan(
          style: pw.TextStyle(
            fontSize: size,
            lineSpacing: 2,
            fontWeight: pw.FontWeight.bold,
            color: _pdfHeading,
          ),
          children: _inlineChildren(element, _headingStyle(size)),
        ),
      ),
    );
  }

  pw.TextStyle _headingStyle(double size) => pw.TextStyle(
    fontSize: size,
    lineSpacing: 2,
    fontWeight: pw.FontWeight.bold,
    color: _pdfHeading,
  );

  List<pw.Widget> _paragraph(dom.Element element) {
    final result = <pw.Widget>[];
    final pending = <pw.InlineSpan>[];

    void flush() {
      if (pending.isEmpty) return;
      result.add(
        pw.RichText(
          text: pw.TextSpan(style: bodyStyle, children: List.of(pending)),
        ),
      );
      pending.clear();
    }

    for (final node in element.nodes) {
      if (node is dom.Element && node.localName == 'img') {
        flush();
        final image = _image(node);
        if (image != null) result.add(image);
        continue;
      }
      final span = _inline(node, bodyStyle);
      if (span != null) pending.add(span);
    }
    flush();
    if (result.isEmpty) {
      final text = element.text.trim();
      if (text.isNotEmpty) return [_richText(text, bodyStyle)];
    }
    return result;
  }

  List<pw.Widget> _list(dom.Element element, {required bool ordered}) {
    final result = <pw.Widget>[];
    var index = 1;
    for (final child in element.children) {
      if (child.localName != 'li') continue;
      final content = build(child);
      final marker = ordered ? '${index++}.' : '•';
      result.add(
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 3),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.SizedBox(
                width: 18,
                child: ordered
                    ? pw.Text(
                        marker,
                        style: pw.TextStyle(
                          fontSize: bodyStyle.fontSize,
                          lineSpacing: 6,
                          color: _pdfMuted,
                        ),
                      )
                    : pw.Container(
                        width: 5,
                        height: 5,
                        margin: const pw.EdgeInsets.only(top: 6),
                        decoration: pw.BoxDecoration(
                          color: _pdfBrand,
                          borderRadius: pw.BorderRadius.circular(2.5),
                        ),
                      ),
              ),
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: content.isEmpty
                      ? [_richText(child.text.trim(), bodyStyle)]
                      : content,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return result;
  }

  pw.Widget _codeBlock(dom.Element element) {
    final text = element.text.trimRight();
    return pw.Container(
      margin: const pw.EdgeInsets.symmetric(vertical: 8),
      padding: const pw.EdgeInsets.all(10),
      decoration: pw.BoxDecoration(
        color: _pdfCodeBackground,
        border: pw.Border.all(color: _pdfBorder, width: 0.5),
        borderRadius: pw.BorderRadius.circular(4),
      ),
      child: pw.Text(text, style: codeStyle, softWrap: true),
    );
  }

  pw.Widget? _table(dom.Element element) {
    final rows = element.querySelectorAll('tr');
    if (rows.isEmpty) return null;
    final firstCells = rows.first.children
        .where((cell) => cell.localName == 'td' || cell.localName == 'th')
        .toList();
    final columnCount = rows
        .map(
          (row) => row.children
              .where((cell) => cell.localName == 'td' || cell.localName == 'th')
              .length,
        )
        .fold<int>(
          firstCells.length,
          (max, count) => count > max ? count : max,
        );
    if (columnCount == 0) return null;

    final hasHeader =
        rows.first.querySelector('th') != null ||
        (rows.first.parent?.localName == 'thead');

    pw.Widget cell(dom.Element element, {required bool header}) {
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 5),
        child: pw.RichText(
          text: pw.TextSpan(
            style: pw.TextStyle(
              fontSize: 9.5,
              lineSpacing: 2,
              fontWeight: header ? pw.FontWeight.bold : pw.FontWeight.normal,
              color: header ? _pdfHeading : _pdfInk,
            ),
            children: _inlineChildren(
              element,
              pw.TextStyle(
                fontSize: 9.5,
                lineSpacing: 2,
                fontWeight: header ? pw.FontWeight.bold : pw.FontWeight.normal,
                color: header ? _pdfHeading : _pdfInk,
              ),
            ),
          ),
        ),
      );
    }

    final tableRows = <pw.TableRow>[];
    for (var rowIndex = 0; rowIndex < rows.length; rowIndex++) {
      final row = rows[rowIndex];
      final cells = row.children
          .where((cell) => cell.localName == 'td' || cell.localName == 'th')
          .toList();
      final header = hasHeader && rowIndex == 0;
      tableRows.add(
        pw.TableRow(
          repeat: header,
          decoration: header
              ? const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF3F6F8))
              : null,
          children: [
            for (var i = 0; i < columnCount; i++)
              i < cells.length ? cell(cells[i], header: header) : pw.SizedBox(),
          ],
        ),
      );
    }

    return pw.Table(
      border: pw.TableBorder.all(color: _pdfBorder, width: 0.5),
      columnWidths: {
        for (var i = 0; i < columnCount; i++) i: const pw.FlexColumnWidth(),
      },
      children: tableRows,
    );
  }

  pw.Widget? _image(dom.Element element) {
    final source = element.attributes['src'] ?? '';
    if (!source.startsWith('data:image/')) return null;
    final comma = source.indexOf(',');
    if (comma < 0 || comma == source.length - 1) return null;
    try {
      final bytes = base64Decode(source.substring(comma + 1));
      if (bytes.isEmpty) return null;
      final mime = source
          .substring(5, source.indexOf(';'))
          .toLowerCase()
          .trim();
      if (mime.contains('svg')) return null;
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return null;
      // WebP/GIF/BMP are not guaranteed to be understood by the PDF image
      // writer; normalise them to PNG while keeping PNG/JPEG untouched.
      final safeBytes = mime == 'image/png' || mime == 'image/jpeg'
          ? bytes
          : Uint8List.fromList(img.encodePng(decoded));
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 6),
        child: pw.ConstrainedBox(
          constraints: const pw.BoxConstraints(maxWidth: 480),
          child: pw.Image(pw.MemoryImage(safeBytes), fit: pw.BoxFit.contain),
        ),
      );
    } catch (_) {
      return null;
    }
  }

  pw.Widget _richText(String text, pw.TextStyle style) {
    return pw.RichText(
      text: pw.TextSpan(text: text, style: style),
    );
  }

  List<pw.InlineSpan> _inlineChildren(dom.Element element, pw.TextStyle style) {
    final result = <pw.InlineSpan>[];
    for (final node in element.nodes) {
      final span = _inline(node, style);
      if (span != null) result.add(span);
    }
    return result;
  }

  pw.InlineSpan? _inline(dom.Node node, pw.TextStyle style) {
    if (node is dom.Text) {
      if (node.text.isEmpty) return null;
      return pw.TextSpan(text: node.text, style: style);
    }
    if (node is! dom.Element) return null;
    switch (node.localName) {
      case 'br':
        return pw.TextSpan(text: '\n', style: style);
      case 'strong':
      case 'b':
        return pw.TextSpan(
          style: style.copyWith(fontWeight: pw.FontWeight.bold),
          children: _inlineChildren(
            node,
            style.copyWith(fontWeight: pw.FontWeight.bold),
          ),
        );
      case 'em':
      case 'i':
        return pw.TextSpan(
          style: style.copyWith(fontStyle: pw.FontStyle.italic),
          children: _inlineChildren(
            node,
            style.copyWith(fontStyle: pw.FontStyle.italic),
          ),
        );
      case 'code':
        return pw.TextSpan(
          text: node.text,
          style: style.copyWith(
            font: fonts.mono,
            fontFallback: [fonts.regular],
            fontSize: 9.6,
            color: _pdfCodeInk,
          ),
        );
      case 'a':
        return pw.TextSpan(
          style: style.copyWith(
            color: _pdfLink,
            decoration: pw.TextDecoration.underline,
          ),
          children: _inlineChildren(
            node,
            style.copyWith(
              color: _pdfLink,
              decoration: pw.TextDecoration.underline,
            ),
          ),
        );
      case 'img':
        return pw.TextSpan(text: '[图片]', style: style);
      default:
        return pw.TextSpan(
          style: style,
          children: _inlineChildren(node, style),
        );
    }
  }
}
