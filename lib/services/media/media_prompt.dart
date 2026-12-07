// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

/// Prompt copy for media note generation.
///
/// The notes follow the interface language, not the speech-recognition
/// language: a user reading the app in English expects an English note even
/// when the source video is Chinese.
String mediaPromptLanguage(String locale) {
  return locale.trim().toLowerCase().startsWith('en') ? '英文（English）' : '中文';
}

/// 智能优化 body prompt. The model may rewrite for clarity, but must keep all
/// facts and place any extracted lists after the body.
String smartMediaBodyPrompt({
  required String title,
  required String language,
  required String chunk,
  required int index,
  required int total,
}) {
  return '''
你是笔记整理小助手，你能在保证含义不变的前提下，整理内容。
整理强度：智能优化（最强档）。
要求：
- 不要只做逐字转写或只分段。要合并、拆分、调整段落顺序，润色措辞，删除口头禅、重复和语气词，让内容结构合理，章节清晰。
- 必须保留原文的事实、数字、人名、结论和关键细节，不得编造或补充原文没有的信息。
- 按语义把内容重组为若干主题段落，每个主题使用 ### 小标题。
- 如果原文包含 [mm:ss] 形式的时间戳，请保留，并放在对应内容前。
- 有「要点」「决议/结论」「待办」内容时提取出来；有负责人或时间就写。
- 正文部分只输出正文，不要输出「摘要」「正文」标题，也不要输出代码块围栏。
- 小节标题必须使用 ###，禁止使用 # 或 ##，因为正文本身位于 ## 正文 下。
- 在正文最后按「要点」「决议/结论」「待办」的顺序输出；各节只在有内容时出现，不要在每个主题段落里重复。

请把下面的`转录片段`里的内容按照上面的要求整理成$language Markdown 正文。

标题：$title
转录片段（$index/$total）：
$chunk
''';
}

/// 平衡 body prompt. This pass is only allowed to add punctuation, paragraph
/// breaks and timestamp placement; it must not rewrite the transcript.
String balancedMediaBodyPrompt({
  required String title,
  required String language,
  required String chunk,
  required int index,
  required int total,
}) {
  return '''
你是文章批改小助手，你不改文章内容，你只为缺少标点符号或未分段落的文章加标点符号分段落。
整理强度：平衡（兼具内容的原汁原味和可读性）。
要求：
- 为转录内容添加标点符号，在合适的位置另起段落，让内容更清楚。
- 不得编造或补充原文没有的信息，不修改文字内容只帮忙添加合适的标点符号和新起段落。
- 如果原文包含 [mm:ss] 形式的时间戳，在每个段落开头保留一个，不要在段落里重复。
- 只输出正文，不要输出「摘要」「正文」标题，也不要输出代码块围栏。
- 小节标题必须使用 ###，禁止使用 # 或 ##，因为正文本身位于 ## 正文 下。

请把下面的`转录片段`里的内容按照上面的要求写成$language Markdown 正文。

标题：$title
转录片段（$index/$total）：
$chunk
''';
}

/// One summary prompt for all three format modes. Only the character budget is
/// constrained; the model may use as many sentences as it needs.
String mediaSummaryPrompt({
  required String title,
  required String language,
  required String transcript,
}) {
  return '''
用$language为下面的音视频转录写一段摘要，句数不限，严格控制在 260 字以内。
要求：
- 忠实于转录内容，不编造事实、数字、名字或结论。
- 只输出摘要正文，不要标题、列表、引号或 Markdown 标记。
- 如果内容不足，就概括已有信息，不要写“无法总结”。

标题：$title
转录：
$transcript
''';
}
