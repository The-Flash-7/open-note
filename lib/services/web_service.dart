// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:convert';
import 'dart:io';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import '../core/text_tools.dart';

class WebArticle {
  const WebArticle({
    required this.url,
    required this.title,
    required this.markdown,
    this.author,
    this.siteName,
    this.excerpt,
    this.images = const [],
    this.wordCount = 0,
  });

  final String url;
  final String title;
  final String markdown;
  final String? author;
  final String? siteName;
  final String? excerpt;
  final List<String> images;
  final int wordCount;

  String get text => TextTools.normalizeWhitespace(
    markdown
        .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), ' ')
        .replaceAll(RegExp(r'\[([^\]]*)\]\([^)]*\)'), r'$1')
        .replaceAll(RegExp(r'[#>*_~`\-]'), ' '),
  );
}

class WebService {
  WebService({
    this.userAgent =
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
        'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36',
  });

  final String userAgent;

  Future<WebArticle> extractArticle(String url) async {
    final response = await _get(url);
    final document = html_parser.parse(response);
    final base = Uri.tryParse(url);

    String? meta(String key) {
      final element = document.querySelector(
        'meta[property="$key"], meta[name="$key"]',
      );
      return element?.attributes['content']?.trim();
    }

    final title =
        (meta('og:title') ??
                document.querySelector('title')?.text.trim() ??
                document.querySelector('h1')?.text.trim() ??
                '未命名网页')
            .replaceAll(RegExp(r'\s+'), ' ');

    _cleanDocument(document);
    final root = _pickRoot(document);
    if (root == null) {
      throw const FormatException('无法从该网页提取正文');
    }

    final markdown = _toMarkdown(root, base, images: <String>[]).trim();
    final images = _collectImages(root, base);
    final author = meta('author') ?? meta('article:author');
    final siteName = meta('og:site_name');
    final excerpt = meta('og:description') ?? meta('description');

    final finalMarkdown = markdown.isEmpty
        ? (document.body?.text.trim() ?? '')
        : markdown;
    return WebArticle(
      url: url,
      title: title.isEmpty ? '未命名网页' : title,
      markdown: finalMarkdown,
      author: author,
      siteName: siteName,
      excerpt: excerpt,
      images: images,
      wordCount:
          TextTools.cjkCount(finalMarkdown) +
          finalMarkdown.split(RegExp(r'\s+')).length,
    );
  }

  Future<String> fetchText(String url) => _get(url);

