// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:open_note/domain/app_settings.dart';
import 'package:open_note/domain/note.dart';

void main() {
  group('new note defaults', () {
    test('new installs create plain-text notes', () {
      expect(const AppSettings().defaultNoteFormat, NoteFormat.plainText);
    });

    test('legacy settings without the field still get plain text', () {
      final settings = AppSettings.fromJson(const {'locale': 'zh'});
      expect(settings.defaultNoteFormat, NoteFormat.plainText);
    });

    test('the chosen format survives a settings round trip', () {
      const settings = AppSettings(defaultNoteFormat: NoteFormat.markdown);
      final restored = AppSettings.fromJson(settings.toJson());
      expect(restored.defaultNoteFormat, NoteFormat.markdown);
    });

    test('auto update checking defaults on and can be turned off', () {
      expect(const AppSettings().autoCheckUpdate, isTrue);
      final settings = AppSettings.fromJson(const {'autoCheckUpdate': false});
      expect(settings.autoCheckUpdate, isFalse);
    });
  });

  group('transcription language', () {
    test('defaults to Chinese and round trips', () {
      expect(const AppSettings().transcriptionLanguage, 'zh');
      const settings = AppSettings(transcriptionLanguage: 'en');
      final restored = AppSettings.fromJson(settings.toJson());
      expect(restored.transcriptionLanguage, 'en');
    });

    test('legacy and invalid values fall back to Chinese', () {
      expect(
        AppSettings.fromJson(const {'locale': 'zh'}).transcriptionLanguage,
        'zh',
      );
      expect(
        AppSettings.fromJson(const {
          'transcriptionLanguage': 'not-a-language',
        }).transcriptionLanguage,
        'zh',
      );
    });
  });
}
