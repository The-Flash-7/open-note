// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

/// Extracts release tags from a GitHub releases Atom feed.
///
/// The Atom feed is used instead of the REST API on Windows because
/// api.github.com is frequently unreachable there while github.com still is.
List<String> parseWhisperReleaseTags(String xml) {
  final tags = <String>[];
  final entryPattern = RegExp(r'<entry>([\s\S]*?)</entry>');
  final linkPattern = RegExp(
    r'<link\s+rel="alternate"[^>]+href="([^"]*/releases/tag/[^"]+)"',
  );
  for (final entry in entryPattern.allMatches(xml)) {
    final link = linkPattern.firstMatch(entry.group(1)!);
    if (link == null) continue;
    final href = link.group(1)!;
    final tag = Uri.decodeComponent(href.substring(href.lastIndexOf('/') + 1));
    if (tag.isNotEmpty && !tags.contains(tag)) tags.add(tag);
  }
  return tags;
}
