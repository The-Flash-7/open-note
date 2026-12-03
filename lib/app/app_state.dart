// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'dart:async';

import 'package:flutter/material.dart';

import '../app/app_services.dart';
import '../ui/theme/app_tokens.dart';

enum AppSection { notes, tasks, automations, skills, plugins, memory, settings }

/// Cross-cutting shell state: navigation, selected note, assistant/immersive
/// state and pane sizes. Persisted through SettingsStore.
class AppState extends ChangeNotifier {
  AppState(this.services) {
    final settings = services.settings.settings;
    _selectedNoteId = settings.lastNoteId;
    _assistantOpen = settings.assistantOpen;
    _immersive = settings.immersive;
    _navCollapsed = settings.navCollapsed;
    _noteListWidth = settings.noteListWidth.clamp(
      AppTokens.noteListMin,
      AppTokens.noteListMax,
    );
    _assistantWidth = settings.assistantWidth.clamp(
      AppTokens.assistantMin,
      AppTokens.assistantMax,
    );
  }

  final AppServices services;

  AppSection _section = AppSection.notes;
  String? _selectedNoteId;
  bool _assistantOpen = false;
  bool _immersive = false;
  bool _navCollapsed = false;
  double _noteListWidth = 320;
  double _assistantWidth = 400;
  bool _commandPaletteOpen = false;
  int _mobileTab = 0;
  Timer? _persistTimer;

  AppSection get section => _section;
  String? get selectedNoteId => _selectedNoteId;
  bool get assistantOpen => _assistantOpen;
  bool get immersive => _immersive;
  bool get navCollapsed => _navCollapsed;
  double get noteListWidth => _noteListWidth;
  double get assistantWidth => _assistantWidth;
  bool get commandPaletteOpen => _commandPaletteOpen;
  int get mobileTab => _mobileTab;

  void setSection(AppSection section) {
    if (_section == section) return;
    _section = section;
    _immersive = false;
    notifyListeners();
    _schedulePersist();
  }

  void selectNote(String? id) {
    if (_selectedNoteId == id) return;
    _selectedNoteId = id;
    notifyListeners();
    _schedulePersist();
  }

  void openAssistant({bool immersive = false}) {
    _assistantOpen = true;
    if (immersive) _immersive = true;
    notifyListeners();
    _schedulePersist();
  }

  void closeAssistant() {
    _assistantOpen = false;
    _immersive = false;
    notifyListeners();
    _schedulePersist();
  }

  void toggleAssistant() {
    if (_assistantOpen && !_immersive) {
      closeAssistant();
    } else {
      openAssistant();
    }
  }

  void toggleImmersive() {
    _assistantOpen = true;
    _immersive = !_immersive;
    notifyListeners();
    _schedulePersist();
  }

  void setImmersive(bool value) {
    _immersive = value;
    if (value) _assistantOpen = true;
    notifyListeners();
    _schedulePersist();
  }

  void toggleNav() {
    _navCollapsed = !_navCollapsed;
    notifyListeners();
    _schedulePersist();
  }

  void setNoteListWidth(double value) {
    _noteListWidth = value.clamp(AppTokens.noteListMin, AppTokens.noteListMax);
    notifyListeners();
    _schedulePersist();
  }

  void setAssistantWidth(double value) {
    _assistantWidth = value.clamp(
      AppTokens.assistantMin,
      AppTokens.assistantMax,
    );
    notifyListeners();
    _schedulePersist();
  }

  void setMobileTab(int index) {
    if (_mobileTab == index) return;
    _mobileTab = index;
    notifyListeners();
  }

  void setCommandPalette(bool value) {
    if (_commandPaletteOpen == value) return;
    _commandPaletteOpen = value;
    notifyListeners();
  }

  void _schedulePersist() {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 450), () {
      services.settings.patch(
        (current) => current.copyWith(
          lastNoteId: _selectedNoteId,
          assistantOpen: _assistantOpen,
          immersive: _immersive,
          navCollapsed: _navCollapsed,
          noteListWidth: _noteListWidth,
          assistantWidth: _assistantWidth,
        ),
      );
    });
  }

  @override
  void dispose() {
    _persistTimer?.cancel();
    super.dispose();
  }
}
