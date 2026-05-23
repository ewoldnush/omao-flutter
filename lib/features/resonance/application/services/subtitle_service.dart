import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:charset_converter/charset_converter.dart';

import '../../domain/models/subtitle.dart';

/// Parses subtitle files in 5 formats and provides position-based cue lookup.
class SubtitleService {
  Future<String> readTextFile(String path) async {
    final bytes = await File(path).readAsBytes();
    return decodeTextBytes(bytes);
  }

  Future<String> decodeTextBytes(List<int> bytes) async {
    if (bytes.isEmpty) return '';

    // 1. 尝试 UTF-8（最常用的现代编码）
    try {
      return _normalizeDecodedText(utf8.decode(bytes));
    } on FormatException {
      // Not valid UTF-8, try other encodings
    }

    final uint8 = Uint8List.fromList(bytes);

    // 2. 尝试 Shift-JIS（日文字幕常见编码）
    try {
      final decoded = await CharsetConverter.decode('Shift_JIS', uint8);
      if (_hasSignificantCjkContent(decoded)) {
        return _normalizeDecodedText(decoded);
      }
    } catch (_) {}

    // 3. 尝试 EUC-JP（日文 Unix 系统常见编码）
    try {
      final decoded = await CharsetConverter.decode('EUC-JP', uint8);
      if (_hasSignificantCjkContent(decoded)) {
        return _normalizeDecodedText(decoded);
      }
    } catch (_) {}

    // 4. 尝试 GBK（简体中文常见编码）
    try {
      final decoded = await CharsetConverter.decode('GBK', uint8);
      if (_hasSignificantCjkContent(decoded)) {
        return _normalizeDecodedText(decoded);
      }
    } catch (_) {}

    // 5. Fallback: UTF-8（允许替换字符）
    return _normalizeDecodedText(utf8.decode(bytes, allowMalformed: true));
  }

  /// 检查解码后的文本是否包含有意义的 CJK 内容（用于判断编码是否正确）。
  bool _hasSignificantCjkContent(String text) {
    var cjkCount = 0;
    var totalNonAscii = 0;
    for (final rune in text.runes) {
      if (rune > 127) totalNonAscii++;
      if (_isCjkOrKana(rune)) cjkCount++;
    }
    // 如果非 ASCII 字符中有一定比例是 CJK/假名，说明解码大概率正确
    return totalNonAscii > 0 && cjkCount > totalNonAscii * 0.3;
  }

  bool _isCjkOrKana(int rune) {
    return (rune >= 0x4E00 && rune <= 0x9FFF) || // CJK Unified Ideographs
        (rune >= 0x3400 && rune <= 0x4DBF) || // CJK Extension A
        (rune >= 0xF900 && rune <= 0xFAFF) || // CJK Compatibility Ideographs
        (rune >= 0x3040 && rune <= 0x309F) || // Hiragana
        (rune >= 0x30A0 && rune <= 0x30FF) || // Katakana
        (rune >= 0xFF65 && rune <= 0xFF9F) || // Half-width Katakana
        (rune >= 0x3000 && rune <= 0x303F); // CJK Symbols & Punctuation
  }

  /// Parse a subtitle file content based on its format.
  ParsedSubtitle parse(SubtitleRef ref, String content) {
    final cues = switch (ref.format) {
      SubtitleFormat.srt => _parseSrt(content),
      SubtitleFormat.vtt => _parseVtt(content),
      SubtitleFormat.lrc => _parseLrc(content),
      SubtitleFormat.sub => _parseSub(content),
      SubtitleFormat.stl => _parseStl(content),
    };
    return ParsedSubtitle(ref: ref, cues: cues);
  }

  /// Find the cue at a given position.
  SubtitleCue? cueAtPosition(ParsedSubtitle subtitle, Duration position) {
    for (final cue in subtitle.cues) {
      if (position >= cue.start && position <= cue.end) {
        return cue;
      }
    }
    return null;
  }

  /// Find the index of the cue at a given position (for UI scrolling).
  int cueIndexAtPosition(ParsedSubtitle subtitle, Duration position) {
    for (int i = 0; i < subtitle.cues.length; i++) {
      if (position >= subtitle.cues[i].start &&
          position <= subtitle.cues[i].end) {
        return i;
      }
    }
    // Return closest upcoming cue
    for (int i = 0; i < subtitle.cues.length; i++) {
      if (subtitle.cues[i].start > position) {
        return i > 0 ? i - 1 : 0;
      }
    }
    return subtitle.cues.length - 1;
  }

  // --- SRT Parser ---
  List<SubtitleCue> _parseSrt(String content) {
    final cues = <SubtitleCue>[];
    final blocks = content.trim().split(RegExp(r'\n\s*\n'));

    for (final block in blocks) {
      final lines = block.trim().split('\n');
      if (lines.length < 3) continue;

      final timeLine = lines[1];
      final match = RegExp(
        r'(\d{2}):(\d{2}):(\d{2})[,.](\d{3})\s*-->\s*(\d{2}):(\d{2}):(\d{2})[,.](\d{3})',
      ).firstMatch(timeLine);

      if (match == null) continue;

      final start = _parseSrtTime(match, 1);
      final end = _parseSrtTime(match, 5);
      final text = lines
          .sublist(2)
          .join('\n')
          .replaceAll(RegExp(r'<[^>]+>'), '');

      cues.add(SubtitleCue(start: start, end: end, text: text));
    }

    return cues;
  }

