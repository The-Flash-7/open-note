// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

import 'package:flutter/widgets.dart';

import 'app_services.dart';
import 'app_state.dart';

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({
    super.key,
    required this.services,
    required AppState state,
    required super.child,
  }) : super(notifier: state);

  final AppServices services;

  static AppScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope not found');
    return scope!;
  }

  static AppServices servicesOf(BuildContext context) => of(context).services;

  static AppState stateOf(BuildContext context) => of(context).notifier!;
}
