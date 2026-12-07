// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/services/media/whisper_release_feed.dart';

void main() {
  test('parses release tags from a GitHub releases Atom feed', () {
    const xml = '''
<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <title>Release notes from whisper.cpp</title>
  <entry>
    <id>tag:github.com,2008:Repository/541269386/v1.9.6</id>
    <link rel="alternate" type="text/html" href="https://github.com/ggml-org/whisper.cpp/releases/tag/v1.9.6"/>
    <title>v1.9.6</title>
    <content type="html">&lt;a href="https://github.com/ggml-org/whisper.cpp/releases/tag/b5907"&gt;b5907&lt;/a&gt;</content>
  </entry>
  <entry>
    <link rel="alternate" type="text/html" href="https://github.com/ggml-org/whisper.cpp/releases/tag/b5907"/>
    <title>b5907</title>
  </entry>
  <entry>
    <link rel="alternate" type="text/html" href="https://github.com/ggml-org/whisper.cpp/releases/tag/b5454"/>
    <title>b5454</title>
  </entry>
</feed>
''';

    expect(parseWhisperReleaseTags(xml), ['v1.9.6', 'b5907', 'b5454']);
  });

  test('returns an empty list when the feed has no release links', () {
    expect(parseWhisperReleaseTags('<feed></feed>'), isEmpty);
  });
}
