// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

/// Injectable clock for deterministic tests and time-travel in automations.
abstract class AppClock {
  DateTime now();
}

class SystemClock implements AppClock {
  const SystemClock();

  @override
  DateTime now() => DateTime.now();
}

class FixedClock implements AppClock {
  FixedClock(this.value);
  DateTime value;

  @override
  DateTime now() => value;
}

class AppClockScope {
  static AppClock instance = const SystemClock();
}
