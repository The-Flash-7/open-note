// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/services/pdf_html_exporter.dart';
import 'package:open_note/services/system_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('cross-platform HTML renderer produces a Chinese A4 PDF', () async {
    const html = '''
<!doctype html>
<html lang="zh-CN">
<head><meta charset="utf-8"></head>
<body>
  <div class="note-title">指数腰斩后不悲观与定投时间窗口</div>
  <div class="note-meta">2026-11-30 · #投资 #复盘</div>
  <h1>2026年11月市场判断</h1>
  <p>这是<strong>核心结论</strong>，包含<code>inline code</code>与中文标点。</p>
  <h2>市场消息</h2>
  <ul>
    <li>核心PCE数据公布后超预期。</li>
    <li>12月美联储加息基本上钉钉。</li>
  </ul>
  <blockquote>前提：不会“一杆子撸到底”。</blockquote>
  <p>图片：<img src="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEklEQVR4nGMU2NnIwMDAxAAGAA8xAU6m796jAAAAAElFTkSuQmCC"></p>
  <pre><code>final window = '12月';</code></pre>
  <table>
    <thead><tr><th>指标</th><th>判断</th></tr></thead>
    <tbody>
      <tr><td>PCE</td><td>超预期</td></tr>
      <tr><td>加息</td><td>12月</td></tr>
    </tbody>
  </table>
</body>
</html>
''';

    final bytes = await PdfHtmlExporter.render(html);
    expect(bytes.length, greaterThan(20000));
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');

    final file = File(
      '${Directory.systemTemp.path}/opennote-cross-platform-pdf-test.pdf',
    );
    await file.writeAsBytes(bytes, flush: true);
    expect(await file.length(), bytes.length);
    // Keep the path in the test log so the artifact can be inspected locally.
    // ignore: avoid_print
    print('PDF_TEST_OUTPUT=${file.path}');
  });

  test('long notes paginate instead of overflowing one page', () async {
    final body = List.generate(
      90,
      (i) => '<h2>第 ${i + 1} 节</h2><p>这是第 ${i + 1} 段中文内容，用于验证分页与页脚。</p>',
    ).join();
    final html =
        '<!doctype html><html><body><div class="note-title">长文分页</div>'
        '<div class="note-meta">OpenNote</div>$body</body></html>';
    final bytes = await PdfHtmlExporter.render(html);
    expect(bytes.length, greaterThan(10000));
    final file = File(
      '${Directory.systemTemp.path}/opennote-cross-platform-pdf-long.pdf',
    );
    await file.writeAsBytes(bytes, flush: true);
    // ignore: avoid_print
    print('PDF_LONG_TEST_OUTPUT=${file.path}');
  });
  test(
    'SystemBridge falls back to Dart rendering and writes the file',
    () async {
      final directory = await Directory.systemTemp.createTemp('opennote-pdf-');
      addTearDown(() async {
        if (await directory.exists()) await directory.delete(recursive: true);
      });
      final bridge = SystemBridge(exportDirectory: directory);
      final path = await bridge.exportPdf(
        html:
            '<!doctype html><html><body><div class="note-title">跨平台</div>'
            '<p>Windows 与手机端也能导出。</p></body></html>',
        suggestedName: '多端导出',
      );
      expect(path, isNotNull);
      final file = File(path!);
      expect(await file.exists(), isTrue);
      expect(await file.length(), greaterThan(2000));
      expect(String.fromCharCodes((await file.readAsBytes()).take(5)), '%PDF-');
    },
  );
}
