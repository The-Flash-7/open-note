// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

/// A compact, typed result type used by tools and infrastructure code.
/// UI-facing controllers tend to surface failures as state instead.
sealed class Result<T> {
  const Result();

  bool get isOk => this is Ok<T>;
  bool get isErr => this is Err<T>;

  T? get valueOrNull => switch (this) {
    Ok<T>(:final value) => value,
    Err<T>() => null,
  };

  AppFailure? get failureOrNull => switch (this) {
    Ok<T>() => null,
    Err<T>(:final failure) => failure,
  };

  Result<R> map<R>(R Function(T value) transform) => switch (this) {
    Ok<T>(:final value) => Ok(transform(value)),
    Err<T>(:final failure) => Err<R>(failure),
  };

  T getOrThrow() => switch (this) {
    Ok<T>(:final value) => value,
    Err<T>(:final failure) => throw AppException(failure),
  };
}

final class Ok<T> extends Result<T> {
  const Ok(this.value);
  final T value;
}

final class Err<T> extends Result<T> {
  const Err(this.failure);
  final AppFailure failure;
}

class AppFailure {
  const AppFailure({
    required this.code,
    required this.message,
    this.cause,
    this.stackTrace,
    this.details = const {},
  });

  final String code;
  final String message;
  final Object? cause;
  final StackTrace? stackTrace;
  final Map<String, Object?> details;

  factory AppFailure.fromException(Object error, [StackTrace? stack]) {
    if (error is AppException) {
      return error.failure;
    }
    return AppFailure(
      code: 'unexpected',
      message: error.toString(),
      cause: error,
      stackTrace: stack,
    );
  }

  @override
  String toString() => 'AppFailure($code): $message';
}

class AppException implements Exception {
  const AppException(this.failure);
  final AppFailure failure;

  @override
  String toString() => failure.toString();
}
