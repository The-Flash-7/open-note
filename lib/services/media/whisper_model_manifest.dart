// Copyright (c) 2026 litongshuai
// SPDX-License-Identifier: Apache-2.0

/// Size and SHA-256 of the official ggml Whisper models.
///
/// The digest is used after download so a certificate fallback for networks
/// with a broken TLS chain can never install a tampered model. Values come
/// from the Hugging Face LFS pointers of `ggerganov/whisper.cpp`.
class WhisperModelSpec {
  const WhisperModelSpec({
    required this.tier,
    required this.bytes,
    required this.sha256,
  });

  final String tier;
  final int bytes;
  final String sha256;

  String get fileName => 'ggml-$tier.bin';
}

const Map<String, WhisperModelSpec> whisperModelSpecs = {
  'tiny': WhisperModelSpec(
    tier: 'tiny',
    bytes: 77691713,
    sha256: 'be07e048e1e599ad46341c8d2a135645097a538221678b7acdd1b1919c6e1b21',
  ),
  'base': WhisperModelSpec(
    tier: 'base',
    bytes: 147951465,
    sha256: '60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe',
  ),
  'small': WhisperModelSpec(
    tier: 'small',
    bytes: 487601967,
    sha256: '1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b',
  ),
  'medium': WhisperModelSpec(
    tier: 'medium',
    bytes: 1533763059,
    sha256: '6c14d5adee5f86394037b4e4e8b59f1673b6cee10e3cf0b11bbdbee79c156208',
  ),
};

WhisperModelSpec? whisperModelSpec(String tier) => whisperModelSpecs[tier];
