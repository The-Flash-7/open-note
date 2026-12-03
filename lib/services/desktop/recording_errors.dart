// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

/// Turns the recorder plugin's platform exceptions into short, actionable
/// Chinese. Raw exception text belongs in the log, not in the tray panel.
String friendlyRecordingError(Object error, {required String fallback}) {
  final text = error.toString().toLowerCase();
  final noInput =
      text.contains('input device not found') ||
      text.contains('no input device') ||
      text.contains('no audio input') ||
      text.contains('device not found');
  if (noInput) {
    return '没有找到可用的麦克风。请连接麦克风或蓝牙耳机，'
        '或在「系统设置 › 声音 › 输入」中选择设备后重试。';
  }
  final denied = text.contains('permission') || text.contains('not authorized');
  if (denied) {
    return '没有麦克风权限。请在「系统设置 › 隐私与安全性 › 麦克风」中'
        '允许 OpenNote 后重试。';
  }
  final busy =
      text.contains('in use') ||
      text.contains('busy') ||
      text.contains('being used') ||
      text.contains('cannot be added');
  if (busy) {
    return '麦克风正被其他应用占用。请关闭正在使用麦克风的应用后重试。';
  }
  final format =
      text.contains('not supported') ||
      text.contains('format conversion') ||
      text.contains('format initialization');
  if (format) {
    return '当前麦克风不支持可用的录音格式。请换一个输入设备后重试。';
  }
  return fallback;
}
