// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: MIT OR Apache-2.0

class ToolSchema {
  ToolSchema._();

  static Map<String, Object?> object(
    Map<String, Map<String, Object?>> properties, {
    List<String> required = const [],
    String? description,
    bool additionalProperties = false,
  }) {
    return {
      'type': 'object',
      if (description != null) 'description': description,
      'properties': properties,
      'required': required,
      'additionalProperties': additionalProperties,
    };
  }

  static Map<String, Object?> string(
    String description, {
    String? format,
    List<String>? enumValues,
  }) => {
    'type': 'string',
    'description': description,
    if (format != null) 'format': format,
    if (enumValues != null) 'enum': enumValues,
  };

  static Map<String, Object?> integer(
    String description, {
    int? minimum,
    int? maximum,
  }) => {
    'type': 'integer',
    'description': description,
    if (minimum != null) 'minimum': minimum,
    if (maximum != null) 'maximum': maximum,
  };

  static Map<String, Object?> number(String description) => {
    'type': 'number',
    'description': description,
  };

  static Map<String, Object?> boolean(String description) => {
    'type': 'boolean',
    'description': description,
  };

  static Map<String, Object?> array(
    String description,
    Map<String, Object?> items,
  ) => {'type': 'array', 'description': description, 'items': items};

  static Map<String, Object?> stringArray(String description) =>
      array(description, {'type': 'string'});

  static Map<String, Object?> objectMap(String description) => {
    'type': 'object',
    'description': description,
    'additionalProperties': true,
  };

  static Map<String, Object?> emptyObject() => const {
    'type': 'object',
    'properties': <String, Object?>{},
  };
}
