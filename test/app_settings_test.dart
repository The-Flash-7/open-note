// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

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

    test('auto start defaults on, survives storage and can be turned off', () {
      expect(const AppSettings().autoStart, isTrue);
      final legacy = AppSettings.fromJson(const {'locale': 'zh'});
      expect(legacy.autoStart, isTrue);
      final disabled = AppSettings.fromJson(const {'autoStart': false});
      expect(disabled.autoStart, isFalse);
      expect(AppSettings.fromJson(disabled.toJson()).autoStart, isFalse);
    });

    test('announcement acknowledgements and mutes survive storage', () {
      final settings = AppSettings.fromJson(const {
        'acknowledgedAnnouncements': ['notice-1@3.3.1', 'notice-1@3.3.1'],
        'mutedAnnouncements': ['notice-2'],
      });
      expect(settings.acknowledgedAnnouncements, ['notice-1@3.3.1']);
      expect(settings.mutedAnnouncements, ['notice-2']);
      final restored = AppSettings.fromJson(settings.toJson());
      expect(restored.acknowledgedAnnouncements, ['notice-1@3.3.1']);
      expect(restored.mutedAnnouncements, ['notice-2']);
      expect(
        AppSettings.fromJson(const {'locale': 'zh'}).acknowledgedAnnouncements,
        isEmpty,
      );
    });
  });

  group('editor layout', () {
    test('notes open in preview by default', () {
      expect(const AppSettings().editorMode, 'preview');
    });

    test('legacy settings without the field open in preview', () {
      expect(
        AppSettings.fromJson(const {'locale': 'zh'}).editorMode,
        'preview',
      );
    });

    test('the chosen layout survives a settings round trip', () {
      final settings = AppSettings.fromJson(const {'editorMode': 'split'});
      expect(settings.editorMode, 'split');
      expect(AppSettings.fromJson(settings.toJson()).editorMode, 'split');
      // Garbage in storage must not put the editor in an impossible state.
      expect(
        AppSettings.fromJson(const {'editorMode': 42}).editorMode,
        'preview',
      );
    });
  });

  group('first-run defaults', () {
    test('does not pre-create provider entries', () {
      expect(AppSettings.initial().providers, isEmpty);
    });

    test('media timestamps are off unless the user turns them on', () {
      expect(const AppSettings().mediaTimestamps, isFalse);
      expect(
        AppSettings.fromJson(const {'locale': 'zh'}).mediaTimestamps,
        isFalse,
      );
      final enabled = AppSettings.fromJson(const {'mediaTimestamps': true});
      expect(enabled.mediaTimestamps, isTrue);
    });
  });

  group('media format mode', () {
    test('defaults to smart and migrates the old faithful name', () {
      expect(const AppSettings().mediaFormatMode, 'smart');
      expect(
        AppSettings.fromJson(const {
          'mediaFormatMode': 'faithful',
        }).mediaFormatMode,
        'smart',
      );
      expect(
        AppSettings.fromJson(const {
          'mediaFormatMode': 'verbatim',
        }).mediaFormatMode,
        'verbatim',
      );
      expect(
        AppSettings.fromJson(const {
          'mediaFormatMode': 'garbage',
        }).mediaFormatMode,
        'smart',
      );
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