  Future<String> _get(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !isSafeUrl(uri)) {
      throw const FormatException('网址不合法或指向本地网络');
    }
    final response = await http
        .get(
          uri,
          headers: {
            'User-Agent': userAgent,
            'Accept':
                'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
            'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
          },
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode >= 400) {
      throw HttpException('网页返回 HTTP ${response.statusCode}');
    }
    final contentType = response.headers['content-type'] ?? '';
    if (!contentType.contains('text') &&
        !contentType.contains('html') &&
        !contentType.contains('xml') &&
        contentType.isNotEmpty) {
      throw FormatException('该链接不是网页（$contentType）');
    }
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }

  bool isSafeUrl(Uri uri) {
    if (uri.scheme != 'http' && uri.scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    if (host.isEmpty || host == 'localhost' || host.endsWith('.local')) {
      return false;
    }
    final address = InternetAddress.tryParse(host);
    if (address != null) {
      if (address.isLoopback || address.isLinkLocal) return false;
      final raw = address.rawAddress;
      if (raw.length == 4) {
        if (raw[0] == 10) return false;
        if (raw[0] == 172 && raw[1] >= 16 && raw[1] <= 31) return false;
        if (raw[0] == 192 && raw[1] == 168) return false;
        if (raw[0] == 169 && raw[1] == 254) return false;
      }
    }
    return true;
  }

  void _cleanDocument(Document document) {
    for (final selector in [
      'script',
      'style',
      'noscript',
      'iframe',
      'svg',
      'nav',
      'footer',
      'aside',
      'form',
      'button',
      'input',
      'select',
      '.advertisement',
      '.ads',
      '.comment',
      '.sidebar',
      '.header',
      '.footer',
      '.nav',
      '.menu',
      '.share',
    ]) {
      for (final element in document.querySelectorAll(selector)) {
        element.remove();
      }
    }
  }

  Element? _pickRoot(Document document) {
    final candidates = <Element>[
      ...document.querySelectorAll('article'),
      ...document.querySelectorAll('main'),
      ...document.querySelectorAll('[role="main"]'),
      ...document.querySelectorAll(
        '.article-content, .post-content, .entry-content, .content, #content',
      ),
    ];
    if (candidates.isEmpty) {
      return document.body;
    }
    candidates.sort((a, b) => _score(b).compareTo(_score(a)));
    return candidates.first;
  }

  int _score(Element element) {
    final paragraphs = element.querySelectorAll('p').length;
    final textLength = element.text.trim().length;
    final images = element.querySelectorAll('img').length;
    return paragraphs * 40 + textLength + images * 10;
  }

  String _toMarkdown(
    Element element,
    Uri? base, {
    required List<String> images,
  }) {
    final buffer = StringBuffer();
    void writeBlock(String text, {int blankLines = 1}) {
      final trimmed = text.trim();
      if (trimmed.isEmpty) return;
      if (buffer.isNotEmpty) buffer.write('\n' * blankLines);
      buffer.write(trimmed);
    }

    void walk(Node node, {int listDepth = 0}) {
      if (node is Text) {
        final text = node.text.replaceAll(RegExp(r'[ \t]+'), ' ');
        if (text.trim().isNotEmpty) buffer.write(text);
        return;
      }
      if (node is! Element) return;
      final tag = node.localName ?? '';
      switch (tag) {
        case 'h1':
        case 'h2':
        case 'h3':
        case 'h4':
        case 'h5':
        case 'h6':
          final level = int.parse(tag.substring(1));
          writeBlock('${'#' * level} ${node.text.trim()}');
          break;
        case 'p':
          final content = _inline(node, base, images);
          writeBlock(content);
          break;
        case 'br':
          buffer.write('  \n');
          break;
        case 'hr':
          writeBlock('---');
          break;
        case 'blockquote':
          final content = _inline(node, base, images);
          writeBlock(content.split('\n').map((line) => '> $line').join('\n'));
          break;
        case 'pre':
          final code = node.text;
          final codeElement = node.querySelector('code');
          final language = _languageFromClass(codeElement?.attributes['class']);
          writeBlock('```$language\n${code.trimRight()}\n```');
          break;
        case 'ul':
        case 'ol':
          for (var i = 0; i < node.children.length; i++) {
            final child = node.children[i];
            if (child.localName != 'li') continue;
            final marker = tag == 'ol' ? '${i + 1}.' : '-';
            final content = _inline(child, base, images);
            final indent = '  ' * listDepth;
            writeBlock('$indent$marker $content');
          }
          break;
        case 'table':
          final tableMarkdown = _table(node);
          if (tableMarkdown.isNotEmpty) writeBlock(tableMarkdown);
          break;
        case 'img':
          final src = _absolute(node.attributes['src'], base);
          if (src != null) {
            final alt = node.attributes['alt'] ?? '';
            images.add(src);
            writeBlock('![$alt]($src)');
          }
          break;
        default:
          for (final child in node.nodes) {
            walk(child, listDepth: listDepth);
          }
      }
    }

    for (final child in element.nodes) {
      walk(child);
    }
    return buffer.toString().replaceAll(RegExp(r'\n{3,}'), '\n\n');
  }

  String _inline(Element element, Uri? base, List<String> images) {
    final buffer = StringBuffer();
    void walk(Node node) {
      if (node is Text) {
        buffer.write(node.text.replaceAll(RegExp(r'\s+'), ' '));
        return;
      }
      if (node is! Element) return;
      switch (node.localName) {
        case 'strong':
        case 'b':
          buffer.write('**${node.text.trim()}**');
          break;
        case 'em':
        case 'i':
          buffer.write('*${node.text.trim()}*');
          break;
        case 'code':
          buffer.write('`${node.text.trim()}`');
          break;
        case 'a':
          final href = _absolute(node.attributes['href'], base);
          final text = node.text.trim();
          buffer.write(href == null ? text : '[$text]($href)');
          break;
        case 'img':
          final src = _absolute(node.attributes['src'], base);
          if (src != null) {
            images.add(src);
            buffer.write('![${node.attributes['alt'] ?? ''}]($src)');
          }
          break;
        case 'br':
          buffer.write('  \n');
          break;
        default:
          for (final child in node.nodes) {
            walk(child);
          }
      }
    }

    for (final child in element.nodes) {
      walk(child);
    }
    return buffer.toString().trim();
  }

  String _table(Element table) {
    final rows = table.querySelectorAll('tr');
    if (rows.isEmpty) return '';
    final header = rows.first.querySelectorAll('th,td');
    if (header.isEmpty) return '';
    final buffer = StringBuffer();

    void writeRow(Element row, {bool isHeader = false}) {
      final cells = row.querySelectorAll('th,td');
      buffer.writeln(
        '| ${cells.map((c) => c.text.trim().replaceAll('|', '\\|')).join(' | ')} |',
      );
      if (isHeader) {
        buffer.writeln('| ${List.filled(cells.length, '---').join(' | ')} |');
      }
    }

    writeRow(rows.first, isHeader: true);
    for (final row in rows.skip(1)) {
      writeRow(row);
    }
    return buffer.toString().trim();
  }

  List<String> _collectImages(Element element, Uri? base) {
    final images = <String>[];
    for (final img in element.querySelectorAll('img')) {
      final src = _absolute(img.attributes['src'], base);
      if (src != null) images.add(src);
    }
    return images;
  }

  String? _absolute(String? value, Uri? base) {
    if (value == null || value.trim().isEmpty) return null;
    if (value.startsWith('data:')) return null;
    final uri = Uri.tryParse(value);
    if (uri == null) return null;
    if (uri.hasScheme) return uri.toString();
    return base?.resolveUri(uri).toString();
  }

  String _languageFromClass(String? classes) {
    if (classes == null) return '';
    final match = RegExp(
      r'(?:language|lang)-([a-zA-Z0-9+#]+)',
    ).firstMatch(classes);
    return match?.group(1) ?? '';
  }
}
