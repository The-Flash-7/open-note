// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

/// Whisper's spoken-language list. The code is passed to whisper.cpp through
/// `--language`; `auto` lets the model detect it (which is unreliable when the
/// recording starts with silence, hence the Chinese default).
class TranscriptionLanguage {
  const TranscriptionLanguage(this.code, this.label);

  final String code;
  final String label;
}

const String defaultTranscriptionLanguage = 'zh';

const List<TranscriptionLanguage> transcriptionLanguages = [
  TranscriptionLanguage('auto', '自动检测'),
  TranscriptionLanguage('zh', '中文'),
  TranscriptionLanguage('en', '英语'),
  TranscriptionLanguage('yue', '粤语'),
  TranscriptionLanguage('ja', '日语'),
  TranscriptionLanguage('ko', '韩语'),
  TranscriptionLanguage('fr', '法语'),
  TranscriptionLanguage('de', '德语'),
  TranscriptionLanguage('es', '西班牙语'),
  TranscriptionLanguage('ru', '俄语'),
  TranscriptionLanguage('pt', '葡萄牙语'),
  TranscriptionLanguage('it', '意大利语'),
  TranscriptionLanguage('ar', '阿拉伯语'),
  TranscriptionLanguage('hi', '印地语'),
  TranscriptionLanguage('th', '泰语'),
  TranscriptionLanguage('vi', '越南语'),
  TranscriptionLanguage('id', '印度尼西亚语'),
  TranscriptionLanguage('ms', '马来语'),
  TranscriptionLanguage('tl', '菲律宾语'),
  TranscriptionLanguage('tr', '土耳其语'),
  TranscriptionLanguage('nl', '荷兰语'),
  TranscriptionLanguage('pl', '波兰语'),
  TranscriptionLanguage('uk', '乌克兰语'),
  TranscriptionLanguage('sv', '瑞典语'),
  TranscriptionLanguage('da', '丹麦语'),
  TranscriptionLanguage('no', '挪威语'),
  TranscriptionLanguage('fi', '芬兰语'),
  TranscriptionLanguage('cs', '捷克语'),
  TranscriptionLanguage('sk', '斯洛伐克语'),
  TranscriptionLanguage('hu', '匈牙利语'),
  TranscriptionLanguage('ro', '罗马尼亚语'),
  TranscriptionLanguage('bg', '保加利亚语'),
  TranscriptionLanguage('el', '希腊语'),
  TranscriptionLanguage('he', '希伯来语'),
  TranscriptionLanguage('fa', '波斯语'),
  TranscriptionLanguage('ur', '乌尔都语'),
  TranscriptionLanguage('ta', '泰米尔语'),
  TranscriptionLanguage('te', '泰卢固语'),
  TranscriptionLanguage('ml', '马拉雅拉姆语'),
  TranscriptionLanguage('kn', '卡纳达语'),
  TranscriptionLanguage('bn', '孟加拉语'),
  TranscriptionLanguage('pa', '旁遮普语'),
  TranscriptionLanguage('gu', '古吉拉特语'),
  TranscriptionLanguage('mr', '马拉地语'),
  TranscriptionLanguage('ne', '尼泊尔语'),
  TranscriptionLanguage('si', '僧伽罗语'),
  TranscriptionLanguage('km', '高棉语'),
  TranscriptionLanguage('my', '缅甸语'),
  TranscriptionLanguage('lo', '老挝语'),
  TranscriptionLanguage('ka', '格鲁吉亚语'),
  TranscriptionLanguage('hy', '亚美尼亚语'),
  TranscriptionLanguage('az', '阿塞拜疆语'),
  TranscriptionLanguage('kk', '哈萨克语'),
  TranscriptionLanguage('uz', '乌兹别克语'),
  TranscriptionLanguage('mn', '蒙古语'),
  TranscriptionLanguage('tg', '塔吉克语'),
  TranscriptionLanguage('tk', '土库曼语'),
  TranscriptionLanguage('ps', '普什图语'),
  TranscriptionLanguage('sd', '信德语'),
  TranscriptionLanguage('am', '阿姆哈拉语'),
  TranscriptionLanguage('so', '索马里语'),
  TranscriptionLanguage('sw', '斯瓦希里语'),
  TranscriptionLanguage('yo', '约鲁巴语'),
  TranscriptionLanguage('ha', '豪萨语'),
  TranscriptionLanguage('sn', '绍纳语'),
  TranscriptionLanguage('af', '南非荷兰语'),
  TranscriptionLanguage('is', '冰岛语'),
  TranscriptionLanguage('cy', '威尔士语'),
  TranscriptionLanguage('br', '布列塔尼语'),
  TranscriptionLanguage('eu', '巴斯克语'),
  TranscriptionLanguage('gl', '加利西亚语'),
  TranscriptionLanguage('ca', '加泰罗尼亚语'),
  TranscriptionLanguage('oc', '奥克语'),
  TranscriptionLanguage('lb', '卢森堡语'),
  TranscriptionLanguage('mt', '马耳他语'),
  TranscriptionLanguage('fo', '法罗语'),
  TranscriptionLanguage('ht', '海地克里奥尔语'),
  TranscriptionLanguage('haw', '夏威夷语'),
  TranscriptionLanguage('mi', '毛利语'),
  TranscriptionLanguage('mg', '马尔加什语'),
  TranscriptionLanguage('ln', '林加拉语'),
  TranscriptionLanguage('jw', '爪哇语'),
  TranscriptionLanguage('su', '巽他语'),
  TranscriptionLanguage('la', '拉丁语'),
  TranscriptionLanguage('lt', '立陶宛语'),
  TranscriptionLanguage('lv', '拉脱维亚语'),
  TranscriptionLanguage('et', '爱沙尼亚语'),
  TranscriptionLanguage('sl', '斯洛文尼亚语'),
  TranscriptionLanguage('hr', '克罗地亚语'),
  TranscriptionLanguage('sr', '塞尔维亚语'),
  TranscriptionLanguage('bs', '波斯尼亚语'),
  TranscriptionLanguage('mk', '马其顿语'),
  TranscriptionLanguage('sq', '阿尔巴尼亚语'),
  TranscriptionLanguage('be', '白俄罗斯语'),
  TranscriptionLanguage('ba', '巴什基尔语'),
  TranscriptionLanguage('tt', '鞑靼语'),
  TranscriptionLanguage('yi', '意第绪语'),
  TranscriptionLanguage('sa', '梵语'),
  TranscriptionLanguage('bo', '藏语'),
  TranscriptionLanguage('as', '阿萨姆语'),
];

String normalizeTranscriptionLanguage(String? code) {
  final normalized = code?.trim();
  if (normalized == null || normalized.isEmpty) {
    return defaultTranscriptionLanguage;
  }
  for (final language in transcriptionLanguages) {
    if (language.code == normalized) return normalized;
  }
  return defaultTranscriptionLanguage;
}

String transcriptionLanguageLabel(String? code) {
  final normalized = normalizeTranscriptionLanguage(code);
  for (final language in transcriptionLanguages) {
    if (language.code == normalized) return language.label;
  }
  return '中文';
}