  Duration _parseSrtTime(RegExpMatch match, int offset) {
    return Duration(
      hours: int.parse(match.group(offset)!),
      minutes: int.parse(match.group(offset + 1)!),
      seconds: int.parse(match.group(offset + 2)!),
      milliseconds: int.parse(match.group(offset + 3)!),
    );
  }

  // --- VTT Parser ---
  List<SubtitleCue> _parseVtt(String content) {
    final cues = <SubtitleCue>[];
    final blocks = content.trim().split(RegExp(r'\n\s*\n'));
    final timePattern = RegExp(
      r'((?:\d{2,}:)?\d{2}:\d{2}[,.]\d{3})\s*-->\s*((?:\d{2,}:)?\d{2}:\d{2}[,.]\d{3})(?:\s+.*)?$',
    );

    for (final block in blocks) {
      final lines = block.trim().split('\n');
      if (lines.isEmpty) continue;

      // Find the line with the timestamp (could be first or second line)
      int timeLineIndex = -1;
      RegExpMatch? match;
      for (var i = 0; i < lines.length; i++) {
        match = timePattern.firstMatch(lines[i]);
        if (match != null) {
          timeLineIndex = i;
          break;
        }
      }
      if (match == null || timeLineIndex < 0) continue;

      final start = _parseVttTime(match.group(1)!);
      final end = _parseVttTime(match.group(2)!);
      final textLines = lines.sublist(timeLineIndex + 1);
      if (textLines.isEmpty) continue;
      final text = textLines.join('\n').replaceAll(RegExp(r'<[^>]+>'), '');

      cues.add(SubtitleCue(start: start, end: end, text: text));
    }

    return cues;
  }

  Duration _parseVttTime(String value) {
    final normalized = value.replaceAll(',', '.');
    final parts = normalized.split(':');
    if (parts.length == 2) {
      final secondsParts = parts[1].split('.');
      return Duration(
        minutes: int.parse(parts[0]),
        seconds: int.parse(secondsParts[0]),
        milliseconds: int.parse(secondsParts[1]),
      );
    }

    final secondsParts = parts[2].split('.');
    return Duration(
      hours: int.parse(parts[0]),
      minutes: int.parse(parts[1]),
      seconds: int.parse(secondsParts[0]),
      milliseconds: int.parse(secondsParts[1]),
    );
  }

  // --- LRC Parser ---
  List<SubtitleCue> _parseLrc(String content) {
    final cues = <SubtitleCue>[];
    final lines = content.trim().split('\n');
    final pattern = RegExp(r'\[(\d{2}):(\d{2})[.](\d{2,3})\](.*)');

    final timestamps = <(Duration, String)>[];
    for (final line in lines) {
      final match = pattern.firstMatch(line);
      if (match == null) continue;

      final ms = match.group(3)!;
      final millis = ms.length == 2 ? int.parse(ms) * 10 : int.parse(ms);
      final start = Duration(
        minutes: int.parse(match.group(1)!),
        seconds: int.parse(match.group(2)!),
        milliseconds: millis,
      );
      final text = match.group(4)?.trim() ?? '';
      if (text.isNotEmpty) {
        timestamps.add((start, text));
      }
    }

    for (int i = 0; i < timestamps.length; i++) {
      final end =
          i + 1 < timestamps.length
              ? timestamps[i + 1].$1
              : timestamps[i].$1 + const Duration(seconds: 5);
      cues.add(
        SubtitleCue(start: timestamps[i].$1, end: end, text: timestamps[i].$2),
      );
    }

    return cues;
  }

  // --- SUB (MicroDVD) Parser ---
  List<SubtitleCue> _parseSub(String content) {
    final cues = <SubtitleCue>[];
    final lines = content.trim().split('\n');
    const fps = 25.0; // Default frame rate for MicroDVD

    for (final line in lines) {
      final match = RegExp(r'\{(\d+)\}\{(\d+)\}(.*)').firstMatch(line);
      if (match == null) continue;

      final startFrame = int.parse(match.group(1)!);
      final endFrame = int.parse(match.group(2)!);
      final text = match.group(3)!.replaceAll('|', '\n');

      cues.add(
        SubtitleCue(
          start: Duration(milliseconds: (startFrame / fps * 1000).round()),
          end: Duration(milliseconds: (endFrame / fps * 1000).round()),
          text: text,
        ),
      );
    }

    return cues;
  }

  // --- STL (Spruce Subtitle) Parser ---
  List<SubtitleCue> _parseStl(String content) {
    final cues = <SubtitleCue>[];
    final lines = content.trim().split('\n');
    final pattern = RegExp(
      r'(\d{2}):(\d{2}):(\d{2}):(\d{2})\s*,\s*(\d{2}):(\d{2}):(\d{2}):(\d{2})\s*,\s*(.*)',
    );

    for (final line in lines) {
      final match = pattern.firstMatch(line);
      if (match == null) continue;

      final start = Duration(
        hours: int.parse(match.group(1)!),
        minutes: int.parse(match.group(2)!),
        seconds: int.parse(match.group(3)!),
        milliseconds: int.parse(match.group(4)!) * 40, // frames to ms at 25fps
      );
      final end = Duration(
        hours: int.parse(match.group(5)!),
        minutes: int.parse(match.group(6)!),
        seconds: int.parse(match.group(7)!),
        milliseconds: int.parse(match.group(8)!) * 40,
      );
      final text = match.group(9)!.replaceAll('|', '\n');

      cues.add(SubtitleCue(start: start, end: end, text: text));
    }

    return cues;
  }

  String _normalizeDecodedText(String content) {
    return content
        .replaceFirst('\uFEFF', '')
        .replaceAll('\u0000', '')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
  }
}
